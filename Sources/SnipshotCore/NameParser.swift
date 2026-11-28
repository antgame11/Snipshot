// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Ported from ShareX.HelpersLib/NameParser/NameParser.cs. The random adjective, animal and emoji
// tokens are not included.

import Foundation

public struct NameParser {
    public enum Kind { case text, fileName, filePath, url }

    public var kind: Kind
    public var windowTitle: String?
    public var processName: String?
    public var imageWidth = 0
    public var imageHeight = 0
    public var maxNameLength = 0
    public var maxTitleLength = 0
    public var timeZone = TimeZone.current
    public var date = Date()
    /// Off for patterns that come from imported files.
    public var allowFileRead = false
    /// Advanced by one each time a pattern uses an increment token.
    public var autoIncrement = 0

    public init(_ kind: Kind = .fileName) { self.kind = kind }

    static let digits = "0123456789"
    static let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    static let lower = "abcdefghijklmnopqrstuvwxyz"
    static let alphanumeric = digits + upper + lower
    static let alphanumericInverse = digits + lower + upper
    static let base56 = "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz"

    private static func random(_ alphabet: String, _ count: Int) -> String {
        let characters = Array(alphabet)
        return String((0..<min(max(count, 0), 100)).map { _ in characters.randomElement()! })
    }

    private static func base(_ value: Int, _ radix: Int, _ alphabet: String) -> String {
        guard radix >= 2, radix <= alphabet.count else { return String(value) }
        let characters = Array(alphabet)
        var n = max(value, 0)
        var result = ""
        repeat {
            result.insert(characters[n % radix], at: result.startIndex)
            n /= radix
        } while n > 0
        return result
    }

    private static func pad(_ text: String, _ width: Int) -> String {
        String(repeating: "0", count: max(0, min(width, 100) - text.count)) + text
    }

    /// Replaces each `%token{a,b}` with the value for its arguments, then, when `plain` is set,
    /// each bare `%token`.
    private static func replace(_ text: inout String, _ token: String, plain: Bool = true, _ value: ([String]) -> String) {
        while let start = text.range(of: token + "{"),
              let close = text.range(of: "}", range: start.upperBound..<text.endIndex) {
            let arguments = text[start.upperBound..<close.lowerBound].split(separator: ",", omittingEmptySubsequences: false)
            text.replaceSubrange(start.lowerBound..<close.upperBound, with: value(arguments.map(String.init)))
        }
        while plain, let range = text.range(of: token) {
            text.replaceSubrange(range, with: value([]))
        }
    }

    public mutating func parse(_ pattern: String) -> String {
        var s = pattern
        if s.isEmpty { return "" }

        func put(_ token: String, _ value: String) { s = s.replacingOccurrences(of: token, with: value) }

        if let windowTitle {
            var title = sanitizeInput(windowTitle)
            if maxTitleLength > 0 { title = String(title.prefix(maxTitleLength)) }
            put("%t", title)
        }
        if let processName { put("%pn", sanitizeInput(processName)) }
        put("%width", imageWidth > 0 ? String(imageWidth) : "")
        put("%height", imageHeight > 0 ? String(imageHeight) : "")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday, .weekOfYear], from: date)
        let year = c.year ?? 0, month = c.month ?? 1, hour = c.hour ?? 0, weekday = c.weekday ?? 1
        var local = Calendar.current
        local.timeZone = timeZone

        put("%mon2", calendar.monthSymbols[month - 1])
        put("%mon", local.monthSymbols[month - 1])
        put("%yy", Self.pad(String(year % 100), 2))
        put("%y", Self.pad(String(year), 4))
        put("%mo", Self.pad(String(month), 2))
        put("%d", Self.pad(String(c.day ?? 1), 2))
        let hourText = s.contains("%pm") ? Self.pad(String(hour % 12 == 0 ? 12 : hour % 12), 2) : Self.pad(String(hour), 2)
        put("%h", hourText)
        put("%mi", Self.pad(String(c.minute ?? 0), 2))
        put("%ms", Self.pad(String((c.nanosecond ?? 0) / 1_000_000), 3))
        put("%s", Self.pad(String(c.second ?? 0), 2))
        put("%wy", String(c.weekOfYear ?? 1))
        put("%w2", calendar.weekdaySymbols[weekday - 1])
        put("%w", local.weekdaySymbols[weekday - 1])
        put("%pm", hour >= 12 ? "PM" : "AM")
        put("%unix", String(Int(date.timeIntervalSince1970)))

        if ["%ib", "%iB", "%ia", "%iA", "%ix", "%iX"].contains(where: s.contains) || s.range(of: "%i(?![a-zA-Z])", options: .regularExpression) != nil
            || s.contains("%iAa") || s.contains("%iaA") {
            autoIncrement += 1
            let n = autoIncrement
            func width(_ a: [String], _ index: Int = 0) -> Int { a.count > index ? Int(a[index]) ?? 0 : 0 }
            Self.replace(&s, "%ib", plain: false) { Self.pad(Self.base(n, width($0), Self.alphanumericInverse), width($0, 1)) }
            Self.replace(&s, "%iB", plain: false) { Self.pad(Self.base(n, width($0), Self.alphanumeric), width($0, 1)) }
            Self.replace(&s, "%iAa") { Self.pad(Self.base(n, 62, Self.alphanumeric), width($0)) }
            Self.replace(&s, "%iaA") { Self.pad(Self.base(n, 62, Self.alphanumericInverse), width($0)) }
            Self.replace(&s, "%ia") { Self.pad(Self.base(n, 36, Self.alphanumeric), width($0)).lowercased() }
            Self.replace(&s, "%iA") { Self.pad(Self.base(n, 36, Self.alphanumeric), width($0)).uppercased() }
            Self.replace(&s, "%ix") { Self.pad(String(n, radix: 16), width($0)) }
            Self.replace(&s, "%iX") { Self.pad(String(n, radix: 16, uppercase: true), width($0)) }
            Self.replace(&s, "%i") { Self.pad(String(n), width($0)) }
        }

        put("%un", NSUserName())
        put("%uln", NSUserName())
        put("%cn", ProcessInfo.processInfo.hostName)
        if kind == .text { put("%n", "\n") }

        let readsFiles = allowFileRead
        Self.replace(&s, "%rf", plain: false) { arguments in
            guard readsFiles, let path = arguments.first, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
            return text.split(whereSeparator: \.isNewline).randomElement().map(String.init) ?? ""
        }

        for (token, alphabet) in [("%rna", Self.base56), ("%rn", Self.digits), ("%ra", Self.alphanumeric),
                                  ("%rx", Self.digits + "abcdef"), ("%rX", Self.digits + "ABCDEF")] {
            Self.replace(&s, token) { Self.random(alphabet, $0.first.flatMap { Int($0) } ?? 1) }
        }
        while let range = s.range(of: "%guid") { s.replaceSubrange(range, with: UUID().uuidString.lowercased()) }
        while let range = s.range(of: "%GUID") { s.replaceSubrange(range, with: UUID().uuidString) }

        switch kind {
        case .fileName: s = Self.sanitizeFileName(s)
        case .filePath: s = Self.sanitizePath(s)
        case .url: s = s.replacingOccurrences(of: " ", with: "%20")
        case .text: break
        }
        if maxNameLength > 0 { s = String(s.prefix(maxNameLength)) }
        return s
    }

    private func sanitizeInput(_ input: String) -> String {
        let result = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "_")
        return kind == .fileName || kind == .filePath ? Self.sanitizeFileName(result) : result
    }

    /// Removes characters that cannot be part of a file name.
    public static func sanitizeFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var cleaned = String(String.UnicodeScalarView(name.unicodeScalars.filter { !invalid.contains($0) }))
            .trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        return cleaned
    }

    /// Cleans each part of a relative folder path; "." and ".." parts are dropped.
    public static func sanitizePath(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
            .map { sanitizeFileName(String($0)) }.filter { !$0.isEmpty }.joined(separator: "/")
    }
}
