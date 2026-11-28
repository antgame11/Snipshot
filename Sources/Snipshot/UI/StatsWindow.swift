// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's Stats window: totals, a calendar of activity, time of day and the top lists.

import AppKit
import SnipshotCore

private final class StatsView: FlippedView {
    var stats = HistoryStats()
    var calendar = Calendar.current

    func height(for width: CGFloat) -> CGFloat { width < 700 ? 1260 : 900 }

    private func card(_ rect: NSRect, _ title: String = "") {
        let theme = Theme.current
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        theme.panel.setFill()
        path.fill()
        theme.border.setStroke()
        path.stroke()
        if !title.isEmpty {
            Text.draw(title, in: NSRect(x: rect.minX + 14, y: rect.minY + 8, width: rect.width - 28, height: 22), font: Theme.font(14, .semibold))
        }
    }

    private func figure(_ rect: NSRect, _ label: String, _ value: String, _ detail: String = "") {
        card(rect)
        let theme = Theme.current
        Text.draw(label, in: NSRect(x: rect.minX + 14, y: rect.minY + 8, width: rect.width - 28, height: 18), font: Theme.font(12))
        Text.draw(value, in: NSRect(x: rect.minX + 14, y: rect.minY + 28, width: rect.width - 28, height: 30),
                  font: Theme.font(24, .semibold), color: theme.accentText)
        Text.draw(detail, in: NSRect(x: rect.minX + 14, y: rect.minY + 58, width: rect.width - 28, height: 18),
                  font: Theme.font(11), color: theme.text.withAlphaComponent(0.7))
    }

    private func date(_ day: Date?) -> String {
        guard let day else { return "" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter.string(from: day)
    }

    private func bars(_ rect: NSRect, values: [Int], labels: [String]) {
        let theme = Theme.current
        let largest = max(values.max() ?? 0, 1)
        let slot = rect.width / CGFloat(values.count)
        for (index, value) in values.enumerated() {
            let height = (rect.height - 20) * CGFloat(value) / CGFloat(largest)
            let bar = NSRect(x: rect.minX + CGFloat(index) * slot + 2, y: rect.maxY - 20 - height, width: max(2, slot - 4), height: height)
            theme.accent.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
            if !labels[index].isEmpty {
                Text.draw(labels[index], in: NSRect(x: bar.midX - 24, y: rect.maxY - 16, width: 48, height: 16),
                          font: Theme.font(10), alignment: .center)
            }
        }
    }

    private func ranking(_ rect: NSRect, _ title: String, _ entries: [HistoryStats.Entry]) {
        card(rect, title)
        let theme = Theme.current
        if entries.isEmpty {
            Text.draw("No data yet", in: NSRect(x: rect.minX + 14, y: rect.minY + 40, width: rect.width - 28, height: 20),
                      color: theme.text.withAlphaComponent(0.6))
        }
        let largest = max(entries.map(\.count).max() ?? 0, 1)
        var y = rect.minY + 38
        for entry in entries.prefix(7) {
            Text.draw(entry.name.isEmpty ? "Other" : entry.name, in: NSRect(x: rect.minX + 14, y: y, width: rect.width - 90, height: 18))
            Text.draw("\(entry.count)", in: NSRect(x: rect.maxX - 74, y: y, width: 60, height: 18), alignment: .right)
            let track = NSRect(x: rect.minX + 14, y: y + 20, width: rect.width - 28, height: 4)
            theme.separator.setFill()
            track.fill()
            theme.accent.setFill()
            NSRect(x: track.minX, y: track.minY, width: track.width * CGFloat(entry.count) / CGFloat(largest), height: 4).fill()
            y += 32
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = Theme.current
        theme.background.setFill()
        bounds.fill()
        let width = bounds.width - 32
        let columns = bounds.width < 700 ? 2 : 4
        let cellWidth = (width - CGFloat(columns - 1) * 12) / CGFloat(columns)
        let today = stats.todayTally
        let change = stats.past7Days - stats.previous7Days
        let figures: [(String, String, String)] = [
            ("Total", "\(stats.total.total)", stats.firstDay.map { "Since \(date($0))" } ?? ""),
            ("Images", "\(stats.total.images)", ""), ("Recordings", "\(stats.total.recordings)", ""),
            ("Other files", "\(stats.total.others)", ""),
            ("Today", "\(today.total)", "\(today.images) images, \(today.others) other"),
            ("Past 7 days", "\(stats.past7Days)", change == 0 ? "Same as the 7 days before" : "\(change > 0 ? "+" : "")\(change) from the 7 days before"),
            ("Streak", "\(stats.streak) days", stats.longestStreak > 0 ? "Longest \(stats.longestStreak), to \(date(stats.longestStreakEnd))" : ""),
            ("Busiest day", "\(stats.busiestDayCount)", date(stats.busiestDay))
        ]
        var y: CGFloat = 16
        for (index, item) in figures.enumerated() {
            figure(NSRect(x: 16 + CGFloat(index % columns) * (cellWidth + 12), y: y + CGFloat(index / columns) * 92,
                          width: cellWidth, height: 80), item.0, item.1, item.2)
        }
        y += CGFloat((figures.count + columns - 1) / columns) * 92

        // A year of days, a column per week.
        let heat = NSRect(x: 16, y: y, width: width, height: 180)
        card(heat, "Every day")
        let weeks = max(1, min(53, Int((heat.width - 28) / 15)))
        let todayStart = stats.today
        let weekday = calendar.component(.weekday, from: todayStart)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let largest = max(stats.daily.values.map(\.total).max() ?? 0, 1)
        for week in 0..<weeks {
            for day in 0..<7 {
                let back = (weeks - 1 - week) * 7 + offset - day
                guard back >= 0, let date = calendar.date(byAdding: .day, value: -back, to: todayStart) else { continue }
                let count = stats.daily[date]?.total ?? 0
                let strength = count == 0 ? 0 : 0.3 + 0.7 * CGFloat(count) / CGFloat(largest)
                (count == 0 ? theme.control.blended(withFraction: 0.08, of: theme.text) ?? theme.control
                    : theme.accent.withAlphaComponent(strength)).setFill()
                NSBezierPath(roundedRect: NSRect(x: heat.minX + 14 + CGFloat(week) * 15, y: heat.minY + 38 + CGFloat(day) * 17,
                                                 width: 12, height: 13), xRadius: 2, yRadius: 2).fill()
            }
        }
        y += 192

        let half = columns == 4 ? (width - 12) / 2 : width
        let hours = NSRect(x: 16, y: y, width: half, height: 170)
        card(hours, "Time of day")
        bars(NSRect(x: hours.minX + 10, y: hours.minY + 36, width: hours.width - 20, height: 126),
             values: stats.hours.map(\.total), labels: (0..<24).map { $0 % 4 == 0 ? "\($0):00" : "" })
        let week = NSRect(x: columns == 4 ? hours.maxX + 12 : 16, y: columns == 4 ? y : y + 182, width: half, height: 170)
        card(week, "Day of the week")
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 }
        bars(NSRect(x: week.minX + 10, y: week.minY + 36, width: week.width - 20, height: 126),
             values: order.map { stats.weekdays[$0].total }, labels: order.map { calendar.shortWeekdaySymbols[$0] })
        y = week.maxY + 12

        let third = columns == 4 ? (width - 24) / 3 : width
        let lists = [("Top apps captured", stats.apps), ("Destinations", stats.destinations), ("File types", stats.fileTypes)]
        for (index, list) in lists.enumerated() {
            ranking(NSRect(x: columns == 4 ? 16 + CGFloat(index) * (third + 12) : 16,
                           y: columns == 4 ? y : y + CGFloat(index) * 272, width: third, height: 262), list.0, list.1)
        }
    }
}

@MainActor
final class StatsWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private unowned let app: AppDelegate
    private let scroll = NSScrollView()
    private let view = StatsView()

    init(app: AppDelegate) {
        self.app = app
        let screen = NSScreen.main?.visibleFrame.height ?? 900
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: min(900, screen - 40)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Snipshot - Stats"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 560, height: 400)
        window.center()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = view
        window.contentView = scroll
    }

    func reload() {
        window.appearance = NSAppearance(named: Theme.current.isDark ? .darkAqua : .aqua)
        window.backgroundColor = Theme.current.background
        view.stats = HistoryStats.calculate(app.history.items)
        layoutContent()
    }

    private func layoutContent() {
        let width = scroll.contentSize.width
        view.setFrameSize(NSSize(width: width, height: max(view.height(for: width), scroll.contentSize.height)))
        view.needsDisplay = true
    }

    func show() {
        reload()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResize(_ notification: Notification) { layoutContent() }

    func prepareSnapshot(size: NSSize) -> NSView {
        window.setContentSize(size)
        scroll.frame = NSRect(origin: .zero, size: size)
        reload()
        view.setFrameSize(NSSize(width: size.width, height: view.height(for: size.width)))
        view.needsDisplay = true
        return view
    }
}
