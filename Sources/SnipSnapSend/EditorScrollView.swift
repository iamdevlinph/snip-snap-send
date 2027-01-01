import AppKit
import SwiftUI

/// Zoom is measured in screen pixels per image pixel, just like the footer presets.
struct EditorZoom {
    static let padding: CGFloat = 26
    let fit: CGFloat

    init(image: CGSize, viewport: CGSize, displayScale: CGFloat) {
        let margin = 2 * Self.padding + 4
        fit = displayScale * min(1, max(1, viewport.width - margin) / image.width,
                                 max(1, viewport.height - margin) / image.height)
    }

    func adjusted(_ zoom: CGFloat, by factor: CGFloat) -> CGFloat {
        guard factor.isFinite, factor > 0 else { return zoom }
        // A tall combined screenshot can already fit below the smallest preset.
        return min(4, max(min(0.1, fit / 2), zoom * factor))
    }

    static func wheelFactor(delta: CGFloat, precise: Bool, phase: NSEvent.Phase,
                            momentum: NSEvent.Phase, inverted: Bool) -> CGFloat? {
        // Keep two-finger scrolling and its momentum for panning. Some physical
        // wheels also send precise deltas, but without a gesture phase.
        guard delta != 0, momentum.isEmpty, !precise || phase.isEmpty else { return nil }
        let steps = (inverted ? -delta : delta) / (precise ? 12 : 1)
        return pow(1.12, min(3, max(-3, steps)))
    }
}

/// Scope wheel and pinch handling to the editor. The image stays in SwiftUI's
/// render tree and the drawing surface stays in unscaled view points.
struct EditorScrollView: NSViewRepresentable {
    let canvas: CanvasView
    let viewport: CGSize
    let displayScale: CGFloat
    let onZoom: (CGFloat) -> Void

    private var limits: EditorZoom {
        EditorZoom(image: canvas.tab.viewport.size, viewport: viewport, displayScale: displayScale)
    }

    private var page: Page {
        Page(canvas: canvas, zoom: canvas.tab.zoom ?? limits.fit, displayScale: displayScale)
    }

    func makeNSView(context: Context) -> Scroller { Scroller(self) }

    func updateNSView(_ view: Scroller, context: Context) {
        view.update(self)
    }

    private struct Page: View {
        let canvas: CanvasView
        let zoom: CGFloat
        let displayScale: CGFloat

        var size: CGSize {
            let pixels = canvas.tab.viewport.size
            return CGSize(width: pixels.width * zoom / displayScale, height: pixels.height * zoom / displayScale)
        }

        var body: some View {
            canvas
                .frame(width: size.width, height: size.height)
                .background {
                    Image(decorative: canvas.labelRequest?.background ?? canvas.tab.rendered, scale: 1)
                        .resizable()
                        .interpolation(zoom > 1 ? .none : .high)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(0.16), radius: 9, y: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    final class Scroller: NSScrollView {
        private let page: NSHostingView<Page>
        private var editor: EditorScrollView
        private var requestedZoom: CGFloat?
        private var anchor: CGPoint?

        init(_ editor: EditorScrollView) {
            self.editor = editor
            page = NSHostingView(rootView: editor.page)
            super.init(frame: CGRect(origin: .zero, size: editor.viewport))
            backgroundColor = .underPageBackgroundColor
            hasHorizontalScroller = true
            hasVerticalScroller = true
            autohidesScrollers = true
            page.sizingOptions = []
            documentView = page
        }

        required init?(coder: NSCoder) { fatalError("Programmatic view") }

        func update(_ next: EditorScrollView) {
            editor = next
            let content = next.page
            let padding = 2 * EditorZoom.padding
            let size = CGSize(width: max(next.viewport.width, content.size.width + padding),
                              height: max(next.viewport.height, content.size.height + padding))
            let oldSize = page.frame.size
            let previous = page.rootView
            let visible = contentView.bounds
            let focus = anchor ?? CGPoint(x: visible.midX, y: visible.midY)
            anchor = nil
            requestedZoom = nil
            page.rootView = content
            guard size != oldSize else { return }
            page.setFrameSize(size)
            guard oldSize != .zero, content.zoom != previous.zoom else { return }

            // Both images are centered in their documents. Scale the distance
            // from the old center to the pointer, then clamp at the page edges.
            let ratio = content.zoom / previous.zoom
            var target = visible
            target.origin.x += size.width / 2 + (focus.x - oldSize.width / 2) * ratio - focus.x
            target.origin.y += size.height / 2 + (focus.y - oldSize.height / 2) * ratio - focus.y
            contentView.scroll(to: contentView.constrainBoundsRect(target).origin)
            reflectScrolledClipView(contentView)
        }

        override func magnify(with event: NSEvent) {
            zoom(by: 1 + event.magnification, at: event.locationInWindow)
        }

        override func scrollWheel(with event: NSEvent) {
            guard event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
                  let factor = EditorZoom.wheelFactor(delta: event.scrollingDeltaY,
                      precise: event.hasPreciseScrollingDeltas, phase: event.phase,
                      momentum: event.momentumPhase, inverted: event.isDirectionInvertedFromDevice) else {
                super.scrollWheel(with: event)
                return
            }
            zoom(by: factor, at: event.locationInWindow)
        }

        func zoom(by factor: CGFloat, at location: CGPoint) {
            // Multiple events may arrive before SwiftUI applies the next frame.
            let current = requestedZoom ?? page.rootView.zoom
            let next = editor.limits.adjusted(current, by: factor)
            guard next != current else { return }
            anchor = contentView.convert(location, from: nil)
            requestedZoom = next
            editor.onZoom(next)
        }
    }
}
