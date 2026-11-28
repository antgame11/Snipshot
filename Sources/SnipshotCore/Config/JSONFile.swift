// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import Foundation

/// Settings kept as a JSON file. Keys missing from the file take their default values, so files
/// written by an older version still load.
public enum JSONFile {
    /// Fills `stored` in from `defaults`, object by object. Arrays are taken as stored, with each
    /// object in them completed from `elementDefaults` for its key.
    private static func merge(_ stored: Any, over defaults: Any, key: String, elementDefaults: [String: Any]) -> Any {
        if let storedObject = stored as? [String: Any], let defaultObject = defaults as? [String: Any] {
            var result = defaultObject
            for (name, value) in storedObject {
                result[name] = defaultObject[name].map { merge(value, over: $0, key: name, elementDefaults: elementDefaults) }
                    ?? complete(value, key: name, elementDefaults: elementDefaults)
            }
            return result
        }
        return complete(stored, key: key, elementDefaults: elementDefaults)
    }

    private static func complete(_ value: Any, key: String, elementDefaults: [String: Any]) -> Any {
        if let array = value as? [Any], let template = elementDefaults[key] {
            return array.map { merge($0, over: template, key: key, elementDefaults: elementDefaults) }
        }
        return value
    }

    private static func object<T: Encodable>(_ value: T) -> Any? {
        (try? encoder.encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// Defaults for the objects found inside arrays, by the array's key.
    private static var elementDefaults: [String: Any] {
        var result: [String: Any] = [:]
        result["hotkeys"] = object(HotkeyEntry())
        result["actions"] = object(ExternalProgram())
        result["watchFolders"] = object(WatchFolder())
        result["uploaderFilters"] = object(UploaderFilter())
        result["clipboardContentFormats"] = object(ClipboardFormat())
        result["ftpAccounts"] = object(FTPAccount())
        result["sharedFolders"] = object(SharedFolderAccount())
        result["toolbarItems"] = object(ToolbarItemOptions())
        return result
    }

    public static func decode<T: Codable>(_ data: Data, default value: T) throws -> T {
        let stored = try JSONSerialization.jsonObject(with: data)
        guard let defaults = object(value) else { return value }
        var templates = elementDefaults
        // A hotkey stored without some task settings takes their defaults.
        if let task = object(TaskSettings()), var hotkey = templates["hotkeys"] as? [String: Any] {
            hotkey["task"] = task
            hotkey.removeValue(forKey: "id")
            templates["hotkeys"] = hotkey
        }
        let merged = merge(stored, over: defaults, key: "", elementDefaults: templates)
        var completed = merged
        if var root = completed as? [String: Any], let hotkeys = root["hotkeys"] as? [[String: Any]] {
            root["hotkeys"] = hotkeys.map { entry -> [String: Any] in
                var entry = entry
                if entry["id"] == nil { entry["id"] = UUID().uuidString }
                return entry
            }
            completed = root
        }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: completed))
    }

    /// Reads a settings file. A file that cannot be read is moved aside, never overwritten.
    public static func load<T: Codable>(_ url: URL, default value: T) -> (value: T, problem: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (value, nil) }
        do {
            return (try decode(Data(contentsOf: url), default: value), nil)
        } catch {
            let backup = url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: url, to: backup)
            return (value, "\(url.lastPathComponent) could not be read and was renamed to \(backup.lastPathComponent).")
        }
    }

    /// `secret` files hold passwords and tokens and are readable by this user only.
    public static func save<T: Encodable>(_ value: T, to url: URL, secret: Bool = false) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
        if secret { try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    }
}
