import AppKit
import SwiftUI

@main
struct SnipSnapSendApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        // NSApplication holds a weak reference to its delegate.
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation {
    private let workspace = Workspace()
    private var window: NSWindow?
    private var checkingQuit = false
    private var editActions: [(item: NSMenuItem, textAction: Selector)] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first == "--sample-previews" {
            guard arguments.count == 3, !arguments[2].isEmpty else {
                fputs("Usage: SnipSnapSend --sample-previews <directory>\n", stderr)
                exit(2)
            }
            PreviewCapture.run(workspace: workspace, directory: URL(fileURLWithPath: arguments[2], isDirectory: true))
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 730),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        self.window = window
        workspace.window = window
        window.delegate = self
        window.title = "Snip Snap Send"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let host = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        host.sizingOptions = []
        window.contentView = host
        window.contentMinSize = NSSize(width: 900, height: 550)
        window.setContentSize(NSSize(width: 1120, height: 730))
        window.center()
        installMenus()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private var available: Bool {
        !checkingQuit && !workspace.busy && NSApp.modalWindow == nil && window?.attachedSheet == nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Red close and Quit share one decision, while the window still exists
        // to display a save dialog and to keep editing if the user cancels.
        if sender === window, available { NSApp.terminate(sender) }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard available else { return .terminateCancel }
        checkingQuit = true
        defer { checkingQuit = false }
        return workspace.canQuit() ? .terminateNow : .terminateCancel
    }

    private enum Command: Int {
        case open = 1, save, saveAll, close, deleteAll, undo, redo, copy, paste, combine
        case region, display, color, next, previous, samples
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let command = Command(rawValue: menuItem.tag), available, window?.isKeyWindow == true else { return false }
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
            if workspace.active == nil { window?.performClose(item) }
            else { workspace.closeActive() }
        case .deleteAll: workspace.deleteAll()
        case .undo: workspace.undo()
        case .redo: workspace.redo()
        case .copy: workspace.copyImage()
        case .paste: workspace.pasteImage()
        case .combine: workspace.combine()
        case .region: workspace.capture(.region)
        case .display: workspace.capture(.display)
        case .color: workspace.capture(.color)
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
    func menuNeedsUpdate(_ menu: NSMenu) { refreshEditActions() }

    private func refreshEditActions() {
        routeEditActions(toEditor: available && window?.isKeyWindow == true && !(window?.firstResponder is NSText))
    }

    private func installMenus() {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        func add(_ menu: NSMenu, _ command: Command, _ title: String, _ key: String = "",
                 shift: Bool = false, textAction: Selector? = nil) {
            let item = menu.addItem(withTitle: title, action: #selector(runCommand(_:)), keyEquivalent: key)
            item.target = self
            item.tag = command.rawValue
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
            if let textAction { editActions.append((item, textAction)) }
        }

        let app = submenu("Snip Snap Send")
        app.addItem(withTitle: "About Snip Snap Send", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        app.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Snip Snap Send", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
                    keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Snip Snap Send", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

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
        add(capture, .region, "Capture Region", "r", shift: true)
        add(capture, .display, "Capture Display", "d", shift: true)
        add(capture, .color, "Pick Color", "p", shift: true)

        let windows = submenu("Window")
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
