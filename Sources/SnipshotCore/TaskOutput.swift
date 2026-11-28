// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import Foundation

public enum TaskText {
    /// ShareX's clipboard and "open URL" formats: `$result`, `$url`, `$filename` and the like,
    /// followed by the `%` name tokens.
    public static func format(_ pattern: String, item: HistoryItem, uploadSeconds: Double = 0) -> String {
        let path = item.filePath ?? ""
        let file = path.isEmpty ? item.name : (path as NSString).lastPathComponent
        let folder = path.isEmpty ? "" : (path as NSString).deletingLastPathComponent
        // Longer names come before the names they start with.
        let values: [(String, String)] = [
            ("$result", item.link.isEmpty ? path : item.link), ("$url", item.url), ("$shorturl", item.shortenedURL),
            ("$thumbnailurl", item.thumbnailURL), ("$deletionurl", item.deletionURL), ("$filepath", path),
            ("$filenamenoext", (file as NSString).deletingPathExtension), ("$filename", file), ("$folderpath", folder),
            ("$foldername", (folder as NSString).lastPathComponent),
            ("$uploadtime", String(Int((uploadSeconds * 1000).rounded())))
        ]
        // Name tokens apply to the pattern only, never to the addresses put into it.
        var parser = NameParser(.text)
        var text = parser.parse(pattern)
        var output = ""
        while true {
            // The earliest variable in what is left; of two at one place, the longer name.
            var best: (range: Range<String.Index>, value: String)?
            for (variable, value) in values {
                guard let range = text.range(of: variable) else { continue }
                if let current = best {
                    if range.lowerBound > current.range.lowerBound { continue }
                    if range.lowerBound == current.range.lowerBound, range.upperBound <= current.range.upperBound { continue }
                }
                best = (range, value)
            }
            guard let found = best else { break }
            output += text[..<found.range.lowerBound]
            output += found.value
            text = String(text[found.range.upperBound...])
        }
        return output + text
    }

    /// The upload setting that rewrites a result address with a regular expression.
    public static func replaceURL(_ url: String, settings: UploadTaskSettings) -> String {
        guard settings.urlRegexReplace, !url.isEmpty,
              let expression = try? NSRegularExpression(pattern: settings.urlRegexReplacePattern) else { return url }
        // .NET writes groups as $1 or ${1}.
        let template = settings.urlRegexReplaceReplacement.replacingOccurrences(of: #"\$\{(\d+)\}"#, with: "\\$$1",
                                                                               options: .regularExpression)
        return expression.stringByReplacingMatches(in: url, range: NSRange(url.startIndex..., in: url), withTemplate: template)
    }

    /// Splits an action's arguments the way a command line does, keeping quoted parts together,
    /// then fills in `%input` and `%output`. Nothing is passed through a shell.
    public static func arguments(_ template: String, input: String, output: String) -> [String] {
        var arguments: [String] = []
        var current = ""
        var quote: Character?
        var started = false
        for c in template {
            if let open = quote {
                if c == open { quote = nil } else { current.append(c) }
            } else if c == "\"" || c == "'" {
                quote = c
                started = true
            } else if c.isWhitespace {
                if started { arguments.append(current) }
                current = ""
                started = false
            } else {
                current.append(c)
                started = true
            }
        }
        if started { arguments.append(current) }
        return arguments.map {
            $0.replacingOccurrences(of: "%input", with: "\u{1}").replacingOccurrences(of: "%output", with: output)
                .replacingOccurrences(of: "\u{1}", with: input)
        }
    }

    public static func byteSize(_ bytes: Int, binary: Bool) -> String {
        let step = binary ? 1024.0 : 1000.0
        let units = binary ? ["B", "KiB", "MiB", "GiB", "TiB"] : ["B", "kB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unit = 0
        while value >= step, unit < units.count - 1 {
            value /= step
            unit += 1
        }
        return unit == 0 ? "\(bytes) B" : String(format: "%.1f %@", value, units[unit])
    }
}
