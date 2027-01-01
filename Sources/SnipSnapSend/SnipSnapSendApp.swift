import AppKit
import Sparkle
import SwiftUI

@main
struct SnipSnapSendApp {
    // Read the bundled artwork directly. Asking IconServices for the current
    // process icon can block the main thread before the status item appears.
    @MainActor static let icon: NSImage = {
        if let url = Bundle.main.url(forResource: "SnipSnapSend", withExtension: "icns"),
           let image = NSImage(contentsOf: url) { return image }
        return NSImage(systemSymbolName: "viewfinder", accessibilityDescription: AboutInfo.name)
            ?? NSImage(size: NSSize(width: 18, height: 18))
    }()


    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // NSApplication holds a weak reference to its delegate.
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation {
    // The preview process uses isolated preferences and its own workspace.
    private let defaults: UserDefaults
    private(set) lazy var workspace = Workspace(defaults: defaults)
    private lazy var hotKeys = CaptureHotKeys(defaults: defaults)
    private let loginItem: LoginItem?
    private var editor: EditorWindowController?
    private var window: NSWindow? { editor?.existingWindow }
    private var settings: NSWindow?
    private var aboutWindow: AboutWindow?
    private var statusItem: NSStatusItem?
    private weak var delayItem: NSMenuItem?
    private var confirmation: Task<Void, Never>?
    private var updater: SPUStandardUpdaterController?
    private var checkingQuit = false
    private var editActions: [(item: NSMenuItem, textAction: Selector)] = []

    init(defaults: UserDefaults = .standard, loginItem: LoginItem? = nil) {
        self.defaults = defaults
        self.loginItem = loginItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let loginLaunch = LoginItem.wasLaunchedAtLogin(NSAppleEventManager.shared().currentAppleEvent)
        NSWindow.allowsAutomaticWindowTabbing = false
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first == "--sample-previews" {
            guard arguments.count == 3, !arguments[2].isEmpty else {
                fputs("Usage: SnipSnapSend --sample-previews <directory>\n", stderr)
                exit(2)
            }
            NSApp.setActivationPolicy(.regular)
            PreviewCapture.run(directory: URL(fileURLWithPath: arguments[2], isDirectory: true))
            return
        }

        // Local development builds omit both the feed and the signing key.
        let info = Bundle.main.infoDictionary
        if let key = info?["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
           let feed = info?["SUFeedURL"] as? String, URL(string: feed)?.scheme == "https" {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
        installStatusItem()
        hotKeys.onPress = { [weak self] mode in
            guard let self, self.available else { return }
            self.workspace.capture(mode)
        }
        hotKeys.onChange = { [weak self] in self?.refreshStatusShortcuts() }
        hotKeys.start()
        configureWindows(launchedAtLogin: loginLaunch)
    }

    func configureWindows(launchedAtLogin: Bool) {
        let host = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        host.sizingOptions = []
        let editor = EditorWindowController(content: host, delegate: self)
        self.editor = editor
        workspace.editor = editor
        installMenus()
        workspace.showSettings = { [weak self] in self?.showSettings() }
        workspace.onCaptureStart = { [weak self] in
            self?.settings?.close()
            self?.aboutWindow?.close()
            self?.confirmation?.cancel()
            self?.statusItem?.button?.title = ""
        }
        workspace.onCountdown = { [weak self] remaining in
            self?.statusItem?.button?.title = remaining.map { "\($0)s" } ?? ""
        }
        workspace.onStatusMessage = { [weak self] message in
            self?.confirmation?.cancel()
            self?.statusItem?.button?.title = message
            self?.confirmation = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.statusItem?.button?.title = ""
            }
        }
        if launchedAtLogin { NSApp.setActivationPolicy(.accessory) }
        else { workspace.showEditor() }
    }

    private var available: Bool {
        !checkingQuit && !workspace.busy && NSApp.modalWindow == nil && window?.attachedSheet == nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== window || available
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === settings {
            hotKeys.stopRecording()
            settings = nil
        } else if closing === aboutWindow {
            aboutWindow = nil
        } else if closing === window {
            editor?.willClose(closing)
        } else { return }

        // Closing the native windows removes their switcher entries. Accessory
        // mode also removes the placeholder for an app with no open windows.
        if window == nil && settings == nil && aboutWindow == nil {
            if NSApp.isActive { NSApp.deactivate() }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if available { workspace.showEditor() }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard available else { return .terminateCancel }
        checkingQuit = true
        defer { checkingQuit = false }
        hotKeys.stopRecording()
        if workspace.tabs.contains(where: { $0.dirty }) { workspace.showEditor() }
        return workspace.canQuit() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys.shutdown()
        confirmation?.cancel()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    private func showSettings() {
        guard available else { return }
        NSApp.setActivationPolicy(.regular)
        if settings == nil {
            let view = CaptureSettingsView(hotKeys: hotKeys, workspace: workspace, loginItem: loginItem ?? LoginItem())
            let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
            panel.styleMask = [.titled, .closable]
            panel.title = "Settings"
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.center()
            settings = panel
        }
        NSApp.unhide(nil)
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private enum Command: Int {
        case open = 1, save, saveAll, close, deleteAll, undo, redo, copy, paste, combine
        case next, previous, samples
        case editor, settings, capture, cancelCountdown, setDelay, resetDelay, pointer, about, closeToMenuBar
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let command = Command(rawValue: menuItem.tag) else { return false }
        if command == .cancelCountdown { return workspace.countdown != nil }
        if command == .close, workspace.labelRequest?.panel?.isKeyWindow == true {
            menuItem.title = "Close Window"
            return true
        }
        guard available else { return false }
        switch command {
        case .capture:
            return (menuItem.representedObject as? FrozenCapture.Mode) != .repeatLast || workspace.canRepeat
        case .settings, .editor, .about: return true
        case .closeToMenuBar: return window != nil || settings != nil || aboutWindow != nil
        case .pointer:
            menuItem.state = workspace.options.includePointer ? .on : .off
            return true
        case .setDelay:
            menuItem.state = (menuItem.representedObject as? Int) == workspace.options.delay ? .on : .off
            return true
        case .resetDelay:
            menuItem.state = workspace.options.resetDelay ? .on : .off
            return true
        case .close where settings?.isKeyWindow == true || aboutWindow?.isKeyWindow == true:
            menuItem.title = "Close Window"
            return true
        default: break
        }
        guard window?.isKeyWindow == true else { return false }
        switch command {
        case .save, .copy: return workspace.active != nil
        case .saveAll, .deleteAll: return !workspace.tabs.isEmpty
        case .combine, .next, .previous: return workspace.tabs.count >= 2
        case .undo: return workspace.active?.canUndo == true
        case .redo: return workspace.active?.canRedo == true
        case .close:
            menuItem.title = workspace.active == nil ? "Close Window" : "Close Tab"
            return true
        default: return true
        }
    }

    @objc private func runCommand(_ item: NSMenuItem) {
        guard validateMenuItem(item), let command = Command(rawValue: item.tag) else { return }
        switch command {
        case .open: workspace.openFiles()
        case .save: workspace.saveActive()
        case .saveAll: workspace.saveAll()
        case .close:
            if workspace.labelRequest != nil { workspace.cancelLabel() }
            else if aboutWindow?.isKeyWindow == true { aboutWindow?.performClose(item) }
            else if settings?.isKeyWindow == true { settings?.performClose(item) }
            else if workspace.active == nil { window?.performClose(item) }
            else { workspace.closeActive() }
        case .deleteAll: workspace.deleteAll()
        case .undo: workspace.undo()
        case .redo: workspace.redo()
        case .copy: workspace.copyImage()
        case .paste: workspace.pasteImage()
        case .combine: workspace.combine()
        case .capture:
            if let mode = item.representedObject as? FrozenCapture.Mode { workspace.capture(mode) }
        case .editor: workspace.showEditor()
        case .settings: showSettings()
        case .about:
            hotKeys.stopRecording()
            NSApp.setActivationPolicy(.regular)
            if aboutWindow == nil {
                aboutWindow = AboutWindow.make(updater: updater)
                aboutWindow?.delegate = self
            }
            aboutWindow?.show()
        case .closeToMenuBar:
            // Only the local menu shortcut takes this path. Explicit Quit,
            // Sparkle relaunches and logout retain the normal save prompt.
            settings?.close()
            aboutWindow?.close()
            window?.close()
        case .cancelCountdown: workspace.cancelCountdown()
        case .setDelay:
            if let seconds = item.representedObject as? Int { workspace.options.delay = seconds }
        case .resetDelay: workspace.options.resetDelay.toggle()
        case .pointer: workspace.options.includePointer.toggle()
        case .next: workspace.cycle(1)
        case .previous: workspace.cycle(-1)
        case .samples: workspace.showSamples()
        }
    }

    // The editor uses its own per-tab history. In file panels and text fields,
    // let the native responder chain validate and handle the same shortcuts.
    private func routeEditActions(toEditor: Bool) {
        for (item, textAction) in editActions {
            item.target = toEditor ? self : nil
            item.action = toEditor ? #selector(runCommand(_:)) : textAction
            if toEditor {
                if item.tag == Command.undo.rawValue { item.title = "Undo" }
                if item.tag == Command.redo.rawValue { item.title = "Redo" }
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) { routeEditActions(toEditor: false) }
    func windowDidBecomeKey(_ notification: Notification) { refreshEditActions() }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusItem?.menu {
            menu.item(withTag: Command.cancelCountdown.rawValue)?.isHidden = workspace.countdown == nil
            let seconds = workspace.options.delay
            delayItem?.title = seconds == 0 ? "Capture Delay" : "Capture Delay (\(seconds)s)"
        } else {
            refreshEditActions()
        }
    }

    private func refreshEditActions() {
        routeEditActions(toEditor: available && window?.isKeyWindow == true && !(window?.firstResponder is NSText))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ command: Command, _ title: String, _ key: String = "",
                     shift: Bool = false, textAction: Selector? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: #selector(runCommand(_:)), keyEquivalent: key)
        item.target = self
        item.tag = command.rawValue
        item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
        if let textAction { editActions.append((item, textAction)) }
        return item
    }

    private func addUpdateItem(to menu: NSMenu) {
        guard let updater else { return }
        menu.addItem(withTitle: AboutInfo.updateTitle, action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                     keyEquivalent: "").target = updater
    }

    private func addCaptureItems(to menu: NSMenu, editor: Bool) {
        // Preserve the editor's local shortcuts. Carbon alone dispatches global
        // bindings, which the status menu displays as labels.
        let local: [FrozenCapture.Mode: String] = [.region: "r", .display: "d", .color: "p"]
        for mode in FrozenCapture.Mode.allCases {
            let key = editor ? (local[mode] ?? "") : ""
            add(menu, .capture, mode.title, key, shift: true).representedObject = mode
        }
    }

    private func refreshStatusShortcuts() {
        guard let menu = statusItem?.menu else { return }
        for item in menu.items {
            guard let mode = item.representedObject as? FrozenCapture.Mode else { continue }
            let shortcut = hotKeys.label(for: mode)
            item.title = mode.title + (shortcut.map { "    \($0)" } ?? "")
        }
        menu.item(withTag: Command.settings.rawValue)?.title = hotKeys.failed.isEmpty
            ? "Settings…" : "Settings… (\(hotKeys.failed.count) unavailable)"
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        let icon = SnipSnapSendApp.icon.copy() as? NSImage
        icon?.size = NSSize(width: 18, height: 18)
        item.button?.image = icon
        item.button?.imagePosition = .imageLeft
        item.button?.toolTip = "Snip Snap Send"
        item.button?.setAccessibilityLabel("Snip Snap Send")

        let menu = NSMenu()
        menu.delegate = self
        add(menu, .cancelCountdown, "Cancel Countdown").isHidden = true
        addCaptureItems(to: menu, editor: false)
        menu.addItem(.separator())
        let delay = NSMenu(title: "Capture Delay")
        delayItem = menu.addItem(withTitle: delay.title, action: nil, keyEquivalent: "")
        delayItem?.submenu = delay
        for seconds in CaptureOptions.delayPresets {
            let title = seconds == 0 ? "Off" : "\(seconds) second\(seconds == 1 ? "" : "s")"
            add(delay, .setDelay, title).representedObject = seconds
        }
        delay.addItem(.separator())
        add(delay, .resetDelay, "Reset After Capture")
        add(menu, .pointer, "Include Mouse Pointer")
        menu.addItem(.separator())
        add(menu, .editor, "Show Editor")
        add(menu, .settings, "Settings…")
        add(menu, .about, "About Snip Snap Send")
        addUpdateItem(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Snip Snap Send", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "").target = NSApp
        item.menu = menu
    }

    private func installMenus() {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = submenu("Snip Snap Send")
        add(app, .about, "About Snip Snap Send")
        addUpdateItem(to: app)
        app.addItem(.separator())
        add(app, .settings, "Settings…", ",")
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        app.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Snip Snap Send", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
                    keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        add(app, .closeToMenuBar, "Close to Menu Bar", "q")
        app.addItem(withTitle: "Quit Snip Snap Send", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")

        let file = submenu("File")
        add(file, .open, "Open Images…", "o")
        add(file, .close, "Close Tab", "w")
        file.addItem(.separator())
        add(file, .save, "Save…", "s")
        add(file, .saveAll, "Save All…", "s", shift: true)
        file.addItem(.separator())
        add(file, .deleteAll, "Delete All Tabs…")

        let edit = submenu("Edit")
        edit.delegate = self
        add(edit, .undo, "Undo", "z", textAction: NSSelectorFromString("undo:"))
        add(edit, .redo, "Redo", "z", shift: true, textAction: NSSelectorFromString("redo:"))
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        add(edit, .copy, "Copy", "c", textAction: #selector(NSText.copy(_:)))
        add(edit, .paste, "Paste", "v", textAction: #selector(NSText.paste(_:)))
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        add(edit, .combine, "Combine Images…", "k")

        let capture = submenu("Capture")
        addCaptureItems(to: capture, editor: true)

        let windows = submenu("Window")
        add(windows, .editor, "Show Editor")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windows.addItem(.separator())
        add(windows, .previous, "Show Previous Tab", "[", shift: true)
        add(windows, .next, "Show Next Tab", "]", shift: true)

        let help = submenu("Help")
        add(help, .samples, "Open Sample Images")
        NSApp.mainMenu = bar
        NSApp.servicesMenu = services
        NSApp.windowsMenu = windows
        NSApp.helpMenu = help
    }
}
