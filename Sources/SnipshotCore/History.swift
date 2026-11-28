// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's history items (ShareX.HistoryLib) and the list the main window shows.

import Foundation

public struct HistoryItem: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, CaseIterable { case image = "Image", text = "Text", file = "File", url = "URL" }

    public var id = UUID()
    /// Nil for a capture that was only copied, and for shortened addresses.
    public var filePath: String?
    public var name = ""
    public var date = Date()
    public var type = Kind.image
    public var host = ""
    public var url = ""
    public var thumbnailURL = ""
    public var deletionURL = ""
    public var shortenedURL = ""
    public var processName = ""
    public var windowTitle = ""
    public var tag = ""
    public var favorite = false
    public var inMainWindow = true
    /// Made while the app is running; items loaded at launch show as "History".
    public var isNew = false
    /// False for items that last only until the app quits.
    public var persist = true

    public init(filePath: String? = nil, name: String = "", date: Date = Date(), type: Kind = .image) {
        self.filePath = filePath
        self.name = name
        self.date = date
        self.type = type
    }

    /// The address to open or copy: the short one when there is one.
    public var link: String { shortenedURL.isEmpty ? url : shortenedURL }

    private enum CodingKeys: String, CodingKey {
        case id, filePath, name, date, type, host, url, thumbnailURL, deletionURL, shortenedURL, processName, windowTitle, tag
        case favorite, inMainWindow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        id = try c.decode(UUID.self, forKey: .id)
        filePath = try c.decodeIfPresent(String.self, forKey: .filePath)
        name = try c.decode(String.self, forKey: .name)
        date = try c.decode(Date.self, forKey: .date)
        type = try c.decodeIfPresent(Kind.self, forKey: .type) ?? .image
        host = try text(.host)
        url = try text(.url)
        thumbnailURL = try text(.thumbnailURL)
        deletionURL = try text(.deletionURL)
        shortenedURL = try text(.shortenedURL)
        processName = try text(.processName)
        windowTitle = try text(.windowTitle)
        tag = try text(.tag)
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        inMainWindow = try c.decodeIfPresent(Bool.self, forKey: .inMainWindow) ?? true
    }
}

public struct HistoryFilter {
    public var text = ""
    public var type: HistoryItem.Kind?
    public var host: String?
    public var from: Date?
    public var to: Date?
    public var favoritesOnly = false
    public init() {}

    public func matches(_ item: HistoryItem) -> Bool {
        if favoritesOnly && !item.favorite { return false }
        if let type, item.type != type { return false }
        if let host, item.host != host { return false }
        if let from, item.date < from { return false }
        if let to, item.date >= to { return false }
        let words = text.split(separator: " ")
        return words.allSatisfy { word in
            [item.name, item.tag, item.url, item.shortenedURL, item.processName, item.windowTitle].contains {
                $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }
}

/// Every item ShareX knows of, newest first: the saved history plus images and videos found in the
/// screenshots folder. Removing an item from history is remembered so that scanning the folder does not bring it
/// back; its file is left alone.
public final class HistoryStore {
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "webp", "heic"]

    public static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv"]
    /// Files being written, which scanning the folder leaves alone.
    public var unfinished: Set<String> = []

    private struct Stored: Codable {
        var items: [HistoryItem]
        var removed: [String]
    }

    public private(set) var items: [HistoryItem] = []
    /// Items whose files are gone.
    public private(set) var missing: Set<UUID> = []
    private var removed: Set<String> = []
    public let historyURL: URL
    public var screenshotsFolder: URL
    public private(set) var problem: String?

    public init(historyURL: URL, screenshotsFolder: URL) {
        self.historyURL = historyURL
        self.screenshotsFolder = screenshotsFolder
        load()
        rescan()
    }

    public static func normalized(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func load() {
        guard let data = try? Data(contentsOf: historyURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        do {
            let stored = try decoder.decode(Stored.self, from: data)
            items = stored.items
            removed = Set(stored.removed)
        } catch {
            // Keep the unreadable file for the user instead of writing over it.
            let backup = historyURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: historyURL, to: backup)
            problem = "The history file could not be read and was renamed to \(backup.lastPathComponent)."
        }
    }

    public func save() {
        let saved = items.filter { $0.persist && ($0.filePath != nil || !$0.link.isEmpty) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do {
            try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(Stored(items: saved, removed: removed.sorted())).write(to: historyURL, options: .atomic)
        } catch {
            problem = "Could not save the history: \(error.localizedDescription)"
        }
    }

    /// Notes which files are gone and adds pictures and videos in the screenshots folder that are not listed.
    /// Returns true when something changed.
    @discardableResult
    public func rescan() -> Bool {
        let manager = FileManager.default
        var known = Set<String>()
        var gone = Set<UUID>()
        for item in items {
            guard let path = item.filePath else { continue }
            known.insert(Self.normalized(path))
            if !manager.fileExists(atPath: path) { gone.insert(item.id) }
        }

        var added = false
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .creationDateKey]
        if let files = manager.enumerator(at: screenshotsFolder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let url as URL in files {
                let ext = url.pathExtension.lowercased()
                let isImage = Self.imageExtensions.contains(ext)
                guard isImage || Self.videoExtensions.contains(ext) else { continue }
                let path = Self.normalized(url.path)
                guard !known.contains(path), !removed.contains(path), !unfinished.contains(path),
                      let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                let date = values.contentModificationDate ?? values.creationDate ?? Date()
                items.append(HistoryItem(filePath: path, name: url.lastPathComponent, date: date, type: isImage ? .image : .file))
                known.insert(path)
                added = true
            }
        }

        let changed = added || gone != missing
        missing = gone
        if added {
            sort()
            save()
        }
        return changed
    }

    private func sort() {
        items.sort { $0.date != $1.date ? $0.date > $1.date : $0.name > $1.name }
    }

    /// Items the main window lists: those not cleared from it that still have something to show.
    public func mainItems(limit: Int = 0) -> [HistoryItem] {
        let visible = items.filter { $0.inMainWindow && ($0.filePath == nil || !missing.contains($0.id) || !$0.link.isEmpty) }
        return limit > 0 ? Array(visible.prefix(limit)) : visible
    }

    public func item(_ id: UUID) -> HistoryItem? { items.first { $0.id == id } }

    @discardableResult
    public func add(_ item: HistoryItem) -> HistoryItem {
        var item = item
        item.isNew = true
        if let path = item.filePath.map(Self.normalized) {
            item.filePath = path
            removed.remove(path)
            // A file saved over again replaces its earlier entry.
            items.removeAll { $0.filePath == path }
        }
        items.insert(item, at: 0)
        missing.remove(item.id)
        save()
        return item
    }

    /// Adds many items at once, keeping their dates.
    public func importItems(_ new: [HistoryItem]) {
        for item in new {
            if let path = item.filePath { removed.remove(path) }
            items.append(item)
        }
        sort()
        save()
    }

    public func update(_ id: UUID, _ change: (inout HistoryItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        if let path = items[index].filePath {
            if FileManager.default.fileExists(atPath: path) { missing.remove(id) } else { missing.insert(id) }
        }
        save()
    }

    /// Takes items off the main window's list. They stay in the history.
    public func removeFromMain(_ ids: Set<UUID>) {
        for index in items.indices where ids.contains(items[index].id) { items[index].inMainWindow = false }
        // Items that cannot be saved have nowhere else to be.
        items.removeAll { ids.contains($0.id) && (!$0.persist || ($0.filePath == nil && $0.link.isEmpty)) }
        save()
    }

    /// Deletes items from the history. Their files stay on disk.
    public func delete(_ ids: Set<UUID>) {
        for item in items where ids.contains(item.id) {
            if let path = item.filePath { removed.insert(path) }
        }
        items.removeAll { ids.contains($0.id) }
        missing.subtract(ids)
        save()
    }

    public var hosts: [String] { Set(items.map(\.host).filter { !$0.isEmpty }).sorted() }
}
