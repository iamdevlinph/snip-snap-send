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
