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
    @Published private(set) var labelRequest: LabelRequest?
    private var labelPanel: LabelPanel?
    @Published var notice: String?
    private let defaults: UserDefaults
    @Published var autoCopy: Bool {
        didSet { defaults.set(autoCopy, forKey: "copyOnCapture") }
    }
    @Published var keepWorkingAfterCapture: Bool {
        didSet { defaults.set(keepWorkingAfterCapture, forKey: "keepWorkingAfterCapture") }
    }
    weak var editor: EditorWindowController?
    private var window: NSWindow? { editor?.existingWindow }
    @Published var options: CaptureOptions {
        didSet { options.save(to: defaults) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoCopy = defaults.bool(forKey: "copyOnCapture")
        keepWorkingAfterCapture = defaults.bool(forKey: "keepWorkingAfterCapture")
        options = CaptureOptions(defaults: defaults)
    }

    var showSettings: (() -> Void)?
    var onCaptureStart: (() -> Void)?
    var onCountdown: ((Int?) -> Void)?
    var onStatusMessage: ((String) -> Void)?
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
    var busy: Bool { capturing || request != nil || labelRequest != nil }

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
        guard labelRequest == nil, tabs.contains(where: { $0.id == id }) else { return }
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

    func undo() { if labelRequest == nil { change { try $0.undo() } } }
    func redo() { if labelRequest == nil { change { try $0.redo() } } }

    func editLabel(in id: UUID, at point: CGPoint, existing: Mark?, screenAnchor: CGPoint? = nil) {
        guard !busy, let tab = active, tab.id == id else { return }
        if let existing {
            guard existing.tool == .text, tab.edits.marks.contains(existing) else { return }
        }
        do {
            let request = try LabelRequest(tab: tab, at: point, existing: existing)
            notice = nil
            labelRequest = request
            if let window {
                let panel = LabelPanel(request: request, workspace: self)
                labelPanel = panel
                let fraction = (point.x - tab.viewport.minX) / tab.viewport.width
                let fallback = CGPoint(x: window.frame.minX + window.frame.width * fraction, y: window.frame.midY)
                panel.present(in: window, anchor: screenAnchor ?? fallback)
            }
        } catch {
            alert("Couldn’t edit this label", error.localizedDescription)
        }
    }

    func labelPanelClosed(_ panel: LabelPanel) {
        guard labelPanel === panel else { return }
        labelPanel = nil
        labelRequest = nil
    }

    func cancelLabel() {
        if let labelPanel { labelPanel.close() }
        else { labelRequest = nil }
    }

    func saveLabel() {
        guard let request = labelRequest, request.tabID == activeID, let mark = request.preview,
              let index = tabs.firstIndex(where: { $0.id == request.tabID }) else { return }
        do {
            var tab = tabs[index]
            try tab.apply(mark)
            tab.ink = mark.ink
            tabs[index] = tab
            cancelLabel()
        } catch {
            alert("Couldn’t save this label", error.localizedDescription)
        }
    }

    func showEditor() {
        editor?.show()
    }

    func cancelCountdown() {
        guard countdown != nil else { return }
        delayTask?.cancel()
    }

    func capture(_ mode: FrozenCapture.Mode) {
        guard !busy, mode != .repeatLast || canRepeat else { return }
        capturing = true
        let hidEditor = editor?.hideForCapture() == true
        onCaptureStart?()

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
                self.receiveScreenshot(image, at: timestamp, wasVisibleHere: hidEditor,
                                       pasteboard: .general)
            case .failure(let message):
                self.showEditor()
                self.alert("Screen capture unavailable", message)
            case .color, .cancelled:
                // Restore visibility without requesting activation. The user may
                // have switched apps during a countdown or while selecting.
                if hidEditor { self.window?.orderFront(nil) }
                if case .color(let hex) = outcome {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(hex, forType: .string) {
                        self.report("Copied \(hex)")
                        self.onStatusMessage?("✓ \(hex)")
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
                self.camera.start(mode, keepWorking: self.keepWorkingAfterCapture, completion: finish)
            } catch { finish(.cancelled) }
        }
    }

    func receiveScreenshot(_ image: CGImage, at timestamp: Date, wasVisibleHere: Bool,
                           pasteboard: NSPasteboard) {
        serial += 1
        let tab = CaptureTab(image, title: "Capture \(serial)", timestamp: timestamp)
        add(tab)
        // A successful background capture ends the temporary hide. Leave a
        // window on another desktop alone, just as we do on cancellation.
        if keepWorkingAfterCapture && wasVisibleHere { window?.close() }
        let presented = !keepWorkingAfterCapture && editor?.presentScreenshot(wasVisibleHere: wasVisibleHere) == true
        if autoCopy, !copyImage(to: pasteboard, inBackground: !presented) { return }
        if !presented { onStatusMessage?("✓ \(tab.title)") }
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

    func pasteImage(from pasteboard: NSPasteboard = .general) {
        guard !busy else { return }
        do {
            guard let image = try ImageFiles.pastedImage(from: pasteboard) else {
                report("Copy an image to paste it into a new tab.")
                return
            }
            serial += 1
            add(CaptureTab(image, title: "Pasted \(serial)"))
        } catch {
            report(error.localizedDescription)
        }
    }

    func copyImage() {
        _ = copyImage(to: .general, inBackground: false)
    }

    private func copyImage(to pasteboard: NSPasteboard, inBackground: Bool) -> Bool {
        guard let tab = active else { return false }
        func failed(_ reason: String) -> Bool {
            if inBackground {
                onStatusMessage?("Captured · Copy failed")
            } else {
                alert("Couldn’t copy this tab", reason)
            }
            return false
        }
        do {
            let bytes = try ImageFiles.png(tab.rendered)
            pasteboard.clearContents()
            guard pasteboard.setData(bytes, forType: .png) else {
                return failed("The system clipboard is unavailable.")
            }
            report("Copied \(tab.title) as PNG")
            return true
        } catch {
            return failed(error.localizedDescription)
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

    func saveAll() { _ = saveGroup(Array(tabs.indices)) }

    private func saveGroup(_ indices: [Int]) -> Bool {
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

    enum CloseScope { case tab, left, right, others }

    func close(_ id: UUID, scope: CloseScope = .tab) {
        close(id, scope: scope, confirm: confirmClose)
    }

    func close(_ id: UUID, scope: CloseScope, confirm: ([Int]) -> Bool) {
        guard !busy, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let targets = tabs.indices.filter { position in
            switch scope {
            case .tab: return position == index
            case .left: return position < index
            case .right: return position > index
            case .others: return position != index
            }
        }
        guard !targets.isEmpty else { return }
        let closing = Set(targets.map { tabs[$0].id })
        let unsaved = targets.filter { tabs[$0].dirty }
        // Resolve the whole batch before removing even a clean tab.
        guard unsaved.isEmpty || confirm(unsaved) else { return }
        tabs.removeAll { closing.contains($0.id) }
        if let activeID, closing.contains(activeID) {
            if scope == .tab {
                self.activeID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
            } else {
                self.activeID = id
            }
        }
        notice = nil
    }

    private func confirmClose(_ unsaved: [Int]) -> Bool {
        let dialog = NSAlert()
        let first = tabs[unsaved[0]]
        let single = unsaved.count == 1
        dialog.messageText = single ? "Save “\(first.title)” before closing?"
            : "Save changes to \(unsaved.count) tabs before closing?"
        dialog.informativeText = "Unsaved changes will be lost. Files on disk won’t be deleted."
        dialog.addButton(withTitle: single ? "Save…" : "Save Changes…")
        dialog.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        dialog.addButton(withTitle: "Discard").hasDestructiveAction = true
        switch dialog.runModal() {
        case .alertFirstButtonReturn: return single ? save(first.id) : saveGroup(unsaved)
        case .alertThirdButtonReturn: return true
        default: return false
        }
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
        case .alertFirstButtonReturn: return saveGroup(tabs.indices.filter { !quitting || tabs[$0].dirty })
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
}
