import XCTest
@testable import SnipSnapSend

final class FrozenTests: XCTestCase {
    private let retina = FrozenGeometry(bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
                                         pixels: CGSize(width: 1600, height: 1200))

    func testReverseDragKeepsTopLeftAndRetinaScale() {
        XCTAssertEqual(retina.selection(from: CGPoint(x: 95, y: 65), to: CGPoint(x: 10, y: 20)),
                       CGRect(x: 20, y: 40, width: 170, height: 90))
    }

    func testDragEndsOnAnotherDisplayClipsToOriginatingScreen() {
        XCTAssertEqual(retina.selection(from: CGPoint(x: 790, y: 10), to: CGPoint(x: 1000, y: -12)),
                       CGRect(x: 1580, y: 0, width: 20, height: 20))
        XCTAssertNil(retina.selection(from: CGPoint(x: -14, y: 50), to: CGPoint(x: -8, y: 40)))
    }

    func testClickAndZeroWidthDoNotMakeSlivers() {
        let start = CGPoint(x: 14.75, y: 73.25)
        XCTAssertNil(retina.selection(from: start, to: start))
        XCTAssertNil(retina.selection(from: start, to: CGPoint(x: start.x, y: 90)))
    }

    func testFractionalEdgesRoundOutwardAndPickedPixelStaysInside() {
        let fractional = FrozenGeometry(bounds: CGRect(x: 4, y: 5, width: 100, height: 100),
                                        pixels: CGSize(width: 150, height: 150))
        XCTAssertEqual(fractional.selection(from: CGPoint(x: 5, y: 6), to: CGPoint(x: 7, y: 10)),
                       CGRect(x: 1, y: 1, width: 4, height: 7))
        XCTAssertEqual(fractional.pixel(at: CGPoint(x: 5, y: 6)), CGRect(x: 1, y: 1, width: 1, height: 1))
        XCTAssertEqual(retina.pixel(at: CGPoint(x: -2, y: 610)), CGRect(x: 0, y: 1199, width: 1, height: 1))
        XCTAssertEqual(retina.pixel(at: CGPoint(x: 800, y: 0)), CGRect(x: 1599, y: 0, width: 1, height: 1))
    }
}
