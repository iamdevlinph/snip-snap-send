import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import SnipSnapSend

final class ImageFilesTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        return try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                        | CGBitmapInfo.byteOrder32Big.rawValue))
    }

    private func sample(transparent: Bool = false) throws -> CGImage {
        let context = try bitmap(96, 64)
        context.setBlendMode(.copy)
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 64))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: transparent ? 0 : 1)
        context.fill(CGRect(x: 48, y: 0, width: 48, height: 64))
        return try XCTUnwrap(context.makeImage())
    }

    private func rgba(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try bitmap(1, 1)
        context.setBlendMode(.copy)
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return [data[0], data[1], data[2], data[3]]
    }

    func testFilenameUsesLocalCalendarYearAnd24HourTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2024, month: 12, day: 30, hour: 22, minute: 5, second: 9)))
        XCTAssertEqual(ImageFiles.fileName(for: date), "20241230-220509.png")
    }

    func testPNGPreservesFullResolutionAndTransparency() throws {
        let url = try temporaryDirectory().appendingPathComponent("My sample.png")
        let bytes = try ImageFiles.png(sample(transparent: true))
        XCTAssertEqual(Array(bytes.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
        try bytes.write(to: url)
        let image = try ImageFiles.load(url)
        XCTAssertEqual(image.width, 96)
        XCTAssertEqual(image.height, 64)
        XCTAssertGreaterThan(try rgba(image, 24, 32)[0], 250)
        XCTAssertEqual(try rgba(image, 72, 32)[3], 0)
    }

    func testEXIFRightRotatesRedLeftHalfToTop() throws {
        let url = try temporaryDirectory().appendingPathComponent("rotated.jpg")
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let metadata = [kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue]
        CGImageDestinationAddImage(target, try sample(), metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        let image = try ImageFiles.load(url)
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 96)
        XCTAssertGreaterThan(try rgba(image, 32, 24)[0], 220)
        XCTAssertGreaterThan(try rgba(image, 32, 72)[2], 220)
    }

    func testSaveUniquePreservesExistingFilesAndNumbersRepeatedCaptures() throws {
        let directory = try temporaryDirectory()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let image = try sample()
        let first = try ImageFiles.saveUnique(image, date: date, to: directory)
        XCTAssertEqual(first.lastPathComponent, ImageFiles.fileName(for: date))
        let stem = first.deletingPathExtension().lastPathComponent
        let sentinel = Data("Existing file".utf8)
        try sentinel.write(to: first)
        let second = try ImageFiles.saveUnique(image, date: date, to: directory)
        let third = try ImageFiles.saveUnique(image, date: date, to: directory)
        XCTAssertEqual(try Data(contentsOf: first), sentinel)
        XCTAssertEqual(second.lastPathComponent, "\(stem)-2.png")
        XCTAssertEqual(third.lastPathComponent, "\(stem)-3.png")
        XCTAssertEqual(try ImageFiles.load(second).width, 96)
        XCTAssertEqual(try ImageFiles.load(third).height, 64)
    }

    func testInvalidInputAndMissingDestinationThrow() throws {
        let directory = try temporaryDirectory()
        let bad = directory.appendingPathComponent("broken.png")
        try Data("No image".utf8).write(to: bad)
        XCTAssertThrowsError(try ImageFiles.load(bad))
        let missing = directory.appendingPathComponent("missing")
        let image = try sample()
        XCTAssertThrowsError(try ImageFiles.saveUnique(image, date: Date(), to: missing))
    }

    func testDimensionLimitsBeforeDecoding() {
        XCTAssertNoThrow(try ImageFiles.validateSize(width: 8_000, height: 8_000))
        XCTAssertThrowsError(try ImageFiles.validateSize(width: 8_001, height: 8_000))
        XCTAssertThrowsError(try ImageFiles.validateSize(width: 32_769, height: 1))
        XCTAssertThrowsError(try ImageFiles.validateSize(width: 0, height: 1))
        XCTAssertThrowsError(try ImageFiles.validateSize(width: Int.max, height: Int.max))
    }

    func testPasteRejectsOversizedPNGAndPreservesTheCurrentTab() async throws {
        try await MainActor.run {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let workspace = Workspace()
            let original = CaptureTab(try sample(), title: "Keep this")
            workspace.add(original)
            // Exercise the side limit with only one row of generated pixels.
            let wide = try XCTUnwrap(bitmap(32_769, 1).makeImage())
            XCTAssertTrue(board.setData(try ImageFiles.png(wide), forType: .png))
            workspace.pasteImage(from: board)
            XCTAssertEqual(workspace.tabs.map(\.id), [original.id])
            XCTAssertTrue(workspace.notice?.contains("64 megapixels") == true)
            board.clearContents()
            XCTAssertTrue(board.setData(try ImageFiles.png(sample(transparent: true)), forType: .png))
            workspace.pasteImage(from: board)
            XCTAssertEqual(workspace.tabs.count, 2)
            let pasted = try XCTUnwrap(workspace.active)
            XCTAssertEqual(pasted.title, "Pasted 1")
            XCTAssertEqual(pasted.rendered.width, 96)
            XCTAssertEqual(try rgba(pasted.rendered, 72, 32)[3], 0)
        }
    }

    func testPastingTIFFAndNonImageData() async throws {
        try await MainActor.run {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let data = try XCTUnwrap(NSBitmapImageRep(cgImage: sample()).tiffRepresentation)
            XCTAssertTrue(board.setData(data, forType: .tiff))
            XCTAssertEqual(try ImageFiles.pastedImage(from: board)?.height, 64)
            board.clearContents()
            XCTAssertTrue(board.setString("No picture", forType: .string))
            XCTAssertNil(try ImageFiles.pastedImage(from: board))
            board.clearContents()
            XCTAssertTrue(board.setData(Data("Not an image".utf8), forType: .png))
            XCTAssertThrowsError(try ImageFiles.pastedImage(from: board))
        }
    }
}
