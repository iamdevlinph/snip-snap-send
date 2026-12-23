import AppKit
import Carbon
import Combine

struct CaptureModifiers: OptionSet, Hashable, Codable {
    let rawValue: UInt32
    static let control = Self(rawValue: UInt32(controlKey))
    static let option = Self(rawValue: UInt32(optionKey))
    static let shift = Self(rawValue: UInt32(shiftKey))
    static let command = Self(rawValue: UInt32(cmdKey))

    var symbols: String {
        var label = ""
        if contains(.control) { label += "⌃" }
        if contains(.option) { label += "⌥" }
        if contains(.shift) { label += "⇧" }
        if contains(.command) { label += "⌘" }
        return label
    }

    static func from(_ flags: NSEvent.ModifierFlags) -> Self {
        var result: Self = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }
}

// Identify shortcuts by the physical key and modifier mask, never the typed character.
struct CaptureChord: Hashable, Codable {
    let code: UInt32
    let modifiers: CaptureModifiers

    func matches(_ event: NSEvent) -> Bool {
        code == UInt32(event.keyCode) && modifiers == .from(event.modifierFlags)
    }
}

struct CaptureShortcut: Codable, Equatable {
    let chord: CaptureChord
    let label: String
    var display: String { chord.modifiers.symbols + label }

    init(code: Int, modifiers: CaptureModifiers, label: String) {
        self.chord = CaptureChord(code: UInt32(code), modifiers: modifiers)
        self.label = label
    }

    init?(event: NSEvent) {
        let modifiers = CaptureModifiers.from(event.modifierFlags)
        let code = Int(event.keyCode)
        let key = Self.specialKeys[code] ?? event.characters(byApplyingModifiers: [])?.uppercased()
        guard let key, !key.isEmpty, key.rangeOfCharacter(from: .controlCharacters) == nil else {
            return nil
        }
        self.init(code: code, modifiers: modifiers, label: key)
    }

    var isRegionShortcut: Bool {
        chord.code == UInt32(kVK_ANSI_R) && chord.modifiers == [.command, .shift]
    }

    var isAllowed: Bool {
        let mods = chord.modifiers
        let code = Int(chord.code)
        let function = Self.specialKeys[code]?.hasPrefix("F") == true
        guard !label.isEmpty, code < 128, code != kVK_Escape,
              mods.subtracting([.command, .shift, .control, .option]).isEmpty else { return false }
        if function || isRegionShortcut { return true }
        guard !mods.isEmpty, mods != .shift else { return false }
        // Keep common editing, navigation, browser and system shortcuts available.
        if mods == .command || mods == [.command, .shift] {
            if [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
                kVK_ANSI_I, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P,
                kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_V, kVK_ANSI_W,
                kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z, kVK_ANSI_Comma, kVK_Tab, kVK_Space,
                kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket, kVK_Delete, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6].contains(code) { return false }
        }
        if mods == [.control, .command] && [kVK_ANSI_F, kVK_ANSI_Q, kVK_Space].contains(code) { return false }
        if mods == [.option, .command] && [kVK_ANSI_H, kVK_ANSI_D, kVK_ANSI_W, kVK_Space].contains(code) { return false }
        if mods == .control && [kVK_Tab, kVK_Space, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(code) { return false }
        return true
    }

    // The picker owns its overlay only while it is active. A plain key is safe
    // here, and ⌘C is available without intercepting Copy in other contexts.
    var isAllowedInPicker: Bool {
        let code = Int(chord.code)
        guard !label.isEmpty, code < 128,
              ![kVK_Escape, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab,
                kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow].contains(code) else { return false }
        return chord.modifiers.isEmpty || chord.modifiers == .shift ||
            (chord.modifiers == .command && code == kVK_ANSI_C) || isAllowed
    }

    static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Tab: "⇥", kVK_Return: "↩", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞",
        kVK_PageDown: "⇟", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_ANSI_KeypadEnter: "⌤",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16",
        kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]
}

enum ShortcutAction: Equatable {
    case global(FrozenCapture.Mode)
    case copyColor

    var title: String {
        switch self {
        case .global(let mode): return mode.title
        case .copyColor: return "Copy Color"
        }
    }
}

struct CaptureBindings {
    typealias Mode = FrozenCapture.Mode
    private static let storageKey = "captureShortcuts.v1"
    private static let copyKey = "picker.copy"
    static let defaultCopy = CaptureShortcut(code: kVK_ANSI_C, modifiers: .command, label: "C")
    // Only keys in this dictionary are registered with Carbon.
    private(set) var keys: [String: CaptureShortcut]
    private(set) var copyColor: CaptureShortcut?

    static func standard(_ mode: Mode) -> CaptureShortcut {
        let key: (Int, String)
        switch mode {
        case .region: key = (kVK_ANSI_R, "R")
        case .repeatLast: key = (kVK_ANSI_L, "L")
        case .activeScreen: key = (kVK_ANSI_S, "S")
        case .display: key = (kVK_ANSI_D, "D")
        case .activeWindow: key = (kVK_ANSI_W, "W")
        case .color: key = (kVK_ANSI_P, "P")
        case .window: key = (kVK_ANSI_O, "O")
        case .fixed: key = (kVK_ANSI_F, "F")
        case .freehand: key = (kVK_ANSI_H, "H")
        }
        return CaptureShortcut(code: key.0, modifiers: [.control, .option, .command], label: key.1)
    }

    init(defaults: UserDefaults) {
        keys = [:]
        if let data = defaults.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode([String: CaptureShortcut].self, from: data) {
            for mode in Mode.allCases {
                set(stored[mode.rawValue], for: .global(mode))
            }
            set(stored[Self.copyKey], for: .copyColor)
        } else {
            reset()
        }
    }

    subscript(_ mode: Mode) -> CaptureShortcut? { keys[mode.rawValue] }

    subscript(_ action: ShortcutAction) -> CaptureShortcut? {
        switch action {
        case .global(let mode): return self[mode]
        case .copyColor: return copyColor
        }
    }

    func conflict(_ key: CaptureShortcut, for action: ShortcutAction) -> ShortcutAction? {
        // The editor keeps ⇧⌘R for Capture Region even when its global binding is cleared.
        if key.isRegionShortcut && action != .global(.region) { return .global(.region) }
        if action != .copyColor && copyColor?.chord == key.chord { return .copyColor }
        if let other = Mode.allCases.first(where: { action != .global($0) && self[$0]?.chord == key.chord }) {
            return .global(other)
        }
        return nil
    }

    mutating func set(_ key: CaptureShortcut?, for action: ShortcutAction) {
        if let key, conflict(key, for: action) != nil { return }
        switch action {
        case .global(let mode):
            if let key, !key.isAllowed { return }
            keys[mode.rawValue] = key
        case .copyColor:
            if let key, !key.isAllowedInPicker { return }
            copyColor = key
        }
    }

    mutating func reset() {
        keys = Dictionary(uniqueKeysWithValues: Mode.allCases.map { ($0.rawValue, Self.standard($0)) })
        copyColor = Self.defaultCopy
    }

    func save(to defaults: UserDefaults) throws {
        var stored = keys
        stored[Self.copyKey] = copyColor
        defaults.set(try JSONEncoder().encode(stored), forKey: Self.storageKey)
    }
}

// Install a single application event handler. Only explicitly registered chords
// generate these events. A shortcut recorder uses a separate local monitor.
@MainActor
private final class HotKeyRegistry {
    private static let signature: OSType = 0x53534E50 // SSNP
    private var handler: EventHandlerRef?
    private var serial: UInt32 = 0
    private var registrations: [CaptureChord: (id: UInt32, ref: EventHotKeyRef)] = [:]
    private var keys: [UInt32: CaptureChord] = [:]
    private var down = Set<UInt32>()
    var onPress: ((CaptureChord) -> Void)?

    private func installHandler() -> Bool {
        if handler != nil { return true }
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID(signature: 0, id: 0)
            let code = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                         EventParamType(typeEventHotKeyID), nil,
                                         MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard code == noErr else { return code }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // The dispatcher delivers these events on the main event loop.
            return MainActor.assumeIsolated {
                let owner = Unmanaged<HotKeyRegistry>.fromOpaque(context).takeUnretainedValue()
                return owner.receive(key, pressed: pressed)
            }
        }, 2, &events, context, &handler)
        return status == noErr
    }

    private func receive(_ key: EventHotKeyID, pressed: Bool) -> OSStatus {
        guard key.signature == Self.signature, let chord = keys[key.id] else {
            return OSStatus(eventNotHandledErr)
        }
        if !pressed {
            down.remove(key.id)
        } else if down.insert(key.id).inserted {
            onPress?(chord)
        }
        return noErr
    }

    // Preserve successful registrations when only destinations change. Missing
    // registrations can be retried without creating a gap for working keys.
    @discardableResult
    func sync(_ desired: Set<CaptureChord>) -> Set<CaptureChord> {
        for key in Array(registrations.keys) where !desired.contains(key) {
            guard let entry = registrations.removeValue(forKey: key) else { continue }
            UnregisterEventHotKey(entry.ref)
            keys[entry.id] = nil
            down.remove(entry.id)
        }
        guard !desired.isEmpty, installHandler() else { return desired }
        var failed = Set<CaptureChord>()
        for key in desired where registrations[key] == nil {
            serial &+= 1
            let identity = EventHotKeyID(signature: Self.signature, id: serial)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(key.code, key.modifiers.rawValue, identity,
                                             GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref {
                registrations[key] = (serial, ref)
                keys[serial] = key
            } else {
                failed.insert(key)
            }
        }
        return failed
    }

    func shutdown() {
        sync([])
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}

@MainActor
final class CaptureHotKeys: ObservableObject {
    typealias Mode = FrozenCapture.Mode
    var onPress: ((Mode) -> Void)?
    var onChange: (() -> Void)?
    let defaults: UserDefaults
    @Published private(set) var bindings: CaptureBindings
    @Published private(set) var recording: ShortcutAction?
    @Published private(set) var failed: Set<Mode> = []
    @Published private(set) var notice: String?
    private let registry = HotKeyRegistry()
    private var monitor: Any?
    private var started = false
    var isRecording: Bool { recording != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bindings = CaptureBindings(defaults: defaults)
    }

    func label(for mode: Mode) -> String? {
        failed.contains(mode) ? nil : bindings[mode]?.display
    }

    func start() {
        started = true
        registry.onPress = { [weak self] chord in
            guard let self, !self.isRecording,
                  let mode = Mode.allCases.first(where: { self.bindings[$0]?.chord == chord }) else { return }
            self.onPress?(mode)
        }
        refresh()
    }

    func shutdown() {
        started = false
        endRecording()
        registry.shutdown()
        registry.onPress = nil
    }

    func refresh() {
        guard started, !isRecording else { return }
        let unavailable = registry.sync(Set(bindings.keys.values.map(\.chord)))
        failed = Set(Mode.allCases.filter { mode in
            guard let shortcut = bindings[mode] else { return false }
            return unavailable.contains(shortcut.chord)
        })
        onChange?()
    }

    func record(_ mode: ShortcutAction) {
        endRecording()
        recording = mode
        registry.sync([])
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                guard let self, self.recording == mode else { return false }
                // Let the app menu handle Close to Menu Bar even during recording.
                if CaptureModifiers.from(event.modifierFlags) == .command,
                   event.charactersIgnoringModifiers?.lowercased() == "q" {
                    self.stopRecording()
                    return false
                }
                if !event.isARepeat { self.accept(event, for: mode) }
                return true
            }
            return consumed ? nil : event
        }
        if monitor == nil {
            stopRecording()
            notice = "Couldn’t start recording. Try again."
        }
    }

    private func accept(_ event: NSEvent, for mode: ShortcutAction) {
        if Int(event.keyCode) == kVK_Escape { stopRecording(); return }
        guard let key = CaptureShortcut(event: event),
              (mode == .copyColor ? key.isAllowedInPicker : key.isAllowed) else {
            notice = mode == .copyColor
                ? "Choose a letter, Space or a shortcut. The arrow keys move the crosshair."
                : "Choose another combination with ⌃, ⌥ or ⌘, or use a function key."
            return
        }
        if let other = bindings.conflict(key, for: mode) {
            notice = "\(key.display) is already assigned to \(other.title). Choose another shortcut."
            return
        }
        bindings.set(key, for: mode)
        save()
    }

    func clear(_ mode: ShortcutAction) {
        bindings.set(nil, for: mode)
        save()
    }

    func reset() {
        bindings.reset()
        save()
    }

    private func save() {
        endRecording()
        do { try bindings.save(to: defaults) }
        catch { notice = "Couldn’t save shortcut settings." }
        refresh()
    }

    private func endRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        notice = nil
    }

    func stopRecording() {
        guard isRecording else { return }
        endRecording()
        refresh()
    }
}
