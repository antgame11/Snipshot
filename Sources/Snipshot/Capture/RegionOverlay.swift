// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Drawing ported from RegionSelectionOverlay.cs, MagnifierPixelGrid.cs and RegionCaptureWindow.axaml.

import AppKit
import SnipshotCore

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The frozen picture of one display.
final class FrozenView: FlippedView {
    var image: CGImage?

    override func draw(_ dirtyRect: NSRect) {
        if let image { drawImage(image, in: bounds, quality: .none) }
    }
}

/// Dimming, selection outline, magnifier and information labels for one display.
final class RegionOverlayView: FlippedView {
    unowned let session: RegionSession
    let area: ScreenArea

    init(session: RegionSession, area: ScreenArea) {
        self.session = session
        self.area = area
        super.init(frame: NSRect(origin: .zero, size: area.frame.size))
        trackMouse()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    private var accent: NSColor { Theme.current.accent }
    /// Selection lines are white over black dashes, which shows on any picture.
    private var edge: NSColor { .white }
    private var pixel: CGFloat { 1 / area.scale }

    private func local(_ rect: CGRect) -> NSRect { rect.offsetBy(dx: -area.frame.minX, dy: -area.frame.minY) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let selector = session.selector
        if let annotator = session.annotator, let context = NSGraphicsContext.current?.cgContext {
            annotator.drawShapes(in: self, context: context)
            if annotator.isDrawing {
                // While a drawing tool is in use the screen is shown undimmed, unless regions
                // are waiting to be taken.
                if !selector.quickCapture, selector.hasAnyRegion { drawRegions() }
                return annotator.drawControls(in: self)
            }
        }
        drawRegions()
        if !selector.isDragging, selector.canResize, let rect = selector.selection?.bounds {
            for handle in RegionSelector.handles {
                let point = RegionSelector.handlePoint(handle, of: rect)
                ResizeNode.draw(at: NSPoint(x: point.x - area.frame.minX, y: point.y - area.frame.minY))
            }
        }

        if area.frame.contains(selector.cursor), session.annotator?.covers(selector.cursor) != true {
            if session.options.showScreenCrosshair { drawScreenCrosshair() }
            drawPointerHUD()
        }
        if session.options.showInfo { drawSelectionInfo() }
    }

    /// The part of a region on this display, in the view's coordinates.
    private func shown(_ region: CaptureRegion) -> CaptureRegion? {
        let moved = region.offset(dx: -area.frame.minX, dy: -area.frame.minY)
        return moved.bounds.intersects(bounds) ? moved : nil
    }

    /// Dims everything outside the regions and outlines each of them.
    private func drawRegions() {
        let selector = session.selector
        let active = selector.activeRegion.flatMap { $0.bounds.isEmpty ? nil : shown($0) }
        // In multi region mode the window under the pointer shows beside the selection.
        var extra: CaptureRegion?
        if !selector.isDragging, selector.multiRegion, selector.hasValidSelection, let hover = selector.hover,
           hover != selector.selection?.bounds {
            extra = shown(CaptureRegion(selector.hoverShape, hover))
        }
        let others = selector.regions.compactMap(shown)
        let clear = others + [active, extra].compactMap { $0 }

        NSColor(white: 0, alpha: CGFloat(session.options.backgroundDimStrength) / 100).setFill()
        if clear.isEmpty {
            bounds.fill(using: .sourceOver)
        } else if clear.count == 1, clear[0].shape == .rectangle {
            let a = clear[0].bounds.intersection(bounds)
            for rect in [NSRect(x: 0, y: 0, width: bounds.width, height: a.minY),
                         NSRect(x: 0, y: a.minY, width: a.minX, height: a.height),
                         NSRect(x: a.maxX, y: a.minY, width: bounds.width - a.maxX, height: a.height),
                         NSRect(x: 0, y: a.maxY, width: bounds.width, height: bounds.height - a.maxY)]
            where rect.width > 0 && rect.height > 0 {
                rect.fill(using: .sourceOver)
            }
        } else if let context = NSGraphicsContext.current?.cgContext {
            // Cut out of a layer of its own, so the shapes drawn under the dimming stay.
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.fill(bounds)
            context.setBlendMode(.clear)
            for region in clear {
                context.addPath(region.path)
                context.fillPath(using: .evenOdd)
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }

        for region in others { drawAnts(region) }
        if let extra { drawAnts(extra) }
        if let active {
            drawAnts(active)
            if session.options.showCenterCrosshair, selector.hasValidSelection, let selection = selector.selection {
                drawCenterCrosshair(local(selection.bounds))
            }
        }
    }

    private func drawScreenCrosshair() {
        let x = session.selector.cursor.x - area.frame.minX, y = session.selector.cursor.y - area.frame.minY
        for (from, to) in [(NSPoint(x: 0, y: y), NSPoint(x: x - 5, y: y)), (NSPoint(x: x + 5, y: y), NSPoint(x: bounds.width, y: y)),
                           (NSPoint(x: x, y: 0), NSPoint(x: x, y: y - 5)), (NSPoint(x: x, y: y + 5), NSPoint(x: x, y: bounds.height))]
        where to.x > from.x || to.y > from.y {
            let line = NSBezierPath()
            line.move(to: from)
            line.line(to: to)
            line.lineWidth = pixel
            edge.setStroke()
            line.stroke()
            line.setLineDash([5 * pixel, 5 * pixel], count: 2, phase: 0)
            NSColor(white: 0, alpha: 230.0 / 255).setStroke()
            line.stroke()
        }
    }

    /// The text beside the pointer: its position, or the custom text with the pixel's color.
    private func pointerText() -> String {
        let selector = session.selector
        let x = Int((selector.cursor.x * area.scale).rounded(.down))
        let y = Int((selector.cursor.y * area.scale).rounded(.down))
        guard session.options.useCustomInfoText, !session.options.customInfoText.isEmpty else { return "X: \(x) Y: \(y)" }
        var color = (0, 0, 0)
        if let image = session.frozenImage(for: area) {
            let px = min(max(Int(((selector.cursor.x - area.frame.minX) * area.scale).rounded(.down)), 0), image.width - 1)
            let py = min(max(Int(((selector.cursor.y - area.frame.minY) * area.scale).rounded(.down)), 0), image.height - 1)
            if let sample = image.cropping(to: CGRect(x: px, y: py, width: 1, height: 1)),
               let pixelColor = NSBitmapImageRep(cgImage: sample).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) {
                color = (Int((pixelColor.redComponent * 255).rounded()), Int((pixelColor.greenComponent * 255).rounded()),
                         Int((pixelColor.blueComponent * 255).rounded()))
            }
        }
        let hex = String(format: "%02x%02x%02x", color.0, color.1, color.2)
        var text = session.options.customInfoText
        for (token, value) in [("$hex", hex), ("$HEX", hex.uppercased()), ("$x", "\(x)"), ("$y", "\(y)"), ("$r", "\(color.0)"),
                               ("$g", "\(color.1)"), ("$b", "\(color.2)"), ("$n", "\n")] {
            text = text.replacingOccurrences(of: token, with: value)
        }
        return text
    }

    private func drawAnts(_ region: CaptureRegion) {
        guard region.shape != .rectangle else { return drawAnts(region.bounds.intersection(bounds)) }
        let outline = region.shape == .ellipse
            ? CGPath(ellipseIn: region.bounds.insetBy(dx: pixel / 2, dy: pixel / 2), transform: nil)
            : region.offset(dx: pixel / 2, dy: pixel / 2).path
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setLineWidth(pixel)
        context.setStrokeColor(edge.cgColor)
        context.addPath(outline)
        context.strokePath()
        context.setLineDash(phase: 0, lengths: [5 * pixel, 5 * pixel])
        context.setStrokeColor(NSColor(white: 0, alpha: 230.0 / 255).cgColor)
        context.addPath(outline)
        context.strokePath()
        context.restoreGState()
    }

    private func drawAnts(_ rect: NSRect) {
        let inner = rect.insetBy(dx: pixel / 2, dy: pixel / 2)
        let solid = NSBezierPath(rect: inner)
        solid.lineWidth = pixel
        edge.setStroke()
        solid.stroke()

        let dashes = NSBezierPath()
        for (from, to) in [(NSPoint(x: inner.minX, y: inner.minY), NSPoint(x: inner.maxX, y: inner.minY)),
                           (NSPoint(x: inner.minX, y: inner.minY), NSPoint(x: inner.minX, y: inner.maxY)),
                           (NSPoint(x: inner.maxX, y: inner.minY), NSPoint(x: inner.maxX, y: inner.maxY)),
                           (NSPoint(x: inner.minX, y: inner.maxY), NSPoint(x: inner.maxX, y: inner.maxY))] {
            dashes.move(to: from)
            dashes.line(to: to)
        }
        dashes.lineWidth = pixel
        dashes.setLineDash([5 * pixel, 5 * pixel], count: 2, phase: 0)
        NSColor(white: 0, alpha: 230.0 / 255).setStroke()
        dashes.stroke()
    }

    private func drawCenterCrosshair(_ rect: NSRect) {
        let x = (rect.midX / pixel).rounded(.down), y = (rect.midY / pixel).rounded(.down)
        func cross(_ cx: CGFloat, _ cy: CGFloat, _ color: NSColor) {
            color.setFill()
            NSRect(x: (cx - 10) * pixel, y: cy * pixel, width: 21 * pixel, height: pixel).fill()
            NSRect(x: cx * pixel, y: (cy - 10) * pixel, width: pixel, height: 21 * pixel).fill()
        }
        cross(x - 1, y - 1, .black)
        cross(x, y, edge)
    }

    private func label(_ text: String, origin: NSPoint) {
        // Multiple line text is drawn line by line.
        let theme = Theme.current
        let rect = NSRect(origin: origin, size: labelSize(text))
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        theme.background.setFill()
        path.fill()
        theme.border.setStroke()
        path.stroke()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.enumerated() {
            Text.draw(String(line), in: NSRect(x: rect.minX + 7, y: rect.minY + 5 + CGFloat(index) * lineHeight,
                                                width: rect.width - 14, height: lineHeight),
                      font: Theme.font(12, .semibold), alignment: .center)
        }
    }

    private var lineHeight: CGFloat { Text.lineHeight(Theme.font(12, .semibold)) }

    private func labelSize(_ text: String) -> NSSize {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let width = lines.map { Text.width(String($0), Theme.font(12, .semibold)) }.max() ?? 0
        return NSSize(width: width + 18, height: lineHeight * CGFloat(lines.count) + 10)
    }

    private func drawPointerHUD() {
        let selector = session.selector
        let cursor = NSPoint(x: selector.cursor.x - area.frame.minX, y: selector.cursor.y - area.frame.minY)
        let text = session.options.showInfo ? pointerText() : ""
        let textSize = session.options.showInfo ? labelSize(text) : .zero

        let magnifier = session.options.showMagnifier ? session.frozenImage(for: area) : nil
        let diameter = magnifier == nil ? 0 : CGFloat(min(max(session.options.magnifierSize, 50), 500)) + 2
        let width = max(diameter, textSize.width)
        let height = diameter + (magnifier == nil ? 0 : 10) + textSize.height

        // Below and to the right of the pointer, flipping to the other side at the display's edges.
        var origin = NSPoint(x: cursor.x + 18, y: cursor.y + 18)
        if origin.x + width > bounds.width { origin.x = cursor.x - 18 - width }
        if origin.y + height > bounds.height { origin.y = cursor.y - 18 - height }
        origin.x = min(max(origin.x, 0), max(0, bounds.width - width))
        origin.y = min(max(origin.y, 0), max(0, bounds.height - height))

        if let magnifier {
            drawMagnifier(magnifier, cursor: cursor,
                          in: NSRect(x: origin.x + (width - diameter) / 2, y: origin.y, width: diameter, height: diameter))
        }
        if session.options.showInfo {
            label(text, origin: NSPoint(x: origin.x + (width - textSize.width) / 2, y: origin.y + height - textSize.height))
        }
    }

    private func drawMagnifier(_ image: CGImage, cursor: NSPoint, in outer: NSRect) {
        let count = min(max(session.options.magnifierPixelCount, 3), 35) | 1
        let inner = outer.insetBy(dx: 1, dy: 1)
        let cell = inner.width / CGFloat(count)
        let centerX = Int((cursor.x * area.scale).rounded(.down))
        let centerY = Int((cursor.y * area.scale).rounded(.down))

        let square = session.options.useSquareMagnifier
        func shape(_ rect: NSRect) -> NSBezierPath { square ? NSBezierPath(rect: rect) : NSBezierPath(ovalIn: rect) }
        NSColor.white.setFill()
        shape(outer).fill()

        NSGraphicsContext.saveGraphicsState()
        shape(inner).addClip()
        for row in 0..<count {
            for column in 0..<count {
                let x = min(max(centerX + column - count / 2, 0), image.width - 1)
                let y = min(max(centerY + row - count / 2, 0), image.height - 1)
                if let sample = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) {
                    drawImage(sample, in: NSRect(x: inner.minX + CGFloat(column) * cell, y: inner.minY + CGFloat(row) * cell,
                                                 width: cell + pixel, height: cell + pixel), quality: .none)
                }
            }
        }

        let middle = CGFloat(count / 2)
        let center = NSRect(x: inner.minX + middle * cell, y: inner.minY + middle * cell, width: cell, height: cell)
        accent.withAlphaComponent(75.0 / 255).setFill()
        for arm in [NSRect(x: inner.minX, y: center.minY, width: center.minX - inner.minX, height: cell),
                    NSRect(x: center.maxX, y: center.minY, width: inner.maxX - center.maxX, height: cell),
                    NSRect(x: center.minX, y: inner.minY, width: cell, height: center.minY - inner.minY),
                    NSRect(x: center.minX, y: center.maxY, width: cell, height: inner.maxY - center.maxY)] {
            arm.fill(using: .sourceOver)
        }
        NSColor(white: 0, alpha: 75.0 / 255).setFill()
        for index in 1..<count {
            NSRect(x: inner.minX + CGFloat(index) * cell - pixel, y: inner.minY, width: pixel, height: inner.height).fill(using: .sourceOver)
            NSRect(x: inner.minX, y: inner.minY + CGFloat(index) * cell - pixel, width: inner.width, height: pixel).fill(using: .sourceOver)
        }
        for (rect, color) in [(center, NSColor.black), (center.insetBy(dx: pixel, dy: pixel), NSColor.white)] {
            let path = NSBezierPath(rect: rect.insetBy(dx: pixel / 2, dy: pixel / 2))
            path.lineWidth = pixel
            color.setStroke()
            path.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        let ring = shape(inner)
        ring.lineWidth = 1
        NSColor.black.setStroke()
        ring.stroke()
    }

    /// "X: Y: W: H:" in pixels, under the selection or above it when there is no room.
    private func drawSelectionInfo() {
        let selector = session.selector
        guard let rect = selector.activeRect,
              // Shown once, on the display holding the bottom left corner.
              selector.screen(at: CGPoint(x: rect.minX, y: rect.maxY - 1 / area.scale))?.frame == area.frame else { return }
        let scale = area.scale
        let text = "X: \(Int((rect.minX * scale).rounded())) Y: \(Int((rect.minY * scale).rounded())) "
            + "W: \(max(1, Int((rect.width * scale).rounded()))) H: \(max(1, Int((rect.height * scale).rounded())))"
        let size = labelSize(text)
        let local = self.local(rect)
        var y = local.maxY + 8
        if y + size.height > bounds.height { y = local.minY - size.height }
        let x = min(max(local.minX, 0), max(0, bounds.width - size.width))
        label(text, origin: NSPoint(x: x, y: min(max(y, 0), max(0, bounds.height - size.height))))
    }

    // MARK: Input

    private func point(_ event: NSEvent) -> CGPoint { event.cgEvent?.location ?? ScreenSpace.mouseLocation }

    private var annotator: Annotator? { session.annotator }
    /// The press under way went to a drop down or the color picker.
    private var swallowed = false

    private func keys(_ event: NSEvent) -> EditorKeys {
        EditorKeys(shift: event.modifierFlags.contains(.shift),
                   command: !event.modifierFlags.intersection([.control, .command]).isEmpty)
    }

    /// With drawing tools the pointer depends on what is under it, so no fixed pointer is set.
    var hasDrawingTools = false

    override func resetCursorRects() {
        if !hasDrawingTools { addCursorRect(bounds, cursor: .crosshair) }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = point(event)
        // A box being typed in or a color code field keeps the keyboard.
        if window?.isKeyWindow == false, annotator?.textView == nil { window?.makeKey() }
        if let annotator {
            annotator.mouseMoved(point)
            if annotator.covers(point) {
                NSCursor.arrow.set()
            } else if annotator.isDrawing {
                annotator.cursor(at: point).set()
            } else {
                regionCursor(at: point).set()
            }
        } else {
            regionCursor(at: point).set()
        }
        // Nothing on screen follows the pointer while drawing, so nothing is redrawn.
        if annotator?.isDrawing == true { return session.track(point) }
        session.update { $0.move(to: point) }
    }

    private func regionCursor(at point: CGPoint) -> NSCursor {
        session.selector.handle(at: point) != nil ? .openHand : .crosshair
    }

    override func mouseDown(with event: NSEvent) {
        // Control and a click is a right click on a Mac, except while drawing, where Control is ShareX's.
        if event.modifierFlags.contains(.control), annotator?.isDrawing != true { return rightMouseDown(with: event) }
        window?.makeKey()
        if let annotator {
            swallowed = annotator.intercept(point(event))
            if swallowed { return }
            window?.makeFirstResponder(self)
            if annotator.isDrawing { return annotator.mouseDown(point(event), keys: keys(event), clicks: event.clickCount) }
        }
        var outcome = RegionSelector.Outcome.none
        session.update { outcome = $0.mouseDown(at: point(event), clicks: event.clickCount) }
        if case .resizing = session.selector.dragKind { NSCursor.closedHand.set() }
        session.resolve(outcome)
    }

    override func mouseDragged(with event: NSEvent) {
        if swallowed { return }
        if let annotator, annotator.isDrawing {
            annotator.mouseDragged(point(event), keys: keys(event))
            session.track(point(event))
            return session.redraw()
        }
        let shift = event.modifierFlags.contains(.shift)
        // Command also moves, because macOS reads a Control click as a right click.
        let moving = !event.modifierFlags.intersection([.control, .command]).isEmpty
        session.update { $0.mouseDragged(to: point(event), square: shift, moving: moving) }
    }

    override func mouseUp(with event: NSEvent) {
        if swallowed {
            swallowed = false
            return
        }
        if let annotator, annotator.isDrawing { return annotator.mouseUp() }
        if event.modifierFlags.contains(.control) { return rightMouseUp(with: event) }
        var outcome = RegionSelector.Outcome.none
        session.update { outcome = $0.mouseUp(at: point(event)) }
        session.resolve(outcome)
        if !session.isDone { regionCursor(at: point(event)).set() }
    }

    /// A right or middle click.
    private func click(_ action: RegionAction, at point: CGPoint) {
        if let annotator {
            if annotator.intercept(point) { return }
            if annotator.isDrawing { return session.resolve(annotator.perform(action, at: point)) }
            if action == .swapToolType { return annotator.toggleToolType() }
        }
        var outcome = RegionSelector.Outcome.none
        session.update {
            $0.move(to: point)
            outcome = $0.perform(action)
        }
        session.resolve(outcome)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return }
        click(session.options.middleClickAction, at: point(event))
    }

    override func rightMouseDown(with event: NSEvent) {}

    override func rightMouseUp(with event: NSEvent) { click(session.options.rightClickAction, at: point(event)) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let annotator, annotator.textView == nil, window?.isKeyWindow == true,
           !(window?.firstResponder is NSText),
           annotator.shortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if let annotator, annotator.popup != nil { return annotator.closePopup() }
        session.resolve(.cancel)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0, annotator?.isDrawing != true else { return }
        let step = event.scrollingDeltaY > 0 ? 1 : -1
        // The wheel changes how many pixels the magnifier shows; with Control it changes its size.
        if event.modifierFlags.contains(.control) {
            session.options.magnifierSize = min(max(session.options.magnifierSize + step * 10, 50), 500)
        } else {
            session.options.magnifierPixelCount = min(max(session.options.magnifierPixelCount - step * 2, 3), 35) | 1
        }
        session.onOptionsChange?(session.options)
        session.redraw()
    }

    override func keyDown(with event: NSEvent) {
        if annotator?.keyDown(event) == true { return }
        let selector = session.selector
        switch event.keyCode {
        case 53: session.resolve(.cancel)
        case 36, 76: session.confirm()
        case 49: session.resolve(selector.fullscreen())
        case 50: session.resolve(selector.activeMonitor())
        case 51, 117: session.update { $0.deleteRegion() }
        case 123, 124, 125, 126:
            // Arrows nudge the pointer by one pixel, or ten with Shift.
            let distance = (event.modifierFlags.contains(.shift) ? 10 : 1) / (selector.screen(at: selector.cursor)?.scale ?? 1)
            var target = ScreenSpace.mouseLocation
            target.x += event.keyCode == 123 ? -distance : event.keyCode == 124 ? distance : 0
            target.y += event.keyCode == 126 ? -distance : event.keyCode == 125 ? distance : 0
            CGWarpMouseCursorPosition(target)
            CGAssociateMouseAndMouseCursorPosition(1)
            session.update { selector in
                if selector.isDragging { selector.mouseDragged(to: target) } else { selector.move(to: target) }
            }
        default: break
        }
    }
}

/// One region capture: an overlay on every display sharing a selection.
@MainActor
final class RegionSession {
    private(set) var selector: RegionSelector
    var options: RegionOptions
    /// The drawing tools, for captures that have them.
    var annotator: Annotator?
    /// Called when the wheel changes the magnifier, so the choice is kept.
    var onOptionsChange: ((RegionOptions) -> Void)?
    private let shots: [DisplayShot]
    private var panels: [NSPanel] = []
    private(set) var views: [RegionOverlayView] = []
    private var completion: (([CaptureRegion]?) -> Void)?
    private var observer: NSObjectProtocol?

    /// `shots` is empty for the transparent variant, which shows the live screen. Only a
    /// screenshot can be made of several regions.
    init(screens: [ScreenArea], windows: [CGRect], shots: [DisplayShot], options: RegionOptions, allowsMultiple: Bool = false) {
        selector = RegionSelector(screens: screens, windows: options.detectWindows ? windows : [],
                                  quickCapture: options.quickCapture, multiRegion: allowsMultiple && options.multiRegion)
        self.shots = shots
        self.options = options
        views = screens.map { RegionOverlayView(session: self, area: $0) }
    }

    func frozenImage(for area: ScreenArea) -> CGImage? {
        shots.first { $0.frame == area.frame }?.image
    }

    func update(_ change: (inout RegionSelector) -> Void) {
        change(&selector)
        redraw()
    }

    func redraw() { views.forEach { $0.needsDisplay = true } }

    /// Notes where the pointer is without redrawing.
    func track(_ point: CGPoint) { selector.follow(to: point) }

    var isDone: Bool { completion == nil }

    /// Takes the regions chosen, or with none yet the window under the pointer.
    func confirm() {
        var outcome = RegionSelector.Outcome.none
        update { outcome = $0.confirm() }
        resolve(outcome)
    }

    func start(completion: @escaping ([CaptureRegion]?) -> Void) {
        self.completion = completion
        for view in views {
            let frame = ScreenSpace.flip(view.area.frame)
            let panel = OverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none
            panel.hasShadow = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            // Set explicitly so that clicks on see-through pixels stay with the overlay.
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true

            let container = FlippedView(frame: NSRect(origin: .zero, size: frame.size))
            if let image = frozenImage(for: view.area) {
                let frozen = FrozenView(frame: container.bounds)
                frozen.image = image
                container.addSubview(frozen)
            }
            view.frame = container.bounds
            container.addSubview(view)
            panel.contentView = container
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }

        NSApp.activate(ignoringOtherApps: true)
        let mouse = ScreenSpace.mouseLocation
        selector.move(to: mouse)
        if let index = views.firstIndex(where: { $0.area.frame.contains(mouse) }) ?? views.indices.first {
            panels[index].makeKeyAndOrderFront(nil)
            panels[index].makeFirstResponder(views[index])
        }
        for (panel, view) in zip(panels, views) { panel.makeFirstResponder(view) }
        views.forEach { $0.hasDrawingTools = annotator != nil }
        annotator?.attach(to: self)
        redraw()

        // A change of displays makes the overlays and pictures wrong, so give up.
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resolve(.cancel) }
        }
    }

    /// Hides the overlays while a system dialog is up, and brings them back.
    func suspend() { panels.forEach { $0.orderOut(nil) } }

    func resume() {
        panels.forEach { $0.orderFrontRegardless() }
        NSApp.activate(ignoringOtherApps: true)
        let mouse = ScreenSpace.mouseLocation
        if let index = views.firstIndex(where: { $0.area.frame.contains(mouse) }) ?? views.indices.first,
           panels.indices.contains(index) {
            panels[index].makeKeyAndOrderFront(nil)
            panels[index].makeFirstResponder(views[index])
        }
        redraw()
    }

    func resolve(_ outcome: RegionSelector.Outcome) {
        let result: [CaptureRegion]?
        switch outcome {
        case .none: return
        case .cancel: result = nil
        case .take(let regions): result = regions
        }
        guard let completion else { return }
        // Text still being typed is part of the picture.
        _ = annotator?.finish()
        annotator?.dismiss()
        self.completion = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        panels.forEach { $0.orderOut(nil) }
        // A view left in a window could be asked to draw after this capture is gone.
        views.forEach { $0.removeFromSuperview() }
        panels.removeAll()
        NSCursor.arrow.set()
        completion(result)
    }
}
