import CoreGraphics
import Foundation
import XCTest
@testable import SnipSnapSend

final class MarkupTests: XCTestCase {
    private let white: [UInt8] = [255, 255, 255, 255]
    private let black: [UInt8] = [0, 0, 0, 255]

    private func sample(split: Bool = false) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 112, height: 96,
                                               bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                                | CGBitmapInfo.byteOrder32Big.rawValue))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 112, height: 96))
        if split {
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 56, y: 0, width: 56, height: 96))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        let offset = y * image.bytesPerRow + 4 * x
        return Array(bytes[offset..<(offset + 4)])
    }

    private func mark(_ tool: Tool, _ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> Mark {
        Mark(tool: tool, start: CGPoint(x: x, y: y), end: CGPoint(x: x2, y: y2),
             ink: .coral, width: 4, number: tool == .step ? 7 : 0)
    }

    func testCroppedCoverUsesOriginalTopLeftCoordinatesAcrossUndo() throws {
        var tab = CaptureTab(try sample(split: true), title: "Test")
        try tab.apply(mark(.cover, 26.5, 16.5, 18.2, 12.3))
        try tab.apply(mark(.crop, 10, 10, 76, 60))
        XCTAssertEqual(tab.rendered.width, 66)
        XCTAssertEqual(tab.rendered.height, 50)
        XCTAssertEqual(try pixel(tab.rendered, 8, 2), black)
        XCTAssertEqual(try pixel(tab.rendered, 16, 6), black)
        XCTAssertEqual(try pixel(tab.rendered, 17, 6), white)
        XCTAssertEqual(try pixel(tab.rendered, 10, 45), white)
        XCTAssertEqual(try pixel(tab.rendered, 46, 12), black)
        try tab.undo()
        XCTAssertEqual(tab.rendered.width, 112)
        XCTAssertEqual(try pixel(tab.rendered, 18, 12), black)
        try tab.undo()
        XCTAssertEqual(try pixel(tab.rendered, 18, 12), white)
    }

    func testBlurChangesOnlySelectedRegionAndRespectsCover() throws {
        let cover = mark(.cover, 43, 10, 51, 16)
        let blur = mark(.blur, 24, 4, 88, 36)
        let image = try Markup.render(sample(split: true), edits: Edits(marks: [cover, blur]))
        XCTAssertEqual(try pixel(image, 46, 12), black)
        let transition = try pixel(image, 55, 20)
        XCTAssertGreaterThan(transition[0], 0)
        XCTAssertLessThan(transition[0], 255)
        XCTAssertEqual(transition[3], 255)
        XCTAssertEqual(try pixel(image, 55, 75), white)
        XCTAssertEqual(try pixel(image, 56, 75), black)
    }

    func testArrowBoxAndHighlightDrawAtDocumentPositions() throws {
        let edits = Edits(marks: [
            mark(.arrow, 8, 12, 78, 12),
            mark(.box, 15, 27, 72, 48),
            mark(.highlight, 12, 60, 62, 75)
        ])
        let image = try Markup.render(sample(), edits: edits)
        let shaft = try pixel(image, 22, 12)
        XCTAssertGreaterThan(shaft[0], shaft[1])
        XCTAssertEqual(try pixel(image, 64, 16), shaft) // arrowhead, outside shaft
        XCTAssertEqual(try pixel(image, 15, 33), shaft)
        XCTAssertEqual(try pixel(image, 38, 33), white)
        let tinted = try pixel(image, 22, 63)
        XCTAssertGreaterThan(tinted[1], shaft[1])
        XCTAssertLessThan(tinted[1], 255)
    }

    func testStepMarkerDrawsADigitInsideTheCircle() throws {
        let step = mark(.step, 40, 28, 40, 28)
        let image = try Markup.render(sample(), edits: Edits(marks: [step]))
        let fill = try pixel(image, 27, 28)
        XCTAssertGreaterThan(fill[0], fill[1])
        XCTAssertEqual(try pixel(image, 40, 70), white)
        var darkPixels = 0
        for y in 18...38 {
            for x in 32...48 {
                let rgba = try pixel(image, x, y)
                if rgba[0] < 80 { darkPixels += 1 }
            }
        }
        XCTAssertGreaterThan(darkPixels, 5)
    }
}
