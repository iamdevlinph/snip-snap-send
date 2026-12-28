import SwiftUI

struct LabelRequest: Identifiable {
    let tabID: UUID
    let mark: Mark
    let viewport: CGRect
    var id: UUID { mark.id }
}

struct LabelSheet: View {
    let request: LabelRequest
    let onSave: (Mark) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool
    @State private var draft: Mark

    init(request: LabelRequest, onSave: @escaping (Mark) -> Void) {
        self.request = request
        self.onSave = onSave
        _draft = State(initialValue: request.mark)
    }

    var body: some View {
        let adding = request.mark.text.isEmpty
        let fitted = try? draft.fittingLabel(in: request.viewport)
        VStack(alignment: .leading, spacing: 14) {
            Text(adding ? "Add Text Label" : "Edit Text Label").font(.title2.weight(.semibold))
            TextField("Label text", text: $draft.text)
                .textFieldStyle(.roundedBorder)
                .focused($typing)
                .onSubmit { if let fitted { onSave(fitted) } }
            HStack {
                InkPicker(selected: draft.ink) { draft.ink = $0 }
                Spacer()
                Picker("Size", selection: $draft.fontSize) {
                    ForEach(LabelLayout.sizes, id: \.self) { size in
                        Text("\(size) px").tag(CGFloat(size))
                    }
                }.fixedSize()
            }
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.09))
                if let fitted {
                    Canvas { graphics, size in
                        let layout = LabelLayout(fitted)
                        let scale = min(1, size.width / layout.size.width, size.height / layout.size.height)
                        graphics.withCGContext { context in
                            context.translateBy(x: size.width / 2, y: size.height / 2)
                            context.scaleBy(x: scale, y: -scale)
                            layout.draw(in: context, at: CGPoint(x: -layout.size.width / 2,
                                                                  y: -layout.size.height / 2), ink: fitted.ink)
                        }
                    }
                    .padding(10)
                    .accessibilityLabel(Text(fitted.text))
                } else {
                    Text((draft.valid && !draft.text.contains(where: \.isNewline)
                          ? Mark.LabelError.tooLarge : Mark.LabelError.invalidText).localizedDescription)
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(12)
                }
            }.frame(height: 92)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(adding ? "Add Label" : "Save Changes") {
                    if let fitted { onSave(fitted) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(fitted == nil)
            }
        }
        .frame(width: 380).padding(22)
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
