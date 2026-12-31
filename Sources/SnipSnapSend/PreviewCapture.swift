import AppKit
import SwiftUI

/// Runs only with --sample-previews. Cache our own views, never the desktop,
/// the clipboard, a screen recording, or an image from the user's workspace.
@MainActor
enum PreviewCapture {
    private enum Scene: String { case editor = "Editor", combine = "Combine", result = "Result", hotkeys = "Hotkeys" }
    private enum Failure: Error { case samples, history, composition, invalidView(String) }

    static func run(directory: URL) {
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                NSApp.activate()
                try await makePreviews(in: directory)
                exit(EXIT_SUCCESS)
            } catch {
                fputs("Sample preview run failed: \(error)\n", stderr)
                exit(2)
            }
        }
    }

    private static func makePreviews(in directory: URL) async throws {
        // Keep personal shortcuts, region dimensions and capture preferences
        // out of public screenshots. Never register the preview's shortcuts.
        let suite = "SnipSnapSend.Preview.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw Failure.samples }
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = Workspace(defaults: defaults)
        var tabs = Samples.make()
        guard workspace.tabs.isEmpty, tabs.count == 3, tabs[2].title == "Siquijor" else { throw Failure.samples }

        // Point at the crescent in the bundled night illustration. Exercise the
        // same editable marks and undo history used during a normal drag.
        var night = tabs[2]
        night.ink = .gold
        night.width = 9
        let center = CGPoint(x: 720, y: 110)
        try night.apply(Mark(tool: .step, start: center, end: center, ink: night.ink,
                             width: night.width, number: night.edits.nextStep))
        try night.apply(Mark(tool: .arrow, start: CGPoint(x: 762, y: 134), end: CGPoint(x: 950, y: 244),
                             ink: night.ink, width: night.width))
        try night.undo()
        guard night.edits.marks.count == 1, night.canRedo else { throw Failure.history }
        try night.redo()
        guard night.edits.marks.count == 2 else { throw Failure.history }
        let label = CGPoint(x: 770, y: 80)
        try night.apply(Mark(tool: .text, start: label, end: label, ink: night.ink,
                             width: 0, text: "Crescent moon", fontSize: 32))
        guard night.selection?.text == "Crescent moon",
              let bounds = night.selection?.bounds, night.viewport.contains(bounds) else { throw Failure.samples }
        night.selected = nil
        night.tool = .arrow
        tabs[2] = night
        if ProcessInfo.processInfo.environment["SSS_REVIEW"] == "1" {
            for tab in [tabs[0], night, tabs[1]] { workspace.add(tab) }
            workspace.activate(night.id)
            let review = EditorReview(workspace, directory)
            try await review.capture()
            return
        }
        for tab in tabs { workspace.add(tab) }

        let editor = WorkspaceView(workspace: workspace)
        try await capture(editor, scene: .editor, in: directory)

        let sources = tabs.map { CombineSource(id: $0.id, title: $0.title, image: $0.rendered) }
        var selection = CombineSelection(sources)
        selection.toggle(tabs[1].id)
        // A SwiftUI sheet normally occupies a separate AppKit window. Keep both
        // production views in one hosting hierarchy for a single view-local cache.
        let sheet = editor.overlay {
            Color.black.opacity(0.20)
            CombineSheet(sources: sources, included: selection.included) { _ in }
                .fixedSize()
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 22, y: 8)
        }
        try await capture(sheet, scene: .combine, in: directory)

        let plan = CombineLayout(selection.selected, direction: .vertical, gap: 12)
        let image = try plan.render()
        guard image.width == night.rendered.width,
              image.height == tabs[0].rendered.height + 12 + night.rendered.height else { throw Failure.composition }
        workspace.addCombined(image)
        guard workspace.tabs.count == 4, workspace.active?.id == workspace.tabs.last?.id,
              workspace.tabs[2].edits == night.edits else { throw Failure.composition }
        try await capture(WorkspaceView(workspace: workspace), scene: .result, in: directory)

        let shortcuts = CaptureHotKeys(defaults: defaults)
        let settings = CaptureSettingsView(hotKeys: shortcuts, workspace: workspace, loginItem: .preview)
        try await capture(settings, scene: .hotkeys, in: directory)
        // Export the same labels and bindings shown in the settings preview.
        // Only the isolated defaults above are used, even on a developer's Mac.
        let rows = try FrozenCapture.Mode.allCases.map { mode -> [String] in
            guard let key = shortcuts.bindings[mode] else { throw Failure.samples }
            return [mode.title, key.display]
        }
        // The product page also lists the fixed confirmation key inside the picker.
        let data = try JSONSerialization.data(withJSONObject: ["global": rows, "copyColor": "Enter"],
                                              options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent("Shortcuts.json"), options: .atomic)
    }

    private static func capture<Content: View>(_ content: Content, scene: Scene, in directory: URL) async throws {
        // A hosted Mac can have a 1024 × 768 display including its menu bar
        // and Dock. Let the native layout adapt to the content area AppKit grants.
        let size = scene == .hotkeys ? CaptureSettingsView.contentSize : CGSize(width: 1000, height: 620)
        let host = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.title = "Snip Snap Send"
        window.ignoresMouseEvents = true
        window.contentView = host
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        // Allow the controls to finish layout and the sheet to build its thumbnails.
        // Reject a missing canvas even if the tab strip and toolbar are visible.
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(500))
            let view = host
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            print("Capturing \(scene.rawValue) in \(view.bounds)")
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds),
                  bitmap.pixelsWide >= (scene == .hotkeys ? Int(size.width) : 900),
                  bitmap.pixelsHigh >= 550 else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let rendered = scene == .hotkeys ? hasShortcuts(bitmap) : hasArtwork(bitmap, scene: scene)
            guard rendered,
                  let png = bitmap.representation(using: .png, properties: [:]) else { continue }
            let file = directory.appendingPathComponent(scene.rawValue + ".png")
            try png.write(to: file, options: .atomic)
            print("\(file.lastPathComponent)  \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
            return
        }
        throw Failure.invalidView(scene.rawValue)
    }

    // In the light appearance, require text on both sides of the shortcut
    // rows. The heading, borders and fixed-size fields alone cannot pass.
    private static func hasShortcuts(_ image: NSBitmapImageRep) -> Bool {
        let width = image.pixelsWide, height = image.pixelsHigh
        let labels = (width / 16)..<(width / 2)
        let bindings = (width * 3 / 5)..<(width * 7 / 8)
        for column in [labels, bindings] {
            var dark = 0
            for y in stride(from: height / 3, to: height * 2 / 3, by: 2) {
                for x in stride(from: column.lowerBound, to: column.upperBound, by: 2) {
                    if let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       color.alphaComponent > 0.9, color.brightnessComponent < 0.55 {
                        dark += 1
                    }
                }
                if dark >= 40 { break }
            }
            if dark < 40 { return false }
        }
        return true
    }

    // Check large areas of each illustration in its own column. Use the
    // orange, green and indigo palettes so shading and display profiles can
    // vary, without counting the blue selection outlines as artwork.
    private static func hasCombineStrip(_ image: NSBitmapImageRep) -> Bool {
        let width = image.pixelsWide, height = image.pixelsHigh
        for column in 0..<3 {
            var count = 0
            let inset = width / 32
            let left = column * width / 3 + inset
            let right = (column + 1) * width / 3 - inset
            for y in stride(from: height / 4, to: height * 3 / 4, by: 4) {
                for x in stride(from: left, to: right, by: 4) {
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let r = color.redComponent, g = color.greenComponent, b = color.blueComponent
                    switch column {
                    case 0 where r > g + 0.2 && r > b + 0.3,
                         1 where g > r + 0.05 && b > r && r > 0.4,
                         2 where b > max(r, g) + 0.12 && abs(r - g) < 0.1:
                        count += 1
                    default: break
                    }
                }
                if count >= 150 { break }
            }
            if count < 150 {
                print("Missing sample thumbnail in column \(column + 1), found \(count) matching colors")
                return false
            }
        }
        return true
    }

    private static func hasArtwork(_ image: NSBitmapImageRep, scene: Scene) -> Bool {
        if scene == .combine { return hasCombineStrip(image) }
        // Only sample the canvas. A toolbar swatch must not satisfy this check.
        let width = image.pixelsWide, height = image.pixelsHigh
        let left = width / 3, right = width * 2 / 3
        let second = scene == .editor ? 0xffcd19 : 0xffe4cd  // gold annotation or Cebu sky
        var sky = 0, detail = 0
        for y in stride(from: height / 5, to: height * 4 / 5, by: 4) {
            for x in stride(from: left, to: right, by: 4) {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      color.alphaComponent > 0.9 else { continue }
                func matches(_ rgb: Int) -> Bool {
                    abs(color.redComponent * 255 - CGFloat(rgb >> 16)) < 24 &&
                    abs(color.greenComponent * 255 - CGFloat((rgb >> 8) & 255)) < 24 &&
                    abs(color.blueComponent * 255 - CGFloat(rgb & 255)) < 24
                }
                if matches(0x202554) { sky += 1 }
                if matches(second) { detail += 1 }
                if sky >= 12, detail >= 8 { return true }
            }
        }
        print("Missing sample colors. Sky pixels \(sky), details \(detail)")
        return false
    }
}

// Test run only. Keep this window on the generated island artwork and use
// the production WorkspaceView, its zoom handler and the actual tab menu.
@MainActor
private final class EditorReview: NSObject {
    private let model: Workspace
    private let output: URL
    private let host: NSView
    private let window: NSWindow
    private var popup: NSMenu?
    private var timers = [Timer]()
    private var capturedMenu = false
    private var triedPopup = false
    private let labels = ["Close Tab", "Close Tabs to the Left", "Close Tabs to the Right", "Close Other Tabs"]

    init(_ model: Workspace, _ output: URL) {
        self.model = model
        self.output = output
        let size = CGSize(width: 1000, height: 620)
        let view = NSHostingView(rootView: WorkspaceView(workspace: model)
            .background(Color(nsColor: .windowBackgroundColor)))
        view.sizingOptions = []
        host = view
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.appearance = NSAppearance(named: .aqua)
        window.title = "Snip Snap Send"
        window.contentView = view
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private func scroller(_ view: NSView) -> EditorScrollView.Scroller? {
        if let found = view as? EditorScrollView.Scroller { return found }
        for child in view.subviews {
            if let found = scroller(child) { return found }
        }
        return nil
    }

    private func snapshot(_ name: String) throws {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: rep)
        try write(rep, name)
    }

    private func write(_ image: NSBitmapImageRep, _ name: String) throws {
        guard let data = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: output.appendingPathComponent(name + ".png"))
        print("Review \(name) \(image.pixelsWide) × \(image.pixelsHigh), \(data.count) bytes")
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(650))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }

    func capture() async throws {
        defer {
            NotificationCenter.default.removeObserver(self)
            timers.forEach { $0.invalidate() }
            window.orderOut(nil)
        }
        try await settle()
        try snapshot("Fit")
        let active = model.activeID!
        for percent in [100, 150, 35] {
            guard let zoomView = scroller(host), let page = zoomView.documentView, let tab = model.active else {
                print("Missing zoom view")
                break
            }
            let scale = window.backingScaleFactor
            let fit = EditorZoom(image: tab.viewport.size, viewport: zoomView.frame.size, displayScale: scale).fit
            let target = CGFloat(percent) / 100
            let focus = CGPoint(x: page.bounds.midX + 211, y: page.bounds.midY + (page.isFlipped ? -116 : 116))
            zoomView.zoom(by: target / fit, at: page.convert(focus, to: nil))
            try await settle()
            print("Zoom \(percent), actual \(model.active?.zoom ?? 0), clip \(zoomView.contentView.bounds), page \(page.bounds)")
            try snapshot("Zoom\(percent)")
            model.change(active) { $0.zoom = nil }
            try await settle()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(tracking(_:)),
            name: NSMenu.didBeginTrackingNotification, object: nil)
        let point = CGPoint(x: 182, y: host.isFlipped ? 136 : host.bounds.height - 136)
        let location = host.convert(point, to: nil)
        guard let down = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1) else { return }
        var view: NSView? = host.hitTest(location)
        while let candidate = view {
            if let menu = candidate.menu(for: down) {
                menu.update()
                print("Resolved popup \(menu.items.map(\.title))")
                if menu.items.contains(where: { labels.contains($0.title) }) {
                    triedPopup = true
                    popup = menu
                    schedule()
                    menu.popUp(positioning: nil, at: point, in: host)
                    break
                }
            }
            view = candidate.superview
        }
        if !triedPopup {
            schedule()
            if let up = NSEvent.mouseEvent(with: .rightMouseUp, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime + 0.05, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
                NSApp.postEvent(up, atStart: false)
            }
            NSApp.sendEvent(down)
        }
        try await Task.sleep(for: .milliseconds(1500))
        if !capturedMenu, let popup {
            schedule()
            popup.popUp(positioning: nil, at: point, in: host)
            try await settle()
        }
        print("Tracked native menu: \(popup?.items.map(\.title) ?? [])")
        if let popup, popup.items.filter({ labels.contains($0.title) && $0.isEnabled }).count == 4,
           let i = popup.items.firstIndex(where: { $0.title == "Close Other Tabs" }) {
            popup.performActionForItem(at: i)
        }
        try await settle()
        if model.tabs.count == 3 {
            model.close(active, scope: .others)
            try await settle()
        }
        if model.tabs.count == 1, model.activeID == active {
            try snapshot("AfterCloseOthers")
        }
    }

    @objc private func tracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        print("Menu tracking: \(menu.items.map(\.title))")
        if menu.items.contains(where: { labels.contains($0.title) }) || popup == nil { popup = menu }
    }

    private func schedule() {
        timers.forEach { $0.invalidate() }
        for (delay, selector) in [(0.65, #selector(recordMenu)), (1.4, #selector(dismiss))] {
            let timer = Timer(timeInterval: delay, target: self, selector: selector, userInfo: nil, repeats: false)
            timer.fireDate = Date().addingTimeInterval(delay)
            RunLoop.main.add(timer, forMode: .eventTracking)
            RunLoop.main.add(timer, forMode: .common)
            timers.append(timer)
        }
    }

    @objc private func dismiss() {
        popup?.cancelTracking()
        if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            NSApp.postEvent(escape, atStart: true)
        }
    }

    @objc private func recordMenu() {
        let items = popup?.items.filter { !$0.isSeparatorItem } ?? []
        let rect = window.convertToScreen(host.convert(host.bounds, to: nil))
        let extras = NSApp.windows.filter { $0 !== window && $0.isVisible && $0.frame.intersects(rect) }
        print("Tab commands \(items.map(\.title)), enabled \(items.map(\.isEnabled)), palette bounds \(extras.map(\.frame))")
        guard !capturedMenu, window.isVisible, model.tabs.count == 3,
              model.active?.title == "Siquijor",
              labels.allSatisfy({ name in items.contains(where: { $0.title == name }) }) else { return }
        capturedMenu = true
        // Constrain the system snapshot to our sample editor's content rectangle.
        // The popup is a separate AppKit window, outside the hosting view.
        if NSApp.isActive, window.isOnActiveSpace, let screen = window.screen, screen.frame.contains(rect),
           let main = NSScreen.screens.first, ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" {
            let bounds = "\(Int(rect.minX)),\(Int(main.frame.maxY - rect.maxY)),\(Int(rect.width)),\(Int(rect.height))"
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-R" + bounds, output.appendingPathComponent("TabMenu.png").path]
            do {
                try process.run()
                process.waitUntilExit()
                print("Sample window \(bounds), menu capture status \(process.terminationStatus)")
            } catch { print("Menu snapshot failed \(error)") }
        }
        // Also cache AppKit's local popup view for hosts with no display capture.
        for menuWindow in extras where menuWindow.frame.width > 100 && menuWindow.frame.height > 60 {
            guard let content = menuWindow.contentView,
                  let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { continue }
            content.cacheDisplay(in: content.bounds, to: rep)
            try? write(rep, "MenuView")
            if let image = rep.cgImage, let local = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: local)
                let frame = menuWindow.convertToScreen(content.convert(content.bounds, to: nil))
                NSGraphicsContext.saveGraphicsState()
                if let gc = NSGraphicsContext(bitmapImageRep: local) {
                    NSGraphicsContext.current = gc
                    gc.cgContext.draw(image, in: CGRect(x: frame.minX - rect.minX, y: frame.minY - rect.minY,
                                                       width: frame.width, height: frame.height))
                    gc.flushGraphics()
                }
                NSGraphicsContext.restoreGraphicsState()
                try? write(local, "TabMenuViews")
            }
            break
        }
    }
}
