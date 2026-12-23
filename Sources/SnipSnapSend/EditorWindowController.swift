import AppKit

/// Keep the same editor view and workspace even when AppKit needs a new window
/// on another desktop. Only the window itself belongs to a particular Space.
@MainActor
final class EditorWindowController {
    private let content: NSView
    private weak var delegate: NSWindowDelegate?
    private var lastFrame: NSRect?
    private(set) var existingWindow: NSWindow?

    init(content: NSView, delegate: NSWindowDelegate? = nil) {
        self.content = content
        self.delegate = delegate
    }

    /// Only presentation should create a window. Menu validation, hotkeys and
    /// background captures all run while the app has no switcher entry.
    var window: NSWindow {
        if let existingWindow { return existingWindow }
        let window = Self.makeWindow(content: content)
        if let lastFrame { window.setFrame(lastFrame, display: false) }
        else { window.center() }
        window.delegate = delegate
        existingWindow = window
        return window
    }

    func willClose(_ window: NSWindow) {
        guard window === existingWindow else { return }
        if !window.styleMask.contains(.fullScreen) { lastFrame = window.frame }
        delegate = window.delegate
        window.contentView = nil
        existingWindow = nil
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private static func makeWindow(content: NSView) -> NSWindow {
        let size = NSSize(width: 1120, height: 730)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.title = "Snip Snap Send"
        window.contentView = content
        window.contentMinSize = NSSize(width: 900, height: 550)
        window.setContentSize(size)
        return window
    }

    /// A temporary hide lets Cancel and Pick Color restore the same window.
    func hideForCapture() -> Bool {
        guard let window = existingWindow, window.isVisible, !window.isMiniaturized, !NSApp.isHidden,
              window.isOnActiveSpace else { return false }
        window.orderOut(nil)
        return true
    }

    func prepareForScreenshot(wasVisibleHere: Bool) {
        guard let previous = existingWindow, !wasVisibleHere || !previous.isOnActiveSpace,
              !previous.styleMask.contains(.fullScreen),
              !previous.collectionBehavior.contains(.canJoinAllSpaces),
              previous.attachedSheet == nil else { return }

        // Reordering an existing window can take the user back to its old
        // Space. Retire it before activating the app on the capture desktop.
        previous.orderOut(nil)
        willClose(previous)
        previous.delegate = nil
        previous.close()
    }

    func presentScreenshot(wasVisibleHere: Bool) -> Bool {
        prepareForScreenshot(wasVisibleHere: wasVisibleHere)
        let createdForCapture = existingWindow == nil
        let window = self.window
        // An activation request can switch Spaces. First order the window
        // without activating, then check its actual, visible location.
        if window.styleMask.contains(.fullScreen) && !window.isOnActiveSpace { return false }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        window.orderFrontRegardless()
        guard window.isVisible, window.isOnActiveSpace else {
            // A failed presentation must not leave a new switcher entry. An
            // existing full-screen editor still belongs to its own desktop.
            if createdForCapture { window.close() }
            return false
        }
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return true
    }
}
