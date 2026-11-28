// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's Customize Toolbar window (ToolbarCustomizationDialogView.axaml), shown over the task
// settings window.

import AppKit
import SnipshotCore

/// Text that wraps, from the top of a rectangle.
private func wrapped(_ text: String, in rect: NSRect, size: CGFloat = 12, color: NSColor, alignment: NSTextAlignment = .left) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byWordWrapping
    (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                            attributes: [.font: Theme.font(size), .foregroundColor: color, .paragraphStyle: paragraph])
}

private var secondaryText: NSColor { Theme.current.text.withAlphaComponent(0.65) }

private func box(_ rect: NSRect, fill: NSColor, stroke: NSColor?, radius: CGFloat = 4) {
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
    fill.setFill()
    path.fill()
    if let stroke {
        stroke.setStroke()
        path.stroke()
    }
}

/// A spacer as the dialog shows it: its line, or a dashed one for a blank spacer.
private func drawSpacerLine(showLine: Bool, in rect: NSRect, height: CGFloat) {
    let x = rect.midX.rounded(.down) + 0.5
    let line = NSBezierPath()
    line.move(to: NSPoint(x: x, y: rect.midY - height / 2))
    line.line(to: NSPoint(x: x, y: rect.midY + height / 2))
    if showLine {
        Theme.current.separator.blended(withFraction: 0.25, of: Theme.current.text)?.setStroke()
    } else {
        line.setLineDash([2, 3], count: 2, phase: 0)
        secondaryText.setStroke()
    }
    line.stroke()
}

/// A slot of the toolbar row, or a tile of the available items.
final class ArrangementSlotView: FlippedView {
    enum Content: Equatable {
        case item(ToolbarItem)
        case spacer(showLine: Bool)
    }

    private(set) var content: Content
    /// The place along the toolbar row; nil for a tile.
    let index: Int?
    var isSelected = false { didSet { needsDisplay = true } }
    var isDragged = false { didSet { alphaValue = isDragged ? 0.35 : 1 } }
    var isResizing = false { didSet { needsDisplay = true } }
    private var isHovered = false
    private var onGrip = false
    private unowned let owner: ToolbarCustomizationView

    init(_ content: Content, index: Int?, owner: ToolbarCustomizationView) {
        self.content = content
        self.index = index
        self.owner = owner
        super.init(frame: .zero)
        trackMouse()
        setAccessibilityLabel(name)
        toolTip = index == nil ? name : item?.name ?? "Drag to move. Drag the right edge to change the width."
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var item: ToolbarItem? {
        if case .item(let item) = content { return item }
        return nil
    }

    var name: String {
        switch content {
        case .item(let item): return item.name
        case .spacer(let line): return line ? "Spacer" : "Blank spacer"
        }
    }

    /// The strip at a spacer's right edge that changes its width, in the view's own coordinates.
    var grip: NSRect { NSRect(x: bounds.maxX - 6, y: 6, width: 6, height: bounds.height - 12) }

    private var isSpacerSlot: Bool { index != nil && item == nil }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        if isSelected || isHovered {
            box(bounds, fill: theme.controlHover, stroke: isSelected ? theme.accent : theme.separator)
        }
        if index != nil {
            switch content {
            case .item(let item):
                Icon.draw("image-editor.\(item.icon)", in: NSRect(x: 10, y: 10, width: 20, height: 20), color: theme.text)
            case .spacer(let line):
                drawSpacerLine(showLine: line, in: bounds, height: 26)
                if isHovered || isResizing {
                    box(grip, fill: onGrip || isResizing ? theme.accent : theme.separator, stroke: nil, radius: 2)
                }
            }
        } else {
            let top = NSRect(x: 4, y: 4, width: bounds.width - 8, height: 30)
            switch content {
            case .item(let item):
                Icon.draw("image-editor.\(item.icon)", in: NSRect(x: top.midX - 10, y: top.midY - 10, width: 20, height: 20),
                          color: theme.text)
            case .spacer(let line): drawSpacerLine(showLine: line, in: top, height: 24)
            }
            wrapped(name, in: NSRect(x: 4, y: top.maxY, width: bounds.width - 8, height: bounds.height - top.maxY - 3),
                    color: theme.text, alignment: .center)
        }
        if window?.firstResponder === self, index != nil, !isSelected {
            theme.accent.setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; onGrip = false; needsDisplay = true }

    override func mouseMoved(with event: NSEvent) {
        guard isSpacerSlot else { return }
        onGrip = grip.contains(location(of: event))
        (onGrip ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        owner.press(self, at: owner.convert(event.locationInWindow, from: nil),
                    onGrip: isSpacerSlot && grip.contains(location(of: event)), clicks: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) { owner.drag(to: owner.convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { owner.release(at: owner.convert(event.locationInWindow, from: nil)) }
    override func keyDown(with event: NSEvent) { if !owner.key(event, on: self) { super.keyDown(with: event) } }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { owner.click(self); return true }
}

/// A box that takes the next keys pressed as a shortcut.
final class ShortcutBox: FlippedView {
    var text = "" { didSet { needsDisplay = true } }
    var onChange: ((String) -> Void)?

    init(_ name: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 28))
        setAccessibilityLabel(name)
        toolTip = "Click and press a shortcut. Backspace or Delete clears it."
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    private func take(_ event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 {
            onChange?("")
        } else if let shortcut = ToolbarShortcut(event: event) {
            onChange?(shortcut.text)
        }
    }

    override func keyDown(with event: NSEvent) { take(event) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        take(event)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let focused = window?.firstResponder === self
        box(bounds, fill: theme.control,
            stroke: focused ? theme.accent : theme.isDark ? theme.separator : theme.text.withAlphaComponent(0.25))
        Text.draw(text, in: bounds.insetBy(dx: 6, dy: 0), alignment: .center)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityValue() -> Any? { text }
}

private final class Painted: FlippedView {
    var paint: ((NSRect) -> Void)?
    override func draw(_ dirtyRect: NSRect) { paint?(bounds) }
}

/// What follows the pointer during a drag.
private final class DragGhost: FlippedView {
    var content = ArrangementSlotView.Content.spacer(showLine: true)

    override func draw(_ dirtyRect: NSRect) {
        box(bounds, fill: Theme.current.toolbar, stroke: Theme.current.accent)
        switch content {
        case .item(let item):
            Icon.draw("image-editor.\(item.icon)", in: NSRect(x: 10, y: 10, width: 20, height: 20), color: Theme.current.text)
        case .spacer(let line): drawSpacerLine(showLine: line, in: bounds, height: 26)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Covers the settings window while the toolbar is arranged. Nothing is saved until OK.
final class ToolbarCustomizationView: FlippedView {
    private static let hint = "Drag items onto the toolbar to show them, or off it to hide them. "
        + "Drag a spacer between items to split them into groups."
    private static let dragThreshold: CGFloat = 4

    private(set) var arrangement: ToolbarArrangement
    private(set) var selectedItem: String?
    /// The item whose spacer is selected.
    private(set) var selectedSpacer: String?
    private let onSave: ([ToolbarItemOptions]) -> Void

    private let dialog = Painted()
    private let header = Painted()
    private let scroll = NSScrollView()
    private let body = Painted()
    private let panel = Painted()
    private let footer = Painted()
    private(set) var toolbarSlots: [ArrangementSlotView] = []
    private(set) var tiles: [ArrangementSlotView] = []
    private(set) var resetButton: NSButton!
    private(set) var okButton: NSButton!
    private(set) var cancelButton: NSButton!
    private var targets: [ActionTarget] = []
    let primary = ShortcutBox("Primary")
    let secondary = ShortcutBox("Secondary")
    private(set) var spacerWidth: NumberInput?
    private(set) var toolbarArea = NSRect.zero
    private(set) var paletteArea = NSRect.zero
    private var paletteIsTarget = false
    private var note = NSRect.zero

    private let ghost = DragGhost(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
    private let indicator = Painted()
    private struct Press {
        var content: ArrangementSlotView.Content
        var view: ArrangementSlotView
        var from: NSPoint
        var dragging = false
        /// The spacer's width when its edge was taken hold of.
        var resizing: Int?
    }
    private var pressed: Press?
    private enum Drop: Equatable { case none, toolbar(Int), palette }
    private var drop = Drop.none

    init(items: [ToolbarItem], onSave: @escaping ([ToolbarItemOptions]) -> Void) {
        arrangement = ToolbarArrangement(items)
        self.onSave = onSave
        super.init(frame: .zero)
        selectedItem = items.first(where: \.isVisible)?.id

        resetButton = button("Reset toolbar to default") { [unowned self] in reset() }
        okButton = button("OK") { [unowned self] in save() }
        okButton.keyEquivalent = ""
        cancelButton = button("Cancel") { [unowned self] in close() }

        dialog.paint = { bounds in
            box(bounds, fill: Theme.current.panel, stroke: Theme.current.separator)
        }
        header.paint = { bounds in
            Theme.current.toolbar.setFill()
            bounds.insetBy(dx: 1, dy: 1).fill()
            Theme.current.separator.setFill()
            NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
            Text.draw("Customize Toolbar", in: NSRect(x: 14, y: 0, width: bounds.width - 28, height: bounds.height),
                      font: Theme.font(15))
        }
        body.paint = { [unowned self] bounds in paintBody(bounds) }
        panel.paint = { [unowned self] bounds in paintPanel(bounds) }
        footer.paint = { [unowned self] bounds in
            Theme.current.toolbar.setFill()
            bounds.insetBy(dx: 1, dy: 1).fill()
            Theme.current.separator.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
            if let problem = arrangement.problem {
                let width = max(0, cancelButton.frame.minX - okButton.frame.width - 40)
                wrapped(problem, in: NSRect(x: 14, y: 11, width: width, height: bounds.height - 16), color: Theme.current.error)
            }
        }
        indicator.paint = { bounds in box(bounds, fill: Theme.current.accent, stroke: nil, radius: 1.5) }

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = body
        primary.onChange = { [unowned self] text in setHotkey(secondary: false, text) }
        secondary.onChange = { [unowned self] text in setHotkey(secondary: true, text) }
        header.addSubview(resetButton)
        footer.addSubview(okButton)
        footer.addSubview(cancelButton)
        [header, scroll, panel, footer].forEach(dialog.addSubview)
        addSubview(dialog)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func button(_ title: String, action: @escaping () -> Void) -> NSButton {
        let target = ActionTarget()
        target.action = action
        targets.append(target)
        let button = NSButton(title: title, target: target, action: #selector(ActionTarget.run))
        button.setAccessibilityLabel(title)
        button.frame.size = NSSize(width: max(76, button.fittingSize.width + 8), height: 32)
        return button
    }

    // MARK: Commands

    private func reset() {
        arrangement.reset()
        selectedSpacer = nil
        selectedItem = arrangement.items.first(where: \.isVisible)?.id
        rebuild()
    }

    private func save() {
        guard arrangement.problem == nil else { return }
        onSave(arrangement.options)
        close()
    }

    func close() {
        window?.makeFirstResponder(nil)
        removeFromSuperview()
    }

    private func select(item id: String) {
        selectedItem = id
        selectedSpacer = nil
        refresh()
    }

    private func select(spacerBefore id: String) {
        selectedSpacer = id
        selectedItem = nil
        refresh()
    }

    private func setHotkey(secondary: Bool, _ text: String) {
        guard let id = selectedItem else { return }
        arrangement.setHotkey(id, secondary: secondary, to: text)
        refresh()
    }

    /// What a click on a slot or tile does.
    func click(_ view: ArrangementSlotView) {
        if let item = view.item {
            select(item: item.id)
        } else if let index = view.index, let next = arrangement.itemAfterSpacer(index) {
            select(spacerBefore: next.id)
        }
    }

    // MARK: Layout

    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        arrange()
    }

    /// Makes the slots and tiles again after the arrangement changes.
    private func rebuild() {
        toolbarSlots.forEach { $0.removeFromSuperview() }
        tiles.forEach { $0.removeFromSuperview() }
        toolbarSlots = arrangement.slots.enumerated().compactMap { index, slot in
            switch slot {
            case .item(let id):
                return arrangement.item(id).map { ArrangementSlotView(.item($0), index: index, owner: self) }
            case .spacer(_, let line):
                return ArrangementSlotView(.spacer(showLine: line), index: index, owner: self)
            }
        }
        tiles = ([.spacer(showLine: true), .spacer(showLine: false)] + arrangement.hidden.map { .item($0) })
            .map { ArrangementSlotView($0, index: nil, owner: self) }
        (toolbarSlots + tiles).forEach(body.addSubview)
        refresh()
    }

    /// Shows the selection and its settings.
    private func refresh() {
        if let id = selectedSpacer, arrangement.item(id).map({ $0.isVisible && $0.beginGroup }) != true { selectedSpacer = nil }
        for slot in toolbarSlots {
            if let item = slot.item {
                slot.isSelected = item.id == selectedItem
            } else {
                slot.isSelected = selectedSpacer != nil && slot.index.flatMap { arrangement.itemAfterSpacer($0)?.id } == selectedSpacer
            }
        }
        tiles.forEach { $0.isSelected = $0.item != nil && $0.item?.id == selectedItem }

        if let id = selectedItem, let item = arrangement.item(id) {
            spacerWidth?.removeFromSuperview()
            spacerWidth = nil
            primary.text = item.hotkey
            secondary.text = item.secondaryHotkey
            if primary.superview == nil { panel.addSubview(primary); panel.addSubview(secondary) }
        } else {
            primary.removeFromSuperview()
            secondary.removeFromSuperview()
            if selectedSpacer != nil {
                if spacerWidth == nil {
                    let input = NumberInput(0...ToolbarItem.maximumSpacerWidth, step: 4, get: { [unowned self] in
                        selectedSpacer.flatMap { arrangement.item($0)?.spacerWidth } ?? 0
                    }, set: { [unowned self] value in
                        guard let id = selectedSpacer else { return }
                        arrangement.setSpacerWidth(before: id, to: value)
                        layoutSlots()
                    })
                    input.setAccessibilityLabel("Spacer width")
                    panel.addSubview(input)
                    spacerWidth = input
                }
                spacerWidth?.refresh(active: true)
            } else {
                spacerWidth?.removeFromSuperview()
                spacerWidth = nil
            }
        }
        arrange()
    }

    private func arrange() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let width = min(max(bounds.width - 32, 600), 980)
        let bodyHeight = layoutBody(width: width)
        let hasPanel = selectedItem != nil || selectedSpacer != nil
        let headerHeight: CGFloat = 49, panelHeight: CGFloat = hasPanel ? 67 : 0, footerHeight: CGFloat = 53
        let fixed = headerHeight + panelHeight + footerHeight
        let height = min(fixed + bodyHeight, 640, bounds.height - 32)
        dialog.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(),
                              width: width, height: height)
        header.frame = NSRect(x: 0, y: 0, width: width, height: headerHeight)
        scroll.frame = NSRect(x: 1, y: headerHeight, width: width - 2, height: max(0, height - fixed))
        body.frame = NSRect(x: 0, y: 0, width: width - 2, height: max(bodyHeight, scroll.frame.height))
        panel.isHidden = !hasPanel
        panel.frame = NSRect(x: 0, y: height - footerHeight - panelHeight, width: width, height: panelHeight)
        footer.frame = NSRect(x: 0, y: height - footerHeight, width: width, height: footerHeight)
        resetButton.setFrameOrigin(NSPoint(x: width - 14 - resetButton.frame.width, y: 8))
        cancelButton.setFrameOrigin(NSPoint(x: width - 10 - cancelButton.frame.width, y: 11))
        okButton.setFrameOrigin(NSPoint(x: cancelButton.frame.minX - 5 - okButton.frame.width, y: 11))
        primary.setFrameOrigin(NSPoint(x: width - 14 - 208, y: 29))
        secondary.setFrameOrigin(NSPoint(x: width - 14 - 100, y: 29))
        spacerWidth?.frame = NSRect(x: width - 14 - 130, y: 28, width: 130, height: 30)
        needsDisplay = true
        [dialog, header, body, panel, footer].forEach { $0.needsDisplay = true }
        okButton.isEnabled = arrangement.problem == nil
    }

    private var hintHeight: CGFloat = 16

    /// Lays out the hint, the toolbar row and the available items. Returns the height they need.
    @discardableResult
    private func layoutBody(width: CGFloat) -> CGFloat {
        let inner = width - 30
        hintHeight = ceil((Self.hint as NSString).boundingRect(with: NSSize(width: inner, height: 200),
                                                               options: [.usesLineFragmentOrigin],
                                                               attributes: [.font: Theme.font(12)]).height)
        let top = 14 + hintHeight + 10
        toolbarArea = NSRect(x: 14, y: top, width: inner, height: 50)
        layoutSlots()

        // Tiles wrap onto as many lines as they need.
        let paletteTop = toolbarArea.maxY + 10 + 4 + 16 + 10
        var x: CGFloat = 0, y: CGFloat = 0
        for tile in tiles {
            if x > 0, x + 84 > inner - 8 {
                x = 0
                y += 76
            }
            tile.frame = NSRect(x: 14 + 4 + x, y: paletteTop + 4 + y, width: 84, height: 72)
            x += 88
        }
        note = arrangement.hidden.isEmpty
            ? NSRect(x: 14 + 4 + x + 8, y: paletteTop + 4 + y + 28, width: inner - x - 20, height: 16) : .zero
        paletteArea = NSRect(x: 14, y: paletteTop, width: inner, height: max(82, y + 72 + 8))
        return paletteArea.maxY + 14
    }

    /// The toolbar row is a single line, shrunk to fit when it is wider than the dialog.
    private func layoutSlots() {
        let slots = arrangement.slots
        guard slots.count == toolbarSlots.count else { return }
        let widths = slots.map { slot -> CGFloat in
            if case .spacer(let width, _) = slot { return 15 + CGFloat(width) }
            return 40
        }
        let total = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1))
        let scale = total > 0 ? min(1, (toolbarArea.width - 10) / total) : 1
        toolbarArea.size.height = max(50, 40 * scale + 10)
        var x = toolbarArea.minX + 5
        for (view, width) in zip(toolbarSlots, widths) {
            view.frame = NSRect(x: x, y: toolbarArea.midY - 20 * scale, width: width * scale, height: 40 * scale)
            view.setBoundsSize(NSSize(width: width, height: 40))
            view.needsDisplay = true
            x += (width + 1) * scale
        }
        body.needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0, alpha: 0.5).setFill()
        bounds.fill(using: .sourceOver)
    }

    private func paintBody(_ bounds: NSRect) {
        let theme = Theme.current
        wrapped(Self.hint, in: NSRect(x: 14, y: 14, width: toolbarArea.width, height: hintHeight + 2), color: secondaryText)
        box(toolbarArea, fill: theme.toolbar, stroke: theme.isDark ? theme.separator : theme.border)
        wrapped("Available items", in: NSRect(x: 14, y: paletteArea.minY - 26, width: toolbarArea.width, height: 17),
                color: secondaryText)
        box(paletteArea, fill: paletteIsTarget ? theme.controlHover : theme.background,
            stroke: paletteIsTarget ? theme.accent : theme.isDark ? theme.separator : theme.border)
        if note != .zero { wrapped("Every item is on the toolbar.", in: note, color: secondaryText) }
    }

    private func paintPanel(_ bounds: NSRect) {
        let theme = Theme.current
        theme.separator.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let name: String
        let icon = NSRect(x: 14, y: bounds.midY - 10, width: 20, height: 20)
        if let id = selectedItem, let item = arrangement.item(id) {
            name = item.name
            Icon.draw("image-editor.\(item.icon)", in: icon, color: theme.text)
            for (title, box) in [("Primary", primary), ("Secondary", secondary)] {
                wrapped(title, in: NSRect(x: box.frame.minX, y: 10, width: 100, height: 16), color: secondaryText)
            }
        } else if let id = selectedSpacer, let item = arrangement.item(id) {
            name = item.showSpacerLine ? "Spacer" : "Blank spacer"
            drawSpacerLine(showLine: item.showSpacerLine, in: icon, height: 20)
            wrapped("Spacer width", in: NSRect(x: bounds.width - 14 - 130, y: 10, width: 130, height: 16), color: secondaryText)
        } else {
            return
        }
        Text.draw(name, in: NSRect(x: 44, y: 0, width: bounds.width - 300, height: bounds.height))
    }

    // MARK: Dragging

    func press(_ view: ArrangementSlotView, at point: NSPoint, onGrip: Bool, clicks: Int) {
        // A double click puts an available item at the end of the toolbar.
        if clicks >= 2, view.index == nil, let item = view.item {
            pressed = nil
            arrangement.place(item.id, at: arrangement.slots.count)
            selectedItem = item.id
            selectedSpacer = nil
            return rebuild()
        }
        pressed = Press(content: view.content, view: view, from: point)
        if onGrip, let index = view.index, let next = arrangement.itemAfterSpacer(index) {
            pressed?.resizing = next.spacerWidth
            view.isResizing = true
            select(spacerBefore: next.id)
        }
    }

    func drag(to point: NSPoint) {
        guard var press = pressed else { return }
        if let start = press.resizing {
            guard let index = press.view.index else { return }
            // Measured in the row's own size, which may be shrunk.
            let scale = press.view.bounds.width > 0 ? press.view.frame.width / press.view.bounds.width : 1
            arrangement.setSpacerWidth(at: index, to: Int((CGFloat(start) + (point.x - press.from.x) / max(scale, 0.01)).rounded()))
            layoutSlots()
            spacerWidth?.refresh(active: true)
            return
        }
        if !press.dragging {
            guard abs(point.x - press.from.x) >= Self.dragThreshold || abs(point.y - press.from.y) >= Self.dragThreshold
            else { return }
            press.dragging = true
            pressed = press
            if let item = press.view.item { select(item: item.id) }
            press.view.isDragged = true
            ghost.content = press.content
            addSubview(ghost)
        }
        update(point)
    }

    private func update(_ point: NSPoint) {
        guard let press = pressed else { return }
        ghost.setFrameOrigin(NSPoint(x: point.x - 20, y: point.y + 14))
        ghost.needsDisplay = true
        let visible = convert(scroll.bounds, from: scroll)
        let row = convert(toolbarArea, from: body), palette = convert(paletteArea, from: body)
        drop = .none
        indicator.removeFromSuperview()
        if row.insetBy(dx: -12, dy: -12).intersection(visible).contains(point) {
            let frames = toolbarSlots.map { convert($0.frame, from: body) }
            let index = frames.firstIndex { point.x < $0.midX } ?? frames.count
            drop = .toolbar(index)
            if let last = frames.last {
                let x = index < frames.count ? frames[index].minX - 2 : last.maxX - 1
                indicator.frame = NSRect(x: x, y: last.minY, width: 3, height: last.height)
            } else {
                indicator.frame = NSRect(x: row.minX + 4, y: row.minY + 4, width: 3, height: row.height - 8)
            }
            addSubview(indicator, positioned: .below, relativeTo: ghost)
        } else if press.view.index != nil, palette.intersection(visible).contains(point) {
            drop = .palette
        }
        paletteIsTarget = drop == .palette
        body.needsDisplay = true
    }

    func release(at point: NSPoint) {
        guard let press = pressed else { return }
        if press.resizing != nil {
            pressed = nil
            press.view.isResizing = false
            return refresh()
        }
        guard press.dragging else {
            pressed = nil
            return click(press.view)
        }
        update(point)
        let target = drop
        endDrag()
        switch (target, press.content) {
        case (.toolbar(let index), .item(let item)):
            arrangement.place(item.id, at: index)
            selectedItem = item.id
            selectedSpacer = nil
        case (.toolbar(let index), .spacer(let line)):
            if let next = arrangement.placeSpacer(at: index, from: press.view.index, showLine: line) {
                selectedSpacer = next
                selectedItem = nil
            }
        case (.palette, _):
            if let from = press.view.index { arrangement.remove(at: from) }
        case (.none, _): return
        }
        rebuild()
    }

    private func endDrag() {
        pressed?.view.isDragged = false
        pressed?.view.isResizing = false
        pressed = nil
        drop = .none
        paletteIsTarget = false
        ghost.removeFromSuperview()
        indicator.removeFromSuperview()
        body.needsDisplay = true
    }

    // MARK: Keys

    /// Escape gives up a drag. On a toolbar slot, Delete hides it, and the arrows move it (with
    /// Control) or widen a spacer (with Shift).
    func key(_ event: NSEvent, on view: ArrangementSlotView) -> Bool {
        if let press = pressed, press.dragging || press.resizing != nil {
            guard event.keyCode == 53 else { return true }
            if let start = press.resizing, let index = press.view.index { arrangement.setSpacerWidth(at: index, to: start) }
            endDrag()
            layoutSlots()
            refresh()
            return true
        }
        guard let index = view.index else { return false }
        let flags = event.modifierFlags.intersection([.control, .command, .shift, .option])
        let arrow = event.keyCode == 123 || event.keyCode == 124
        if event.keyCode == 51 || event.keyCode == 117 {
            arrangement.remove(at: index)
            rebuild()
            focus(min(index, toolbarSlots.count - 1))
        } else if arrow, flags == .control || flags == .command, let id = view.item?.id {
            if event.keyCode == 123 { arrangement.moveLeft(id) } else { arrangement.moveRight(id) }
            rebuild()
            focus(arrangement.slotIndex(of: id) ?? -1)
        } else if arrow, flags == .shift, view.item == nil, let next = arrangement.itemAfterSpacer(index) {
            arrangement.setSpacerWidth(before: next.id, to: next.spacerWidth + (event.keyCode == 123 ? -4 : 4))
            layoutSlots()
            spacerWidth?.refresh(active: true)
        } else {
            return false
        }
        return true
    }

    private func focus(_ index: Int) {
        if toolbarSlots.indices.contains(index) { window?.makeFirstResponder(toolbarSlots[index]) }
    }

    // Nothing reaches the settings behind.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(nil) }
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}
