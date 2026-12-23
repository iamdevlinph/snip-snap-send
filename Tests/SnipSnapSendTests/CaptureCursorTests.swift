import AppKit
import XCTest
@testable import SnipSnapSend

final class CaptureCursorTests: XCTestCase {
    @MainActor
    private func withPanel(_ test: @MainActor (CaptureWindow, FrozenView) throws -> Void) throws {
        _ = NSApplication.shared
        let size = CGSize(width: 400, height: 300)
        let frame = CGRect(x: NSEvent.mouseLocation.x - 200, y: NSEvent.mouseLocation.y - 150,
                           width: size.width, height: size.height)
        let panel = CaptureWindow(frame: frame)
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(gray: 0, alpha: 1)
        bitmap.fill(CGRect(origin: .zero, size: size))
        let view = FrozenView(size: size, image: try XCTUnwrap(bitmap.makeImage()), mode: .region,
                              fixed: .zero, windows: [], copyShortcut: nil) { _ in }
        panel.contentView = view
        let original = NSCursor.current
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
            original.set()
        }
        try test(panel, view)
    }

    func testCrosshairRecoversOnEntryMovementAndDragOnlyWhileSelecting() async throws {
        try await withPanel { panel, view in
            panel.orderFrontRegardless()
            XCTAssertTrue(view.trackingAreas.contains {
                $0.options.contains([.cursorUpdate, .activeInKeyWindow]) && !$0.options.contains(.activeAlways)
            })
            let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: 200, y: 150),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0))
            for handler in [view.cursorUpdate(with:), view.mouseEntered(with:), view.mouseMoved(with:),
                            view.mouseDown(with:), view.mouseDragged(with:)] {
                NSCursor.arrow.set()
                handler(move)
                XCTAssertEqual(NSCursor.current, .crosshair)
            }
            NSCursor.arrow.set()
            panel.ignoresMouseEvents = true
            view.mouseMoved(with: move)
            XCTAssertEqual(NSCursor.current, .arrow)
            panel.ignoresMouseEvents = false
            panel.orderOut(nil)
            view.cursorUpdate(with: move)
            XCTAssertEqual(NSCursor.current, .arrow)
        }
    }

    func testOffSpaceFallbackDrawsAndMovesCrosshairOnFrozenFrame() async throws {
        try await withPanel { panel, view in
            view.useOverlayCrosshair()
            @MainActor func draw(at x: CGFloat) throws -> NSBitmapImageRep {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: x, y: 150),
                    modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 0, pressure: 0))
                view.mouseMoved(with: event)
                let pixels = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: pixels)
                return pixels
            }
            func bright(_ image: NSBitmapImageRep, near x: Int) -> Bool {
                let centerX = x * image.pixelsWide / 400
                let centerY = image.pixelsHigh / 2
                return ((centerY - 2)...(centerY + 2)).contains { y in
                    (image.colorAt(x: centerX, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.2
                }
            }
            let first = try draw(at: 100)
            XCTAssertTrue(bright(first, near: 108))
            XCTAssertFalse(bright(first, near: 208))
            let second = try draw(at: 200)
            XCTAssertFalse(bright(second, near: 108))
            XCTAssertTrue(bright(second, near: 208))
        }
    }
}
