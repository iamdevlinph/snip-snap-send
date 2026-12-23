import AppKit
import Carbon.HIToolbox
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
    func testRepeatRequiresTheSameDisplayAndBothResolutions() {
        let points = CGSize(width: 800, height: 600)
        let pixels = CGSize(width: 1600, height: 1200)
        let area = FrozenArea(rect: CGRect(x: 7, y: 9, width: 201, height: 151))
        for selection: FrozenArea? in [nil, area] {
            let target = FrozenScreenTarget(id: 42, points: points, pixels: pixels, area: selection)
            XCTAssertTrue(target.matches(id: 42, points: points, pixels: pixels))
            XCTAssertFalse(target.matches(id: 43, points: points, pixels: pixels))
            XCTAssertFalse(target.matches(id: 42, points: points, pixels: points))
            XCTAssertFalse(target.matches(id: 42, points: pixels, pixels: pixels))
            XCTAssertEqual(target.area, selection)
        }
    }

    func testFixedRegionUsesPixelsAndClampsInsteadOfShrinking() {
        let size = CGSize(width: 801, height: 601)
        let area = FrozenArea.fixed(center: CGPoint(x: 1598, y: 0), size: size, in: retina.pixels)
        XCTAssertEqual(area?.rect, CGRect(x: 799, y: 0, width: 801, height: 601))
        XCTAssertNil(FrozenArea.fixed(center: .zero, size: size, in: retina.bounds.size))
        XCTAssertTrue(FrozenArea.validSize(width: 1, height: 32768))
        XCTAssertTrue(FrozenArea.validSize(width: 8000, height: 8000))
        XCTAssertFalse(FrozenArea.validSize(width: 8001, height: 8000))
        XCTAssertFalse(FrozenArea.validSize(width: 0, height: 400))
        XCTAssertFalse(FrozenArea.validSize(width: Int.max, height: Int.max))
    }

    func testFreehandUsesFreshPixelsAndPreservesTransparentExterior() throws {
        let bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        let region = try XCTUnwrap(FrozenArea.freehand([
            CGPoint(x: 10, y: 20), CGPoint(x: 42, y: 20), CGPoint(x: 10, y: 52)
        ]))
        XCTAssertEqual(region.rect, CGRect(x: 10, y: 20, width: 32, height: 32))
        XCTAssertNil(FrozenArea.freehand([.zero, CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 2)]))
        for red: CGFloat in [0, 1] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(red: red, green: 0, blue: 0, alpha: 1)
            context.fill(bounds)
            let frame = try XCTUnwrap(context.makeImage())
            let result = try XCTUnwrap(region.extract(from: frame))
            func sample(_ x: Int, _ y: Int) throws -> NSColor {
                let pixel = try XCTUnwrap(result.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
                return try XCTUnwrap(NSBitmapImageRep(cgImage: pixel).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
            }
            XCTAssertEqual(try sample(4, 4).alphaComponent, 1)
            XCTAssertEqual(try sample(4, 4).redComponent, red, accuracy: 0.05)
            XCTAssertEqual(try sample(24, 24).alphaComponent, 0)
        }
    }

    func testWindowOrderExcludesPanelsTransparentWindowsAndSelf() {
        func info(_ id: Int, _ pid: Int, layer: Int = 0, opacity: Double = 1) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid,
             kCGWindowLayer as String: layer, kCGWindowAlpha as String: opacity,
             kCGWindowBounds as String: ["Width": 640, "Height": 480]]
        }
        let targets = FrozenWindowTarget.ordered([
            info(1, 42), info(2, 11, layer: 3), info(3, 12, opacity: 0),
            info(80, 15), info(4, 14)
        ], excluding: 42)
        XCTAssertEqual(targets, [FrozenWindowTarget(id: 80, pid: 15), FrozenWindowTarget(id: 4, pid: 14)])
        XCTAssertNotEqual(targets.first, FrozenWindowTarget(id: 80, pid: 14))
    }
}

extension FrozenTests {
    func testArrowKeysStepOneImagePixelAndClampAtEdges() {
        let origin = CGPoint(x: 20, y: 10)
        let next = retina.step(from: origin, dx: 1, dy: -1, allowEdge: false)
        XCTAssertEqual(retina.pixel(at: next).origin, CGPoint(x: 41, y: 19))
        let end = CGPoint(x: 800, y: 600)
        XCTAssertEqual(retina.step(from: end, dx: 1, dy: 1, allowEdge: true), end)
        XCTAssertEqual(retina.step(from: end, dx: 1, dy: 1, allowEdge: false), CGPoint(x: 799.5, y: 599.5))
        let odd = FrozenGeometry(bounds: CGRect(x: 0, y: 0, width: 700, height: 400),
                                 pixels: CGSize(width: 992, height: 560))
        var point = CGPoint.zero
        for i in 1...500 {
            point = odd.step(from: point, dx: 1, dy: 1, allowEdge: false)
            XCTAssertEqual(odd.pixel(at: point).origin, CGPoint(x: i, y: i))
        }
    }

    func testLoupeMovesAwayAndPreservesTheCenterPixelAtScreenEdges() {
        let right = FrozenLoupe.frame(in: retina.bounds, pointer: .zero, previous: nil)
        let left = FrozenLoupe.frame(in: retina.bounds, pointer: right.origin, previous: right)
        XCTAssertLessThan(left.maxX, right.minX)
        XCTAssertEqual(FrozenLoupe.frame(in: retina.bounds, pointer: CGPoint(x: 400, y: 200), previous: left), left)
        XCTAssertEqual(FrozenLoupe.frame(in: retina.bounds, pointer: left.origin, previous: left), right)
        let top = FrozenLoupe.sample(pixel: .zero, pixels: retina.pixels, origin: .zero)
        XCTAssertEqual(top.source, CGRect(x: 0, y: 0, width: 7, height: 7))
        XCTAssertEqual(top.destination, CGRect(x: 72, y: 72, width: 84, height: 84))
        let bottom = FrozenLoupe.sample(pixel: CGPoint(x: 1599, y: 1199), pixels: retina.pixels, origin: .zero)
        XCTAssertEqual(bottom.source, CGRect(x: 1593, y: 1193, width: 7, height: 7))
        XCTAssertEqual(bottom.destination, CGRect(x: 0, y: 0, width: 84, height: 84))
    }

    func testPickerConfirmsWithReturnKeypadEnterOrClick() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let size = CGSize(width: 100, height: 100)
            let frame = CGRect(origin: .zero, size: size)
            let window = CaptureWindow(frame: frame)
            XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel))
            XCTAssertTrue(window.canBecomeKey)
            XCTAssertFalse(window.canBecomeMain)
            XCTAssertFalse(window.hidesOnDeactivate)
            defer { NSCursor.setHiddenUntilMouseMoves(false); window.contentView = nil }
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let bitmap = try XCTUnwrap(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // The component-based setFillColor overload implicitly uses device RGB.
            bitmap.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [1, 0, 0, 1])))
            bitmap.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            bitmap.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0, 1, 0, 1])))
            bitmap.fill(CGRect(x: 101, y: 0, width: 1, height: 200))
            let image = try XCTUnwrap(bitmap.makeImage())
            let point = CGPoint(x: 50, y: 50)
            @MainActor func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            }
            @MainActor func key(_ code: Int, _ text: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
                try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: point, modifierFlags: flags,
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)))
            }
            var values: [String] = []
            @MainActor func makeView(_ mode: FrozenCapture.Mode) throws -> FrozenView {
                let view = FrozenView(size: size, image: image, mode: mode, fixed: .zero, windows: []) { result in
                    if case .color(let value) = result { values.append(value) }
                }
                window.contentView = view
                XCTAssertTrue(view.needsPanelToBecomeKey)
                XCTAssertTrue(window.makeFirstResponder(view))
                view.mouseMoved(with: try mouse(.mouseMoved))
                return view
            }
            for confirm in [try key(kVK_Return, "\r"), try key(kVK_ANSI_KeypadEnter, "\u{3}", .numericPad)] {
                let view = try makeView(.color)
                XCTAssertFalse(view.handleKey(try key(kVK_ANSI_C, "c", .command)))
                XCTAssertFalse(view.handleKey(try key(kVK_Space, " ")))
                XCTAssertTrue(view.handleKey(try key(kVK_RightArrow, "")))
                XCTAssertTrue(view.handleKey(confirm))
            }
            XCTAssertEqual(values, ["#00FF00", "#00FF00"])
            let picker = try makeView(.color)
            picker.mouseDown(with: try mouse(.leftMouseDown))
            picker.mouseUp(with: try mouse(.leftMouseUp))
            XCTAssertEqual(values.last, "#FF0000")

            let region = try makeView(.region)
            XCTAssertTrue(region.handleKey(try key(kVK_Return, "\r")))
            XCTAssertTrue(region.selecting)
        }
    }
}
