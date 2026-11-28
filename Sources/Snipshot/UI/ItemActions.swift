// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// What can be done with selected items, after ShareX's UploadInfoManager.cs.

import AppKit
import SnipshotCore

@MainActor
struct ItemActions {
    unowned let app: AppDelegate
    /// The selected items in the order they were selected.
    let selected: [HistoryItem]

    private var history: HistoryStore { app.history }
    private var files: [HistoryItem] { selected.filter { $0.filePath.map(FileManager.default.fileExists(atPath:)) ?? false } }
    private var linked: [HistoryItem] { selected.filter { !$0.url.isEmpty } }

    private static let imageExtensions = HistoryStore.imageExtensions
    private func isImage(_ path: String) -> Bool { Self.imageExtensions.contains((path as NSString).pathExtension.lowercased()) }

    static func url(_ item: HistoryItem) -> URL? { item.filePath.map(URL.init(fileURLWithPath:)) }

    static func open(_ address: String) {
        // Only web addresses are opened: results come from servers.
        guard let url = URL(string: address), url.scheme == "http" || url.scheme == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    func openFile() {
        if let item = files.first, let url = Self.url(item) { NSWorkspace.shared.open(url) }
    }

    func showInFinder() {
        let urls = files.compactMap(Self.url)
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    /// ShareX opens the address when there is one and the file otherwise.
    func openDefault() {
        guard let first = selected.first else { return }
        if !first.link.isEmpty { Self.open(first.link) } else { openFile() }
    }

    func copy(_ lines: [String]) {
        let lines = lines.filter { !$0.isEmpty }
        if lines.isEmpty { return }
        AfterCapture.copy(lines.joined(separator: "\n"), to: app.tasks.pasteboard)
        copied()
    }

    /// ShareX's sound after something is copied.
    private func copied() { app.tasks.play(.action, task: app.model.tasks) }

    func copyFiles() {
        let urls = files.compactMap { Self.url($0).map { $0 as NSURL } }
        guard !urls.isEmpty else { return }
        app.tasks.pasteboard.clearContents()
        if app.tasks.pasteboard.writeObjects(urls) { copied() }
    }

    private func image(_ item: HistoryItem) -> CGImage? {
        app.main.thumbnails.memoryImage(for: item.id) ?? item.filePath.flatMap { isImage($0) ? ThumbnailCache.decodeFull(path: $0) : nil }
    }

    func copyImage() {
        if let item = selected.first, let image = image(item) {
            AfterCapture.copyImage(image, to: app.tasks.pasteboard)
            copied()
        }
    }

    func upload() {
        for item in files {
            app.tasks.uploadFiles([Self.url(item)!], task: app.model.tasks)
        }
        // A capture that was only copied still has its picture.
        for item in selected where item.filePath == nil {
            if let image = app.main.thumbnails.memoryImage(for: item.id) { app.tasks.uploadImage(image, task: app.model.tasks) }
        }
    }

    func download() {
        for item in linked where item.filePath == nil || files.isEmpty { app.tasks.downloadAndUpload(item.url, task: app.model.tasks) }
    }

    private static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private func openMenu() -> [MenuEntry] {
        let first = selected[0]
        var entries: [MenuEntry] = []
        for (title, icon, address) in [("URL", "link", first.url), ("Shortened URL", "short-link", first.shortenedURL),
                                       ("Thumbnail URL", "image", first.thumbnailURL), ("Deletion URL", "trash", first.deletionURL)]
        where !address.isEmpty {
            entries.append(MenuEntry(title: title, icon: icon) { Self.open(address) })
        }
        if !files.isEmpty {
            if !entries.isEmpty { entries.append(.separator) }
            entries.append(MenuEntry(title: "File", icon: "file", shortcut: "⌘↩") { openFile() })
            entries.append(MenuEntry(title: "Folder", icon: "folder-open", shortcut: "⇧↩") { showInFinder() })
        }
        return entries
    }

    private func copyMenu() -> [MenuEntry] {
        var entries: [MenuEntry] = []
        func group(_ list: [MenuEntry]) {
            if list.isEmpty { return }
            if !entries.isEmpty { entries.append(.separator) }
            entries += list
        }
        func text(_ title: String, _ icon: String, _ lines: [String]) -> MenuEntry? {
            lines.contains { !$0.isEmpty } ? MenuEntry(title: title, icon: icon) { copy(lines) } : nil
        }
        group([
            text("URL", "link", selected.map(\.url)), text("Shortened URL", "short-link", selected.map(\.shortenedURL)),
            text("Thumbnail URL", "image", selected.map(\.thumbnailURL)), text("Deletion URL", "trash", selected.map(\.deletionURL))
        ].compactMap { $0 })

        var content: [MenuEntry] = []
        let first = selected[0]
        if !files.isEmpty { content.append(MenuEntry(title: "File", icon: "file", shortcut: "⇧C") { copyFiles() }) }
        if app.main.thumbnails.memoryImage(for: first.id) != nil || files.first?.filePath.map(isImage) == true {
            content.append(MenuEntry(title: "Image", icon: "image", shortcut: "⌥C") { copyImage() })
            content.append(MenuEntry(title: "Image dimensions", icon: "ruler", action: {
                if let picture = image(first) { copy(["\(picture.width) x \(picture.height)"]) }
            }))
        }
        if first.type == .text, let path = files.first?.filePath {
            content.append(MenuEntry(title: "Text", icon: "file-text", action: {
                if let value = try? String(contentsOfFile: path, encoding: .utf8) { copy([value]) }
            }))
        }
        group(content)

        let urls = linked
        let images = urls.filter { isImage($0.url) || $0.type == .image }
        let thumbs = images.filter { !$0.thumbnailURL.isEmpty }
        var markup: [MenuEntry] = []
        if !urls.isEmpty {
            markup.append(MenuEntry(title: "HTML link", icon: "code") {
                copy(urls.map { "<a href=\"\(Self.html($0.url))\">\(Self.html($0.url))</a>" })
            })
            markup.append(MenuEntry(title: "Forum (BBCode) link", icon: "message") { copy(urls.map { "[url]\($0.url)[/url]" }) })
            markup.append(MenuEntry(title: "Markdown link", icon: "link") { copy(urls.map { "[\($0.url)](\($0.url))" }) })
        }
        if !images.isEmpty {
            markup.append(MenuEntry(title: "HTML image", icon: "file-code") { copy(images.map { "<img src=\"\(Self.html($0.url))\"/>" }) })
            markup.append(MenuEntry(title: "Forum (BBCode) image", icon: "messages") { copy(images.map { "[img]\($0.url)[/img]" }) })
            markup.append(MenuEntry(title: "Markdown image", icon: "image") { copy(images.map { "![](\($0.url))" }) })
        }
        if !thumbs.isEmpty {
            markup.append(MenuEntry(title: "HTML linked image", icon: "braces") {
                copy(thumbs.map { "<a href=\"\(Self.html($0.url))\"><img src=\"\(Self.html($0.thumbnailURL))\"/></a>" })
            })
            markup.append(MenuEntry(title: "Forum (BBCode) linked image", icon: "message-share") {
                copy(thumbs.map { "[url=\($0.url)][img]\($0.thumbnailURL)[/img][/url]" })
            })
            markup.append(MenuEntry(title: "Markdown linked image", icon: "images") {
                copy(thumbs.map { "[![](\($0.thumbnailURL))](\($0.url))" })
            })
        }
        group(markup)

        let paths = selected.compactMap(\.filePath)
        var names: [MenuEntry] = []
        if !paths.isEmpty {
            let urls = paths.map(URL.init(fileURLWithPath:))
            names = [
                MenuEntry(title: "File path", icon: "file-path", shortcut: "⇧⌘C") { copy(paths) },
                MenuEntry(title: "File name", icon: "file") { copy(urls.map { $0.deletingPathExtension().lastPathComponent }) },
                MenuEntry(title: "File name with extension", icon: "files") { copy(urls.map(\.lastPathComponent)) },
                MenuEntry(title: "Folder", icon: "folder") { copy(urls.map { $0.deletingLastPathComponent().path }) }
            ]
        }
        group(names)

        group(app.model.app.clipboardContentFormats.map { format in
            MenuEntry(title: format.description.isEmpty ? format.format : format.description, icon: "clipboard-copy") {
                copy(selected.map { TaskText.format(format.format, item: $0) })
            }
        })
        return entries
    }

    /// Open, copy, upload and link entries, shared by the main window and the history windows.
    func common() -> [MenuEntry] {
        guard let first = selected.first else { return [] }
        var entries: [MenuEntry] = []
        let open = openMenu()
        if !open.isEmpty { entries.append(MenuEntry(title: "Open", icon: "external-link", children: { open })) }
        entries.append(MenuEntry(title: "Copy", icon: "copy", children: { copyMenu() }))
        let uploads = !app.model.app.disableUpload
        if uploads, !files.isEmpty || app.main.thumbnails.memoryImage(for: first.id) != nil {
            entries.append(MenuEntry(title: "Upload selected file", icon: "file-upload", shortcut: "⌘U") { upload() })
        }
        if uploads, files.isEmpty, !first.url.isEmpty, first.type != .url {
            entries.append(MenuEntry(title: "Download selected URL", icon: "download", shortcut: "⌘D") { download() })
        }
        if uploads, !first.url.isEmpty {
            entries.append(MenuEntry(title: "Shorten selected URL", icon: "short-link", children: {
                URLShortenerDestination.allCases.map { destination in
                    MenuEntry(title: destination.title, icon: "short-link", action: {
                        for item in linked { app.tasks.shorten(item: item.id, with: destination, task: app.model.tasks) }
                    })
                }
            }))
            entries.append(MenuEntry(title: "Share selected URL", icon: "share", children: {
                SharingDestination.allCases.map { destination in
                    MenuEntry(title: destination.title, icon: "share") {
                        app.tasks.share(first.link, with: destination, task: app.model.tasks)
                    }
                }
            }))
            entries.append(MenuEntry(title: "Show QR code...", icon: "qr-code") { Dialogs.showQRCode(first.link) })
        }
        if let path = files.first?.filePath {
            let programs = app.model.tasks.actions.filter { !$0.name.isEmpty && !$0.path.isEmpty && $0.accepts(fileName: path) }
            if !programs.isEmpty {
                entries.append(MenuEntry(title: "Run action", icon: "play", children: {
                    programs.map { program in
                        MenuEntry(title: program.name, icon: "play") { run(program, path: path) }
                    }
                }))
            }
        }
        return entries
    }

    private func run(_ program: ExternalProgram, path: String) {
        var active = program
        active.isActive = true
        Task { @MainActor in
            var result = AfterCaptureResult(fileURL: URL(fileURLWithPath: path))
            await AfterCapture.performActions(&result, programs: [active], runner: app.tasks.runner)
            if !result.errors.isEmpty { app.main.showToast(result.errors.joined(separator: " ")) }
            app.history.rescan()
            app.historyChanged()
        }
    }

    /// Moves the selected files to the Trash and deletes their history, after asking when that is set.
    func deleteFiles(from window: NSWindow?, alsoHistory: Bool) {
        let items = files
        guard !items.isEmpty else { return }
        if app.model.app.showFileDeleteConfirmation {
            let message = items.count == 1 ? "Move \"\(items[0].name)\" to the Trash?" : "Move \(items.count) files to the Trash?"
            guard Dialogs.confirm(message, button: "Move to Trash") else { return }
        }
        var failures: [String] = []
        var deleted: Set<UUID> = []
        for item in items {
            do {
                try FileManager.default.trashItem(at: Self.url(item)!, resultingItemURL: nil)
                deleted.insert(item.id)
            } catch {
                failures.append(item.name)
            }
        }
        app.tasks.forget(deleted)
        if alsoHistory { history.delete(deleted) } else { history.removeFromMain(deleted) }
        history.rescan()
        app.historyChanged()
        if !failures.isEmpty { app.main.showToast("Could not delete \(failures.joined(separator: ", ")).") }
    }

    /// Handles the keys ShareX's lists share. Returns false for others.
    func handle(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        guard !selected.isEmpty else { return false }
        if event.keyCode == 36 || event.keyCode == 76 {
            if command { openFile() } else if shift { showInFinder() } else { openDefault() }
            return true
        }
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "u" where command: upload()
        case "d" where command: download()
        case "c" where command && shift: copy(selected.compactMap(\.filePath))
        case "c" where command: copy(selected.map { $0.link.isEmpty ? $0.filePath ?? "" : $0.link })
        case "c" where shift: copyFiles()
        case "c" where option: copyImage()
        default: return false
        }
        return true
    }
}
