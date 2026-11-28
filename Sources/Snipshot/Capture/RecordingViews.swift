// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's ScreenRecordWindow.axaml and RecordingRegionBorder.cs: the outline around the recorded
// area, the toolbar under it and the recorder's own menu bar icon.

import AppKit
import SnipshotCore

/// Colors ShareX names in its recorder.
enum RecorderColors {
    static var goldenrod: NSColor { NSColor(hex: 0xDAA520) }
    static var red: NSColor { NSColor(hex: 0xFF0000) }
    static var gold: NSColor { NSColor(hex: 0xFFD700) }
}

@MainActor
func recorderPanel(_ frame: NSRect, key: Bool = false) -> NSPanel {
    let panel = (key ? KeyPanel.self : NSPanel.self).init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                                         backing: .buffered, defer: false)
    panel.level = .statusBar
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.animationBehavior = .none
    panel.allowsToolTipsWhenApplicationIsInactive = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    return panel
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A rectangle with its own radius for the left and the right corners.
func roundedPath(_ r: NSRect, left: CGFloat, right: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: r.minX + left, y: r.minY))
    path.line(to: NSPoint(x: r.maxX - right, y: r.minY))
    path.appendArc(from: NSPoint(x: r.maxX, y: r.minY), to: NSPoint(x: r.maxX, y: r.minY + right), radius: right)
    path.line(to: NSPoint(x: r.maxX, y: r.maxY - right))
    path.appendArc(from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX - right, y: r.maxY), radius: right)
    path.line(to: NSPoint(x: r.minX + left, y: r.maxY))
    path.appendArc(from: NSPoint(x: r.minX, y: r.maxY), to: NSPoint(x: r.minX, y: r.maxY - left), radius: left)
    path.line(to: NSPoint(x: r.minX, y: r.minY + left))
    path.appendArc(from: NSPoint(x: r.minX, y: r.minY), to: NSPoint(x: r.minX + left, y: r.minY), radius: left)
    path.close()
    return path
}

/// A button of the recorder's toolbars. What it shows is read each time it is drawn.
final class RecorderButton: FlippedView {
    enum Style {
        /// Flat, as on the recording toolbar.
        case flat
        /// Bordered, as on the setup bar.
        case bordered
        /// A bordered toggle that is on.
        case checked
        /// The compact toolbar's buttons: bare until the pointer is over them, and filled when on.
        case plain, active
        case record, close
    }

    var action: (() -> Void)?
    var secondaryAction: (() -> Void)?
    /// Told when the pointer arrives and leaves.
    var onHover: ((RecorderButton, Bool) -> Void)?
    /// Draws the content instead of the icon and text.
    var artwork: ((NSRect, NSColor) -> Void)?
    var style: () -> Style = { .flat }
    var icon: () -> String = { "" }
    var title: () -> String? = { nil }
    /// A smaller word after the title, such as On or Off.
    var detail: () -> String? = { nil }
    var iconSize: CGFloat = 16
    var spacing: CGFloat = 6
    var leftRadius: CGFloat = 6
    var rightRadius: CGFloat = 6
    var isEnabled = true {
        didSet {
            alphaValue = isEnabled ? 1 : 0.35
            needsDisplay = true
        }
    }
    private var isHovered = false
    private var isPressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        trackMouse()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var detailFont: NSFont { Theme.font(11) }

    /// The width of the icon and text.
    var contentWidth: CGFloat {
        var width = icon().isEmpty ? 0 : iconSize
        if let title = title() { width += (width > 0 ? spacing : 0) + Text.width(title, Theme.font()) }
        if let detail = detail() { width += spacing + Text.width(detail, detailFont) }
        return width
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let hovered = isHovered && isEnabled, pressed = isPressed && isHovered && isEnabled
        let style = self.style()
        var fill: NSColor? = pressed || !hovered ? theme.control : theme.controlHover
        var border: NSColor?
        var color = theme.text
        switch style {
        // Bare on the glass until the pointer is over it.
        case .flat: fill = hovered ? theme.text.withAlphaComponent(pressed ? 0.07 : 0.13) : nil
        case .bordered: border = theme.border
        case .checked:
            fill = theme.accent
            border = theme.accent
            color = theme.accentForeground
        case .record:
            fill = NSColor(hex: pressed ? 0xA02935 : hovered ? 0xCA3E4B : 0xB8323F)
            color = .white
        case .close: fill = hovered ? (pressed ? theme.control : theme.controlHover) : nil
        case .plain: fill = hovered ? theme.text.withAlphaComponent(pressed ? 0.07 : 0.13) : nil
        case .active:
            fill = theme.accent
            color = theme.accentForeground
        }
        let path = roundedPath(border == nil ? bounds : bounds.insetBy(dx: 0.5, dy: 0.5), left: leftRadius, right: rightRadius)
        if let fill {
            fill.setFill()
            path.fill()
        }
        if let border {
            border.setStroke()
            path.stroke()
        }

        if let artwork { return artwork(bounds, color) }

        var x = ((bounds.width - contentWidth) / 2).rounded()
        let name = icon()
        if !name.isEmpty {
            Icon.draw(name, in: NSRect(x: x, y: ((bounds.height - iconSize) / 2).rounded(), width: iconSize, height: iconSize),
                      color: color)
            x += iconSize + spacing
        }
        if let title = title() {
            let width = Text.width(title, Theme.font())
            Text.draw(title, in: NSRect(x: x, y: 0, width: width + 2, height: bounds.height), color: color)
            x += width + spacing
        }
        if let detail = detail() {
            Text.draw(detail, in: NSRect(x: x, y: 0, width: Text.width(detail, detailFont) + 2, height: bounds.height),
                      font: detailFont, color: color.withAlphaComponent(0.8))
        }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true; onHover?(self, true) }
    override func mouseExited(with event: NSEvent) { isHovered = false; needsDisplay = true; onHover?(self, false) }
    override func mouseDown(with event: NSEvent) {
        isPressed = true
        isHovered = true
        needsDisplay = true
        onHover?(self, false)
    }
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {
        if isEnabled, bounds.contains(location(of: event)) { secondaryAction?() }
    }

    override func mouseUp(with event: NSEvent) {
        let clicked = isPressed && bounds.contains(location(of: event))
        isPressed = false
        needsDisplay = true
        if clicked { press() }
    }

    func press() {
        if isEnabled { action?() }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { press(); return true }
}

/// A dashed outline one point outside the recorded area.
final class RegionOutlineView: FlippedView {
    var color = RecorderColors.goldenrod { didSet { if color != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        path.setLineDash([5, 5], count: 2, phase: 0)
        NSColor(hex: 0x141414, alpha: 220.0 / 255).setStroke()
        path.stroke()
        path.setLineDash([5, 5], count: 2, phase: 5)
        color.setStroke()
        path.stroke()
    }
}

@MainActor
final class RegionOutline {
    let view = RegionOutlineView(frame: .zero)
    let panel: NSPanel

    /// `area` is in global points with the origin at the top left.
    init(area: CGRect) {
        panel = recorderPanel(.zero)
        panel.ignoresMouseEvents = true
        panel.contentView = view
        move(to: area)
    }

    func move(to area: CGRect) {
        panel.setFrame(ScreenSpace.flip(area).insetBy(dx: -1, dy: -1), display: true)
    }
}

/// Whether recording has begun, as the toolbar shows it.
enum RecorderStatus {
    /// The capture is starting.
    case working
    /// Counting down to the start.
    case waiting
    case recording, paused
}

/// The timer, then Start or Stop, Pause, Restart and Abort.
final class RecordingToolbarView: FlippedView {
    nonisolated static let height: CGFloat = 42
    private static let timerWidth: CGFloat = 112

    var onStartStop: (() -> Void)?
    var onPause: (() -> Void)?
    var onRestart: (() -> Void)?
    var onAbort: (() -> Void)?
    var onConfirmAbort: (() -> Void)?
    /// The timer drags the recorded area while waiting or paused: first nil, then how far.
    var onDrag: ((CGSize?) -> Void)?
    var onResize: (() -> Void)?

    let showTimer: Bool
    let showLabels: Bool
    private(set) var status = RecorderStatus.waiting
    private(set) var timerText = "00:00:00"
    private(set) var isConfirming = false
    /// Start or Stop, Pause, Restart and Abort.
    private(set) var buttons: [RecorderButton] = []
    private(set) var cancelButton = RecorderButton()
    private(set) var confirmButton = RecorderButton()
    private var dragOrigin: NSPoint?

    nonisolated static func width(showTimer: Bool, showLabels: Bool, confirming: Bool) -> CGFloat {
        // Four buttons 86 or 40 wide, a point apart, after the timer, inside a one point border.
        if confirming { return 461 }
        return (showTimer ? 112 : 0) + (showLabels ? 86 : 40) * 4 + 5
    }

    init(showTimer: Bool, showLabels: Bool) {
        self.showTimer = showTimer
        self.showLabels = showLabels
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width(showTimer: showTimer, showLabels: showLabels, confirming: false),
                                 height: Self.height))
        let width: CGFloat = showLabels ? 86 : 40
        var x: CGFloat = showTimer ? 1 + Self.timerWidth : 1
        for index in 0..<4 {
            let button = RecorderButton(frame: NSRect(x: x, y: 1, width: width, height: 40))
            button.leftRadius = index == 0 ? 11 : 6
            button.rightRadius = index == 3 ? 11 : 6
            button.iconSize = 15
            button.spacing = 7
            button.icon = { [unowned self] in content(index).icon }
            if showLabels { button.title = { [unowned self] in content(index).title } }
            button.action = { [unowned self] in [onStartStop, onPause, onRestart, onAbort][index]?() }
            addSubview(button)
            buttons.append(button)
            x += width + 1
        }
        let total = Self.width(showTimer: showTimer, showLabels: showLabels, confirming: true)
        for (button, title, x) in [(cancelButton, "Cancel", total - 174), (confirmButton, "Abort", total - 87)] {
            button.frame = NSRect(x: x, y: 1, width: 86, height: 40)
            button.leftRadius = 0
            button.rightRadius = button === confirmButton ? 7 : 0
            button.title = { title }
            button.setAccessibilityLabel(title)
            button.isHidden = true
            addSubview(button)
        }
        cancelButton.action = { [unowned self] in showConfirmation(false) }
        confirmButton.action = { [unowned self] in onConfirmAbort?() }
        update(status: .waiting, timer: timerText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func content(_ index: Int) -> (title: String, icon: String) {
        switch index {
        case 0: return status == .waiting ? ("Start", "circle-play") : ("Stop", "stop")
        case 1: return status == .waiting || status == .paused ? ("Resume", "play") : ("Pause", "pause")
        case 2: return ("Restart", "reset")
        default: return ("Abort", "close")
        }
    }

    func update(status: RecorderStatus, timer: String) {
        let changed = status != self.status || buttons[0].toolTip == nil
        if status != self.status { showConfirmation(false) }
        self.status = status
        if timer != timerText || changed {
            timerText = timer
            needsDisplay = true
        }
        buttons[2].isEnabled = status == .recording || status == .paused
        for (index, button) in buttons.enumerated() {
            button.setAccessibilityLabel(content(index).title)
            // Without labels the names show when the pointer rests on a button.
            button.toolTip = showLabels ? "" : content(index).title
            if changed { button.needsDisplay = true }
        }
        if changed { window?.invalidateCursorRects(for: self) }
    }

    /// Asks "Abort this recording?" in place of the buttons.
    func showConfirmation(_ show: Bool) {
        guard show != isConfirming else { return }
        isConfirming = show
        buttons.forEach { $0.isHidden = show }
        cancelButton.isHidden = !show
        confirmButton.isHidden = !show
        setFrameSize(NSSize(width: Self.width(showTimer: showTimer, showLabels: showLabels, confirming: show), height: Self.height))
        needsDisplay = true
        onResize?()
    }

    private var timerRect: NSRect { NSRect(x: 1, y: 1, width: showTimer ? Self.timerWidth : 0, height: 40) }
    private var canDrag: Bool { showTimer && !isConfirming && (status == .waiting || status == .paused) }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        // The glass behind the toolbar is its background.
        if isConfirming {
            Text.draw("Abort this recording?", in: NSRect(x: 11, y: 0, width: bounds.width - 190, height: bounds.height),
                      font: Theme.font(13, .semibold))
            return
        }
        guard showTimer else { return }
        theme.text.withAlphaComponent(0.07).setFill()
        roundedPath(timerRect, left: 11, right: 0).fill()
        let font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        let width = Text.width(timerText, font)
        // The dot and the time are centered together.
        let x = timerRect.midX - (8 + 9 + width) / 2
        (status == .recording ? RecorderColors.red : RecorderColors.goldenrod).setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - 4, width: 8, height: 8)).fill()
        Text.draw(timerText, in: NSRect(x: x + 17, y: 0, width: width + 2, height: bounds.height), font: font)
    }

    override func resetCursorRects() {
        if canDrag { addCursorRect(timerRect, cursor: .openHand) }
    }

    override func mouseDown(with event: NSEvent) {
        guard canDrag, timerRect.contains(location(of: event)) else { return }
        dragOrigin = NSEvent.mouseLocation
        onDrag?(nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard canDrag, let dragOrigin else { return }
        let now = NSEvent.mouseLocation
        // Downward is positive, as in the display's coordinates.
        onDrag?(CGSize(width: now.x - dragOrigin.x, height: dragOrigin.y - now.y))
    }

    override func mouseUp(with event: NSEvent) { dragOrigin = nil }
}

/// The outline and toolbar shown while recording.
@MainActor
final class RecordingOverlay {
    let toolbar: RecordingToolbarView
    /// In global points with the origin at the top left.
    private(set) var area: CGRect
    private let outline: RegionOutline
    private let bar: NSPanel
    private var dragStart = CGRect.zero

    init(area: CGRect, showTimer: Bool, showLabels: Bool) {
        self.area = area
        toolbar = RecordingToolbarView(showTimer: showTimer, showLabels: showLabels)
        outline = RegionOutline(area: area)
        bar = recorderPanel(NSRect(origin: .zero, size: toolbar.frame.size))
        bar.contentView = Glass.pane(radius: 12, content: toolbar)
        toolbar.onResize = { [unowned self] in place() }
        toolbar.onDrag = { [unowned self] offset in drag(offset) }
        place()
        outline.panel.orderFrontRegardless()
        bar.orderFrontRegardless()
    }

    private func place() {
        let rect = ScreenSpace.flip(area)
        let screen = NSScreen.screens.first { $0.frame.intersects(rect) }
        let size = toolbar.frame.size
        let origin = Self.toolbarOrigin(for: rect.insetBy(dx: -1, dy: -1), size: size, in: screen?.visibleFrame ?? rect,
                                        gap: 3 / (screen?.backingScaleFactor ?? 1))
        bar.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    /// Below the outline, or above it when it fits only there. Where it fits neither way, as when a
    /// whole display is recorded, it goes inside the bottom edge so that it can still be reached.
    nonisolated static func toolbarOrigin(for frame: NSRect, size: NSSize, in screen: NSRect, gap: CGFloat) -> NSPoint {
        var y = frame.minY - gap - size.height
        if y < screen.minY {
            y = frame.maxY + gap
            if y + size.height > screen.maxY { y = max(frame.minY, screen.minY) + 8 }
        }
        let x = min(max(frame.midX - size.width / 2, screen.minX), max(screen.minX, screen.maxX - size.width))
        return NSPoint(x: x.rounded(), y: y)
    }

    private func drag(_ offset: CGSize?) {
        guard let offset else { return dragStart = area }
        let moved = dragStart.offsetBy(dx: offset.width.rounded(), dy: offset.height.rounded())
        // The area stays whole on one display.
        guard NSScreen.screens.contains(where: { ScreenSpace.flip($0.frame).contains(moved) }) else { return }
        area = moved
        outline.move(to: moved)
        place()
    }

    /// Left out of the recording.
    var windowIDs: [CGWindowID] {
        [outline.panel, bar].filter { $0.windowNumber > 0 }.map { CGWindowID($0.windowNumber) }
    }

    func update(status: RecorderStatus, timer: String) {
        outline.view.color = status == .recording ? RecorderColors.red : RecorderColors.goldenrod
        toolbar.update(status: status, timer: timer)
    }

    func close() {
        outline.panel.orderOut(nil)
        bar.orderOut(nil)
    }
}

private final class StatusTarget: NSObject {
    var onClick: ((Bool) -> Void)?
    @objc func clicked() { onClick?(NSApp.currentEvent?.type == .rightMouseUp) }
}

/// The second menu bar icon ShareX shows while recording: a click starts or stops, and its menu
/// holds the toolbar's commands.
@MainActor
final class RecordingStatusItem {
    var onClick: (() -> Void)?
    var menu: (() -> [MenuEntry])?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let target = StatusTarget()

    init() {
        target.onClick = { [weak self] right in
            MainActor.assumeIsolated { self?.clicked(right) }
        }
        item.button?.target = target
        item.button?.action = #selector(StatusTarget.clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func clicked(_ right: Bool) {
        guard right else { onClick?(); return }
        guard let menu, let button = item.button, let window = button.window else { return }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        NativeMenu.shared.show(menu, at: NSPoint(x: rect.minX, y: rect.minY - 2))
    }

    /// Without a color the icon follows the menu bar.
    static func image(_ icon: String, color: NSColor?) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            Icon.draw(icon, in: rect.insetBy(dx: 1, dy: 1), color: color ?? .black)
            return true
        }
        image.isTemplate = color == nil
        return image
    }

    func show(_ icon: String, color: NSColor?, tooltip: String) {
        item.button?.image = Self.image(icon, color: color)
        item.button?.toolTip = tooltip
        item.button?.setAccessibilityLabel(tooltip)
    }

    func remove() { NSStatusBar.system.removeStatusItem(item) }
}
