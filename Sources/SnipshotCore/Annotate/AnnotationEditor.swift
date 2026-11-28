// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// What the mouse and keys do to shapes, ported from ShareX.ImageEditor's EditorInputController.cs
// and EditorSelectionController.cs. It draws nothing itself.

import CoreGraphics
import Foundation

/// Something the editor needs from the window around it.
public enum EditorRequest: Equatable {
    case editText(UUID)
    /// Choose a picture file for a new shape centered at a point, or to replace a shape's.
    case chooseImage(at: CGPoint, replacing: UUID?)
    case chooseEmoji(at: CGPoint, replacing: UUID?)
}

public struct EditorKeys: Equatable {
    /// Keeps proportions, or the angle in steps of 45 degrees.
    public var shift: Bool
    /// ShareX's Control: draws over shapes instead of picking them, and moves a shape being drawn.
    public var command: Bool
    public init(shift: Bool = false, command: Bool = false) {
        self.shift = shift
        self.command = command
    }
}

public final class AnnotationEditor {
    private enum Drag {
        case none
        case creating(anchor: CGPoint, last: CGPoint, commandAtPress: Bool)
        case moving(UUID, last: CGPoint)
        case resizing(ShapeHandle, original: Annotation)
        case cloning(anchor: CGPoint, unit: CGFloat)
    }

    /// Shapes smaller than this, in image pixels, are dropped as stray clicks.
    public static let minimumSize: CGFloat = 5

    public private(set) var annotations: [Annotation] = []
    public private(set) var tool: AnnotationTool = .select
    public private(set) var selectedID: UUID?
    /// The shape being drawn, shown but not yet kept.
    public private(set) var draft: Annotation?
    /// The area being chosen with the Clone tool.
    public private(set) var cloneArea: CGRect?
    public var options: AnnotationOptions { didSet { if options != oldValue { onOptions?(options) } } }
    /// The next step's number, and the number counting starts from.
    public private(set) var nextNumber = 1
    public private(set) var firstNumber = 1
    public var onChange: (() -> Void)?
    public var onOptions: ((AnnotationOptions) -> Void)?
    /// The picture of a pointer shape and its size in image pixels.
    public var pointerPicture: ((PointerShape) -> (CGImage, CGSize)?)?
    public let renderer: ShapeRenderer

    private var drag = Drag.none
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    /// The shapes as they were when the current drag began.
    private var before: [Annotation] = []
    /// The shape whose style is being changed, so that one slider drag is one step back.
    private var styling: UUID?
    private var straight = false

    public init(options: AnnotationOptions, renderer: ShapeRenderer) {
        self.options = options
        self.renderer = renderer
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var isDragging: Bool { if case .none = drag { return false } else { return true } }

    public var selected: Annotation? { annotations.first { $0.id == selectedID } }

    private func index(_ id: UUID?) -> Int? { annotations.firstIndex { $0.id == id } }

    /// Shapes to draw, the one being drawn last. Highlights go under the other shapes drawn so far.
    public var visible: [Annotation] {
        guard let draft else { return annotations }
        var result = annotations
        if draft.tool == .highlight, let first = result.firstIndex(where: { !$0.tool.isEffect }) {
            result.insert(draft, at: first)
        } else {
            result.append(draft)
        }
        return result
    }

    private func changed() { onChange?() }

    // MARK: History

    private func remember(_ previous: [Annotation]) {
        guard previous != annotations else { return }
        undoStack.append(previous)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack = []
        styling = nil
    }

    public func undo() {
        guard !isDragging, let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        restore(previous)
    }

    public func redo() {
        guard !isDragging, let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        restore(next)
    }

    private func restore(_ shapes: [Annotation]) {
        annotations = shapes
        if index(selectedID) == nil { selectedID = nil }
        styling = nil
        renumber()
        changed()
    }

    private func renumber() {
        nextNumber = max(annotations.filter { $0.tool == .step }.map { $0.number + 1 }.max() ?? firstNumber, firstNumber)
    }

    public func setFirstNumber(_ value: Int) {
        firstNumber = min(max(value, 1), 10)
        nextNumber = firstNumber
        changed()
    }

    // MARK: Tools and styles

    public func select(tool new: AnnotationTool) {
        cancelDrawing()
        tool = new
        if new != .select { selectedID = nil }
        if new.isRemembered { options.lastTool = new }
        changed()
    }

    public func select(_ id: UUID?) {
        selectedID = id
        styling = nil
        changed()
    }

    /// The shape the toolbar's settings apply to, if any.
    private var styled: Annotation? {
        guard let selected, tool == .select || selected.tool == tool else { return nil }
        return selected
    }

    /// The tool whose settings the toolbar shows.
    public var optionTool: AnnotationTool { tool == .select ? selected?.tool ?? .select : tool }

    public var style: ShapeStyle { styled?.style ?? options.style(for: tool) }

    /// Changes the selected shape, if there is one, and remembers the setting for new shapes.
    public func change(_ body: (inout ShapeStyle) -> Void) {
        var new = style
        body(&new)
        guard new != style else { return }
        let target = optionTool
        if let shape = styled, let i = index(shape.id) {
            if styling != shape.id {
                undoStack.append(annotations)
                redoStack = []
                styling = shape.id
            }
            let old = annotations[i]
            annotations[i].style = new
            if target == .cursor, old.style.pointer != new.pointer, let made = pointerPicture?(new.pointer) {
                annotations[i].picture = ShapePicture(made.0)
                annotations[i].end = CGPoint(x: old.start.x + made.1.width * old.unit, y: old.start.y + made.1.height * old.unit)
            }
            resizeText(i, from: old)
        }
        options.remember(new, for: target)
        changed()
    }

    /// Keeps text boxes the size of their text when its font changes.
    private func resizeText(_ i: Int, from old: Annotation) {
        let new = annotations[i]
        let fontChanged = old.style.fontSize != new.style.fontSize || old.style.fontFamily != new.style.fontFamily
            || old.style.bold != new.style.bold || old.style.italic != new.style.italic
            || old.style.strokeWidth != new.style.strokeWidth
        if new.tool == .text, fontChanged {
            let size = ShapeGeometry.textSize(new)
            let center = CGPoint(x: new.frame.midX, y: new.frame.midY)
            annotations[i].start = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
            annotations[i].end = CGPoint(x: center.x + size.width / 2, y: center.y + size.height / 2)
        } else if new.tool == .speechBalloon, new.style.autoSize, fontChanged || !old.style.autoSize {
            fitBalloon(i)
        }
    }

    private func fitBalloon(_ i: Int) {
        guard !annotations[i].text.isEmpty else { return }
        let size = ShapeGeometry.balloonSize(annotations[i])
        let origin = annotations[i].frame.origin
        annotations[i].start = origin
        annotations[i].end = CGPoint(x: origin.x + size.width, y: origin.y + size.height)
    }

    // MARK: Pointer

    /// The topmost shape at a point that `matching` accepts.
    public func shape(at point: CGPoint, tolerance: CGFloat, matching: (Annotation) -> Bool = { _ in true }) -> Annotation? {
        annotations.reversed().first { matching($0) && ShapeGeometry.hit($0, at: point, tolerance: tolerance) }
    }

    /// Whether pressing on a shape picks it up with the current tool: any shape with Select, only
    /// spotlights with Spotlight, none with Freehand, else shapes of the same kind.
    private func picks(_ a: Annotation) -> Bool {
        switch tool {
        case .select: return true
        case .freehand: return false
        default: return a.tool == tool
        }
    }

    public func handle(at point: CGPoint, radius: CGFloat) -> ShapeHandle? {
        guard let selected else { return nil }
        return ShapeGeometry.handles(selected).reversed().first {
            abs($0.point.x - point.x) <= radius && abs($0.point.y - point.y) <= radius
        }?.handle
    }

    /// `unit` is the canvas units in an image pixel where the pointer is.
    @discardableResult
    public func pointerDown(_ point: CGPoint, unit: CGFloat, keys: EditorKeys = EditorKeys(), clicks: Int = 1) -> EditorRequest? {
        cancelDrawing()
        before = annotations
        let ignoreShapes = tool != .select && keys.command
        if !ignoreShapes {
            if let selected, let handle = handle(at: point, radius: 8 * unit) {
                drag = .resizing(handle, original: selected)
                return nil
            }
            if let hit = shape(at: point, tolerance: 5 * unit, matching: picks) {
                selectedID = hit.id
                styling = nil
                changed()
                if clicks == 2 {
                    switch hit.tool {
                    case .text, .speechBalloon: return .editText(hit.id)
                    case .image: return .chooseImage(at: point, replacing: hit.id)
                    case .emoji: return .chooseEmoji(at: point, replacing: hit.id)
                    default: break
                    }
                }
                drag = .moving(hit.id, last: point)
                return nil
            }
        }
        selectedID = nil
        styling = nil
        defer { changed() }

        let style = options.style(for: tool)
        var shape = Annotation(tool: tool, start: point, unit: unit, style: style)
        switch tool {
        case .select: return nil
        case .image: return .chooseImage(at: point, replacing: nil)
        case .emoji: return .chooseEmoji(at: point, replacing: nil)
        case .clone:
            cloneArea = CGRect(origin: point, size: .zero)
            drag = .cloning(anchor: point, unit: unit)
            return nil
        case .text:
            // The text color must show.
            if shape.style.textColor.isClear { shape.style.textColor = .secondary }
            annotations.append(shape)
            selectedID = shape.id
            return .editText(shape.id)
        case .speechBalloon:
            if shape.style.fillColor.isClear {
                let c = shape.style.strokeColor
                let light = 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue > 0.5
                shape.style.fillColor = ShapeColor(light ? 0xFF00_0000 : 0xFFFF_FFFF)
            }
        case .step:
            shape.number = nextNumber
            nextNumber += 1
        case .cursor:
            guard let made = pointerPicture?(style.pointer) else { return nil }
            shape.picture = ShapePicture(made.0)
            shape.end = CGPoint(x: point.x + made.1.width * unit, y: point.y + made.1.height * unit)
        case .smartEraser:
            shape.eraser = renderer.eraserFill(for: .zero, start: point, unit: unit)
        case .freehand:
            shape.points = [point]
            straight = false
        default: break
        }
        draft = shape
        drag = .creating(anchor: point, last: point, commandAtPress: keys.command)
        return nil
    }

    public static func snapped(_ point: CGPoint, from start: CGPoint) -> CGPoint {
        let dx = point.x - start.x, dy = point.y - start.y
        let length = hypot(dx, dy)
        guard length >= 0.001 else { return point }
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: start.x + length * cos(angle), y: start.y + length * sin(angle))
    }

    private static func box(_ anchor: CGPoint, _ point: CGPoint, square: Bool) -> (CGPoint, CGPoint) {
        var dx = point.x - anchor.x, dy = point.y - anchor.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        return (CGPoint(x: min(anchor.x, anchor.x + dx), y: min(anchor.y, anchor.y + dy)),
                CGPoint(x: max(anchor.x, anchor.x + dx), y: max(anchor.y, anchor.y + dy)))
    }

    public func pointerDragged(_ point: CGPoint, keys: EditorKeys = EditorKeys()) {
        switch drag {
        case .none: return
        case .moving(let id, let last):
            guard let i = index(id) else { return }
            annotations[i] = ShapeGeometry.moved(annotations[i], by: CGVector(dx: point.x - last.x, dy: point.y - last.y))
            drag = .moving(id, last: point)
        case .resizing(let handle, let original):
            guard let i = index(original.id) else { return }
            if handle == .rotate {
                var angle = ShapeGeometry.angle(original, toward: point)
                // Shift turns in steps of 45 degrees.
                if keys.shift { angle = (angle / 45).rounded() * 45 }
                annotations[i] = ShapeGeometry.rotated(original, to: angle)
                break
            }
            var target = point
            if keys.shift, handle == .start || handle == .end {
                target = Self.snapped(point, from: handle == .start ? original.end : original.start)
            }
            var shape = ShapeGeometry.dragged(original, handle, to: target)
            if keys.shift, [.topLeft, .topRight, .bottomLeft, .bottomRight].contains(handle), original.rotation == 0,
               original.tool != .emoji, original.frame.width > 0, original.frame.height > 0 {
                // The corner opposite stays, and the proportions with it.
                let old = original.frame
                let anchor = CGPoint(x: handle == .topLeft || handle == .bottomLeft ? old.maxX : old.minX,
                                     y: handle == .topLeft || handle == .topRight ? old.maxY : old.minY)
                // A picture keeps its own proportions, even after being stretched.
                let aspect = original.picture.map { CGSize(width: $0.image.width, height: $0.image.height) } ?? old.size
                let scale = max(abs(point.x - anchor.x) / aspect.width, abs(point.y - anchor.y) / aspect.height)
                let corner = CGPoint(x: anchor.x + (point.x < anchor.x ? -1 : 1) * aspect.width * scale,
                                     y: anchor.y + (point.y < anchor.y ? -1 : 1) * aspect.height * scale)
                shape = ShapeGeometry.dragged(original, handle, to: corner)
            }
            if shape.tool == .speechBalloon, handle != .tail { shape.style.autoSize = false }
            if shape.tool == .smartEraser { shape.eraser = renderer.eraserFill(for: shape.frame, start: shape.start, unit: shape.unit) }
            annotations[i] = shape
        case .cloning(let anchor, let unit):
            let corners = Self.box(anchor, point, square: keys.shift)
            cloneArea = CGRect(x: corners.0.x, y: corners.0.y, width: corners.1.x - corners.0.x, height: corners.1.y - corners.0.y)
            drag = .cloning(anchor: anchor, unit: unit)
        case .creating(var anchor, let last, var commandAtPress):
            guard var shape = draft else { return }
            if !keys.command { commandAtPress = false }
            if keys.command, !commandAtPress, ![.step, .cursor].contains(shape.tool) {
                let delta = CGVector(dx: point.x - last.x, dy: point.y - last.y)
                shape = ShapeGeometry.moved(shape, by: delta)
                anchor = CGPoint(x: anchor.x + delta.dx, y: anchor.y + delta.dy)
            } else {
                switch shape.tool {
                case .freehand:
                    // With Shift the last stretch is a straight line.
                    if keys.shift {
                        if straight { shape.points[shape.points.count - 1] = point }
                        else {
                            shape.points += [shape.points[shape.points.count - 1], point]
                            straight = true
                        }
                    } else {
                        if straight {
                            shape.points.append(shape.points[shape.points.count - 1])
                            straight = false
                        }
                        shape.points.append(point)
                    }
                case .line, .arrow:
                    shape.end = keys.shift ? Self.snapped(point, from: anchor) : point
                case .step:
                    shape.start = point
                    shape.end = point
                case .cursor:
                    let size = shape.frame.size
                    shape.start = point
                    shape.end = CGPoint(x: point.x + size.width, y: point.y + size.height)
                default:
                    (shape.start, shape.end) = Self.box(anchor, point, square: keys.shift)
                    if shape.tool == .smartEraser {
                        shape.eraser = renderer.eraserFill(for: shape.frame, start: anchor, unit: shape.unit)
                    }
                }
            }
            draft = shape
            drag = .creating(anchor: anchor, last: point, commandAtPress: commandAtPress)
        }
        changed()
    }

    @discardableResult
    public func pointerUp() -> EditorRequest? {
        let ending = drag
        drag = .none
        defer { changed() }
        switch ending {
        case .none: return nil
        case .moving, .resizing:
            remember(before)
            return nil
        case .cloning(_, let unit):
            defer { cloneArea = nil }
            guard let area = cloneArea, area.width >= Self.minimumSize * unit || area.height >= Self.minimumSize * unit else {
                return nil
            }
            clone(area, unit: unit)
            return nil
        case .creating:
            guard let shape = draft else { return nil }
            draft = nil
            let sized = ![.step, .freehand, .cursor].contains(shape.tool)
            let small = Self.minimumSize * shape.unit
            let size = shape.tool == .line || shape.tool == .arrow
                ? CGSize(width: abs(shape.end.x - shape.start.x), height: abs(shape.end.y - shape.start.y)) : shape.frame.size
            if sized, size.width < small, size.height < small { return nil }
            if shape.tool == .freehand, shape.points.count < 2 { return nil }
            if shape.tool == .highlight, let first = annotations.firstIndex(where: { !$0.tool.isEffect }) {
                annotations.insert(shape, at: first)
            } else {
                annotations.append(shape)
            }
            selectedID = shape.id
            remember(before)
            return shape.tool == .speechBalloon ? .editText(shape.id) : nil
        }
    }

    /// Drops the shape being drawn. Returns whether there was one.
    @discardableResult
    public func cancelDrawing() -> Bool {
        guard case .creating = drag else {
            if case .cloning = drag {
                drag = .none
                cloneArea = nil
                changed()
                return true
            }
            drag = .none
            return false
        }
        if draft?.tool == .step { renumber() }
        draft = nil
        drag = .none
        changed()
        return true
    }

    /// Escape: gives up drawing, or deselects. Returns false if there was nothing to give up.
    public func cancel() -> Bool {
        if cancelDrawing() { return true }
        if selectedID != nil {
            select(nil as UUID?)
            return true
        }
        return false
    }

    // MARK: Changes from the window

    /// Sets a shape's text when its editor closes. Text shapes left empty are removed.
    public func setText(_ id: UUID, _ text: String) {
        guard let i = index(id) else { return }
        var previous = annotations
        // A text shape just made was not there before.
        if annotations[i].tool == .text, annotations[i].text.isEmpty { previous.remove(at: i) }
        if annotations[i].tool == .text {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                annotations.remove(at: i)
                if selectedID == id { selectedID = nil }
            } else {
                let isNew = annotations[i].text.isEmpty
                annotations[i].text = text
                let size = ShapeGeometry.textSize(annotations[i])
                let frame = annotations[i].frame
                // New text starts where it was clicked; edited text keeps its middle.
                let origin = isNew ? annotations[i].start
                    : CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
                annotations[i].start = origin
                annotations[i].end = CGPoint(x: origin.x + size.width, y: origin.y + size.height)
            }
        } else {
            annotations[i].text = text
            if annotations[i].style.autoSize { fitBalloon(i) }
        }
        remember(previous)
        changed()
    }

    private func add(_ shape: Annotation) {
        let previous = annotations
        annotations.append(shape)
        selectedID = shape.id
        remember(previous)
        changed()
    }

    /// Adds a picture centered at a point, or gives a shape a new one. `size` is in image pixels.
    public func insert(picture: CGImage, size: CGSize, at point: CGPoint, unit: CGFloat, replacing: UUID? = nil) {
        if let i = index(replacing) {
            let previous = annotations
            annotations[i].picture = ShapePicture(picture)
            annotations[i].end = CGPoint(x: annotations[i].start.x + size.width * annotations[i].unit,
                                         y: annotations[i].start.y + size.height * annotations[i].unit)
            remember(previous)
            return changed()
        }
        let w = size.width * unit, h = size.height * unit
        var shape = Annotation(tool: .image, start: CGPoint(x: point.x - w / 2, y: point.y - h / 2), unit: unit,
                               style: options.style(for: .image))
        shape.end = CGPoint(x: shape.start.x + w, y: shape.start.y + h)
        shape.picture = ShapePicture(picture)
        add(shape)
    }

    public func insert(emoji: String, at point: CGPoint, unit: CGFloat, replacing: UUID? = nil) {
        options.lastEmoji = emoji
        if let i = index(replacing) {
            let previous = annotations
            annotations[i].text = emoji
            remember(previous)
            return changed()
        }
        let half = 64 * unit
        var shape = Annotation(tool: .emoji, start: CGPoint(x: point.x - half, y: point.y - half), unit: unit)
        shape.end = CGPoint(x: point.x + half, y: point.y + half)
        shape.text = emoji
        add(shape)
    }

    /// A copy of an area of the screenshot, laid over it ready to be dragged away.
    private func clone(_ area: CGRect, unit: CGFloat) {
        guard let source = renderer.source(in: area) else { return }
        var shape = Annotation(tool: .clone, start: source.rect.origin,
                               end: CGPoint(x: source.rect.maxX, y: source.rect.maxY), unit: unit)
        shape.picture = ShapePicture(source.image)
        add(shape)
    }

    public func deleteSelected() {
        guard let i = index(selectedID) else { return }
        cancelDrawing()
        let previous = annotations
        annotations.remove(at: i)
        selectedID = nil
        remember(previous)
        renumber()
        changed()
    }

    /// Removes the topmost shape at a point, as a right click does. Returns whether there was one.
    public func delete(at point: CGPoint, unit: CGFloat) -> Bool {
        guard let hit = shape(at: point, tolerance: 5 * unit) else { return false }
        selectedID = hit.id
        deleteSelected()
        return true
    }

    /// How far a pasted or duplicated shape lands from the first, in image pixels.
    private static let copyOffset: CGFloat = 20

    /// The shape last copied, kept from one capture to the next.
    public static var clipboard: Annotation?

    private func addCopy(of shape: Annotation) {
        var copy = ShapeGeometry.moved(shape, by: CGVector(dx: Self.copyOffset * shape.unit, dy: Self.copyOffset * shape.unit))
        copy.id = UUID()
        add(copy)
        renumber()
    }

    public func duplicate() {
        guard let selected, !isDragging else { return }
        addCopy(of: selected)
    }

    /// Copies the selected shape. Returns whether there was one.
    @discardableResult
    public func copy() -> Bool {
        guard let selected else { return false }
        Self.clipboard = selected
        return true
    }

    @discardableResult
    public func cut() -> Bool {
        guard !isDragging, copy() else { return false }
        deleteSelected()
        return true
    }

    @discardableResult
    public func paste() -> Bool {
        guard !isDragging, let shape = Self.clipboard else { return false }
        addCopy(of: shape)
        return true
    }

    /// Moves the selected shape in front of or behind the others.
    public func arrange(toFront: Bool) {
        guard let i = index(selectedID) else { return }
        let previous = annotations
        let shape = annotations.remove(at: i)
        annotations.insert(shape, at: toFront ? annotations.count : 0)
        remember(previous)
        changed()
    }

    public func nudge(dx: CGFloat, dy: CGFloat) {
        guard let i = index(selectedID) else { return }
        let previous = annotations
        annotations[i] = ShapeGeometry.moved(annotations[i], by: CGVector(dx: dx, dy: dy))
        remember(previous)
        changed()
    }
}
