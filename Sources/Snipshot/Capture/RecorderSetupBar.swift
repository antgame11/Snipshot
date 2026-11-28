// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's ScreenRecorderBarWindow: sources and options chosen before a recording starts. The camera
// overlay and mouse highlighter are not part of this port.

import AppKit
import AVFoundation
import SnipshotCore

enum MicrophoneDevices {
    static func list() -> [(id: String, name: String)] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.map { ($0.uniqueID, $0.localizedName) }
    }

    static var defaultName: String? { AVCaptureDevice.default(for: .audio)?.localizedName }

    static func isAvailable(_ selected: String) -> Bool {
        ScreenRecorder.microphoneSupported && (selected.isEmpty ? defaultName != nil : list().contains { $0.id == selected })
    }

    /// Titles and identifiers for a drop down. A disconnected choice stays selected.
    static func choices(selected: String, namingDefault: Bool = false) -> [(String, String)] {
        let name = namingDefault ? defaultName.map { " (\($0))" } ?? " (Unavailable microphone)" : ""
        var choices = [("Default microphone\(name)", "")]
        choices += list().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.map { ($0.name, $0.id) }
        if !choices.contains(where: { $0.1 == selected }) { choices.append(("Unavailable microphone", selected)) }
        return choices
    }
}

private final class GripView: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        Icon.draw("grip", in: NSRect(x: bounds.midX - 8, y: bounds.midY - 8, width: 16, height: 16), color: Theme.current.text)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

/// A slider drawn as ShareX's; by default from 0 to 400 in steps of five, for volumes.
final class VolumeSlider: FlippedView {
    private(set) var value: Double
    var onChange: ((Double) -> Void)?
    private static let thumb: CGFloat = 18
    private(set) var range: ClosedRange<Double>
    private let step: Double
    private let name: String

    init(value: Double, range: ClosedRange<Double> = 0...400, step: Double = 5, name: String = "Recording volume (%)") {
        self.range = range
        self.step = step
        self.name = name
        self.value = Self.snapped(value, range, step)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static func snapped(_ value: Double, _ range: ClosedRange<Double>, _ step: Double) -> Double {
        min(max((value / step).rounded() * step, range.lowerBound), range.upperBound)
    }

    /// Shows a value that was changed elsewhere.
    func show(_ new: Double, range: ClosedRange<Double>? = nil) {
        if let range { self.range = range }
        value = Self.snapped(new, self.range, step)
        needsDisplay = true
    }

    func set(_ new: Double) {
        let snapped = Self.snapped(new, range, step)
        guard snapped != value else { return }
        value = snapped
        needsDisplay = true
        onChange?(value)
    }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let x = Self.thumb / 2 + (bounds.width - Self.thumb) * (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        let track = NSRect(x: Self.thumb / 2, y: bounds.midY - 2, width: bounds.width - Self.thumb, height: 4)
        theme.controlHover.setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        theme.accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: x - track.minX, height: 4), xRadius: 2, yRadius: 2).fill()
        NSBezierPath(ovalIn: NSRect(x: x - Self.thumb / 2, y: bounds.midY - Self.thumb / 2, width: Self.thumb,
                                    height: Self.thumb)).fill()
    }

    private func drag(_ event: NSEvent) {
        let span = max(1, bounds.width - Self.thumb)
        set(range.lowerBound + Double((location(of: event).x - Self.thumb / 2) / span) * (range.upperBound - range.lowerBound))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        drag(event)
    }

    override func mouseDragged(with event: NSEvent) { drag(event) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: set(value - step)
        case 124, 126: set(value + step)
        case 116: set(value + step * 5)
        case 121: set(value - step * 5)
        default: super.keyDown(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityValue() -> Any? { value }
    override func accessibilityPerformIncrement() -> Bool { set(value + step); return true }
    override func accessibilityPerformDecrement() -> Bool { set(value - step); return true }
}

/// "Recording volume (%)" with its percentage and slider.
private final class VolumeControl: FormControl {
    private let slider: VolumeSlider

    init(get: @escaping () -> Double, set: @escaping (Double) -> Void) {
        slider = VolumeSlider(value: get() * 100)
        super.init(frame: .zero)
        slider.onChange = { [unowned self] value in
            set(value / 100)
            needsDisplay = true
        }
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func height(for width: CGFloat) -> CGFloat { 52 }

    override func layout() {
        super.layout()
        slider.frame = NSRect(x: 0, y: 24, width: bounds.width, height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        Text.draw("Recording volume (%)", in: NSRect(x: 0, y: 0, width: bounds.width - 60, height: 22))
        Text.draw("\(Int(slider.value))%", in: NSRect(x: bounds.width - 60, y: 0, width: 60, height: 22), alignment: .right)
    }
}

/// The device drop down with its refresh button.
private final class DeviceRow: FormControl {
    private let combo: Combo<String>
    private let refreshButton = RecorderButton()

    init(get: @escaping () -> String, set: @escaping (String) -> Void) {
        combo = Combo(width: 322, options: { MicrophoneDevices.choices(selected: get(), namingDefault: true) }, get: get, set: set)
        super.init(frame: .zero)
        combo.setAccessibilityLabel("Microphone")
        refreshButton.style = { .bordered }
        refreshButton.icon = { "refresh" }
        refreshButton.toolTip = "Refresh devices"
        refreshButton.setAccessibilityLabel("Refresh devices")
        refreshButton.action = { [unowned self] in changed() }
        addSubview(combo)
        addSubview(refreshButton)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func height(for width: CGFloat) -> CGFloat { 32 }

    override func layout() {
        super.layout()
        combo.frame = NSRect(x: 0, y: 1, width: bounds.width - 38, height: 30)
        combo.needsLayout = true
        refreshButton.frame = NSRect(x: bounds.width - 32, y: 1, width: 32, height: 28)
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        combo.refresh(active: isActive)
    }
}

/// The settings panel that opens under the bar.
private final class SetupPanel: FlippedView {
    let form = FormView()
    let closeButton = RecorderButton()
    private(set) var tabs: [RecorderButton] = []
    private(set) var selectedTab = 0
    private let title: String
    private let pages: [(title: String, controls: () -> [FormControl])]
    var onResize: (() -> Void)?

    init(title: String, pages: [(title: String, controls: () -> [FormControl])]) {
        self.title = title
        self.pages = pages
        super.init(frame: .zero)
        closeButton.style = { .close }
        closeButton.icon = { "close" }
        closeButton.toolTip = "Close"
        closeButton.setAccessibilityLabel("Close")
        addSubview(closeButton)
        addSubview(form)
        if pages.count > 1 {
            for (index, page) in pages.enumerated() {
                let tab = RecorderButton()
                tab.style = { .close }
                tab.title = { page.title }
                tab.setAccessibilityLabel(page.title)
                tab.action = { [unowned self] in select(index) }
                addSubview(tab)
                tabs.append(tab)
            }
        }
        form.set(pages[0].controls())
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func select(_ index: Int) {
        selectedTab = index
        form.set(pages[index].controls())
        needsDisplay = true
        onResize?()
    }

    private var formTop: CGFloat { tabs.isEmpty ? 48 : 88 }

    func height(for width: CGFloat) -> CGFloat { formTop + form.arrange(width: width - 24) + 12 }

    func arrange(width: CGFloat) {
        closeButton.frame = NSRect(x: width - 40, y: 10, width: 28, height: 28)
        var x: CGFloat = 12
        for tab in tabs {
            tab.frame = NSRect(x: x, y: 46, width: tab.contentWidth + 20, height: 32)
            x += tab.frame.width + 4
        }
        let height = form.arrange(width: width - 24)
        form.frame = NSRect(x: 12, y: formTop, width: width - 24, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        theme.panel.setFill()
        path.fill()
        theme.border.setStroke()
        path.stroke()
        Text.draw(title, in: NSRect(x: 12, y: 10, width: bounds.width - 60, height: 28), font: Theme.font(13, .semibold))
        if tabs.indices.contains(selectedTab) {
            let tab = tabs[selectedTab].frame
            theme.accent.setFill()
            NSRect(x: tab.minX + 6, y: tab.maxY + 1, width: tab.width - 12, height: 2).fill()
        }
    }
}

final class RecorderSetupView: FlippedView {
    private(set) var draft: RecordingOptions { didSet { if draft != oldValue { needsDisplay = true } } }
    let gif: Bool
    var onRecord: (() -> Void)?
    var onCancel: (() -> Void)?
    var onResize: (() -> Void)?
    /// The bar's buttons by name; the arrows beside sources are named "... options".
    private(set) var buttons: [String: RecorderButton] = [:]
    private var toolbar: [NSView] = []
    private var toolbarWidth: CGFloat = 0
    private var panel: SetupPanel?
    private(set) var activePanel: String?
    private(set) var errorMessage: String?

    init(options: RecordingOptions, gif: Bool) {
        draft = options
        self.gif = gif
        super.init(frame: .zero)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    private func property<Value: Equatable>(_ path: WritableKeyPath<RecordingOptions, Value>) -> Property<Value> {
        Property(get: { [unowned self] in draft[keyPath: path] }, set: { [unowned self] in draft[keyPath: path] = $0 })
    }

    // MARK: Toolbar

    private func button(_ name: String, icon: @escaping () -> String, on: (() -> Bool)? = nil,
                        style: (() -> RecorderButton.Style)? = nil, action: @escaping () -> Void) -> RecorderButton {
        let button = RecorderButton()
        button.icon = icon
        if draft.showButtonLabels {
            button.title = { name }
            if let on { button.detail = { on() ? "On" : "Off" } }
        }
        button.style = style ?? { on?() == true ? .checked : .bordered }
        button.toolTip = name
        button.setAccessibilityLabel(name)
        button.action = action
        buttons[name] = button
        return button
    }

    static func delayName(_ seconds: Double) -> String {
        if seconds == 1 { return "1 second" }
        return "\(seconds == seconds.rounded() ? String(Int(seconds)) : String(format: "%.2g", seconds)) seconds"
    }

    private func rebuild() {
        toolbar.forEach { $0.removeFromSuperview() }
        toolbar = []
        buttons = [:]
        var x: CGFloat = 3

        func add(_ view: NSView, width: CGFloat, height: CGFloat = 36) {
            view.frame = NSRect(x: x, y: 5 + (36 - height) / 2, width: width, height: height)
            addSubview(view)
            toolbar.append(view)
            x += width
        }
        /// A button with ShareX's margin around it.
        func place(_ button: RecorderButton) {
            x += 3
            add(button, width: max(36, button.contentWidth + 20))
            x += 3
        }
        /// A toggle joined to an arrow that opens its options.
        func split(_ toggle: RecorderButton, _ name: String, open: @escaping (NSView) -> Void) {
            let arrow = RecorderButton()
            arrow.style = { .bordered }
            arrow.icon = { "chevron-down" }
            arrow.toolTip = "\(name) options"
            arrow.setAccessibilityLabel("\(name) options")
            buttons["\(name) options"] = arrow
            arrow.action = { [unowned arrow] in open(arrow) }
            toggle.rightRadius = 0
            toggle.leftRadius = 5
            arrow.leftRadius = 0
            arrow.rightRadius = 5
            x += 3
            add(toggle, width: max(36, toggle.contentWidth + 20))
            add(arrow, width: 30)
            x += 3
        }

        add(GripView(frame: .zero), width: 24)

        let record = button("Record", icon: { "circle" }, style: { .record }) { [unowned self] in onRecord?() }
        place(record)

        let delay = button("Start delay", icon: { [unowned self] in draft.startDelayEnabled ? "timer" : "timer-off" },
                           on: { [unowned self] in draft.startDelayEnabled }) { [unowned self] in
            draft.startDelayEnabled.toggle()
            rebuild()
        }
        delay.toolTip = "Start delay\n" + (draft.startDelayEnabled ? Self.delayName(draft.startDelay) : "Off")
        split(delay, "Start delay") { [unowned self] arrow in showDelays(below: arrow) }

        if !gif {
            let system = button("System audio", icon: { [unowned self] in draft.systemAudio ? "volume" : "mute" },
                                on: { [unowned self] in draft.systemAudio }) { [unowned self] in
                draft.systemAudio.toggle()
                rebuild()
            }
            split(system, "System audio") { [unowned self] _ in showPanel("System audio") }

            let available = MicrophoneDevices.isAvailable(draft.microphoneDevice)
            let microphone = button("Microphone", icon: { [unowned self] in draft.microphone ? "microphone" : "microphone-off" },
                                    on: { [unowned self] in draft.microphone }) { [unowned self] in
                draft.microphone.toggle()
                rebuild()
            }
            let selected = draft.microphoneDevice
            microphone.toolTip = "Microphone\n"
                + (MicrophoneDevices.choices(selected: selected).first { $0.1 == selected }?.0 ?? "Unavailable microphone")
            microphone.isEnabled = draft.microphone || available
            split(microphone, "Microphone") { [unowned self] _ in showPanel("Microphone") }
        }

        place(button("Cursor", icon: { "pointer" }, on: { [unowned self] in draft.showCursor }) { [unowned self] in
            draft.showCursor.toggle()
            rebuild()
        })
        place(button("Options", icon: { "settings" }) { [unowned self] in showPanel("Options") })

        let cancel = RecorderButton()
        cancel.style = { .close }
        cancel.icon = { "close" }
        cancel.toolTip = "Cancel"
        cancel.setAccessibilityLabel("Cancel")
        cancel.action = { [unowned self] in onCancel?() }
        buttons["Cancel"] = cancel
        x += 3
        add(cancel, width: 28, height: 28)
        x += 3
        toolbarWidth = x + 3
        validate()
    }

    /// Recording needs every source that is on to be there.
    @discardableResult
    func validate() -> Bool {
        let missing = !gif && draft.microphone && !MicrophoneDevices.isAvailable(draft.microphoneDevice)
        errorMessage = missing ? "Unavailable microphone" : nil
        buttons["Record"]?.isEnabled = !missing
        resize()
        return !missing
    }

    private func resize() {
        let width = panel == nil ? toolbarWidth : max(toolbarWidth, 390)
        var height: CGFloat = 46
        if errorMessage != nil { height += 24 }
        if let panel {
            let panelHeight = panel.height(for: width - 6)
            panel.frame = NSRect(x: 3, y: height + 3, width: width - 6, height: panelHeight)
            panel.arrange(width: width - 6)
            height += panelHeight + 6
        }
        setFrameSize(NSSize(width: width, height: height))
        needsDisplay = true
        onResize?()
    }

    private func showDelays(below arrow: NSView) {
        closePanel()
        guard let window else { return }
        let rect = window.convertToScreen(arrow.convert(arrow.bounds, to: nil))
        NativeMenu.shared.show({ [weak self] in
            (1...5).map { seconds in
                MenuEntry(title: Self.delayName(Double(seconds)), isChecked: self?.draft.startDelay == Double(seconds), toggle: .radio,
                          action: {
                    self?.draft.startDelay = Double(seconds)
                    self?.rebuild()
                })
            }
        }, at: NSPoint(x: rect.minX - 36, y: rect.minY - 2))
    }

    // MARK: Panels

    func showPanel(_ name: String) {
        if activePanel == name { return closePanel() }
        panel?.removeFromSuperview()
        let panel: SetupPanel
        switch name {
        case "Options": panel = SetupPanel(title: name, pages: [("Recording", recordingPage), ("Bar", barPage)])
        case "Microphone": panel = SetupPanel(title: name, pages: [(name, { [unowned self] in
            [DeviceRow(get: property(\.microphoneDevice).get, set: { [unowned self] id in
                draft.microphoneDevice = id
                rebuild()
            }), VolumeControl(get: property(\.microphoneGain).get, set: property(\.microphoneGain).set)]
        })])
        default: panel = SetupPanel(title: name, pages: [(name, { [unowned self] in
            [VolumeControl(get: property(\.systemAudioGain).get, set: property(\.systemAudioGain).set)]
        })])
        }
        panel.closeButton.action = { [unowned self] in closePanel() }
        panel.onResize = { [unowned self] in resize() }
        self.panel = panel
        activePanel = name
        addSubview(panel)
        resize()
    }

    func closePanel() {
        guard panel != nil else { return }
        // A text box being edited gives its value up first.
        window?.makeFirstResponder(self)
        panel?.removeFromSuperview()
        panel = nil
        activePanel = nil
        resize()
    }

    private func recordingPage() -> [FormControl] {
        /// Number boxes sit at the right edge of the panel.
        func number(_ label: String, _ path: WritableKeyPath<RecordingOptions, Int>, _ range: ClosedRange<Int>,
                    step: Int = 1) -> FormControl {
            let value = property(path)
            return Row(label, NumberInput(range, step: step, get: value.get, set: value.set), labelWidth: 230)
        }
        var controls: [FormControl] = gif
            ? [number("GIF FPS:", \.gifFramesPerSecond, 1...30)]
            : [number("Screen recording FPS:", \.framesPerSecond, 1...120),
               number("Video bitrate (kbps):", \.bitrate, 100...200_000, step: 100)]
        let fixed = property(\.fixedDurationEnabled)
        let duration = property(\.fixedDuration)
        controls.append(fixed.check("Use fixed duration"))
        controls.append(Row("Duration (seconds):", NumberInput(0.1...86400, step: 0.1, get: duration.get, set: duration.set),
                            labelWidth: 230).enabled(when: fixed.get))
        return controls
    }

    private func barPage() -> [FormControl] {
        let labels = property(\.showButtonLabels)
        return [property(\.showBar).check("Show recorder bar before recording"),
                property(\.showTimer).check("Show recording timer"),
                Check("Show recording toolbar button labels", get: labels.get, set: { [unowned self] value in
                    labels.set(value)
                    rebuild()
                })]
    }

    // MARK: Drawing and keys

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        // The glass behind the bar is its background.
        if let errorMessage {
            Text.draw(errorMessage, in: NSRect(x: 10, y: 46, width: bounds.width - 20, height: 20), color: theme.error)
        }
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    private func escape() {
        if panel != nil { closePanel() } else { onCancel?() }
    }

    override func cancelOperation(_ sender: Any?) { escape() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { escape() } else { super.keyDown(with: event) }
    }
}

/// The bar on screen, with the outline of what will be recorded.
@MainActor
final class RecorderSetupBar {
    let view: RecorderSetupView
    private let area: CGRect
    private var window: NSPanel?
    private var outline: RegionOutline?
    private var observer: NSObjectProtocol?
    private var completion: ((Bool, RecordingOptions) -> Void)?

    init(area: CGRect, options: RecordingOptions, gif: Bool) {
        self.area = area
        view = RecorderSetupView(options: options, gif: gif)
        view.onRecord = { [weak self] in self?.requestRecord() }
        view.onCancel = { [weak self] in self?.cancel() }
    }

    /// `done` gets whether to record, and the settings as left.
    func show(done: @escaping (Bool, RecordingOptions) -> Void) {
        completion = done
        let outline = RegionOutline(area: area)
        outline.panel.orderFrontRegardless()
        self.outline = outline

        let rect = ScreenSpace.flip(area)
        let visible = (NSScreen.screens.first { $0.frame.intersects(rect) } ?? NSScreen.main)?.visibleFrame ?? rect
        let size = view.frame.size
        // Above the area, or just inside its top edge when that is at the top of the screen.
        var y = rect.maxY + 8
        if y + size.height > visible.maxY { y = min(rect.maxY, visible.maxY) - 8 - size.height }
        let part = rect.intersection(visible)
        let center = part.isNull ? visible.midX : part.midX
        let window = recorderPanel(Self.clamped(NSRect(x: center - size.width / 2, y: y, width: size.width, height: size.height),
                                                in: visible), key: true)
        window.hasShadow = true
        window.contentView = Glass.pane(radius: 14, content: view)
        view.onResize = { [weak self] in self?.resize() }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.view.closePanel() }
        }
    }

    nonisolated static func clamped(_ frame: NSRect, in screen: NSRect) -> NSRect {
        var result = frame
        result.origin.x = min(max(result.minX, screen.minX), max(screen.minX, screen.maxX - result.width)).rounded()
        result.origin.y = min(max(result.minY, screen.minY), screen.maxY - result.height).rounded()
        return result
    }

    /// The bar keeps its top left corner as panels open and close.
    private func resize() {
        guard let window, window.frame.size != view.frame.size else { return }
        let size = view.frame.size
        let frame = NSRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: size.width, height: size.height)
        window.setFrame(Self.clamped(frame, in: window.screen?.visibleFrame ?? frame), display: true)
    }

    func requestRecord() {
        if view.validate() { finish(true) }
    }

    func cancel() { finish(false) }

    private func finish(_ record: Bool) {
        guard let completion else { return }
        self.completion = nil
        // A number still being typed is taken.
        window?.makeFirstResponder(view)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        NativeMenu.shared.close()
        window?.orderOut(nil)
        outline?.panel.orderOut(nil)
        window = nil
        outline = nil
        completion(record, view.draft)
    }
}
