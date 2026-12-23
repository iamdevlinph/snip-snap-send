import AppKit
import ScreenCaptureKit

/// Coordinates in these descriptors are local, top-left display pixels. Repeat
/// retains only a target, never the previous screenshot or frozen frames.
struct FrozenArea: Equatable {
    let rect: CGRect
    var path: [CGPoint] = []

    static func validSize(width: Int, height: Int) -> Bool {
        (1...32768).contains(width) && (1...32768).contains(height) && width * height <= 64_000_000
    }

    static func fixed(center: CGPoint, size: CGSize, in pixels: CGSize) -> FrozenArea? {
        guard size.width >= 1, size.height >= 1, size.width <= pixels.width, size.height <= pixels.height else { return nil }
        let x = min(pixels.width - size.width, max(0, round(center.x - size.width / 2)))
        let y = min(pixels.height - size.height, max(0, round(center.y - size.height / 2)))
        return FrozenArea(rect: CGRect(origin: CGPoint(x: x, y: y), size: size))
    }

    static func freehand(_ points: [CGPoint]) -> FrozenArea? {
        guard points.count >= 3 else { return nil }
        let a = points[0]
        guard let b = points.first(where: { $0 != a }),
              points.contains(where: { abs((b.x-a.x)*($0.y-a.y) - (b.y-a.y)*($0.x-a.x)) > 0.1 })
        else { return nil }
        let path = CGMutablePath()
        path.addLines(between: points)
        return FrozenArea(rect: path.boundingBoxOfPath.integral, path: points)
    }

    func extract(from image: CGImage) -> CGImage? {
        // Detach the clipped pixels. CGImage.cropping alone retains the whole screen.
        guard CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(rect),
              !rect.isEmpty, let crop = image.cropping(to: rect),
              let space = crop.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: crop.width, height: crop.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(origin: .zero, size: rect.size)
        if !path.isEmpty {
            context.clear(bounds)
            let clip = CGMutablePath()
            clip.addLines(between: path.map { CGPoint(x: $0.x - rect.minX, y: rect.maxY - $0.y) })
            clip.closeSubpath()
            context.addPath(clip)
            context.clip(using: .evenOdd)
        }
        context.draw(crop, in: bounds)
        return context.makeImage()
    }
}

struct FrozenScreenTarget: Equatable {
    let id: CGDirectDisplayID
    let points: CGSize
    let pixels: CGSize
    let area: FrozenArea?

    func matches(id: CGDirectDisplayID, points: CGSize, pixels: CGSize) -> Bool {
        self.id == id && self.points == points && self.pixels == pixels
    }
}

struct FrozenWindowTarget: Equatable {
    let id: CGWindowID
    let pid: pid_t

    static func ordered(_ info: [[String: Any]], excluding ownPID: pid_t) -> [Self] {
        info.compactMap { entry in
            guard let id = entry[kCGWindowNumber as String] as? NSNumber,
                  let pid = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  pid.int32Value != ownPID, pid.int32Value > 0,
                  (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  ((entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? NSNumber, let height = bounds["Height"] as? NSNumber,
                  width.doubleValue >= 20, height.doubleValue >= 20 else { return nil }
            return Self(id: id.uint32Value, pid: pid.int32Value)
        }
    }

    func resolve(in windows: [SCWindow]) -> SCWindow? {
        windows.first { $0.windowID == id && $0.owningApplication?.processID == pid &&
            $0.isOnScreen && $0.windowLayer == 0 && !$0.frame.isEmpty }
    }
}

@MainActor
final class FrozenCapture: NSObject {
    enum Mode: String, CaseIterable, Identifiable {
        case region, repeatLast, activeScreen, display, activeWindow, color, window, fixed, freehand
        var id: String { rawValue }
        var title: String {
            switch self {
            case .region: return "Capture Region"
            case .repeatLast: return "Repeat Last Capture"
            case .activeScreen: return "Capture Active Screen"
            case .display: return "Choose Display"
            case .activeWindow: return "Capture Active Window"
            case .color: return "Pick Color"
            case .window: return "Choose Window"
            case .fixed: return "Fixed-Size Region"
            case .freehand: return "Freehand Region"
            }
        }
    }
    enum Outcome {
        case screenshot(CGImage, Date)
        case color(String)
        case cancelled
        case failure(String)
    }
    private enum Target {
        case screen(FrozenScreenTarget)
        case window(FrozenWindowTarget)
    }
    private var previous: Target?
    var canRepeat: Bool { previous != nil }
    private var completion: ((Outcome) -> Void)?
    private var pending: Task<Void, Never>?
    private var keyMonitor: Any?
    private var overlays: [CaptureWindow] = []
    private var presentation: CapturePresentation?
    private var keepWorking = false

    private func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    func start(_ mode: Mode, keepWorking: Bool, completion: @escaping (Outcome) -> Void) {
        guard self.completion == nil else {
            completion(.failure("A capture is already in progress."))
            return
        }
        if mode == .repeatLast, previous == nil {
            completion(.failure("Take a screenshot first to use Repeat Last Capture."))
            return
        }
        let defaults = UserDefaults.standard
        let pointerVisible = mode != .color && defaults.bool(forKey: "includePointer")
        let copyShortcut = mode == .color ? CaptureBindings(defaults: defaults).copyColor : nil
        let width = defaults.object(forKey: "fixedWidth") as? Int ?? 800
        let height = defaults.object(forKey: "fixedHeight") as? Int ?? 600
        if mode == .fixed, !FrozenArea.validSize(width: width, height: height) {
            completion(.failure("Use 1–32,768 pixels per side and at most 64 megapixels."))
            return
        }
        // Snapshot the pointer and actual front-to-back order before any prompt,
        // application activation, or async work can change the intended target.
        let pointer = NSEvent.mouseLocation
        let activeID = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }.flatMap { displayID($0) }
        var order: [FrozenWindowTarget] = []
        if mode == .activeWindow || mode == .window {
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                  kCGNullWindowID) as? [[String: Any]] ?? []
            order = FrozenWindowTarget.ordered(info, excluding: ProcessInfo.processInfo.processIdentifier)
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            completion(.failure("Allow screen recording for Snip Snap Send in System Settings → Privacy & Security, then quit and reopen the app."))
            return
        }
        self.completion = completion
        self.keepWorking = keepWorking
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(cancelSession(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.finish(.cancelled)
                return nil
            }
            let views = self.overlays.compactMap { $0.contentView as? FrozenView }
            let current = views.first(where: { $0.selecting }) ?? views.first(where: { $0.underMouse })
            return current?.handleKey(event) == true ? nil : event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(cancelSession(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        pending = Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                var repeatScreen: FrozenScreenTarget?
                if mode == .repeatLast, let previous {
                    switch previous {
                    case .window(let target):
                        try await takeWindow(target, from: content, pointerVisible: pointerVisible)
                        return
                    case .screen(let target): repeatScreen = target
                    }
                }
                if mode == .activeWindow {
                    guard let target = order.first else {
                        finish(.failure("No ordinary app window is available on this desktop."))
                        return
                    }
                    try await takeWindow(target, from: content, pointerVisible: pointerVisible)
                    return
                }
                let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                if mode == .activeScreen || repeatScreen != nil {
                    guard let id = repeatScreen?.id ?? activeID,
                          let screen = NSScreen.screens.first(where: { displayID($0) == id }),
                          let display = content.displays.first(where: { $0.displayID == id }) else {
                        finish(.failure("The selected display is no longer available. Choose a display again."))
                        return
                    }
                    let capturedAt = Date()
                    let image = try await Self.frame(display, excluded: excluded, pointerVisible: pointerVisible)
                    try Task.checkCancellation()
                    let size = CGSize(width: image.width, height: image.height)
                    if let repeatScreen, !repeatScreen.matches(id: id, points: screen.frame.size, pixels: size) {
                        finish(.failure("The display resolution changed. Select a new capture area."))
                        return
                    }
                    takeScreen(image, at: capturedAt, id: id, size: screen.frame.size, area: repeatScreen?.area)
                    return
                }
                let screens = NSScreen.screens
                let displays = screens.compactMap { screen in
                    content.displays.first { $0.displayID == displayID(screen) }
                }
                guard !displays.isEmpty, displays.count == screens.count else {
                    finish(.failure("The display layout changed. Try capturing again."))
                    return
                }
                let windows = order.compactMap { target in
                    target.resolve(in: content.windows).map { (target, $0.frame) }
                }
                if mode == .window, windows.isEmpty {
                    finish(.failure("No ordinary app window is available on this desktop."))
                    return
                }
                let fixed = CGSize(width: width, height: height)
                let capturedAt = Date()
                let images = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
                    for (index, display) in displays.enumerated() {
                        group.addTask { (index, try await Self.frame(display, excluded: excluded, pointerVisible: pointerVisible)) }
                    }
                    var result: [(Int, CGImage)] = []
                    for try await frame in group { result.append(frame) }
                    return result
                }
                try Task.checkCancellation()
                if mode == .fixed, !images.contains(where: { $0.1.width >= width && $0.1.height >= height }) {
                    finish(.failure("This fixed size won’t fit on any display. Choose smaller dimensions."))
                    return
                }
                for (index, image) in images {
                    let screen = screens[index], display = displays[index]
                    let candidates = windows.map { target, frame in
                        (target, frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY))
                    }
                    let overlay = CaptureWindow(frame: screen.frame)
                    let view = FrozenView(size: screen.frame.size, image: image, mode: mode, fixed: fixed,
                                          windows: candidates, copyShortcut: copyShortcut) { [weak self] pick in
                        guard let self else { return }
                        switch pick {
                        case .area(let area):
                            self.takeScreen(image, at: capturedAt, id: display.displayID, size: screen.frame.size, area: area)
                        case .window(let target): self.pickWindow(target, pointerVisible: pointerVisible)
                        case .color(let value): self.finish(.color(value))
                        case .cancelled: self.finish(.cancelled)
                        case .failure(let message): self.finish(.failure(message))
                        }
                    }
                    overlay.contentView = view
                    overlay.makeFirstResponder(view)
                    overlays.append(overlay)
                }
                // Freeze every display before borrowing focus for the cursor.
                presentation = CapturePresentation(overlays)
                NotificationCenter.default.addObserver(self, selector: #selector(cancelSession(_:)),
                    name: NSApplication.didResignActiveNotification, object: NSApp)
            } catch {
                if !Task.isCancelled { finish(.failure("Couldn’t capture the screen. \(error.localizedDescription)")) }
            }
        }
    }

    nonisolated private static func frame(_ display: SCDisplay, excluded: [SCRunningApplication], pointerVisible: Bool) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        if #available(macOS 14.2, *) { filter.includeMenuBar = true }
        return try await bitmap(filter, pointerVisible: pointerVisible)
    }

    nonisolated private static func bitmap(_ filter: SCContentFilter, pointerVisible: Bool) async throws -> CGImage {
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = pointerVisible
        config.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func takeScreen(_ image: CGImage, at timestamp: Date, id: CGDirectDisplayID, size: CGSize, area: FrozenArea?) {
        let result: CGImage
        if let area {
            guard let clipped = area.extract(from: image) else {
                finish(.failure("Couldn’t create the selected image. Try selecting a smaller area."))
                return
            }
            result = clipped
        } else { result = image }
        previous = .screen(FrozenScreenTarget(id: id, points: size, pixels: CGSize(width: image.width, height: image.height), area: area))
        finish(.screenshot(result, timestamp))
    }

    private func pickWindow(_ target: FrozenWindowTarget, pointerVisible: Bool) {
        for overlay in overlays { overlay.ignoresMouseEvents = true }
        pending = Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                try await takeWindow(target, from: content, pointerVisible: pointerVisible)
            }
            catch {
                if !Task.isCancelled { finish(.failure("Couldn’t capture the selected window. \(error.localizedDescription)")) }
            }
        }
    }

    private func takeWindow(_ target: FrozenWindowTarget, from content: SCShareableContent, pointerVisible: Bool) async throws {
        guard let window = target.resolve(in: content.windows) else {
            finish(.failure("The selected window is no longer visible. Restore it or pick another window."))
            return
        }
        let capturedAt = Date()
        let image = try await Self.bitmap(SCContentFilter(desktopIndependentWindow: window), pointerVisible: pointerVisible)
        try Task.checkCancellation()
        previous = .window(target)
        finish(.screenshot(image, capturedAt))
    }

    @objc private func cancelSession(_ notification: Notification) {
        // A user switching apps or Spaces has already chosen a new destination.
        let switchedAway = notification.name == NSWorkspace.activeSpaceDidChangeNotification ||
            notification.name == NSApplication.didResignActiveNotification
        finish(.cancelled, switchedAway: switchedAway)
    }

    private func finish(_ outcome: Outcome, switchedAway: Bool = false) {
        guard let callback = completion else { return }
        completion = nil
        pending?.cancel()
        pending = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        let returnFocus: Bool
        switch outcome {
        case .cancelled, .color: returnFocus = !switchedAway
        case .screenshot: returnFocus = keepWorking
        case .failure: returnFocus = false
        }
        presentation?.end(returnFocus: returnFocus)
        presentation = nil
        for window in overlays {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        overlays.removeAll()
        callback(outcome)
    }
}

/// A nonactivating panel can be key while another app still owns the system
/// cursor. Request activation only after the selection panel is on this Space.
@MainActor
final class CapturePresentation {
    private var previousApp: NSRunningApplication?
    private var hidCursor = false
    private var focusCheck: Timer?

    init(_ panels: [CaptureWindow]) {
        let front = NSWorkspace.shared.frontmostApplication
        for panel in panels { panel.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        guard let active = panels.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? panels.first else { return }
        active.makeKeyAndOrderFront(nil)
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            // Activating with a visible editor on another desktop can pull the
            // user back there. Draw the crosshair on the frozen frame instead.
            if NSApp.windows.contains(where: { $0.canBecomeMain && $0.isVisible && !$0.isOnActiveSpace }) {
                for panel in panels { (panel.contentView as? FrozenView)?.useOverlayCrosshair() }
                NSCursor.hide()
                hidCursor = true
                return
            }
            previousApp = front
            if active.isVisible, active.isOnActiveSpace { NSApp.activate() }
            // A nonactivating panel can report isKeyWindow and isActive before
            // WindowServer transfers the cursor. Recheck once after ordering.
            focusCheck = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) { [weak self, weak active] _ in
                MainActor.assumeIsolated {
                    guard let active, active.isKeyWindow, active.isVisible, active.isOnActiveSpace,
                          !active.ignoresMouseEvents, let previous = self?.previousApp,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == previous.processIdentifier
                    else { return }
                    NSApp.activate()
                    (active.contentView as? FrozenView)?.setCaptureCursor()
                }
            }
        }
        // Already inside the panel? AppKit may send no mouse-entered event.
        (active.contentView as? FrozenView)?.setCaptureCursor()
    }

    func end(returnFocus: Bool) {
        focusCheck?.invalidate()
        NSCursor.setHiddenUntilMouseMoves(false)
        if hidCursor { NSCursor.unhide() }
        if NSCursor.current == .crosshair { NSCursor.arrow.set() }
        guard returnFocus, let previousApp, !previousApp.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        else { return }
        NSApp.yieldActivation(to: previousApp)
        previousApp.activate(options: [])
    }
}

final class CaptureWindow: NSPanel {
    convenience init(frame: NSRect) {
        self.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hasShadow = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        setFrame(frame, display: false)
    }

    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Both the flipped overlay and CGImage rows start at the top left.
struct FrozenGeometry {
    let bounds: CGRect
    let pixels: CGSize

    func position(_ point: CGPoint) -> CGPoint {
        // A keyboard step followed by the inverse transform must land exactly on
        // the pixel edge, including non-integer display scaling.
        func snapped(_ value: CGFloat) -> CGFloat {
            abs(value.rounded() - value) < 1e-7 ? value.rounded() : value
        }
        return CGPoint(x: snapped((min(bounds.maxX, max(bounds.minX, point.x)) - bounds.minX) * pixels.width / bounds.width),
                       y: snapped((min(bounds.maxY, max(bounds.minY, point.y)) - bounds.minY) * pixels.height / bounds.height))
    }

    func step(from point: CGPoint, dx: Int, dy: Int, allowEdge: Bool) -> CGPoint {
        let p = position(point)
        let inset: CGFloat = allowEdge ? 0 : 1
        let x = min(pixels.width - inset, max(0, floor(p.x) + CGFloat(dx)))
        let y = min(pixels.height - inset, max(0, floor(p.y) + CGFloat(dy)))
        return CGPoint(x: bounds.minX + x * bounds.width / pixels.width,
                       y: bounds.minY + y * bounds.height / pixels.height)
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
        return rect.isEmpty ? nil : rect.integral.intersection(CGRect(origin: .zero, size: pixels))
    }
}

struct FrozenLoupe {
    static let cells: CGFloat = 13
    static let pitch: CGFloat = 12
    static var grid: CGFloat { cells * pitch }

    // Stay on the chosen side until the pointer approaches the panel itself.
    static func frame(in bounds: CGRect, pointer: CGPoint, previous: CGRect?) -> CGRect {
        let size = CGSize(width: grid + 24, height: grid + 66)
        let left = CGRect(origin: CGPoint(x: bounds.minX + 24, y: bounds.minY + 40), size: size)
        let right = CGRect(origin: CGPoint(x: bounds.maxX - 24 - size.width, y: left.minY), size: size)
        let current = previous ?? right
        guard current.insetBy(dx: -48, dy: -48).contains(pointer) else { return current }
        return current == right ? left : right
    }

    // Preserve the center pixel even at a display edge. Missing cells are blank.
    static func sample(pixel: CGPoint, pixels: CGSize, origin: CGPoint) -> (source: CGRect, destination: CGRect) {
        let radius = floor(cells / 2)
        let request = CGRect(x: pixel.x - radius, y: pixel.y - radius, width: cells, height: cells)
        let source = request.intersection(CGRect(origin: .zero, size: pixels))
        let destination = CGRect(x: origin.x + (source.minX - request.minX) * pitch,
                                 y: origin.y + (source.minY - request.minY) * pitch,
                                 width: source.width * pitch, height: source.height * pitch)
        return (source, destination)
    }
}

final class FrozenView: NSView {
    enum Pick {
        case area(FrozenArea?), window(FrozenWindowTarget), color(String), cancelled, failure(String)
    }
    private let image: CGImage
    private let background: NSImage
    private let mode: FrozenCapture.Mode
    private let fixed: CGSize
    private let windows: [(FrozenWindowTarget, CGRect)]
    private let copyShortcut: CaptureShortcut?
    private let complete: (Pick) -> Void
    private var anchor: CGPoint?
    private var pointer: CGPoint?
    private var loupe: CGRect?
    private var keyboardCursor = false
    private var overlayCrosshair = false
    var selecting: Bool { anchor != nil }
    var underMouse: Bool {
        guard let window else { return false }
        return NSMouseInRect(NSEvent.mouseLocation, window.frame, false)
    }
    private var path: [CGPoint] = []
    private var geometry: FrozenGeometry {
        FrozenGeometry(bounds: bounds, pixels: CGSize(width: image.width, height: image.height))
    }

    init(size: CGSize, image: CGImage, mode: FrozenCapture.Mode, fixed: CGSize,
         windows: [(FrozenWindowTarget, CGRect)], copyShortcut: CaptureShortcut?, complete: @escaping (Pick) -> Void) {
        self.image = image
        self.background = NSImage(cgImage: image, size: size)
        self.mode = mode
        self.fixed = fixed
        self.windows = windows
        self.copyShortcut = mode == .color ? copyShortcut : nil
        self.complete = complete
        super.init(frame: CGRect(origin: .zero, size: size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
        // AppKit ignores cursorUpdate with activeAlways. Request it separately
        // for the key panel, and handle mouse events on the other panels too.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func useOverlayCrosshair() {
        overlayCrosshair = true
        needsDisplay = true
    }

    fileprivate func setCaptureCursor() {
        guard !overlayCrosshair, !keyboardCursor, let window, window.isVisible, !window.ignoresMouseEvents else { return }
        NSCursor.crosshair.set()
    }

    override func cursorUpdate(with event: NSEvent) { setCaptureCursor() }
    override func cancelOperation(_ sender: Any?) { complete(.cancelled) }
    override func rightMouseDown(with event: NSEvent) { complete(.cancelled) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let local = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        updatePointer(bounds.contains(local) ? local : nil)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard let window, !window.ignoresMouseEvents else { return false }
        let point = pointer ?? convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        if copyShortcut?.chord.matches(event) == true {
            if !event.isARepeat { confirm(at: point) }
            return true
        }
        guard event.modifierFlags.intersection([.option, .command, .control]).isEmpty else { return false }
        let dx: Int, dy: Int
        switch event.keyCode {
        case 123: (dx, dy) = (-1, 0)
        case 124: (dx, dy) = (1, 0)
        case 125: (dx, dy) = (0, 1)
        case 126: (dx, dy) = (0, -1)
        case 36, 76:
            guard !event.isARepeat else { return true }
            if mode == .region, anchor == nil {
                anchor = geometry.step(from: point, dx: 0, dy: 0, allowEdge: true)
                updatePointer(anchor)
            } else if mode != .freehand || anchor != nil {
                confirm(at: point)
            }
            return true
        default: return false
        }
        // Moving an overlay crosshair avoids system cursor rounding on Retina.
        let next = geometry.step(from: point, dx: dx, dy: dy, allowEdge: mode == .region)
        keyboardCursor = true
        NSCursor.setHiddenUntilMouseMoves(true)
        if mode == .freehand, anchor != nil { path.append(next) }
        updatePointer(next)
        return true
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        if anchor == nil {
            keyboardCursor = false
            updatePointer(nil)
        }
    }
    override func mouseMoved(with event: NSEvent) {
        keyboardCursor = false
        setCaptureCursor()
        updatePointer(convert(event.locationInWindow, from: nil))
    }

    private func updatePointer(_ point: CGPoint?) {
        let previous = hintStrip
        if let pointer { setNeedsDisplay(cursorBox(pointer)) }
        pointer = point
        if let point, keyboardCursor || overlayCrosshair { setNeedsDisplay(cursorBox(point)) }
        if mode == .color {
            if let loupe { setNeedsDisplay(loupe.insetBy(dx: -2, dy: -2)) }
            loupe = point.map { FrozenLoupe.frame(in: bounds, pointer: $0, previous: loupe) }
            if let loupe { setNeedsDisplay(loupe.insetBy(dx: -2, dy: -2)) }
        }
        if mode == .window || mode == .fixed || anchor != nil {
            needsDisplay = true
        } else if previous != hintStrip {
            setNeedsDisplay(previous)
            setNeedsDisplay(hintStrip)
        }
    }

    private func cursorBox(_ point: CGPoint) -> CGRect {
        CGRect(x: point.x - 18, y: point.y - 18, width: 36, height: 36)
    }

    private var hintStrip: CGRect {
        let bottom = bounds.maxY - 96
        return CGRect(x: bounds.minX, y: (pointer?.y ?? 0) > bottom ? bounds.minY : bottom,
                      width: bounds.width, height: 96)
    }

    override func mouseDown(with event: NSEvent) {
        setCaptureCursor()
        let point = clickLocation(event)
        if mode != .region || anchor == nil { anchor = point }
        if mode == .freehand { path = [point] }
        updatePointer(point)
    }

    override func mouseDragged(with event: NSEvent) {
        keyboardCursor = false
        setCaptureCursor()
        let point = convert(event.locationInWindow, from: nil)
        if mode == .freehand { path.append(point) }
        updatePointer(point)
    }

    private func fixedArea(_ point: CGPoint) -> FrozenArea? {
        FrozenArea.fixed(center: geometry.position(point), size: fixed, in: geometry.pixels)
    }

    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        confirm(at: clickLocation(event))
    }

    private func clickLocation(_ event: NSEvent) -> CGPoint {
        if keyboardCursor, let pointer { return pointer }
        return convert(event.locationInWindow, from: nil)
    }

    private func confirm(at end: CGPoint) {
        let start = anchor ?? end
        anchor = nil
        needsDisplay = true
        switch mode {
        case .display: complete(.area(nil))
        case .color:
            guard let sample = color(at: end) else {
                complete(.failure("Couldn’t read this pixel as an sRGB color."))
                return
            }
            complete(.color(sample.hex))
        case .region:
            if let rect = geometry.selection(from: start, to: end) { complete(.area(FrozenArea(rect: rect))) }
        case .fixed:
            if let area = fixedArea(end) { complete(.area(area)) }
        case .freehand:
            path.append(end)
            let area = FrozenArea.freehand(path.map { geometry.position($0) })
            path.removeAll()
            if let area { complete(.area(area)) }
        case .window:
            if let target = windows.first(where: { $0.1.contains(end) }) { complete(.window(target.0)) }
        case .activeWindow, .activeScreen, .repeatLast: break
        }
    }

    private func color(at point: CGPoint) -> (swatch: NSColor, hex: String, rgb: String)? {
        // Convert the source profile directly to byte-ordered sRGB. The preview
        // and pasteboard must agree even when the current display uses P3.
        guard let pixel = image.cropping(to: geometry.pixel(at: point)),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                     space: space, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                        CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.setBlendMode(.copy)
        bitmap.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let data = bitmap.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let r = Int(bytes[0]), g = Int(bytes[1]), b = Int(bytes[2])
        withExtendedLifetime(bitmap) {}
        let rgb = NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        return (rgb, String(format: "#%02X%02X%02X", r, g, b), "\(r), \(g), \(b)")
    }

    private func drawLoupe(_ panel: CGRect, at point: CGPoint) {
        let body = NSBezierPath(roundedRect: panel, xRadius: 13, yRadius: 13)
        NSColor(white: 0.09, alpha: 0.98).setFill()
        body.fill()
        NSColor.white.withAlphaComponent(0.5).setStroke()
        body.stroke()
        let grid = CGRect(x: panel.minX + 12, y: panel.minY + 12, width: FrozenLoupe.grid, height: FrozenLoupe.grid)
        let sample = FrozenLoupe.sample(pixel: geometry.pixel(at: point).origin,
                                        pixels: geometry.pixels, origin: grid.origin)
        if let tile = image.cropping(to: sample.source) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .none
            NSImage(cgImage: tile, size: sample.source.size)
                .draw(in: sample.destination, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        let lines = NSBezierPath()
        for index in 0...Int(FrozenLoupe.cells) {
            let offset = CGFloat(index) * FrozenLoupe.pitch
            lines.move(to: CGPoint(x: grid.minX + offset, y: grid.minY))
            lines.line(to: CGPoint(x: grid.minX + offset, y: grid.maxY))
            lines.move(to: CGPoint(x: grid.minX, y: grid.minY + offset))
            lines.line(to: CGPoint(x: grid.maxX, y: grid.minY + offset))
        }
        NSColor.black.withAlphaComponent(0.25).setStroke()
        lines.stroke()
        let half = FrozenLoupe.pitch / 2
        let target = NSBezierPath(rect: CGRect(x: grid.midX - half, y: grid.midY - half,
                                               width: half * 2, height: half * 2))
        NSColor.black.setStroke()
        target.lineWidth = 4
        target.stroke()
        NSColor.white.setStroke()
        target.lineWidth = 2
        target.stroke()
        guard let value = color(at: point) else { return }
        let box = CGRect(x: grid.minX, y: grid.maxY + 11, width: 32, height: 32)
        let chip = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        value.swatch.setFill()
        chip.fill()
        NSColor.white.withAlphaComponent(0.6).setStroke()
        chip.stroke()
        (value.hex as NSString).draw(at: CGPoint(x: box.maxX + 10, y: box.minY - 3), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 16, weight: .semibold), .foregroundColor: NSColor.white
        ])
        (value.rgb as NSString).draw(at: CGPoint(x: box.maxX + 10, y: box.minY + 18), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor(white: 0.85, alpha: 1)
        ])
    }

    private func drawCrosshair(at point: CGPoint) {
        let lines = NSBezierPath()
        for sign: CGFloat in [-1, 1] {
            lines.move(to: CGPoint(x: point.x + sign * 2, y: point.y))
            lines.line(to: CGPoint(x: point.x + sign * 14, y: point.y))
            lines.move(to: CGPoint(x: point.x, y: point.y + sign * 2))
            lines.line(to: CGPoint(x: point.x, y: point.y + sign * 14))
        }
        NSColor.black.setStroke()
        lines.lineWidth = 3
        lines.stroke()
        NSColor.white.setStroke()
        lines.lineWidth = 1
        lines.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        background.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        var message: String
        var selection: NSBezierPath?
        switch mode {
        case .color:
            let copy = copyShortcut.map { "Click, Return or \($0.display)" } ?? "Click or Return"
            message = "\(copy) to copy HEX    ·    Arrows to move"
        case .display:
            message = "Click to capture this display"
        case .region:
            message = "Drag to capture a region    ·    Arrows to move, Return to select"
            if let anchor, let pointer, let pixels = geometry.selection(from: anchor, to: pointer) {
                let rect = CGRect(x: min(anchor.x, pointer.x), y: min(anchor.y, pointer.y),
                                  width: abs(anchor.x - pointer.x), height: abs(anchor.y - pointer.y))
                selection = NSBezierPath(rect: rect.intersection(bounds))
                message = "\(Int(pixels.width)) × \(Int(pixels.height)) px"
            }
        case .window:
            message = "Click a window to capture it"
            if let pointer, let hit = windows.first(where: { $0.1.contains(pointer) }) {
                selection = NSBezierPath(rect: hit.1.intersection(bounds))
            }
        case .fixed:
            message = "Click to capture \(Int(fixed.width)) × \(Int(fixed.height)) px"
            if let pointer {
                if let area = fixedArea(pointer) {
                    let scale = CGAffineTransform(scaleX: bounds.width / geometry.pixels.width,
                                                  y: bounds.height / geometry.pixels.height)
                    selection = NSBezierPath(rect: area.rect.applying(scale))
                } else { message = "The fixed region is larger than this display" }
            }
        case .freehand:
            message = "Drag around the area to capture"
            if let first = path.first {
                let outline = NSBezierPath()
                outline.move(to: first)
                for point in path.dropFirst() { outline.line(to: point) }
                outline.close()
                selection = outline
            }
        case .activeWindow, .activeScreen, .repeatLast: return
        }
        if mode != .color && mode != .display {
            let shade = NSBezierPath(rect: bounds)
            shade.windingRule = .evenOdd
            if let selection { shade.append(selection) }
            NSColor.black.withAlphaComponent(0.35).setFill()
            shade.fill()
            NSColor.white.setStroke()
            selection?.lineWidth = 1.5
            selection?.stroke()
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
        if let pointer, let loupe { drawLoupe(loupe, at: pointer) }
        if keyboardCursor || overlayCrosshair, let pointer { drawCrosshair(at: pointer) }
    }
}
