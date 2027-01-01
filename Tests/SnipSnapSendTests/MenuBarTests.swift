import AppKit
import XCTest
@testable import SnipSnapSend

final class MenuBarTests: XCTestCase {
    @MainActor
    private func withApp(atLogin: Bool, _ test: @MainActor (AppDelegate, NSMenu) throws -> Void) throws {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        let menu = app.mainMenu, windows = app.windowsMenu, services = app.servicesMenu
        let suite = "SnipSnapSend.MenuBar.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let delegate = AppDelegate(defaults: defaults, loginItem: .preview)
        defer {
            for window in app.windows where window.delegate === delegate { window.close() }
            app.windowsMenu = windows
            app.servicesMenu = services
            app.mainMenu = menu
            app.setActivationPolicy(policy)
            defaults.removePersistentDomain(forName: suite)
        }
        // Use the real menus and windows without starting Sparkle, registering
        // global shortcuts, modifying Login Items or requesting screen access.
        delegate.configureWindows(launchedAtLogin: atLogin)
        try test(delegate, XCTUnwrap(app.mainMenu?.items.first?.submenu))
    }

    func testLoginIsWindowlessUntilReopenedAndRedButtonKeepsTheSession() async throws {
        try await withApp(atLogin: true) { delegate, _ in
            let editor = try XCTUnwrap(delegate.workspace.editor)
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
            XCTAssertFalse(editor.hideForCapture())
            XCTAssertNil(editor.existingWindow)
            XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp))
            XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
            let first = try XCTUnwrap(editor.existingWindow)
            XCTAssertTrue(first.isVisible)
            XCTAssertEqual(NSApp.activationPolicy(), .regular)
            let tab = try XCTUnwrap(Samples.make().first)
            delegate.workspace.add(tab)
            first.performClose(nil)
            XCTAssertNil(editor.existingWindow)
            XCTAssertFalse(first.isVisible)
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
            XCTAssertEqual(delegate.workspace.activeID, tab.id)
            delegate.workspace.showEditor()
            let next = try XCTUnwrap(editor.existingWindow)
            XCTAssertFalse(first === next)
            XCTAssertTrue(next.isVisible)
            XCTAssertEqual(delegate.workspace.activeID, tab.id)
            XCTAssertEqual(NSApp.activationPolicy(), .regular)
        }
    }

    func testCommandQClosesAllWindowsAndPreservesDirtyTabsWhileQuitRemainsDistinct() async throws {
        try await withApp(atLogin: false) { delegate, appMenu in
            let editor = try XCTUnwrap(delegate.workspace.editor)
            let first = try XCTUnwrap(editor.existingWindow)
            XCTAssertTrue(first.isVisible)
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
            let quit = try XCTUnwrap(appMenu.item(withTitle: "Quit Snip Snap Send"))
            XCTAssertTrue(quit.keyEquivalent.isEmpty)
            XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
            let close = try XCTUnwrap(appMenu.items.first { $0.keyEquivalent == "q" })
            XCTAssertEqual(close.keyEquivalentModifierMask, .command)
            XCTAssertEqual(close.title, "Close to Menu Bar")
            let image = try XCTUnwrap(Samples.make().first?.original)
            let tab = CaptureTab(image, title: "Unsaved")
            delegate.workspace.add(tab)
            delegate.workspace.showSettings?()
            let about = try XCTUnwrap(appMenu.item(withTitle: "About Snip Snap Send"))
            appMenu.performActionForItem(at: appMenu.index(of: about))
            let visible = NSApp.windows.filter { $0.delegate === delegate && $0.isVisible }
            XCTAssertEqual(visible.count, 3)
            XCTAssertTrue(delegate.validateMenuItem(close))
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: NSApp.keyWindow?.windowNumber ?? 0,
                context: nil, characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
            XCTAssertTrue(try XCTUnwrap(NSApp.mainMenu).performKeyEquivalent(with: event))
            XCTAssertTrue(visible.allSatisfy { !$0.isVisible })
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
            XCTAssertFalse(delegate.validateMenuItem(close))
            XCTAssertNil(editor.existingWindow)
            XCTAssertEqual(delegate.workspace.activeID, tab.id)
            XCTAssertTrue(try XCTUnwrap(delegate.workspace.active).dirty)
            delegate.workspace.showEditor()
            XCTAssertTrue(try XCTUnwrap(editor.existingWindow).isVisible)
            XCTAssertEqual(delegate.workspace.activeID, tab.id)
            XCTAssertTrue(try XCTUnwrap(delegate.workspace.active).dirty)
        }
    }

    func testAddAndEditUseMovableChildPanelsWithSaveAndCancelShortcuts() async throws {
        try await withApp(atLogin: false) { delegate, _ in
            let workspace = delegate.workspace
            let window = try XCTUnwrap(workspace.editor?.existingWindow)
            let tab = try XCTUnwrap(Samples.make().last)
            workspace.add(tab)
            let start = CGPoint(x: 80, y: 430)
            @MainActor func key(_ code: UInt16, in panel: NSPanel, command: Bool = false) throws {
                let char = code == 53 ? "\u{1b}" : "\r"
                panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: command ? .command : [], timestamp: 0, windowNumber: panel.windowNumber,
                    context: nil, characters: char, charactersIgnoringModifiers: char, isARepeat: false, keyCode: code)))
            }
            workspace.editLabel(in: tab.id, at: start, existing: nil)
            defer { workspace.cancelLabel() }
            let add = try XCTUnwrap(workspace.labelRequest)
            let first = try XCTUnwrap(add.panel)
            XCTAssertEqual(first.title, "Add Text Label")
            XCTAssertTrue(first.parent === window)
            XCTAssertTrue(first.isMovable)
            XCTAssertNil(window.attachedSheet)
            add.draft.text = "Meet at Tubod Beach\nFriday at 7 PM"
            first.setFrameOrigin(CGPoint(x: window.frame.midX, y: window.frame.midY))
            XCTAssertEqual(add.preview?.start, start)
            try key(36, in: first, command: true)
            XCTAssertFalse(workspace.busy)
            XCTAssertFalse(first.isVisible)
            let saved = try XCTUnwrap(workspace.active?.selection)
            XCTAssertEqual(saved.text, add.draft.text)
            workspace.editLabel(in: tab.id, at: start, existing: saved)
            let edit = try XCTUnwrap(workspace.labelRequest)
            let second = try XCTUnwrap(edit.panel)
            XCTAssertEqual(second.title, "Edit Text Label")
            XCTAssertEqual(edit.draft, saved)
            edit.draft.text = "Different\ntext"
            edit.draft.ink = .green
            try key(53, in: second)
            XCTAssertFalse(workspace.busy)
            XCTAssertEqual(workspace.active?.edits.marks, [saved])
            workspace.editLabel(in: tab.id, at: start, existing: saved)
            try XCTUnwrap(workspace.labelRequest?.panel).performClose(nil)
            XCTAssertFalse(workspace.busy)
            XCTAssertEqual(workspace.active?.edits.marks, [saved])
        }
    }

    func testLabelWindowOpensAcrossFromItsAnchorAndStaysOnScreen() async {
        await MainActor.run {
            let visible = CGRect(x: -1100, y: 0, width: 1100, height: 760)
            let editor = CGRect(x: -1150, y: -100, width: 1050, height: 720)
            let size = CGSize(width: 392, height: 254)
            for x in [editor.minX + 180, editor.maxX - 180] {
                let origin = LabelPanel.origin(size: size, editor: editor, anchor: CGPoint(x: x, y: 350),
                                               visible: visible)
                let frame = CGRect(origin: origin, size: size)
                XCTAssertTrue(visible.contains(frame))
                XCTAssertEqual(x < editor.midX, frame.midX > editor.midX)
            }
        }
    }

    func testClosingOneWindowRetainsRegularModeUntilTheLastWindowCloses() async throws {
        try await withApp(atLogin: false) { delegate, _ in
            delegate.workspace.showSettings?()
            let settings = try XCTUnwrap(NSApp.windows.first { $0.title == "Settings" && $0.isVisible })
            try XCTUnwrap(delegate.workspace.editor?.existingWindow).performClose(nil)
            XCTAssertEqual(NSApp.activationPolicy(), .regular)
            XCTAssertTrue(settings.isVisible)
            settings.performClose(nil)
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
            XCTAssertNil(delegate.workspace.editor?.existingWindow)
        }
    }

    func testCapturingInBackgroundStaysWindowlessUntilForegroundCapture() async throws {
        try await withApp(atLogin: false) { delegate, _ in
            let workspace = delegate.workspace
            let editor = try XCTUnwrap(workspace.editor)
            let image = try XCTUnwrap(Samples.make().first?.original)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            workspace.keepWorkingAfterCapture = true
            let hid = editor.hideForCapture()
            XCTAssertTrue(hid)
            workspace.receiveScreenshot(image, at: Date(), wasVisibleHere: hid, pasteboard: board)
            XCTAssertNil(editor.existingWindow)
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
            workspace.receiveScreenshot(image, at: Date(), wasVisibleHere: false, pasteboard: board)
            XCTAssertNil(editor.existingWindow)
            workspace.keepWorkingAfterCapture = false
            workspace.receiveScreenshot(image, at: Date(), wasVisibleHere: false, pasteboard: board)
            XCTAssertEqual(workspace.tabs.count, 3)
            XCTAssertTrue(try XCTUnwrap(editor.existingWindow).isVisible)
            XCTAssertEqual(NSApp.activationPolicy(), .regular)
        }
    }
}
