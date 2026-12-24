import CoreGraphics
import Foundation

/// A temporary order and selection. Closing the sheet never changes the workspace.
struct CombineSelection {
    private(set) var sources: [CombineSource]
    var included: Set<UUID>

    init(_ sources: [CombineSource]) {
        self.sources = sources
        included = Set(sources.map(\.id))
    }

    var selected: [CombineSource] { sources.filter { included.contains($0.id) } }

    mutating func toggle(_ id: UUID) {
        if !included.insert(id).inserted { included.remove(id) }
    }

    /// Indexes refer to the full strip, including dimmed sources. Re-enabling
    /// a source inserts it into the output exactly where the user left it.
    mutating func move(_ id: UUID, to destination: Int) {
        guard sources.indices.contains(destination),
              let origin = sources.firstIndex(where: { $0.id == id }),
              origin != destination else { return }
        let item = sources.remove(at: origin)
        sources.insert(item, at: destination)
    }
}

/// Output dimensions and rendered frames share the same original pixel coordinates.
struct CombineLayout {
    enum Direction: String, CaseIterable { case vertical = "Vertical", horizontal = "Horizontal" }
    enum Alignment: CaseIterable { case start, center, end }
    enum Background: String, CaseIterable { case white = "White", transparent = "Transparent" }

    struct Placement {
        let source: CombineSource
        let frame: CGRect
    }

    enum RenderError: LocalizedError {
        case tooFew, tooLarge, allocation

        var errorDescription: String? {
            switch self {
            case .tooFew: return "Select at least two images."
            case .tooLarge: return "Reduce spacing or select fewer images. The limit is 64 megapixels and 32,768 px per side."
            case .allocation: return "There isn't enough memory for this image. Try combining fewer screenshots."
            }
        }
    }

    let placements: [Placement]
    let width: Int
    let height: Int
    let background: Background

    init(_ sources: [CombineSource], direction: Direction, gap: Int,
         alignment: Alignment = .start, background: Background = .white) {
        let vertical = direction == .vertical
        let span = sources.map { vertical ? $0.image.width : $0.image.height }.max() ?? 0
        var result = [Placement]()
        var cursor = 0
        for source in sources {
            if !result.isEmpty { cursor += min(200, max(0, gap)) }
            let image = source.image
            let slack = span - (vertical ? image.width : image.height)
            let offset: Int
            switch alignment {
            case .start: offset = 0
            case .center: offset = slack / 2
            case .end: offset = slack
            }
            let frame = CGRect(x: vertical ? offset : cursor, y: vertical ? cursor : offset,
                               width: image.width, height: image.height)
            result.append(Placement(source: source, frame: frame))
            cursor += vertical ? image.height : image.width
        }
        placements = result
        width = vertical ? span : cursor
        height = vertical ? cursor : span
        self.background = background
    }

    var issue: RenderError? {
        if placements.count < 2 { return .tooFew }
        if width > 32_768 || height > 32_768 || width * height > 64_000_000 { return .tooLarge }
        return nil
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                         bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    }

    func render() throws -> CGImage {
        if let issue { throw issue }
        guard let context = Self.context(width: width, height: height) else { throw RenderError.allocation }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if background == .white {
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(bounds)
        } else {
            context.clear(bounds)
        }
        context.interpolationQuality = .none
        for placement in placements {
            // Bitmap contexts use a bottom-left origin. Keep the source upright.
            var destination = placement.frame
            destination.origin.y = bounds.height - placement.frame.maxY
            context.draw(placement.source.image, in: destination)
        }
        guard let result = context.makeImage() else { throw RenderError.allocation }
        return result
    }

    /// Generate once per source. Changes to spacing and direction never need to
    /// allocate an output-size bitmap or redraw the full-resolution sources.
    static func previewImage(_ image: CGImage) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > 900 else { return image }
        let scale = 900 / CGFloat(longest)
        let w = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let h = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = Self.context(width: w, height: h) else { return image }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        context.clear(rect)
        context.interpolationQuality = .medium
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }
}
