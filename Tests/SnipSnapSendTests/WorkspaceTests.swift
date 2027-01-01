import XCTest
import AppKit
import SwiftUI
@testable import SnipSnapSend

final class WorkspaceTests: XCTestCase {
    func testCloseScopesUseClickedTabAndKeepSurvivingSelection() async throws {
        try await MainActor.run {
            let workspace = Workspace()
            let image = try Self.image()
            let tabs = ["A", "B", "C", "D", "E"].map { CaptureTab(image, title: $0, fromFile: true) }
            for tab in tabs { workspace.add(tab) }
            workspace.change { $0.zoom = 2 }
            workspace.close(tabs[0].id, scope: .left)
            workspace.close(tabs[4].id, scope: .right)
            workspace.close(UUID(), scope: .others)
            workspace.combine()
            workspace.close(tabs[2].id, scope: .others)
            workspace.request = nil
            XCTAssertEqual(workspace.tabs.map(\.id), tabs.map(\.id))

            workspace.close(tabs[2].id, scope: .left)
            XCTAssertEqual(workspace.tabs.map(\.title), ["C", "D", "E"])
            XCTAssertEqual(workspace.activeID, tabs[4].id)
            XCTAssertEqual(workspace.active?.zoom, 2)
            workspace.close(tabs[3].id, scope: .right)
            XCTAssertEqual(workspace.tabs.map(\.title), ["C", "D"])
            XCTAssertEqual(workspace.activeID, tabs[3].id)
            workspace.close(tabs[2].id, scope: .others)
            workspace.close(tabs[2].id, scope: .others)
            XCTAssertEqual(workspace.tabs.map(\.title), ["C"])
            XCTAssertEqual(workspace.activeID, tabs[2].id)
            workspace.add(tabs[0])
            workspace.close(tabs[2].id)
            XCTAssertEqual(workspace.tabs.map(\.title), ["A"])
            XCTAssertEqual(workspace.activeID, tabs[0].id)
        }
    }

    func testCloseBatchConfirmsOnlyUnsavedTargetsAndCancellationKeepsAllTabs() async throws {
        try await MainActor.run {
            let workspace = Workspace()
            let image = try Self.image()
            let tabs = [CaptureTab(image, title: "First"), CaptureTab(image, title: "Clean", fromFile: true),
                        CaptureTab(image, title: "Keep"), CaptureTab(image, title: "Last")]
            for tab in tabs { workspace.add(tab) }
            var prompts = [[String]]()
            workspace.close(tabs[2].id, scope: .others) { unsaved in
                prompts.append(unsaved.map { workspace.tabs[$0].title })
                return false
            }
            XCTAssertEqual(prompts, [["First", "Last"]])
            XCTAssertEqual(workspace.tabs.map(\.id), tabs.map(\.id))
            XCTAssertEqual(workspace.activeID, tabs.last?.id)
            workspace.close(tabs[2].id, scope: .left) { unsaved in
                prompts.append(unsaved.map { workspace.tabs[$0].title })
                return true
            }
            XCTAssertEqual(prompts.last, ["First"])
            XCTAssertEqual(workspace.tabs.map(\.title), ["Keep", "Last"])
            XCTAssertTrue(workspace.tabs.allSatisfy(\.dirty))
            XCTAssertEqual(workspace.activeID, tabs.last?.id)
        }
    }

    func testZoomStartsAtDisplayedFitAndDistinguishesWheelFromPan() throws {
        let zoom = EditorZoom(image: CGSize(width: 2000, height: 1000),
                              viewport: CGSize(width: 856, height: 456), displayScale: 2)
        XCTAssertEqual(zoom.fit, 0.8, accuracy: 0.0001)
        let wheel = try XCTUnwrap(EditorZoom.wheelFactor(delta: 1, precise: false, phase: [],
                                                         momentum: [], inverted: false))
        let reverse = try XCTUnwrap(EditorZoom.wheelFactor(delta: 12, precise: true, phase: [],
                                                           momentum: [], inverted: true))
        let larger = zoom.adjusted(zoom.fit, by: wheel)
        XCTAssertGreaterThan(larger, zoom.fit)
        XCTAssertEqual(zoom.adjusted(larger, by: reverse), zoom.fit, accuracy: 0.0001)
        XCTAssertEqual(zoom.adjusted(3.9, by: wheel), 4)
        XCTAssertEqual(zoom.adjusted(0.1, by: reverse), 0.1)
        XCTAssertEqual(zoom.adjusted(1, by: .nan), 1)
        let tall = EditorZoom(image: CGSize(width: 400, height: 20_000),
                              viewport: CGSize(width: 856, height: 456), displayScale: 1)
        XCTAssertLessThan(tall.adjusted(tall.fit, by: reverse), tall.fit)
        XCTAssertNil(EditorZoom.wheelFactor(delta: 12, precise: true, phase: .changed,
                                            momentum: [], inverted: false))
        XCTAssertNil(EditorZoom.wheelFactor(delta: 12, precise: true, phase: [],
                                            momentum: .changed, inverted: false))
    }

    func testZoomAccumulatesEventsAndKeepsPointerOverSamePixel() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let workspace = Workspace()
            let tab = CaptureTab(try Self.image(), title: "Zoom", fromFile: true)
            workspace.add(tab)
            workspace.change { $0.zoom = 1 }
            let viewport = CGSize(width: 144, height: 116)
            @MainActor func editor() throws -> EditorScrollView {
                let canvas = CanvasView(tab: try XCTUnwrap(workspace.active), onSelect: { _ in },
                                        onCommit: { _ in }, onDelete: {}, onEditText: { _, _, _ in })
                return EditorScrollView(canvas: canvas, viewport: viewport, displayScale: 1) { zoom in
                    workspace.change(tab.id) { $0.zoom = zoom }
                }
            }
            let view = EditorScrollView.Scroller(try editor())
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: viewport),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.close() }
            view.update(try editor())
            view.layoutSubtreeIfNeeded()
            let document = try XCTUnwrap(view.documentView)
            let location = document.convert(CGPoint(x: 82, y: 60), to: nil)
            view.zoom(by: 1.25, at: location)
            view.zoom(by: 1.6, at: location)
            view.update(try editor())
            view.layoutSubtreeIfNeeded()
            let after = document.convert(location, from: nil)
            XCTAssertEqual(after.x, 26 + 2 * (82 - 26), accuracy: 1)
            XCTAssertEqual(after.y, 26 + 2 * (60 - 26), accuracy: 1)
            let active = try XCTUnwrap(workspace.active)
            XCTAssertEqual(active.zoom, 2)
            XCTAssertFalse(active.canUndo)
            XCTAssertFalse(active.dirty)
            XCTAssertTrue(active.rendered === tab.rendered)
        }
    }

    func testCanvasClickDragAndDoubleClickUseImageCoordinatesForText() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            var tab = CaptureTab(try Self.image(), title: "Click")
            tab.tool = .text
            var edited: Mark?
            var clicked: CGPoint?
            var moved: Mark?
            let view = CanvasView(tab: tab, onSelect: { _ in }, onCommit: { moved = $0 },
                                  onDelete: {}, onEditText: { point, mark, _ in clicked = point; edited = mark })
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
            workspace.cancelLabel()
            XCTAssertFalse(try XCTUnwrap(workspace.active).dirty)
            workspace.editLabel(in: tab.id, at: point, existing: nil)
            let adding = try XCTUnwrap(workspace.labelRequest)
            XCTAssertNil(adding.preview)
            adding.draft.text = "Here\nNow"
            adding.draft.fontSize = 16
            adding.draft.ink = .blue
            XCTAssertTrue(adding.background === tab.rendered)
            XCTAssertFalse(try XCTUnwrap(workspace.active).canUndo)
            workspace.saveLabel()
            XCTAssertFalse(workspace.busy)
            XCTAssertEqual(workspace.active?.tool, .select)
            let first = try XCTUnwrap(workspace.active?.selection)
            workspace.editLabel(in: tab.id, at: point, existing: first)
            let editing = try XCTUnwrap(workspace.labelRequest)
            XCTAssertEqual(editing.draft, first)
            XCTAssertTrue(editing.background === tab.original)
            editing.draft.text = "Start\nhere"
            XCTAssertEqual(workspace.active?.edits.marks, [first])
            workspace.saveLabel()
            XCTAssertEqual(workspace.active?.edits.marks.count, 1)
            XCTAssertEqual(workspace.active?.selection?.text, "Start\nhere")
            XCTAssertEqual(workspace.active?.selection, editing.preview)
            XCTAssertEqual(workspace.active?.selection?.id, first.id)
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
            workspace.undo()
            XCTAssertFalse(try XCTUnwrap(workspace.active).dirty)
            workspace.redo()
            workspace.redo()
            XCTAssertEqual(workspace.active?.edits.marks, [try XCTUnwrap(editing.preview)])
        }
    }

    func testLiveLabelDragOnACroppedZoomedImageDoesNotCommitOrSwitchTabs() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let workspace = Workspace()
            var tab = CaptureTab(try Self.image(), title: "Crop")
            try tab.apply(Mark(tool: .crop, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 150, y: 90),
                               ink: .gold, width: 0))
            tab.tool = .text
            tab.zoom = 2
            let other = CaptureTab(tab.original, title: "Other")
            workspace.add(other)
            workspace.add(tab)
            let rect = CGRect(x: 0, y: 0, width: 280, height: 160)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            @MainActor func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 0))
            }
            for adding in [true, false] {
                let current = try XCTUnwrap(workspace.active)
                workspace.editLabel(in: tab.id, at: CGPoint(x: 22, y: 20), existing: current.selection)
                let request = try XCTUnwrap(workspace.labelRequest)
                request.draft.fontSize = 16
                request.draft.text = adding ? "Line\nTwo" : "Edit\nTest"
                let base = try XCTUnwrap(request.preview)
                let view = CanvasView(tab: current, onSelect: { _ in XCTFail() }, onCommit: { _ in XCTFail() },
                                      onDelete: { XCTFail() }, onEditText: { _, _, _ in XCTFail() }, labelRequest: request)
                let surface = CanvasView.Surface(view)
                window.contentView = surface
                surface.mouseDown(with: try event(.leftMouseDown, 36, 128))
                surface.mouseDragged(with: try event(.leftMouseDragged, 56, 118))
                surface.mouseUp(with: try event(.leftMouseUp, 56, 118))
                XCTAssertEqual(request.preview?.start, CGPoint(x: base.start.x + 10, y: base.start.y + 5))
                XCTAssertEqual(request.preview?.bounds.size, base.bounds.size)
                workspace.activate(other.id)
                workspace.undo()
                XCTAssertEqual(workspace.activeID, current.id)
                XCTAssertEqual(workspace.active?.edits, current.edits)
                XCTAssertTrue(workspace.active?.rendered === current.rendered)
                workspace.cancelLabel()
                XCTAssertEqual(workspace.active?.edits, current.edits)
                XCTAssertTrue(workspace.active?.rendered === current.rendered)
                if adding { workspace.change { try $0.apply(base) } }
            }
        }
    }

    func testLabelPreviewKeepsLaterCoverAboveTheDraftAndRejectsInvalidSaves() async throws {
        try await MainActor.run {
            var tab = CaptureTab(try Self.image(), title: "Layers")
            try tab.apply(Mark(tool: .text, start: .zero, end: .zero, ink: .blue, width: 0,
                               text: "Old", fontSize: 16))
            let original = try XCTUnwrap(tab.selection)
            let cover = Mark(tool: .cover, start: .zero, end: CGPoint(x: 24, y: 18), ink: .white, width: 0)
            try tab.apply(cover)
            tab.markSaved()
            let workspace = Workspace()
            workspace.add(tab)
            workspace.editLabel(in: tab.id, at: .zero, existing: original)
            let request = try XCTUnwrap(workspace.labelRequest)
            XCTAssertEqual(request.foreground, [cover])
            XCTAssertTrue(request.background === tab.original)
            for invalid in ["\n  ", String(repeating: "too tall\n", count: 20)] {
                request.draft.text = invalid
                XCTAssertNil(request.preview)
                workspace.saveLabel()
                XCTAssertTrue(workspace.busy)
                XCTAssertFalse(try XCTUnwrap(workspace.active).dirty)
            }
            request.draft.text = "New\nlabel"
            workspace.saveLabel()
            XCTAssertEqual(workspace.active?.edits.marks, [try XCTUnwrap(request.preview), cover])
            workspace.undo()
            XCTAssertFalse(try XCTUnwrap(workspace.active).dirty)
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
