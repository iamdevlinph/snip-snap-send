import CoreGraphics
import CoreText
import Foundation

/// One left-aligned block in image pixels. The preview, selection and bitmap
/// use the same baseline spacing, including empty and trailing lines.
struct LabelLayout {
    static let sizes = [12, 16, 20, 24, 32, 40, 48, 64, 80, 96]
    static let defaultSize: CGFloat = 32

    private let lines: [CTLine]
    private let baseline: CGPoint
    private let strideY: CGFloat
    private let corner: CGFloat
    let size: CGSize

    init(_ mark: Mark) {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, mark.fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        var box = CGRect.null
        var rows: [CTLine] = []
        // String splits on Characters, so a pasted CRLF is one break.
        for row in mark.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let string = NSAttributedString(string: String(row), attributes: attributes)
            let line = CTLineCreateWithAttributedString(string as CFAttributedString)
            rows.append(line)
            guard !row.isEmpty else { continue }
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            let measured = CGRect(x: 0, y: -descent, width: advance, height: ascent + descent)
            box = box.union(measured).union(CTLineGetBoundsWithOptions(line, .useGlyphPathBounds))
        }
        if box.isNull {
            box = CGRect(x: 0, y: -CTFontGetDescent(font), width: 0,
                         height: CTFontGetAscent(font) + CTFontGetDescent(font))
        }
        box = box.integral
        let x = ceil(mark.fontSize * 0.38), y = ceil(mark.fontSize * 0.17)
        lines = rows
        strideY = box.height + ceil(max(0, CTFontGetLeading(font)))
        baseline = CGPoint(x: x - box.minX, y: y - box.minY)
        size = CGSize(width: box.width + 2 * x, height: box.height + 2 * y + CGFloat(rows.count - 1) * strideY)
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
        for (index, line) in lines.reversed().enumerated() {
            context.textPosition = CGPoint(x: origin.x + baseline.x,
                                           y: origin.y + baseline.y + CGFloat(index) * strideY)
            CTLineDraw(line, context)
        }
    }
}

extension Mark {
    enum LabelError: LocalizedError {
        case invalidText, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalidText: return "Enter some text."
            case .tooLarge: return "Shorten the label or choose a smaller size to fit the image."
            }
        }
    }

    func fittingLabel(in viewport: CGRect) throws -> Mark {
        guard tool == .text, valid else { throw LabelError.invalidText }
        let size = LabelLayout(self).size
        guard size.width <= viewport.width, size.height <= viewport.height else { throw LabelError.tooLarge }
        var result = self
        result.start = CGPoint(x: min(max(start.x.rounded(), viewport.minX), viewport.maxX - size.width),
                               y: min(max(start.y.rounded(), viewport.minY), viewport.maxY - size.height))
        result.end = CGPoint(x: result.start.x + size.width, y: result.start.y + size.height)
        return result
    }
}
