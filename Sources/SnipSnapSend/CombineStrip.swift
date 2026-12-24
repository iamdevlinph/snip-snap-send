import SwiftUI

/// A drag makes room at the proposed drop position without changing the selection.
struct CombineDrag {
    let origin: Int
    let startScroll: CGFloat
    let translation: CGFloat
    let pointerX: CGFloat

    func destination(step: CGFloat, count: Int, scroll: CGFloat) -> Int {
        let distance = translation + scroll - startScroll
        return min(count - 1, max(0, origin + Int((distance / step).rounded())))
    }

    func offset(for index: Int, step: CGFloat, count: Int, scroll: CGFloat) -> CGFloat {
        if index == origin {
            return min(CGFloat(count - 1 - origin) * step,
                       max(-CGFloat(origin) * step, translation + scroll - startScroll))
        }
        let target = destination(step: step, count: count, scroll: scroll)
        if origin < index && index <= target { return -step }
        if target <= index && index < origin { return step }
        return 0
    }
}

struct CombineStrip: View {
    static let width: CGFloat = 840
    private static let spacing: CGFloat = 14
    private static let inset: CGFloat = 4
    private static let viewport = "CombineStrip"

    @Binding var selection: CombineSelection
    let thumbnails: [UUID: CGImage]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragging = false
    @State private var drag: CombineDrag?
    @State private var scroll: CGFloat = 0

    // Fit two or three full cards. With more sources, show a sliver of the next one.
    private var cardWidth: CGFloat {
        let available = Self.width - 2 * Self.inset
        let columns: CGFloat = selection.sources.count == 2 ? 2 : 3
        let peek: CGFloat = selection.sources.count > 3 ? 54 : 0
        return (available - (columns - 1) * Self.spacing - peek) / columns
    }

    private var step: CGFloat { cardWidth + Self.spacing }
    private var imageHeight: CGFloat { selection.sources.count == 2 ? 198 : 144 }

    var body: some View {
        let numbers = Dictionary(uniqueKeysWithValues: selection.selected.enumerated().map {
            ($0.element.id, $0.offset + 1)
        })
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: Self.spacing) {
                    ForEach(Array(selection.sources.enumerated()), id: \.element.id) { index, source in
                        sourceCard(source, number: numbers[source.id], index: index)
                            .id(source.id)
                    }
                }
                .padding(.horizontal, Self.inset)
                .padding(.vertical, 8)
                .background {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.frame(in: .named(Self.viewport)).minX,
                                             initial: true) { _, x in scroll = -x }
                    }
                }
            }
            .coordinateSpace(name: Self.viewport)
            .frame(height: imageHeight + 82)
            .task(id: edgeDirection) {
                let direction = edgeDirection
                guard direction != 0 else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                    let first = Int((scroll / step).rounded())
                    let next = min(max(0, first + direction), selection.sources.count - 3)
                    guard first != next else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        proxy.scrollTo(selection.sources[next].id, anchor: .leading)
                    }
                }
            }
            .onChange(of: dragging) { _, active in
                // Cancellation doesn't call onEnded. Discard the proposed drop.
                if !active { drag = nil }
            }
        }
    }

    private var edgeDirection: Int {
        guard let drag, selection.sources.count > 3 else { return 0 }
        if drag.pointerX < 36 { return -1 }
        if drag.pointerX > Self.width - 36 { return 1 }
        return 0
    }

    private func sourceCard(_ source: CombineSource, number: Int?, index: Int) -> some View {
        let active = drag?.origin == index
        let offset = drag?.offset(for: index, step: step, count: selection.sources.count, scroll: scroll) ?? 0
        return CombineCard(source: source, thumbnail: thumbnails[source.id], number: number,
                           imageHeight: imageHeight)
            .frame(width: cardWidth)
            .contentShape(Rectangle())
            .gesture(reorder(source.id, index: index).exclusively(before: TapGesture().onEnded {
                selection.toggle(source.id)
            }))
            .focusable()
            .onKeyPress(.space) {
                selection.toggle(source.id)
                return .handled
            }
            .onMoveCommand { direction in
                if direction == .left { selection.move(source.id, to: index - 1) }
                if direction == .right { selection.move(source.id, to: index + 1) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(source.title))
            .accessibilityValue(number.map { Text("Included, position \($0)") } ?? Text("Excluded"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { selection.toggle(source.id) }
            .accessibilityAction(named: "Move left") { selection.move(source.id, to: index - 1) }
            .accessibilityAction(named: "Move right") { selection.move(source.id, to: index + 1) }
            .shadow(color: .black.opacity(active ? 0.18 : 0), radius: 5, y: 2)
            .offset(x: offset)
            .animation(drag != nil && !active && !reduceMotion ? .easeOut(duration: 0.14) : nil, value: offset)
            .zIndex(active ? 1 : 0)
    }

    private func reorder(_ id: UUID, index: Int) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.viewport))
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                drag = CombineDrag(origin: index, startScroll: drag?.startScroll ?? scroll,
                                   translation: value.translation.width, pointerX: value.location.x)
            }
            .onEnded { value in
                let drop = CombineDrag(origin: index, startScroll: drag?.startScroll ?? scroll,
                                       translation: value.translation.width, pointerX: value.location.x)
                selection.move(id, to: drop.destination(step: step, count: selection.sources.count, scroll: scroll))
                drag = nil
            }
    }
}

private struct CombineCard: View {
    let source: CombineSource
    let thumbnail: CGImage?
    let number: Int?
    let imageHeight: CGFloat

    var body: some View {
        let included = number != nil
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Color.secondary.opacity(0.08)
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
                        .saturation(included ? 1 : 0.6)
                        .opacity(included ? 1 : 0.5)
                }
            }
            .frame(height: imageHeight)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            HStack(spacing: 9) {
                ZStack {
                    if let number {
                        Circle().fill(Color.accentColor)
                        Text("\(number)").font(.caption.bold()).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    } else {
                        Circle().strokeBorder(.secondary, lineWidth: 1.5)
                    }
                }
                .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(included ? Color.primary : Color.secondary)
                    Text("\(source.image.width) × \(source.image.height) px")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
                Image(systemName: "circle.grid.2x3.fill").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 5)
        }
        .padding(6)
        .background(Color.accentColor.opacity(included ? 0.06 : 0), in: shape)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay {
            shape.strokeBorder(included ? Color.accentColor : Color.secondary.opacity(0.32),
                               lineWidth: included ? 2 : 1)
        }
    }
}
