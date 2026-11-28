// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Settings shown the way System Settings shows them: SwiftUI's grouped form, with its own switches,
// pop up menus and fields, beside a sidebar of pages.
//
// The pages are described by the objects in Form.swift. A view here reads an object's value each
// time it is drawn, and every change draws the page again.
//
// SwiftUI's State macro needs a compiler plug-in that Apple's Command Line Tools leave out, so a
// view keeps what it must in a StateObject. SwiftUI's Text is written in full, as the app has a
// Text of its own.

import AppKit
import SwiftUI

/// What a settings window shows.
@MainActor
final class SettingsModel: ObservableObject {
    /// Raised to draw the page again.
    @Published var revision = 0
    @Published var pages: [SettingsPage] = []
    /// The page highlighted in the sidebar. Not published: the sidebar changes it while SwiftUI is
    /// drawing, when nothing may be announced, and raising `revision` redraws for it.
    var selected = ""
    private(set) var controls: [FormControl] = []
    var onChange: (() -> Void)?
    var onSelect: ((String) -> Void)?

    /// A page was picked in the sidebar. The highlight is there already; the page follows on the
    /// next turn of the run loop.
    func pick(_ id: String) {
        guard id != selected else { return }
        selected = id
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { self?.onSelect?(id) }
        }
    }

    func show(_ controls: [FormControl]) {
        self.controls = controls
        controls.forEach(adopt)
        revision += 1
    }

    /// Hears of changes from a control and everything inside it.
    private func adopt(_ control: FormControl) {
        control.onChanged = { [weak self] in self?.changed() }
        Self.parts(of: control).forEach(adopt)
    }

    private func changed() {
        onChange?()
        revision += 1
    }

    static func parts(of control: FormControl) -> [FormControl] {
        switch control {
        case let card as Card: return card.children
        case let row as Row: return [row.control]
        case let row as HotkeyRow: return row.controls.map(\.0)
        default: return []
        }
    }
}

/// A control with whether it can be used, as its own condition and those around it say.
private struct FormItem: Identifiable {
    let control: FormControl
    let isEnabled: Bool
    var id: ObjectIdentifier { ObjectIdentifier(control) }

    init(_ control: FormControl, within enabled: Bool) {
        self.control = control
        isEnabled = enabled && (control.enabledWhen?() ?? true)
    }
}

private struct FormGroup: Identifiable {
    let id: Int
    let title: String
    let items: [FormItem]

    /// A page's cards as the groups of a form. Controls outside any card make a group between them.
    @MainActor static func groups(_ controls: [FormControl]) -> [FormGroup] {
        var result: [FormGroup] = []
        var loose: [FormItem] = []
        func add(_ title: String, _ items: [FormItem]) {
            // Explanations with nothing to say take no row.
            let shown = items.filter { ($0.control as? Hint)?.value.isEmpty != true }
            if !shown.isEmpty { result.append(FormGroup(id: result.count, title: title, items: shown)) }
        }
        func gather() {
            add("", loose)
            loose = []
        }
        func visit(_ control: FormControl, within enabled: Bool) {
            guard let card = control as? Card else {
                loose.append(FormItem(control, within: enabled))
                return
            }
            gather()
            let item = FormItem(card, within: enabled)
            if card.isWrapper {
                card.children.forEach { visit($0, within: item.isEnabled) }
            } else {
                add(card.title, card.children.map { FormItem($0, within: item.isEnabled) })
            }
        }
        controls.forEach { visit($0, within: true) }
        gather()
        return result
    }
}

struct SettingsForm: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        content.tint(Color(nsColor: Theme.current.accent))
    }

    @ViewBuilder private var content: some View {
        if model.pages.count > 1 {
            NavigationSplitView {
                List(selection: Binding<String?>(get: { model.selected },
                                                 set: { id in if let id { model.pick(id) } })) {
                    ForEach(model.pages, id: \.id) { page in
                        Label {
                            SwiftUI.Text(page.title)
                        } icon: {
                            // The color of text, not of the accent.
                            Image(systemName: Symbol.names[page.icon] ?? "gearshape").foregroundStyle(Color.primary)
                        }
                            .padding(.leading, CGFloat(page.depth) * 14)
                            .tag(page.id)
                    }
                }
                .navigationSplitViewColumnWidth(230)
                .toolbar(removing: .sidebarToggle)
            } detail: {
                page
            }
        } else {
            page
        }
    }

    private var page: some View {
        Form {
            ForEach(FormGroup.groups(model.controls)) { group in
                Section {
                    ForEach(group.items) { item in
                        FormItemView(item: item, revision: model.revision)
                    }
                } header: {
                    if !group.title.isEmpty { SwiftUI.Text(group.title) }
                }
            }
        }
        .formStyle(.grouped)
        // A page of its own, so that each opens at its top.
        .id(model.selected)
    }
}

private func shown(_ title: String) -> String { title.replacingOccurrences(of: "...", with: "…") }

/// A row is named without the colon a label beside a box has.
private func named(_ label: String) -> String { label.hasSuffix(":") ? String(label.dropLast()) : label }

private struct FormItemView: View {
    let item: FormItem
    /// Draws the row again after a change.
    let revision: Int

    var body: some View {
        content.disabled(!item.isEnabled)
    }

    @ViewBuilder private var content: some View {
        switch item.control {
        case let check as Check:
            Toggle(check.title, isOn: Binding(get: { check.isOn }, set: { check.choose($0) }))
        case let row as Row:
            LabelledControl(label: named(row.label), control: row.control, revision: revision)
                .disabled(row.control.enabledWhen?() == false)
        case let hint as Hint:
            SwiftUI.Text(hint.value).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let buttons as Buttons:
            ButtonLine(buttons: buttons)
        case let list as ListControl:
            ListRowsView(list: list)
        case let hotkey as HotkeyRow:
            HotkeyLine(row: hotkey, revision: revision)
        default:
            LabelledControl(label: "", control: item.control, revision: revision)
        }
    }
}

private struct ChoicePicker: View {
    let label: String
    let control: ChoiceControl

    var body: some View {
        let titles = control.titles, chosen = control.chosen
        Picker(label, selection: Binding(get: { chosen ?? -1 }, set: { control.choose($0) })) {
            if chosen == nil { SwiftUI.Text("").tag(-1) }
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                SwiftUI.Text(title).tag(index)
            }
        }
    }
}

private struct LabelledControl: View {
    let label: String
    let control: FormControl
    let revision: Int

    var body: some View {
        switch control {
        case let choice as ChoiceControl:
            ChoicePicker(label: label, control: choice)
        case let number as NumberInput:
            LabeledContent(label) {
                HStack(spacing: 6) {
                    TextBox(label: label, read: { number.text }, type: { number.type($0) }, finish: { number.finish($0) },
                            revision: revision)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Stepper(label, onIncrement: { number.step(by: 1) }, onDecrement: { number.step(by: -1) })
                        .labelsHidden()
                }
            }
        case let input as Input:
            if input.lines > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    SwiftUI.Text(label)
                    TextBox(label: label, read: { input.text }, type: { input.enter($0) }, lines: input.lines, revision: revision)
                }
            } else {
                TextBox(label: label, read: { input.text }, type: { input.enter($0) }, isSecure: input.isSecure,
                        placeholder: input.placeholder, revision: revision)
            }
        case let recorder as KeyRecorder:
            LabeledContent(label) {
                KeyRecorderView(recorder: recorder, revision: revision).frame(width: 130, height: 28)
            }
        default:
            LabeledContent(label) { EmptyView() }
        }
    }
}

/// The text of a box while it is being typed in.
private final class TextBuffer: ObservableObject {
    @Published var text: String
    init(_ text: String) { self.text = text }
}

/// A text box over a setting. While it is typed in, the text stays as typed even when the setting
/// stores it differently; it shows the setting again once left.
private struct TextBox: View {
    let label: String
    let read: () -> String
    let type: (String) -> Void
    let finish: ((String) -> Void)?
    let isSecure: Bool
    let placeholder: String
    let lines: Int
    let revision: Int
    @StateObject private var buffer: TextBuffer
    @FocusState private var isFocused: Bool

    init(label: String, read: @escaping () -> String, type: @escaping (String) -> Void, finish: ((String) -> Void)? = nil,
         isSecure: Bool = false, placeholder: String = "", lines: Int = 1, revision: Int) {
        self.label = label
        self.read = read
        self.type = type
        self.finish = finish
        self.isSecure = isSecure
        self.placeholder = placeholder
        self.lines = lines
        self.revision = revision
        _buffer = StateObject(wrappedValue: TextBuffer(read()))
    }

    var body: some View {
        field
            .focused($isFocused)
            .onChange(of: revision) { _, _ in
                if !isFocused { buffer.text = read() }
            }
            .onChange(of: buffer.text) { _, typed in
                if isFocused, typed != read() { type(typed) }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { leave() }
            }
            .onSubmit { leave() }
    }

    private func leave() {
        finish?(buffer.text)
        buffer.text = read()
    }

    @ViewBuilder private var field: some View {
        if lines > 1 {
            TextEditor(text: $buffer.text)
                .font(.system(size: 12, design: .monospaced))
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .frame(height: CGFloat(lines) * 17 + 10)
                .accessibilityLabel(label)
        } else if isSecure {
            SecureField(label, text: $buffer.text, prompt: prompt)
        } else {
            TextField(label, text: $buffer.text, prompt: prompt)
                .autocorrectionDisabled()
        }
    }

    private var prompt: SwiftUI.Text? { placeholder.isEmpty ? nil : SwiftUI.Text(placeholder) }
}

/// Buttons at the end of a row, one under another when they do not fit side by side.
private struct ButtonLine: View {
    let buttons: Buttons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { each }.frame(maxWidth: .infinity, alignment: .trailing)
            VStack(alignment: .trailing, spacing: 6) { each }.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var each: some View {
        ForEach(Array(buttons.buttons.enumerated()), id: \.offset) { index, button in
            Button(shown(button.title)) { buttons.press(index) }
                .disabled(!button.enabled())
                .fixedSize()
        }
    }
}

private struct ListRowsView: View {
    let list: ListControl

    var body: some View {
        let rows = list.rows(), selected = list.selected()
        List(selection: Binding<Int?>(get: { rows.indices.contains(selected) ? selected : nil }, set: { index in
            guard let index else { return }
            list.select(index)
            list.changed()
        })) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, title in
                HStack(spacing: 8) {
                    if let checked = list.checked {
                        Toggle(title, isOn: Binding(get: { checked(index) }, set: { _ in
                            list.toggle?(index)
                            list.changed()
                        }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                    }
                    SwiftUI.Text(title).lineLimit(1)
                }
                .tag(index)
            }
        }
        .contextMenu(forSelectionType: Int.self) { _ in } primaryAction: { _ in
            list.doubleClick?()
            list.changed()
        }
        .frame(height: list.listHeight)
    }
}

private struct HotkeyLine: View {
    let row: HotkeyRow
    let revision: Int

    var body: some View {
        let registered = row.registered()
        HStack(spacing: 8) {
            Image(systemName: registered ? "checkmark.circle" : "xmark.circle")
                .foregroundStyle(registered ? Color.primary : Color.red)
                .help(registered ? "The hotkey is active" : "The hotkey is not active")
            ForEach(row.controls.map { FormItem($0.0, within: true) }) { item in
                part(item.control).disabled(!item.isEnabled)
            }
        }
    }

    @ViewBuilder private func part(_ control: FormControl) -> some View {
        switch control {
        case let choice as ChoiceControl:
            ChoicePicker(label: "Task", control: choice).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        case let recorder as KeyRecorder:
            KeyRecorderView(recorder: recorder, revision: revision).frame(width: 130, height: 28)
        case let button as IconButton:
            Button { button.press() } label: {
                Image(systemName: Symbol.names[button.icon] ?? "questionmark").frame(width: 16)
                    .foregroundStyle(button.usable() ? Color.primary : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(!button.usable())
            .help(button.label)
            .accessibilityLabel(button.label)
        default:
            EmptyView()
        }
    }
}

/// The key box is AppKit's, which can take every key pressed.
private struct KeyRecorderView: NSViewRepresentable {
    let recorder: KeyRecorder
    let revision: Int

    func makeNSView(context: Context) -> NSView {
        let holder = NSView()
        place(in: holder)
        return holder
    }

    func updateNSView(_ holder: NSView, context: Context) {
        place(in: holder)
        recorder.refresh(active: context.environment.isEnabled)
    }

    private func place(in holder: NSView) {
        guard recorder.superview !== holder else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        recorder.frame = holder.bounds
        recorder.autoresizingMask = [.width, .height]
        holder.addSubview(recorder)
    }
}
