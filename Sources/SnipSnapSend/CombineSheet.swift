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
        VStack(alignment: .leading, spacing: 16) {
            Text("Combine Images").font(.title2.weight(.semibold))
            HStack(spacing: 18) {
                sourceList(selected).frame(width: 300)
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Preview").font(.headline)
                        Spacer()
                        if !selected.isEmpty {
                            Text("\(plan.width) × \(plan.height) px")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    CombinePreview(plan: plan, thumbnails: thumbnails)
                    options
                }
            }
            .frame(height: 356)
            Divider()
            HStack(spacing: 12) {
                if let issue = plan.issue {
                    Text(issue.localizedDescription).font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Your original tabs will stay open.").foregroundStyle(.secondary)
                }
                Spacer()
                if rendering { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create New Tab") { create(plan) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(plan.issue != nil)
            }
            .frame(height: 36)
        }
        .padding(22)
        .frame(width: 760)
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
            for source in selection.rows {
                if Task.isCancelled { break }
                let image = source.image
                let thumbnail = await Task.detached(priority: .userInitiated) {
                    CombineLayout.previewImage(image)
                }.value
                thumbnails[source.id] = thumbnail
            }
        }
    }

    private func sourceList(_ selected: [CombineSource]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(selected.count) of \(selection.rows.count) tabs").font(.headline)
                Spacer()
                Button("All") { selection.included = Set(selection.rows.map(\.id)) }
                    .disabled(selected.count == selection.rows.count)
                Button("None") { selection.included.removeAll() }.disabled(selected.isEmpty)
            }
            .buttonStyle(.link)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(selection.rows) { source in
                        sourceRow(source, first: selected.first?.id, last: selected.last?.id)
                    }
                }
                .padding(5)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(.quaternary))
            Text("Uncheck a tab to leave it out of this image.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sourceRow(_ source: CombineSource, first: UUID?, last: UUID?) -> some View {
        let id = source.id
        let included = selection.included.contains(id)
        return HStack(spacing: 9) {
            Toggle(isOn: Binding(
                get: { selection.included.contains(id) },
                set: { value in
                    if value { _ = selection.included.insert(id) }
                    else { _ = selection.included.remove(id) }
                }
            )) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.10))
                        if let image = thumbnails[id] {
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                        }
                    }
                    .frame(width: 46, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(source.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text("\(source.image.width) × \(source.image.height) px")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .opacity(included ? 1 : 0.60)
                .contentShape(Rectangle())
            }
            .toggleStyle(.checkbox)
            Button { selection.move(id, by: -1) } label: {
                Image(systemName: "chevron.up").frame(width: 18, height: 22)
            }
            .disabled(!included || first == id)
            .accessibilityLabel("Move \(source.title) earlier")
            .help("Move earlier")
            Button { selection.move(id, by: 1) } label: {
                Image(systemName: "chevron.down").frame(width: 18, height: 22)
            }
            .disabled(!included || last == id)
            .accessibilityLabel("Move \(source.title) later")
            .help("Move later")
        }
        .buttonStyle(.borderless)
        .padding(8)
        .background(Color.accentColor.opacity(included ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6))
    }

    private var options: some View {
        VStack(spacing: 10) {
            Picker("Direction", selection: $direction) {
                ForEach(CombineLayout.Direction.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            HStack {
                Text("Spacing")
                Slider(value: Binding(get: { Double(gap) }, set: { gap = Int($0.rounded()) }),
                       in: 0...200, step: 1)
                    .accessibilityLabel("Spacing in pixels")
                Stepper(value: $gap, in: 0...200) {
                    Text("\(gap) px").monospacedDigit().frame(width: 53, alignment: .trailing)
                }
                .fixedSize()
            }
            HStack(spacing: 12) {
                Picker("Align", selection: $alignment) {
                    Text(direction == .vertical ? "Left" : "Top").tag(CombineLayout.Alignment.start)
                    Text("Center").tag(CombineLayout.Alignment.center)
                    Text(direction == .vertical ? "Right" : "Bottom").tag(CombineLayout.Alignment.end)
                }
                Picker("Fill", selection: $background) {
                    ForEach(CombineLayout.Background.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
            }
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

private struct CombinePreview: View {
    let plan: CombineLayout
    let thumbnails: [UUID: CGImage]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color.secondary.opacity(0.09))
            if plan.placements.isEmpty {
                Text("Select images to preview").foregroundStyle(.secondary)
            } else {
                Canvas { context, size in
                    guard size.width > 0, size.height > 0 else { return }
                    let scale = min(size.width / CGFloat(plan.width), size.height / CGFloat(plan.height))
                    let w = CGFloat(plan.width) * scale
                    let h = CGFloat(plan.height) * scale
                    let bounds = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2,
                                        width: w, height: h)
                    context.fill(Path(bounds), with: .color(.white))
                    if plan.background == .transparent {
                        context.clip(to: Path(bounds))
                        var checks = Path()
                        for row in 0...Int(h / 8) {
                            for column in 0...Int(w / 8) where (row + column).isMultiple(of: 2) {
                                checks.addRect(CGRect(x: bounds.minX + CGFloat(column * 8),
                                                     y: bounds.minY + CGFloat(row * 8), width: 8, height: 8))
                            }
                        }
                        context.fill(checks, with: .color(.gray.opacity(0.28)))
                    }
                    let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                      tx: bounds.minX, ty: bounds.minY)
                    for item in plan.placements {
                        let rect = item.frame.applying(transform)
                        if let image = thumbnails[item.source.id] {
                            context.draw(Image(decorative: image, scale: 1), in: rect)
                        } else {
                            context.fill(Path(rect), with: .color(.gray.opacity(0.18)))
                        }
                    }
                }
                .padding(14)
                .accessibilityLabel("Preview of \(plan.placements.count) images, \(plan.width) by \(plan.height) pixels")
            }
        }
    }
}
