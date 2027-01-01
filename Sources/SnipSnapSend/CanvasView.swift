import AppKit
import Combine
import SwiftUI

struct CanvasView: NSViewRepresentable {
    let tab: CaptureTab
    let onSelect: (UUID?) -> Void
    let onCommit: (Mark) -> Void
    let onDelete: () -> Void
    let onEditText: (CGPoint, Mark?, CGPoint?) -> Void
    var labelRequest: LabelRequest?

    func makeNSView(context: Context) -> Surface { Surface(self) }

    func updateNSView(_ view: Surface, context: Context) {
        view.update(self)
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.endDrag()
    }

    final class Surface: NSView {
        private enum Action { case insert, move, resizeStart, resizeEnd }
        private struct Drag {
            let action: Action
            let anchor: CGPoint
            let original: Mark
            var preview: Mark
        }

        private var canvas: CanvasView
        private var tab: CaptureTab { canvas.tab }
        private var drag: Drag?
        private var labelUpdates: AnyCancellable?
        private var scaleX: CGFloat { bounds.width / tab.viewport.width }
        private var scaleY: CGFloat { bounds.height / tab.viewport.height }
        private var imageHeight: CGFloat { CGFloat(tab.original.height) }

        init(_ canvas: CanvasView) {
            self.canvas = canvas
            super.init(frame: .zero)
            observeLabel()
        }

        required init?(coder: NSCoder) { fatalError("Programmatic view") }

        func update(_ next: CanvasView) {
            let changedTool = tab.tool != next.tab.tool
            let changedLabel = canvas.labelRequest !== next.labelRequest
            if changedLabel || changedTool || tab.id != next.tab.id || tab.edits != next.tab.edits || tab.zoom != next.tab.zoom {
                endDrag()
            }
            canvas = next
            if changedLabel { observeLabel() }
            if changedLabel || changedTool { window?.invalidateCursorRects(for: self) }
            needsDisplay = true
        }

        private func observeLabel() {
            labelUpdates = canvas.labelRequest?.$preview.sink { [weak self] _ in
                guard let self else { return }
                needsDisplay = true
                window?.invalidateCursorRects(for: self)
            }
        }

        func endDrag() {
            drag = nil
            needsDisplay = true
        }

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { canvas.labelRequest != nil }

        override func resetCursorRects() {
            if let request = canvas.labelRequest {
                if let mark = request.preview {
                    addCursorRect(frameForMark(mark).intersection(visibleRect), cursor: .openHand)
                }
                return
            }
            addCursorRect(bounds, cursor: tab.tool == .select ? .arrow : .crosshair)
        }

        // NSView and CGContext are bottom-left based. Edits use original, top-left
        // pixels even after a crop, a zoom change, or scrolling the canvas.
        private func pixel(_ point: CGPoint) -> CGPoint {
            let x = min(bounds.maxX, max(bounds.minX, point.x))
            let y = min(bounds.maxY, max(bounds.minY, point.y))
            return CGPoint(x: tab.viewport.minX + (x - bounds.minX) / scaleX,
                           y: tab.viewport.minY + (bounds.maxY - y) / scaleY)
        }

        private func local(_ pixel: CGPoint) -> CGPoint {
            CGPoint(x: bounds.minX + (pixel.x - tab.viewport.minX) * scaleX,
                    y: bounds.maxY - (pixel.y - tab.viewport.minY) * scaleY)
        }

        private func frameForMark(_ mark: Mark) -> CGRect {
            let box = mark.bounds
            return CGRect(origin: local(CGPoint(x: box.minX, y: box.maxY)),
                          size: CGSize(width: box.width * scaleX, height: box.height * scaleY))
        }

        private func editText(at point: CGPoint, existing: Mark?) {
            var anchor = local(point)
            if let existing {
                let visible = frameForMark(existing).intersection(visibleRect)
                if !visible.isEmpty { anchor = CGPoint(x: visible.midX, y: visible.midY) }
            }
            canvas.onEditText(point, existing, window?.convertPoint(toScreen: convert(anchor, to: nil)))
        }

        private func hitMark(at p: CGPoint) -> Mark? {
            let tolerance = 5 / min(scaleX, scaleY)
            var blur: Mark?
            // Rendering places all blurs underneath all other marks, even if
            // a blur was applied most recently.
            for mark in tab.edits.marks.reversed() {
                let padding = mark.width / 2
                guard mark.bounds.insetBy(dx: -padding, dy: -padding).intersects(tab.viewport),
                      mark.contains(p, tolerance: tolerance) else { continue }
                if mark.tool != .blur { return mark }
                if blur == nil { blur = mark }
            }
            return blur
        }

        override func mouseDown(with event: NSEvent) {
            guard !bounds.isEmpty else { return }
            endDrag()
            let location = convert(event.locationInWindow, from: nil)
            let p = pixel(location)
            if let request = canvas.labelRequest {
                if let mark = request.preview, mark.contains(p, tolerance: 0) {
                    drag = Drag(action: .move, anchor: p, original: mark, preview: mark)
                } else {
                    request.panel?.makeKeyAndOrderFront(nil)
                }
                return
            }
            window?.makeFirstResponder(self)
            if tab.tool == .text {
                let target = hitMark(at: p)
                editText(at: p, existing: target?.tool == .text ? target : nil)
                return
            }
            if tab.tool != .select {
                let mark = Mark(tool: tab.tool, start: p, end: p, ink: tab.ink, width: tab.width,
                                number: tab.tool == .step ? tab.edits.nextStep : 0)
                drag = Drag(action: .insert, anchor: p, original: mark, preview: mark)
                return
            }

            // A visible handle wins over a mark behind it. The hit target stays
            // the same size in screen points at every zoom level.
            if let mark = tab.selection, mark.hasHandles {
                let a = local(mark.start), b = local(mark.end)
                let da = hypot(location.x - a.x, location.y - a.y)
                let db = hypot(location.x - b.x, location.y - b.y)
                if min(da, db) <= 8 {
                    drag = Drag(action: da < db ? .resizeStart : .resizeEnd,
                                anchor: p, original: mark, preview: mark)
                    return
                }
            }
            let target = hitMark(at: p)
            if let mark = target {
                if mark.tool == .text, event.clickCount == 2 {
                    editText(at: p, existing: mark)
                    return
                }
                drag = Drag(action: .move, anchor: p, original: mark, preview: mark)
            }
            canvas.onSelect(target?.id)
        }

        override func mouseDragged(with event: NSEvent) { updateDrag(event) }

        // A zero-distance drag must preserve the original geometry, even if
        // part of the selected mark falls beyond a crop.
        private func displacement(_ delta: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
            min(max(0, upper), max(min(0, lower), delta))
        }

        private func updateDrag(_ event: NSEvent) {
            guard var current = drag, !bounds.isEmpty else { return }
            let p = pixel(convert(event.locationInWindow, from: nil))
            var mark = current.original
            let dx = p.x - current.anchor.x, dy = p.y - current.anchor.y
            switch current.action {
            case .insert:
                mark.end = p
                if mark.tool == .step { mark.start = p }
            case .move:
                // Keep the original size and allow a partially cropped annotation
                // to move without snapping its invisible edges into the viewport.
                let rect = mark.bounds
                let limit = tab.viewport.contains(rect) ? tab.viewport :
                    CGRect(x: 0, y: 0, width: tab.original.width, height: tab.original.height)
                let x = displacement(dx, lower: limit.minX - rect.minX, upper: limit.maxX - rect.maxX)
                let y = displacement(dy, lower: limit.minY - rect.minY, upper: limit.maxY - rect.maxY)
                mark.start = CGPoint(x: mark.start.x + x, y: mark.start.y + y)
                mark.end = CGPoint(x: mark.end.x + x, y: mark.end.y + y)
            case .resizeStart, .resizeEnd:
                let old = current.action == .resizeStart ? mark.start : mark.end
                let x = displacement(dx, lower: tab.viewport.minX - old.x, upper: tab.viewport.maxX - old.x)
                let y = displacement(dy, lower: tab.viewport.minY - old.y, upper: tab.viewport.maxY - old.y)
                let next = CGPoint(x: old.x + x, y: old.y + y)
                if current.action == .resizeStart { mark.start = next } else { mark.end = next }
            }
            current.preview = mark
            drag = current
            if let request = canvas.labelRequest, request.draft.id == mark.id {
                request.draft = mark
            }
            needsDisplay = true
        }

        override func mouseUp(with event: NSEvent) {
            updateDrag(event)
            guard let edit = drag else { return }
            endDrag()
            if let request = canvas.labelRequest {
                request.panel?.makeKeyAndOrderFront(nil)
                return
            }
            guard edit.preview.valid, edit.action == .insert || edit.preview != edit.original else { return }
            canvas.onCommit(edit.preview)
        }

        override func cancelOperation(_ sender: Any?) {
            endDrag()
            if let request = canvas.labelRequest {
                request.panel?.close()
                return
            }
            if tab.tool == .select { canvas.onSelect(nil) }
        }

        override func keyDown(with event: NSEvent) {
            if let panel = canvas.labelRequest?.panel {
                panel.makeKeyAndOrderFront(nil)
                panel.sendEvent(event)
                return
            }
            if event.keyCode == 53 {
                cancelOperation(nil)
            } else if (event.keyCode == 36 || event.keyCode == 76),
                      event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                      let mark = tab.selection, mark.tool == .text {
                endDrag()
                editText(at: mark.start, existing: mark)
            } else if (event.keyCode == 51 || event.keyCode == 117),
                      event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                      tab.tool == .select, tab.selection != nil {
                endDrag()
                canvas.onDelete()
            } else {
                super.keyDown(with: event)
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard !bounds.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: bounds)

            if let request = canvas.labelRequest {
                transformToImage(context)
                if let mark = request.preview {
                    Markup.draw(mark, in: context, imageHeight: imageHeight)
                }
                for mark in request.foreground {
                    Markup.draw(mark, in: context, imageHeight: imageHeight)
                }
                return
            }
            if tab.tool == .select {
                if let mark = drag?.preview ?? tab.selection {
                    outline(mark, handles: mark.hasHandles, in: context)
                }
                return
            }
            guard let mark = drag?.preview, mark.valid else { return }
            if mark.tool == .blur || mark.tool == .crop {
                outline(mark, handles: false, in: context)
                return
            }
            transformToImage(context)
            Markup.draw(mark, in: context, imageHeight: imageHeight)
        }

        private func transformToImage(_ context: CGContext) {
            context.translateBy(x: bounds.minX, y: bounds.minY)
            context.scaleBy(x: scaleX, y: scaleY)
            context.translateBy(x: -tab.viewport.minX, y: tab.viewport.maxY - imageHeight)
        }

        // Only the overlay uses view points. It is never part of the exported bitmap.
        private func outline(_ mark: Mark, handles: Bool, in context: CGContext) {
            let first = local(mark.start), last = local(mark.end)
            let path = CGMutablePath()
            if mark.tool == .arrow {
                path.move(to: first)
                path.addLine(to: last)
            } else {
                let frame = frameForMark(mark)
                if mark.tool == .step { path.addEllipse(in: frame) } else { path.addRect(frame) }
            }
            context.saveGState()
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(2)
            context.addPath(path)
            context.strokePath()
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.25)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.addPath(path)
            context.strokePath()
            context.restoreGState()
            guard handles else { return }
            context.setFillColor(NSColor.white.cgColor)
            context.setStrokeColor(NSColor.systemBlue.cgColor)
            context.setLineWidth(2)
            for point in [first, last] {
                let knob = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
                context.fillEllipse(in: knob)
                context.strokeEllipse(in: knob)
            }
        }
    }
}
