// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The pointer and keyboard rules of ShareX's region capture (RegionCaptureWindow.axaml.cs): the
// rectangle, ellipse and freehand regions, quick capture and multi region mode.

import CoreGraphics

/// A display's bounds in global points and its pixels per point.
public struct ScreenArea: Equatable {
    public let frame: CGRect
    public let scale: CGFloat

    public init(frame: CGRect, scale: CGFloat) {
        self.frame = frame
        self.scale = scale
    }
}

public struct RegionSelector {
    public enum Outcome: Equatable {
        case none
        case take([CaptureRegion])
        case cancel

        /// Taking one rectangle.
        public static func capture(_ rect: CGRect) -> Outcome { .take([CaptureRegion(.rectangle, rect)]) }
    }

    private enum Interaction: Equatable {
        case none
        /// Pressed on a window: a click takes it, and a drag draws a region instead.
        case pending
        case creating, moving
        case resizing(ShapeHandle)
    }

    public let screens: [ScreenArea]
    /// Window frames front to back, for picking a window by clicking it.
    public let windows: [CGRect]
    public let bounds: CGRect
    /// Releasing the mouse takes the picture.
    public let quickCapture: Bool
    /// Regions can be added one after another, then taken together.
    public let multiRegion: Bool
    public private(set) var shape: RegionShape

    public private(set) var cursor = CGPoint.zero
    /// The region being drawn or last drawn.
    public private(set) var selection: CaptureRegion?
    /// Regions already added in multi region mode.
    public private(set) var regions: [CaptureRegion] = []
    public private(set) var hover: CGRect?
    private var interaction = Interaction.none
    private var press = CGPoint.zero
    private var lastDrag = CGPoint.zero
    private var start: CaptureRegion?
    private var freehand: [CGPoint] = []
    private var straight = false

    public init(screens: [ScreenArea], windows: [CGRect], shape: RegionShape = .rectangle, quickCapture: Bool = true,
                multiRegion: Bool = false) {
        self.screens = screens
        bounds = CaptureGeometry.union(screens.map(\.frame))
        self.windows = windows
        self.shape = shape
        self.multiRegion = multiRegion
        self.quickCapture = quickCapture && !multiRegion
    }

    public enum Drag: Equatable { case none, creating, moving, resizing }
    public var dragKind: Drag {
        switch interaction {
        case .none: return .none
        case .pending, .creating: return .creating
        case .moving: return .moving
        case .resizing: return .resizing
        }
    }
    public var isDragging: Bool { interaction != .none }
    public var hoverShape: RegionShape { shape == .ellipse ? .ellipse : .rectangle }
    /// The rectangle of the selection, or else of the window under the pointer.
    public var activeRect: CGRect? { selection?.bounds ?? hover }
    public var activeRegion: CaptureRegion? { selection ?? hover.map { CaptureRegion(hoverShape, $0) } }

    public func screen(at point: CGPoint) -> ScreenArea? {
        screens.first { $0.frame.contains(point) } ?? screens.min {
            distance(point, $0.frame) < distance(point, $1.frame)
        }
    }

    private func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }

    private func window(at point: CGPoint) -> CGRect? {
        for frame in windows where frame.contains(point) {
            let visible = frame.intersection(bounds)
            return visible.isNull ? nil : visible
        }
        return nil
    }

    // MARK: Regions

    /// Big enough to be taken: five pixels each way, and a freehand outline of three points.
    private func isValid(_ region: CaptureRegion) -> Bool {
        let scale = screen(at: region.bounds.origin)?.scale ?? 1
        return (region.bounds.width * scale).rounded() >= CaptureGeometry.minimumSize
            && (region.bounds.height * scale).rounded() >= CaptureGeometry.minimumSize
            && (region.shape != .freehand || region.points.count >= 3)
    }

    /// The most pixels per point among the displays a rectangle touches.
    public func scale(of rect: CGRect) -> CGFloat {
        screens.filter { $0.frame.intersects(rect) }.map(\.scale).max() ?? screens.first?.scale ?? 1
    }

    public var hasValidSelection: Bool { selection.map(isValid) ?? false }
    public var hasAnyRegion: Bool { hasValidSelection || !regions.isEmpty }
    public var selectedRegions: [CaptureRegion] { regions + (hasValidSelection ? [selection!] : []) }
    /// Whether the selection shows handles to resize it by.
    public var canResize: Bool { !quickCapture && hasValidSelection && selection?.shape != .freehand }

    private func isInRegion(_ point: CGPoint) -> Bool {
        (hasValidSelection && selection!.contains(point)) || regions.contains { $0.contains(point) }
    }

    private mutating func updateHover() {
        guard interaction == .none else { return }
        let blocked = multiRegion ? isInRegion(cursor) : hasValidSelection
        hover = blocked || shape == .freehand ? nil : window(at: cursor)
    }

    private mutating func addSelectionToRegions() {
        if multiRegion, hasValidSelection { regions.append(selection!) }
    }

    public static func handlePoint(_ handle: ShapeHandle, of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX + handle.horizontal * rect.width / 2, y: rect.midY + handle.vertical * rect.height / 2)
    }

    public static let handles: [ShapeHandle] = [.topLeft, .top, .topRight, .right, .bottomRight, .bottom, .bottomLeft, .left]

    public func handle(at point: CGPoint) -> ShapeHandle? {
        guard canResize, let rect = selection?.bounds else { return nil }
        return Self.handles.first {
            let p = Self.handlePoint($0, of: rect)
            return abs(p.x - point.x) <= 8 && abs(p.y - point.y) <= 8
        }
    }

    // MARK: Pointer

    public mutating func move(to point: CGPoint) {
        cursor = point
        updateHover()
    }

    /// Follows the pointer without picking up windows, as while a drawing tool is in use.
    public mutating func follow(to point: CGPoint) { cursor = point }

    @discardableResult
    public mutating func mouseDown(at point: CGPoint, clicks: Int = 1) -> Outcome {
        move(to: point)
        // A double click in a region takes them all.
        if clicks >= 2, isInRegion(point) { return confirm() }
        press = point
        lastDrag = point
        start = selection
        freehand = []
        straight = false
        if let handle = handle(at: point) {
            interaction = .resizing(handle)
        } else if hasValidSelection, !quickCapture, selection!.contains(point) {
            interaction = .moving
        } else if let index = regions.lastIndex(where: { $0.contains(point) }) {
            // An added region is picked up again.
            let region = regions.remove(at: index)
            addSelectionToRegions()
            selection = region
            start = region
            interaction = .moving
        } else if let hover {
            addSelectionToRegions()
            selection = CaptureRegion(hoverShape, hover)
            start = selection
            interaction = .pending
        } else {
            addSelectionToRegions()
            if shape == .freehand {
                freehand = [point]
                selection = CaptureRegion(freehand: freehand)
            } else {
                selection = CaptureRegion(shape, CGRect(origin: point, size: .zero))
            }
            interaction = .creating
        }
        hover = nil
        return .none
    }

    /// `square` is Shift; `moving` is Control, which drags the whole selection instead of resizing it.
    public mutating func mouseDragged(to point: CGPoint, square: Bool = false, moving: Bool = false) {
        cursor = point
        switch interaction {
        case .none: return
        case .pending:
            let scale = screen(at: press)?.scale ?? 1
            guard hypot(point.x - press.x, point.y - press.y) * scale >= 4 else { return }
            interaction = .creating
            selection = CaptureRegion(hoverShape, CGRect(origin: press, size: .zero))
            create(to: point, square: square, moving: false)
        case .creating:
            if shape == .freehand, !freehand.isEmpty {
                // With Shift the last stretch is a straight line.
                let inside = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
                if freehand.last == inside { return }
                if square, straight { freehand[freehand.count - 1] = inside } else { freehand.append(inside) }
                straight = square
                selection = CaptureRegion(freehand: freehand)
            } else {
                create(to: point, square: square, moving: moving)
            }
        case .moving:
            if let start { selection = moved(start, by: CGPoint(x: point.x - press.x, y: point.y - press.y)) }
        case .resizing(let handle):
            guard let start else { return }
            let old = start.bounds
            var left = old.minX, right = old.maxX, top = old.minY, bottom = old.maxY
            let x = min(max(point.x, bounds.minX), bounds.maxX), y = min(max(point.y, bounds.minY), bounds.maxY)
            if handle.horizontal < 0 { left = x }
            if handle.horizontal > 0 { right = x }
            if handle.vertical < 0 { top = y }
            if handle.vertical > 0 { bottom = y }
            selection = CaptureRegion(start.shape, CGRect(x: min(left, right), y: min(top, bottom),
                                                          width: abs(right - left), height: abs(bottom - top)))
        }
        lastDrag = point
    }

    private func moved(_ region: CaptureRegion, by delta: CGPoint) -> CaptureRegion {
        let target = CaptureGeometry.move(region.bounds, by: delta, within: bounds)
        return region.offset(dx: target.minX - region.bounds.minX, dy: target.minY - region.bounds.minY)
    }

    private mutating func create(to point: CGPoint, square: Bool, moving: Bool) {
        if moving, let current = selection, isValid(current) {
            let new = moved(current, by: CGPoint(x: point.x - lastDrag.x, y: point.y - lastDrag.y))
            press = CGPoint(x: press.x + new.bounds.minX - current.bounds.minX, y: press.y + new.bounds.minY - current.bounds.minY)
            selection = new
        } else {
            let scale = screen(at: press)?.scale ?? 1
            let rect = CaptureGeometry.selectionRect(from: press, to: point, bounds: bounds, scale: scale, square: square)
            selection = CaptureRegion(selection?.shape ?? hoverShape, rect)
        }
        lastDrag = point
    }

    public mutating func mouseUp(at point: CGPoint) -> Outcome {
        guard interaction != .none else { return .none }
        cursor = point
        interaction = .none
        freehand = []
        if !hasValidSelection { selection = nil }
        if hasValidSelection, quickCapture { return .take([selection!]) }
        updateHover()
        return .none
    }

    // MARK: Commands

    public mutating func setShape(_ new: RegionShape) {
        if new != shape, interaction == .creating || interaction == .pending { clearSelection() }
        shape = new
        updateHover()
    }

    /// Ends a drag without losing the regions, as when a drawing tool is picked.
    public mutating func endInteraction() {
        interaction = .none
        freehand = []
        if !hasValidSelection { selection = nil }
        hover = nil
    }

    /// The right button drops a region, and with none under it cancels the capture.
    public mutating func rightClick() -> Outcome { perform(.removeShapeCancelCapture) }

    /// Carries out the action set for a mouse button.
    public mutating func perform(_ action: RegionAction) -> Outcome {
        switch action {
        case .nothing: return .none
        case .cancelCapture: return .cancel
        case .removeShapeCancelCapture:
            // A press under way is given up first, then the region under the pointer.
            if interaction != .none {
                clearSelection()
                return .none
            }
            return removeRegion(at: cursor) ? .none : .cancel
        case .captureFullscreen: return fullscreen()
        case .captureActiveMonitor: return activeMonitor()
        case .captureSelection: return confirm()
        // The window carries this out, since the selector knows nothing of drawing.
        case .swapToolType: return .none
        }
    }

    public mutating func clearSelection() {
        selection = nil
        interaction = .none
        freehand = []
        updateHover()
    }

    @discardableResult
    public mutating func removeRegion(at point: CGPoint) -> Bool {
        if hasValidSelection, selection!.contains(point) {
            clearSelection()
            return true
        }
        guard let index = regions.lastIndex(where: { $0.contains(point) }) else { return false }
        regions.remove(at: index)
        updateHover()
        return true
    }

    /// The Delete key: drops the selection, or else the region added last.
    public mutating func deleteRegion() {
        if hasValidSelection {
            clearSelection()
        } else if !regions.isEmpty {
            regions.removeLast()
            updateHover()
        }
    }

    /// Takes the regions, or with none yet the window under the pointer.
    public mutating func confirm() -> Outcome {
        if !hasAnyRegion, let hover { selection = CaptureRegion(hoverShape, hover) }
        return hasAnyRegion ? .take(selectedRegions) : .none
    }

    public func fullscreen() -> Outcome { .capture(bounds) }

    public func activeMonitor() -> Outcome {
        screen(at: cursor).map { .capture($0.frame) } ?? .none
    }
}
