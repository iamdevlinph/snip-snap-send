import CoreGraphics
import Foundation
import XCTest
@testable import SnipSnapSend

final class CombineTests: XCTestCase {
    private let red: [UInt8] = [255, 0, 0, 255]
    private let green: [UInt8] = [0, 255, 0, 255]
    private let blue: [UInt8] = [0, 0, 255, 255]
    private let white: [UInt8] = [255, 255, 255, 255]
    private let clear: [UInt8] = [0, 0, 0, 0]

    private func source(width: Int, rows: [[UInt8]]) throws -> CombineSource {
        var bytes = Data()
        for row in rows {
            for _ in 0..<width { bytes.append(contentsOf: row) }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                                | CGBitmapInfo.byteOrder32Big.rawValue)
        let image = try XCTUnwrap(CGImage(width: width, height: rows.count, bitsPerComponent: 8,
                                          bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: info, provider: provider, decode: nil,
                                          shouldInterpolate: false, intent: .defaultIntent))
        return CombineSource(id: UUID(), title: "Sample", image: image)
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        let data = try XCTUnwrap(image.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let offset = y * image.bytesPerRow + x * 4
        return (0..<4).map { bytes[offset + $0] }
    }

    func testExcludingAndMovingRowsChangesOnlyTheProposedComposite() throws {
        let a = try source(width: 1, rows: [red])
        let b = try source(width: 1, rows: [green])
        let c = try source(width: 1, rows: [blue])
        let tabs = [a, b, c]
        var choices = CombineSelection(tabs)
        XCTAssertEqual(choices.selected.map(\.id), [a.id, b.id, c.id])
        choices.included.remove(b.id)
        choices.move(c.id, by: -1)
        choices.move(c.id, by: -1) // Already first.
        XCTAssertEqual(choices.selected.map(\.id), [c.id, a.id])
        let image = try CombineLayout(choices.selected, direction: .horizontal, gap: 0).render()
        XCTAssertEqual(image.width, 2)
        XCTAssertEqual(try pixel(image, x: 0, y: 0), blue)
        XCTAssertEqual(try pixel(image, x: 1, y: 0), red)
        XCTAssertEqual(tabs.map(\.id), [a.id, b.id, c.id])
        choices.included.insert(b.id)
        XCTAssertEqual(choices.selected.map(\.id), [c.id, b.id, a.id])
    }

    func testVerticalOrderPreservesTopAndBottomRowsAndWhiteGap() throws {
        let a = try source(width: 1, rows: [red, green])
        let b = try source(width: 4, rows: [blue])
        let layout = CombineLayout([a, b], direction: .vertical, gap: 1, alignment: .center)
        XCTAssertEqual(layout.placements.map(\.frame), [
            CGRect(x: 1, y: 0, width: 1, height: 2),
            CGRect(x: 0, y: 3, width: 4, height: 1)
        ])
        let image = try layout.render()
        XCTAssertEqual(image.width, 4)
        XCTAssertEqual(image.height, 4)
        XCTAssertEqual(try pixel(image, x: 0, y: 0), white)
        XCTAssertEqual(try pixel(image, x: 1, y: 0), red)
        XCTAssertEqual(try pixel(image, x: 1, y: 1), green)
        XCTAssertEqual(try pixel(image, x: 1, y: 2), white)
        XCTAssertEqual(try pixel(image, x: 3, y: 3), blue)
    }

    func testHorizontalBottomAlignmentAndTransparentPadding() throws {
        let a = try source(width: 2, rows: [red, green])
        let b = try source(width: 1, rows: [blue])
        let layout = CombineLayout([a, b], direction: .horizontal, gap: 2,
                                   alignment: .end, background: .transparent)
        let image = try layout.render()
        XCTAssertEqual(image.width, 5)
        XCTAssertEqual(image.height, 2)
        XCTAssertEqual(try pixel(image, x: 0, y: 0), red)
        XCTAssertEqual(try pixel(image, x: 1, y: 1), green)
        XCTAssertEqual(try pixel(image, x: 2, y: 1), clear)
        XCTAssertEqual(try pixel(image, x: 4, y: 0), clear)
        XCTAssertEqual(try pixel(image, x: 4, y: 1), blue)
    }

    func testRenderRejectsInsufficientAndOversizedSelectionsBeforeAllocation() throws {
        let line = try source(width: 4096, rows: [red])
        XCTAssertThrowsError(try CombineLayout([], direction: .vertical, gap: 0).render())
        XCTAssertThrowsError(try CombineLayout([line], direction: .vertical, gap: 0).render())
        let tooWide = CombineLayout(Array(repeating: line, count: 9), direction: .horizontal, gap: 0)
        XCTAssertThrowsError(try tooWide.render())
        let tooManyPixels = CombineLayout(Array(repeating: line, count: 80), direction: .vertical, gap: 200)
        XCTAssertThrowsError(try tooManyPixels.render())
    }
}
