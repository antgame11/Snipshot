// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Renders the interface into image files and checks the app from end to end without the screen
// permission. Everything happens in a temporary folder, with a private clipboard and a server on
// this computer.

import AppKit
import AVFoundation
import SnipshotCore

@MainActor
enum Snapshot {
    private static var failures = 0
    private static var passes = 0

    private static func check(_ condition: Bool, _ message: String) {
        if condition { passes += 1 } else { failures += 1; print("FAIL \(message)") }
    }

    static func sample(_ width: Int, _ height: Int, hue: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ rect: CGRect, _ saturation: CGFloat, _ brightness: CGFloat) {
            let color = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1).usingColorSpace(.sRGB)!
            context.setFillColor(color.cgColor)
            // Rectangles are given from the top left.
            context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
        }
        let w = CGFloat(width), h = CGFloat(height)
        fill(CGRect(x: 0, y: 0, width: w, height: h), 0.35, 0.92)
        fill(CGRect(x: 0, y: 0, width: w, height: h * 0.09), 0.7, 0.55)
        fill(CGRect(x: w * 0.04, y: h * 0.16, width: w * 0.24, height: h * 0.74), 0.5, 0.75)
        for row in 0..<9 {
            fill(CGRect(x: w * 0.33, y: h * (0.18 + CGFloat(row) * 0.08), width: w * (0.3 + CGFloat((row * 7) % 5) * 0.07),
                        height: h * 0.035), 0.6, 0.4)
        }
        return context.makeImage()!
    }

    private static var output = URL(fileURLWithPath: "/")

    private static func render(_ view: NSView, _ name: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return check(false, "render \(name)") }
        view.cacheDisplay(in: view.bounds, to: rep)
        let data = rep.representation(using: .png, properties: [:])
        check(data.map { (try? $0.write(to: output.appendingPathComponent("\(name).png"))) != nil } == true, "render \(name)")
    }

    /// Waits until `condition` holds, for at most ten seconds.
    private static func wait(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private static func quietModel(_ root: URL, _ name: String) -> AppModel {
        let model = AppModel(folder: root.appendingPathComponent(name),
                             defaultScreenshotsFolder: root.appendingPathComponent("\(name)-shots"))
        model.tasks.general.playSoundAfterCapture = false
        model.tasks.general.playSoundAfterUpload = false
        model.tasks.general.playSoundAfterAction = false
        model.app.proxyMethod = .none
        model.app.theme = .dark
        model.app.useSystemAccentColor = false
        return model
    }

    static func run(output folder: URL) async -> Int32 {
        output = folder
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("sharex-checks-\(UUID().uuidString)")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("sharex.checks.\(UUID().uuidString)"))
        defer {
            pasteboard.releaseGlobally()
            try? manager.removeItem(at: root)
        }
        do {
            try manager.createDirectory(at: output, withIntermediateDirectories: true)
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            appAccent()
            let app = try mainWindow(root)
            menus(app)
            settingsWindows(app)
            interaction(app)
            historyWindows(app)
            notifications()
            dockIcon()
            region()
            drawingTools()
            regionShapes()
            toolbarSizes()
            toolbarCustomization(app)
            recordingViews()
            setupBar()
            barSettings(app)
            try persistence(root)
            try renaming(root)
            try await tasks(root, pasteboard)
            try await recordings(root, pasteboard)
            try await sounds(root, pasteboard)
            try await signIn()
            try watching(root)
        } catch {
            check(false, "the checks stopped: \(error)")
        }
        print("\(passes) checks passed, \(failures) failed.")
        return failures == 0 ? 0 : 1
    }

    /// Run from the app bundle, which declares the accent: gray controls, and window buttons that
    /// keep their colors, as they would not if the whole app were set to Graphite.
    private static func appAccent() {
        guard Bundle.main.object(forInfoDictionaryKey: "NSAccentColorName") != nil,
              UserDefaults.standard.object(forKey: "AppleAccentColor") == nil,
              let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return }
        check(abs(accent.redComponent - accent.blueComponent) < 0.05 && abs(accent.redComponent - accent.greenComponent) < 0.05,
              "the app's accent is gray: \(accent)")
        check(NSColor.currentControlTint != .graphiteControlTint, "the window buttons keep their colors")
    }

    // MARK: Main window and menus

    private static func mainWindow(_ root: URL) throws -> AppDelegate {
        let empty = AppDelegate(model: quietModel(root, "empty"), isSnapshot: true)
        empty.createInterface()
        let size = NSSize(width: 1080, height: 720)
        empty.main.prepareSnapshot(size: size)
        render(empty.main.snapshotView, "main-empty")

        let model = quietModel(root, "full")
        let folder = model.defaultScreenshotsFolder.appendingPathComponent("2026-11")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sizes = [(1920, 1080), (900, 1200), (1440, 900), (640, 480), (2400, 800), (1280, 720), (500, 500), (1600, 1000), (800, 600)]
        for (index, pixels) in sizes.enumerated() {
            let name = ["Safari_k3Jd9sLq2P", "Terminal_Qm4nTz81Ab", "Finder_9cVbX2mKd1"][index % 3] + "\(index).png"
            let url = folder.appendingPathComponent(name)
            try ImageEncoder.data(sample(pixels.0, pixels.1, hue: CGFloat(index) / CGFloat(sizes.count)), type: .png)!.write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(-index) * 40000)],
                                                  ofItemAtPath: url.path)
        }
        let app = AppDelegate(model: model, isSnapshot: true)
        app.createInterface()
        let main = app.main!
        check(main.items.count == sizes.count, "main window lists all \(sizes.count) images")
        for (index, item) in app.history.items.enumerated() {
            app.history.update(item.id) {
                $0.processName = ["Safari", "Terminal", "Finder"][index % 3]
                if index % 2 == 0 {
                    $0.url = "https://example.com/\(index).png"
                    $0.host = index % 4 == 0 ? "Imgur" : "Amazon S3"
                }
            }
        }
        main.itemsChanged()
        main.selection.click(1, ids: main.items.map(\.id), toggle: false, extend: false)
        main.prepareSnapshot(size: size)
        render(main.snapshotView, "main-thumbnails")

        model.app.theme = .light
        app.settingsChanged()
        main.prepareSnapshot(size: size)
        render(main.snapshotView, "main-light")
        model.app.theme = .dark
        model.app.compactMode = true
        model.app.accentColor = 0xE0662B
        app.settingsChanged()
        main.prepareSnapshot(size: size)
        render(main.snapshotView, "main-compact-accent")
        model.app.compactMode = false
        model.app.accentColor = ApplicationSettings.defaultAccentColor
        app.settingsChanged()

        main.toggleViewMode()
        main.prepareSnapshot(size: NSSize(width: 1200, height: size.height))
        render(main.snapshotView, "main-list")
        model.app.imagePreviewLocation = .bottom
        main.prepareSnapshot(size: NSSize(width: 1000, height: size.height))
        render(main.snapshotView, "main-list-bottom-preview")
        model.app.imagePreviewLocation = .side
        main.toggleViewMode()

        model.app.showMostRecentTaskFirst = false
        main.itemsChanged()
        check(main.items.first?.id == app.history.items.last?.id, "oldest first when chosen")
        model.app.showMostRecentTaskFirst = true
        model.app.recentTasksMaxCount = 3
        main.itemsChanged()
        check(main.items.count == 3, "recent task limit applies")
        model.app.recentTasksMaxCount = 0
        main.itemsChanged()

        main.prepareSnapshot(size: size)
        clicks(main)
        return app
    }

    /// The system's toolbar and sidebar carry ShareX's commands, and clicks reach the pictures.
    private static func clicks(_ main: MainController) {
        let items = main.toolbar.toolbar.items.map(\.itemIdentifier)
        check([MainToolbar.capture, MainToolbar.upload, MainToolbar.view, MainToolbar.pin, MainToolbar.theme, MainToolbar.settings]
            .allSatisfy(items.contains), "the toolbar has its buttons: \(items.map(\.rawValue))")
        check([NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .allSatisfy { main.window.standardWindowButton($0)?.isHidden == false }, "the window has the system's buttons")
        let titles = main.sidebar.rows.compactMap { row -> String? in
            if case .section(let section) = row { return section.title }
            return nil
        }
        check(titles == MenuBuilder(app: main.app, tray: false).navigation().map(\.title)
              && titles.count == 11 && main.sidebar.table.numberOfRows == titles.count + 4, "the sidebar lists the navigation in its groups")
        let pinned = main.settings.alwaysOnTop
        if let item = main.toolbar.pinItem, let target = item.target, let action = item.action {
            _ = target.perform(action, with: item)
            check(main.settings.alwaysOnTop != pinned && main.window.level == (pinned ? .normal : .floating), "the pin button works")
            _ = target.perform(action, with: item)
        } else {
            check(false, "the pin button exists")
        }
        if let group = main.toolbar.viewGroup, let target = group.target, let action = group.action {
            group.selectedIndex = 1
            _ = target.perform(action, with: group)
            check(main.settings.taskViewMode == .list, "the view switcher shows the list")
            group.selectedIndex = 0
            _ = target.perform(action, with: group)
            check(main.settings.taskViewMode == .thumbnails, "and the thumbnails again")
        } else {
            check(false, "the view switcher exists")
        }
        // The sidebar shows every row at once, down to the smallest window.
        for (height, compact) in [(CGFloat(480), false), (720, false), (480, true), (1000, false)] {
            main.sidebar.compact = compact
            main.prepareSnapshot(size: NSSize(width: 1080, height: height))
            let table = main.sidebar.table
            guard let scroll = table.enclosingScrollView else { check(false, "the sidebar has its place"); continue }
            let room = scroll.contentView.bounds.height - scroll.contentInsets.top - scroll.contentInsets.bottom
            let last = table.rect(ofRow: table.numberOfRows - 1)
            check(last.maxY <= room + 0.5 && room > 300,
                  "the sidebar fits a \(Int(height)) point window: \(last.maxY) in \(room)")
            check(scroll.contentView.bounds.minY == -scroll.contentInsets.top && !scroll.hasVerticalScroller
                  && scroll.verticalScrollElasticity == .none, "and does not scroll: \(scroll.contentView.bounds.minY)")
        }
        main.sidebar.compact = false
        main.prepareSnapshot(size: NSSize(width: 1080, height: 720))
        // Sidebar icons are the color of text, like the toolbar's.
        let navigation = main.sidebar.table
        let tints = (0..<navigation.numberOfRows).compactMap {
            (navigation.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.imageView?.contentTintColor
        }
        check(tints.count == 11 && tints.allSatisfy { $0 == .labelColor }, "every sidebar icon is white in dark mode: \(tints.count)")
        // Only the row under the pointer is highlighted, however fast it moves.
        let sidebar = main.sidebar.table
        func highlighted() -> [Int] {
            (0..<sidebar.numberOfRows).filter { (sidebar.rowView(atRow: $0, makeIfNecessary: true) as? SidebarRowView)?.isHovered == true }
        }
        _ = highlighted()
        for row in [1, 2, 7, 4, 14] {
            let frame = sidebar.rect(ofRow: row)
            sidebar.hover(at: NSPoint(x: frame.midX, y: frame.midY))
        }
        check(highlighted() == [14], "one row is highlighted: \(highlighted())")
        sidebar.mouseExited(with: mouse(.mouseMoved, .zero))
        check(highlighted().isEmpty, "none once the pointer leaves")

        // The menu bar menu opens against the menu bar.
        let screen = NSRect(x: 0, y: 0, width: 1470, height: 956), visible = NSRect(x: 0, y: 0, width: 1470, height: 923)
        let item = NSRect(x: 903, y: 911, width: 38, height: 57)
        check(AppDelegate.trayMenuOrigin(mouse: NSPoint(x: 920, y: 940), item: item, screen: screen, visible: visible, notch: 32)
              == NSPoint(x: 903, y: 917), "the menu opens under its icon, with room for its top edge")
        check(AppDelegate.trayMenuOrigin(mouse: NSPoint(x: 3000, y: 1070), item: item, screen: screen.offsetBy(dx: 1470, dy: 124),
                                         visible: visible.offsetBy(dx: 1470, dy: 124), notch: 0)
              == NSPoint(x: 2981, y: 1041), "on another display it opens under the pointer")
        check(AppDelegate.trayMenuOrigin(mouse: NSPoint(x: 920, y: 940), item: item, screen: screen, visible: screen, notch: 32).y == 918
              && AppDelegate.trayMenuOrigin(mouse: .zero, item: nil, screen: screen, visible: screen, notch: 0).y == 926,
              "a hidden menu bar is still allowed for")

        // The glass behind the sidebar cannot be drawn off screen, so its list is drawn on a plain color.
        let list = main.sidebar.table
        check(list.bounds.width >= 200 && list.tableColumns[0].width >= list.bounds.width - 40,
              "the sidebar's column fills it: \(list.bounds.width) \(list.tableColumns[0].width)")
        let sheet = FlippedView(frame: NSRect(x: 0, y: 0, width: list.bounds.width, height: list.bounds.height))
        sheet.appearance = NSAppearance(named: .darkAqua)
        sheet.wantsLayer = true
        sheet.layer?.backgroundColor = Theme.dark.panel.cgColor
        if let home = list.enclosingScrollView {
            home.documentView = nil
            sheet.addSubview(list)
            list.needsDisplay = true
            sheet.layoutSubtreeIfNeeded()
            render(sheet, "main-sidebar")
            list.removeFromSuperview()
            home.documentView = list
        }
        guard let content = main.window.contentView, let frame = content.superview else { return check(false, "window content") }
        func find(_ view: NSView) -> ThumbnailGridView? {
            (view as? ThumbnailGridView) ?? view.subviews.lazy.compactMap(find).first
        }
        if let grid = find(content) {
            let point = grid.convert(NSPoint(x: 60, y: 60), to: frame)
            check(content.superview?.hitTest(point) === grid, "thumbnails receive clicks")
        } else {
            check(false, "the thumbnails are shown")
        }
    }

    private static func mouse(_ type: NSEvent.EventType, _ location: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                           eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private static func menus(_ app: AppDelegate) {
        let builder = MenuBuilder(app: app, tray: false)
        let navigation = builder.navigation()
        var titles = navigation.map(\.title)
        var icons = Set(MenuBuilder.chromeIcons + AfterCaptureTask.menu.map(\.icon) + Job.allCases.map(\.icon))
        func collect(_ entries: [MenuEntry], depth: Int) {
            for entry in entries {
                if !entry.icon.isEmpty { icons.insert(entry.icon) }
                titles.append(entry.title)
                if depth < 2, let children = entry.children { collect(children(), depth: depth + 1) }
            }
        }
        for section in navigation {
            icons.insert(section.icon)
            if let children = section.children { collect(children(), depth: 0) }
        }
        app.model.app.clipboardContentFormats = [ClipboardFormat(description: "Wiki", format: "[[$url]]")]
        app.main.selection.selectAll(app.main.items.map(\.id))
        collect(app.main.menu(onItem: true), depth: 0)
        app.main.selection.click(0, ids: app.main.items.map(\.id), toggle: false, extend: false)
        let itemTitles = app.main.menu(onItem: true).map(\.title)
        collect(app.main.menu(onItem: true), depth: 0)
        collect(app.main.menu(onItem: false), depth: 0)
        collect(builder.trayMenu(), depth: 0)

        check(navigation.count == 11 && navigation.prefix(2).map(\.title) == ["Capture", "Upload"]
              && navigation.last?.title == "About...", "Capture and Upload lead the sidebar and About ends it: \(navigation.map(\.title))")
        // What the sidebar leaves out can still be reached.
        let settings = builder.settings().map(\.title)
        let inTray = MenuBuilder(app: app, tray: true)
        let trayTitles = inTray.trayMenu().filter { !$0.isSeparator }.map(\.title)
        check(trayTitles.filter { $0 != "Recent items" && $0 != "Stop all active uploads" }
              == ["Capture", "Upload", "History...", "Screenshots folder...", "Settings", "Show Snipshot", "Quit Snipshot"],
              "the menu bar menu is short: \(trayTitles)")
        let kept = inTray.traySettings().map(\.title)
        check(settings.count == 5 && (settings + ["After capture tasks", "After upload tasks", "Destinations", "Disable hotkeys"])
            .allSatisfy(kept.contains), "what left it is under its Settings: \(kept)")
        collect(inTray.traySettings(), depth: 0)
        app.model.app.disableUpload = true
        check(!inTray.trayMenu().contains { $0.title == "Upload" }
              && !inTray.traySettings().contains { $0.title.hasPrefix("Destination") || $0.title.hasPrefix("Custom uploader") },
              "disabled uploads leave the menu bar menu")
        app.model.app.disableUpload = false
        collect(builder.capture() + builder.upload() + builder.debug() + builder.settings(), depth: 0)
        let removed = ["Tools", "Donate", "Follow ShareX", "Discord", "Image editor", "Pin to screen", "Color picker",
                       "Beautify image"]
        let present = removed.filter { word in titles.contains { $0.hasPrefix(word) } }
        check(present.isEmpty, "removed entries are gone: \(present)")
        for wanted in ["Open", "Copy", "Upload selected file", "Shorten selected URL", "Share selected URL", "Delete selected item"] {
            check(itemTitles.contains(wanted), "item menu has \(wanted)")
        }
        check(titles.contains("Wiki"), "custom clipboard format is offered")
        let captureTitles = builder.capture().map(\.title)
        check(captureTitles.firstIndex(of: "Screen recording...") == captureTitles.firstIndex(of: "Last region").map { $0 + 1 }
              && captureTitles.contains("Screen recording (GIF)..."), "the capture menu offers recording where ShareX does")
        for job in [Job.stopScreenRecording, .pauseScreenRecording, .abortScreenRecording] {
            app.perform(app.model.tasks, job: job, fromMenu: false)
        }
        check(!app.recording.isActive, "recording controls do nothing while idle")

        nativeMenus(app, builder)

        app.model.app.disableUpload = true
        check(!builder.afterCapture().contains { $0.title == "Upload image to host" }, "disabled uploads hide the upload task")
        check(!app.main.menu(onItem: true).contains { $0.title.hasPrefix("Upload") }, "disabled uploads hide upload commands")
        app.model.app.disableUpload = false

        let missing = icons.filter { Icon.document($0) == nil }.sorted()
        check(missing.isEmpty, "all \(icons.count) icons load, missing: \(missing)")
        let unnamed = icons.filter { !$0.hasPrefix("image-") && !$0.hasPrefix("caption-") && !$0.hasPrefix("chevron-")
            && Symbol.image($0) == nil }.sorted()
        check(unnamed.isEmpty, "every icon has a system symbol, missing: \(unnamed)")
    }

    /// The system menus built from the entries.
    private static func nativeMenus(_ app: AppDelegate, _ builder: MenuBuilder) {
        /// Fills a submenu as opening it does.
        func opened(_ item: NSMenuItem?) -> NSMenu? {
            guard let menu = item?.submenu else { return nil }
            menu.delegate?.menuNeedsUpdate?(menu)
            return menu
        }
        let tray = NativeMenu.menu(MenuBuilder(app: app, tray: true).trayMenu())
        let items = tray.items.filter { !$0.isSeparatorItem }
        check(items.allSatisfy { $0.image != nil },
              "every menu bar item has a symbol: \(items.filter { $0.image == nil }.map(\.title))")
        check(items.first?.title == "Capture" && items.last?.title == "Quit Snipshot", "the menu bar menu begins with Capture and ends with Quit")
        let capture = opened(tray.item(withTitle: "Capture"))
        check((capture?.items.count ?? 0) > 8 && capture?.item(withTitle: "Region…")?.isEnabled == true,
              "submenus fill as they open")
        check(opened(capture?.item(withTitle: "Screenshot delay: 0s"))?.items.first?.state == .on, "the chosen delay is ticked")

        let cursor = app.model.tasks.capture.showCursor
        if let item = capture?.item(withTitle: "Show cursor"), let target = item.target, let action = item.action {
            check(item.state == (cursor ? .on : .off), "a switch shows its state")
            _ = target.perform(action)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
            check(app.model.tasks.capture.showCursor != cursor, "choosing an item runs its command")
            app.model.tasks.capture.showCursor = cursor
        } else {
            check(false, "the capture menu has Show cursor")
        }
        let destinations = NativeMenu.menu(builder.destinations())
        check(opened(destinations.items.first)?.items.contains { $0.submenu != nil } == true, "destination submenus nest")

        check(MenuKey("⌃⌥4") == MenuKey("^⌥4") && MenuKey("⌃⌥4")?.key == "4" && MenuKey("⌃⌥4")?.modifiers == [.control, .option],
              "hotkeys are shown as menu keys")
        check(MenuKey("⇧⌫")?.modifiers == .shift && MenuKey("⌘↩")?.key == "\r" && MenuKey("⌥F13") != nil && MenuKey("Print") == nil,
              "named keys are read")
        let flows = NativeMenu.menu(builder.workflows())
        check(flows.items.first?.keyEquivalent.isEmpty == false, "workflows show their hotkeys")
    }

    // MARK: Settings

    private static func each(_ window: SettingsWindow, _ pages: [SettingsPage], prefix: String, app: AppDelegate) {
        for page in pages {
            check(Icon.document(page.icon) != nil && Symbol.image(page.icon) != nil, "icon for \(prefix) \(page.id)")
            let view = window.prepareSnapshot(page: page.id, size: NSSize(width: 960, height: 720))
            check(window.selected == page.id && !page.build().isEmpty, "page \(prefix) \(page.id) builds")
            render(view, "\(prefix)-\(page.id)")
        }
    }

    private static func settingsWindows(_ app: AppDelegate) {
        app.model.uploads.ftpAccounts = [FTPAccount()]
        app.model.tasks.actions = [ExternalProgram()]
        var custom = CustomUploader()
        custom.name = "Example uploader"
        custom.destinationType = "ImageUploader, FileUploader"
        custom.requestURL = "https://example.com/api/upload"
        custom.headers = ["Authorization": "Bearer example"]
        custom.arguments = ["title": "{filename}"]
        custom.fileFormName = "file"
        custom.url = "{json:data.url}"
        app.model.uploads.customUploaders = [custom]

        let application = ApplicationPages(app: app)
        let applicationWindow = SettingsWindow(title: "Application settings") { application.pages() }
        application.window = applicationWindow
        each(applicationWindow, application.pages(), prefix: "app", app: app)

        let tasks = TaskPages(app: app)
        let taskWindow = SettingsWindow(title: "Task settings") { tasks.pages() }
        tasks.window = taskWindow
        each(taskWindow, tasks.pages(), prefix: "task", app: app)

        let own = TaskPages(app: app, hotkey: app.model.hotkeys.hotkeys[0].id)
        let ownWindow = SettingsWindow(title: "Task settings for a hotkey") { own.pages() }
        own.window = ownWindow
        each(ownWindow, own.pages(), prefix: "hotkeytask", app: app)

        let destinations = DestinationPages(app: app)
        let destinationWindow = SettingsWindow(title: "Destination settings") { destinations.pages() }
        destinations.window = destinationWindow
        each(destinationWindow, destinations.pages(), prefix: "destination", app: app)

        let hotkeys = HotkeyPage(app: app)
        let hotkeyWindow = SettingsWindow(title: "Hotkey settings") { hotkeys.pages() }
        hotkeys.window = hotkeyWindow
        let hotkeyView = hotkeyWindow.prepareSnapshot(page: "hotkeys", size: NSSize(width: 760, height: 560))
        render(hotkeyView, "hotkeys")
        _ = hotkeyView
        let icons = controls(hotkeyWindow).compactMap { $0.control as? IconButton }
        check(icons.count == app.model.hotkeys.hotkeys.count * 4 && icons.allSatisfy { Symbol.image($0.icon) != nil },
              "every hotkey button has its symbol")

        let uploader = CustomUploaderPage(app: app)
        let uploaderWindow = SettingsWindow(title: "Custom uploader settings") { uploader.pages() }
        uploader.window = uploaderWindow
        render(uploaderWindow.prepareSnapshot(page: "custom", size: NSSize(width: 860, height: 1500)), "custom-uploaders")
        uploader.add(custom)
        check(app.model.uploads.customUploaders.count == 2 && app.model.uploads.customImageUploader == 1,
              "an added uploader is selected for its destinations")
        check(CustomUploaderPage.parsePairs("a=1\n b =x=y\n\nc") == ["a": "1", "b": "x=y", "c": ""], "name=value lines are read")
        withExtendedLifetime((application, tasks, own, destinations, hotkeys, uploader)) {}
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView, where matches: (T) -> Bool = { _ in true }) -> T? {
        if let found = view as? T, matches(found) { return found }
        for child in view.subviews {
            if let found = find(type, in: child, where: matches) { return found }
        }
        return nil
    }

    /// The controls of the page a settings window shows, each with whether it can be used.
    private static func controls(_ window: SettingsWindow) -> [(control: FormControl, isEnabled: Bool)] {
        func walk(_ control: FormControl, _ enabled: Bool) -> [(control: FormControl, isEnabled: Bool)] {
            let on = enabled && (control.enabledWhen?() ?? true)
            return [(control, on)] + SettingsModel.parts(of: control).flatMap { walk($0, on) }
        }
        return window.model.controls.flatMap { walk($0, true) }
    }

    private static func option(_ window: SettingsWindow, _ title: String) -> (check: Check, isEnabled: Bool)? {
        controls(window).lazy.compactMap { item in (item.control as? Check).map { ($0, item.isEnabled) } }.first { $0.0.title == title }
    }

    private static func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    private static func interaction(_ app: AppDelegate) {
        let pages = ApplicationPages(app: app)
        let window = SettingsWindow(title: "Application settings") { pages.pages() }
        pages.window = window
        let root = window.prepareSnapshot(page: "general", size: NSSize(width: 960, height: 720))

        // The form is the system's own, and its switches change the settings.
        let switches = all(NSSwitch.self, in: root).sorted {
            $0.convert($0.bounds.origin, to: nil).y > $1.convert($1.bounds.origin, to: nil).y
        }
        if let first = switches.first, option(window, "Show menu bar icon") != nil {
            let before = app.model.app.showTray
            check(first.state == (before ? .on : .off), "a switch shows its setting")
            first.performClick(nil)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            check(app.model.app.showTray != before, "clicking a switch changes the setting")
            first.performClick(nil)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            check(app.model.app.showTray == before, "and back")
        } else {
            check(false, "the general page has switches: \(switches.count)")
        }
        check(window.window.title == "General", "the title bar names the page: \(window.window.title)")
        let drawn = window.model.revision
        window.select("general")
        check(window.model.revision == drawn, "choosing the page shown does nothing")

        // Choosing pages in the sidebar moves the highlight once, with no flash of the page before.
        if let sidebar = all(NSTableView.self, in: root).first(where: { $0.numberOfRows >= pages.pages().count }) {
            for row in [2, 4, 1, 3] {
                sidebar.selectRowIndexes([row], byExtendingSelection: false)
                var seen: Set<IndexSet> = [sidebar.selectedRowIndexes]
                for _ in 0..<25 {
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.008))
                    seen.insert(sidebar.selectedRowIndexes)
                }
                check(seen == [IndexSet(integer: row)] && window.selected == pages.pages()[row].id,
                      "the sidebar goes straight to row \(row): \(seen.map(Array.init)) \(window.selected)")
            }
        } else {
            check(false, "the sidebar is a list")
        }

        // Proxy fields are usable only for a manual proxy.
        _ = window.prepareSnapshot(page: "proxy", size: NSSize(width: 960, height: 720))
        func host() -> (input: Input, isEnabled: Bool)? {
            controls(window).lazy.compactMap { item -> (Input, Bool)? in
                guard let row = item.control as? Row, row.label == "Host:", let input = row.control as? Input else { return nil }
                return (input, item.isEnabled && (input.enabledWhen?() ?? true))
            }.first
        }
        check(host()?.isEnabled == false, "proxy host is off without a manual proxy")
        app.model.app.proxyMethod = .manual
        window.refresh()
        check(host()?.isEnabled == true, "proxy host is on with a manual proxy")
        let changes = window.model.revision
        host()?.input.enter("proxy.example.com")
        check(app.model.app.proxyHost == "proxy.example.com" && window.model.revision > changes,
              "typing changes the setting and draws the page again")
        app.model.app.proxyMethod = .none
        app.model.app.proxyHost = ""

        let own = TaskPages(app: app, hotkey: app.model.hotkeys.hotkeys[0].id)
        var task = own.task.get()
        task.useDefaultImageSettings = false
        task.image.jpegQuality = 33
        own.task.set(task)
        check(app.model.hotkeys.hotkeys[0].task.image.jpegQuality == 33 && app.model.tasks.image.jpegQuality == 90,
              "hotkey settings stay with their hotkey")
        app.model.hotkeys = HotkeysConfig()
        withExtendedLifetime((pages, own)) {}
    }

    /// Which windows keep the app in the Dock.
    private static func dockIcon() {
        let frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        let panel = NSPanel(contentRect: frame, styleMask: [.titled, .utilityWindow], backing: .buffered, defer: false)
        let bare = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        for item in [window, panel, bare] { item.isReleasedWhenClosed = false }
        check(!AppDelegate.hasDockWindow([window, panel, bare]), "closed windows do not keep the Dock icon")
        panel.orderFrontRegardless()
        bare.orderFrontRegardless()
        check(panel.isVisible && !AppDelegate.hasDockWindow([panel, bare]), "nor do floating panels and bare windows")
        window.orderFrontRegardless()
        check(window.isVisible && AppDelegate.hasDockWindow([panel, window]), "an open window does")
        window.orderOut(nil)
        check(!AppDelegate.hasDockWindow([window, panel]), "until it is closed")
        panel.orderOut(nil)
        bare.orderOut(nil)
    }

    private static func notifications() {
        func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 1 }
        let wide = ToastContent.pictureSize(1920, 1080), tall = ToastContent.pictureSize(900, 1800),
            strip = ToastContent.pictureSize(3000, 100)
        check(wide.width <= 320 && wide.height <= 200 && close(wide.width / wide.height, 16.0 / 9), "a wide picture fits: \(wide)")
        check(tall == NSSize(width: 100, height: 200), "a tall picture is not too tall: \(tall)")
        check(strip.width == 320 && strip.height >= 10, "a strip keeps its shape: \(strip)")

        let picture = sample(1600, 1000, hue: 0.08)
        let content = ToastContent(picture: picture, title: "Safari_k3Jd9sLq2P.png", detail: "Saved and copied to the clipboard")
        let panel = Notifications.panel(for: content)
        check(!panel.isOpaque && panel.contentView !== content && content.isDescendant(of: panel.contentView!),
              "the notification lies on a pane of its own")
        if #available(macOS 26.0, *) {
            check(panel.contentView is NSGlassEffectView, "of Liquid Glass")
        }
        check(content.frame.width == 340 && content.pictureView.map { content.bounds.contains($0.frame) } == true
              && content.titleLabel.frame.minY > content.pictureView!.frame.maxY && content.bounds.contains(content.detailLabel.frame),
              "the picture sits above its name: \(content.frame)")
        var clicks: [Bool] = []
        var closed = 0
        content.onClick = { clicks.append($0) }
        content.onClose = { closed += 1 }
        let holder = NSView(frame: content.frame)
        content.removeFromSuperview()
        holder.addSubview(content)
        let corner = content.convert(NSPoint(x: 16, y: 16), to: holder)
        check(content.hitTest(content.convert(NSPoint(x: 170, y: 60), to: holder)) === content && content.closeButton.isHidden
              && content.hitTest(corner) === content, "clicks on the picture are the notification's")
        content.mouseEntered(with: mouse(.mouseMoved, .zero))
        check(!content.closeButton.isHidden && content.hitTest(corner) === content.closeButton, "the close button appears under the pointer")
        content.closeButton.performClick(nil)
        content.mouseUp(with: mouse(.leftMouseUp, .zero))
        check(closed == 1 && clicks == [false], "closing and clicking are told apart")
        // Drawn over a picture, since the glass itself cannot be drawn off screen.
        let backdrop = FlippedView(frame: NSRect(x: 0, y: 0, width: 372, height: content.frame.height + 32))
        let card = FlippedView(frame: content.frame.offsetBy(dx: 16, dy: 16))
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.dark.panel.cgColor
        card.layer?.cornerRadius = ToastContent.radius
        card.appearance = NSAppearance(named: .darkAqua)
        content.removeFromSuperview()
        content.setFrameOrigin(.zero)
        card.addSubview(content)
        backdrop.addSubview(card)
        render(backdrop, "notification")

        let plain = ToastContent(picture: nil, title: "Text uploaded", detail: "https://example.com/abc")
        check(plain.frame.height == 64 && plain.pictureView == nil && plain.bounds.contains(plain.detailLabel.frame),
              "without a picture it is a single line banner")

        let screen = NSRect(x: 0, y: 0, width: 1470, height: 923), size = NSSize(width: 340, height: 200)
        let right = Notifications.place("bottomRight", size: size, screen: screen)
        check(right.origin == NSPoint(x: 1118, y: 12) && right.from.width > 0, "bottom right slides in from the right: \(right)")
        let top = Notifications.place("topLeft", size: size, screen: screen)
        check(top.origin == NSPoint(x: 12, y: 711) && top.from.width < 0, "top left slides in from the left")
    }

    private static func historyWindows(_ app: AppDelegate) {
        let history = HistoryWindow(app: app, style: .table)
        render(history.prepareSnapshot(size: NSSize(width: 1300, height: 600)), "history")
        check(history.items.count == app.history.items.count, "history lists every item")
        history.filter.text = "terminal"
        history.reload()
        check(!history.items.isEmpty && history.items.allSatisfy { $0.processName == "Terminal" || $0.name.contains("Terminal") },
              "history search filters")
        history.filter = HistoryFilter()
        history.filter.host = "Imgur"
        history.reload()
        check(!history.items.isEmpty && history.items.allSatisfy { $0.host == "Imgur" }, "history filters by host")

        let images = HistoryWindow(app: app, style: .images)
        render(images.prepareSnapshot(size: NSSize(width: 1100, height: 720)), "image-history")
        check(images.items.count == app.history.items.count, "image history lists the images")

        let stats = StatsWindow(app: app)
        render(stats.prepareSnapshot(size: NSSize(width: 1060, height: 900)), "stats")
        withExtendedLifetime((history, images, stats)) {}
    }

    // MARK: Drawing tools

    private static func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    private static func drawingTools() {
        let image = sample(2000, 1200, hue: 0.58)
        let area = ScreenArea(frame: CGRect(x: 0, y: 0, width: 1000, height: 600), scale: 2)
        let shot = DisplayShot(displayID: 1, frame: area.frame, scale: 2, image: image)
        var saved = AnnotationOptions()
        let annotator = Annotator(shots: [shot], options: saved) { saved = $0 }
        let session = RegionSession(screens: [area], windows: [], shots: [shot], options: RegionOptions())
        session.annotator = annotator
        session.update { $0.move(to: CGPoint(x: 500, y: 300)) }
        let container = FlippedView(frame: NSRect(origin: .zero, size: area.frame.size))
        let frozen = FrozenView(frame: container.bounds)
        frozen.image = image
        container.addSubview(frozen)
        let view = session.views[0]
        view.frame = container.bounds
        container.addSubview(view)
        annotator.attach(to: session)
        let toolbar = annotator.toolbar!
        let editor = annotator.editor

        check(toolbar.superview === view && toolbar.frame.minY == 8 && toolbar.frame.width > 800 && toolbar.frame.height == 50
              && abs(toolbar.frame.midX - 500) <= 1,
              "the toolbar starts at the top middle: \(toolbar.frame)")
        check(toolbar.toolButtons.count == 19 && toolbar.regionButtons.count == 1 && !annotator.isDrawing && toolbar.optionsRow == .zero,
              "a region tool and nineteen drawing tools, with no settings yet")
        render(container, "drawing-region-tool")

        // ShareX's keys.
        for tool in AnnotationTool.allCases {
            view.keyDown(with: key(tool.hotkey.lowercased(), code: 0))
            check(annotator.isDrawing && editor.tool == tool, "the \(tool.hotkey) key picks \(tool.title)")
        }
        view.keyDown(with: key("\t", code: 48))
        check(!annotator.isDrawing, "Tab returns to the region tool")
        view.keyDown(with: key("8", code: 91))
        check(editor.tool == .blur && annotator.isDrawing, "the number pad picks tools")

        // Every setting of every tool opens and changes something.
        for tool in AnnotationTool.allCases {
            annotator.activate(tool)
            let names = AnnotationToolbarView.settings(for: tool, drawing: tool)
            let shown = Set(toolbar.options.keys).union(toolbar.sliders.keys)
            check(shown == Set(names), "\(tool.title) shows its settings: \(shown.symmetricDifference(names))")
            check(toolbar.frame.width <= 1000 && toolbar.optionsRow.maxX <= toolbar.frame.width + 0.5, "\(tool.title) fits")
            render(toolbar, "toolbar-\(tool.rawValue)")
            for name in names {
                let before = editor.style
                if let slider = toolbar.sliders[name] {
                    let target = slider.slider.value == slider.slider.range.lowerBound ? slider.slider.range.upperBound
                        : slider.slider.range.lowerBound
                    slider.slider.set(target)
                    check(editor.style != before, "\(tool.title): \(name) slider changes the style")
                    continue
                }
                guard let button = toolbar.options[name] else { continue }
                let first = editor.firstNumber
                button.press()
                if let colors = annotator.popup as? ColorPickerView {
                    check(colors.superview === view && view.bounds.contains(colors.frame), "\(name) opens the color picker")
                    colors.swatches[before.strokeColor == ColorPickerView.palette[5] ? 6 : 5].press()
                    render(colors, "popup-color")
                    annotator.closePopup()
                    check(editor.style != before, "\(tool.title): \(name) takes a color")
                } else if let grid = annotator.popup as? ChoiceGrid {
                    check(view.bounds.contains(grid.frame), "\(name) list is on screen")
                    render(grid, "popup-" + name.lowercased().replacingOccurrences(of: " ", with: "-"))
                    // Pick something other than what is chosen.
                    let other = grid.buttons.first { $0.style() != .checked }
                    other?.press()
                    check(annotator.popup == nil && (editor.style != before || editor.firstNumber != first),
                          "\(tool.title): \(name) takes a value")
                } else {
                    check(editor.style != before, "\(tool.title): \(name) toggles")
                    button.press()
                    check(editor.style == before, "\(tool.title): \(name) toggles back")
                }
            }
        }
        // Clicks reach the toolbar, its drop downs and the capture beside them.
        let wrapper = NSView(frame: container.frame)
        wrapper.addSubview(container)
        func hit(_ target: NSView, _ point: NSPoint) -> NSView? {
            wrapper.hitTest(target.convert(point, to: wrapper))
        }
        annotator.activate(.rectangle)
        container.layoutSubtreeIfNeeded()
        let button = toolbar.toolButtons[.ellipse]!
        check(hit(button, NSPoint(x: 20, y: 20)) === button, "tool buttons receive clicks")
        let option = toolbar.options["Thickness"]!
        check(hit(option, NSPoint(x: 20, y: 20)) === option, "settings receive clicks")
        check(hit(view, NSPoint(x: 20, y: 300)) === view && hit(toolbar, NSPoint(x: 20, y: toolbar.optionsRow.midY)) === view,
              "clicks beside the toolbar reach the capture")
        option.press()
        if let grid = annotator.popup as? ChoiceGrid {
            container.layoutSubtreeIfNeeded()
            let value = grid.buttons[4]
            check(hit(value, NSPoint(x: value.bounds.midX, y: value.bounds.midY)) === value, "drop down values receive clicks")
            check(annotator.covers(CGPoint(x: grid.frame.midX, y: grid.frame.midY)), "the drop down covers the capture")
        }
        check(annotator.intercept(CGPoint(x: 10, y: 590)) && annotator.popup == nil, "a click elsewhere only closes a drop down")
        wrapper.subviews.forEach { $0.removeFromSuperview() }
        if let shadow = toolbar.options["Toggle shadow"] {
            shadow.secondaryAction?()
            if let options = annotator.popup as? ShadowOptionsView {
                options.sliders[2].slider.set(40)
                check(editor.style.shadowOffsetX == 40, "shadow options change the shadow")
                render(options, "popup-shadow")
                options.colorButton.press()
                check(annotator.popup is ColorPickerView, "and open its color")
            } else {
                check(false, "right click opens the shadow options")
            }
            annotator.closePopup()
        }
        editor.options = AnnotationOptions()
        editor.setFirstNumber(1)

        // A picture with one of everything.
        func draw(_ tool: AnnotationTool, _ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat),
                  _ change: ((inout ShapeStyle) -> Void)? = nil) {
            annotator.activate(tool)
            if let change { editor.change(change) }
            annotator.mouseDown(CGPoint(x: from.0, y: from.1), keys: EditorKeys(command: true), clicks: 1)
            annotator.mouseDragged(CGPoint(x: to.0, y: to.1), keys: EditorKeys())
            annotator.mouseUp()
        }
        draw(.rectangle, (40, 120), (200, 210)) { $0.shadow = true }
        draw(.ellipse, (230, 120), (380, 210)) {
            $0.strokeColor = ShapeColor(0xFF4CAF50)
            $0.strokeWidth = 8
        }
        draw(.line, (410, 130), (520, 200)) { $0.borderStyle = .dash }
        for (index, style) in ArrowStyle.allCases.enumerated() {
            draw(.arrow, (560, 125 + CGFloat(index) * 22), (700, 125 + CGFloat(index) * 22)) { $0.arrowStyle = style }
        }
        annotator.activate(.freehand)
        editor.change { $0.freehandArrow = true }
        annotator.mouseDown(CGPoint(x: 730, y: 200), keys: EditorKeys(), clicks: 1)
        for i in 1...30 {
            annotator.mouseDragged(CGPoint(x: 730 + CGFloat(i) * 6, y: 160 + sin(CGFloat(i) / 4) * 35), keys: EditorKeys())
        }
        annotator.mouseUp()

        annotator.activate(.text)
        annotator.mouseDown(CGPoint(x: 40, y: 235), keys: EditorKeys(), clicks: 1)
        annotator.mouseUp()
        guard let box = annotator.textView else { return check(false, "the text tool opens a box to type in") }
        check(box.superview === view, "the box is on the capture")
        box.string = "Outlined text"
        box.didChangeText()
        render(container, "drawing-typing")
        box.keyDown(with: key("\r", code: 36, flags: .shift))
        check(annotator.textView != nil && box.string.contains("\n"), "Shift and Return start a new line")
        box.string = "Outlined text"
        box.keyDown(with: key("\r", code: 36))
        check(annotator.textView == nil && editor.annotations.last?.text == "Outlined text", "Return finishes the text")

        draw(.speechBalloon, (420, 235), (640, 320))
        check(annotator.textView != nil, "a new balloon asks for its text")
        annotator.textView?.string = "Speech balloon"
        annotator.textView?.didChangeText()
        render(container, "drawing-balloon-typing")
        annotator.activate(.step)
        for x in [690.0, 750, 810] {
            annotator.mouseDown(CGPoint(x: x, y: 265), keys: EditorKeys(command: true), clicks: 1)
            annotator.mouseUp()
        }
        check(editor.annotations.filter { $0.tool == .step }.map(\.number) == [1, 2, 3], "steps count up")
        annotator.mouseDown(CGPoint(x: 870, y: 250), keys: EditorKeys(command: true), clicks: 1)
        annotator.mouseDragged(CGPoint(x: 880, y: 255), keys: EditorKeys())
        annotator.mouseUp()
        editor.change { $0.tail = true }

        draw(.highlight, (40, 340), (240, 380))
        draw(.blur, (260, 340), (420, 440)) { $0.strength = 12 }
        draw(.pixelate, (440, 340), (600, 440))
        draw(.magnify, (620, 340), (760, 460)) {
            $0.ellipse = true
            $0.strokeColor = ShapeColor(0xFFFFFFFF)
        }
        draw(.smartEraser, (40, 400), (180, 460))
        draw(.clone, (400, 120), (470, 170))
        annotator.activate(.cursor)
        annotator.mouseDown(CGPoint(x: 800, y: 340), keys: EditorKeys(command: true), clicks: 1)
        annotator.mouseUp()
        check(editor.annotations.last?.tool == .cursor && editor.annotations.last?.picture != nil, "a pointer is stamped")
        annotator.activate(.emoji)
        annotator.mouseDown(CGPoint(x: 880, y: 400), keys: EditorKeys(command: true), clicks: 1)
        if let picker = annotator.popup as? ChoiceGrid {
            render(picker, "popup-emoji")
            picker.buttons[3].press()
            check(editor.annotations.last?.tool == .emoji && annotator.popup == nil, "an emoji is placed")
        } else {
            check(false, "the emoji tool shows emoji")
        }
        editor.insert(picture: sample(200, 120, hue: 0.05), size: CGSize(width: 200, height: 120), at: CGPoint(x: 320, y: 500),
                      unit: 0.5)

        annotator.activate(.select)
        annotator.mouseDown(CGPoint(x: 40, y: 165), keys: EditorKeys(), clicks: 1)
        annotator.mouseUp()
        check(editor.selected?.tool == .rectangle && toolbar.options["Corner radius"] != nil,
              "Select shows the picked shape's settings")
        render(container, "drawing-all-shapes")

        let count = editor.annotations.count
        view.keyDown(with: key("\r", code: 36))
        check(annotator.isDrawing && editor.annotations.count == count, "Return does nothing while drawing, as in ShareX")
        view.keyDown(with: key("\u{7F}", code: 51))
        check(editor.annotations.count == count - 1, "Delete removes the selected shape")
        check(view.performKeyEquivalent(with: key("z", code: 6, flags: .command)) == false, "no key window, no shortcut")
        check(annotator.shortcut(key("z", code: 6, flags: .command)) && editor.annotations.count == count, "Command Z undoes")
        check(annotator.shortcut(key("z", code: 6, flags: [.command, .shift])) && editor.annotations.count == count - 1, "and redoes")
        check(annotator.shortcut(key("h", code: 4, flags: .control)) && toolbar.isHidden, "Control H hides the toolbar")
        _ = annotator.shortcut(key("h", code: 4, flags: .control))

        // A spotlight darkens the rest.
        draw(.spotlight, (300, 100), (700, 400)) { $0.strength = 60 }
        render(container, "drawing-spotlight")
        editor.deleteSelected()

        // Right click removes shapes, and cancels when there is nothing under it.
        let kept = editor.annotations.count
        check(annotator.perform(.removeShapeCancelCapture, at: CGPoint(x: 230, y: 165)) == .none
              && editor.annotations.count == kept - 1, "a right click removes a shape")
        check(annotator.perform(.removeShapeCancelCapture, at: CGPoint(x: 5, y: 590)) == .cancel, "or cancels")
        check(annotator.perform(.swapToolType, at: .zero) == .none && !annotator.isDrawing, "a middle click swaps tools")
        annotator.toggleToolType()
        check(annotator.isDrawing && editor.tool == editor.options.lastTool, "and swaps back")
        check(saved.lastTool == editor.options.lastTool, "settings are saved")

        annotator.dragToolbar(nil)
        annotator.dragToolbar(CGSize(width: -40, height: 500))
        check(toolbar.frame.minY == min(500, 600 - toolbar.frame.height) && saved.toolbarAnchorPosition.count == 2, "the toolbar moves")
        annotator.resetToolbar()
        check(toolbar.frame.minY == 8 && saved.toolbarAnchorPosition.isEmpty, "and goes back")

        // Dragging a region takes the shapes with it.
        annotator.activateRegion()
        session.update {
            $0.mouseDown(at: CGPoint(x: 20, y: 100))
            $0.mouseDragged(to: CGPoint(x: 960, y: 560))
        }
        render(container, "drawing-region-over-shapes")
        let rect = CGRect(x: 20, y: 100, width: 940, height: 460)
        let crop = Compositor.crop(rect, from: [shot])!
        let result = editor.renderer.compose(crop, of: rect, with: annotator.finish())
        check(result?.width == 1880 && result?.height == 920 && result !== crop, "the capture holds the shapes")
        if let result, let data = ImageEncoder.data(result, type: .png) {
            try? data.write(to: output.appendingPathComponent("drawing-captured.png"))
        }
        var captured: [CaptureRegion]?
        session.start { captured = $0 }
        session.suspend()
        annotator.activate(.text)
        annotator.mouseDown(CGPoint(x: 100, y: 100), keys: EditorKeys(), clicks: 1)
        annotator.textView?.string = "kept"
        session.resolve(.capture(rect))
        check(captured?.map(\.bounds) == [rect] && editor.annotations.last?.text == "kept" && toolbar.superview == nil,
              "capturing keeps text still being typed and removes the toolbar")
        withExtendedLifetime(session) {}
    }

    private static func regionShapes() {
        let image = sample(2000, 1200, hue: 0.58)
        let area = ScreenArea(frame: CGRect(x: 0, y: 0, width: 1000, height: 600), scale: 2)
        let shot = DisplayShot(displayID: 1, frame: area.frame, scale: 2, image: image)
        let window = CGRect(x: 700, y: 80, width: 220, height: 160)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }

        func make(_ options: RegionOptions) -> (RegionSession, Annotator, FlippedView, RegionOverlayView) {
            let annotator = Annotator(shots: [shot], options: AnnotationOptions(), pasteboard: board) { _ in }
            let session = RegionSession(screens: [area], windows: [window], shots: [shot], options: options, allowsMultiple: true)
            session.annotator = annotator
            session.update { $0.move(to: CGPoint(x: 500, y: 300)) }
            let container = FlippedView(frame: NSRect(origin: .zero, size: area.frame.size))
            let frozen = FrozenView(frame: container.bounds)
            frozen.image = image
            container.addSubview(frozen)
            let view = session.views[0]
            view.frame = container.bounds
            container.addSubview(view)
            annotator.attach(to: session)
            return (session, annotator, container, view)
        }
        func drag(_ session: RegionSession, _ points: [(CGFloat, CGFloat)]) {
            session.update {
                $0.mouseDown(at: CGPoint(x: points[0].0, y: points[0].1))
                for point in points.dropFirst() { $0.mouseDragged(to: CGPoint(x: point.0, y: point.1)) }
                _ = $0.mouseUp(at: CGPoint(x: points[points.count - 1].0, y: points[points.count - 1].1))
            }
        }

        var waiting = RegionOptions()
        waiting.quickCapture = false
        do {
            let (session, annotator, container, _) = make(waiting)
            annotator.activateRegion(.ellipse)
            drag(session, [(120, 140), (420, 380)])
            check(session.selector.selection?.shape == .ellipse && session.selector.canResize, "an ellipse waits with handles")
            render(container, "region-ellipse-handles")
            annotator.activate(.rectangle)
            check(session.selector.hasAnyRegion, "picking a drawing tool keeps the region")
            render(container, "region-kept-while-drawing")
            annotator.activateRegion(.freehand)
            check(session.selector.selection?.shape == .ellipse, "and so does changing the region shape afterwards")
        }

        var several = RegionOptions()
        several.multiRegion = true
        let (session, annotator, container, view) = make(several)
        drag(session, [(80, 120), (300, 280)])
        annotator.activateRegion(.ellipse)
        drag(session, [(340, 300), (560, 470)])
        annotator.activateRegion(.freehand)
        drag(session, [(620, 330), (700, 290), (820, 360), (780, 470), (660, 440), (690, 390)])
        annotator.activateRegion(.rectangle)
        session.update { $0.move(to: CGPoint(x: 760, y: 140)) }
        check(session.selector.regions.count == 2 && session.selector.hover == window,
              "three regions, with the window under the pointer beside them")
        render(container, "region-multi")

        var taken: [CaptureRegion] = []
        session.start { taken = $0 ?? [] }
        session.suspend()
        // Return takes the regions from a drawing tool too.
        annotator.activate(.rectangle)
        view.keyDown(with: key("\r", code: 36))
        check(taken.map(\.shape) == [.rectangle, .ellipse, .freehand], "Return takes all three: \(taken.map(\.shape))")
        let bounds = CaptureRegion.bounds(of: taken, scale: 2)
        if let crop = Compositor.crop(bounds, from: [shot]), let masked = CaptureRegion.mask(crop, of: bounds, to: taken),
           let data = ImageEncoder.data(masked, type: .png) {
            try? data.write(to: output.appendingPathComponent("region-multi-captured.png"))
        } else {
            check(false, "several regions make a picture")
        }

        // While drawing, moving the pointer picks up no window.
        do {
            let (kept, tool, _, _) = make(several)
            drag(kept, [(80, 120), (300, 280)])
            tool.activate(.rectangle)
            kept.track(CGPoint(x: 760, y: 140))
            check(kept.selector.hover == nil && kept.selector.cursor == CGPoint(x: 760, y: 140), "no window is picked up while drawing")
        }

        // Turning, copying and pasting shapes.
        let (turning, drawer, canvas, _) = make(RegionOptions())
        let editor = drawer.editor
        func draw(_ tool: AnnotationTool, _ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat)) {
            drawer.activate(tool)
            drawer.mouseDown(CGPoint(x: from.0, y: from.1), keys: EditorKeys(), clicks: 1)
            drawer.mouseDragged(CGPoint(x: to.0, y: to.1), keys: EditorKeys())
            drawer.mouseUp()
        }
        func turnSelected(toward point: CGPoint) {
            guard let selected = editor.selected,
                  let grip = ShapeGeometry.handles(selected).first(where: { $0.handle == .rotate })?.point else {
                return check(false, "there is a turning handle")
            }
            drawer.mouseDown(grip, keys: EditorKeys(), clicks: 1)
            drawer.mouseDragged(point, keys: EditorKeys())
            drawer.mouseUp()
        }
        draw(.blur, (100, 380), (320, 500))
        turnSelected(toward: CGPoint(x: 320, y: 340))
        check((editor.selected?.rotation ?? 0) != 0, "an effect turns")
        draw(.rectangle, (140, 140), (360, 260))
        turnSelected(toward: CGPoint(x: 400, y: 120))
        let angle = editor.selected?.rotation ?? 0
        check(angle > 20 && angle < 90, "a rectangle turns with its handle: \(angle)")
        render(canvas, "drawing-rotated")

        _ = board.setString("other", forType: .string)
        check(drawer.shortcut(key("c", code: 8, flags: .command)) && board.string(forType: .string) == nil,
              "copying a shape empties the clipboard")
        let before = editor.annotations.count
        _ = drawer.shortcut(key("v", code: 9, flags: .command))
        check(editor.annotations.count == before + 1 && editor.selected?.rotation == angle, "pasting repeats the shape")
        _ = drawer.shortcut(key("x", code: 7, flags: .command))
        check(editor.annotations.count == before, "cutting removes it")
        _ = drawer.shortcut(key("V", code: 9, flags: [.control, .shift]))
        check(editor.annotations.count == before + 1, "and pasting brings it back")
        if let picture = ImageEncoder.data(sample(120, 80, hue: 0.05), type: .png) {
            board.clearContents()
            board.setData(picture, forType: .png)
            _ = drawer.shortcut(key("v", code: 9, flags: .command))
            check(editor.selected?.tool == .image && editor.selected?.frame == CGRect(x: 470, y: 280, width: 60, height: 40),
                  "a picture on the clipboard is pasted in the middle: \(String(describing: editor.selected?.frame))")
        }
        turnSelected(toward: CGPoint(x: 620, y: 300))
        render(canvas, "drawing-rotated-picture")

        drawer.activate(.text)
        drawer.mouseDown(CGPoint(x: 600, y: 420), keys: EditorKeys(), clicks: 1)
        drawer.textView?.string = "Turned text"
        drawer.commitText()
        if editor.selected?.tool != .text { editor.select(editor.annotations.last?.id) }
        turnSelected(toward: CGPoint(x: 900, y: 330))
        render(canvas, "drawing-rotated-text")
        if let text = editor.selected, text.tool == .text {
            drawer.mouseDown(CGPoint(x: text.frame.midX, y: text.frame.midY), keys: EditorKeys(), clicks: 2)
            let box = drawer.textView
            check(box != nil, "a double click edits turned text")
            if let box {
                let middle = box.convert(NSPoint(x: box.bounds.midX, y: box.bounds.midY), to: view.superview == nil ? canvas : canvas)
                check(abs(middle.x - text.frame.midX) < 3 && abs(middle.y - text.frame.midY) < 3,
                      "the box being typed in sits on the shape: \(middle) \(text.frame)")
                render(canvas, "drawing-rotated-text-editing")
            }
            drawer.commitText()
        } else {
            check(false, "the text was added")
        }
        withExtendedLifetime(turning) {}
    }

    private static func toolbarSizes() {
        let image = sample(2400, 800, hue: 0.58)
        let area = ScreenArea(frame: CGRect(x: 0, y: 0, width: 1200, height: 400), scale: 2)
        let shot = DisplayShot(displayID: 1, frame: area.frame, scale: 2, image: image)

        func make(_ region: RegionOptions, sizes: @escaping (Int) -> Void = { _ in })
            -> (RegionSession, Annotator, FlippedView, RegionOverlayView) {
            let annotator = Annotator(shots: [shot], options: AnnotationOptions(), region: region, onToolbarSize: sizes) { _ in }
            let session = RegionSession(screens: [area], windows: [], shots: [shot], options: region)
            session.annotator = annotator
            session.update { $0.move(to: CGPoint(x: 600, y: 300)) }
            let container = FlippedView(frame: NSRect(origin: .zero, size: area.frame.size))
            let frozen = FrozenView(frame: container.bounds)
            frozen.image = image
            container.addSubview(frozen)
            let view = session.views[0]
            view.frame = container.bounds
            container.addSubview(view)
            annotator.attach(to: session)
            return (session, annotator, container, view)
        }
        func hit(_ container: NSView, _ target: NSView, _ point: NSPoint) -> NSView? {
            let wrapper = NSView(frame: container.frame)
            wrapper.addSubview(container)
            defer { container.removeFromSuperview() }
            return wrapper.hitTest(target.convert(point, to: wrapper))
        }

        var compact = RegionOptions()
        compact.compactToolbar = true
        do {
            let (session, annotator, container, view) = make(compact)
            let toolbar = annotator.toolbar!
            check(toolbar.mainRow.height == 34 && toolbar.toolButtons[.rectangle]?.frame.size == NSSize(width: 28, height: 28),
                  "compact buttons are 28 points: \(toolbar.mainRow)")
            annotator.activate(.text)
            check(toolbar.optionsRow.height == 34 && toolbar.options.values.allSatisfy { $0.frame.height == 28 },
                  "compact settings are as small: \(toolbar.optionsRow)")
            check(abs(toolbar.frame.midX - 600) <= 1, "the compact toolbar is centred")
            render(container, "toolbar-compact")
            annotator.activate(.arrow)
            render(container, "toolbar-compact-arrow")
            _ = view
            withExtendedLifetime(session) {}
        }

        var saved: [Int] = []
        var large = RegionOptions()
        large.useCustomToolbarButtonSize = true
        large.toolbarButtonSize = 52
        do {
            let (session, annotator, container, view) = make(large) { saved.append($0) }
            let toolbar = annotator.toolbar!
            annotator.activate(.rectangle)
            let button = toolbar.toolButtons[.ellipse]!
            let shown = button.convert(button.bounds, to: view)
            check(abs(shown.width - 52) < 0.01 && abs(toolbar.frame.midX - 600) <= 1,
                  "a custom size enlarges the whole toolbar: \(shown) \(toolbar.frame)")
            check(hit(container, view, NSPoint(x: shown.midX, y: shown.midY)) === button, "enlarged buttons receive clicks")
            check(annotator.covers(CGPoint(x: shown.midX, y: shown.maxY - 1))
                  && !annotator.covers(CGPoint(x: shown.midX, y: 300)), "the enlarged toolbar covers the capture under it")
            toolbar.options["Thickness"]!.press()
            check(annotator.popup.map { $0.frame.minY >= toolbar.frame.maxY } == true, "drop downs open under the larger toolbar")
            annotator.closePopup()
            render(container, "toolbar-large")
            annotator.resizeToolbar(up: false)
            check(button.superview == nil && saved == [48], "the toolbar is rebuilt smaller and the size kept")
            let rebuilt = toolbar.toolButtons[.ellipse]!
            check(abs(rebuilt.convert(rebuilt.bounds, to: view).width - 48) < 0.01, "four points smaller")
            for _ in 0..<20 { annotator.resizeToolbar(up: false) }
            check(saved.last == 16, "no smaller than 16")
            withExtendedLifetime(session) {}
        }
        do {
            let (session, annotator, _, _) = make(RegionOptions()) { saved.append($0) }
            annotator.resizeToolbar(up: true)
            check(saved.last == 44, "the wheel starts from the size shown")
            withExtendedLifetime(session) {}
        }

        var arrangement = ToolbarArrangement(ToolbarItem.defaults)
        arrangement.place("RegionEllipse", at: 1)
        arrangement.place("RegionFreehand", at: 2)
        arrangement.placeSpacer(at: 6, showLine: false)
        arrangement.setSpacerWidth(at: 6, to: 40)
        for id in ["Select", "Line", "Clone"] { arrangement.remove(at: arrangement.slotIndex(of: id) ?? -1) }
        arrangement.setHotkey("Line", secondary: false, to: "Ctrl+Shift+L")
        arrangement.setHotkey("RegionEllipse", secondary: false, to: "Alt+Q")
        var custom = RegionOptions()
        custom.toolbarItems = arrangement.options
        do {
            let (session, annotator, container, view) = make(custom)
            let toolbar = annotator.toolbar!
            check(toolbar.regionButtons.count == 3 && toolbar.toolButtons.count == 16 && toolbar.toolButtons[.line] == nil,
                  "the saved arrangement is shown")
            toolbar.regionButtons[.freehand]!.press()
            check(session.selector.shape == .freehand && toolbar.regionButtons[.freehand]!.style() == .active
                  && toolbar.regionButtons[.rectangle]!.style() == .plain, "a region button picks its shape")
            render(container, "toolbar-custom")
            view.keyDown(with: key("q", code: 12, flags: .option))
            check(session.selector.shape == .ellipse && !annotator.isDrawing, "an Option shortcut picks a region shape")
            _ = annotator.shortcut(key("L", code: 37, flags: [.control, .shift]))
            check(annotator.isDrawing && annotator.editor.tool == .line, "a hidden item keeps its shortcut")
            view.keyDown(with: key("r", code: 15, flags: .shift))
            check(annotator.editor.tool == .line, "a shortcut needs exactly its keys")
            view.keyDown(with: key("\t", code: 48))
            check(!annotator.isDrawing && session.selector.shape == .rectangle, "Tab picks the rectangle region")
            withExtendedLifetime(session) {}
        }
    }

    private static func toolbarCustomization(_ app: AppDelegate) {
        let pages = TaskPages(app: app)
        let window = SettingsWindow(title: "Task settings") { pages.pages() }
        pages.window = window
        var applied = 0
        window.onChange = { applied += 1 }
        let size = NSSize(width: 960, height: 720)
        let root = window.prepareSnapshot(page: "region", size: size)
        render(root, "settings-region-capture")

        if let quick = option(window, "Quick capture"), let multi = option(window, "Multi region mode") {
            check(quick.isEnabled && app.model.tasks.capture.region.quickCapture, "quick capture starts on")
            // What the form shows follows: the first switch is Quick capture's.
            func quickSwitch() -> NSSwitch? {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
                return all(NSSwitch.self, in: root).max { $0.convert(NSPoint.zero, to: nil).y < $1.convert(NSPoint.zero, to: nil).y }
            }
            check(quickSwitch()?.isEnabled == true, "its switch can be used")
            multi.check.choose(true)
            check(quickSwitch()?.isEnabled == false, "and is dimmed in multi region mode")
            check(app.model.tasks.capture.region.multiRegion && option(window, "Quick capture")?.isEnabled == false,
                  "multi region mode overrides quick capture")
            multi.check.choose(false)
        } else {
            check(false, "the region page has quick capture and multi region mode")
        }

        func open() -> ToolbarCustomizationView? {
            guard let line = controls(window).compactMap({ $0.control as? Buttons })
                .first(where: { $0.buttons.first?.title == "Customize toolbar..." }) else { return nil }
            line.press(0)
            return find(ToolbarCustomizationView.self, in: root)
        }
        guard let dialog = open() else { return check(false, "the toolbar window opens") }
        check(dialog.frame.size == size && dialog.toolbarSlots.count == 21 && dialog.tiles.count == 4
              && dialog.selectedItem == "RegionRectangle" && dialog.primary.text == "Tab" && dialog.secondary.text == "NumPad0",
              "it shows the toolbar, the available items and the first item's shortcuts: \(dialog.toolbarSlots.count)")
        render(root, "toolbar-customize")

        func middle(_ view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: dialog) }
        func drag(_ view: ArrangementSlotView, to point: NSPoint, release: Bool = true) {
            let from = middle(view)
            dialog.press(view, at: from, onGrip: false, clicks: 1)
            dialog.drag(to: NSPoint(x: from.x + 6, y: from.y))
            dialog.drag(to: point)
            if release { dialog.release(at: point) }
        }
        func tile(_ name: String) -> ArrangementSlotView { dialog.tiles.first { $0.name == name }! }
        func slot(_ name: String) -> ArrangementSlotView { dialog.toolbarSlots.first { $0.name == name }! }
        func left(_ view: ArrangementSlotView) -> NSPoint { view.convert(NSPoint(x: 4, y: view.bounds.midY), to: dialog) }

        drag(tile("Ellipse region"), to: left(slot("Select")), release: false)
        render(root, "toolbar-customize-dragging")
        dialog.release(at: left(slot("Select")))
        check(dialog.arrangement.item("RegionEllipse")?.isVisible == true && dialog.selectedItem == "RegionEllipse"
              && dialog.arrangement.slotIndex(of: "RegionEllipse") == 2, "an item dragged onto the toolbar lands where dropped")
        let onto = middle(tile("Spacer"))
        drag(slot("Clone"), to: NSPoint(x: onto.x + 300, y: onto.y))
        check(dialog.arrangement.item("Clone")?.isVisible == false && dialog.tiles.contains { $0.name == "Clone" },
              "an item dragged off the toolbar is hidden")
        let count = dialog.toolbarSlots.count
        drag(tile("Blank spacer"), to: left(slot("Line")))
        check(dialog.toolbarSlots.count == count + 1 && dialog.selectedSpacer == "Line" && dialog.spacerWidth != nil
              && dialog.arrangement.item("Line")?.showSpacerLine == false, "a spacer dragged between items splits them")

        // The right edge of a spacer changes its width.
        if let index = dialog.arrangement.slotIndex(of: "Line").map({ $0 - 1 }) {
            let spacer = dialog.toolbarSlots[index]
            let scale = spacer.frame.width / spacer.bounds.width
            let from = middle(spacer)
            dialog.press(spacer, at: from, onGrip: true, clicks: 1)
            dialog.drag(to: NSPoint(x: from.x + 20 * scale, y: from.y))
            dialog.release(at: NSPoint(x: from.x + 20 * scale, y: from.y))
            check(dialog.arrangement.item("Line")?.spacerWidth == 20, "a spacer is resized by its edge")
            render(root, "toolbar-customize-spacer")
            _ = dialog.key(key("", code: 124, flags: .shift), on: spacer)
            check(dialog.arrangement.item("Line")?.spacerWidth == 24, "Shift and an arrow widen it")
            // Escape gives a drag up.
            drag(spacer, to: middle(tile("Spacer")), release: false)
            _ = dialog.key(key("\u{1b}", code: 53), on: spacer)
            dialog.release(at: middle(tile("Spacer")))
            check(dialog.arrangement.item("Line")?.beginGroup == true, "Escape gives up a drag")
        }
        dialog.click(slot("Rectangle"))
        _ = dialog.key(key("", code: 123, flags: .control), on: slot("Rectangle"))
        check(dialog.arrangement.slotIndex(of: "Rectangle")! < dialog.arrangement.slotIndex(of: "Select")!,
              "Control and an arrow move an item")
        _ = dialog.key(key("\u{7f}", code: 51), on: slot("Rectangle"))
        check(dialog.arrangement.item("Rectangle")?.isVisible == false, "Delete hides an item")

        dialog.click(slot("Arrow"))
        dialog.primary.keyDown(with: key("e", code: 14))
        check(dialog.arrangement.item("Arrow")?.hotkey == "E" && dialog.arrangement.problem != nil, "a shortcut in use is reported")
        render(root, "toolbar-customize-conflict")
        _ = dialog.okButton.accessibilityPerformPress()
        check(dialog.superview != nil && app.model.tasks.capture.region.toolbarItems.isEmpty, "and cannot be saved")
        dialog.primary.keyDown(with: key("\u{7f}", code: 51))
        check(dialog.primary.text.isEmpty && dialog.arrangement.problem == nil, "Delete clears a shortcut")
        _ = dialog.primary.performKeyEquivalent(with: key("a", code: 0, flags: .command))
        window.window.makeFirstResponder(dialog.primary)
        _ = dialog.primary.performKeyEquivalent(with: key("a", code: 0, flags: [.control, .shift]))
        check(dialog.primary.text == "Ctrl+Shift+A", "a shortcut can hold modifiers: \(dialog.primary.text)")

        let double = tile("Clone")
        dialog.press(double, at: middle(double), onGrip: false, clicks: 2)
        check(dialog.arrangement.item("Clone")?.isVisible == true && dialog.toolbarSlots.last?.name == "Clone",
              "a double click adds an item at the end")

        let before = applied
        _ = dialog.okButton.accessibilityPerformPress()
        let saved = ToolbarItem.items(app.model.tasks.capture.region.toolbarItems)
        check(dialog.superview == nil && applied > before && saved.first { $0.id == "RegionEllipse" }?.isVisible == true
              && saved.first { $0.id == "Arrow" }?.hotkey == "Ctrl+Shift+A", "OK saves the toolbar")

        if let again = open() {
            check(again.arrangement.items == saved, "which is shown again")
            _ = again.resetButton.accessibilityPerformPress()
            check(again.arrangement.items == ToolbarItem.defaults, "reset restores ShareX's toolbar")
            _ = again.cancelButton.accessibilityPerformPress()
            check(again.superview == nil && ToolbarItem.items(app.model.tasks.capture.region.toolbarItems) == saved,
                  "Cancel changes nothing")
        }
        if let again = open() {
            for item in again.arrangement.hidden {
                let hidden = again.tiles.first { $0.name == item.name }!
                again.press(hidden, at: .zero, onGrip: false, clicks: 2)
            }
            check(again.tiles.count == 2, "every item can be shown")
            // The smallest window the settings allow.
            let small = window.prepareSnapshot(page: "region", size: NSSize(width: 640, height: 420))
            again.frame = small.bounds
            window.present(again)
            render(small, "toolbar-customize-small")
            again.close()
        }
        if open() != nil {
            window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            check(find(ToolbarCustomizationView.self, in: root) == nil, "closing the window gives the dialog up")
        }
        app.model.tasks.capture.region = RegionOptions()
    }

    private static func region() {
        let image = sample(1600, 1000, hue: 0.58)
        let area = ScreenArea(frame: CGRect(x: 0, y: 0, width: 800, height: 500), scale: 2)
        let shot = DisplayShot(displayID: 1, frame: area.frame, scale: 2, image: image)
        let window = CGRect(x: 250, y: 80, width: 400, height: 300)

        func overlay(_ name: String, _ options: RegionOptions, _ change: (inout RegionSelector) -> Void) {
            let session = RegionSession(screens: [area], windows: [window], shots: [shot], options: options)
            session.update(change)
            let container = FlippedView(frame: NSRect(origin: .zero, size: area.frame.size))
            let frozen = FrozenView(frame: container.bounds)
            frozen.image = image
            container.addSubview(frozen)
            let view = session.views[0]
            view.frame = container.bounds
            container.addSubview(view)
            render(container, name)
        }
        overlay("region-hover", RegionOptions()) { $0.move(to: CGPoint(x: 420, y: 200)) }
        var options = RegionOptions()
        options.useCustomInfoText = true
        options.useSquareMagnifier = true
        options.showScreenCrosshair = true
        options.backgroundDimStrength = 50
        overlay("region-drag-options", options) {
            $0.mouseDown(at: CGPoint(x: 120, y: 90))
            $0.mouseDragged(to: CGPoint(x: 520, y: 330))
        }

        let session = RegionSession(screens: [area], windows: [], shots: [shot], options: RegionOptions())
        var outcome = RegionSelector.Outcome.none
        session.update {
            $0.mouseDown(at: CGPoint(x: 10, y: 20))
            $0.mouseDragged(to: CGPoint(x: 109.5, y: 69.5))
            outcome = $0.mouseUp(at: CGPoint(x: 109.5, y: 69.5))
        }
        if case .take(let found) = outcome, let rect = found.first?.bounds, let crop = Compositor.crop(rect, from: [shot]) {
            check(crop.width == 200 && crop.height == 100, "dragged region crops to 200x100 pixels")
        } else {
            check(false, "dragged region produced a picture")
        }
        var off = RegionOptions()
        off.detectWindows = false
        let plain = RegionSession(screens: [area], windows: [window], shots: [shot], options: off)
        plain.update { $0.move(to: CGPoint(x: 420, y: 200)) }
        check(plain.selector.hover == nil, "window detection can be turned off")
    }

    // MARK: The earlier name

    private static func renaming(_ root: URL) throws {
        let manager = FileManager.default
        let support = root.appendingPathComponent("rename-support"), pictures = root.appendingPathComponent("rename-pictures")
        try manager.createDirectory(at: support, withIntermediateDirectories: true)
        let fresh = AppModel.folders(support: support, pictures: pictures)
        check(fresh.settings.lastPathComponent == "Snipshot" && fresh.screenshots.path.hasSuffix("Snipshot/Screenshots"),
              "a new installation uses folders of the new name")

        // Settings saved under the earlier name, with its defaults and one path of the user's own.
        let earlier = support.appendingPathComponent("ShareXMac")
        try manager.createDirectory(at: pictures.appendingPathComponent("ShareX/Screenshots"), withIntermediateDirectories: true)
        var uploads = UploadersConfig()
        uploads.dropboxUploadPath = "ShareX/%y/%mo"
        uploads.emailSubject = "Sending email from ShareX"
        uploads.b2UploadPath = "ShareX/mine"
        uploads.dropbox.accessToken = "token"
        try JSONFile.save(uploads, to: earlier.appendingPathComponent("UploadersConfig.json"), secret: true)
        let moved = AppModel.folders(support: support, pictures: pictures)
        check(!manager.fileExists(atPath: earlier.path)
              && manager.fileExists(atPath: moved.settings.appendingPathComponent("UploadersConfig.json").path),
              "earlier settings move to the new folder")
        check(moved.screenshots.path.hasSuffix("ShareX/Screenshots"), "screenshots already taken stay in use")
        let model = AppModel(folder: moved.settings, defaultScreenshotsFolder: moved.screenshots)
        check(model.uploads.dropboxUploadPath == "Snipshot/%y/%mo" && model.uploads.emailSubject == "Sending email from Snipshot"
              && model.uploads.b2UploadPath == "ShareX/mine" && model.uploads.dropbox.accessToken == "token"
              && model.app.renamedFromShareX && model.problems.isEmpty,
              "old default names are replaced and everything else is kept")
        check(AppInfo.title == "Snipshot 0.17", "the title shows the name and version")
    }

    // MARK: Saving settings

    private static func persistence(_ root: URL) throws {
        let model = quietModel(root, "persist")
        model.app.theme = .light
        model.tasks.upload.namePattern = "%y"
        model.hotkeys.hotkeys.removeLast()
        model.uploads.dropbox.accessToken = "token"
        model.save()
        let again = AppModel(folder: model.folder, defaultScreenshotsFolder: model.defaultScreenshotsFolder)
        check(again.app == model.app && again.tasks == model.tasks && again.hotkeys == model.hotkeys && again.uploads == model.uploads
              && again.problems.isEmpty, "settings are saved and read back")
        let mode = try FileManager.default.attributesOfItem(atPath: model.folder.appendingPathComponent("UploadersConfig.json").path)
        check(mode[.posixPermissions] as? Int == 0o600, "account file is private")

        let zip = root.appendingPathComponent("backup.zip")
        try Backup.write(from: model.folder, names: AppModel.settingsFileNames, to: zip)
        let restored = root.appendingPathComponent("restored")
        let names = try Backup.read(zip, into: restored)
        check(names.count == 4, "backup holds the four settings files")
        let from = AppModel(folder: restored, defaultScreenshotsFolder: model.defaultScreenshotsFolder)
        check(from.uploads == model.uploads && from.app == model.app, "backup restores settings")
        try Data("junk".utf8).write(to: root.appendingPathComponent("junk.zip"))
        check((try? Backup.read(root.appendingPathComponent("junk.zip"), into: restored)) == nil, "a damaged backup is refused")

        let suite = "sharex.checks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "darkTheme")
        defaults.set(3, forKey: "screenshotDelay")
        defaults.set(AfterCaptureTask.saveImageToFile.rawValue, forKey: "afterCapture")
        let migrated = AppModel(folder: root.appendingPathComponent("migrate"), defaultScreenshotsFolder: root, migrating: defaults)
        check(migrated.app.theme == .light && migrated.tasks.capture.screenshotDelay == 3
              && migrated.tasks.afterCapture == [.saveImageToFile], "settings from the first version carry over")

        model.tasks.upload.namePattern = "shot-%i"
        model.tasks.upload.namePatternActiveWindow = "%pn-%i"
        check(model.fileName(for: model.tasks) == "shot-1" && model.fileName(for: model.tasks, processName: "App") == "App-2",
              "name patterns count up")
    }

    // MARK: Recording

    private static func recordingViews() {
        // The toolbar has ShareX's sizes.
        check(RecordingToolbarView.width(showTimer: true, showLabels: false, confirming: false) == 277
              && RecordingToolbarView.width(showTimer: true, showLabels: true, confirming: false) == 461
              && RecordingToolbarView.width(showTimer: false, showLabels: false, confirming: false) == 165, "toolbar widths")
        for labels in [false, true] {
            let toolbar = RecordingToolbarView(showTimer: true, showLabels: labels)
            let suffix = labels ? "-labels" : ""
            var pressed: [String] = []
            toolbar.onStartStop = { pressed.append("start") }
            toolbar.onPause = { pressed.append("pause") }
            toolbar.onRestart = { pressed.append("restart") }
            toolbar.onAbort = { pressed.append("abort") }
            toolbar.onConfirmAbort = { pressed.append("confirmed") }
            func titles() -> [String] { (0..<4).map { toolbar.content($0).title } }
            func pressAll() { toolbar.buttons.forEach { $0.press() } }
            check(titles() == ["Start", "Resume", "Restart", "Abort"], "waiting buttons: \(titles())")
            pressAll()
            check(pressed == ["start", "pause", "abort"], "restart is off while waiting: \(pressed)")
            render(toolbar, "recording-toolbar-waiting\(suffix)")
            toolbar.update(status: .recording, timer: "01:07:90")
            check(titles() == ["Stop", "Pause", "Restart", "Abort"] && toolbar.buttons[2].isEnabled, "recording buttons: \(titles())")
            check(toolbar.buttons.allSatisfy { ($0.toolTip ?? "").isEmpty == labels }, "tooltips stand in for labels")
            render(toolbar, "recording-toolbar\(suffix)")
            toolbar.update(status: .paused, timer: "01:07:90")
            check(titles() == ["Stop", "Resume", "Restart", "Abort"], "paused buttons: \(titles())")
            render(toolbar, "recording-toolbar-paused\(suffix)")
            toolbar.update(status: .working, timer: "00:00:00")
            check(titles() == ["Stop", "Pause", "Restart", "Abort"] && !toolbar.buttons[2].isEnabled, "starting buttons")
            toolbar.showConfirmation(true)
            check(toolbar.frame.width == 461 && toolbar.buttons.allSatisfy(\.isHidden) && !toolbar.confirmButton.isHidden,
                  "abort asks in the toolbar")
            render(toolbar, "recording-toolbar-confirm\(suffix)")
            toolbar.cancelButton.press()
            check(!toolbar.isConfirming && toolbar.buttons.allSatisfy { !$0.isHidden }, "cancel goes back")
            pressed = []
            toolbar.showConfirmation(true)
            toolbar.confirmButton.press()
            check(pressed == ["confirmed"], "abort is confirmed")
        }

        let screen = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let size = NSSize(width: 277, height: 42)
        let below = RecordingOverlay.toolbarOrigin(for: NSRect(x: 400, y: 300, width: 500, height: 300), size: size, in: screen, gap: 1.5)
        check(below.y == 300 - 1.5 - 42, "the toolbar sits under the area")
        let above = RecordingOverlay.toolbarOrigin(for: NSRect(x: 0, y: 10, width: 200, height: 300), size: size, in: screen, gap: 1.5)
        check(above.y == 311.5 && above.x == 0, "or above it")
        let whole = RecordingOverlay.toolbarOrigin(for: screen, size: size, in: screen, gap: 1.5)
        check(screen.contains(NSRect(origin: whole, size: size)), "or inside a whole display")
        check(RecordingController.clock(0) == "00:00:00" && RecordingController.clock(67.905) == "01:07:90"
              && RecordingController.clock(-1) == "00:00:00", "recorded time is written")
        check(RecordingStatusItem.image("video", color: RecorderColors.red).isValid
              && RecordingStatusItem.image("file-video", color: nil).isTemplate, "menu bar icons")

        let outline = RegionOutlineView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        render(outline, "recording-outline")
    }

    private static func setupBar() {
        var options = RecordingOptions()
        let view = RecorderSetupView(options: options, gif: false)
        var pressed: [String] = []
        view.onRecord = { pressed.append("record") }
        view.onCancel = { pressed.append("cancel") }
        var size: NSSize { view.frame.size }
        check(size.height == 46, "the collapsed bar is 46 high: \(size)")
        for name in ["Record", "Start delay", "Start delay options", "System audio", "System audio options", "Microphone",
                     "Microphone options", "Cursor", "Options", "Cancel"] {
            check(view.buttons[name] != nil, "the bar has \(name)")
        }
        render(view, "recorder-bar")
        view.buttons["Record"]?.press()
        view.buttons["Cancel"]?.press()
        check(pressed == ["record", "cancel"], "record and cancel")
        view.buttons["Start delay"]?.press()
        view.buttons["System audio"]?.press()
        view.buttons["Cursor"]?.press()
        check(view.draft.startDelayEnabled && !view.draft.systemAudio && !view.draft.showCursor, "the toggles change the settings")
        check(view.buttons["System audio"]?.icon() == "mute" && view.buttons["Start delay"]?.icon() == "timer",
              "icons show what is off")
        check(RecorderSetupView.delayName(1) == "1 second" && RecorderSetupView.delayName(3) == "3 seconds", "delay names")

        view.buttons["Options"]?.press()
        check(view.activePanel == "Options" && size.height > 150, "options open under the bar")
        render(view, "recorder-bar-options")
        view.showPanel("System audio")
        check(view.activePanel == "System audio", "one panel at a time")
        if let slider = find(VolumeSlider.self, in: view) {
            slider.set(212)
            check(slider.value == 210 && view.draft.systemAudioGain == 2.1, "the volume moves in steps of five")
            slider.set(900)
            check(view.draft.systemAudioGain == 4, "and stops at 400")
            slider.set(100)
        } else {
            check(false, "the volume slider is shown")
        }
        render(view, "recorder-bar-system-audio")
        view.showPanel("Microphone")
        render(view, "recorder-bar-microphone")
        view.showPanel("Microphone")
        check(view.activePanel == nil && size.height == 46, "a panel closes again")

        view.cancelOperation(nil)
        check(pressed.last == "cancel", "Escape cancels")

        options.showButtonLabels = true
        let labeled = RecorderSetupView(options: options, gif: false)
        check(labeled.frame.width > view.frame.width && labeled.buttons["Record"]?.title() == "Record"
              && labeled.buttons["System audio"]?.detail() == "On", "labels and On/Off can be shown")
        render(labeled, "recorder-bar-labels")
        let gif = RecorderSetupView(options: RecordingOptions(), gif: true)
        check(gif.buttons["System audio"] == nil && gif.buttons["Microphone"] == nil && gif.buttons["Cursor"] != nil,
              "a GIF has no sound sources")
        render(gif, "recorder-bar-gif")

        options.microphone = true
        options.microphoneDevice = "not connected"
        let missing = RecorderSetupView(options: options, gif: false)
        check(missing.errorMessage == "Unavailable microphone" && missing.buttons["Record"]?.isEnabled == false,
              "a missing microphone stops recording")
        render(missing, "recorder-bar-missing-microphone")
    }

    private static func barSettings(_ app: AppDelegate) {
        var chosen = RecordingOptions()
        chosen.framesPerSecond = 60
        app.recording.prepare(app.model.tasks)
        app.recording.commit(chosen)
        check(app.model.tasks.capture.recording.framesPerSecond == 60, "the bar's settings are saved")
        var own = app.model.hotkeys.hotkeys.first { $0.task.job == .screenRecorder }!
        own.task.useDefaultCaptureSettings = false
        app.model.hotkeys.hotkeys = [own]
        app.recording.prepare(own.task.resolved(with: app.model.tasks))
        chosen.framesPerSecond = 12
        app.recording.commit(chosen)
        check(app.model.hotkeys.hotkeys[0].task.capture.recording.framesPerSecond == 12
              && app.model.tasks.capture.recording.framesPerSecond == 60, "a hotkey keeps its own")
        app.model.hotkeys = HotkeysConfig()
        app.model.tasks.capture.recording = RecordingOptions()
        check(app.recording.menu().map(\.title) == ["Start", "Resume", "Restart", "Abort"]
              && app.recording.menu().allSatisfy { !$0.isEnabled }, "the recorder menu is off while idle")
    }

    /// A one second recording made from generated frames, as the screen would deliver them.
    private static func record(_ url: URL, gif: Bool) async throws {
        let sink = try RecordingSink(url: url, format: gif ? .gif(width: 320, height: 200)
            : .video(.init(width: 320, height: 200, framesPerSecond: 10, codec: .h264, bitrate: 1000)))
        for step in 0..<5 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 200, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: 320, height: 200, bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.draw(sample(320, 200, hue: 0.6), in: CGRect(x: 0, y: 0, width: 320, height: 200))
            context.setFillColor(NSColor.systemRed.cgColor)
            context.fill(CGRect(x: 20 + step * 50, y: 20, width: 40, height: 40))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            sink.queue.sync { sink.picture(buffer!, at: CMTime(value: CMTimeValue(1000 + step * 2), timescale: 10)) }
            try await Task.sleep(for: .milliseconds(30))
        }
        try await sink.finish(at: CMTime(value: 1010, timescale: 10))
    }

    private static func recordings(_ root: URL, _ pasteboard: NSPasteboard) async throws {
        let server = try TestServer()
        try await server.start()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(server.port)"
        server.answer = { request in
            (200, "{\"url\":\"\(base)/\(request.path.hasPrefix("/images") ? "picture" : "file")\"}")
        }
        let model = quietModel(root, "recordings")
        var images = CustomUploader()
        images.name = "Images"
        images.destinationType = "ImageUploader"
        images.requestURL = "\(base)/images"
        images.fileFormName = "file"
        images.url = "{json:url}"
        var files = images
        files.name = "Files"
        files.destinationType = "FileUploader"
        files.requestURL = "\(base)/files"
        model.uploads.customUploaders = [images, files]
        model.uploads.customImageUploader = 0
        model.uploads.customFileUploader = 1
        model.tasks.destinations.image = .custom
        model.tasks.destinations.file = .custom
        model.tasks.afterUpload = []
        model.tasks.afterCapture = [.saveImageToFile, .copyFilePathToClipboard]

        let folder = model.defaultScreenshotsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = AppDelegate(model: model, isSnapshot: true)
        app.createInterface()
        app.tasks.pasteboard = pasteboard
        app.tasks.revealInFinder = false

        // Saved only: listed with a picture of its first frame, and the path copied.
        let video = folder.appendingPathComponent("clip.mp4")
        try await record(video, gif: false)
        app.tasks.recorded(video, task: model.tasks, processName: "Safari", windowTitle: "Page")
        guard let item = app.history.items.first else { return check(false, "a recording is listed") }
        check(item.type == .file && item.processName == "Safari" && app.history.items.count == 1, "a video is listed once")
        check(await wait { pasteboard.string(forType: .string) == item.filePath }, "the recording's path is copied")
        let frame = ThumbnailCache.decode(path: video.path, fitting: CGSize(width: 200, height: 150))
        check(frame.map { $0.width <= 200 && $0.height <= 150 && $0.width > 100 } == true, "a video has a thumbnail")

        // Uploads go to the image uploader for GIFs and the file uploader for videos.
        var uploading = model.tasks
        uploading.afterCapture = [.uploadImageToHost]
        let animation = folder.appendingPathComponent("clip.gif")
        try await record(animation, gif: true)
        app.tasks.recorded(animation, task: uploading, processName: "", windowTitle: "")
        let gif = app.history.items[0].id
        check(await wait { app.history.item(gif)?.url == "\(base)/picture" }, "a GIF goes to the image uploader")
        let second = folder.appendingPathComponent("upload.mp4")
        try await record(second, gif: false)
        uploading.afterCapture = [.uploadImageToHost, .deleteFile]
        // Deleting goes to the Trash, so a copy in the temporary folder is used up.
        app.tasks.recorded(second, task: uploading, processName: "", windowTitle: "")
        let uploaded = app.history.items[0].id
        check(await wait { app.history.item(uploaded)?.url == "\(base)/file" }, "a video goes to the file uploader")
        check(!FileManager.default.fileExists(atPath: second.path) && app.history.item(uploaded)?.filePath == nil,
              "the file is deleted after it was read")

        app.main.prepareSnapshot(size: NSSize(width: 900, height: app.main.window.frame.height))
        for shown in app.main.items {
            app.main.thumbnails.preload(shown, fitting: CGSize(width: 1600, height: 1600))
        }
        app.main.prepareSnapshot(size: NSSize(width: 900, height: app.main.window.frame.height))
        render(app.main.snapshotView, "main-recordings")
    }

    // MARK: Sounds

    /// Which of ShareX's sounds each kind of task makes, without making any noise.
    private static func sounds(_ root: URL, _ pasteboard: NSPasteboard) async throws {
        let model = quietModel(root, "sounds")
        model.tasks.general = GeneralTaskSettings()
        model.tasks.general.showToastNotificationAfterTaskCompleted = false
        model.tasks.afterCapture = [.saveImageToFile]
        model.tasks.afterUpload = []
        let folder = model.defaultScreenshotsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = AppDelegate(model: model, isSnapshot: true)
        app.createInterface()
        app.tasks.pasteboard = pasteboard
        app.tasks.revealInFinder = false
        var played: [String] = []
        app.tasks.soundOutput = { url in
            check(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) is included")
            played.append(url.deletingPathExtension().lastPathComponent)
        }
        func expect(_ names: [String], _ message: String) async {
            _ = await wait { played.count >= names.count }
            try? await Task.sleep(for: .milliseconds(150))
            check(played == names, "\(message): \(played)")
            played = []
        }

        app.tasks.captured(sample(120, 90, hue: 0.1), task: model.tasks, processName: "", windowTitle: "")
        await expect(["CaptureSound", "TaskCompletedSound"], "a saved capture clicks and chimes")
        var copyOnly = model.tasks
        copyOnly.afterCapture = [.copyImageToClipboard]
        app.tasks.captured(sample(120, 90, hue: 0.2), task: copyOnly, processName: "", windowTitle: "")
        await expect(["CaptureSound"], "a capture that is only copied clicks")
        app.tasks.captured(sample(120, 90, hue: 0.3), task: model.tasks, processName: "", windowTitle: "", isCapture: false)
        await expect(["TaskCompletedSound"], "a picture from elsewhere only chimes")

        for gif in [false, true] {
            let url = folder.appendingPathComponent(gif ? "sound.gif" : "sound.mp4")
            try await record(url, gif: gif)
            app.tasks.recorded(url, task: model.tasks, processName: "", windowTitle: "")
            await expect(["TaskCompletedSound"], "a saved recording chimes")
        }

        ItemActions(app: app, selected: [app.history.items[0]]).copy(["text"])
        await expect(["ActionCompletedSound"], "copying makes the action sound")
        ItemActions(app: app, selected: [app.history.items[0]]).copyFiles()
        await expect(["ActionCompletedSound"], "copying a file makes the action sound")
        app.toggleHotkeys()
        app.toggleHotkeys()
        await expect(["ActionCompletedSound", "ActionCompletedSound"], "turning hotkeys off and on")

        model.tasks.general.playSoundAfterCapture = false
        model.tasks.general.playSoundAfterUpload = false
        model.tasks.general.playSoundAfterAction = false
        app.tasks.captured(sample(120, 90, hue: 0.4), task: model.tasks, processName: "", windowTitle: "")
        ItemActions(app: app, selected: [app.history.items[0]]).copy(["text"])
        await expect([], "sounds can be turned off")
    }

    // MARK: Capture and upload tasks

    private static func tasks(_ root: URL, _ pasteboard: NSPasteboard) async throws {
        let server = try TestServer()
        try await server.start()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(server.port)"
        server.answer = { request in
            if request.path.hasPrefix("/upload") { return (200, "{\"url\":\"\(base)/f/1.png\",\"del\":\"\(base)/d/1\"}") }
            if request.path.hasPrefix("/short") { return (200, "\(base)/s/abc") }
            if request.path.hasPrefix("/slow") { return nil }
            return (500, "server exploded")
        }

        let model = quietModel(root, "tasks")
        var uploader = CustomUploader()
        uploader.name = "Local"
        uploader.destinationType = "ImageUploader, TextUploader, FileUploader"
        uploader.requestURL = "\(base)/upload"
        uploader.fileFormName = "file"
        uploader.url = "{json:url}"
        uploader.deletionURL = "{json:del}"
        var shortener = CustomUploader()
        shortener.name = "Shortener"
        shortener.destinationType = "URLShortener"
        shortener.requestMethod = "GET"
        shortener.body = .none
        shortener.requestURL = "\(base)/short"
        shortener.parameters = ["u": "{input}"]
        var broken = uploader
        broken.name = "Broken"
        broken.requestURL = "\(base)/broken"
        var slow = uploader
        slow.name = "Slow"
        slow.requestURL = "\(base)/slow"
        model.uploads.customUploaders = [uploader, shortener, broken, slow]
        model.uploads.customImageUploader = 0
        model.uploads.customTextUploader = 0
        model.uploads.customFileUploader = 0
        model.uploads.customURLShortener = 1
        model.tasks.destinations.image = .custom
        model.tasks.destinations.text = .custom
        model.tasks.destinations.file = .custom
        model.tasks.destinations.shortener = .custom
        model.tasks.afterCapture = [.copyImageToClipboard, .saveImageToFile, .saveThumbnailImageToFile, .uploadImageToHost]
        model.tasks.afterUpload = [.copyURLToClipboard, .useURLShortener]

        let app = AppDelegate(model: model, isSnapshot: true)
        app.createInterface()
        app.tasks.pasteboard = pasteboard
        func finished(_ id: UUID) -> Bool { app.tasks.states[id] == nil && app.history.item(id)?.url.isEmpty == false }

        // Capture, save, thumbnail, upload, shorten and copy.
        app.tasks.captured(sample(400, 300, hue: 0.2), task: model.tasks, processName: "Safari", windowTitle: "Page")
        guard let capture = app.history.items.first else { return check(false, "a capture is listed") }
        check(await wait { finished(capture.id) && app.history.item(capture.id)?.shortenedURL.isEmpty == false },
              "capture uploads and is shortened: \(String(describing: app.tasks.states[capture.id]))")
        let done = app.history.item(capture.id)!
        check(done.url == "\(base)/f/1.png" && done.deletionURL == "\(base)/d/1" && done.host == "Local", "result is recorded")
        check(done.filePath.map { FileManager.default.fileExists(atPath: $0) } == true && done.name.hasPrefix("Safari_"),
              "capture is saved under the app's name")
        let saved = (try? FileManager.default.contentsOfDirectory(atPath: (done.filePath! as NSString).deletingLastPathComponent)) ?? []
        check(saved.contains { $0.contains("-thumbnail") }, "thumbnail is saved")
        check(await wait { pasteboard.string(forType: .string) == "\(base)/s/abc" }, "short link is copied")
        let sent = server.requests.first { $0.path.hasPrefix("/upload") }
        check(sent.map { $0.body.range(of: Data([0x89, 0x50, 0x4E, 0x47])) != nil } == true, "the picture reached the server")
        check(app.main.items.contains { $0.id == capture.id }, "upload appears in the main window")

        // Copy only: nothing on disk, still listed.
        var quiet = model.tasks
        quiet.afterCapture = [.copyImageToClipboard]
        app.tasks.captured(sample(100, 80, hue: 0.4), task: quiet, processName: "", windowTitle: "")
        let copied = app.history.items[0]
        check(copied.filePath == nil && app.main.thumbnails.memoryImage(for: copied.id) != nil
              && pasteboard.data(forType: .png) != nil, "copy only keeps the picture in memory")

        // Actions run on the saved file.
        var action = ExternalProgram()
        action.isActive = true
        action.name = "Copy"
        action.path = "/bin/cp"
        action.args = "\"%input\" \"%output\""
        action.outputExtension = "bak"
        var acting = model.tasks
        acting.afterCapture = [.saveImageToFile, .performActions, .copyFilePathToClipboard]
        acting.actions = [action]
        app.tasks.captured(sample(100, 80, hue: 0.5), task: acting, processName: "", windowTitle: "")
        let acted = app.history.items[0].id
        check(await wait { app.history.item(acted)?.filePath?.hasSuffix(".bak") == true }, "an action's output replaces the file")
        check(await wait { pasteboard.string(forType: .string) == app.history.item(acted)?.filePath }, "the output path is copied")

        // A file, text, an address and the clipboard.
        let file = root.appendingPathComponent("notes.bin")
        try Data("binary".utf8).write(to: file)
        model.tasks.afterUpload = []
        app.tasks.uploadFiles([file], task: model.tasks)
        let fileItem = app.history.items[0].id
        check(await wait { finished(fileItem) }, "a file uploads")
        app.tasks.uploadText("hello text", task: model.tasks)
        let textItem = app.history.items[0]
        check(await wait { finished(textItem.id) } && textItem.type == .text && textItem.filePath != nil, "text uploads and is saved")
        app.tasks.shorten("https://example.com/long", task: model.tasks)
        let urlItem = app.history.items[0].id
        check(await wait { app.history.item(urlItem)?.shortenedURL == "\(base)/s/abc" }, "an address is shortened")
        check(server.requests.contains { $0.path == "/short?u=https%3A%2F%2Fexample.com%2Flong" }, "the address is sent encoded")
        pasteboard.clearContents()
        pasteboard.setString("from the clipboard", forType: .string)
        let before = app.history.items.count
        app.tasks.uploadClipboard(task: model.tasks)
        let clip = app.history.items[0].id
        check(app.history.items.count == before + 1, "clipboard text starts an upload")
        check(await wait { finished(clip) }, "clipboard text uploads")

        // A filter sends matching files elsewhere.
        var shared = SharedFolderAccount()
        shared.rootPath = root.appendingPathComponent("shared").path
        model.uploads.sharedFolders = [shared]
        var filtered = model.tasks
        filtered.upload.uploaderFilters = [UploaderFilter(kind: .file, uploader: FileDestination.sharedFolder.rawValue, extensions: "bin")]
        app.tasks.uploadFiles([file], task: filtered)
        check(await wait { app.history.item(fileItem)?.host == "Shared folder" }, "uploader filter applies")

        // Limit of one at a time.
        model.app.uploadLimit = 1
        var several: [URL] = []
        for number in 0..<3 {
            let url = root.appendingPathComponent("many\(number).bin")
            try Data("x".utf8).write(to: url)
            several.append(url)
        }
        app.tasks.uploadFiles(several, task: model.tasks)
        check(app.tasks.states.values.filter { $0 == .queued }.count >= 2, "uploads wait their turn")
        check(await wait { app.tasks.states.isEmpty }, "all queued uploads finish")
        model.app.uploadLimit = 5

        // Failure and stopping.
        var failing = model.tasks
        failing.overrideCustomUploader = true
        failing.customUploaderIndex = 2
        app.tasks.uploadText("will fail", task: failing)
        let failed = app.history.items[0].id
        check(await wait { if case .failed(let text) = app.tasks.states[failed] { return text.contains("server exploded") }; return false },
              "a server error is shown")
        failing.customUploaderIndex = 3
        app.tasks.uploadText("will be stopped", task: failing)
        let stopped = app.history.items[0].id
        check(await wait { server.requests.contains { $0.path.hasPrefix("/slow") } }, "slow upload starts")
        app.tasks.stop([stopped])
        check(await wait { app.tasks.states[stopped] == .stopped }, "an upload can be stopped")

        model.app.disableUpload = true
        let count = app.history.items.count
        app.tasks.uploadText("nothing", task: model.tasks)
        check(app.history.items.count == count, "disabled uploads send nothing")
        model.app.disableUpload = false

        app.history.save()
        let reread = HistoryStore(historyURL: model.historyURL, screenshotsFolder: model.screenshotsFolder)
        check(reread.item(capture.id)?.url == "\(base)/f/1.png", "uploads are in the saved history")
    }

    private static func signIn() async throws {
        let listener = try LoopbackListener(state: "right")
        var codes: [String] = []
        let port = try await listener.start { result in
            if case .success(let code) = result { DispatchQueue.main.async { codes.append(code) } }
        }
        func visit(_ query: String) async -> Int {
            let url = URL(string: "http://127.0.0.1:\(port)/?\(query)")!
            let response = try? await URLSession.shared.data(from: url).1
            return (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        let wrong = await visit("state=wrong&code=evil")
        check(wrong == 400 && codes.isEmpty, "a sign in with the wrong state is ignored")
        let right = await visit("state=right&code=good")
        check(right == 200, "the sign in page answers")
        check(await wait { codes == ["good"] }, "the sign in code arrives")
        listener.stop()
    }

    private static func watching(_ root: URL) throws {
        let folder = root.appendingPathComponent("watched")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: folder.appendingPathComponent("old.png"))
        var settings = WatchFolder()
        settings.path = folder.path
        settings.filter = "*.png"
        let watcher = WatchFolders()
        var found: [String] = []
        watcher.onFile = { url, _ in found.append(url.lastPathComponent) }
        watcher.configure(enabled: true, folders: [settings])
        try Data("new".utf8).write(to: folder.appendingPathComponent("new.png"))
        try Data("new".utf8).write(to: folder.appendingPathComponent("new.txt"))
        watcher.scan()
        watcher.scan()
        watcher.scan()
        check(found == ["new.png"], "a watched folder reports each new matching file once (got \(found))")
        watcher.configure(enabled: false, folders: [])
    }
}
