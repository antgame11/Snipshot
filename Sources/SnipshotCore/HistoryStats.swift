// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Ported from ShareX.HistoryLib/Models/HistoryStats.cs.

import Foundation

public struct StatsTally: Equatable {
    public var images = 0
    public var recordings = 0
    public var others = 0
    public var total: Int { images + recordings + others }
    public init() {}

    mutating func add(_ kind: HistoryStats.Kind) {
        switch kind {
        case .image: images += 1
        case .recording: recordings += 1
        case .other: others += 1
        }
    }
}

public struct HistoryStats {
    public enum Kind { case image, recording, other }
    public struct Entry: Equatable {
        /// Empty for the entry that gathers the rest.
        public var name: String
        public var count: Int
    }

    public var today = Date()
    public var total = StatsTally()
    /// Keyed by the start of each day.
    public var daily: [Date: StatsTally] = [:]
    public var hours = [StatsTally](repeating: StatsTally(), count: 24)
    /// Sunday first.
    public var weekdays = [StatsTally](repeating: StatsTally(), count: 7)
    public var firstDay: Date?
    public var apps: [Entry] = []
    public var destinations: [Entry] = []
    public var fileTypes: [Entry] = []
    public var past7Days = 0
    public var previous7Days = 0
    /// Days in a row with an item, up to today, or yesterday while today has none yet.
    public var streak = 0
    public var longestStreak = 0
    public var longestStreakEnd: Date?
    public var busiestDay: Date?
    public var busiestDayCount = 0

    private static let topEntries = 6

    public init() {}

    public var todayTally: StatsTally { daily[today] ?? StatsTally() }

    public static func kind(of item: HistoryItem) -> Kind {
        let name = item.name.isEmpty ? item.filePath ?? "" : item.name
        let ext = (name as NSString).pathExtension.lowercased()
        // GIF screen recordings are saved as images, but they are recordings.
        if ["mp4", "webm", "mov", "mkv", "avi", "m4v", "wmv", "flv", "gif"].contains(ext) { return .recording }
        if item.type == .image || HistoryStore.imageExtensions.contains(ext) { return .image }
        return .other
    }

    public static func calculate(_ items: [HistoryItem], now: Date = Date(), calendar: Calendar = .current) -> HistoryStats {
        var stats = HistoryStats()
        stats.today = calendar.startOfDay(for: now)
        var apps: [String: Int] = [:], destinations: [String: Int] = [:], types: [String: Int] = [:]
        let weekAgo = now.addingTimeInterval(-7 * 86400), twoWeeksAgo = now.addingTimeInterval(-14 * 86400)

        func count(_ dictionary: inout [String: Int], _ name: String) {
            let name = name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { dictionary[name, default: 0] += 1 }
        }

        for item in items {
            let kind = kind(of: item)
            let day = calendar.startOfDay(for: item.date)
            let parts = calendar.dateComponents([.hour, .weekday], from: item.date)
            stats.total.add(kind)
            stats.hours[parts.hour ?? 0].add(kind)
            stats.weekdays[(parts.weekday ?? 1) - 1].add(kind)
            stats.daily[day, default: StatsTally()].add(kind)
            if item.date <= now {
                if item.date > weekAgo { stats.past7Days += 1 }
                else if item.date > twoWeeksAgo { stats.previous7Days += 1 }
            }
            count(&apps, item.processName)
            count(&destinations, item.host)
            let ext = ((item.name.isEmpty ? item.filePath ?? "" : item.name) as NSString).pathExtension
            // Skip what isn't really an extension, such as the end of a name with a dot in it.
            if !ext.isEmpty, ext.count <= 6, ext.allSatisfy({ $0.isLetter || $0.isNumber }) { count(&types, ext.uppercased()) }
        }

        func top(_ dictionary: [String: Int]) -> [Entry] {
            var entries = dictionary.map { Entry(name: $0.key, count: $0.value) }.sorted {
                $0.count != $1.count ? $0.count > $1.count : $0.name.lowercased() < $1.name.lowercased()
            }
            if entries.count > topEntries + 1 {
                let rest = entries.dropFirst(topEntries).reduce(0) { $0 + $1.count }
                entries = Array(entries.prefix(topEntries)) + [Entry(name: "", count: rest)]
            }
            return entries
        }
        stats.apps = top(apps)
        stats.destinations = top(destinations)
        stats.fileTypes = top(types)
        stats.firstDay = stats.daily.keys.min()

        func previous(_ day: Date) -> Date { calendar.date(byAdding: .day, value: -1, to: day)! }
        var day = stats.todayTally.total > 0 ? stats.today : previous(stats.today)
        while (stats.daily[day]?.total ?? 0) > 0 {
            stats.streak += 1
            day = previous(day)
        }
        var run = 0
        var last: Date?
        for day in stats.daily.keys.sorted() {
            let total = stats.daily[day]!.total
            run = last == previous(day) ? run + 1 : 1
            last = day
            if run > stats.longestStreak {
                stats.longestStreak = run
                stats.longestStreakEnd = day
            }
            if total > stats.busiestDayCount {
                stats.busiestDayCount = total
                stats.busiestDay = day
            }
        }
        return stats
    }
}
