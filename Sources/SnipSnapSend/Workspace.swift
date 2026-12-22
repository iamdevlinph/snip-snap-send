import AppKit
import Combine
import UniformTypeIdentifiers

struct CaptureOptions: Equatable {
    static let delayPresets = [0, 1, 2, 3, 5, 10, 15, 20, 30]
    var delay = 0
    var resetDelay: Bool
    var includePointer: Bool

    init(defaults: UserDefaults) {
        resetDelay = defaults.object(forKey: "resetDelay") as? Bool ?? true
        includePointer = defaults.bool(forKey: "includePointer")
    }

    func save(to defaults: UserDefaults) {
        defaults.set(resetDelay, forKey: "resetDelay")
        defaults.set(includePointer, forKey: "includePointer")
    }

    func waitTime(for mode: FrozenCapture.Mode) -> Int {
        mode == .color ? 0 : min(30, max(0, delay))
    }

    mutating func complete(_ outcome: FrozenCapture.Outcome) {
        if case .screenshot = outcome, resetDelay { delay = 0 }
    }
}

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var tabs = [CaptureTab]()
    @Published private(set) var activeID: UUID?
    @Published private(set) var capturing = false
    @Published var request: CombineRequest?
    @Published var notice: String?
    private let defaults: UserDefaults
    @Published var autoCopy: Bool {
        didSet { defaults.set(autoCopy, forKey: "copyOnCapture") }
    }
    weak var window: NSWindow?
    private weak var movingEditor: NSWindow?
    @Published var options: CaptureOptions {
        didSet { options.save(to: defaults) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoCopy = defaults.bool(forKey: "copyOnCapture")
        options = CaptureOptions(defaults: defaults)
    }

    var showSettings: (() -> Void)?
    var onCaptureStart: (() -> Void)?
    var onCountdown: ((Int?) -> Void)?
    var onColorCopied: ((String) -> Void)?
    private(set) var countdown: Int? {
        didSet { onCountdown?(countdown) }
    }
    private var delayTask: Task<Void, Never>?
    private let camera = FrozenCapture()
    var canRepeat: Bool { camera.canRepeat }
    private var noticeTimer: Task<Void, Never>?
    private var serial = 0
    private var composite = 0

    var active: CaptureTab? { tabs.first { $0.id == activeID } }
    var busy: Bool { capturing || request != nil }

    private func report(_ message: String) {
        noticeTimer?.cancel()
        notice = message
        noticeTimer = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            self?.notice = nil
        }
    }

    private func alert(_ title: String, _ reason: String) {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = reason
        dialog.addButton(withTitle: "OK")
        dialog.runModal()
    }

    func add(_ tab: CaptureTab) {
        tabs.append(tab)
        activate(tab.id)
    }

    func activate(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeID = id
        notice = nil
    }

    func cycle(_ direction: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        activate(tabs[(index + tabs.count + direction) % tabs.count].id)
    }

    func change(_ id: UUID? = nil, _ body: (inout CaptureTab) throws -> Void) {
        guard let index = tabs.firstIndex(where: { $0.id == activeID }),
              id == nil || id == activeID else { return }
        var tab = tabs[index]
        do {
            try body(&tab)
            tabs[index] = tab
            notice = nil
        } catch {
            alert("Couldn’t edit this image", error.localizedDescription)
        }
    }

    func undo() { change { try $0.undo() } }
    func redo() { change { try $0.redo() } }

    // AppKit can finish activation after activate() returns. Keep the temporary
    // Space behavior until the editor actually becomes key.
    func prepareEditorForPresentation(afterCapture: Bool) {
        finishEditorMove()
        guard afterCapture, let window, !window.styleMask.contains(.fullScreen),
              !window.collectionBehavior.contains(.canJoinAllSpaces),
              !window.collectionBehavior.contains(.moveToActiveSpace) else { return }
        if window.isVisible && !window.isOnActiveSpace && !window.isMiniaturized {
            window.orderOut(nil)
        }
        movingEditor = window
        window.collectionBehavior.insert(.moveToActiveSpace)
    }

    func finishEditorMove() {
        movingEditor?.collectionBehavior.remove(.moveToActiveSpace)
        movingEditor = nil
    }

    func showEditor(afterCapture: Bool = false) {
        prepareEditorForPresentation(afterCapture: afterCapture)
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func cancelCountdown() {
        guard countdown != nil else { return }
        delayTask?.cancel()
    }

    func capture(_ mode: FrozenCapture.Mode) {
        guard !busy, mode != .repeatLast || canRepeat else { return }
        finishEditorMove()
        let previous = NSWorkspace.shared.frontmostApplication
        // Don't hide and restore an editor on another desktop for a cancelled
        // selection or a color pick. Only a completed screenshot should move it.
        let hidEditor = window?.isOnActiveSpace == true && window?.isVisible == true
            && window?.isMiniaturized == false && !NSApp.isHidden
        capturing = true
        onCaptureStart?()
        if hidEditor { window?.orderOut(nil) }

        // Return to the original app after cancelling or picking a color. A
        // screenshot always opens its new tab, even with the editor hidden.
        let finish: (FrozenCapture.Outcome) -> Void = { [weak self] outcome in
            guard let self else { return }
            self.delayTask = nil
            self.countdown = nil
            self.options.complete(outcome)
            self.capturing = false
            switch outcome {
            case .screenshot(let image, let timestamp):
                self.serial += 1
                self.add(CaptureTab(image, title: "Capture \(self.serial)", timestamp: timestamp))
                self.showEditor(afterCapture: true)
                if self.autoCopy { self.copyImage() }
            case .failure(let message):
                self.showEditor()
                self.alert("Screen capture unavailable", message)
            case .color, .cancelled:
                if hidEditor { self.window?.orderFront(nil) }
                if let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    previous.activate(options: [])
                } else if hidEditor { self.showEditor() }
                if case .color(let hex) = outcome {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(hex, forType: .string) {
                        self.report("Copied \(hex)")
                        self.onColorCopied?(hex)
                    } else {
                        self.showEditor()
                        self.alert("Couldn’t copy the color", "The selected color is \(hex).")
                    }
                }
            }
        }
        let seconds = options.waitTime(for: mode)
        delayTask = Task { [weak self] in
            guard let self else { return }
            do {
                if seconds > 0 {
                    for remaining in stride(from: seconds, through: 1, by: -1) {
                        self.countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                }
                self.countdown = nil
                // Let the menu close and the status title clear before freezing.
                try await Task.sleep(for: .milliseconds(150))
                try Task.checkCancellation()
                self.camera.start(mode, completion: finish)
            } catch { finish(.cancelled) }
        }
    }

    func combine() {
        guard !busy, tabs.count >= 2 else { return }
        request = CombineRequest(sources: tabs.map {
            CombineSource(id: $0.id, title: $0.title, image: $0.rendered)
        })
    }

    func addCombined(_ image: CGImage) {
        composite += 1
        add(CaptureTab(image, title: "Combined \(composite)"))
    }

    func showSamples() {
        guard !busy else { return }
        for tab in Samples.make() { add(tab) }
        report("Try adding a mark, then choose Combine.")
    }

    func openFiles() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Open in Tabs"
        guard panel.runModal() == .OK else { return }
        var problems = [String]()
        for url in panel.urls {
            do {
                let image = try ImageFiles.load(url)
                add(CaptureTab(image, title: url.lastPathComponent, fromFile: true))
            } catch {
                problems.append("\(url.lastPathComponent) — \(error.localizedDescription)")
            }
        }
        if !problems.isEmpty { alert("Some images couldn’t be opened", problems.joined(separator: "\n")) }
    }

    func pasteImage() {
        guard !busy else { return }
        guard let pasted = NSImage(pasteboard: .general),
              let image = pasted.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            report("Copy an image to paste it into a new tab.")
            return
        }
        serial += 1
        add(CaptureTab(image, title: "Pasted \(serial)"))
    }

    func copyImage() {
        guard let tab = active else { return }
        do {
            let bytes = try ImageFiles.png(tab.rendered)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.setData(bytes, forType: .png) else {
                alert("Couldn’t copy this tab", "The system clipboard is unavailable.")
                return
            }
            report("Copied \(tab.title) as PNG")
        } catch {
            alert("Couldn’t copy this tab", error.localizedDescription)
        }
    }

    func saveActive() {
        guard let activeID else { return }
        _ = save(activeID)
    }

    private func save(_ id: UUID) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return false }
        let tab = tabs[index]
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = ImageFiles.fileName(for: tab.timestamp)
        panel.title = "Save \(tab.title)"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try ImageFiles.png(tab.rendered).write(to: url, options: .atomic)
            tabs[index].markSaved()
            report("Saved \(url.lastPathComponent)")
            return true
        } catch {
            alert("Couldn’t save \(tab.title)", error.localizedDescription)
            return false
        }
    }

    func saveAll() { _ = saveGroup(unsavedOnly: false) }

    private func saveGroup(unsavedOnly: Bool) -> Bool {
        let indices = tabs.indices.filter { !unsavedOnly || tabs[$0].dirty }
        if indices.isEmpty { return true }
        let folder = NSOpenPanel()
        folder.canChooseFiles = false
        folder.canChooseDirectories = true
        folder.canCreateDirectories = true
        folder.prompt = "Save Here"
        folder.message = "Choose a folder for \(indices.count) PNG images. Existing files are preserved."
        guard folder.runModal() == .OK, let destination = folder.url else { return false }
        var count = 0
        for i in indices {
            do {
                _ = try ImageFiles.saveUnique(tabs[i].rendered, date: tabs[i].timestamp, to: destination)
                tabs[i].markSaved()
                count += 1
            } catch {
                alert("Saved \(count) of \(indices.count) images", "\(error.localizedDescription)\nAll tabs are still open.")
                return false
            }
        }
        report("Saved \(count) images")
        return true
    }

    func closeActive() {
        if let activeID { close(activeID) }
    }

    func close(_ id: UUID) {
        guard !busy, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs[index].dirty {
            let dialog = NSAlert()
            dialog.messageText = "Save “\(tabs[index].title)” before closing?"
            dialog.informativeText = "Closing discards any unsaved changes in this tab."
            dialog.addButton(withTitle: "Save…")
            dialog.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            dialog.addButton(withTitle: "Discard").hasDestructiveAction = true
            switch dialog.runModal() {
            case .alertFirstButtonReturn: guard save(id) else { return }
            case .alertThirdButtonReturn: break
            default: return
            }
        }
        tabs.remove(at: index)
        if activeID == id {
            activeID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
        notice = nil
    }

    func deleteAll() {
        guard !busy, !tabs.isEmpty, confirmRemoval(quitting: false) else { return }
        tabs.removeAll()
        activeID = nil
        notice = nil
    }

    func canQuit() -> Bool {
        guard !busy else { return false }
        return !tabs.contains(where: { $0.dirty }) || confirmRemoval(quitting: true)
    }

    private func confirmRemoval(quitting: Bool) -> Bool {
        let dialog = NSAlert()
        dialog.messageText = quitting ? "Save your changes before quitting?" : "Close all \(tabs.count) tabs?"
        dialog.informativeText = "Unsaved changes will be lost. Files on disk won’t be deleted."
        dialog.addButton(withTitle: quitting ? "Save Changes…" : "Save All…")
        dialog.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        dialog.addButton(withTitle: quitting ? "Discard Changes" : "Delete All").hasDestructiveAction = true
        switch dialog.runModal() {
        case .alertFirstButtonReturn: return saveGroup(unsavedOnly: quitting)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
}
