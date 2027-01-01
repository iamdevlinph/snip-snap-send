import AppKit
import SwiftUI

/// Only the draft changes until the user commits. For an edit, flatten the
/// layers below the original label once, including every blur. Marks above it
/// (especially Cover) must stay above the live text, just as in the export.
@MainActor
final class LabelRequest: ObservableObject {
    let tabID: UUID
    let original: Mark?
    let viewport: CGRect
    let background: CGImage
    let foreground: [Mark]
    var draft: Mark {
        didSet { updatePreview() }
    }
    @Published private(set) var preview: Mark?
    weak var panel: LabelPanel?

    init(tab: CaptureTab, at point: CGPoint, existing: Mark?) throws {
        tabID = tab.id
        viewport = tab.viewport
        original = existing
        draft = existing ?? Mark(tool: .text, start: point, end: point, ink: tab.ink,
                                 width: 0, fontSize: tab.fontSize)
        let marks = tab.edits.marks
        if let existing, let index = marks.firstIndex(where: { $0.id == existing.id }) {
            let above = marks.dropFirst(index + 1)
            let below = Array(marks.prefix(index)) + above.filter { $0.tool == .blur }
            background = try Markup.render(tab.original, edits: Edits(marks: below, crop: tab.edits.crop))
            foreground = above.filter { $0.tool != .blur }
        } else {
            background = tab.rendered
            foreground = []
        }
        updatePreview()
    }

    private func updatePreview() {
        // Do not pull a clipped label back into a crop on a color-only edit.
        if let original, draft.text == original.text, draft.fontSize == original.fontSize,
           draft.bounds.size == original.bounds.size {
            preview = draft
        } else {
            preview = try? draft.fittingLabel(in: viewport)
        }
    }
}

/// A child panel follows its editor between Spaces and can be dragged clear
/// of the image without blocking mouse events on the canvas.
@MainActor
final class LabelPanel: NSPanel, NSWindowDelegate {
    private weak var workspace: Workspace?

    init(request: LabelRequest, workspace: Workspace) {
        self.workspace = workspace
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        tabbingMode = .disallowed
        title = request.original == nil ? "Add Text Label" : "Edit Text Label"
        delegate = self
        let content = NSHostingView(rootView: LabelEditor(request: request, onCancel: { [weak self] in
            self?.close()
        }, onSave: { [weak workspace] in
            workspace?.saveLabel()
        }))
        contentView = content
        setContentSize(content.fittingSize)
        request.panel = self
    }

    static func origin(size: CGSize, editor: CGRect, anchor: CGPoint, visible: CGRect) -> CGPoint {
        let inset: CGFloat = 20
        let x = anchor.x < editor.midX ? editor.maxX - size.width - inset : editor.minX + inset
        let y = editor.minY + 55
        return CGPoint(x: max(visible.minX, min(x, visible.maxX - size.width)),
                       y: max(visible.minY, min(y, visible.maxY - size.height)))
    }

    func present(in editor: NSWindow, anchor: CGPoint) {
        let visible = editor.screen?.visibleFrame ?? editor.frame
        setFrameOrigin(Self.origin(size: frame.size, editor: editor.frame, anchor: anchor, visible: visible))
        editor.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        parent?.removeChildWindow(self)
        workspace?.labelPanelClosed(self)
    }

    override func sendEvent(_ event: NSEvent) {
        // Text views can consume these keys before a SwiftUI button sees
        // them. Let the input method finish any marked text first.
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
            if event.keyCode == 53, modifiers.isEmpty {
                close()
                return
            }
            if (event.keyCode == 36 || event.keyCode == 76), modifiers == .command {
                workspace?.saveLabel()
                return
            }
        }
        super.sendEvent(event)
    }
}

private struct LabelEditor: View {
    @ObservedObject var request: LabelRequest
    let onCancel: () -> Void
    let onSave: () -> Void
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 12) {
            TextEditor(text: $request.draft.text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .frame(height: 86)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(typing ? Color.accentColor : Color.secondary.opacity(0.45), lineWidth: typing ? 2 : 1))
                .focused($typing)
                .accessibilityLabel("Label text")
            HStack {
                InkPicker(selected: request.draft.ink) {
                    request.draft.ink = $0
                    typing = true
                }
                Spacer()
                Picker("Size", selection: $request.draft.fontSize) {
                    ForEach(LabelLayout.sizes, id: \.self) { size in
                        Text("\(size) px").tag(CGFloat(size))
                    }
                }.fixedSize()
            }
            if request.preview == nil && request.draft.valid {
                Text(Mark.LabelError.tooLarge.localizedDescription)
                    .font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Label("New line", systemImage: "return").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: onCancel)
                Button(action: onSave) {
                    HStack(spacing: 8) {
                        Text(request.original == nil ? "Add Label" : "Save Changes")
                        Text("⌘↩").accessibilityHidden(true)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(request.preview == nil)
            }
        }
        .frame(width: 360)
        .padding(16)
        .onAppear { typing = true }
    }
}

struct InkPicker: View {
    let selected: Ink
    let choose: (Ink) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Ink.allCases, id: \.self) { choice in
                Button { choose(choice) } label: {
                    Circle().fill(Color(cgColor: choice.color)).frame(width: 15, height: 15)
                        .overlay(Circle().stroke(.black.opacity(0.16), lineWidth: 0.75))
                        .padding(3)
                        .overlay(Circle().stroke(Color.primary.opacity(selected == choice ? 0.8 : 0), lineWidth: 1.5))
                }
                .buttonStyle(.plain).help(choice.rawValue).accessibilityLabel(choice.rawValue)
                .accessibilityAddTraits(selected == choice ? .isSelected : [])
            }
        }
    }
}
