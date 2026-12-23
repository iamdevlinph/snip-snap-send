import Carbon.HIToolbox
import AppKit
import XCTest
@testable import SnipSnapSend

final class HotKeyTests: XCTestCase {
    private func suite() throws -> UserDefaults {
        let name = "SnipSnapSend.Tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testEachModeHasADistinctDefault() throws {
        let values = CaptureBindings(defaults: try suite())
        let expected: [FrozenCapture.Mode: String] = [
            .region: "R", .repeatLast: "L", .activeScreen: "S", .display: "D",
            .activeWindow: "W", .color: "P", .window: "O", .fixed: "F", .freehand: "H"
        ]
        XCTAssertEqual(values.keys.count, FrozenCapture.Mode.allCases.count)
        XCTAssertEqual(Set(values.keys.values.map(\.chord)).count, expected.count)
        for (mode, label) in expected {
            XCTAssertEqual(values[mode]?.display, "⌃⌥⌘" + label)
            XCTAssertEqual(values[mode]?.isAllowed, true)
        }
    }

    func testSafeKeysAndStandardShortcuts() {
        func allowed(_ code: Int, _ flags: CaptureModifiers) -> Bool {
            CaptureShortcut(code: code, modifiers: flags, label: "Key").isAllowed
        }
        XCTAssertFalse(allowed(kVK_ANSI_R, []))
        XCTAssertFalse(allowed(kVK_ANSI_R, .shift))
        XCTAssertTrue(allowed(kVK_ANSI_R, [.command, .shift]))
        XCTAssertFalse(allowed(kVK_ANSI_R, .command))
        XCTAssertFalse(allowed(kVK_ANSI_Q, .command))
        XCTAssertFalse(allowed(kVK_ANSI_C, .command))
        XCTAssertFalse(allowed(kVK_ANSI_K, .command))
        XCTAssertFalse(allowed(kVK_ANSI_LeftBracket, [.command, .shift]))
        XCTAssertFalse(allowed(kVK_ANSI_RightBracket, [.command, .shift]))
        XCTAssertFalse(allowed(kVK_Space, .command))
        XCTAssertFalse(allowed(kVK_Escape, .control))
        XCTAssertTrue(allowed(kVK_ANSI_R, .control))
        XCTAssertTrue(allowed(kVK_ANSI_R, .option))
        XCTAssertTrue(allowed(kVK_F14, []))
        XCTAssertTrue(allowed(kVK_F12, .command))
    }

    func testEditorRegionShortcutCanBeAssignedGloballyAndRestored() throws {
        let defaults = try suite()
        var bindings = CaptureBindings(defaults: defaults)
        let key = CaptureShortcut(code: kVK_ANSI_R, modifiers: [.command, .shift], label: "R")
        XCTAssertNil(bindings.conflict(key, for: .region))
        XCTAssertEqual(bindings.conflict(key, for: .display), .region)
        bindings.set(key, for: .region)
        try bindings.save(to: defaults)
        let restored = CaptureBindings(defaults: defaults)
        XCTAssertEqual(restored[.region]?.display, "⇧⌘R")
        XCTAssertEqual(restored[.display], CaptureBindings.standard(.display))
    }

    func testPersistenceClearingAndReset() throws {
        let store = try suite()
        let custom = CaptureShortcut(code: kVK_F14, modifiers: [], label: "F14")
        var settings = CaptureBindings(defaults: store)
        settings.set(custom, for: .region)
        settings.set(nil, for: .display)
        try settings.save(to: store)
        var loaded = CaptureBindings(defaults: store)
        XCTAssertEqual(loaded[.region], custom)
        XCTAssertNil(loaded[.display])
        XCTAssertEqual(loaded[.color], CaptureBindings.standard(.color))
        loaded.reset()
        try loaded.save(to: store)
        XCTAssertEqual(CaptureBindings(defaults: store)[.display], CaptureBindings.standard(.display))
        XCTAssertEqual(CaptureBindings(defaults: store)[.region], CaptureBindings.standard(.region))
    }

    func testDuplicatePhysicalKeyAndInvalidAssignmentsKeepOldShortcut() throws {
        var settings = CaptureBindings(defaults: try suite())
        let duplicate = CaptureShortcut(code: kVK_ANSI_R, modifiers: [.control, .option, .command], label: "Other")
        XCTAssertEqual(settings.conflict(duplicate, for: .display), .region)
        XCTAssertNil(settings.conflict(duplicate, for: .region))
        settings.set(duplicate, for: .display)
        XCTAssertEqual(settings[.display], CaptureBindings.standard(.display))
        settings.set(CaptureShortcut(code: kVK_ANSI_A, modifiers: [], label: "A"), for: .display)
        XCTAssertEqual(settings[.display], CaptureBindings.standard(.display))
    }

    func testPixelDimensionsPersistAsIntegersAndRejectOversizedImages() throws {
        let store = try suite()
        try XCTUnwrap(CaptureDimensions("800", "600")).save(to: store)
        XCTAssertEqual(store.integer(forKey: "fixedWidth"), 800)
        XCTAssertEqual(store.integer(forKey: "fixedHeight"), 600)
        XCTAssertNotNil(CaptureDimensions("1", "32768"))
        XCTAssertNotNil(CaptureDimensions("8000", "8000"))
        XCTAssertNil(CaptureDimensions("8000", "8001"))
        XCTAssertNil(CaptureDimensions("32769", "1"))
        XCTAssertNil(CaptureDimensions("0", "400"))
        XCTAssertNil(CaptureDimensions("400", ""))
        XCTAssertNil(CaptureDimensions("500", "6x"))
    }

    func testLegacyPickerBindingIsIgnoredWithoutResettingGlobalShortcuts() throws {
        let store = try suite()
        let pick = CaptureShortcut(code: kVK_F13, modifiers: [], label: "F13")
        let oldCopy = CaptureShortcut(code: kVK_F14, modifiers: [], label: "F14")
        let legacy = ["color": pick, "picker.copy": oldCopy]
        store.set(try JSONEncoder().encode(legacy), forKey: "captureShortcuts.v1")

        var bindings = CaptureBindings(defaults: store)
        XCTAssertEqual(bindings.keys, ["color": pick])
        XCTAssertNil(bindings.conflict(oldCopy, for: .region))
        bindings.set(oldCopy, for: .region)
        try bindings.save(to: store)
        let data = try XCTUnwrap(store.data(forKey: "captureShortcuts.v1"))
        let saved = try JSONDecoder().decode([String: CaptureShortcut].self, from: data)
        XCTAssertEqual(saved, ["color": pick, "region": oldCopy])
    }

    func testDelayResetsOnlyAfterSuccessfulScreenshotWhenEnabled() throws {
        let store = try suite()
        var options = CaptureOptions(defaults: store)
        XCTAssertTrue(options.resetDelay)
        XCTAssertFalse(options.includePointer)
        options.delay = 5
        XCTAssertEqual(options.waitTime(for: .color), 0)
        XCTAssertEqual(options.waitTime(for: .repeatLast), 5)
        options.complete(.color("#FFFFFF"))
        options.complete(.cancelled)
        options.complete(.failure("No screen"))
        XCTAssertEqual(options.delay, 5)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let shot = FrozenCapture.Outcome.screenshot(try XCTUnwrap(context.makeImage()), Date())
        options.complete(shot)
        XCTAssertEqual(options.delay, 0)
        options.delay = 3
        options.resetDelay = false
        options.includePointer = true
        options.complete(shot)
        XCTAssertEqual(options.delay, 3)
        options.save(to: store)
        let restored = CaptureOptions(defaults: store)
        XCTAssertEqual(restored.delay, 0)
        XCTAssertFalse(restored.resetDelay)
        XCTAssertTrue(restored.includePointer)
    }
}
