// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore
import SwiftUI

struct SettingsPage {
    var id: String
    var title: String
    var icon: String
    var depth = 0
    var build: () -> [FormControl]
}

/// Holds the form, and dialogs laid over it.
private final class SettingsRoot: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.current.background.setFill()
        bounds.fill()
    }
}

/// A window of settings pages, with a sidebar when there is more than one page.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let root = SettingsRoot()
    let model = SettingsModel()
    private let hosting: NSHostingController<SettingsForm>
    private let name: String
    private var pages: () -> [SettingsPage]
    private(set) var selected: String
    var onChange: (() -> Void)?
    var onClose: (() -> Void)?
    private var themeObserver: NSObjectProtocol?

    static let themeChanged = Notification.Name("ShareXThemeChanged")

    init(title: String, size: NSSize = NSSize(width: 960, height: 720), pages: @escaping () -> [SettingsPage]) {
        self.pages = pages
        name = title
        selected = pages().first?.id ?? ""
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        hosting = NSHostingController(rootView: SettingsForm(model: model))
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 640, height: 420)

        model.onChange = { [weak self] in self?.onChange?() }
        model.onSelect = { [weak self] id in self?.select(id) }

        // The window keeps its own size, whatever the form would like.
        hosting.sizingOptions = []
        let host = NSViewController()
        root.frame = NSRect(origin: .zero, size: size)
        host.view = root
        host.addChild(hosting)
        hosting.view.frame = root.bounds
        hosting.view.autoresizingMask = [.width, .height]
        root.addSubview(hosting.view)
        window.contentViewController = host
        let toolbar = NSToolbar(identifier: "settings")
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.setContentSize(size)
        window.center()
        themeObserver = NotificationCenter.default.addObserver(forName: Self.themeChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        rebuild()
    }

    func select(_ id: String) {
        guard id != selected else { return }
        // Finish any text being edited before its box goes away. The sidebar keeps the keyboard,
        // so that its highlight moves straight to the new page.
        if window.firstResponder is NSText { window.makeFirstResponder(nil) }
        selected = id
        rebuild()
    }

    /// Builds the current page again, after something that changes which controls it has.
    func rebuild() {
        window.appearance = NSAppearance(named: Theme.current.isDark ? .darkAqua : .aqua)
        let all = pages()
        if !all.contains(where: { $0.id == selected }) { selected = all.first?.id ?? "" }
        // The sidebar is only made again when its pages change.
        if model.pages.map({ $0.id + $0.title }) != all.map({ $0.id + $0.title }) { model.pages = all }
        model.selected = selected
        guard let page = all.first(where: { $0.id == selected }) else { return }
        // The title bar names the page shown, as System Settings does.
        window.title = all.count < 2 ? name : page.title
        model.show(page.build())
    }

    /// Draws the page again, after a change made elsewhere.
    func refresh() { model.revision += 1 }

    /// Lays a view over the whole window, as ShareX does with its in-window dialogs.
    func present(_ view: NSView) {
        window.makeFirstResponder(nil)
        view.frame = root.bounds
        view.autoresizingMask = [.width, .height]
        root.addSubview(view)
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window.makeFirstResponder(nil)
        // A dialog left open is given up with the window.
        root.subviews.filter { $0 !== hosting.view }.forEach { $0.removeFromSuperview() }
        NativeMenu.shared.close()
        onClose?()
    }

    func prepareSnapshot(page: String, size: NSSize) -> NSView {
        window.setContentSize(size)
        root.frame = NSRect(origin: .zero, size: size)
        hosting.view.frame = root.bounds
        select(page)
        window.layoutIfNeeded()
        // The form is drawn on the next turn of the run loop.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        root.layoutSubtreeIfNeeded()
        return root
    }
}
