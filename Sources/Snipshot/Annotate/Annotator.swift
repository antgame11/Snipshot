// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The annotation side of ShareX's RegionCaptureWindow: switching between the region tool and the
// drawing tools, the toolbar, text editing and the keys.

import AppKit
import SnipshotCore
import UniformTypeIdentifiers

/// The box text is typed in. Return finishes; with Shift or Control it starts a new line.
final class ShapeTextView: NSTextView {
    var onDone: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, !hasMarkedText() { return onDone?() ?? () }
        if event.keyCode == 36 || event.keyCode == 76, !hasMarkedText() {
            if event.modifierFlags.intersection([.shift, .control, .option]).isEmpty { return onDone?() ?? () }
            return insertText("\n", replacementRange: selectedRange())
        }
        super.keyDown(with: event)
    }
}

private final class TooltipView: FlippedView {
    var text = ""
    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        theme.menu.setFill()
        path.fill()
        theme.separator.setStroke()
        path.stroke()
        Text.draw(text, in: bounds.insetBy(dx: 8, dy: 0), font: Theme.font(12))
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The round white handle ShareX puts on the corners and sides of a selection.
enum ResizeNode {
    static let size: CGFloat = 15

    static func draw(at center: NSPoint) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = 8
        shadow.shadowColor = NSColor(white: 0, alpha: 100.0 / 255)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
final class Annotator: NSObject, NSTextViewDelegate {
    let editor: AnnotationEditor
    /// False while the region is being chosen, true while a drawing tool is in use.
    private(set) var isDrawing = false
    private(set) var toolbar: AnnotationToolbarView!
    private(set) var popup: PopupView?
    private(set) var textView: ShapeTextView?
    private(set) var editing: UUID?
    private weak var session: RegionSession?
    private let tooltipView = TooltipView(frame: .zero)
    /// The middle of the toolbar's top edge in global points, which stays put as its width changes.
    private(set) var toolbarAnchor = CGPoint.zero
    /// The region capture settings the toolbar follows.
    private(set) var region: RegionOptions
    private let onToolbarSize: (Int) -> Void
    private var dragFrom = CGPoint.zero
    private var toolbarFollows = true
    /// Set while the next click takes a color from the screen.
    private(set) var pickingColor: ((ShapeColor) -> Void)?
    private var pressed = false
    private let pasteboard: NSPasteboard

    init(shots: [DisplayShot], options: AnnotationOptions, region: RegionOptions = RegionOptions(),
         pasteboard: NSPasteboard = .general, onToolbarSize: @escaping (Int) -> Void = { _ in },
         onOptions: @escaping (AnnotationOptions) -> Void) {
        self.pasteboard = pasteboard
        self.region = region
        self.onToolbarSize = onToolbarSize
        editor = AnnotationEditor(options: options, renderer: ShapeRenderer(backdrop: DisplayBackdrop(shots)))
        super.init()
        editor.pointerPicture = { Pointers.picture($0) }
        editor.onOptions = onOptions
        toolbar = AnnotationToolbarView(annotator: self)
        editor.onChange = { [weak self] in self?.refresh() }
    }

    /// Shows the toolbar on the display under the pointer.
    func attach(to session: RegionSession) {
        self.session = session
        let saved = editor.options.toolbarAnchorPosition
        if saved.count == 2, session.views.contains(where: { $0.area.frame.contains(CGPoint(x: saved[0], y: saved[1] + 20)) }) {
            toolbarAnchor = CGPoint(x: saved[0], y: saved[1])
            toolbarFollows = false
        } else {
            toolbarAnchor = defaultAnchor(at: session.selector.cursor)
        }
        place()
    }

    private func view(at point: CGPoint) -> RegionOverlayView? {
        session?.views.first { $0.area.frame.contains(point) } ?? session?.views.first
    }

    /// The top middle of a display, below a camera notch.
    private func defaultAnchor(at point: CGPoint) -> CGPoint {
        guard let view = view(at: point) else { return .zero }
        let frame = view.area.frame
        let inset = NSScreen.screens.first { ScreenSpace.flip($0.frame) == frame }?.safeAreaInsets.top ?? 0
        // A little below the edge, since the glass floats.
        return CGPoint(x: frame.midX, y: frame.minY + inset + 8)
    }

    private func place() {
        guard let view = view(at: CGPoint(x: toolbarAnchor.x, y: toolbarAnchor.y + 20)) else { return }
        let frame = view.area.frame
        let left = (toolbarAnchor.x - toolbar.frame.width / 2).rounded()
        let x = min(max(left, frame.minX), max(frame.minX, frame.maxX - toolbar.frame.width))
        let y = min(max(toolbarAnchor.y, frame.minY), max(frame.minY, frame.maxY - toolbar.frame.height))
        if toolbar.superview !== view { view.addSubview(toolbar) }
        toolbar.setFrameOrigin(NSPoint(x: x - frame.minX, y: y - frame.minY))
    }

    func dragToolbar(_ offset: CGSize?) {
        closePopup()
        tooltip(nil, for: nil)
        guard let offset else {
            guard let view = toolbar.superview as? RegionOverlayView else { return }
            dragFrom = CGPoint(x: toolbar.frame.midX + view.area.frame.minX, y: toolbar.frame.minY + view.area.frame.minY)
            return
        }
        toolbarFollows = false
        toolbarAnchor = CGPoint(x: dragFrom.x + offset.width, y: dragFrom.y + offset.height)
        editor.options.toolbarAnchorPosition = [Double(toolbarAnchor.x), Double(toolbarAnchor.y)]
        place()
    }

    func resetToolbar() {
        editor.options.toolbarAnchorPosition = []
        toolbarFollows = false
        toolbarAnchor = defaultAnchor(at: ScreenSpace.mouseLocation)
        place()
    }

    /// Four pixels bigger or smaller, which is kept as the custom toolbar button size.
    func resizeToolbar(up: Bool) {
        closePopup()
        tooltip(nil, for: nil)
        let sizes = RegionOptions.toolbarButtonSizes
        let current = region.useCustomToolbarButtonSize ? region.toolbarButtonSize : Int(toolbar.buttonSize)
        region.toolbarButtonSize = min(max(current + (up ? 4 : -4), sizes.lowerBound), sizes.upperBound)
        region.useCustomToolbarButtonSize = true
        toolbar.configure()
        place()
        onToolbarSize(region.toolbarButtonSize)
    }

    func toggleToolbar() {
        closePopup()
        tooltip(nil, for: nil)
        toolbar.isHidden.toggle()
    }

    var regionShape: RegionShape { session?.selector.shape ?? .rectangle }

    private func refresh() {
        toolbar.refresh()
        place()
        textStyle()
        session?.redraw()
    }

    /// Whether a point of a display's view is over the toolbar or a drop down.
    func covers(_ point: CGPoint) -> Bool {
        guard let session else { return false }
        return session.views.contains { view in
            let local = NSPoint(x: point.x - view.area.frame.minX, y: point.y - view.area.frame.minY)
            if let popup, popup.superview === view, popup.frame.contains(local) { return true }
            return !toolbar.isHidden && toolbar.superview === view && toolbar.covers(toolbar.convert(local, from: view))
        }
    }

    // MARK: Tools

    func activate(_ tool: AnnotationTool) {
        commitText()
        closePopup()
        isDrawing = true
        toolbarFollows = false
        // A region half drawn is given up; those chosen stay.
        session?.update { $0.endInteraction() }
        editor.select(tool: tool)
        refresh()
    }

    func activateRegion(_ shape: RegionShape? = nil) {
        if let shape { session?.update { $0.setShape(shape) } }
        commitText()
        closePopup()
        editor.cancelDrawing()
        editor.select(nil as UUID?)
        isDrawing = false
        pressed = false
        session?.update { $0.move(to: ScreenSpace.mouseLocation) }
        refresh()
    }

    func toggleToolType() {
        if isDrawing { activateRegion() } else { activate(editor.options.lastTool) }
    }

    // MARK: Pointer

    private func unit(at point: CGPoint) -> CGFloat { 1 / (session?.selector.screen(at: point)?.scale ?? 1) }

    /// Returns true when the press was for a drop down or the color picker rather than the capture.
    func intercept(_ point: CGPoint) -> Bool {
        toolbarFollows = false
        if let pick = pickingColor {
            pickingColor = nil
            if let color = color(at: point) { pick(color) }
            NSCursor.arrow.set()
            return true
        }
        if popup != nil {
            closePopup()
            return true
        }
        return false
    }

    private func color(at point: CGPoint) -> ShapeColor? {
        let size = unit(at: point)
        guard case .solid(let color) = editor.renderer.eraserFill(for: .zero, start: point, unit: size) else { return nil }
        return color
    }

    func mouseDown(_ point: CGPoint, keys: EditorKeys, clicks: Int) {
        commitText()
        pressed = true
        let held = editor.handle(at: point, radius: 8 * unit(at: point)) != nil
        handle(editor.pointerDown(point, unit: unit(at: point), keys: keys, clicks: clicks))
        if held { NSCursor.closedHand.set() }
        refresh()
    }

    func mouseDragged(_ point: CGPoint, keys: EditorKeys) {
        guard pressed else { return }
        editor.pointerDragged(point, keys: keys)
    }

    func mouseUp() {
        guard pressed else { return }
        pressed = false
        handle(editor.pointerUp())
        refresh()
    }

    /// A right or middle click while drawing. Returns what the capture should do.
    func perform(_ action: RegionAction, at point: CGPoint) -> RegionSelector.Outcome {
        if editor.cancelDrawing() {
            pressed = false
            return .none
        }
        commitText()
        switch action {
        case .removeShapeCancelCapture:
            return editor.delete(at: point, unit: unit(at: point)) ? .none : .cancel
        case .swapToolType:
            toggleToolType()
            return .none
        case .nothing: return .none
        case .cancelCapture: return .cancel
        case .captureFullscreen: return session?.selector.fullscreen() ?? .none
        case .captureActiveMonitor: return session?.selector.activeMonitor() ?? .none
        case .captureSelection: return confirm()
        }
    }

    /// The regions already chosen can be taken from a drawing tool too.
    private func confirm() -> RegionSelector.Outcome {
        guard let session, session.selector.hasAnyRegion else { return .none }
        var outcome = RegionSelector.Outcome.none
        session.update { outcome = $0.confirm() }
        return outcome
    }

    func cursor(at point: CGPoint) -> NSCursor {
        if pickingColor != nil { return .crosshair }
        if editor.handle(at: point, radius: 8 * unit(at: point)) != nil { return .openHand }
        let picks = editor.shape(at: point, tolerance: 5 * unit(at: point)) { shape in
            editor.tool == .select || (editor.tool == shape.tool && editor.tool != .freehand)
        }
        if picks != nil { return .openHand }
        return editor.tool == .select ? .arrow : .crosshair
    }

    /// Follows the pointer to another display until something is done.
    func mouseMoved(_ point: CGPoint) {
        guard toolbarFollows, let view = toolbar.superview as? RegionOverlayView, !view.area.frame.contains(point) else { return }
        toolbarAnchor = defaultAnchor(at: point)
        place()
    }

    private func handle(_ request: EditorRequest?) {
        switch request {
        case nil: break
        case .editText(let id): beginText(id)
        case .chooseImage(let point, let replacing): chooseImage(at: point, replacing: replacing)
        case .chooseEmoji(let point, let replacing):
            pressed = false
            let picker = Emoji.picker(current: editor.options.lastEmoji) { [weak self] symbol in
                guard let self else { return }
                editor.insert(emoji: symbol, at: point, unit: unit(at: point), replacing: replacing)
                closePopup()
            }
            show(picker, at: point)
        }
    }

    private func chooseImage(at point: CGPoint, replacing: UUID?) {
        pressed = false
        // The overlay covers every ordinary window, so it steps aside for the file dialog.
        session?.suspend()
        let panel = NSOpenPanel()
        panel.title = "Select image"
        panel.allowedContentTypes = [.image]
        let file = panel.runModal() == .OK ? panel.url : nil
        session?.resume()
        guard let file else { return }
        guard let image = ThumbnailCache.decodeFull(path: file.path) else { return }
        editor.insert(picture: image, size: CGSize(width: image.width, height: image.height), at: point, unit: unit(at: point),
                      replacing: replacing)
    }

    // MARK: Text

    private func beginText(_ id: UUID) {
        pressed = false
        guard let shape = editor.annotations.first(where: { $0.id == id }), let view = view(at: shape.start) else { return }
        editing = id
        let box = ShapeTextView(frame: .zero)
        box.string = shape.text
        box.isRichText = false
        box.drawsBackground = false
        box.allowsUndo = true
        box.textContainerInset = .zero
        box.textContainer?.lineFragmentPadding = 0
        box.textContainer?.widthTracksTextView = false
        box.isHorizontallyResizable = false
        box.isVerticallyResizable = false
        box.delegate = self
        box.onDone = { [weak self] in self?.commitText() }
        box.setAccessibilityLabel("Text")
        textView = box
        view.addSubview(box)
        textStyle()
        view.window?.makeKey()
        view.window?.makeFirstResponder(box)
        box.selectAll(nil)
        if shape.text.isEmpty { box.setSelectedRange(NSRange(location: 0, length: 0)) }
        refresh()
    }

    func textDidChange(_ notification: Notification) {
        layoutText()
        session?.redraw()
    }

    private func textStyle() {
        guard let box = textView, let shape = editor.annotations.first(where: { $0.id == editing }) else { return }
        let font = ShapeText.font(shape.style, size: shape.style.fontSize * shape.unit) as NSFont
        let color = shape.style.textColor.isClear ? ShapeColor.secondary.nsColor : shape.style.textColor.nsColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = shape.style.alignment == .left ? .left : shape.style.alignment == .right ? .right : .center
        box.typingAttributes = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        box.textStorage?.setAttributes(box.typingAttributes, range: NSRange(location: 0, length: (box.string as NSString).length))
        box.insertionPointColor = color
        layoutText()
    }

    /// Keeps the box where the finished text will be.
    private func layoutText() {
        guard let box = textView, var shape = editor.annotations.first(where: { $0.id == editing }),
              let view = box.superview as? RegionOverlayView else { return }
        let isNew = shape.text.isEmpty
        shape.text = box.string
        let unit = shape.unit
        var frame: CGRect
        if shape.tool == .text {
            let size = ShapeGeometry.textSize(shape)
            let padding = (ShapeGeometry.textPadding + shape.style.strokeWidth) * unit
            let width = max(size.width - padding * 2, shape.style.fontSize * unit) + 2
            let origin = isNew ? shape.start : CGPoint(x: shape.frame.midX - size.width / 2, y: shape.frame.midY - size.height / 2)
            frame = CGRect(x: origin.x + padding, y: origin.y + padding, width: width, height: size.height - padding * 2 + 2)
        } else {
            let area = shape.frame.insetBy(dx: ShapeGeometry.balloonPadding * unit, dy: ShapeGeometry.balloonPadding * unit)
            let width = max(area.width, shape.style.fontSize * unit)
            let height = ShapeText.layout(box.string, font: ShapeText.font(shape.style, size: shape.style.fontSize * unit),
                                          maxWidth: width).size.height
            frame = CGRect(x: area.minX, y: shape.frame.midY - height / 2, width: width, height: height + 2)
        }
        box.textContainer?.size = NSSize(width: frame.width, height: .greatestFiniteMagnitude)
        // The frame is set upright, then the box is turned with its shape.
        box.frameRotation = 0
        box.frame = frame.offsetBy(dx: -view.area.frame.minX, dy: -view.area.frame.minY)
        if shape.rotation != 0 { box.frameCenterRotation = shape.rotation }
        box.needsDisplay = true
    }

    func commitText() {
        guard let box = textView, let id = editing else { return }
        textView = nil
        editing = nil
        let text = box.string
        let view = box.superview
        box.delegate = nil
        box.removeFromSuperview()
        view?.window?.makeFirstResponder(view)
        editor.setText(id, text)
        refresh()
    }

    // MARK: Drop downs

    func show(_ new: PopupView, below anchor: NSView) {
        closePopup()
        tooltip(nil, for: nil)
        guard let view = toolbar.superview else { return }
        let rect = anchor.convert(anchor.bounds, to: view)
        place(new, in: view, x: rect.midX - new.frame.width / 2, y: toolbar.frame.maxY + 4,
              above: toolbar.frame.minY - 4)
    }

    private func show(_ new: PopupView, at point: CGPoint) {
        closePopup()
        guard let view = view(at: point) else { return }
        let local = NSPoint(x: point.x - view.area.frame.minX, y: point.y - view.area.frame.minY)
        place(new, in: view, x: local.x + 8, y: local.y + 8, above: local.y - 8)
    }

    private func place(_ new: PopupView, in view: NSView, x: CGFloat, y: CGFloat, above: CGFloat) {
        var origin = NSPoint(x: x, y: y)
        if origin.y + new.frame.height > view.bounds.height, above - new.frame.height >= 0 { origin.y = above - new.frame.height }
        origin.x = min(max(origin.x, 4), max(4, view.bounds.width - new.frame.width - 4))
        origin.y = min(max(origin.y, 4), max(4, view.bounds.height - new.frame.height - 4))
        new.setFrameOrigin(origin)
        view.addSubview(new)
        popup = new
    }

    func closePopup() {
        guard let old = popup else { return }
        popup = nil
        (old as? ColorPickerView)?.keep()
        // A color code being typed gives up the keyboard first.
        if let window = old.window, let view = old.superview { window.makeFirstResponder(textView ?? view) }
        old.removeFromSuperview()
    }

    func showColors(_ color: ShapeColor, below anchor: NSView, change: @escaping (ShapeColor) -> Void) {
        if popup is ColorPickerView { return closePopup() }
        let picker = ColorPickerView(color, onChange: change)
        picker.eyedropper.action = { [weak self] in
            self?.closePopup()
            self?.pickingColor = change
        }
        show(picker, below: anchor)
    }

    func showShadow(below anchor: NSView) {
        let options = ShadowOptionsView(editor: editor) { [weak self, weak anchor] in
            guard let self, let anchor else { return }
            closePopup()
            showColors(editor.style.shadowColor, below: anchor) { [weak self] color in
                self?.editor.change { $0.shadowColor = color }
            }
        }
        show(options, below: anchor)
    }

    func tooltip(_ text: String?, for anchor: NSView?) {
        guard let text, let anchor, popup == nil, let view = toolbar.superview, anchor.window != nil else {
            tooltipView.removeFromSuperview()
            return
        }
        let rect = anchor.convert(anchor.bounds, to: view)
        let width = Text.width(text, Theme.font(12)) + 18
        tooltipView.text = text
        var origin = NSPoint(x: min(max(rect.midX - width / 2, 4), view.bounds.width - width - 4), y: toolbar.frame.maxY + 4)
        if origin.y + 26 > view.bounds.height { origin.y = toolbar.frame.minY - 30 }
        tooltipView.frame = NSRect(origin: origin, size: NSSize(width: width, height: 26))
        view.addSubview(tooltipView)
        tooltipView.needsDisplay = true
    }

    // MARK: Clipboard

    /// Copying a shape empties the system clipboard, so that pasting brings the shape back unless
    /// something else has been copied since.
    private func copyShape(cut: Bool) {
        if cut ? editor.cut() : editor.copy() { pasteboard.clearContents() }
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "bmp", "gif", "webp", "ico"]

    /// A picture or picture file on the clipboard is inserted; otherwise the copied shape is.
    private func paste() {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let bitmap = pasteboard.availableType(from: [.png, .tiff]).flatMap { pasteboard.data(forType: $0) }
        if files.isEmpty && bitmap == nil {
            editor.paste()
            return
        }
        var image = files.filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
            .lazy.compactMap { ThumbnailCache.decodeFull(path: $0.path) }.first
        if image == nil, let bitmap { image = NSBitmapImageRep(data: bitmap)?.cgImage }
        guard let image, let view = view(at: session?.selector.cursor ?? ScreenSpace.mouseLocation) else { return }
        let center = CGPoint(x: view.area.frame.midX, y: view.area.frame.midY)
        editor.insert(picture: image, size: CGSize(width: image.width, height: image.height), at: center, unit: unit(at: center))
    }

    // MARK: Keys

    /// Picks the toolbar item whose shortcut was pressed. Items off the toolbar keep theirs.
    private func pickItem(_ event: NSEvent) -> Bool {
        guard let pressed = ToolbarShortcut(event: event),
              let item = toolbar.items.first(where: { $0.matches(pressed) }) else { return false }
        toolbarFollows = false
        switch item.kind {
        case .region(let shape): activateRegion(shape)
        case .tool(let tool): activate(tool)
        }
        return true
    }

    /// Keys with Command or Control, which would otherwise go to the app's menus.
    func shortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .shift, .option])
        guard flags.contains(.command) || flags.contains(.control) else { return false }
        // The toolbar's own shortcuts come before the fixed ones.
        if pickItem(event) { return true }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "z" where flags.contains(.shift): editor.redo()
        case "z": editor.undo()
        case "y": editor.redo()
        case "d": editor.duplicate()
        case "x": copyShape(cut: true)
        case "c": copyShape(cut: false)
        case "v": paste()
        // ShareX's Control+H hides the toolbar. Command+H stays the Mac's own.
        case "h" where flags.contains(.control): toggleToolbar()
        default: return false
        }
        return true
    }

    /// Returns false for keys the region tool handles as before.
    func keyDown(_ event: NSEvent) -> Bool {
        if shortcut(event) { return true }
        if !event.modifierFlags.intersection([.command, .control]).isEmpty { return false }
        toolbarFollows = false
        if event.keyCode == 53 {
            if popup != nil { closePopup() }
            else if pickingColor != nil { pickingColor = nil }
            else if !isDrawing { return false }
            else if !editor.cancel() { session?.resolve(.cancel) }
            pressed = false
            return true
        }
        if pickItem(event) { return true }
        if event.modifierFlags.contains(.option) { return false }
        guard isDrawing else { return false }
        switch event.keyCode {
        case 36, 76: session?.resolve(confirm())
        case 51, 117: editor.deleteSelected()
        case 123, 124, 125, 126:
            guard let shape = editor.selected else { return false }
            let distance = (event.modifierFlags.contains(.shift) ? 10 : 1) * shape.unit
            editor.nudge(dx: event.keyCode == 123 ? -distance : event.keyCode == 124 ? distance : 0,
                         dy: event.keyCode == 126 ? -distance : event.keyCode == 125 ? distance : 0)
        case 115: editor.arrange(toFront: true)
        case 119: editor.arrange(toFront: false)
        default: return false
        }
        return true
    }

    // MARK: Drawing

    /// The shapes, drawn on a display's view under the dimming.
    func drawShapes(in view: RegionOverlayView, context: CGContext) {
        var shapes = editor.visible
        if let editing, let i = shapes.firstIndex(where: { $0.id == editing }) {
            // The text box shows the text while it is typed.
            shapes[i].text = ""
        }
        context.saveGState()
        context.translateBy(x: -view.area.frame.minX, y: -view.area.frame.minY)
        editor.renderer.draw(shapes, in: context)
        context.restoreGState()
    }

    /// The selection's handles, the Clone area and the outline of the text box.
    func drawControls(in view: RegionOverlayView) {
        func local(_ rect: CGRect) -> NSRect { rect.offsetBy(dx: -view.area.frame.minX, dy: -view.area.frame.minY) }
        func dashed(_ rect: NSRect, _ color: NSColor, turned: CGFloat = 0) {
            let path = NSBezierPath(rect: rect)
            if turned != 0 {
                let turn = NSAffineTransform()
                turn.translateX(by: rect.midX, yBy: rect.midY)
                turn.rotate(byDegrees: turned)
                turn.translateX(by: -rect.midX, yBy: -rect.midY)
                path.transform(using: turn as AffineTransform)
            }
            NSColor(white: 0, alpha: 0.7).setStroke()
            path.stroke()
            path.setLineDash([4, 4], count: 2, phase: 0)
            color.setStroke()
            path.stroke()
        }
        if let area = editor.cloneArea {
            NSColor(white: 1, alpha: 40 / 255).setFill()
            local(area).fill(using: .sourceOver)
            dashed(local(area), .white)
        }
        if let box = textView, box.superview === view, let shape = editor.annotations.first(where: { $0.id == editing }) {
            // The box's frame before it was turned.
            let turn = shape.rotation
            let size = box.bounds.size
            let origin = box.convert(NSPoint(x: size.width / 2, y: size.height / 2), to: view)
            let upright = NSRect(x: origin.x - size.width / 2, y: origin.y - size.height / 2, width: size.width, height: size.height)
            dashed(upright.insetBy(dx: -4, dy: -4), Theme.current.accent, turned: turn)
        }
        guard editing == nil, let selected = editor.selected else { return }
        if selected.tool == .spotlight || selected.tool.isEffect {
            dashed(local(selected.frame), .white, turned: ShapeGeometry.canRotate(selected.tool) ? selected.rotation : 0)
        }
        func viewPoint(_ point: CGPoint) -> NSPoint { local(CGRect(origin: point, size: .zero)).origin }
        let handles = ShapeGeometry.handles(selected)
        if let turning = handles.first(where: { $0.handle == .rotate }) {
            // A dashed line leads from the middle of the top side to the turning handle.
            let line = NSBezierPath()
            line.move(to: viewPoint(ShapeGeometry.world(selected, CGPoint(x: selected.frame.midX, y: selected.frame.minY))))
            line.line(to: viewPoint(turning.point))
            line.setLineDash([3, 3], count: 2, phase: 0)
            NSColor.black.setStroke()
            line.stroke()
            line.setLineDash([3, 3], count: 2, phase: 3)
            NSColor.white.setStroke()
            line.stroke()
        }
        for item in handles { ResizeNode.draw(at: viewPoint(item.point)) }
        if selected.tool == .freehand { dashed(local(ShapeGeometry.bounds(selected).insetBy(dx: -3, dy: -3)), Theme.current.accent) }
    }

    /// Takes the toolbar and tooltip off the capture.
    func dismiss() {
        closePopup()
        tooltipView.removeFromSuperview()
        toolbar.removeFromSuperview()
    }

    /// The finished shapes, with any text still being typed.
    func finish() -> [Annotation] {
        commitText()
        closePopup()
        editor.cancelDrawing()
        return editor.annotations
    }
}
