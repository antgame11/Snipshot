// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's History and Image History windows.

import AppKit
import SnipshotCore

private final class HistoryRoot: FlippedView {
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        onLayout?()
    }
    override func draw(_ dirtyRect: NSRect) {
        Theme.current.background.setFill()
        bounds.fill()
    }
}

private final class StatusBar: FlippedView {
    var text = "" { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        theme.toolbar.setFill()
        bounds.fill()
        theme.separator.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        Text.draw(text, in: bounds.insetBy(dx: 10, dy: 0), font: Theme.font(12))
    }
}

@MainActor
final class HistoryWindow: NSObject, NSWindowDelegate, ItemsHost {
    enum Style { case table, images }

    let window: NSWindow
    private unowned let app: AppDelegate
    private let style: Style
    var selection = Selection()
    private(set) var items: [HistoryItem] = []
    var thumbnails: ThumbnailCache { app.main.thumbnails }
    var settings: ApplicationSettings { app.model.app }
    var filter = HistoryFilter()

    private let root = HistoryRoot()
    private let toolbar = FormView()
    private let scroll = NSScrollView()
    private let header = TaskListHeaderView()
    private var itemsView: TaskItemsView!
    private var preview: ImagePreviewView!
    private let status = StatusBar()
    private var period = 0
    private var widths: [CGFloat] = [150, 260, 70, 130]
    private lazy var viewer = ImageViewer(thumbnails: app.main.thumbnails)

    init(app: AppDelegate, style: Style) {
        self.app = app
        self.style = style
        let size = style == .table ? NSSize(width: 1300, height: 700) : NSSize(width: 1100, height: 720)
        let screen = NSScreen.main?.visibleFrame.size ?? size
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: min(size.width, screen.width), height: min(size.height, screen.height - 30)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = style == .table ? "Snipshot - History" : "Snipshot - Image History"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 760, height: 420)
        window.center()
        if app.model.app.historyRememberSearch { filter.text = app.model.app.historySearch }

        if style == .table {
            let list = TaskListView(host: self)
            list.columns = { [unowned self] in columns() }
            itemsView = list
            header.columns = { [unowned self] in columns() }
            header.resize = { [unowned self] index, delta in
                widths[index] = max(40, widths[index] + delta)
                itemsView.needsDisplay = true
            }
        } else {
            itemsView = ThumbnailGridView(host: self)
        }
        preview = ImagePreviewView(host: self)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = itemsView
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
        thumbnails.onLoad { [weak self] in
            self?.itemsView.needsDisplay = true
            self?.preview.needsDisplay = true
        }

        toolbar.inset = NSEdgeInsets(top: 8, left: 10, bottom: 4, right: 10)
        toolbar.onChange = { [weak self] in self?.reload() }
        buildToolbar()
        root.onLayout = { [unowned self] in layoutContent() }
        [toolbar, header, scroll, preview, status].forEach { root.addSubview($0) }
        window.contentView = root
        applyTheme()
        reload()
    }

    @objc private func scrolled() {
        window.invalidateCursorRects(for: itemsView)
        (itemsView as? ThumbnailGridView)?.updateToolTips()
    }

    private func columns() -> [ListColumn] {
        [
            ListColumn(title: "Date", width: widths[0]) { item, _ in TaskListView.dateFormatter.string(from: item.date) },
            ListColumn(title: "File name", width: widths[1]) { item, _ in item.name },
            ListColumn(title: "Type", width: widths[2]) { item, _ in item.type.rawValue },
            ListColumn(title: "Host", width: widths[3]) { item, _ in item.host },
            ListColumn(title: "URL", width: 0) { item, _ in item.link.isEmpty ? item.filePath ?? "" : item.link }
        ]
    }

    private func buildToolbar() {
        let search = Input(placeholder: "Search file names and tags", get: { [unowned self] in filter.text }, set: { [unowned self] value in
            filter.text = value
            if app.model.app.historyRememberSearch { app.model.app.historySearch = value }
        })
        var row: [FormControl] = [search]
        row.append(Combo(width: 170, options: { [("All types", HistoryItem.Kind?.none)] + HistoryItem.Kind.allCases.map { ($0.rawValue, $0) } },
                         get: { [unowned self] in filter.type }, set: { [unowned self] in filter.type = $0 }))
        row.append(Combo(width: 220, options: { [unowned self] in [("All hosts", String?.none)] + app.history.hosts.map { ($0, $0) } },
                         get: { [unowned self] in filter.host }, set: { [unowned self] in filter.host = $0 }))
        row.append(Combo(width: 170, options: { [("Any date", 0), ("Today", 1), ("Past 7 days", 7), ("Past 30 days", 30), ("Past year", 365)] },
                         get: { [unowned self] in period }, set: { [unowned self] days in
                             period = days
                             let today = Calendar.current.startOfDay(for: Date())
                             filter.from = days == 0 ? nil : Calendar.current.date(byAdding: .day, value: -(days - 1), to: today)
                         }))
        var second: [FormControl] = [
            Check("Favorites", get: { [unowned self] in filter.favoritesOnly }, set: { [unowned self] in filter.favoritesOnly = $0 }),
            Check("Remember search text", get: { [unowned self] in app.model.app.historyRememberSearch }, set: { [unowned self] on in
                app.model.app.historyRememberSearch = on
                app.model.app.historySearch = on ? filter.text : ""
            })
        ]
        if style == .images {
            second.append(Check("Hide missing files", get: { [unowned self] in app.model.app.imageHistoryHideMissing },
                                set: { [unowned self] in app.model.app.imageHistoryHideMissing = $0 }))
        }
        second.append(Buttons([
            Buttons.Button("Stats") { [unowned self] in app.showStats() },
            Buttons.Button("Import folder...") { [unowned self] in importFolder() }
        ]))
        toolbar.set([Columns(row), Columns(second)])
    }

    private func importFolder() {
        guard let folder = Dialogs.files(directories: true, multiple: false, title: "Choose a folder of images or videos to add").first else {
            return
        }
        let wanted = HistoryStore.imageExtensions.union(HistoryStore.videoExtensions)
        let known = Set(app.history.items.compactMap(\.filePath))
        var added = 0
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                   options: [.skipsHiddenFiles])
        var new: [HistoryItem] = []
        while let url = found?.nextObject() as? URL {
            let path = HistoryStore.normalized(url.path)
            guard wanted.contains(url.pathExtension.lowercased()), !known.contains(path),
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            var item = HistoryItem(filePath: path, name: url.lastPathComponent, date: values.contentModificationDate ?? Date(),
                                   type: HistoryStore.imageExtensions.contains(url.pathExtension.lowercased()) ? .image : .file)
            item.inMainWindow = false
            new.append(item)
            added += 1
        }
        app.history.importItems(new)
        app.historyChanged()
        Dialogs.message("Import finished", "Added \(added) item(s) to the history.")
    }

    func reload() {
        var list = app.history.items.filter(filter.matches)
        if style == .images {
            let missing = app.history.missing
            let memory = thumbnails
            list = list.filter { item in
                guard HistoryStats.kind(of: item) != .other else { return false }
                if app.model.app.imageHistoryHideMissing {
                    return item.filePath != nil ? !missing.contains(item.id) : memory.memoryImage(for: item.id) != nil
                }
                return true
            }
        }
        items = list
        selection.prune(Set(items.map(\.id)))
        layoutContent()
    }

    func applyTheme() {
        window.appearance = NSAppearance(named: Theme.current.isDark ? .darkAqua : .aqua)
        func invalidate(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(invalidate)
        }
        invalidate(root)
        toolbar.refresh()
    }

    private func layoutContent() {
        let size = root.bounds.size
        guard size.width > 0 else { return }
        let toolbarHeight = toolbar.arrange(width: size.width)
        toolbar.frame = NSRect(x: 0, y: 0, width: size.width, height: toolbarHeight)
        let statusHeight: CGFloat = 26
        let bottom = size.height - statusHeight
        let item = style == .table ? selectedItems().first : nil
        let previewWidth: CGFloat = style == .table ? min(360, size.width / 3) : 0
        preview.isHidden = style != .table
        preview.item = item
        preview.frame = NSRect(x: size.width - previewWidth, y: toolbarHeight, width: previewWidth, height: bottom - toolbarHeight)
        header.isHidden = style != .table
        let top = toolbarHeight + (style == .table ? TaskListHeaderView.height : 0)
        header.frame = NSRect(x: 0, y: toolbarHeight, width: size.width - previewWidth, height: TaskListHeaderView.height)
        scroll.frame = NSRect(x: 0, y: top, width: size.width - previewWidth, height: max(0, bottom - top))
        status.frame = NSRect(x: 0, y: bottom, width: size.width, height: statusHeight)
        let chosen = selection.ids.count
        status.text = items.isEmpty ? "No history items" : "\(items.count) item(s)" + (chosen > 1 ? ", \(chosen) selected" : "")
        itemsView.reload()
    }

    func show() {
        app.history.rescan()
        reload()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(itemsView)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResize(_ notification: Notification) { layoutContent() }
    func windowWillClose(_ notification: Notification) { NativeMenu.shared.close() }

    func selectedItems() -> [HistoryItem] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return selection.ids.compactMap { byID[$0] }
    }

    // MARK: ItemsHost

    func selectionChanged() { layoutContentKeepingScroll() }

    private func layoutContentKeepingScroll() {
        preview.item = style == .table ? selectedItems().first : nil
        let chosen = selection.ids.count
        status.text = items.isEmpty ? "No history items" : "\(items.count) item(s)" + (chosen > 1 ? ", \(chosen) selected" : "")
        itemsView.needsDisplay = true
    }

    func state(of item: HistoryItem) -> TaskState? { app.tasks.states[item.id] }

    func copy(_ lines: [String]) { ItemActions(app: app, selected: []).copy(lines) }

    func open(_ item: HistoryItem, fromTitle: Bool) {
        if style == .table && !fromTitle {
            show(item)
        } else if fromTitle {
            ItemActions(app: app, selected: [item]).openDefault()
        } else {
            show(item)
        }
    }

    private func show(_ item: HistoryItem) {
        let pictures = items.filter { $0.filePath.map { HistoryStore.imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) } ?? false }
        if pictures.contains(where: { $0.id == item.id }) || thumbnails.memoryImage(for: item.id) != nil {
            viewer.show(item, among: pictures.isEmpty ? [item] : pictures, over: window)
        } else {
            ItemActions(app: app, selected: [item]).openDefault()
        }
    }

    func doubleClicked(_ item: HistoryItem) {
        if style == .table { ItemActions(app: app, selected: [item]).openDefault() }
    }

    private func edit(_ item: HistoryItem) {
        guard let tag = Dialogs.text("Tag for \(item.name)", initial: item.tag, button: "Save") else { return }
        app.history.update(item.id) { $0.tag = tag }
        app.historyChanged()
    }

    private func rename(_ item: HistoryItem) {
        guard let path = item.filePath, let entered = Dialogs.text("Rename file", initial: (path as NSString).lastPathComponent,
                                                                  button: "Rename") else { return }
        let name = NameParser.sanitizeFileName(entered)
        guard !name.isEmpty else { return }
        let target = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(name)
        do {
            // Moving refuses to replace an existing file.
            try FileManager.default.moveItem(at: URL(fileURLWithPath: path), to: target)
            app.history.update(item.id) {
                $0.filePath = target.path
                $0.name = name
            }
            app.historyChanged()
        } catch {
            Dialogs.message("Could not rename the file", error.localizedDescription)
        }
    }

    private func deleteFromHistory() {
        let ids = Set(selection.ids)
        guard !ids.isEmpty,
              !app.model.app.showFileDeleteConfirmation
                || Dialogs.confirm("Delete \(ids.count) item(s) from history?", detail: "Files are not deleted.", button: "Delete") else {
            return
        }
        app.tasks.forget(ids)
        app.history.delete(ids)
        app.historyChanged()
    }

    func menu(onItem: Bool) -> [MenuEntry] {
        let chosen = selectedItems()
        guard onItem, let first = chosen.first else { return [] }
        let actions = ItemActions(app: app, selected: chosen)
        var entries = actions.common()
        entries.append(.separator)
        entries.append(MenuEntry(title: "Favorite", icon: "heart", isChecked: first.favorite, toggle: .checkBox, action: { [unowned self] in
            for item in chosen { app.history.update(item.id) { $0.favorite = !first.favorite } }
            app.historyChanged()
        }))
        entries.append(MenuEntry(title: "Edit tag...", icon: "tag") { [unowned self] in edit(first) })
        if first.filePath != nil {
            entries.append(MenuEntry(title: "Rename file...", icon: "edit") { [unowned self] in rename(first) })
        }
        entries.append(MenuEntry(title: "Delete from history...", icon: "trash", shortcut: "⌫") { [unowned self] in deleteFromHistory() })
        if chosen.contains(where: { $0.filePath != nil }) {
            entries.append(MenuEntry(title: "Delete file and history item...", icon: "file-delete", shortcut: "⇧⌫") { [unowned self] in
                actions.deleteFiles(from: window, alsoHistory: true)
            })
        }
        return entries
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let ids = items.map(\.id)
        let shift = event.modifierFlags.contains(.shift)
        let step: Int?
        switch event.keyCode {
        case 126, 123: step = -1
        case 125, 124: step = 1
        case 115: step = -ids.count
        case 119: step = ids.count
        default: step = nil
        }
        if let step {
            if let index = selection.move(by: step, ids: ids, extend: shift) {
                selectionChanged()
                itemsView.scrollToItem(index)
            }
            return true
        }
        if event.keyCode == 53 {
            window.close()
            return true
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            if shift { ItemActions(app: app, selected: selectedItems()).deleteFiles(from: window, alsoHistory: true) }
            else { deleteFromHistory() }
            return true
        }
        return ItemActions(app: app, selected: selectedItems()).handle(event)
    }

    func prepareSnapshot(size: NSSize) -> NSView {
        window.setContentSize(size)
        root.frame = NSRect(origin: .zero, size: size)
        reload()
        if let first = items.first { selection.click(0, ids: [first.id], toggle: false, extend: false) }
        layoutContent()
        root.layoutSubtreeIfNeeded()
        for item in items {
            if let grid = itemsView as? ThumbnailGridView { thumbnails.preload(item, fitting: grid.decodeSize) }
            thumbnails.preload(item, fitting: CGSize(width: 1600, height: 1600))
        }
        applyTheme()
        return root
    }
}
