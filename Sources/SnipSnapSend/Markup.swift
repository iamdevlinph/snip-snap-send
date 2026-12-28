import CoreGraphics
import CoreImage
import CoreText
import Foundation

enum Markup {
    private static let filters = CIContext(options: [.cacheIntermediates: false])

    private enum RenderError: LocalizedError {
        case emptyCrop, allocation, blur

        var errorDescription: String? {
            switch self {
            case .emptyCrop: return "The crop falls outside the image."
            case .allocation: return "Couldn’t allocate a bitmap for this edit."
            case .blur: return "The blur could not be rendered. Your previous image is unchanged."
            }
        }
    }

    /// Convert from document pixels (top left) to Quartz and Core Image (bottom left).
    private static func quartz(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    static func render(_ original: CGImage, edits: Edits) throws -> CGImage {
        if edits.marks.isEmpty, edits.crop == nil { return original }
        let bounds = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        let area = (edits.crop ?? bounds).integral.intersection(bounds)
        guard !area.isEmpty else { throw RenderError.emptyCrop }
        let viewport = quartz(area, height: bounds.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(area.width), height: Int(area.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                        | CGBitmapInfo.byteOrder32Big.rawValue)
        else { throw RenderError.allocation }

        // Only the output is cropped. Keep every mark in original image coordinates.
        context.translateBy(x: -viewport.minX, y: -viewport.minY)
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(original, in: bounds)

        // Blur the source before drawing annotations. Overlapping blurs must never
        // paint the original image over a cover or remove an annotation.
        for mark in edits.marks where mark.tool == .blur {
            let region = quartz(mark.rect.integral, height: bounds.height).intersection(bounds)
            let visible = region.intersection(viewport)
            guard !visible.isEmpty else { continue }
            let blurred = CIImage(cgImage: original)
                .cropped(to: region).clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(8, mark.width * 3)])
            guard let result = filters.createCGImage(blurred, from: visible) else { throw RenderError.blur }
            context.draw(result, in: visible)
        }
        context.setBlendMode(.normal)
        for mark in edits.marks where mark.tool != .blur {
            draw(mark, in: context, imageHeight: bounds.height)
        }
        guard let result = context.makeImage() else { throw RenderError.allocation }
        return result
    }

    /// Both the interactive canvas and bitmap output use an unflipped context.
    static func draw(_ mark: Mark, in context: CGContext, imageHeight: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        let rect = quartz(mark.rect, height: imageHeight)
        let color = mark.ink.color
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(mark.width)
        context.setLineJoin(.round)
        switch mark.tool {
        case .select, .crop, .blur:
            // The canvas draws these transient outlines in screen points.
            break
        case .cover:
            context.setBlendMode(.copy)
            context.setAlpha(1)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(rect.integral)
        case .box:
            context.stroke(rect)
        case .highlight:
            context.setAlpha(0.36)
            context.fill(rect)
        case .text:
            LabelLayout(mark).draw(in: context, at: rect.origin, ink: mark.ink)
        case .arrow:
            let start = CGPoint(x: mark.start.x, y: imageHeight - mark.start.y)
            let tip = CGPoint(x: mark.end.x, y: imageHeight - mark.end.y)
            let length = hypot(tip.x - start.x, tip.y - start.y)
            guard length > 0 else { return }
            let dx = (tip.x - start.x) / length
            let dy = (tip.y - start.y) / length
            let head = min(length * 0.75, max(12, 4 * mark.width))
            let base = CGPoint(x: tip.x - dx * head, y: tip.y - dy * head)
            let wing = max(head * 0.48, mark.width * 0.75)
            context.beginPath()
            context.move(to: start)
            context.addLine(to: base)
            context.setLineCap(.round)
            context.strokePath()
            context.beginPath()
            context.move(to: tip)
            context.addLine(to: CGPoint(x: base.x - dy * wing, y: base.y + dx * wing))
            context.addLine(to: CGPoint(x: base.x + dy * wing, y: base.y - dx * wing))
            context.closePath()
            context.fillPath()
        case .step:
            let circle = quartz(mark.bounds, height: imageHeight)
            context.fillEllipse(in: circle)
            context.setStrokeColor(CGColor(gray: mark.ink == .white ? 0 : 1, alpha: 1))
            context.setLineWidth(max(2, mark.radius / 9))
            context.strokeEllipse(in: circle)

            let text = String(mark.number)
            let size = mark.radius * min(1.15, 2.55 / CGFloat(text.count))
            let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil)
            let label = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    CGColor(gray: mark.ink == .violet ? 1 : 0, alpha: 1)
            ])
            let line = CTLineCreateWithAttributedString(label as CFAttributedString)
            let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: circle.midX - glyphs.midX, y: circle.midY - glyphs.midY)
            CTLineDraw(line, context)
        }
    }
}
