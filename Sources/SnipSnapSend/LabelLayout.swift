import CoreGraphics
import CoreText
import Foundation

/// A single line, measured in image pixels. The editor preview, selection
/// rectangle and exported bitmap all use the same Core Text metrics.
struct LabelLayout {
    static let sizes = [12, 16, 20, 24, 32, 40, 48, 64, 80, 96]
    static let defaultSize: CGFloat = 32

    private let line: CTLine
    private let baseline: CGPoint
    private let corner: CGFloat
    let size: CGSize

    init(_ mark: Mark) {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, mark.fontSize, nil)
        let string = NSAttributedString(string: mark.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ])
        let line = CTLineCreateWithAttributedString(string as CFAttributedString)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let box = CGRect(x: 0, y: -descent, width: advance, height: ascent + descent)
            .union(glyphs).integral
        let x = ceil(mark.fontSize * 0.38), y = ceil(mark.fontSize * 0.17)
        self.line = line
        baseline = CGPoint(x: x - box.minX, y: y - box.minY)
        size = CGSize(width: box.width + 2 * x, height: box.height + 2 * y)
        corner = max(3, mark.fontSize * 0.24)
    }

    /// Draw in a bottom-left coordinate system, like the other annotations.
    func draw(in context: CGContext, at origin: CGPoint, ink: Ink) {
        context.saveGState()
        defer { context.restoreGState() }
        let frame = CGRect(origin: origin, size: size)
        let path = CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil)
        context.setFillColor(ink.color)
        context.addPath(path)
        context.fillPath()
        context.clip(to: frame)
        context.setStrokeColor(CGColor(gray: 0, alpha: 0.2))
        context.setLineWidth(2)
        context.addPath(path)
        context.strokePath()
        context.setFillColor(CGColor(gray: ink == .violet ? 1 : 0, alpha: 1))
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: origin.x + baseline.x, y: origin.y + baseline.y)
        CTLineDraw(line, context)
    }
}

extension Mark {
    enum LabelError: LocalizedError {
        case invalidText, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalidText: return "Enter a single line of text."
            case .tooLarge: return "Shorten the label or choose a smaller size to fit the image."
            }
        }
    }

    func fittingLabel(in viewport: CGRect) throws -> Mark {
        guard tool == .text, valid, !text.contains(where: \.isNewline) else { throw LabelError.invalidText }
        let size = LabelLayout(self).size
        guard size.width <= viewport.width, size.height <= viewport.height else { throw LabelError.tooLarge }
        var result = self
        result.start = CGPoint(x: min(max(start.x.rounded(), viewport.minX), viewport.maxX - size.width),
                               y: min(max(start.y.rounded(), viewport.minY), viewport.maxY - size.height))
        result.end = CGPoint(x: result.start.x + size.width, y: result.start.y + size.height)
        return result
    }
}
