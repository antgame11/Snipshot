// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore

private final class ShareXWindow: NSWindow {
    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// The window's content, which also accepts files and text dropped to upload.
private final class RootView: FlippedView {
    var onLayout: (() -> Void)?
    var canDrop: (() -> Bool)?
    var onDrop: (([URL], String?) -> Void)?
    private let overlay = DropOverlay(frame: .zero)

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .string])
        overlay.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        onLayout?()
        overlay.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.current.background.setFill()
        bounds.fill()
    }

    private func accepts(_ info: NSDraggingInfo) -> Bool {
        // Cards dragged out of this window are not uploaded again.
        !(info.draggingSource is TaskItemsView) && canDrop?() == true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else { return [] }
        overlay.isText = !(sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]))
        addSubview(overlay)
        overlay.isHidden = false
        overlay.needsDisplay = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { overlay.isHidden = true }
    override func draggingEnded(_ sender: NSDraggingInfo) { overlay.isHidden = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        overlay.isHidden = true
        guard accepts(sender) else { return false }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let text = sender.draggingPasteboard.string(forType: .string)
        guard !urls.isEmpty || text != nil else { return false }
        DispatchQueue.main.async { [onDrop] in onDrop?(urls, text) }
        return true
    }
}

private final class DropOverlay: FlippedView {
    var isText = false

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        NSColor(white: 0, alpha: 0.5).setFill()
        bounds.fill(using: .sourceOver)
        let panel = NSRect(x: bounds.midX - 220, y: bounds.midY - 90, width: 440, height: 180)
        let path = NSBezierPath(roundedRect: panel, xRadius: 12, yRadius: 12)
        theme.panel.setFill()
        path.fill()
        theme.accent.setStroke()
        path.lineWidth = 2
        path.stroke()
        Icon.draw("upload", in: NSRect(x: panel.midX - 24, y: panel.minY + 24, width: 48, height: 48), color: theme.text)
        Text.draw(isText ? "Release to upload text" : "Release to upload files",
                  in: NSRect(x: panel.minX, y: panel.minY + 86, width: panel.width, height: 30), font: Theme.font(22), alignment: .center)
        Text.draw("\(isText ? "Text" : "Files") dropped here will be uploaded by Snipshot.",
                  in: NSRect(x: panel.minX, y: panel.minY + 126, width: panel.width, height: 22), alignment: .center)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ToastView: FlippedView {
    var message = "" { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        theme.menu.setFill()
        path.fill()
        theme.accent.setStroke()
        path.stroke()
        Icon.draw("info", in: NSRect(x: 12, y: bounds.midY - 8, width: 16, height: 16), color: theme.text)
        Text.draw(message, in: NSRect(x: 36, y: 0, width: bounds.width - 46, height: bounds.height))
        toolTip = message
    }
}

@MainActor
final class MainController: NSObject, NSWindowDelegate, ItemsHost {
    unowned let app: AppDelegate
    private var model: AppModel { app.model }
    var settings: ApplicationSettings { app.model.app }
    let thumbnails = ThumbnailCache()
    var selection = Selection()
    /// The items listed, rebuilt by `itemsChanged`.
    private(set) var items: [HistoryItem] = []

    let window: NSWindow
    private let root = RootView()
    private(set) var sidebar: SidebarController!
    private(set) var toolbar: MainToolbar!
    private let split = NSSplitViewController()
    private var gridView: ThumbnailGridView!
    private(set) var listView: TaskListView!
    private let gridScroll = NSScrollView()
    private let listScroll = NSScrollView()
    private let header = TaskListHeaderView()
    private var preview: ImagePreviewView!
    private let emptyState = EmptyStateView()
    private let toastView = ToastView()
    private var toastTimer: Timer?
    private lazy var viewer = ImageViewer(thumbnails: thumbnails)

    init(app: AppDelegate) {
        self.app = app
        let height: CGFloat = 720
        let available = NSScreen.main?.visibleFrame.height ?? height
        let shareXWindow = ShareXWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: min(height, available)),
                                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                        backing: .buffered, defer: false)
        window = shareXWindow
        super.init()

        shareXWindow.onKey = { [unowned self] in self.handleKey($0) }
        window.title = AppInfo.title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 760, height: min(height, available, 480))

        sidebar = SidebarController(sections: MenuBuilder(app: app, tray: false).navigation())
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 220
        sidebarItem.maximumThickness = 300
        let content = NSViewController()
        content.view = root
        let contentItem = NSSplitViewItem(viewController: content)
        contentItem.minimumThickness = 480
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(contentItem)
        split.view.frame = NSRect(x: 0, y: 0, width: 1080, height: min(height, available))
        window.contentViewController = split
        toolbar = MainToolbar(controller: self)
        window.toolbar = toolbar.toolbar
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1080, height: min(height, available)))
        window.center()
        restoreFrame()

        gridView = ThumbnailGridView(host: self)
        listView = TaskListView(host: self)
        listView.columns = { [unowned self] in columns() }
        header.columns = { [unowned self] in columns() }
        header.resize = { [unowned self] index, delta in
            var widths = model.app.columnWidths
            guard widths.indices.contains(index) else { return }
            widths[index] = max(24, widths[index] + delta)
            model.app.columnWidths = widths
            listView.needsDisplay = true
        }
        preview = ImagePreviewView(host: self)
        preview.onResize = { [unowned self] point in
            let content = listContent
            if settings.imagePreviewLocation == .side {
                model.app.imagePreviewWidth = min(max(content.maxX - point.x, 120), max(120, content.width - 200))
            } else {
                model.app.imagePreviewHeight = min(max(content.maxY - point.y, 80), max(80, content.height - 100))
            }
            layoutContent()
        }
        emptyState.tips = { [unowned self] in app.hotkeyTips() }

        for scroll in [gridScroll, listScroll] {
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
        }
        gridScroll.documentView = gridView
        listScroll.documentView = listView

        root.onLayout = { [unowned self] in self.layoutContent() }
        root.canDrop = { [unowned self] in !app.model.app.disableUpload }
        root.onDrop = { [unowned self] urls, text in
            if !urls.isEmpty { app.tasks.uploadFiles(urls, task: model.tasks) }
            else if let text { app.tasks.uploadText(text, task: model.tasks) }
        }
        [gridScroll, header, listScroll, preview, emptyState, toastView].forEach { root.addSubview($0) }
        toastView.isHidden = true

        thumbnails.onLoad { [weak self] in
            self?.gridView.needsDisplay = true
            self?.preview.needsDisplay = true
        }
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: gridScroll.contentView)
        gridScroll.contentView.postsBoundsChangedNotifications = true

        applyAppearance()
        applyWindowLevel()
        itemsChanged()
    }

    @objc private func scrolled() {
        window.invalidateCursorRects(for: gridView)
        gridView.updateToolTips()
    }

    private func restoreFrame() {
        let saved = model.app.mainWindowFrame
        guard saved.count == 4, !app.isSnapshot else { return }
        var frame = window.frame
        if model.app.rememberMainFormSize { frame.size = NSSize(width: saved[2], height: saved[3]) }
        if model.app.rememberMainFormPosition { frame.origin = NSPoint(x: saved[0], y: saved[1]) }
        // A window saved smaller than the sidebar needs grows downward.
        if frame.height < window.minSize.height {
            frame.origin.y -= window.minSize.height - frame.height
            frame.size.height = window.minSize.height
        }
        // A window saved on a display that is gone stays where it was centered.
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) { window.setFrame(frame, display: false) }
    }

    func saveFrame() {
        let frame = window.frame
        model.app.mainWindowFrame = [frame.minX, frame.minY, frame.width, frame.height].map(Double.init)
    }

    // MARK: Layout

    /// The part of the window beside the sidebar and below the toolbar.
    private var listContent: NSRect {
        let size = root.bounds.size, top = root.safeAreaInsets.top
        return NSRect(x: 0, y: top, width: size.width, height: max(0, size.height - top))
    }

    private func columns() -> [ListColumn] {
        let widths = model.app.columnWidths.map { CGFloat($0) }
        func width(_ index: Int) -> CGFloat { widths.indices.contains(index) ? widths[index] : 80 }
        return [
            ListColumn(title: "Filename", width: width(0)) { item, _ in item.name },
            ListColumn(title: "Status", width: width(1)) { item, state in
                switch state {
                case .queued: return "In queue"
                case .working(let progress): return String(format: "%.0f%%", progress * 100)
                case .failed: return "Error"
                case .stopped: return "Stopped"
                case nil: return item.isNew ? "Done" : "History"
                }
            },
            ListColumn(title: "Progress", width: width(2)) { item, _ in
                item.isNew ? item.host : TaskListView.dateFormatter.string(from: item.date)
            },
            ListColumn(title: "URL", width: 0) { item, _ in item.link.isEmpty ? item.filePath ?? "" : item.link }
        ]
    }

    func layoutContent() {
        let size = root.bounds.size
        guard size.width > 0, preview != nil else { return }

        let content = listContent
        let isEmpty = items.isEmpty
        let isList = settings.taskViewMode == .list

        emptyState.frame = content
        emptyState.isHidden = !isEmpty
        gridScroll.isHidden = isEmpty || isList
        listScroll.isHidden = isEmpty || !isList
        header.isHidden = isEmpty || !isList || !settings.showColumns

        let previewItem: HistoryItem? = {
            guard isList, !isEmpty, settings.imagePreview != .hide else { return nil }
            return selectedItems().first { thumbnails.memoryImage(for: $0.id) != nil
                || $0.filePath.map { HistoryStore.imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) } == true }
        }()
        let showPreview = isList && !isEmpty && (settings.imagePreview == .show || previewItem != nil)
        let atBottom = settings.imagePreviewLocation == .bottom
        preview.isHidden = !showPreview
        preview.atBottom = atBottom
        preview.item = previewItem
        let previewWidth = showPreview && !atBottom ? min(CGFloat(settings.imagePreviewWidth), max(120, content.width - 200)) : 0
        let previewHeight = showPreview && atBottom ? min(CGFloat(settings.imagePreviewHeight), max(80, content.height - 100)) : 0
        preview.frame = atBottom
            ? NSRect(x: content.minX, y: content.maxY - previewHeight, width: content.width, height: previewHeight)
            : NSRect(x: content.maxX - previewWidth, y: content.minY, width: previewWidth, height: content.height)

        gridScroll.frame = content
        let headerHeight = settings.showColumns ? TaskListHeaderView.height : 0
        header.frame = NSRect(x: content.minX, y: content.minY, width: content.width - previewWidth, height: headerHeight)
        listScroll.frame = NSRect(x: content.minX, y: content.minY + headerHeight, width: content.width - previewWidth,
                                  height: content.height - headerHeight - previewHeight)
        gridView.reload()
        listView.reload()
        header.needsDisplay = true
        emptyState.needsDisplay = true

        let toastWidth = min(content.width - 24, max(240, Text.width(toastView.message, Theme.font()) + 52))
        toastView.frame = NSRect(x: content.midX - toastWidth / 2, y: content.maxY - 56, width: toastWidth, height: 40)
    }

    /// Reads the list again from the history.
    func itemsChanged() {
        var list = app.history.mainItems(limit: settings.recentTasksMaxCount)
        if !settings.recentTasksShowInMainWindow { list = list.filter(\.isNew) }
        if !settings.showMostRecentTaskFirst { list.reverse() }
        items = list
        selection.prune(Set(items.map(\.id)))
        layoutContent()
    }

    func statesChanged() {
        gridView.needsDisplay = true
        listView.needsDisplay = true
    }

    func selectionChanged() {
        gridView.needsDisplay = true
        listView.needsDisplay = true
        if settings.taskViewMode == .list { layoutContent() }
    }

    // MARK: Appearance

    func applyAppearance() {
        window.appearance = NSAppearance(named: Theme.current.isDark ? .darkAqua : .aqua)
        window.backgroundColor = Theme.current.background
        sidebar.compact = Theme.compact
        toolbar.refresh()
        [root, gridView, listView, header, preview, emptyState, toastView].forEach { $0?.needsDisplay = true }
    }

    func toggleTheme() {
        model.app.theme = Theme.current.isDark ? .light : .dark
        app.settingsChanged()
    }

    func applyWindowLevel() {
        window.level = settings.alwaysOnTop ? .floating : .normal
        toolbar.refresh()
    }

    func toggleAlwaysOnTop() {
        model.app.alwaysOnTop.toggle()
        app.tasks.play(.action, task: model.tasks)
        applyWindowLevel()
    }

    func toggleViewMode() {
        model.app.taskViewMode = settings.taskViewMode == .list ? .thumbnails : .list
        toolbar.refresh()
        layoutContent()
    }

    func showToast(_ message: String) {
        DebugLog.write(message)
        toastView.message = message
        toastView.isHidden = false
        layoutContent()
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.toastView.isHidden = true }
        }
    }

    // MARK: Window

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if app.history.rescan() { app.historyChanged() }
    }

    /// Closing hides ShareX; it keeps running in the menu bar, as it does in the Windows tray.
    /// Without the menu bar icon, closing quits.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NativeMenu.shared.close()
        saveFrame()
        if settings.showTray {
            window.orderOut(nil)
            app.updateDockIcon(afterClosing: true)
        } else {
            NSApp.terminate(nil)
        }
        return false
    }

    // MARK: Items

    func selectedItems() -> [HistoryItem] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return selection.ids.compactMap { byID[$0] }
    }

    func state(of item: HistoryItem) -> TaskState? { app.tasks.states[item.id] }

    func copy(_ lines: [String]) { actions.copy(lines) }

    private var actions: ItemActions { ItemActions(app: app, selected: selectedItems()) }

    private func showImage(_ item: HistoryItem) {
        let pictures = items.filter { thumbnails.memoryImage(for: $0.id) != nil
            || $0.filePath.map { HistoryStore.imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) } == true }
        viewer.show(item, among: pictures, over: window)
    }

    /// A click on a card: its title opens the link or file, and its picture follows the setting.
    func open(_ item: HistoryItem, fromTitle: Bool) {
        let actions = ItemActions(app: app, selected: [item])
        if fromTitle { return actions.openDefault() }
        let isImage = thumbnails.memoryImage(for: item.id) != nil
            || item.filePath.map { HistoryStore.imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) } == true
        switch settings.thumbnailClickAction {
        case .standard: if isImage { showImage(item) } else { actions.openDefault() }
        case .select: break
        case .openImageViewer: if isImage { showImage(item) }
        case .openFile: actions.openFile()
        case .openFolder: actions.showInFinder()
        case .openURL: ItemActions.open(item.link)
        }
    }

    func doubleClicked(_ item: HistoryItem) {
        if settings.taskViewMode == .list {
            ItemActions(app: app, selected: [item]).openDefault()
        } else if settings.thumbnailClickAction == .select {
            ItemActions(app: app, selected: [item]).openFile()
        }
    }

    func removeSelected() {
        // Items still uploading stay until they finish or are stopped.
        let ids = Set(selection.ids.filter { id in
            switch app.tasks.states[id] {
            case .queued, .working: return false
            default: return true
            }
        })
        guard !ids.isEmpty else { return }
        app.tasks.forget(ids)
        app.history.removeFromMain(ids)
        thumbnails.forget(ids.subtracting(app.history.items.map(\.id)))
        app.historyChanged()
    }

    func clearTasks() {
        selection.selectAll(items.map(\.id))
        removeSelected()
        selection.clear()
    }

    // MARK: Menus

    func emptyMenu() -> [MenuEntry] {
        let list = settings.taskViewMode == .list
        return [
            MenuEntry(title: list ? "Clear task list" : "Clear thumbnail view", icon: "clear-list", isEnabled: !items.isEmpty) {
                [unowned self] in clearTasks()
            },
            MenuEntry(title: list ? "Switch to thumbnail view" : "Switch to list view", icon: list ? "grid" : "list-view") {
                [unowned self] in toggleViewMode()
            }
        ]
    }

    func menu(onItem: Bool) -> [MenuEntry] {
        let selected = selectedItems()
        guard onItem, let first = selected.first else { return emptyMenu() }
        let actions = self.actions
        var entries: [MenuEntry] = []
        let working = selected.contains { item in
            switch app.tasks.states[item.id] {
            case .queued, .working: return true
            default: return false
            }
        }
        if case .failed(let message) = app.tasks.states[first.id] {
            entries.append(MenuEntry(title: "Show errors...", icon: "warning") { Dialogs.message("\(first.name) failed", message) })
        }
        if working {
            entries.append(MenuEntry(title: "Stop upload", icon: "circle-stop") { [unowned self] in app.tasks.stop(selection.ids) })
        } else {
            entries += actions.common()
            entries.append(MenuEntry(title: "Delete selected item", icon: "trash", shortcut: "⌫") { [unowned self] in removeSelected() })
            if selected.contains(where: { $0.filePath != nil && !app.history.missing.contains($0.id) }) {
                entries.append(MenuEntry(title: "Delete selected file...", icon: "file-delete", shortcut: "⇧⌫") { [unowned self] in
                    actions.deleteFiles(from: window, alsoHistory: false)
                })
            }
        }
        entries.append(.separator)
        entries += emptyMenu()
        return entries
    }

    // MARK: Keyboard

    func handleKey(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let ids = items.map(\.id)

        func move(_ step: Int) {
            if let index = selection.move(by: step, ids: ids, extend: shift) {
                selectionChanged()
                let active: TaskItemsView = settings.taskViewMode == .list ? listView : gridView
                active.scrollToItem(index)
            }
        }

        switch event.keyCode {
        case 53: window.performClose(nil)                              // Escape
        case 126 where !command: move(-1)                              // Up
        case 125 where !command: move(1)                               // Down
        case 123 where settings.taskViewMode == .thumbnails: move(-1)  // Left
        case 124 where settings.taskViewMode == .thumbnails: move(1)   // Right
        case 115: move(-ids.count)                                     // Home
        case 119: move(ids.count)                                      // End
        case 51, 117:                                                  // Delete
            if shift { actions.deleteFiles(from: window, alsoHistory: false) } else { removeSelected() }
        default:
            let key = event.charactersIgnoringModifiers?.lowercased()
            if key == "a", command {
                selection.selectAll(ids)
                selectionChanged()
            } else if key == "v", command {
                app.tasks.uploadClipboard(task: model.tasks)
            } else {
                return actions.handle(event)
            }
        }
        return true
    }

    // MARK: Rendering the interface to files

    func prepareSnapshot(size: NSSize) {
        window.setContentSize(size)
        split.view.frame = NSRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        split.view.layoutSubtreeIfNeeded()
        sidebar.fit()
        layoutContent()
        root.layoutSubtreeIfNeeded()
        for item in items {
            thumbnails.preload(item, fitting: gridView.decodeSize)
            thumbnails.preload(item, fitting: CGSize(width: 1600, height: 1600))
        }
        func invalidate(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(invalidate)
        }
        invalidate(snapshotView)
    }

    /// The whole window, title bar included.
    var snapshotView: NSView { window.contentView?.superview ?? split.view }
}
