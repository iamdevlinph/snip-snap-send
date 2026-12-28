import AppKit

enum Tool: String, CaseIterable {
    case select = "Select", arrow = "Arrow", box = "Box", highlight = "Highlight"
    case step = "Step", text = "Text", blur = "Blur", cover = "Cover", crop = "Crop"

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .highlight: return "highlighter"
        case .step: return "1.circle"
        case .text: return "textformat"
        case .blur: return "drop.halffull"
        case .cover: return "rectangle.fill"
        case .crop: return "crop"
        }
    }

    var hint: String {
        switch self {
        case .select: return "Drag a mark to move it. Drag a handle to resize. Delete removes it."
        case .arrow: return "Drag from the tail to the arrowhead."
        case .box: return "Drag to outline an area."
        case .highlight: return "Drag to highlight an area."
        case .step: return "Click to add a numbered step."
        case .text: return "Click to place a label or click an existing label to edit it."
        case .blur: return "Drag to blur. Use Cover for sensitive details."
        case .cover: return "Drag to cover an area with solid black."
        case .crop: return "Drag to crop. Undo restores the full image."
        }
    }
}

enum Ink: String, CaseIterable {
    case coral = "Red", gold = "Yellow", green = "Green", blue = "Blue", violet = "Purple", white = "White"
    var color: CGColor {
        let rgb: Int
        switch self {
        case .coral: rgb = 0xed3748
        case .gold: rgb = 0xffcd19
        case .green: rgb = 0x13aa66
        case .blue: rgb = 0x087efa
        case .violet: rgb = 0x984af3
        case .white: rgb = 0xffffff
        }
        return CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

/// Edits always use the original bitmap's pixels, with (0,0) in the top left.
/// A crop changes the viewport. It never shifts stored annotation coordinates.
struct Mark: Identifiable, Equatable {
    let id = UUID()
    let tool: Tool
    var start: CGPoint
    var end: CGPoint
    var ink: Ink
    var width: CGFloat
    var number: Int = 0
    var text = ""
    var fontSize: CGFloat = LabelLayout.defaultSize

    var hasHandles: Bool { tool != .step && tool != .text }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
    var radius: CGFloat { max(16, 12 + width * 2) }
    var bounds: CGRect {
        if tool == .step {
            return CGRect(x: start.x - radius, y: start.y - radius, width: 2 * radius, height: 2 * radius)
        }
        return rect
    }
    var valid: Bool {
        switch tool {
        case .step: return true
        case .text: return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .select: return false
        case .arrow: return hypot(end.x - start.x, end.y - start.y) >= 3
        default: return rect.width >= 2 && rect.height >= 2
        }
    }

    func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        let padding = tolerance + width / 2
        if tool == .arrow {
            let dx = end.x - start.x, dy = end.y - start.y
            let projection = ((p.x - start.x) * dx + (p.y - start.y) * dy) / max(1, dx * dx + dy * dy)
            let t = min(1, max(0, projection))
            return hypot(p.x - start.x - t * dx, p.y - start.y - t * dy) <= padding
        }
        if tool == .box && rect.width > padding * 2 && rect.height > padding * 2 {
            return bounds.insetBy(dx: -padding, dy: -padding).contains(p)
                && !bounds.insetBy(dx: padding, dy: padding).contains(p)
        }
        return bounds.insetBy(dx: -padding, dy: -padding).contains(p)
    }
}

struct Edits: Equatable {
    var marks: [Mark] = []
    var crop: CGRect?
    var nextStep: Int { (marks.map(\.number).max() ?? 0) + 1 }
}

struct CaptureTab: Identifiable {
    let id = UUID()
    let title: String
    let timestamp: Date
    let original: CGImage
    private(set) var rendered: CGImage
    private(set) var edits = Edits()
    private var undoStack = [Edits]()
    private var redoStack = [Edits]()
    private var saved: Edits?
    var tool: Tool = .arrow
    var ink: Ink = .coral
    var width: CGFloat = 5
    var fontSize: CGFloat = LabelLayout.defaultSize
    var zoom: CGFloat?
    var selected: UUID?

    init(_ image: CGImage, title: String, timestamp: Date = Date(), fromFile: Bool = false) {
        self.title = title
        self.timestamp = timestamp
        self.original = image
        self.rendered = image
        if fromFile { saved = edits }
    }

    var viewport: CGRect { edits.crop ?? CGRect(x: 0, y: 0, width: original.width, height: original.height) }
    var dirty: Bool { saved != edits }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var selection: Mark? { edits.marks.first { $0.id == selected } }
    mutating func markSaved() { saved = edits }

    mutating func commit(_ next: Edits) throws {
        guard next != edits else { return }
        let bitmap = try Markup.render(original, edits: next)
        undoStack.append(edits)
        redoStack.removeAll()
        accept(next, bitmap)
    }

    mutating func undo() throws {
        guard let prior = undoStack.last else { return }
        let bitmap = try Markup.render(original, edits: prior)
        redoStack.append(edits)
        undoStack.removeLast()
        accept(prior, bitmap)
    }

    mutating func redo() throws {
        guard let next = redoStack.last else { return }
        let bitmap = try Markup.render(original, edits: next)
        undoStack.append(edits)
        redoStack.removeLast()
        accept(next, bitmap)
    }

    private mutating func accept(_ next: Edits, _ image: CGImage) {
        if edits.crop != next.crop { zoom = nil }
        edits = next
        rendered = image
        selected = nil
    }

    mutating func apply(_ input: Mark) throws {
        var mark = input
        guard mark.valid else { return }
        var next = edits
        if mark.tool == .text {
            let old = edits.marks.first { $0.id == mark.id }
            // A crop can hide part of a label. Moving or recoloring it should
            // preserve its geometry, just as for other marks.
            if old?.text != mark.text || old?.fontSize != mark.fontSize {
                mark = try mark.fittingLabel(in: viewport)
            }
        }
        if mark.tool == .crop {
            let area = mark.rect.integral.intersection(viewport)
            guard area.width >= 2, area.height >= 2 else { return }
            next.crop = area
        } else if let index = next.marks.firstIndex(where: { $0.id == mark.id }) {
            next.marks[index] = mark
        } else {
            next.marks.append(mark)
        }
        try commit(next)
        if mark.tool == .crop { tool = .select }
        if mark.tool == .text {
            tool = .select
            fontSize = mark.fontSize
        }
        if tool == .select && mark.tool != .crop { selected = mark.id }
    }

    mutating func removeSelection() throws {
        guard let selected else { return }
        var next = edits
        next.marks.removeAll { $0.id == selected }
        try commit(next)
    }
}

struct CombineSource: Identifiable {
    let id: UUID
    let title: String
    let image: CGImage
}

struct CombineRequest: Identifiable {
    let id = UUID()
    let sources: [CombineSource]
}
