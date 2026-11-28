// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// What ShareX's settings are made of: groups, options, drop downs, text and number boxes and lists.
// Settings windows show them as native forms (SettingsForm.swift). The smaller panels elsewhere
// show the same objects as the system's AppKit controls.

import AppKit
import SnipshotCore

/// Gives a system control a closure to run.
final class ActionTarget: NSObject {
    var action: (() -> Void)?
    @objc func run() { action?() }
}

/// A control that stacks in a form. It reads its value again when `refresh` is called.
class FormControl: FlippedView {
    var enabledWhen: (() -> Bool)?
    private(set) var isActive = true

    func height(for width: CGFloat) -> CGFloat { 30 }

    /// Adds a condition the control needs besides its own.
    func alsoEnabled(when condition: (() -> Bool)?) {
        guard let condition else { return }
        let own = enabledWhen
        enabledWhen = { condition() && (own?() ?? true) }
    }

    /// Set where the control is shown inside a SwiftUI form, which then hears of its changes.
    var onChanged: (() -> Void)?

    func refresh(active: Bool) {
        isActive = active && (enabledWhen?() ?? true)
        alphaValue = isActive || !active ? 1 : 0.45
        needsDisplay = true
    }

    /// Tells the enclosing form that a value changed.
    func changed() {
        if let onChanged { return onChanged() }
        var view = superview
        while let current = view {
            if let form = current as? FormView {
                form.valueChanged()
                return
            }
            view = current.superview
        }
    }

    @discardableResult
    func enabled(when condition: @escaping () -> Bool) -> Self {
        enabledWhen = condition
        return self
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isActive ? super.hitTest(point) : nil }
}

/// A stack of controls with ShareX's page spacing.
final class FormView: FlippedView {
    private(set) var controls: [FormControl] = []
    var onChange: (() -> Void)?
    var inset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

    func set(_ controls: [FormControl]) {
        self.controls.forEach { $0.removeFromSuperview() }
        self.controls = controls
        controls.forEach { addSubview($0) }
        refresh()
    }

    func valueChanged() {
        onChange?()
        refresh()
    }

    func refresh() {
        controls.forEach { $0.refresh(active: true) }
        arrange(width: bounds.width)
    }

    @discardableResult
    func arrange(width: CGFloat) -> CGFloat {
        var y = inset.top
        let inner = width - inset.left - inset.right
        for control in controls {
            let height = control.height(for: inner)
            control.frame = NSRect(x: inset.left, y: y, width: inner, height: height)
            control.needsLayout = true
            control.layoutSubtreeIfNeeded()
            y += height + 4
        }
        return y + inset.bottom
    }

    override func layout() {
        super.layout()
        arrange(width: bounds.width)
    }
}

/// A titled group of options. A card holding titled cards only gathers them: each of those is a
/// group of its own.
final class Card: FormControl {
    let title: String
    private(set) var children: [FormControl] = []
    /// Whether the card holds groups rather than being one.
    let isWrapper: Bool

    init(_ title: String = "", _ children: [FormControl]) {
        self.title = title
        let rows = Self.flattened(children)
        isWrapper = rows.contains { $0 is Card }
        super.init(frame: .zero)
        if isWrapper {
            // Rows between the titled cards make groups of their own.
            var loose: [FormControl] = []
            func gather() {
                if !loose.isEmpty { self.children.append(Card("", loose)) }
                loose = []
            }
            for row in rows {
                if row is Card {
                    gather()
                    self.children.append(row)
                } else {
                    loose.append(row)
                }
            }
            gather()
        } else {
            self.children = rows
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A group is a single column, so untitled cards and columns give up their rows to it, along
    /// with the conditions they had.
    private static func flattened(_ controls: [FormControl]) -> [FormControl] {
        controls.flatMap { control -> [FormControl] in
            let inner: [FormControl]
            if let card = control as? Card, card.title.isEmpty {
                inner = card.children
            } else if let columns = control as? Columns {
                inner = flattened(columns.children)
            } else {
                return [control]
            }
            inner.forEach {
                $0.removeFromSuperview()
                $0.alsoEnabled(when: control.enabledWhen)
            }
            return inner
        }
    }
}

/// Wrapped explanatory text, which may change as values do.
final class Hint: FormControl {
    private let text: () -> String
    private let size: CGFloat

    var value: String { text() }

    init(_ text: @escaping @autoclosure () -> String, size: CGFloat = 12) {
        self.text = text
        self.size = size
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var attributes: [NSAttributedString.Key: Any] {
        Text.attributes(Theme.font(size), Theme.current.text.withAlphaComponent(0.65), truncate: false)
    }

    override func height(for width: CGFloat) -> CGFloat {
        let value = text()
        if value.isEmpty { return 0 }
        let rect = (value as NSString).boundingRect(with: NSSize(width: width, height: 10_000),
                                                    options: [.usesLineFragmentOrigin], attributes: attributes)
        return ceil(rect.height) + 8
    }

    override func draw(_ dirtyRect: NSRect) {
        (text() as NSString).draw(with: bounds.insetBy(dx: 0, dy: 4), options: [.usesLineFragmentOrigin], attributes: attributes)
    }
}

/// An option that is on or off.
final class Check: FormControl {
    let title: String
    private let get: () -> Bool
    private let set: (Bool) -> Void
    private var button: NSButton!

    init(_ title: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) {
        self.title = title
        self.get = get
        self.set = set
        super.init(frame: .zero)
        button = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggled))
        button.font = Theme.font()
        button.lineBreakMode = .byTruncatingTail
        button.state = get() ? .on : .off
        addSubview(button)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var isOn: Bool { self.get() }

    func choose(_ on: Bool) {
        set(on)
        changed()
    }

    override func height(for width: CGFloat) -> CGFloat { 26 }

    @objc private func toggled() { choose(button.state == .on) }

    override func layout() {
        super.layout()
        let size = button.fittingSize
        button.frame = NSRect(x: 0, y: ((bounds.height - size.height) / 2).rounded(), width: min(size.width, bounds.width),
                              height: size.height)
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        button.state = get() ? .on : .off
        button.isEnabled = isActive
        // The button dims itself.
        alphaValue = 1
    }

    override func accessibilityPerformPress() -> Bool {
        button.performClick(nil)
        return true
    }
}

/// A label with a control to its right.
final class Row: FormControl {
    let label: String
    let control: FormControl
    private let labelWidth: CGFloat

    init(_ label: String, _ control: FormControl, labelWidth: CGFloat = 200) {
        self.label = label
        self.control = control
        self.labelWidth = labelWidth
        super.init(frame: .zero)
        control.setAccessibilityLabel(label)
        addSubview(control)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func height(for width: CGFloat) -> CGFloat { max(30, control.height(for: width - labelWidth)) }

    override func layout() {
        super.layout()
        control.frame = NSRect(x: labelWidth, y: 0, width: max(0, bounds.width - labelWidth), height: bounds.height)
        control.needsLayout = true
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        control.refresh(active: isActive)
    }

    override func draw(_ dirtyRect: NSRect) {
        Text.draw(label, in: NSRect(x: 0, y: 0, width: labelWidth - 8, height: 30))
    }
}

/// A drop down seen as its choices.
protocol ChoiceControl: FormControl {
    var titles: [String] { get }
    var chosen: Int? { get }
    func choose(_ index: Int)
}

/// A drop down list.
final class Combo<Value: Equatable>: FormControl, ChoiceControl {
    private let options: () -> [(String, Value)]
    private let get: () -> Value
    private let set: (Value) -> Void
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let target = ActionTarget()
    private let width: CGFloat

    init(width: CGFloat = 270, options: @escaping () -> [(String, Value)], get: @escaping () -> Value,
         set: @escaping (Value) -> Void) {
        self.options = options
        self.get = get
        self.set = set
        self.width = width
        super.init(frame: .zero)
        popup.font = Theme.font()
        popup.target = target
        popup.action = #selector(ActionTarget.run)
        target.action = { [unowned self] in choose(popup.indexOfSelectedItem) }
        addSubview(popup)
        reload()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var titles: [String] { options().map(\.0) }

    var chosen: Int? {
        let current = get()
        return options().firstIndex { $0.1 == current }
    }

    func choose(_ index: Int) {
        let choices = options()
        guard choices.indices.contains(index) else { return }
        set(choices[index].1)
        changed()
    }

    private func reload() {
        let choices = options(), current = get()
        let menu = NSMenu()
        // Added to the menu directly, since a pop up button drops items whose titles repeat.
        for (title, _) in choices { menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: "")) }
        popup.menu = menu
        if let index = choices.firstIndex(where: { $0.1 == current }) {
            popup.selectItem(at: index)
        } else {
            popup.select(nil)
        }
    }

    override func setAccessibilityLabel(_ accessibilityLabel: String?) {
        super.setAccessibilityLabel(accessibilityLabel)
        popup.setAccessibilityLabel(accessibilityLabel)
    }

    override func layout() {
        super.layout()
        popup.frame = NSRect(x: 0, y: 2, width: min(width, bounds.width), height: 26)
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        reload()
        popup.isEnabled = isActive
        alphaValue = 1
    }
}

extension Combo where Value: Titled {
    /// A drop down of every case of a setting.
    static func all(get: @escaping () -> Value, set: @escaping (Value) -> Void) -> Combo<Value> {
        Combo(options: { Value.allCases.map { ($0.title, $0) } }, get: get, set: set)
    }
}

/// A single or multiple line text box.
final class Input: FormControl, NSTextFieldDelegate, NSTextViewDelegate {
    private let get: () -> String
    private let set: (String) -> Void
    private var field: NSTextField?
    private var textView: NSTextView?
    private var scroll: NSScrollView?
    let lines: Int
    let isSecure: Bool
    let placeholder: String
    private let maximumWidth: CGFloat

    init(secure: Bool = false, lines: Int = 1, placeholder: String = "", width: CGFloat = 2000,
         get: @escaping () -> String, set: @escaping (String) -> Void) {
        self.get = get
        self.set = set
        self.lines = lines
        isSecure = secure
        self.placeholder = placeholder
        maximumWidth = width
        super.init(frame: .zero)
        if lines > 1 {
            let scroll = NSScrollView()
            scroll.borderType = .bezelBorder
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            let view = NSTextView()
            view.isRichText = false
            view.allowsUndo = true
            view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.autoresizingMask = [.width]
            view.isVerticallyResizable = true
            view.delegate = self
            view.string = get()
            scroll.documentView = view
            addSubview(scroll)
            textView = view
            self.scroll = scroll
        } else {
            let field: NSTextField = secure ? NSSecureTextField() : NSTextField()
            field.bezelStyle = .roundedBezel
            field.isBezeled = true
            field.font = Theme.font()
            field.placeholderString = placeholder
            field.lineBreakMode = .byTruncatingTail
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.stringValue = get()
            field.delegate = self
            addSubview(field)
            self.field = field
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func height(for width: CGFloat) -> CGFloat { lines > 1 ? CGFloat(lines) * 17 + 14 : 30 }

    var text: String { self.get() }

    func enter(_ value: String) {
        set(value)
        changed()
    }

    private var box: NSRect { NSRect(x: 0, y: 1, width: min(bounds.width, maximumWidth), height: bounds.height - 2) }

    override func layout() {
        super.layout()
        field?.frame = NSRect(x: 0, y: box.midY - 12, width: box.width, height: 24)
        scroll?.frame = box.insetBy(dx: 0, dy: 1)
        textView?.setFrameSize(NSSize(width: box.width - 4, height: max(textView?.frame.height ?? 0, box.height - 6)))
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        let value = get()
        if let field {
            field.isEnabled = isActive
            field.textColor = Theme.current.text
            // Leave a box being typed in alone.
            if field.currentEditor() == nil, field.stringValue != value { field.stringValue = value }
        }
        if let textView {
            textView.isEditable = isActive
            textView.textColor = Theme.current.text
            textView.insertionPointColor = Theme.current.text
            if window?.firstResponder !== textView, textView.string != value { textView.string = value }
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field else { return }
        set(field.stringValue)
        changed()
    }

    func textDidChange(_ notification: Notification) {
        guard let textView else { return }
        set(textView.string)
        changed()
    }
}

/// A whole number with up and down buttons.
final class NumberInput: FormControl, NSTextFieldDelegate {
    private let get: () -> Double
    private let set: (Double) -> Void
    private let range: ClosedRange<Double>
    private let step: Double
    /// Whether tenths can be entered.
    private let decimals: Bool
    private let field = NSTextField()
    private let stepper = NSStepper()
    private let target = ActionTarget()

    convenience init(_ range: ClosedRange<Int>, step: Int = 1, get: @escaping () -> Int, set: @escaping (Int) -> Void) {
        self.init(range: Double(range.lowerBound)...Double(range.upperBound), step: Double(step), decimals: false,
                  get: { Double(get()) }, set: { set(Int($0)) })
    }

    convenience init(_ range: ClosedRange<Double>, step: Double, get: @escaping () -> Double, set: @escaping (Double) -> Void) {
        self.init(range: range, step: step, decimals: true, get: get, set: set)
    }

    private init(range: ClosedRange<Double>, step: Double, decimals: Bool, get: @escaping () -> Double,
                 set: @escaping (Double) -> Void) {
        self.range = range
        self.step = step
        self.decimals = decimals
        self.get = get
        self.set = set
        super.init(frame: .zero)
        field.bezelStyle = .roundedBezel
        field.font = Theme.font()
        field.stringValue = text(get())
        field.delegate = self
        addSubview(field)
        stepper.minValue = range.lowerBound
        stepper.maxValue = range.upperBound
        stepper.increment = step
        stepper.valueWraps = false
        stepper.doubleValue = get()
        stepper.target = target
        stepper.action = #selector(ActionTarget.run)
        target.action = { [unowned self] in apply(stepper.doubleValue) }
        addSubview(stepper)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var text: String { text(self.get()) }

    /// Takes what is being typed as soon as it is a number in range.
    func type(_ typed: String) {
        if let value = parse(typed), range.contains(value) {
            set(value)
            changed()
        }
    }

    /// Takes what was typed when the box is left, brought into range.
    func finish(_ typed: String) { apply(parse(typed) ?? get()) }

    func step(by direction: Int) { apply(get() + Double(direction) * step) }

    private func text(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func parse(_ text: String) -> Double? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        if !decimals { return Int(typed).map(Double.init) }
        return Double(typed.replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? $0 : nil }
    }

    private func apply(_ value: Double) {
        // Steps of a tenth must not drift.
        let rounded = decimals ? (value * 10).rounded() / 10 : value
        let clamped = min(max(rounded, range.lowerBound), range.upperBound)
        set(clamped)
        field.stringValue = text(clamped)
        stepper.doubleValue = clamped
        changed()
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 0, y: 3, width: 84, height: 24)
        stepper.frame = NSRect(x: 90, y: 1, width: 19, height: 28)
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        field.isEnabled = isActive
        field.textColor = Theme.current.text
        if field.currentEditor() == nil { field.stringValue = text(get()) }
        stepper.isEnabled = isActive
        stepper.doubleValue = get()
    }

    func controlTextDidChange(_ notification: Notification) { type(field.stringValue) }

    func controlTextDidEndEditing(_ notification: Notification) { finish(field.stringValue) }
}

/// A row of push buttons.
final class Buttons: FormControl {
    struct Button {
        var title: String
        var enabled: () -> Bool
        var action: () -> Void
        init(_ title: String, enabled: @escaping () -> Bool = { true }, action: @escaping () -> Void) {
            self.title = title
            self.enabled = enabled
            self.action = action
        }
    }

    let buttons: [Button]
    private var views: [NSButton] = []
    private var targets: [ActionTarget] = []

    init(_ buttons: [Button]) {
        self.buttons = buttons
        super.init(frame: .zero)
        for item in buttons {
            let target = ActionTarget()
            let view = NSButton(title: item.title, target: target, action: #selector(ActionTarget.run))
            view.setAccessibilityLabel(item.title)
            view.font = Theme.font()
            view.isEnabled = item.enabled()
            let index = views.count
            target.action = { [unowned self] in press(index) }
            views.append(view)
            targets.append(target)
            addSubview(view)
        }
    }

    convenience init(_ title: String, action: @escaping () -> Void) {
        self.init([Button(title, action: action)])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func press(_ index: Int) {
        guard buttons.indices.contains(index), buttons[index].enabled() else { return }
        buttons[index].action()
        changed()
    }

    private func frames(_ width: CGFloat) -> [NSRect] {
        var x: CGFloat = 0, y: CGFloat = 2
        return views.map { view in
            let w = view.fittingSize.width + 4
            if x > 0, x + w > width {
                x = 0
                y += 36
            }
            defer { x += w + 8 }
            return NSRect(x: x, y: y, width: w, height: 30)
        }
    }

    override func height(for width: CGFloat) -> CGFloat { (frames(width).last?.maxY ?? 32) + 3 }

    override func layout() {
        super.layout()
        for (view, frame) in zip(views, frames(bounds.width)) { view.frame = frame }
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        for (view, item) in zip(views, buttons) { view.isEnabled = isActive && item.enabled() }
        alphaValue = 1
    }
}

/// A list with one selected row and, optionally, a check box on each.
final class ListControl: FormControl {
    let rows: () -> [String]
    let selected: () -> Int
    let select: (Int) -> Void
    var checked: ((Int) -> Bool)?
    var toggle: ((Int) -> Void)?
    var doubleClick: (() -> Void)?
    let listHeight: CGFloat

    init(height: CGFloat = 160, rows: @escaping () -> [String], selected: @escaping () -> Int,
         select: @escaping (Int) -> Void) {
        listHeight = height
        self.rows = rows
        self.selected = selected
        self.select = select
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// Controls side by side, each with an equal share of the width.
final class Columns: FormControl {
    let children: [FormControl]

    init(_ children: [FormControl]) {
        self.children = children
        super.init(frame: .zero)
        children.forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func childWidth(_ width: CGFloat) -> CGFloat { (width - CGFloat(children.count - 1) * 8) / CGFloat(children.count) }

    override func height(for width: CGFloat) -> CGFloat { children.map { $0.height(for: childWidth(width)) }.max() ?? 0 }

    override func layout() {
        super.layout()
        let width = childWidth(bounds.width)
        for (index, child) in children.enumerated() {
            child.frame = NSRect(x: CGFloat(index) * (width + 8), y: 0, width: width, height: child.height(for: width))
            child.needsLayout = true
            child.layoutSubtreeIfNeeded()
        }
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        children.forEach { $0.refresh(active: isActive) }
    }
}

/// A binding to a property of an object, for building controls briefly.
@MainActor
struct Property<Value> {
    let get: () -> Value
    let set: (Value) -> Void

    init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        self.get = get
        self.set = set
    }

    init<Root: AnyObject>(_ root: Root, _ path: ReferenceWritableKeyPath<Root, Value>) {
        get = { root[keyPath: path] }
        set = { root[keyPath: path] = $0 }
    }

    /// The property found at `path` inside this one.
    func at<Child>(_ path: WritableKeyPath<Value, Child>) -> Property<Child> {
        Property<Child>(get: { get()[keyPath: path] }, set: { value in
            var whole = get()
            whole[keyPath: path] = value
            set(whole)
        })
    }
}

@MainActor
extension Property where Value == Bool {
    func check(_ title: String) -> Check { Check(title, get: get, set: set) }
}

@MainActor
extension Property where Value == String {
    func input(_ label: String, secure: Bool = false, lines: Int = 1, placeholder: String = "") -> FormControl {
        Row(label, Input(secure: secure, lines: lines, placeholder: placeholder, get: get, set: set))
    }
}

@MainActor
extension Property where Value == Int {
    func number(_ label: String, _ range: ClosedRange<Int>, step: Int = 1) -> FormControl {
        Row(label, NumberInput(range, step: step, get: get, set: set))
    }
}

@MainActor
extension Property where Value: Titled {
    func combo(_ label: String) -> FormControl { Row(label, Combo<Value>.all(get: get, set: set)) }
}
