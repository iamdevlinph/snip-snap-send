import AppKit

/// Keep the same editor view and workspace even when AppKit needs a new window
/// on another desktop. Only the window itself belongs to a particular Space.
@MainActor
final class EditorWindowController {
    private(set) var window: NSWindow

    init(content: NSView) {
        window = Self.makeWindow(content: content)
        window.center()
    }

    private static func makeWindow(content: NSView) -> NSWindow {
        let size = NSSize(width: 1120, height: 730)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = "Snip Snap Send"
        window.contentView = content
        window.contentMinSize = NSSize(width: 900, height: 550)
        window.setContentSize(size)
        return window
    }

    func prepareForScreenshot(fromAnotherSpace: Bool) {
        let previous = window
        guard fromAnotherSpace, !previous.styleMask.contains(.fullScreen),
              !previous.collectionBehavior.contains(.canJoinAllSpaces),
              previous.attachedSheet == nil, let content = previous.contentView else { return }

        // Reordering an existing window can take the user back to its old
        // Space. Retire it before activating the app on the capture desktop.
        let frame = previous.frame
        let delegate = previous.delegate
        previous.delegate = nil
        previous.orderOut(nil)
        previous.contentView = nil
        previous.close()

        let replacement = Self.makeWindow(content: content)
        replacement.setFrame(frame, display: false)
        replacement.delegate = delegate
        window = replacement
    }
}
