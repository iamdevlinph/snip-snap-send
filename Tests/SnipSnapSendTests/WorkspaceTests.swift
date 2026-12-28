import XCTest
import AppKit
import SwiftUI
@testable import SnipSnapSend

final class WorkspaceTests: XCTestCase {
    func testCanvasClickDragAndDoubleClickUseImageCoordinatesForText() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            var tab = CaptureTab(try Self.image(), title: "Click")
            tab.tool = .text
            var edited: Mark?
            var clicked: CGPoint?
            var moved: Mark?
            let view = CanvasView(tab: tab, onSelect: { _ in }, onCommit: { moved = $0 },
                                  onDelete: {}, onEditText: { clicked = $0; edited = $1 })
            let surface = CanvasView.Surface(view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = surface
            defer { window.close() }
            @MainActor func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: clicks, pressure: 0))
            }
            surface.mouseDown(with: try mouse(.leftMouseDown, 40, 160))
            XCTAssertNil(edited)
            let point = try XCTUnwrap(clicked)
            XCTAssertEqual(point, CGPoint(x: 20, y: 20))
            try tab.apply(Mark(tool: .text, start: point, end: point, ink: .gold, width: 0, text: "A", fontSize: 16))
            let selected = CanvasView(tab: tab, onSelect: view.onSelect, onCommit: view.onCommit,
                                  onDelete: view.onDelete, onEditText: view.onEditText)
            surface.update(selected)
            surface.mouseDown(with: try mouse(.leftMouseDown, 54, 146, clicks: 2))
            XCTAssertEqual(edited?.id, tab.selection?.id)
            surface.mouseDown(with: try mouse(.leftMouseDown, 54, 146))
            surface.mouseDragged(with: try mouse(.leftMouseDragged, 74, 136))
            surface.mouseUp(with: try mouse(.leftMouseUp, 74, 136))
            XCTAssertEqual(moved?.start, CGPoint(x: 30, y: 25))
            XCTAssertEqual(moved?.bounds.size, tab.selection?.bounds.size)
        }
    }

    func testLabelsCanBeCancelledAndEditedBeforeCombining() async throws {
        try await MainActor.run {
            let workspace = Workspace()
            let tab = CaptureTab(try Self.image(), title: "First", fromFile: true)
            workspace.add(tab)
            let point = CGPoint(x: 8, y: 12)
            workspace.editLabel(in: tab.id, at: point, existing: nil)
            XCTAssertTrue(workspace.busy)
            workspace.labelRequest = nil
            XCTAssertFalse(try XCTUnwrap(workspace.active).dirty)
            workspace.editLabel(in: tab.id, at: point, existing: nil)
            var label = try XCTUnwrap(workspace.labelRequest?.mark)
            label.text = "Here"
            label.fontSize = 16
            label.ink = .blue
            workspace.saveLabel(label)
            XCTAssertFalse(workspace.busy)
            XCTAssertEqual(workspace.active?.tool, .select)
            let first = try XCTUnwrap(workspace.active?.selection)
            workspace.editLabel(in: tab.id, at: point, existing: first)
            label = try XCTUnwrap(workspace.labelRequest?.mark)
            label.text = "Start"
            workspace.saveLabel(label)
            XCTAssertEqual(workspace.active?.edits.marks.count, 1)
            XCTAssertEqual(workspace.active?.selection?.text, "Start")
            workspace.add(CaptureTab(tab.original, title: "Second"))
            workspace.combine()
            let sources = try XCTUnwrap(workspace.request?.sources)
            let combined = try CombineLayout(sources, direction: .vertical, gap: 0).render()
            let pixel = try XCTUnwrap(combined.cropping(to: CGRect(x: 11, y: 16, width: 1, height: 1)))
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: pixel).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(color.blueComponent, color.redComponent)
            workspace.request = nil
            workspace.addCombined(combined)
            XCTAssertTrue(try XCTUnwrap(workspace.active).edits.marks.isEmpty)
            workspace.activate(tab.id)
            workspace.undo()
            XCTAssertEqual(workspace.active?.edits.marks, [first])
        }
    }

    func testCaptureOnAnotherSpaceReusesEditorContentAndTabHistory() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let workspace = Workspace()
            let image = try Self.image()
            var first = CaptureTab(image, title: "First")
            try first.apply(Mark(tool: .crop, start: .zero, end: CGPoint(x: 75, y: 50),
                                 ink: .gold, width: 4))
            workspace.add(first)

            let host = NSHostingView(rootView: WorkspaceView(workspace: workspace))
            host.sizingOptions = []
            let editor = EditorWindowController(content: host)
            workspace.editor = editor
            defer { editor.window.close() }
            let original = editor.window
            let delegate = TestWindowDelegate()
            original.delegate = delegate
            let size = original.contentMinSize
            original.setContentSize(NSSize(width: 920, height: 560))
            let frame = original.frame

            original.orderFrontRegardless()
            let hidEditor = editor.hideForCapture()
            XCTAssertTrue(hidEditor)
            XCTAssertFalse(original.isVisible)
            editor.prepareForScreenshot(wasVisibleHere: hidEditor)
            XCTAssertTrue(editor.window === original)
            let next = CaptureTab(image, title: "New screenshot")
            workspace.add(next)
            editor.prepareForScreenshot(wasVisibleHere: false)

            XCTAssertFalse(editor.window === original)
            XCTAssertNil(original.delegate)
            XCTAssertFalse(original.contentView === host)
            XCTAssertTrue(editor.window.contentView === host)
            XCTAssertTrue(editor.window.delegate === delegate)
            XCTAssertEqual(editor.window.frame.size, frame.size)
            XCTAssertEqual(editor.window.contentMinSize, size)
            XCTAssertFalse(editor.window.collectionBehavior.contains(.canJoinAllSpaces))
            XCTAssertEqual(workspace.activeID, next.id)
            XCTAssertEqual(workspace.tabs.count, 2)
            workspace.activate(first.id)
            XCTAssertEqual(workspace.active?.rendered.width, 75)
            workspace.undo()
            XCTAssertEqual(workspace.active?.rendered.width, 160)
        }
    }

    func testScreenshotAfterClosingEditorReopensInFreshWindowWithPreviousEdits() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let suite = "SnipSnapSend.ClosedEditor.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let workspace = Workspace(defaults: defaults)
            let image = try Self.image()
            var first = CaptureTab(image, title: "First")
            try first.apply(Mark(tool: .crop, start: .zero, end: CGPoint(x: 75, y: 50),
                                 ink: .gold, width: 4))
            workspace.add(first)
            let host = NSHostingView(rootView: WorkspaceView(workspace: workspace))
            host.sizingOptions = []
            let editor = EditorWindowController(content: host)
            workspace.editor = editor
            defer { editor.window.close() }
            let original = editor.window
            let delegate = TestWindowDelegate()
            original.delegate = delegate
            original.orderFrontRegardless()
            XCTAssertTrue(original.isVisible)
            original.close()
            editor.willClose(original)
            XCTAssertNil(editor.existingWindow)
            let hidEditor = editor.hideForCapture()
            XCTAssertFalse(hidEditor)
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            workspace.receiveScreenshot(image, at: Date(), wasVisibleHere: hidEditor, pasteboard: pasteboard)
            XCTAssertFalse(editor.window === original)
            XCTAssertFalse(original.isVisible)
            XCTAssertTrue(editor.window.isVisible)
            XCTAssertTrue(editor.window.isOnActiveSpace)
            XCTAssertTrue(editor.window.collectionBehavior.contains(.moveToActiveSpace))
            XCTAssertTrue(editor.window.contentView === host)
            XCTAssertTrue(editor.window.delegate === delegate)
            XCTAssertEqual(workspace.tabs.count, 2)
            XCTAssertEqual(workspace.active?.title, "Capture 1")
            workspace.activate(first.id)
            XCTAssertEqual(workspace.active?.rendered.width, 75)
            workspace.undo()
            XCTAssertEqual(workspace.active?.rendered.width, 160)
        }
    }

    func testEditorAlreadyOnEverySpaceKeepsItsWindow() async {
        await MainActor.run {
            _ = NSApplication.shared
            let editor = EditorWindowController(content: NSView())
            let original = editor.window
            defer { editor.window.close() }
            original.collectionBehavior = [.canJoinAllSpaces]
            editor.prepareForScreenshot(wasVisibleHere: false)
            XCTAssertTrue(editor.window === original)
        }
    }

    func testBackgroundCapturesKeepEditorHiddenAndRespectClipboardChoice() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let suite = "SnipSnapSend.Background.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let workspace = Workspace(defaults: defaults)
            workspace.keepWorkingAfterCapture = true
            let editor = EditorWindowController(content: NSView())
            workspace.editor = editor
            defer { editor.window.close() }
            let original = editor.window
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            XCTAssertTrue(pasteboard.setString("Keep this", forType: .string))
            var confirmations: [String] = []
            workspace.onStatusMessage = { confirmations.append($0) }

            let image = try Self.image()
            workspace.receiveScreenshot(image, at: Date(), wasVisibleHere: false, pasteboard: pasteboard)
            XCTAssertTrue(editor.window === original)
            XCTAssertFalse(original.isVisible)
            XCTAssertEqual(pasteboard.string(forType: .string), "Keep this")
            let first = try XCTUnwrap(workspace.active)
            XCTAssertTrue(first.dirty)
            workspace.change { tab in
                try tab.apply(Mark(tool: .crop, start: .zero, end: CGPoint(x: 75, y: 50),
                                   ink: .gold, width: 4))
            }

            workspace.autoCopy = true
            workspace.receiveScreenshot(image, at: Date(), wasVisibleHere: true, pasteboard: pasteboard)
            XCTAssertTrue(editor.window === original)
            XCTAssertFalse(original.isVisible)
            XCTAssertEqual(workspace.tabs.count, 2)
            XCTAssertEqual(workspace.activeID, workspace.tabs.last?.id)
            XCTAssertTrue(workspace.tabs[0].canUndo)
            XCTAssertEqual(workspace.tabs[0].rendered.width, 75)
            let bytes = try XCTUnwrap(pasteboard.data(forType: .png))
            XCTAssertEqual(NSBitmapImageRep(data: bytes)?.pixelsWide, 160)
            XCTAssertEqual(confirmations, ["✓ Capture 1", "✓ Capture 2"])
            workspace.combine()
            XCTAssertEqual(workspace.request?.sources.map { $0.image.width }, [75, 160])
        }
    }

    func testCapturePreferencesAreIndependentAcrossRelaunchAndShortcutReset() async throws {
        try await MainActor.run {
            let suite = "SnipSnapSend.Settings.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            XCTAssertFalse(Workspace(defaults: defaults).autoCopy)
            defaults.set(true, forKey: "copyOnCapture") // Existing v0.2.0 preference
            let workspace = Workspace(defaults: defaults)
            XCTAssertTrue(workspace.autoCopy)
            XCTAssertFalse(workspace.keepWorkingAfterCapture)
            let hotKeys = CaptureHotKeys(defaults: defaults)
            let settings = CaptureSettingsView(hotKeys: hotKeys, workspace: workspace, loginItem: .preview)
            settings.workspace.keepWorkingAfterCapture = true
            hotKeys.reset()
            XCTAssertTrue(Workspace(defaults: defaults).autoCopy)
            XCTAssertTrue(Workspace(defaults: defaults).keepWorkingAfterCapture)
            settings.workspace.autoCopy = false
            XCTAssertFalse(workspace.autoCopy)
            XCTAssertFalse(Workspace(defaults: defaults).autoCopy)
            XCTAssertTrue(Workspace(defaults: defaults).keepWorkingAfterCapture)
            settings.workspace.keepWorkingAfterCapture = false
            XCTAssertFalse(Workspace(defaults: defaults).keepWorkingAfterCapture)
        }
    }

    private static func image() throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 160, height: 100,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
        return try XCTUnwrap(context.makeImage())
    }

    func testTabsHaveIndependentHistoryAndCombineUsesCurrentEdits() async throws {
        try await MainActor.run {
            let workspace = Workspace()
            let image = try Self.image()
            let first = CaptureTab(image, title: "First")
            let second = CaptureTab(image, title: "Second")
            workspace.add(first)
            workspace.change { tab in
                try tab.apply(Mark(tool: .crop, start: CGPoint(x: 0, y: 0),
                                   end: CGPoint(x: 75, y: 50), ink: .gold, width: 4))
                tab.zoom = 2
            }
            workspace.add(second)
            XCTAssertEqual(workspace.activeID, second.id)
            XCTAssertFalse(try XCTUnwrap(workspace.active).canUndo)
            workspace.change(first.id) { $0.tool = .blur } // stale callback from an inactive tab
            XCTAssertEqual(workspace.active?.tool, .arrow)
            workspace.cycle(-1)
            XCTAssertEqual(workspace.active?.zoom, 2)
            workspace.undo()
            XCTAssertEqual(workspace.active?.rendered.width, 160)
            workspace.redo()
            XCTAssertEqual(workspace.active?.rendered.width, 75)
            workspace.combine()
            let sources = try XCTUnwrap(workspace.request?.sources)
            XCTAssertEqual(sources.map { $0.image.width }, [75, 160])
            let merged = try CombineLayout(sources, direction: .vertical, gap: 12).render()
            workspace.addCombined(merged)
            workspace.request = nil
            XCTAssertEqual(workspace.tabs.count, 3)
            XCTAssertEqual(workspace.active?.rendered.height, 162)
            XCTAssertEqual(workspace.activeID, workspace.tabs.last?.id)
            workspace.activate(first.id)
            workspace.undo()
            XCTAssertEqual(workspace.tabs[0].rendered.height, 100)
            XCTAssertEqual(workspace.tabs[2].rendered.height, 162)
        }
    }

    func testCleanStateTracksUndoRedoAndClosedTabFallback() async throws {
        try await MainActor.run {
            let workspace = Workspace()
            var tab = CaptureTab(try Self.image(), title: "Editable", fromFile: true)
            XCTAssertFalse(tab.dirty)
            try tab.apply(Mark(tool: .step, start: CGPoint(x: 60, y: 45),
                               end: CGPoint(x: 60, y: 45), ink: .green, width: 4, number: 1))
            XCTAssertTrue(tab.dirty)
            tab.markSaved()
            try tab.undo()
            XCTAssertTrue(tab.dirty)
            try tab.redo()
            XCTAssertFalse(tab.dirty)
            workspace.add(tab)
            workspace.add(CaptureTab(tab.original, title: "Other", fromFile: true))
            workspace.closeActive()
            XCTAssertEqual(workspace.activeID, tab.id)
            workspace.closeActive()
            XCTAssertNil(workspace.activeID)
        }
    }
}

private final class TestWindowDelegate: NSObject, NSWindowDelegate {}
