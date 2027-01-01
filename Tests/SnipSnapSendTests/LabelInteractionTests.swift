import AppKit
import XCTest
import SwiftUI
@testable import SnipSnapSend

final class LabelInteractionTests: XCTestCase {
    @MainActor
    func testNativePanelTyping() async throws {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        let menu = app.mainMenu, windows = app.windowsMenu, services = app.servicesMenu
        let suite = "SnipSnapSend.PanelReview.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let delegate = AppDelegate(defaults: defaults, loginItem: .preview)
        let workspace = delegate.workspace
        defer {
            workspace.cancelLabel()
            for window in app.windows where window.delegate === delegate { window.close() }
            app.windowsMenu = windows
            app.servicesMenu = services
            app.mainMenu = menu
            app.setActivationPolicy(policy)
            defaults.removePersistentDomain(forName: suite)
        }
        delegate.configureWindows(launchedAtLogin: false)
        let editor = try XCTUnwrap(workspace.editor?.existingWindow)
        editor.appearance = NSAppearance(named: .aqua)
        editor.setContentSize(CGSize(width: 1000, height: 620))
        editor.center()
        let samples = Samples.make()
        for tab in samples { workspace.add(tab) }
        let night = try XCTUnwrap(workspace.active)
        workspace.change { $0.tool = .text; $0.ink = .gold; $0.fontSize = 48 }
        try await Task.sleep(for: .milliseconds(350))
        let point = CGPoint(x: 80, y: 460)
        workspace.editLabel(in: night.id, at: point, existing: nil)
        let request = try XCTUnwrap(workspace.labelRequest)
        let panel = try XCTUnwrap(request.panel)
        panel.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(450))
        print("PANEL initial",panel.frame, "key", panel.isKeyWindow, "first",String(describing:panel.firstResponder.map {type(of:$0)}))
        try capture(panel, name: "Empty")
        let editorText = try XCTUnwrap(panel.firstResponder as? NSTextView)
        editorText.insertText("Meet at Tubod Beach", replacementRange: editorText.selectedRange())
        try await Task.sleep(for: .milliseconds(100))
        try send(panel, 36)
        try await Task.sleep(for: .milliseconds(100))
        editorText.insertText("Friday at 7 PM", replacementRange: editorText.selectedRange())
        try await Task.sleep(for: .milliseconds(400))
        let expected="Meet at Tubod Beach\nFriday at 7 PM"
        XCTAssertEqual(request.draft.text, expected)
        XCTAssertEqual(request.preview?.text, expected)
        XCTAssertTrue(workspace.active?.edits.marks.isEmpty == true)
        print("PANEL add", panel.frame, editor.frame, String(describing:request.preview?.bounds))
        try capture(editor, name: "Add")
        try capture(panel, name: "AddWindow")
        try send(panel,36, .command)
        try await Task.sleep(for: .milliseconds(250))
        let saved = try XCTUnwrap(workspace.active?.selection)
        XCTAssertEqual(saved.text,expected)
        workspace.editLabel(in: night.id, at: point, existing: saved)
        let editing = try XCTUnwrap(workspace.labelRequest)
        let second = try XCTUnwrap(editing.panel)
        second.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(350))
        let again = try XCTUnwrap(second.firstResponder as? NSTextView)
        XCTAssertEqual(again.string,expected)
        again.selectAll(nil)
        again.insertText("Meet at the pier", replacementRange: again.selectedRange())
        try send(second, 36)
        again.insertText("Saturday at 6 PM", replacementRange: again.selectedRange())
        editing.draft.ink = .violet
        editing.draft.fontSize = 40
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertEqual(editing.preview?.text,"Meet at the pier\nSaturday at 6 PM")
        let preview = try XCTUnwrap(editing.preview)
        var moved = preview
        moved.start.x += 100
        moved.end.x += 100
        editing.draft = moved
        try await Task.sleep(for: .milliseconds(320))
        try capture(editor, name: "Edit")
        try capture(second, name: "EditWindow")
        again.selectAll(nil)
        again.insertText(String(repeating: "Test\n", count: 60), replacementRange: again.selectedRange())
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(editing.preview)
        try capture(second, name: "Oversize")
        try send(second,36,.command)
        XCTAssertTrue(workspace.busy)
        try send(second,53)
        XCTAssertFalse(workspace.busy)
        XCTAssertEqual(workspace.active?.edits.marks, [saved])
        workspace.editLabel(in: night.id, at: point, existing: saved)
        let restored = try XCTUnwrap(workspace.labelRequest)
        let third = try XCTUnwrap(restored.panel)
        try await Task.sleep(for: .milliseconds(300))
        let final = try XCTUnwrap(third.firstResponder as? NSTextView)
        final.setSelectedRange(NSRange(location: final.string.utf16.count, length: 0))
        try send(third,36)
        final.insertText("Bring a flashlight", replacementRange: final.selectedRange())
        try await Task.sleep(for: .milliseconds(250))
        try send(third,36,.command)
        XCTAssertFalse(workspace.busy)
        XCTAssertEqual(workspace.active?.selection?.text,expected+"\nBring a flashlight")
        workspace.undo()
        XCTAssertEqual(workspace.active?.edits.marks,[saved])
    }

    @MainActor private func send(_ panel: NSPanel, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        let s = code == 53 ? "\u{1b}" : "\r"
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context:nil,
            characters:s, charactersIgnoringModifiers:s, isARepeat:false, keyCode:code))
        panel.sendEvent(key)
    }

    @MainActor private func capture(_ window: NSWindow, name: String) throws {
        let view = try XCTUnwrap(window.contentView)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let folder=URL(fileURLWithPath:try XCTUnwrap(ProcessInfo.processInfo.environment["RUNNER_TEMP"]))
        try data.write(to:folder.appendingPathComponent(name+".png"))
        print("PANEL view",name,view.bounds,data.count)
    }
}
