import AppKit
import SwiftUI

struct CaptureDimensions: Equatable {
    let width: Int
    let height: Int

    init?(_ x: String, _ y: String) {
        guard let w = Int(x), let h = Int(y),
              FrozenArea.validSize(width: w, height: h)
        else { return nil }
        width = w
        height = h
    }

    func save(to defaults: UserDefaults) {
        defaults.set(width, forKey: "fixedWidth")
        defaults.set(height, forKey: "fixedHeight")
    }
}

@MainActor
struct CaptureSettingsView: View {
    static let contentSize = CGSize(width: 516, height: 674)
    @ObservedObject var hotKeys: CaptureHotKeys
    @ObservedObject var workspace: Workspace
    @ObservedObject var loginItem: LoginItem
    @State private var width: String
    @State private var height: String
    @FocusState private var editingSize: Bool

    init(hotKeys: CaptureHotKeys, workspace: Workspace, loginItem: LoginItem) {
        self.hotKeys = hotKeys
        self.workspace = workspace
        self.loginItem = loginItem
        _width = State(initialValue: String(hotKeys.defaults.object(forKey: "fixedWidth") as? Int ?? 800))
        _height = State(initialValue: String(hotKeys.defaults.object(forKey: "fixedHeight") as? Int ?? 600))
    }

    private var dimensions: CaptureDimensions? { CaptureDimensions(width, height) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Start at login").font(.headline)
                    if loginItem.requiresApproval && loginItem.error == nil {
                        Button("Allow in Login Items…", action: loginItem.openLoginItems)
                            .buttonStyle(.link).font(.callout)
                    } else if let message = loginItem.message {
                        Text(message)
                            .font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).help(message)
                    } else {
                        Text("Start in the menu bar without opening the editor.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("Start at login", isOn: Binding(
                    get: { loginItem.isRegistered }, set: { loginItem.setEnabled($0) }))
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityHint("Starts Snip Snap Send in the menu bar when you sign in.")
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Copy after capture").font(.headline)
                    Text("Automatically copy each new screenshot to the clipboard.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Copy after capture", isOn: $workspace.autoCopy)
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityHint("Copies new screenshots to the clipboard.")
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keep working after capture").font(.headline)
                    Text("Add screenshots to new tabs without bringing the editor forward.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Keep working after capture", isOn: $workspace.keepWorkingAfterCapture)
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityHint("Open Show Editor from the menu bar to see your captures.")
            }
            Divider().padding(.vertical, 3)
            HStack {
                Label("Keyboard shortcuts", systemImage: "keyboard").font(.headline)
                Spacer()
                Button("Reset Shortcuts") { hotKeys.reset() }
                    .disabled(hotKeys.isRecording)
                    .controlSize(.small)
            }
            Text("Click a global shortcut to change it. Press Esc to cancel.")
                .font(.callout).foregroundStyle(.secondary)
            GroupBox {
                VStack(spacing: 0) {
                    ForEach(FrozenCapture.Mode.allCases) { mode in
                        if mode != FrozenCapture.Mode.allCases.first { Divider() }
                        row(.global(mode)).frame(height: 31)
                    }
                }
                .padding(.horizontal, 6)
            }
            row(.copyColor).frame(height: 28).padding(.horizontal, 12)
            status.frame(height: 34, alignment: .topLeading)
            Divider()
            HStack(spacing: 8) {
                Text("Fixed-size region").font(.headline)
                Spacer()
                TextField("Width", text: $width)
                    .accessibilityLabel("Width in pixels").frame(width: 72)
                Text("×").foregroundStyle(.secondary)
                TextField("Height", text: $height)
                    .accessibilityLabel("Height in pixels").frame(width: 72)
                Text("px").foregroundStyle(.secondary)
            }
            .focused($editingSize)
            .onChange(of: editingSize) { _, focused in
                if focused { hotKeys.stopRecording() }
            }
            .onChange(of: dimensions) { _, size in size?.save(to: hotKeys.defaults) }
            if dimensions == nil {
                Text("Use 1–32,768 px per side and up to 64 MP. The last valid size is still active.")
                    .font(.caption).foregroundStyle(.red)
            } else {
                Text("Changes save automatically. The size is measured in image pixels.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(width: Self.contentSize.width, height: Self.contentSize.height, alignment: .topLeading)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            hotKeys.stopRecording()
        }
        .onDisappear { hotKeys.stopRecording() }
    }

    @ViewBuilder private var status: some View {
        if let message = hotKeys.notice {
            Label(message, systemImage: "exclamationmark.triangle").font(.callout)
        } else if hotKeys.recording == .copyColor {
            Text("Press a key or combination to copy the pixel. Esc cancels.").foregroundStyle(Color.accentColor)
        } else if hotKeys.isRecording {
            Text("Press your new shortcut, or Esc to cancel.").foregroundStyle(Color.accentColor)
        } else if !hotKeys.failed.isEmpty {
            HStack {
                Text("Marked shortcuts are unavailable. Change them or retry.").font(.callout)
                Spacer()
                Button("Retry") { hotKeys.refresh() }.controlSize(.small)
            }
        } else {
            Text("Use ⌃ Control, ⌥ Option or ⌘ Command with a key, or a function key alone.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func row(_ mode: ShortcutAction) -> some View {
        let recording = hotKeys.recording == mode
        let shortcut = hotKeys.bindings[mode]
        let label = recording ? "Press keys…" : (shortcut?.display ?? "Set shortcut")
        return HStack(spacing: 10) {
            Text(mode.title)
            if mode == .copyColor {
                Text("In picker only").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if case .global(let capture) = mode, hotKeys.failed.contains(capture) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Unavailable")
                    .help("Another app or macOS may have reserved this shortcut.")
            }
            Button {
                editingSize = false
                if recording { hotKeys.stopRecording() } else { hotKeys.record(mode) }
            } label: {
                Text(label).frame(width: 124)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(recording ? "Cancel recording" : "Set shortcut for \(mode.title)")
            .accessibilityValue(label)
            Button { hotKeys.clear(mode) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear shortcut for \(mode.title)")
                .help("Clear shortcut")
                .disabled(shortcut == nil || hotKeys.isRecording)
        }
    }
}
