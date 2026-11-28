// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's hotkey settings window.

import AppKit
import SnipshotCore

/// A button that records the next key combination pressed.
final class KeyRecorder: FormControl {
    private let get: () -> KeyCombination
    private let set: (KeyCombination) -> Void
    private let recording: (Bool) -> Void
    private(set) var button: NSButton!
    private var monitor: Any?
    private var observer: NSObjectProtocol?

    init(get: @escaping () -> KeyCombination, set: @escaping (KeyCombination) -> Void, recording: @escaping (Bool) -> Void) {
        self.get = get
        self.set = set
        self.recording = recording
        super.init(frame: .zero)
        button = NSButton(title: "", target: self, action: #selector(pressed))
        button.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        show()
        addSubview(button)
    }

    @objc private func pressed() {
        if monitor == nil { begin() } else { end() }
    }

    private func show() {
        button.title = monitor == nil ? get().title : "Press keys…"
        button.bezelColor = monitor == nil ? nil : Theme.current.accent
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        button.frame = NSRect(x: 0, y: 1, width: bounds.width, height: 28)
    }

    private func begin() {
        recording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            var modifiers = 0
            if event.modifierFlags.contains(.command) { modifiers |= KeyCombination.command }
            if event.modifierFlags.contains(.shift) { modifiers |= KeyCombination.shift }
            if event.modifierFlags.contains(.option) { modifiers |= KeyCombination.option }
            if event.modifierFlags.contains(.control) { modifiers |= KeyCombination.control }
            let keys = KeyCombination(keyCode: Int(event.keyCode), modifiers: modifiers)
            // Escape cancels and Delete clears; other keys need to be usable as a hotkey.
            if modifiers == 0 && event.keyCode == 53 {
                self.end()
            } else if modifiers == 0 && (event.keyCode == 51 || event.keyCode == 117) {
                self.set(KeyCombination())
                self.end()
            } else if keys.isUsable {
                self.set(keys)
                self.end()
            } else {
                NSSound.beep()
            }
            return nil
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.end() }
        }
        show()
    }

    private func end() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        recording(false)
        show()
        changed()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { end() }
    }

    override func refresh(active: Bool) {
        super.refresh(active: active)
        show()
        button.isEnabled = isActive
    }
}

/// A small square button with an icon.
final class IconButton: FormControl {
    let icon: String
    let label: String
    let usable: () -> Bool
    private let action: () -> Void

    init(_ icon: String, label: String, usable: @escaping () -> Bool = { true }, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.usable = usable
        self.action = action
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func press() {
        guard usable() else { return }
        action()
        changed()
    }
}

/// One hotkey: whether it is in force, and its controls side by side.
final class HotkeyRow: FormControl {
    let registered: () -> Bool
    /// Each control and its width; zero takes the space the others leave.
    let controls: [(FormControl, CGFloat)]

    init(registered: @escaping () -> Bool, controls: [(FormControl, CGFloat)]) {
        self.registered = registered
        self.controls = controls
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

@MainActor
final class HotkeyPage {
    private unowned let app: AppDelegate
    private var model: AppModel { app.model }
    weak var window: SettingsWindow?

    init(app: AppDelegate) { self.app = app }

    func pages() -> [SettingsPage] {
        [SettingsPage(id: "hotkeys", title: "Hotkey settings", icon: "keyboard") { [unowned self] in build() }]
    }

    private func build() -> [FormControl] {
        let model = self.model
        var rows: [FormControl] = []
        for entry in model.hotkeys.hotkeys {
            let id = entry.id
            func index() -> Int? { model.hotkeys.hotkeys.firstIndex { $0.id == id } }
            func move(_ step: Int) {
                guard let i = index(), model.hotkeys.hotkeys.indices.contains(i + step) else { return }
                model.hotkeys.hotkeys.swapAt(i, i + step)
                app.hotkeysChanged()
                window?.rebuild()
            }
            rows.append(HotkeyRow(registered: { [app] in app.hotkeys.isRegistered(id) }, controls: [
                (Combo(width: 2000, options: { Job.categories.flatMap(\.jobs).map { ($0.title, $0) } + [(Job.none.title, Job.none)] },
                       get: { index().map { model.hotkeys.hotkeys[$0].task.job } ?? .none },
                       set: { [app] job in
                           if let i = index() { model.hotkeys.hotkeys[i].task.job = job }
                           app.hotkeysChanged()
                       }), 0),
                (KeyRecorder(get: { index().map { model.hotkeys.hotkeys[$0].keys } ?? KeyCombination() },
                             set: { keys in if let i = index() { model.hotkeys.hotkeys[i].keys = keys } },
                             recording: { [app] on in app.setRecordingHotkey(on) }), 130),
                (IconButton("sliders", label: "Task settings") { [app] in app.showTaskSettings(hotkey: id) }, 28),
                (IconButton("chevron-up", label: "Move up", usable: { (index() ?? 0) > 0 }) { move(-1) }, 28),
                (IconButton("chevron-down", label: "Move down", usable: { (index() ?? 0) < model.hotkeys.hotkeys.count - 1 }) { move(1) }, 28),
                (IconButton("trash", label: "Remove") { [app, weak window] in
                    if let i = index() { model.hotkeys.hotkeys.remove(at: i) }
                    app.hotkeysChanged()
                    window?.rebuild()
                }, 28)
            ]))
        }
        rows.append(Buttons([
            Buttons.Button("Add hotkey") { [unowned self] in
                model.hotkeys.hotkeys.append(HotkeyEntry(task: TaskSettings(job: .rectangleRegion)))
                app.hotkeysChanged()
                window?.rebuild()
            },
            Buttons.Button("Duplicate last", enabled: { !model.hotkeys.hotkeys.isEmpty }) { [unowned self] in
                guard var copy = model.hotkeys.hotkeys.last else { return }
                copy.id = UUID()
                copy.keys = KeyCombination()
                model.hotkeys.hotkeys.append(copy)
                app.hotkeysChanged()
                window?.rebuild()
            },
            Buttons.Button("Reset to defaults...") { [unowned self] in
                guard Dialogs.confirm("Reset all hotkeys to the defaults?", button: "Reset") else { return }
                model.hotkeys = HotkeysConfig()
                app.hotkeysChanged()
                window?.rebuild()
            }
        ]))
        return [
            Hint("Click a key box, then press the combination. Delete clears it and Escape cancels. A check mark means "
                + "the hotkey is active."),
            Card("Hotkeys", rows),
            Card("", [Check("Disable hotkeys", get: { model.app.disableHotkeys }, set: { [app] _ in app.toggleHotkeys() })])
        ]
    }
}
