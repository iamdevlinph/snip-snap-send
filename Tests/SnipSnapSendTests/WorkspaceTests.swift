import XCTest
import AppKit
@testable import SnipSnapSend

final class WorkspaceTests: XCTestCase {
    func testOnlyScreenshotPresentationFollowsTheActiveSpace() async {
        await MainActor.run {
            _ = NSApplication.shared
            let workspace = Workspace()
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 240),
                                  styleMask: .titled, backing: .buffered, defer: false)
            workspace.window = window
            window.collectionBehavior = [.fullScreenPrimary]
            let original = window.collectionBehavior

            workspace.prepareEditorForPresentation(afterCapture: false)
            XCTAssertEqual(window.collectionBehavior, original)
            workspace.prepareEditorForPresentation(afterCapture: true)
            XCTAssertEqual(window.collectionBehavior, original.union(.moveToActiveSpace))
            workspace.finishEditorMove()
            XCTAssertEqual(window.collectionBehavior, original)

            // A normal reopen must also clear a move if activation was declined.
            workspace.prepareEditorForPresentation(afterCapture: true)
            workspace.prepareEditorForPresentation(afterCapture: false)
            XCTAssertEqual(window.collectionBehavior, original)

            for existing in [NSWindow.CollectionBehavior.canJoinAllSpaces, .moveToActiveSpace] {
                window.collectionBehavior = existing
                workspace.prepareEditorForPresentation(afterCapture: true)
                XCTAssertEqual(window.collectionBehavior, existing)
                workspace.finishEditorMove()
                XCTAssertEqual(window.collectionBehavior, existing)
            }
        }
    }

    func testSettingsPreserveCopyAfterCaptureAcrossRelaunchAndShortcutReset() async throws {
        try await MainActor.run {
            let suite = "SnipSnapSend.Settings.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            XCTAssertFalse(Workspace(defaults: defaults).autoCopy)
            defaults.set(true, forKey: "copyOnCapture") // Existing v0.2.0 preference
            let workspace = Workspace(defaults: defaults)
            XCTAssertTrue(workspace.autoCopy)
            let hotKeys = CaptureHotKeys(defaults: defaults)
            let settings = CaptureSettingsView(hotKeys: hotKeys, workspace: workspace)
            hotKeys.reset()
            XCTAssertTrue(Workspace(defaults: defaults).autoCopy)
            settings.workspace.autoCopy = false
            XCTAssertFalse(workspace.autoCopy)
            XCTAssertFalse(Workspace(defaults: defaults).autoCopy)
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
