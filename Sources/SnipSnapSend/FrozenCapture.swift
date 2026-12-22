import AppKit
import ScreenCaptureKit

/// One capture session at a time. The owning editor manages its own visibility and clipboard.
@MainActor
final class FrozenCapture: NSObject {
    enum Mode { case region, display, color }
    enum Outcome {
        case screenshot(CGImage, Date)
        case color(String)
        case cancelled
        case failure(String)
    }

    private var completion: ((Outcome) -> Void)?
    private var pending: Task<Void, Never>?
    private var keyMonitor: Any?
    private var overlays: [CaptureWindow] = []

    func start(_ mode: Mode, completion: @escaping (Outcome) -> Void) {
        guard self.completion == nil else {
            completion(.failure("A capture is already in progress."))
            return
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            completion(.failure("Allow screen recording for Snip Snap Send in System Settings → Privacy & Security, then quit and reopen the app."))
            return
        }

        self.completion = completion
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.finish(.cancelled)
            return nil
        }
        for name in [NSApplication.didChangeScreenParametersNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(cancelSession(_:)), name: name, object: NSApp)
        }

        pending = Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                let screens = NSScreen.screens
                let ids = screens.compactMap {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                }
                let displays = ids.compactMap { id in content.displays.first { $0.displayID == id } }
                guard !displays.isEmpty, displays.count == screens.count else {
                    finish(.failure("The display layout changed. Try capturing again."))
                    return
                }
                let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                let capturedAt = Date()
                // Request all frames before adding any overlay, including on mixed-density displays.
                let images = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
                    for (index, display) in displays.enumerated() {
                        group.addTask {
                            let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
                            if #available(macOS 14.2, *) { filter.includeMenuBar = true }
                            let config = SCStreamConfiguration()
                            let scale = CGFloat(filter.pointPixelScale)
                            config.width = Int((filter.contentRect.width * scale).rounded())
                            config.height = Int((filter.contentRect.height * scale).rounded())
                            config.showsCursor = false
                            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                            return (index, image)
                        }
                    }
                    var result: [(Int, CGImage)] = []
                    for try await frame in group { result.append(frame) }
                    return result
                }
                try Task.checkCancellation()
                for (index, image) in images {
                    let screen = screens[index]
                    let overlay = CaptureWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                    overlay.isReleasedWhenClosed = false
                    overlay.level = .screenSaver
                    overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                    overlay.hasShadow = false
                    overlay.animationBehavior = .none
                    overlay.acceptsMouseMovedEvents = true
                    overlay.setFrame(screen.frame, display: false)
                    let view = FrozenView(size: screen.frame.size, image: image, capturedAt: capturedAt, mode: mode) { [weak self] in
                        self?.finish($0)
                    }
                    overlay.contentView = view
                    overlay.makeFirstResponder(view)
                    overlays.append(overlay)
                }
                NSApp.activate()
                for overlay in overlays { overlay.orderFrontRegardless() }
                let active = overlays.first { $0.frame.contains(NSEvent.mouseLocation) } ?? overlays.first
                active?.makeKeyAndOrderFront(nil)
            } catch {
                // A cancelled task may finish after a subsequent session has started.
                guard !Task.isCancelled else { return }
                finish(.failure("Couldn’t capture the screen. \(error.localizedDescription)"))
            }
        }
    }

    @objc private func cancelSession(_ notification: Notification) { finish(.cancelled) }

    private func finish(_ outcome: Outcome) {
        guard let callback = completion else { return }
        completion = nil
        pending?.cancel()
        pending = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NotificationCenter.default.removeObserver(self)
        for window in overlays {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        overlays.removeAll()
        callback(outcome)
    }
}

private final class CaptureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Both the flipped overlay and CGImage rows start at the top left. Use each
/// returned bitmap's actual dimensions, independent of the editor's screen.
struct FrozenGeometry {
    let bounds: CGRect
    let pixels: CGSize

    private func position(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - bounds.minX) * pixels.width / bounds.width,
                y: (point.y - bounds.minY) * pixels.height / bounds.height)
    }

    func pixel(at point: CGPoint) -> CGRect {
        let p = position(point)
        return CGRect(x: min(max(0, floor(p.x)), pixels.width - 1),
                      y: min(max(0, floor(p.y)), pixels.height - 1), width: 1, height: 1)
    }

    func selection(from start: CGPoint, to end: CGPoint) -> CGRect? {
        let a = position(start), b = position(end)
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                          width: abs(b.x - a.x), height: abs(b.y - a.y))
        guard !rect.isEmpty else { return nil }
        let clipped = rect.integral.intersection(CGRect(origin: .zero, size: pixels))
        return clipped.isEmpty ? nil : clipped
    }
}

private final class FrozenView: NSView {
    private let image: CGImage
    private let background: NSImage
    private let capturedAt: Date
    private let mode: FrozenCapture.Mode
    private let complete: (FrozenCapture.Outcome) -> Void
    private var anchor: CGPoint?
    private var pointer: CGPoint?
    private var geometry: FrozenGeometry {
        FrozenGeometry(bounds: bounds, pixels: CGSize(width: image.width, height: image.height))
    }

    init(size: CGSize, image: CGImage, capturedAt: Date, mode: FrozenCapture.Mode,
         complete: @escaping (FrozenCapture.Outcome) -> Void) {
        self.image = image
        self.background = NSImage(cgImage: image, size: size)
        self.capturedAt = capturedAt
        self.mode = mode
        self.complete = complete
        super.init(frame: CGRect(origin: .zero, size: size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cancelOperation(_ sender: Any?) { complete(.cancelled) }
    override func rightMouseDown(with event: NSEvent) { complete(.cancelled) }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        if anchor == nil { updatePointer(nil) }
    }
    override func mouseMoved(with event: NSEvent) {
        updatePointer(convert(event.locationInWindow, from: nil))
    }
    private func updatePointer(_ point: CGPoint?) {
        let previous = hintStrip
        pointer = point
        if mode == .region, anchor != nil {
            needsDisplay = true
        } else if mode == .color || previous != hintStrip {
            // Moving over a frozen display should not redraw all its pixels.
            setNeedsDisplay(previous)
            setNeedsDisplay(hintStrip)
        }
    }
    private var hintStrip: CGRect {
        let bottom = bounds.maxY - 96
        return CGRect(x: bounds.minX, y: (pointer?.y ?? 0) > bottom ? bounds.minY : bottom,
                      width: bounds.width, height: 96)
    }
    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        mouseMoved(with: event)
    }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseUp(with event: NSEvent) {
        guard let start = anchor else { return }
        anchor = nil
        let end = convert(event.locationInWindow, from: nil)
        switch mode {
        case .display:
            complete(.screenshot(image, capturedAt))
        case .color:
            guard let hex = color(at: end) else {
                complete(.failure("Couldn’t read this pixel as an sRGB color."))
                return
            }
            complete(.color(hex))
        case .region:
            guard let rect = geometry.selection(from: start, to: end) else {
                needsDisplay = true
                return
            }
            // CGImage.cropping retains the entire display. Detach selected pixels
            // before giving them to a tab so the rest of the screen can be released.
            guard let crop = image.cropping(to: rect),
                  let space = crop.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: crop.width, height: crop.height,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                complete(.failure("Couldn’t allocate the selected image."))
                return
            }
            context.draw(crop, in: CGRect(origin: .zero, size: rect.size))
            guard let result = context.makeImage() else {
                complete(.failure("Couldn’t create the selected image."))
                return
            }
            complete(.screenshot(result, capturedAt))
        }
    }

    private func color(at point: CGPoint) -> String? {
        guard let pixel = image.cropping(to: geometry.pixel(at: point)),
              let rgb = NSBitmapImageRep(cgImage: pixel).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
    }

    override func draw(_ dirtyRect: NSRect) {
        background.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        var message: String
        switch mode {
        case .color:
            let hex = pointer.flatMap { color(at: $0) }
            message = hex.map { "\($0)   ·   Click to copy" } ?? "Click a color to copy its hex value"
        case .display:
            message = "Click to capture this display"
        case .region:
            message = "Drag to capture a region"
            let shade = NSBezierPath(rect: bounds)
            shade.windingRule = .evenOdd
            if let anchor, let pointer, let pixels = geometry.selection(from: anchor, to: pointer) {
                let selection = CGRect(x: min(anchor.x, pointer.x), y: min(anchor.y, pointer.y),
                                       width: abs(anchor.x - pointer.x), height: abs(anchor.y - pointer.y)).intersection(bounds)
                shade.append(NSBezierPath(rect: selection))
                NSColor.white.setStroke()
                NSBezierPath(rect: selection).stroke()
                message = "\(Int(pixels.width)) × \(Int(pixels.height)) px"
            }
            NSColor.black.withAlphaComponent(0.30).setFill()
            shade.fill()
        }
        let label = NSAttributedString(string: message + "    ·    Esc to cancel", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = label.size()
        let y = hintStrip.midY - size.height / 2
        let rect = CGRect(x: bounds.midX - size.width / 2, y: y, width: size.width, height: size.height)
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -15, dy: -9), xRadius: 10, yRadius: 10).fill()
        label.draw(at: rect.origin)
    }
}
