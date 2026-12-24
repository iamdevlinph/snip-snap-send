import SwiftUI

struct CombineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection: CombineSelection
    @State private var thumbnails: [UUID: CGImage] = [:]
    @State private var direction = CombineLayout.Direction.vertical
    @State private var alignment = CombineLayout.Alignment.start
    @State private var background = CombineLayout.Background.white
    @State private var gap = 12
    @State private var rendering = false
    @State private var problem: String?
    private let onCreate: (CGImage) -> Void

    init(sources: [CombineSource], included: Set<UUID>? = nil, onCreate: @escaping (CGImage) -> Void) {
        var initial = CombineSelection(sources)
        if let included { initial.included = included }
        _selection = State(initialValue: initial)
        self.onCreate = onCreate
    }

    var body: some View {
        let selected = selection.selected
        let plan = CombineLayout(selected, direction: direction, gap: gap,
                                 alignment: alignment, background: background)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Combine Images").font(.title2.weight(.semibold))
                Spacer()
                Text("\(selected.count) of \(selection.sources.count) selected")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            HStack(spacing: 12) {
                Text("Click to include or exclude. Drag to reorder.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("All") { selection.included = Set(selection.sources.map(\.id)) }
                    .disabled(selected.count == selection.sources.count)
                Button("None") { selection.included.removeAll() }.disabled(selected.isEmpty)
            }
            .buttonStyle(.link)
            CombineStrip(selection: $selection, thumbnails: thumbnails)
            options
            Divider()
            HStack(spacing: 12) {
                if let issue = plan.issue {
                    Text(issue.localizedDescription).font(.callout).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(plan.width) × \(plan.height) px").monospacedDigit().fontWeight(.medium)
                        Text("Opens in a new tab. Originals stay open.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if rendering { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Combine") { create(plan) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(plan.issue != nil)
            }
            .frame(height: 36)
        }
        .frame(width: CombineStrip.width)
        .padding(22)
        .disabled(rendering)
        .interactiveDismissDisabled(rendering)
        .alert("Couldn’t combine images", isPresented: Binding(
            get: { problem != nil }, set: { if !$0 { problem = nil } }
        )) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
        .task {
            for source in selection.sources {
                if Task.isCancelled { break }
                let image = source.image
                let thumbnail = await Task.detached(priority: .userInitiated) {
                    CombineLayout.previewImage(image)
                }.value
                thumbnails[source.id] = thumbnail
            }
        }
    }

    private var options: some View {
        HStack(spacing: 20) {
            Picker("Direction", selection: $direction) {
                Text("\(Image(systemName: "rectangle.split.1x2")) Vertical")
                    .tag(CombineLayout.Direction.vertical)
                Text("\(Image(systemName: "rectangle.split.2x1")) Horizontal")
                    .tag(CombineLayout.Direction.horizontal)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 224)
            HStack(spacing: 8) {
                Text("Spacing")
                Slider(value: Binding(get: { Double(gap) }, set: { gap = Int($0.rounded()) }),
                       in: 0...200, step: 1)
                    .accessibilityLabel("Spacing in pixels")
                Stepper(value: $gap, in: 0...200) {
                    Text("\(gap) px").monospacedDigit().frame(width: 53, alignment: .trailing)
                }
                .fixedSize()
            }
            Picker("Align", selection: $alignment) {
                Text(direction == .vertical ? "Left" : "Top").tag(CombineLayout.Alignment.start)
                Text("Center").tag(CombineLayout.Alignment.center)
                Text(direction == .vertical ? "Right" : "Bottom").tag(CombineLayout.Alignment.end)
            }
            .frame(width: 140)
            Picker("Fill", selection: $background) {
                ForEach(CombineLayout.Background.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .frame(width: 156)
        }
    }

    private func create(_ plan: CombineLayout) {
        guard plan.issue == nil, !rendering else { return }
        rendering = true
        Task { @MainActor in
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    try plan.render()
                }.value
                onCreate(image)
                dismiss()
            } catch {
                rendering = false
                problem = error.localizedDescription
            }
        }
    }
}
