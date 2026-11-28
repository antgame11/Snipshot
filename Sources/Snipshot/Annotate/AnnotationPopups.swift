// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The drop downs of the annotation toolbar: lists of values, the color picker, shadow options and
// emoji. They are views inside the capture, which no ordinary window can appear above.

import AppKit
import SnipshotCore

extension ShapeColor {
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

enum Swatch {
    /// A color over a checker pattern; a hole through the middle marks a border color.
    static func draw(_ color: ShapeColor, in rect: NSRect, hole: Bool = false) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).addClip()
        func checker(_ area: NSRect) {
            NSColor.white.setFill()
            area.fill()
            NSColor(white: 0.75, alpha: 1).setFill()
            let cell: CGFloat = 6
            for row in 0..<Int(ceil(area.height / cell)) {
                for column in 0..<Int(ceil(area.width / cell)) where (row + column) % 2 == 0 {
                    NSRect(x: area.minX + CGFloat(column) * cell, y: area.minY + CGFloat(row) * cell, width: cell, height: cell)
                        .intersection(area).fill()
                }
            }
        }
        checker(rect)
        color.nsColor.setFill()
        rect.fill(using: .sourceOver)
        if hole {
            let middle = rect.insetBy(dx: rect.width * 0.21, dy: rect.height * 0.21)
            NSBezierPath(roundedRect: middle, xRadius: 2, yRadius: 2).addClip()
            checker(middle)
        }
        NSGraphicsContext.restoreGraphicsState()
        Theme.current.separator.setStroke()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
    }
}

/// Small pictures of line styles, corners, arrows and pointers.
enum Preview {
    static func line(_ style: ShapeBorderStyle, in bounds: NSRect, _ color: NSColor) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: bounds.minX + 8, y: bounds.midY))
        path.line(to: NSPoint(x: bounds.maxX - 6, y: bounds.midY))
        path.lineWidth = 3
        let pattern = style.pattern.map { $0 * 3 }
        if !pattern.isEmpty { path.setLineDash(pattern, count: pattern.count, phase: 0) }
        color.setStroke()
        path.stroke()
    }

    static func corner(_ radius: Double, in bounds: NSRect, _ color: NSColor) {
        let box = NSRect(x: bounds.midX - 9, y: bounds.midY - 9, width: 18, height: 18)
        let round = min(CGFloat(radius) / 2, 9)
        let path = NSBezierPath(roundedRect: box, xRadius: round, yRadius: round)
        path.lineWidth = 2
        color.setStroke()
        path.stroke()
    }

    static func arrow(_ style: ArrowStyle, in bounds: NSRect, _ color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var shape = ShapeStyle()
        shape.arrowStyle = style
        shape.strokeWidth = style == .modern ? 3 : 2
        shape.strokeColor = ShapeColor(red: Double(color.usingColorSpace(.sRGB)?.redComponent ?? 1),
                                       green: Double(color.usingColorSpace(.sRGB)?.greenComponent ?? 1),
                                       blue: Double(color.usingColorSpace(.sRGB)?.blueComponent ?? 1))
        let annotation = Annotation(tool: .arrow, start: CGPoint(x: bounds.minX + 10, y: bounds.midY),
                                    end: CGPoint(x: bounds.maxX - 6, y: bounds.midY), style: shape)
        ShapeRenderer(backdrop: nil).draw(annotation, in: context)
    }

    static func pointer(_ shape: PointerShape, in bounds: NSRect) {
        let image = Pointers.cursor(shape).image
        let scale = min(1, min((bounds.width - 10) / image.size.width, (bounds.height - 10) / image.size.height))
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// The Mac's pointers, for the Cursor tool.
enum Pointers {
    static func cursor(_ shape: PointerShape) -> NSCursor {
        switch shape {
        case .arrow: return .arrow
        case .pointingHand: return .pointingHand
        case .iBeam: return .iBeam
        case .crosshair: return .crosshair
        case .openHand: return .openHand
        case .closedHand: return .closedHand
        case .resizeLeftRight: return .resizeLeftRight
        case .resizeUpDown: return .resizeUpDown
        case .notAllowed: return .operationNotAllowed
        case .contextMenu: return .contextualMenu
        }
    }

    /// The picture and its size in image pixels, twice its size in points.
    static func picture(_ shape: PointerShape) -> (CGImage, CGSize)? {
        let image = cursor(shape).image
        let size = CGSize(width: image.size.width * 2, height: image.size.height * 2)
        var rect = CGRect(origin: .zero, size: size)
        guard let picture = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return (picture, size)
    }
}

/// The frame of every drop down.
class PopupView: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        theme.panel.setFill()
        path.fill()
        (theme.isDark ? theme.separator : theme.border).setStroke()
        path.stroke()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    // Clicks in a drop down's margins do not reach the capture.
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

/// Values laid out in columns; long lists scroll.
final class ChoiceGrid: PopupView {
    struct Item {
        var label: String
        var selected: Bool
        var art: (NSRect, NSColor) -> Void
        var action: () -> Void
    }

    private(set) var buttons: [RecorderButton] = []

    init(_ items: [Item], columns: Int, size: NSSize, maximumHeight: CGFloat = 360) {
        super.init(frame: .zero)
        let content = FlippedView(frame: .zero)
        for (index, item) in items.enumerated() {
            let button = RecorderButton()
            button.frame = NSRect(x: CGFloat(index % columns) * (size.width + 2), y: CGFloat(index / columns) * (size.height + 2),
                                  width: size.width, height: size.height)
            button.style = { item.selected ? .checked : .close }
            button.artwork = item.art
            button.toolTip = item.label
            button.setAccessibilityLabel(item.label)
            button.action = item.action
            content.addSubview(button)
            buttons.append(button)
        }
        let rows = (items.count + columns - 1) / columns
        let inner = NSSize(width: CGFloat(columns) * (size.width + 2) - 2, height: CGFloat(rows) * (size.height + 2) - 2)
        content.frame = NSRect(origin: .zero, size: inner)
        let height = min(inner.height, maximumHeight)
        setFrameSize(NSSize(width: inner.width + 8, height: height + 8))
        let scroll = NSScrollView(frame: NSRect(x: 4, y: 4, width: inner.width, height: height))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = inner.height > height
        scroll.scrollerStyle = .overlay
        scroll.documentView = content
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // The scroll view takes the wheel.
    override func scrollWheel(with event: NSEvent) {}
}

/// A strip or square that picks a value by dragging.
private final class GradientPad: FlippedView {
    var drawBackground: ((NSRect) -> Void)?
    /// Where the marker is, as parts of the width and height.
    var marker = CGPoint.zero { didSet { needsDisplay = true } }
    var onPick: ((CGPoint) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).addClip()
        drawBackground?(bounds)
        NSGraphicsContext.restoreGraphicsState()
        let center = NSPoint(x: marker.x * bounds.width, y: marker.y * bounds.height)
        for (radius, color) in [(6.0, NSColor.black), (5.0, NSColor.white)] {
            let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            ring.lineWidth = 1.5
            color.setStroke()
            ring.stroke()
        }
    }

    private func pick(_ event: NSEvent) {
        let p = location(of: event)
        onPick?(CGPoint(x: min(max(p.x / bounds.width, 0), 1), y: min(max(p.y / bounds.height, 0), 1)))
    }

    override func mouseDown(with event: NSEvent) { pick(event) }
    override func mouseDragged(with event: NSEvent) { pick(event) }
}

final class ColorPickerView: PopupView, NSTextFieldDelegate {
    private var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 1
    private(set) var color: ShapeColor
    private let onChange: (ShapeColor) -> Void
    private let square = GradientPad(frame: NSRect(x: 10, y: 10, width: 240, height: 140))
    private let hues = GradientPad(frame: NSRect(x: 10, y: 158, width: 240, height: 14))
    private let alphas = GradientPad(frame: NSRect(x: 10, y: 180, width: 240, height: 14))
    let hex = NSTextField()
    let eyedropper = RecorderButton()
    private(set) var swatches: [RecorderButton] = []

    /// ShareX's recently used colors, newest first.
    static var recent: [ShapeColor] = []

    static let palette: [ShapeColor] = [
        0xFFF23C3C, 0xFFE91E63, 0xFF9C27B0, 0xFF673AB7, 0xFF3F51B5, 0xFF2196F3, 0xFF00BCD4, 0xFF009688,
        0xFF4CAF50, 0xFF8BC34A, 0xFFFFFF00, 0xFFFFC107, 0xFFFF9800, 0xFFFF5722, 0xFF795548, 0xFF607D8B,
        0xFFFFFFFF, 0xFFEBEBEB, 0xFFBDBDBD, 0xFF757575, 0xFF424242, 0xFF141414, 0xFF000000, 0x00000000
    ].map { ShapeColor($0) }

    init(_ color: ShapeColor, onChange: @escaping (ShapeColor) -> Void) {
        self.color = color
        self.onChange = onChange
        super.init(frame: .zero)
        read(color)
        square.drawBackground = { [unowned self] rect in
            NSGradient(starting: .white, ending: NSColor(hue: hue, saturation: 1, brightness: 1, alpha: 1))?.draw(in: rect, angle: 0)
            NSGradient(starting: NSColor(white: 0, alpha: 0), ending: .black)?.draw(in: rect, angle: 90)
        }
        square.onPick = { [unowned self] p in
            saturation = p.x
            brightness = 1 - p.y
            // Picking a color for something clear makes it solid.
            if alpha == 0 { alpha = 1 }
            publish()
        }
        hues.drawBackground = { rect in
            let colors = (0...6).map { NSColor(hue: CGFloat($0) / 6, saturation: 1, brightness: 1, alpha: 1) }
            NSGradient(colors: colors)?.draw(in: rect, angle: 0)
        }
        hues.onPick = { [unowned self] p in
            hue = min(p.x, 0.999)
            if alpha == 0 { alpha = 1 }
            if saturation == 0 { (saturation, brightness) = (1, 1) }
            publish()
        }
        alphas.drawBackground = { [unowned self] rect in
            Swatch.draw(.clear, in: rect)
            let solid = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
            NSGradient(starting: solid.withAlphaComponent(0), ending: solid)?.draw(in: rect, angle: 0)
        }
        alphas.onPick = { [unowned self] p in
            alpha = p.x
            publish()
        }
        [square, hues, alphas].forEach { addSubview($0) }

        hex.frame = NSRect(x: 12, y: 208, width: 150, height: 20)
        hex.isBordered = false
        hex.drawsBackground = false
        hex.focusRingType = .none
        hex.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        hex.textColor = Theme.current.text
        hex.delegate = self
        hex.setAccessibilityLabel("Color code")
        addSubview(hex)

        eyedropper.frame = NSRect(x: 210, y: 202, width: 40, height: 32)
        eyedropper.style = { .bordered }
        eyedropper.icon = { "screen-color-picker" }
        eyedropper.toolTip = "Screen color picker"
        eyedropper.setAccessibilityLabel("Screen color picker")
        addSubview(eyedropper)

        func swatch(_ value: ShapeColor, _ frame: NSRect) {
            let button = RecorderButton()
            button.frame = frame
            button.style = { .close }
            button.artwork = { bounds, _ in Swatch.draw(value, in: bounds.insetBy(dx: 1, dy: 1)) }
            button.toolTip = value.hex
            button.setAccessibilityLabel(value.hex)
            button.action = { [unowned self] in
                read(value)
                publish()
            }
            addSubview(button)
            swatches.append(button)
        }
        for (index, value) in Self.palette.enumerated() {
            swatch(value, NSRect(x: 10 + CGFloat(index % 8) * 30, y: 242 + CGFloat(index / 8) * 26, width: 28, height: 24))
        }
        for (index, value) in Self.recent.prefix(8).enumerated() {
            swatch(value, NSRect(x: 10 + CGFloat(index) * 30, y: 328, width: 28, height: 28))
        }
        setFrameSize(NSSize(width: 260, height: Self.recent.isEmpty ? 326 : 366))
        show()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func read(_ value: ShapeColor) {
        let ns = value.nsColor
        // Gray keeps the hue that was shown.
        let s = ns.saturationComponent
        if s > 0 { hue = ns.hueComponent }
        saturation = s
        brightness = ns.brightnessComponent
        alpha = value.alpha
        color = value
    }

    private func publish() {
        let ns = NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: alpha)
        color = ShapeColor(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: alpha)
        show()
        onChange(color)
    }

    private func show() {
        square.marker = CGPoint(x: saturation, y: 1 - brightness)
        hues.marker = CGPoint(x: hue, y: 0.5)
        alphas.marker = CGPoint(x: alpha, y: 0.5)
        [square, alphas].forEach { $0.needsDisplay = true }
        if hex.currentEditor() == nil { hex.stringValue = color.hex }
        needsDisplay = true
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let typed = ShapeColor(hex: hex.stringValue) else { return }
        read(typed)
        show()
        onChange(typed)
    }

    /// Keeps the color for next time when the picker closes.
    func keep() {
        Self.recent.removeAll { $0 == color }
        Self.recent.insert(color, at: 0)
        Self.recent = Array(Self.recent.prefix(8))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let field = NSRect(x: 10.5, y: 202.5, width: 192, height: 31)
        Theme.current.control.setFill()
        NSBezierPath(roundedRect: field, xRadius: 4, yRadius: 4).fill()
        Swatch.draw(color, in: NSRect(x: 168, y: 206, width: 24, height: 24))
    }
}

/// The shadow's color, softness and offset.
final class ShadowOptionsView: PopupView {
    private(set) var sliders: [ToolbarSlider] = []
    let colorButton = RecorderButton()
    private static let names = ["Blur radius", "Opacity (%)", "Offset X", "Offset Y"]

    init(editor: AnnotationEditor, chooseColor: @escaping () -> Void) {
        super.init(frame: NSRect(x: 0, y: 0, width: 290, height: 216))
        colorButton.frame = NSRect(x: 130, y: 10, width: 52, height: 32)
        colorButton.style = { .bordered }
        colorButton.artwork = { [unowned editor] bounds, _ in
            Swatch.draw(editor.style.shadowColor, in: NSRect(x: bounds.midX - 12, y: bounds.midY - 12, width: 24, height: 24))
        }
        colorButton.setAccessibilityLabel("Shadow color")
        colorButton.action = chooseColor
        addSubview(colorButton)
        let ranges: [ClosedRange<Double>] = [0...200, 0...100, -200...200, -200...200]
        let paths: [WritableKeyPath<ShapeStyle, Double>] = [\.shadowBlur, \.shadowOpacity, \.shadowOffsetX, \.shadowOffsetY]
        for (index, path) in paths.enumerated() {
            // Opacity is shown as a percentage.
            let factor = index == 1 ? 100.0 : 1
            let slider = ToolbarSlider(name: Self.names[index], height: 40, range: { ranges[index] },
                                       get: { [unowned editor] in editor.style[keyPath: path] * factor },
                                       set: { [unowned editor] value in editor.change { $0[keyPath: path] = value / factor } })
            slider.frame.origin = NSPoint(x: 122, y: 48 + CGFloat(index) * 40)
            addSubview(slider)
            sliders.append(slider)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (index, name) in (["Shadow color"] + Self.names).enumerated() {
            Text.draw(name, in: NSRect(x: 14, y: index == 0 ? 10 : 8 + CGFloat(index) * 40, width: 112, height: index == 0 ? 32 : 40))
        }
    }
}

enum Emoji {
    static let all: [String] = """
        😀 😃 😄 😁 😆 😅 🤣 😂 🙂 😉 😊 😇 🥰 😍 🤩 😘 😋 😛 😜 🤪 😎 🤓 🧐 🤔 🤨 😐 😏 😒 🙄 😬 😌 😴 😷 🤒 🤯 🥳 😕 😟 🙁 😮 \
        😲 😳 🥺 😢 😭 😱 😖 😞 😓 😩 😤 😡 🤬 😈 💀 💩 🤡 👻 👽 🤖 😺 🙈 \
        👍 👎 👌 ✌️ 🤞 🤟 🤙 👈 👉 👆 👇 ☝️ ✋ 👋 👏 🙌 🙏 💪 👀 🧠 \
        ❤️ 🧡 💛 💚 💙 💜 🖤 💔 💯 💢 💥 💫 💦 💨 🔥 ✨ ⭐ 🌟 ⚡ 💡 \
        ✅ ✔️ ❌ ❎ ❓ ❗ ⚠️ ⛔ 🚫 🔴 🟠 🟡 🟢 🔵 ⚫ ⚪ ➡️ ⬅️ ⬆️ ⬇️ ↗️ ↘️ 🔁 🔍 🔒 🔓 🔑 📌 📎 ✂️ \
        🎉 🎊 🎁 🏆 🥇 🎯 🚀 ✈️ 🚗 🏠 💻 🖥️ 📱 ⌨️ 🖱️ 📷 🎥 🎵 📁 📄 📝 📊 📈 📉 🗑️ ⏰ ⏳ 📅 💰 💬 \
        🐶 🐱 🐭 🦊 🐻 🐼 🐸 🐵 🐔 🐧 🦄 🐝 🐞 🐢 🐍 🐙 🌵 🌲 🌸 🌞 🌙 ☁️ 🌈 ❄️ ☕ 🍕 🍔 🍟 🍎 🍺
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    static func picker(current: String, pick: @escaping (String) -> Void) -> ChoiceGrid {
        ChoiceGrid(all.map { symbol in
            ChoiceGrid.Item(label: symbol, selected: symbol == current, art: { bounds, _ in
                Text.draw(symbol, in: bounds, font: Theme.font(22), alignment: .center)
            }, action: { pick(symbol) })
        }, columns: 10, size: NSSize(width: 34, height: 34))
    }
}
