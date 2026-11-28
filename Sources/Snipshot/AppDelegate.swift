// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore

/// A menu bar icon button that also reports middle clicks.
private final class StatusIconTarget: NSObject {
    var onClick: ((NSEvent.EventType) -> Void)?
    @objc func clicked() { onClick?(NSApp.currentEvent?.type ?? .leftMouseUp) }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    private(set) var history: HistoryStore
    let hotkeys = Hotkeys()
    /// True when rendering the interface for checks: nothing touches the screen, hotkeys or menu bar.
    let isSnapshot: Bool
    private(set) var main: MainController!
    private(set) lazy var capture = CaptureController(app: self)
    private(set) lazy var recording = RecordingController(app: self)
    private(set) lazy var tasks = TaskRunner(app: self)
    private(set) lazy var notifications = Notifications(app: self)
    private(set) lazy var signIn = OAuthSignIn(model: model)
    private let dropWindow = DropWindow()
    private let watcher = WatchFolders()
    private var statusItem: NSStatusItem?
    private let statusTarget = StatusIconTarget()
    private var isRecordingHotkey = false
    private var appliedAppearance = ""

    private var applicationWindow: SettingsWindow?
    private var applicationPages: ApplicationPages?
    private var destinationWindow: SettingsWindow?
    private var destinationPages: DestinationPages?
    private var hotkeyWindow: SettingsWindow?
    private var hotkeyPage: HotkeyPage?
    private var customWindow: SettingsWindow?
    private(set) var customPage: CustomUploaderPage?
    private var taskWindows: [UUID?: (SettingsWindow, TaskPages)] = [:]
    private(set) var historyWindow: HistoryWindow?
    private(set) var imageHistoryWindow: HistoryWindow?
    private var statsWindow: StatsWindow?

    init(model: AppModel, isSnapshot: Bool = false) {
        self.model = model
        self.isSnapshot = isSnapshot
        history = HistoryStore(historyURL: model.historyURL, screenshotsFolder: model.screenshotsFolder)
        super.init()
    }

    /// Creates the main window without showing anything.
    func createInterface() {
        Theme.update(model.app)
        main = MainController(app: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = mainMenu()
        hotkeys.onPress = { [unowned self] id in
            guard let entry = model.hotkeys.hotkeys.first(where: { $0.id == id }) else { return }
            NativeMenu.shared.close()
            perform(entry.task.resolved(with: model.tasks), job: entry.task.job, fromMenu: false)
        }
        registerHotkeys()
        createInterface()
        installStatusItem()
        configureWatchFolders()
        watcher.onFile = { [unowned self] url, folder in
            var file = url
            if folder.moveToScreenshotsFolder {
                let target = FileNames.unique(model.destinationFolder(for: model.tasks).appendingPathComponent(url.lastPathComponent))
                do {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: url, to: target)
                    file = target
                } catch {
                    DebugLog.write("Watch folder could not move \(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            tasks.uploadFiles([file], task: model.tasks)
        }
        modelObserver = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyChanges() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appliedAppearance = "" }
        }
        NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appliedAppearance = "" }
        }
        let problems = model.problems + [history.problem].compactMap { $0 }
        watchWindows()
        if !(model.app.silentRun && model.app.showTray) || !problems.isEmpty { main.show() }
        if !problems.isEmpty { main.showToast(problems.joined(separator: " ")) }
        // Started with its window hidden, the app has no place in the Dock.
        updateDockIcon(afterClosing: true)
        DebugLog.write("Snipshot \(AppInfo.version) started")
        let waiting = pendingFiles
        pendingFiles = []
        if !waiting.isEmpty { open(waiting) }
    }

    private var modelObserver: Timer?
    private var pendingFiles: [URL] = []

    /// Custom uploader files opened from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        if main == nil { pendingFiles += urls } else { open(urls) }
    }

    private func open(_ urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "sxcu" {
            showCustomUploaders()
            customPage?.importFile(url)
        }
    }

    // MARK: Dock

    /// Whether a window is one the Dock icon stands for. Panels that float over other apps, such
    /// as the capture overlay, notifications and the recorder's bars, do not count.
    static func isDockWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled)
    }

    /// Whether any such window is on screen or minimized.
    static func hasDockWindow(_ windows: [NSWindow]) -> Bool {
        windows.contains { isDockWindow($0) && ($0.isVisible || $0.isMiniaturized) }
    }

    /// Keeps the Dock icon while a window is open, and leaves only the menu bar icon once all are
    /// closed. Without a menu bar icon the Dock icon always stays, as the way back to the app.
    /// Only closing may take the icon away: a window hidden for a capture is coming back.
    func updateDockIcon(afterClosing: Bool = false) {
        // A hidden app's windows are not visible, but they are still open.
        guard !isSnapshot, !NSApp.isHidden else { return }
        let wanted = !model.app.showTray || Self.hasDockWindow(NSApp.windows)
        if wanted, NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            // The menu bar follows only an app activated after it is back in the Dock.
            NSApp.activate(ignoringOtherApps: true)
        } else if !wanted, afterClosing, NSApp.activationPolicy() != .accessory {
            let wasActive = NSApp.isActive
            NSApp.setActivationPolicy(.accessory)
            // Gives the keyboard back to the app behind.
            if wasActive { NSApp.deactivate() }
        }
    }

    private func watchWindows() {
        // Showing a window brings the icon back. An app out of the Dock may not get key windows,
        // so a window coming on screen counts too.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { self?.updateDockIcon() } }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow, Self.isDockWindow(window) else { return }
                // On the next turn of the run loop, when the window has gone.
                RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { self?.updateDockIcon(afterClosing: true) } }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if capture.isCapturing { return false }
        main.show()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if tasks.isUploading, !Dialogs.confirm("Uploads are still running. Quit anyway?", button: "Quit") { return .terminateCancel }
        if recording.isActive {
            // ShareX's question: the recording has to be ended before quitting.
            if Dialogs.yesNo("Snipshot cannot be closed while screen recording is active.",
                             detail: "Would you like to abort the screen recording?") { recording.abort() }
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        main.saveFrame()
        model.save()
        history.save()
    }

    // MARK: Settings

    /// Settings that show on screen, as one value, to notice when they change.
    private var appearanceKey: String {
        let a = model.app
        return "\(a.theme) \(a.compactMode) \(a.useSystemAccentColor) \(a.accentColor) \(a.taskViewMode) \(a.showColumns) "
            + "\(a.imagePreview) \(a.imagePreviewLocation) \(a.showThumbnailTitle) \(a.thumbnailTitleLocation) \(a.thumbnailWidth) "
            + "\(a.thumbnailHeight) \(a.recentTasksMaxCount) \(a.recentTasksShowInMainWindow) \(a.showMostRecentTaskFirst) "
            + "\(a.alwaysOnTop) \(a.showTray) \(a.useCustomScreenshotsPath) \(a.customScreenshotsPath) \(a.disableHotkeys)"
    }

    /// Brings the windows, menu bar, hotkeys and watch folders in line with the settings.
    private func applyChanges() {
        configureWatchFolders()
        guard appearanceKey != appliedAppearance else { return }
        settingsChanged()
    }

    func settingsChanged() {
        let first = appliedAppearance.isEmpty
        appliedAppearance = appearanceKey
        let wasCompact = Theme.compact
        let oldAccent = Theme.current.accent, wasDark = Theme.current.isDark
        Theme.update(model.app)
        statusItem?.isVisible = model.app.showTray
        if history.screenshotsFolder != model.screenshotsFolder {
            history.screenshotsFolder = model.screenshotsFolder
            history.rescan()
        }
        registerHotkeys()
        guard main != nil else { return }
        updateDockIcon()
        main.applyAppearance()
        main.applyWindowLevel()
        historyChanged()
        if first || oldAccent != Theme.current.accent || wasDark != Theme.current.isDark || wasCompact != Theme.compact {
            // A text box being edited keeps focus unless the colors really change.
            NotificationCenter.default.post(name: SettingsWindow.themeChanged, object: nil)
            historyWindow?.applyTheme()
            imageHistoryWindow?.applyTheme()
        }
    }

    /// After a reset or import every window is rebuilt from the new settings.
    func settingsReplaced() {
        appliedAppearance = ""
        settingsChanged()
        hotkeyWindow?.rebuild()
        destinationWindow?.rebuild()
        customWindow?.rebuild()
        for (window, _) in taskWindows.values { window.window.close() }
        taskWindows.removeAll()
    }

    func historyChanged() {
        main.itemsChanged()
        if historyWindow?.window.isVisible == true { historyWindow?.reload() }
        if imageHistoryWindow?.window.isVisible == true { imageHistoryWindow?.reload() }
    }

    func reloadHistory() {
        history = HistoryStore(historyURL: model.historyURL, screenshotsFolder: model.screenshotsFolder)
        historyChanged()
    }

    private func configureWatchFolders() {
        guard !isSnapshot else { return }
        watcher.configure(enabled: model.tasks.watchFolderEnabled, folders: model.tasks.watchFolders)
    }

    // MARK: Hotkeys

    func registerHotkeys() {
        guard !isSnapshot, !isRecordingHotkey else { return }
        hotkeys.register(model.hotkeys.hotkeys, disabled: model.app.disableHotkeys)
    }

    func hotkeysChanged() {
        registerHotkeys()
        main.layoutContent()
        hotkeyWindow?.refresh()
    }

    /// Hotkeys are off while a new one is being typed, so that existing combinations can be recorded.
    func setRecordingHotkey(_ recording: Bool) {
        isRecordingHotkey = recording
        if recording { hotkeys.unregister() } else { hotkeysChanged() }
    }

    func toggleHotkeys(task: TaskSettings? = nil) {
        tasks.play(.action, task: task ?? model.tasks)
        model.app.disableHotkeys.toggle()
        hotkeysChanged()
        main.showToast(model.app.disableHotkeys ? "Hotkeys are disabled." : "Hotkeys are enabled.")
    }

    func hotkeyTips() -> [(hotkey: String, title: String, registered: Bool)] {
        model.hotkeys.hotkeys.filter { $0.keys.isValid && $0.task.job != .none }.map {
            ($0.keys.title, $0.task.displayName, hotkeys.isRegistered($0.id))
        }
    }

    // MARK: Jobs

    /// Runs a job from a hotkey, workflow or menu. `task` already has the defaults filled in.
    func perform(_ task: TaskSettings, job: Job, fromMenu: Bool) {
        switch job {
        case .none: break
        case .fileUpload:
            let files = Dialogs.files(directories: false, multiple: true, title: "Choose files to upload")
            if !files.isEmpty { tasks.uploadFiles(files, task: task) }
        case .folderUpload:
            let folders = Dialogs.files(directories: true, multiple: false, title: "Choose a folder to upload")
            if !folders.isEmpty { tasks.uploadFiles(folders, task: task) }
        case .clipboardUpload: tasks.uploadClipboard(task: task)
        case .uploadText:
            if let text = Dialogs.text("Upload text", multiline: true, button: "Upload") { tasks.uploadText(text, task: task) }
        case .uploadURL:
            if let address = Dialogs.text("Upload from URL", initial: clipboardAddress(), button: "Upload") {
                tasks.downloadAndUpload(address.trimmingCharacters(in: .whitespacesAndNewlines), task: task)
            }
        case .shortenURL:
            if let address = Dialogs.text("Shorten URL", initial: clipboardAddress(), button: "Shorten") {
                tasks.shorten(address.trimmingCharacters(in: .whitespacesAndNewlines), task: task)
            }
        case .dragDropUpload:
            dropWindow.toggle { [weak self] urls, text in
                guard let self else { return }
                if !urls.isEmpty { tasks.uploadFiles(urls, task: task) } else if let text { tasks.uploadText(text, task: task) }
            }
        case .stopUploads: tasks.stopAll()
        case .printScreen: capture.fullscreen(task, autoHide: false)
        case .activeWindow: capture.activeWindow(task, autoHide: false)
        case .customWindow: capture.customWindow(task, autoHide: false)
        case .activeMonitor: capture.monitor(nil, task, autoHide: false)
        case .rectangleRegion: capture.region(task, transparent: false, autoHide: false)
        case .rectangleTransparent: capture.region(task, transparent: true, autoHide: false)
        case .customRegion: capture.customRegion(task, autoHide: false)
        case .lastRegion: capture.lastRegion(task, autoHide: false)
        case .screenRecorder: recording.toggle(.select, gif: false, task: task, autoHide: fromMenu)
        case .screenRecorderActiveWindow: recording.toggle(.activeWindow, gif: false, task: task, autoHide: fromMenu)
        case .screenRecorderCustomRegion: recording.toggle(.custom, gif: false, task: task, autoHide: fromMenu)
        case .screenRecorderLastRegion: recording.toggle(.last, gif: false, task: task, autoHide: fromMenu)
        case .screenRecorderGIF: recording.toggle(.select, gif: true, task: task, autoHide: fromMenu)
        case .screenRecorderGIFActiveWindow: recording.toggle(.activeWindow, gif: true, task: task, autoHide: fromMenu)
        case .screenRecorderGIFCustomRegion: recording.toggle(.custom, gif: true, task: task, autoHide: fromMenu)
        case .screenRecorderGIFLastRegion: recording.toggle(.last, gif: true, task: task, autoHide: fromMenu)
        case .stopScreenRecording: recording.stop()
        case .pauseScreenRecording: recording.pauseResume()
        case .abortScreenRecording: recording.abort()
        case .disableHotkeys: toggleHotkeys(task: task)
        case .openMainWindow: main.show()
        case .openScreenshotsFolder: openScreenshotsFolder()
        case .openHistory: showHistory()
        case .openImageHistory: showImageHistory()
        case .toggleTrayMenu:
            // From a hotkey the menu opens at the pointer.
            let builder = MenuBuilder(app: self, tray: true)
            NativeMenu.shared.show({ builder.trayMenu() }, at: NSEvent.mouseLocation)
        case .exitShareX: NSApp.terminate(nil)
        }
    }

    private func clipboardAddress() -> String {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return TaskRunner.isWebAddress(text) ? text : ""
    }

    func testUpload(_ job: Job, kind: String) {
        let destinations = model.tasks.destinations
        let name = kind == "image" ? destinations.image.title : kind == "text" ? destinations.text.title
            : kind == "file" ? destinations.file.title : kind == "shorten" ? destinations.shortener.title : destinations.sharing.title
        guard Dialogs.confirm("Send a test to \(name)?", button: "Send") else { return }
        switch kind {
        case "image":
            guard let image = Dialogs.qrImage("Snipshot test upload"), let data = ImageEncoder.data(image, type: .png) else { return }
            testFile(data, name: "Snipshot-test.png")
        case "text": tasks.uploadText("Snipshot test upload", task: model.tasks)
        case "file": testFile(Data("Snipshot test upload\n".utf8), name: "Snipshot-test.bin")
        case "shorten": tasks.shorten("https://example.com", task: model.tasks)
        default: tasks.share("https://example.com", with: destinations.sharing, task: model.tasks)
        }
    }

    private func testFile(_ data: Data, name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            tasks.uploadFiles([url], task: model.tasks)
        } catch {
            main.showToast("Could not make the test file: \(error.localizedDescription)")
        }
    }

    // MARK: Windows

    func showApplicationSettings() {
        if applicationWindow == nil {
            let pages = ApplicationPages(app: self)
            let window = SettingsWindow(title: "Application settings") { pages.pages() }
            pages.window = window
            window.onChange = { [weak self] in self?.applyChanges() }
            applicationPages = pages
            applicationWindow = window
        }
        applicationWindow?.show()
    }

    func showTaskSettings(hotkey: UUID?) {
        if let existing = taskWindows[hotkey] {
            existing.0.rebuild()
            return existing.0.show()
        }
        let pages = TaskPages(app: self, hotkey: hotkey)
        let name = hotkey.flatMap { id in model.hotkeys.hotkeys.first { $0.id == id }?.task.displayName }
        let window = SettingsWindow(title: name.map { "Task settings for \($0)" } ?? "Task settings") { pages.pages() }
        pages.window = window
        window.onChange = { [weak self] in
            self?.hotkeysChanged()
        }
        taskWindows[hotkey] = (window, pages)
        window.show()
    }

    func showHotkeySettings() {
        if hotkeyWindow == nil {
            let page = HotkeyPage(app: self)
            let window = SettingsWindow(title: "Hotkey settings", size: NSSize(width: 760, height: 560)) { page.pages() }
            page.window = window
            window.onClose = { [weak self] in self?.setRecordingHotkey(false) }
            hotkeyPage = page
            hotkeyWindow = window
        }
        hotkeyWindow?.rebuild()
        hotkeyWindow?.show()
    }

    func showDestinationSettings() {
        if destinationWindow == nil {
            let pages = DestinationPages(app: self)
            let window = SettingsWindow(title: "Destination settings") { pages.pages() }
            pages.window = window
            signIn.onChange = { [weak window] in window?.rebuild() }
            destinationPages = pages
            destinationWindow = window
        }
        destinationWindow?.show()
    }

    func showCustomUploaders() {
        if customWindow == nil {
            let page = CustomUploaderPage(app: self)
            let window = SettingsWindow(title: "Custom uploader settings", size: NSSize(width: 860, height: 760)) { page.pages() }
            page.window = window
            customPage = page
            customWindow = window
        }
        customWindow?.show()
    }

    func showHistory() {
        if historyWindow == nil { historyWindow = HistoryWindow(app: self, style: .table) }
        historyWindow?.show()
    }

    func showImageHistory() {
        if imageHistoryWindow == nil { imageHistoryWindow = HistoryWindow(app: self, style: .images) }
        imageHistoryWindow?.show()
    }

    func showStats() {
        if statsWindow == nil { statsWindow = StatsWindow(app: self) }
        statsWindow?.show()
    }

    func showDebugLog() {
        _ = Dialogs.text("Debug log", initial: DebugLog.lines.joined(separator: "\n"), multiline: true, button: "Close")
    }

    func openScreenshotsFolder() {
        do {
            try FileManager.default.createDirectory(at: model.screenshotsFolder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(model.screenshotsFolder)
        } catch {
            main.showToast("Could not open the screenshots folder.")
        }
    }

    @objc func showAbout() {
        Dialogs.message(AppInfo.title, """
            Based on ShareX.

            Snipshot isn't a port of ShareX, since a macOS port already exists. It is a macOS-centric clone, written \
            natively in Swift.

            It adapts code, interface icons and sounds from ShareX \(AppInfo.upstreamVersion), © 2007-2026 ShareX Team, \
            who do not make or endorse it. Free software under the GNU General Public License version 3, with no warranty.
            """)
    }

    @objc private func showSettingsFromMenu() { showApplicationSettings() }

    // MARK: Menu bar

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(contentsOf: Resources.folder.appendingPathComponent("MenuBarIcon.png"))
        icon?.size = NSSize(width: 18, height: 18)
        // The menu bar colors it to match, as it does its own icons.
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = AppInfo.title
        item.button?.setAccessibilityLabel("Snipshot")
        statusTarget.onClick = { [unowned self] type in statusClicked(type) }
        item.button?.target = statusTarget
        item.button?.action = #selector(StatusIconTarget.clicked)
        // The menu opens as the button goes down, as menu bar menus do.
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown, .otherMouseUp])
        item.isVisible = model.app.showTray
        statusItem = item
    }

    private func statusClicked(_ type: NSEvent.EventType) {
        guard !capture.isCapturing else { return }
        let job = type == .otherMouseUp ? model.app.trayMiddleClickAction
            : type == .rightMouseDown ? .toggleTrayMenu : model.app.trayLeftClickAction
        if job == .toggleTrayMenu {
            showTrayMenu()
        } else {
            perform(model.tasks, job: job, fromMenu: false)
        }
    }

    /// Opens the menu bar menu right under the menu bar. It is placed by hand: since macOS 26 the
    /// system draws the icon itself, and the app's idea of where it is reaches well below the bar, so
    /// a menu hung from the button opens with a gap above it.
    private func showTrayMenu() {
        let mouse = NSEvent.mouseLocation
        guard let button = statusItem?.button,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let menu = NativeMenu.menu(MenuBuilder(app: self, tray: true).trayMenu())
        let origin = Self.trayMenuOrigin(mouse: mouse, item: button.window?.frame, screen: screen.frame,
                                         visible: screen.visibleFrame, notch: screen.safeAreaInsets.top)
        button.highlight(true)
        // This returns when the menu has closed.
        menu.popUp(positioning: nil, at: origin, in: nil)
        button.highlight(false)
    }

    /// How far under the menu bar a menu's position must be. A menu reaches this far above the point
    /// it is placed at; any closer and it is cut off, showing a scroll arrow that shifts it when the
    /// pointer arrives.
    nonisolated static let menuClearance: CGFloat = 6

    /// The menu's top left corner: just under the menu bar, lined up with the icon.
    nonisolated static func trayMenuOrigin(mouse: NSPoint, item: NSRect?, screen: NSRect, visible: NSRect,
                                           notch: CGFloat) -> NSPoint {
        var bar = screen.maxY - visible.maxY
        // A menu bar that hides itself takes nothing from the visible area.
        if bar < 20 { bar = max(notch, 24) }
        // The icon's own position is used when it is the one under the pointer; on another display
        // the pointer is the better guide.
        var x = mouse.x - 19
        if let item, item.minX <= mouse.x, mouse.x <= item.maxX { x = item.minX }
        return NSPoint(x: x, y: screen.maxY - bar - menuClearance)
    }

    private func mainMenu() -> NSMenu {
        let menu = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let parent = NSMenuItem()
            let child = NSMenu(title: title)
            items.forEach { child.addItem($0) }
            parent.submenu = child
            menu.addItem(parent)
        }
        func item(_ title: String, _ action: Selector, _ key: String, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        // Its entries are made as it opens.
        let builder = MenuBuilder(app: self, tray: false)
        let debug = NativeMenu.menu([MenuEntry(title: "Debug", icon: "bug", children: { builder.debug() })])
        let debugItem = debug.items[0]
        debug.removeItem(debugItem)
        submenu("Snipshot", [
            item("About Snipshot", #selector(showAbout), "", target: self),
            .separator(),
            item("Settings...", #selector(showSettingsFromMenu), ",", target: self),
            debugItem,
            .separator(),
            item("Hide Snipshot", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("Quit Snipshot", #selector(NSApplication.terminate(_:)), "q")
        ])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "Z"),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a")
        ])
        submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close", #selector(NSWindow.performClose(_:)), "w")
        ])
        return menu
    }
}
