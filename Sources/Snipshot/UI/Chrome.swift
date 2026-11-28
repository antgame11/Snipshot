// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The main window's toolbar and sidebar: ShareX's title bar buttons and navigation column as the
// system's own, which macOS draws in Liquid Glass.

import AppKit

struct NavigationSection {
    var title: String
    var icon: String
    // Comes before the submenu closure so that a trailing closure is the action.
    var action: (() -> Void)? = nil
    var children: (() -> [MenuEntry])? = nil
}

/// A sidebar row that can be highlighted, since choosing one runs a command rather than leaving it
/// selected.
final class SidebarRowView: NSTableRowView {
    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    override func prepareForReuse() { super.prepareForReuse(); isHovered = false }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isHovered else { return }
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 6, yRadius: 6).fill()
    }
}

/// The sidebar's table, which alone knows which row is under the pointer. Rows that each watch for
/// the pointer can miss it leaving when it moves quickly, and stay highlighted.
final class SidebarTable: NSTableView {
    private(set) var hoveredRow = -1
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover(row: -1) }

    func hover(at point: NSPoint) { hover(row: visibleRect.contains(point) ? row(at: point) : -1) }

    /// Highlights one row and no other.
    private func hover(row: Int) {
        hoveredRow = row
        enumerateAvailableRowViews { view, index in (view as? SidebarRowView)?.isHovered = index == row }
    }

    /// Looks again at where the pointer is, after something that kept its movements to itself, such
    /// as a menu.
    func hoverUnderPointer() {
        guard let window, window.isVisible else { return hover(row: -1) }
        hover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
}

/// A scroll view that stays put. The sidebar uses one for its place under the toolbar, and sizes its
/// rows to fit.
private final class StillScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}

/// The navigation column as a source list.
@MainActor
final class SidebarController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    enum Row {
        case header(String)
        case section(NavigationSection)
    }

    /// Where each group of the navigation begins, and its heading. A blank one only sets a row apart.
    private static let groups = [0: "Actions", 2: "Library", 5: "Tasks", 9: ""]

    let table = SidebarTable()
    private(set) var rows: [Row] = []
    var compact = false { didSet { if compact != oldValue { fit() } } }
    /// The least and most a row is tall, and a heading beside it.
    static let rowHeights: ClosedRange<CGFloat> = 22...30
    private static func headerHeight(_ row: CGFloat) -> CGFloat { max(18, (row * 0.8).rounded(.down)) }
    private static let gap: CGFloat = 4
    private var rowHeight: CGFloat = 30

    init(sections: [NavigationSection]) {
        super.init(nibName: nil, bundle: nil)
        for (index, section) in sections.enumerated() {
            if let title = Self.groups[index] { rows.append(.header(title)) }
            rows.append(.section(section))
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.style = .sourceList
        table.backgroundColor = .clear
        table.floatsGroupRows = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.setAccessibilityLabel("Navigation")
        table.rowSizeStyle = .custom
        table.intercellSpacing = NSSize(width: table.intercellSpacing.width, height: 0)
        let scroll = StillScrollView(frame: NSRect(x: 0, y: 0, width: 230, height: 600))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.documentView = table
        view = scroll
    }

    /// The one column is as wide as the sidebar.
    override func viewDidLayout() {
        super.viewDidLayout()
        fit()
    }

    /// Makes the column as wide as the sidebar, and the rows as tall as lets them all show.
    func fit() {
        guard let scroll = table.enclosingScrollView, !rows.isEmpty else { return }
        let clip = scroll.contentView
        table.setFrameSize(NSSize(width: clip.bounds.width, height: table.frame.height))
        table.sizeLastColumnToFit()
        let room = clip.bounds.height - scroll.contentInsets.top - scroll.contentInsets.bottom
        let most = compact ? 26 : Self.rowHeights.upperBound
        var height = most
        // The table's own margins are what its height holds beyond the rows.
        let margins = max(0, table.rect(ofRow: rows.count - 1).maxY - contentHeight(rowHeight)) + table.rect(ofRow: 0).minY
        while height > Self.rowHeights.lowerBound, contentHeight(height) + margins > room { height -= 1 }
        if height != rowHeight {
            rowHeight = height
            table.noteHeightOfRows(withIndexesChanged: IndexSet(rows.indices))
        }
        // Whatever moved it, the list starts at the top.
        clip.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(clip)
    }

    private func contentHeight(_ row: CGFloat) -> CGFloat {
        rows.reduce(0) { total, item in
            if case .header(let title) = item { return total + (title.isEmpty ? Self.gap : Self.headerHeight(row)) }
            return total + row
        }
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header(let title) = rows[row] { return title.isEmpty ? Self.gap : Self.headerHeight(rowHeight) }
        return rowHeight
    }

    @objc private func clicked() { activate(table.clickedRow) }

    /// Runs the command of a row, or opens its menu beside it.
    func activate(_ row: Int) {
        guard rows.indices.contains(row), case .section(let section) = rows[row] else { return }
        if let action = section.action {
            action()
            // What opened may cover the row without the pointer ever leaving it.
            return table.hover(at: NSPoint(x: -1, y: -1))
        }
        guard let children = section.children else { return }
        let rect = table.rect(ofRow: row)
        NativeMenu.menu(children()).popUp(positioning: nil, at: NSPoint(x: rect.maxX - 8, y: rect.minY), in: table)
        // The menu has closed, and kept the pointer's movements while it was open.
        table.hoverUnderPointer()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if case .section = rows[row] { return SidebarRowView() }
        return nil
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.textField = text
        cell.addSubview(text)
        switch rows[row] {
        case .header(let title):
            text.stringValue = title
            text.font = .systemFont(ofSize: 11, weight: .semibold)
            text.textColor = .secondaryLabelColor
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        case .section(let section):
            // ShareX marks commands that open a window with dots, which a sidebar does not need.
            text.stringValue = section.title.replacingOccurrences(of: "...", with: "")
            text.font = .systemFont(ofSize: 13)
            cell.setAccessibilityLabel(section.title)
            let image = NSImageView(image: Symbol.image(section.icon) ?? NSImage())
            // Icons are the color of text, white in dark mode, as the toolbar's are.
            image.contentTintColor = .labelColor
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.imageView = image
            cell.addSubview(image)
            let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Opens a menu")?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold)) ?? NSImage())
            chevron.contentTintColor = .labelColor
            chevron.isHidden = section.children == nil
            chevron.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(chevron)
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 20),
                text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                text.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -4),
                chevron.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                chevron.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        return cell
    }
}

/// The main window's toolbar.
@MainActor
final class MainToolbar: NSObject, NSToolbarDelegate, NSMenuDelegate {
    static let capture = NSToolbarItem.Identifier("capture")
    static let upload = NSToolbarItem.Identifier("upload")
    static let view = NSToolbarItem.Identifier("view")
    static let pin = NSToolbarItem.Identifier("pin")
    static let theme = NSToolbarItem.Identifier("theme")
    static let settings = NSToolbarItem.Identifier("settings")

    let toolbar = NSToolbar(identifier: "main")
    private unowned let controller: MainController
    private let captureMenu = NSMenu()
    private let uploadMenu = NSMenu()
    private(set) var viewGroup: NSToolbarItemGroup?
    private(set) var pinItem: NSToolbarItem?
    private(set) var themeItem: NSToolbarItem?

    init(controller: MainController) {
        self.controller = controller
        super.init()
        captureMenu.delegate = self
        uploadMenu.delegate = self
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, Self.capture, Self.upload, .flexibleSpace, Self.view, Self.pin, Self.theme,
         Self.settings]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let builder = MenuBuilder(app: controller.app, tray: false)
        NativeMenu.fill(menu, with: menu === captureMenu ? builder.capture() : builder.upload())
    }

    private func symbol(_ name: String, _ label: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage()
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func button(_ label: String, _ image: String, _ action: Selector) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = label
            item.toolTip = label
            item.image = symbol(image, label)
            item.isBordered = true
            item.target = self
            item.action = action
            return item
        }
        func menuButton(_ label: String, _ image: String, _ menu: NSMenu) -> NSToolbarItem {
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.label = label
            item.toolTip = label
            item.image = symbol(image, label)
            item.menu = menu
            return item
        }
        switch identifier {
        case Self.capture: return menuButton("Capture", "camera", captureMenu)
        case Self.upload: return menuButton("Upload", "square.and.arrow.up", uploadMenu)
        case Self.view:
            let group = NSToolbarItemGroup(itemIdentifier: identifier,
                                           images: [symbol("square.grid.2x2", "Thumbnail view"), symbol("list.bullet", "List view")],
                                           selectionMode: .selectOne, labels: ["Thumbnails", "List"], target: self,
                                           action: #selector(chooseView))
            group.label = "View"
            viewGroup = group
            refresh()
            return group
        case Self.pin:
            let item = button("Always on top", "pin", #selector(togglePin))
            pinItem = item
            refresh()
            return item
        case Self.theme:
            let item = button("Toggle theme", "circle.lefthalf.filled", #selector(toggleTheme))
            themeItem = item
            return item
        case Self.settings: return button("Application settings", "gearshape", #selector(showSettings))
        default: return nil
        }
    }

    func refresh() {
        viewGroup?.selectedIndex = controller.settings.taskViewMode == .list ? 1 : 0
        let pinned = controller.settings.alwaysOnTop
        pinItem?.image = symbol(pinned ? "pin.fill" : "pin", "Always on top")
    }

    @objc private func chooseView(_ group: NSToolbarItemGroup) {
        if (group.selectedIndex == 1) != (controller.settings.taskViewMode == .list) { controller.toggleViewMode() }
    }

    @objc private func togglePin() { controller.toggleAlwaysOnTop() }
    @objc private func toggleTheme() { controller.toggleTheme() }
    @objc private func showSettings() { controller.app.showApplicationSettings() }
}
