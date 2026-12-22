import AppKit
import SwiftUI

/// Runs only with --sample-previews. Cache our own views, never the desktop,
/// the clipboard, a screen recording, or an image from the user's workspace.
@MainActor
enum PreviewCapture {
    private enum Scene: String { case editor = "Editor", combine = "Combine", result = "Result" }
    private enum Failure: Error { case samples, history, composition, invalidView(String) }

    static func run(workspace: Workspace, directory: URL) {
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                NSApp.activate()
                try await makePreviews(workspace, in: directory)
                exit(EXIT_SUCCESS)
            } catch {
                fputs("Sample preview run failed: \(error)\n", stderr)
                exit(2)
            }
        }
    }

    private static func makePreviews(_ workspace: Workspace, in directory: URL) async throws {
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
        tabs[2] = night
        for tab in tabs { workspace.add(tab) }

        let editor = WorkspaceView(workspace: workspace)
        try await capture(editor, scene: .editor, in: directory)

        let sources = tabs.map { CombineSource(id: $0.id, title: $0.title, image: $0.rendered) }
        var selection = CombineSelection(sources)
        selection.included.remove(tabs[1].id)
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
    }

    private static func capture<Content: View>(_ content: Content, scene: Scene, in directory: URL) async throws {
        let size = CGSize(width: 1120, height: 730)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.title = "Snip Snap Send"
        window.contentView = host
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        // Allow the controls to finish layout and the sheet to build its thumbnails.
        // Reject a missing canvas even if the tab strip and toolbar are visible.
        for attempt in 0..<6 {
            try await Task.sleep(for: .milliseconds(500))
            // Some runner configurations only support caching the content view.
            let view: NSView = attempt < 3 ? host : (host.superview ?? host)
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            print("Capturing \(scene.rawValue) in \(view.bounds)")
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds),
                  bitmap.pixelsWide >= 900, bitmap.pixelsHigh >= 550 else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard hasArtwork(bitmap, scene: scene),
                  let png = bitmap.representation(using: .png, properties: [:]) else { continue }
            let file = directory.appendingPathComponent(scene.rawValue + ".png")
            try png.write(to: file, options: .atomic)
            print("\(file.lastPathComponent)  \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
            return
        }
        throw Failure.invalidView(scene.rawValue)
    }

    private static func hasArtwork(_ image: NSBitmapImageRep, scene: Scene) -> Bool {
        // Check inside the real canvas or the sheet's preview column. A swatch
        // in the toolbar or a tiny source thumbnail must not satisfy this check.
        let width = image.pixelsWide, height = image.pixelsHigh
        let left = scene == .combine ? width * 59 / 100 : width / 3
        let right = scene == .combine ? width * 72 / 100 : width * 2 / 3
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
        if let thumb = image.cgImage {
            let w = 320, h = 210
            if let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: w, height: h))
                if let frame = ctx.makeImage(),
                   let data = NSBitmapImageRep(cgImage: frame).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) {
                    print("Sample-only diagnostic " + data.base64EncodedString())
                }
            }
        }
        return false
    }
}
