// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's AnnotationToolbar as region capture shows it: the tools in a row and, under it, the
// settings of the tool in use.

import AppKit
import SnipshotCore

/// Draws the spacers' lines above the glass; clicks pass through it.
private final class SeparatorView: FlippedView {
    var paint: ((NSRect) -> Void)?
    override func draw(_ dirtyRect: NSRect) { paint?(bounds) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The dots the toolbar is dragged by; a double click puts it back.
private final class DragHandle: FlippedView {
    var onDrag: ((CGSize?) -> Void)?
    var onReset: (() -> Void)?
    private var from = NSPoint.zero

    override func draw(_ dirtyRect: NSRect) {
        Theme.current.text.withAlphaComponent(0.6).setFill()
        for row in 0..<4 {
            for column in 0..<2 {
                NSRect(x: bounds.midX - 3 + CGFloat(column) * 4, y: bounds.midY - 7 + CGFloat(row) * 4, width: 2, height: 2).fill()
            }
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { return onReset?() ?? () }
        from = NSEvent.mouseLocation
        onDrag?(nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        onDrag?(CGSize(width: now.x - from.x, height: from.y - now.y))
    }
}

/// A slider with its value written before it.
final class ToolbarSlider: FlippedView {
    let slider: VolumeSlider
    private let get: () -> Double
    private let range: () -> ClosedRange<Double>

    init(name: String, height: CGFloat, range: @escaping () -> ClosedRange<Double>, get: @escaping () -> Double,
         set: @escaping (Double) -> Void) {
        self.get = get
        self.range = range
        slider = VolumeSlider(value: get(), range: range(), step: 1, name: name)
        super.init(frame: NSRect(x: 0, y: 0, width: 156, height: height))
        slider.frame = NSRect(x: 32, y: ((height - 24) / 2).rounded(), width: 120, height: 24)
        slider.onChange = { [unowned self] value in
            set(value)
            needsDisplay = true
        }
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update() {
        slider.show(get(), range: range())
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Text.draw(String(Int(slider.value.rounded())), in: NSRect(x: 0, y: 0, width: 28, height: bounds.height), alignment: .right)
    }
}

final class AnnotationToolbarView: FlippedView {
    /// ShareX's two densities: the usual one, and the compact one of earlier region capture.
    private struct Metrics {
        let button: CGFloat, spacing: CGFloat, edge: CGFloat, icon: CGFloat, indicator: CGFloat, radius: CGFloat
        /// Room beside the line of a spacer, and above and below it.
        let lineMargin: CGFloat, lineInset: CGFloat

        static let normal = Metrics(button: 40, spacing: 4, edge: 5, icon: 18, indicator: 24, radius: 9, lineMargin: 0, lineInset: 8)
        static let compact = Metrics(button: 28, spacing: 1, edge: 3, icon: 16, indicator: 16, radius: 6, lineMargin: 2, lineInset: 5)
    }

    private unowned let annotator: Annotator
    private var metrics = Metrics.normal
    private let handle = DragHandle(frame: .zero)
    private(set) var items: [ToolbarItem] = []
    private(set) var toolButtons: [AnnotationTool: RecorderButton] = [:]
    private(set) var regionButtons: [RegionShape: RecorderButton] = [:]
    /// The settings now shown, by name.
    private(set) var options: [String: RecorderButton] = [:]
    private(set) var sliders: [String: ToolbarSlider] = [:]
    /// The buttons of each row with their places along it.
    private var mainViews: [(view: NSView, x: CGFloat)] = []
    private var optionViews: [(view: NSView, x: CGFloat)] = []
    private var signature = ""
    private(set) var mainRow = NSRect.zero
    private(set) var optionsRow = NSRect.zero
    private var mainWidth: CGFloat = 0
    private var optionsWidth: CGFloat = 0
    /// The lines of the spacers, measured along the main row.
    private var lines: [CGFloat] = []
    /// How much the whole toolbar is enlarged for a custom button size.
    private(set) var scale: CGFloat = 1
    private var mainGlass: NSView?
    private var optionsGlass: NSView?
    private let separators = SeparatorView()
    private var scrolled: CGFloat = 0

    init(annotator: Annotator) {
        self.annotator = annotator
        super.init(frame: .zero)
        handle.setAccessibilityLabel("Move toolbar")
        handle.onDrag = { [unowned self] offset in annotator.dragToolbar(offset) }
        handle.onReset = { [unowned self] in annotator.resetToolbar() }
        configure()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var editor: AnnotationEditor { annotator.editor }

    var buttonSize: CGFloat { metrics.button }

    /// Builds the toolbar again after its settings change.
    func configure() {
        let region = annotator.region
        metrics = region.compactToolbar ? .compact : .normal
        let sizes = RegionOptions.toolbarButtonSizes
        scale = region.useCustomToolbarButtonSize
            ? CGFloat(min(max(region.toolbarButtonSize, sizes.lowerBound), sizes.upperBound)) / metrics.button : 1
        items = ToolbarItem.items(region.toolbarItems)
        // No settings match this, so the next refresh lays both rows out again.
        signature = "?"
        build()
        refresh()
    }

    // MARK: Main row

    private func make(_ name: String, tooltip: String) -> RecorderButton {
        let button = RecorderButton()
        button.setAccessibilityLabel(name)
        button.onHover = { [weak annotator] button, inside in annotator?.tooltip(inside ? tooltip : nil, for: button) }
        button.leftRadius = metrics.radius
        button.rightRadius = metrics.radius
        return button
    }

    /// The look of a button that is off or on.
    private func look(_ on: Bool) -> RecorderButton.Style { on ? .active : .plain }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        // The glass of the two rows lies under everything, and the spacers' lines on it.
        let radius: CGFloat = metrics.button == Metrics.compact.button ? 10 : 15
        mainGlass = Glass.pane(radius: radius)
        optionsGlass = Glass.pane(radius: radius)
        separators.paint = { [unowned self] _ in paintSeparators() }
        [mainGlass!, optionsGlass!, separators].forEach(addSubview)
        mainViews = []
        optionViews = []
        toolButtons = [:]
        regionButtons = [:]
        options = [:]
        sliders = [:]
        lines = []
        optionsWidth = 0
        let m = metrics

        var x = m.edge
        handle.frame = NSRect(x: x, y: m.edge, width: 14, height: m.button)
        addSubview(handle)
        mainViews.append((handle, x))
        x += 14 + m.spacing

        for item in items where item.isVisible {
            if item.beginGroup {
                // The spacer's width is shared between the two sides of its line.
                x += CGFloat(item.spacerWidth / 2) + m.lineMargin
                if item.showSpacerLine { lines.append(x) }
                x += 1 + m.lineMargin + CGFloat(item.spacerWidth - item.spacerWidth / 2) + m.spacing
            }
            let button = make(item.name, tooltip: item.tooltip)
            button.frame = NSRect(x: x, y: m.edge, width: m.button, height: m.button)
            button.icon = { "image-editor.\(item.icon)" }
            button.iconSize = m.icon
            switch item.kind {
            case .region(let shape):
                button.style = { [unowned self] in look(!annotator.isDrawing && annotator.regionShape == shape) }
                button.action = { [unowned self] in annotator.activateRegion(shape) }
                regionButtons[shape] = button
            case .tool(let tool):
                button.style = { [unowned self] in look(annotator.isDrawing && editor.tool == tool) }
                button.action = { [unowned self] in annotator.activate(tool) }
                toolButtons[tool] = button
            }
            addSubview(button)
            mainViews.append((button, x))
            x += m.button + m.spacing
        }
        mainWidth = x - m.spacing + m.edge
    }

    // MARK: Settings row

    /// Which settings ShareX shows for a tool.
    static func settings(for tool: AnnotationTool, drawing: AnnotationTool) -> [String] {
        func on(_ tools: AnnotationTool...) -> Bool { tools.contains(tool) }
        var names: [String] = []
        func add(_ name: String, _ shown: Bool) { if shown { names.append(name) } }
        add("Effect strength", on(.blur, .pixelate, .magnify, .spotlight))
        add("Border color", on(.rectangle, .ellipse, .line, .arrow, .freehand, .speechBalloon, .text, .step, .magnify))
        add("Fill color", on(.rectangle, .ellipse, .speechBalloon, .step, .highlight))
        add("Text color", on(.text, .speechBalloon, .step))
        add("Thickness", on(.rectangle, .ellipse, .line, .arrow, .freehand, .speechBalloon, .step, .text, .magnify))
        add("Border style", on(.rectangle, .ellipse, .line, .freehand, .magnify))
        add("Corner radius", on(.rectangle, .speechBalloon))
        add("Font family", on(.text, .speechBalloon))
        add("Horizontal alignment", on(.text, .speechBalloon))
        add("Arrow style", on(.arrow))
        add("Cursor type", on(.cursor))
        add("Font size", on(.text, .step, .speechBalloon))
        add("Toggle bold", on(.text, .speechBalloon, .step))
        add("Toggle italic", on(.text, .speechBalloon))
        // These belong to the Step tool itself, not to a step picked with Select.
        add("Step type", drawing == .step)
        add("Starting number", drawing == .step)
        add("Blur amount", on(.spotlight))
        add("Toggle ellipse shape", on(.magnify, .spotlight))
        add("Rounded corners", on(.arrow))
        add("Freehand arrow", on(.freehand))
        add("Toggle tail", on(.speechBalloon, .step))
        add("Auto size to text", on(.speechBalloon))
        add("Toggle shadow", on(.rectangle, .ellipse, .line, .arrow, .freehand, .text, .speechBalloon, .step))
        return names
    }

    func refresh() {
        let tool = editor.optionTool
        let names = annotator.isDrawing ? Self.settings(for: tool, drawing: editor.tool) : []
        let new = names.isEmpty ? "" : "\(tool.rawValue) \(names.joined(separator: ","))"
        if new != signature {
            signature = new
            rebuildOptions(tool, names)
        }
        sliders.values.forEach { $0.update() }
        toolButtons.values.forEach { $0.needsDisplay = true }
        regionButtons.values.forEach { $0.needsDisplay = true }
        options.values.forEach { $0.needsDisplay = true }
        needsDisplay = true
    }

    private static func chevron(in bounds: NSRect, _ color: NSColor) {
        Icon.draw("chevron-down", in: NSRect(x: bounds.maxX - 14, y: bounds.midY - 5, width: 10, height: 10),
                  color: color)
    }

    private func rebuildOptions(_ tool: AnnotationTool, _ names: [String]) {
        optionViews.forEach { $0.view.removeFromSuperview() }
        optionViews = []
        options = [:]
        sliders = [:]
        guard !names.isEmpty else {
            optionsWidth = 0
            return resize()
        }
        var views: [NSView] = []
        let m = metrics, height = m.button
        // Compact drop downs have four pixels at each side, and no least width.
        let narrower: CGFloat = m.button == Metrics.compact.button ? 8 : 0
        let indicator = RecorderButton()
        indicator.frame.size = NSSize(width: height, height: height)
        indicator.style = { .close }
        indicator.artwork = { bounds, _ in
            let inset = (bounds.width - m.indicator) / 2
            Icon.draw("image-editor.\(tool.icon)", in: bounds.insetBy(dx: inset, dy: inset), color: Theme.current.text)
        }
        indicator.setAccessibilityLabel(tool.title)
        views.append(indicator)

        let style = { [unowned self] in editor.style }

        func dropdown(_ name: String, width: CGFloat, art: @escaping (NSRect, NSColor) -> Void, open: @escaping (RecorderButton) -> Void) {
            let button = make(name, tooltip: name)
            button.frame.size = NSSize(width: width - narrower, height: height)
            button.style = { .plain }
            button.leftRadius = m.radius
            button.rightRadius = m.radius
            button.artwork = { bounds, color in
                art(NSRect(x: 0, y: 0, width: bounds.width - 14, height: bounds.height), color)
                Self.chevron(in: bounds, color)
            }
            button.action = { [unowned button] in open(button) }
            options[name] = button
            views.append(button)
        }
        func toggle(_ name: String, icon: String, _ path: WritableKeyPath<ShapeStyle, Bool>) {
            let button = make(name, tooltip: name)
            button.frame.size = NSSize(width: height, height: height)
            button.icon = { icon }
            button.iconSize = m.icon
            button.style = { [unowned self] in look(style()[keyPath: path]) }
            button.action = { [unowned self] in editor.change { $0[keyPath: path].toggle() } }
            options[name] = button
            views.append(button)
        }
        func color(_ name: String, _ path: WritableKeyPath<ShapeStyle, ShapeColor>, hole: Bool = false, letter: Bool = false) {
            dropdown(name, width: 52, art: { bounds, _ in
                let swatch = NSRect(x: bounds.midX - 12, y: bounds.midY - 12, width: 24, height: 24)
                Swatch.draw(style()[keyPath: path], in: swatch, hole: hole)
                if letter {
                    let value = style()[keyPath: path]
                    let light = 0.299 * value.red + 0.587 * value.green + 0.114 * value.blue > 0.5
                    Text.draw("A", in: swatch, font: Theme.font(14, .bold), color: light ? .black : .white, alignment: .center)
                }
            }, open: { [unowned self] button in
                annotator.showColors(style()[keyPath: path], below: button) { [unowned self] chosen in
                    editor.change { $0[keyPath: path] = chosen }
                }
            })
        }
        func text(_ name: String, width: CGFloat, value: @escaping () -> String, open: @escaping (RecorderButton) -> Void) {
            dropdown(name, width: width, art: { bounds, color in
                Text.draw(value(), in: bounds.insetBy(dx: 8, dy: 0), color: color)
            }, open: open)
        }
        /// A grid or list of values, each drawn by `art`.
        func choose<Value: Equatable>(_ values: [Value], columns: Int, size: NSSize, button: RecorderButton,
                                      current: @escaping () -> Value, art: @escaping (Value, NSRect, NSColor) -> Void,
                                      label: @escaping (Value) -> String, pick: @escaping (Value) -> Void) {
            annotator.show(ChoiceGrid(values.map { value in
                ChoiceGrid.Item(label: label(value), selected: current() == value, art: { art(value, $0, $1) }, action: { [unowned self] in
                    pick(value)
                    annotator.closePopup()
                })
            }, columns: columns, size: size), below: button)
        }

        for name in names {
            switch name {
            case "Effect strength", "Blur amount":
                let blur = name == "Blur amount"
                if blur {
                    let mark = RecorderButton()
                    mark.frame.size = NSSize(width: 24, height: height)
                    mark.style = { .close }
                    mark.artwork = { bounds, color in
                        Icon.draw("image-editor.blur", in: NSRect(x: 3, y: bounds.midY - 9, width: 18, height: 18), color: color)
                    }
                    views.append(mark)
                }
                let path: WritableKeyPath<ShapeStyle, Double> = blur ? \.spotlightBlur : \.strength
                let slider = ToolbarSlider(name: name, height: height, range: { [unowned self] in
                    blur ? 0...200 : editor.optionTool.strengthRange
                }, get: { style()[keyPath: path] }, set: { [unowned self] value in editor.change { $0[keyPath: path] = value } })
                sliders[name] = slider
                views.append(slider)
            case "Border color": color(name, \.strokeColor, hole: true)
            case "Fill color": color(name, \.fillColor)
            case "Text color": color(name, \.textColor, letter: true)
            case "Thickness":
                dropdown(name, width: 52, art: { bounds, color in
                    let size = min(max(CGFloat(style().strokeWidth), 2), 20)
                    color.setFill()
                    NSBezierPath(ovalIn: NSRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size)).fill()
                }, open: { button in
                    choose(stride(from: 2.0, through: 20, by: 2).map { $0 }, columns: 5, size: NSSize(width: 32, height: 32),
                           button: button, current: { style().strokeWidth }, art: { value, bounds, color in
                        color.setFill()
                        NSBezierPath(ovalIn: bounds.insetBy(dx: (bounds.width - value) / 2, dy: (bounds.height - value) / 2)).fill()
                    }, label: { "\(Int($0))" }, pick: { [unowned self] value in editor.change { $0.strokeWidth = value } })
                })
            case "Border style":
                dropdown(name, width: 56, art: { bounds, color in Preview.line(style().borderStyle, in: bounds, color) }, open: { button in
                    choose(ShapeBorderStyle.allCases, columns: 1, size: NSSize(width: 110, height: 28), button: button,
                           current: { style().borderStyle }, art: { Preview.line($0, in: $1, $2) }, label: \.title,
                           pick: { [unowned self] value in editor.change { $0.borderStyle = value } })
                })
            case "Corner radius":
                dropdown(name, width: 52, art: { bounds, color in Preview.corner(style().cornerRadius, in: bounds, color) }, open: { button in
                    choose([0.0, 2, 4, 6, 8, 10, 15, 20, 25, 30], columns: 5, size: NSSize(width: 36, height: 32), button: button,
                           current: { style().cornerRadius }, art: { Preview.corner($0, in: $1, $2) }, label: { "\(Int($0))" },
                           pick: { [unowned self] value in editor.change { $0.cornerRadius = value } })
                })
            case "Font family":
                text(name, width: 150, value: { style().fontFamily.isEmpty ? "System font" : style().fontFamily }) { button in
                    choose([""] + NSFontManager.shared.availableFontFamilies, columns: 1, size: NSSize(width: 240, height: 26),
                           button: button, current: { style().fontFamily }, art: { value, bounds, color in
                        Text.draw(value.isEmpty ? "System font" : value, in: bounds.insetBy(dx: 8, dy: 0), color: color)
                    }, label: { $0.isEmpty ? "System font" : $0 },
                           pick: { [unowned self] value in editor.change { $0.fontFamily = value } })
                }
            case "Horizontal alignment":
                dropdown(name, width: 52, art: { bounds, color in
                    Icon.draw("align-\(style().alignment.rawValue)", in: NSRect(x: bounds.midX - 9, y: bounds.midY - 9, width: 18, height: 18),
                              color: color)
                }, open: { button in
                    choose(TextAlignmentChoice.allCases, columns: 3, size: NSSize(width: 36, height: 32), button: button,
                           current: { style().alignment }, art: { value, bounds, color in
                        Icon.draw("align-\(value.rawValue)", in: bounds.insetBy(dx: 9, dy: 7), color: color)
                    }, label: \.title, pick: { [unowned self] value in editor.change { $0.alignment = value } })
                })
            case "Arrow style":
                dropdown(name, width: 66, art: { bounds, color in Preview.arrow(style().arrowStyle, in: bounds, color) }, open: { button in
                    choose(ArrowStyle.allCases, columns: 1, size: NSSize(width: 110, height: 32), button: button,
                           current: { style().arrowStyle }, art: { Preview.arrow($0, in: $1, $2) }, label: \.title,
                           pick: { [unowned self] value in editor.change { $0.arrowStyle = value } })
                })
            case "Cursor type":
                dropdown(name, width: 52, art: { bounds, _ in Preview.pointer(style().pointer, in: bounds) }, open: { button in
                    choose(PointerShape.allCases, columns: 5, size: NSSize(width: 40, height: 40), button: button,
                           current: { style().pointer }, art: { value, bounds, _ in Preview.pointer(value, in: bounds) }, label: \.title,
                           pick: { [unowned self] value in editor.change { $0.pointer = value } })
                })
            case "Font size":
                text(name, width: 60, value: { "\(Int(style().fontSize))" }) { button in
                    choose([10.0, 13, 16, 20, 24, 30, 48, 72, 96, 144, 216, 288], columns: 3, size: NSSize(width: 50, height: 28),
                           button: button, current: { style().fontSize }, art: { value, bounds, color in
                        Text.draw("\(Int(value))", in: bounds, color: color, alignment: .center)
                    }, label: { "\(Int($0))" }, pick: { [unowned self] value in editor.change { $0.fontSize = value } })
                }
            case "Toggle bold": toggle(name, icon: "bold", \.bold)
            case "Toggle italic": toggle(name, icon: "italic", \.italic)
            case "Step type":
                text(name, width: 104, value: { style().stepType.title }) { button in
                    choose(StepType.allCases, columns: 1, size: NSSize(width: 120, height: 28), button: button,
                           current: { style().stepType }, art: { value, bounds, color in
                        Text.draw(value.title, in: bounds.insetBy(dx: 8, dy: 0), color: color)
                    }, label: \.title, pick: { [unowned self] value in editor.change { $0.stepType = value } })
                }
            case "Starting number":
                text(name, width: 52, value: { [unowned self] in "\(editor.firstNumber)" }) { button in
                    choose(Array(1...10), columns: 5, size: NSSize(width: 36, height: 28), button: button,
                           current: { [unowned self] in editor.firstNumber }, art: { value, bounds, color in
                        Text.draw("\(value)", in: bounds, color: color, alignment: .center)
                    }, label: { "\($0)" }, pick: { [unowned self] value in editor.setFirstNumber(value) })
                }
            case "Toggle ellipse shape": toggle(name, icon: "image-editor.ellipse", \.ellipse)
            case "Rounded corners": toggle(name, icon: "image-effect.rounded-corner", \.roundedCorners)
            case "Freehand arrow": toggle(name, icon: "image-editor.arrow", \.freehandArrow)
            case "Toggle tail": toggle(name, icon: "message-check", \.tail)
            case "Auto size to text": toggle(name, icon: "shrink", \.autoSize)
            case "Toggle shadow":
                toggle(name, icon: "theme", \.shadow)
                let button = options[name]!
                button.onHover = { [weak annotator] button, inside in
                    annotator?.tooltip(inside ? "Toggle shadow (right click: shadow options)" : nil, for: button)
                }
                button.secondaryAction = { [unowned self, unowned button] in annotator.showShadow(below: button) }
            default: break
            }
        }

        var x = m.edge
        for view in views {
            addSubview(view)
            optionViews.append((view, x))
            x += view.frame.width + m.spacing
        }
        optionsWidth = x - m.spacing + m.edge
        resize()
    }

    /// Centres the two rows on each other and sizes the toolbar around them.
    private func resize() {
        let m = metrics
        let width = max(mainWidth, optionsWidth)
        mainRow = NSRect(x: ((width - mainWidth) / 2).rounded(), y: 0, width: mainWidth, height: m.button + m.edge * 2)
        // The settings float on glass of their own, a little below.
        optionsRow = optionsWidth == 0 ? .zero
            : NSRect(x: ((width - optionsWidth) / 2).rounded(), y: mainRow.maxY + 6, width: optionsWidth, height: m.button + m.edge * 2)
        for item in mainViews { item.view.setFrameOrigin(NSPoint(x: mainRow.minX + item.x, y: m.edge)) }
        for item in optionViews { item.view.setFrameOrigin(NSPoint(x: optionsRow.minX + item.x, y: optionsRow.minY + m.edge)) }
        mainGlass?.frame = mainRow
        optionsGlass?.frame = optionsRow
        optionsGlass?.isHidden = optionsRow == .zero
        let size = NSSize(width: width, height: optionsRow == .zero ? mainRow.maxY : optionsRow.maxY)
        setFrameSize(NSSize(width: size.width * scale, height: size.height * scale))
        setBoundsSize(size)
        separators.frame = NSRect(origin: .zero, size: size)
        separators.needsDisplay = true
        needsDisplay = true
    }

    /// Control and the wheel over the toolbar make it bigger or smaller.
    override func scrollWheel(with event: NSEvent) {
        guard !event.modifierFlags.intersection([.control, .command]).isEmpty else { return }
        scrolled += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 20
        guard abs(scrolled) >= 20 || (!event.hasPreciseScrollingDeltas && scrolled != 0) else { return }
        let up = scrolled > 0
        scrolled = 0
        annotator.resizeToolbar(up: up)
    }

    private func paintSeparators() {
        Theme.current.text.withAlphaComponent(0.18).setFill()
        for x in lines {
            NSRect(x: mainRow.minX + x, y: metrics.edge + metrics.lineInset, width: 1,
                   height: metrics.button - metrics.lineInset * 2).fill()
        }
    }

    /// Clicks beside the rows go to the capture underneath.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard mainRow.contains(local) || optionsRow.contains(local) else { return nil }
        return super.hitTest(point)
    }

    func covers(_ point: NSPoint) -> Bool { mainRow.contains(point) || optionsRow.contains(point) }

    override func resetCursorRects() {
        addCursorRect(mainRow, cursor: .arrow)
        addCursorRect(optionsRow, cursor: .arrow)
    }

    override func mouseDown(with event: NSEvent) { annotator.closePopup() }
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
}
