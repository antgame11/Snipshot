// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The items of the region capture toolbar and the rules for arranging them, ported from ShareX's
// RegionCaptureToolbar, ToolbarCustomizationItemViewModel, ToolbarCustomizationDialogViewModel and
// ToolbarHotkeyHelper.

import Foundation

/// A toolbar shortcut such as "Ctrl+Shift+R", written with ShareX's names for the keys.
public struct ToolbarShortcut: Equatable {
    public struct Modifiers: OptionSet, Equatable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let shift = Modifiers(rawValue: 2)
        public static let alt = Modifiers(rawValue: 4)
        public static let meta = Modifiers(rawValue: 8)
    }

    public var modifiers: Modifiers
    public var key: String

    public init?(_ key: String, modifiers: Modifiers = []) {
        guard let name = Self.names[key.lowercased()] else { return nil }
        self.key = name
        self.modifiers = modifiers
    }

    public init?(parsing text: String) {
        let parts = text.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let last = parts.last else { return nil }
        var modifiers: Modifiers = []
        for part in parts.dropLast() {
            switch part.uppercased() {
            case "CTRL", "CONTROL": modifiers.insert(.control)
            case "SHIFT": modifiers.insert(.shift)
            case "ALT": modifiers.insert(.alt)
            case "WIN", "META": modifiers.insert(.meta)
            default: return nil
            }
        }
        self.init(last, modifiers: modifiers)
    }

    public var text: String {
        let held: [(Modifiers, String)] = [(.control, "Ctrl"), (.shift, "Shift"), (.alt, "Alt"), (.meta, "Meta")]
        return (held.filter { modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
    }

    /// Key names by their lower case spelling.
    private static let names: [String: String] = {
        var all = (65...90).map { String(UnicodeScalar($0)!) }
        all += (0...9).flatMap { ["D\($0)", "NumPad\($0)"] }
        all += (1...24).map { "F\($0)" }
        all += ["Tab", "Space", "Return", "Back", "Delete", "Insert", "Home", "End", "PageUp", "PageDown", "Left", "Up", "Right",
                "Down", "Escape", "OemPlus", "OemMinus", "OemComma", "OemPeriod", "OemSemicolon", "OemQuestion", "OemTilde",
                "OemOpenBrackets", "OemPipe", "OemCloseBrackets", "OemQuotes", "Multiply", "Add", "Subtract", "Decimal", "Divide"]
        var result = Dictionary(all.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        result["enter"] = "Return"
        result["backspace"] = "Back"
        result["esc"] = "Escape"
        return result
    }()
}

/// A toolbar item as it is saved.
public struct ToolbarItemOptions: Codable, Equatable {
    public var id = ""
    public var beginGroup = false
    public var spacerWidth = 0
    public var hideSpacerLine = false
    public var isVisible = true
    public var hotkey = ""
    public var secondaryHotkey = ""
    public init() {}
}

/// A button of the region capture toolbar.
public struct ToolbarItem: Equatable {
    public enum Kind: Equatable {
        case region(RegionShape)
        case tool(AnnotationTool)
    }

    public static let maximumSpacerWidth = 96

    public let kind: Kind
    public var isVisible: Bool
    /// A spacer stands before this item.
    public var beginGroup: Bool
    public var spacerWidth: Int
    public var showSpacerLine = true
    public var hotkey: String
    public var secondaryHotkey: String

    public var id: String {
        switch kind {
        case .region(let shape): return "Region" + shape.rawValue.capitalized
        case .tool(let tool): return tool.rawValue.prefix(1).uppercased() + tool.rawValue.dropFirst()
        }
    }

    public var name: String {
        switch kind {
        case .region(let shape): return shape.rawValue.capitalized + " region"
        case .tool(let tool): return tool.title
        }
    }

    /// The icon's name among ShareX's editor icons.
    public var icon: String {
        switch kind {
        case .region(.rectangle): return "region"
        case .region(let shape): return "region-" + shape.rawValue
        case .tool(let tool): return tool.icon
        }
    }

    /// The shortcuts that are set, without repeats.
    public var hotkeys: [String] {
        var result: [String] = []
        for text in [hotkey, secondaryHotkey].map({ $0.trimmingCharacters(in: .whitespaces) })
        where !text.isEmpty && !result.contains(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) {
            result.append(text)
        }
        return result
    }

    public var tooltip: String { hotkeys.isEmpty ? name : "\(name) (\(hotkeys.joined(separator: ", ")))" }

    public func matches(_ shortcut: ToolbarShortcut) -> Bool {
        hotkeys.contains { ToolbarShortcut(parsing: $0) == shortcut }
    }

    public var options: ToolbarItemOptions {
        var result = ToolbarItemOptions()
        result.id = id
        result.beginGroup = beginGroup
        result.spacerWidth = beginGroup ? spacerWidth : 0
        result.hideSpacerLine = beginGroup && !showSpacerLine
        result.isVisible = isVisible
        result.hotkey = hotkey.trimmingCharacters(in: .whitespaces)
        result.secondaryHotkey = secondaryHotkey.trimmingCharacters(in: .whitespaces)
        return result
    }

    /// Every item as ShareX first arranges them: the region shapes, then the drawing tools.
    public static var defaults: [ToolbarItem] {
        RegionShape.allCases.map { shape in
            ToolbarItem(kind: .region(shape), isVisible: shape == .rectangle, beginGroup: false, spacerWidth: 0,
                        hotkey: shape == .rectangle ? "Tab" : "", secondaryHotkey: shape == .rectangle ? "NumPad0" : "")
        } + AnnotationTool.allCases.map { tool in
            ToolbarItem(kind: .tool(tool), isVisible: true, beginGroup: tool == .select, spacerWidth: 0, hotkey: tool.hotkey,
                        secondaryHotkey: tool.numberPadKey.map { "NumPad\($0)" } ?? "")
        }
    }

    /// The saved arrangement. Items it does not mention go after the one they follow by default.
    public static func items(_ saved: [ToolbarItemOptions]) -> [ToolbarItem] {
        let defaults = Self.defaults
        guard !saved.isEmpty else { return defaults }
        var result: [ToolbarItem] = []
        for option in saved {
            guard var item = defaults.first(where: { $0.id.caseInsensitiveCompare(option.id) == .orderedSame }),
                  !result.contains(where: { $0.id == item.id }) else { continue }
            item.isVisible = option.isVisible
            item.beginGroup = option.beginGroup
            item.spacerWidth = min(max(option.spacerWidth, 0), maximumSpacerWidth)
            item.showSpacerLine = !option.hideSpacerLine
            item.hotkey = option.hotkey
            item.secondaryHotkey = option.secondaryHotkey
            result.append(item)
        }
        for (index, item) in defaults.enumerated() where !result.contains(where: { $0.id == item.id }) {
            let previous = index > 0 ? result.firstIndex { $0.id == defaults[index - 1].id } : nil
            result.insert(item, at: previous.map { $0 + 1 } ?? 0)
        }
        return result
    }
}

/// The toolbar being arranged in the Customize Toolbar window: slots holding items and spacers.
public struct ToolbarArrangement: Equatable {
    public enum Slot: Equatable {
        case item(String)
        /// A spacer stands before the item after it, which stores its settings.
        case spacer(width: Int, showLine: Bool)

        public var isSpacer: Bool {
            if case .spacer = self { return true }
            return false
        }
    }

    public private(set) var items: [ToolbarItem]

    public init(_ items: [ToolbarItem]) { self.items = items }

    public var slots: [Slot] {
        items.filter(\.isVisible).flatMap { item -> [Slot] in
            (item.beginGroup ? [.spacer(width: item.spacerWidth, showLine: item.showSpacerLine)] : []) + [.item(item.id)]
        }
    }

    /// The items not on the toolbar, in their default order.
    public var hidden: [ToolbarItem] {
        let order = ToolbarItem.defaults.map(\.id)
        return items.filter { !$0.isVisible }.sorted { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
    }

    public func item(_ id: String) -> ToolbarItem? { items.first { $0.id == id } }

    public func slotIndex(of id: String) -> Int? { slots.firstIndex(of: .item(id)) }

    /// The item stored after the spacer in a slot.
    public func itemAfterSpacer(_ index: Int) -> ToolbarItem? {
        let slots = self.slots
        guard slots.indices.contains(index), slots[index].isSpacer, slots.indices.contains(index + 1),
              case .item(let id) = slots[index + 1] else { return nil }
        return item(id)
    }

    /// Moves or adds an item so that it comes before the slot now at `index`.
    public mutating func place(_ id: String, at index: Int) {
        var tokens = slots, target = index
        if let old = tokens.firstIndex(of: .item(id)) {
            tokens.remove(at: old)
            if old < target { target -= 1 }
        }
        tokens.insert(.item(id), at: min(max(target, 0), tokens.count))
        apply(tokens)
    }

    /// Adds a spacer, or moves the one in slot `from`. Returns the item it ends up before.
    @discardableResult
    public mutating func placeSpacer(at index: Int, from: Int? = nil, showLine: Bool = true) -> String? {
        var tokens = slots, target = index
        var spacer = Slot.spacer(width: 0, showLine: showLine)
        if let from, tokens.indices.contains(from), tokens[from].isSpacer {
            spacer = tokens.remove(at: from)
            if from < target { target -= 1 }
        }
        target = min(max(target, 0), tokens.count)
        tokens.insert(spacer, at: target)
        let next = tokens.dropFirst(target + 1).compactMap { slot -> String? in
            if case .item(let id) = slot { return id }
            return nil
        }.first
        apply(tokens)
        return next
    }

    public mutating func setSpacerWidth(at index: Int, to width: Int) {
        guard let id = itemAfterSpacer(index)?.id else { return }
        setSpacerWidth(before: id, to: width)
    }

    public mutating func setSpacerWidth(before id: String, to width: Int) {
        change(id) { $0.spacerWidth = min(max(width, 0), ToolbarItem.maximumSpacerWidth) }
    }

    public mutating func remove(at index: Int) {
        var tokens = slots
        guard tokens.indices.contains(index) else { return }
        tokens.remove(at: index)
        apply(tokens)
    }

    public mutating func moveLeft(_ id: String) {
        if let index = slotIndex(of: id), index > 0 { place(id, at: index - 1) }
    }

    public mutating func moveRight(_ id: String) {
        if let index = slotIndex(of: id), index < slots.count - 1 { place(id, at: index + 2) }
    }

    public mutating func setHotkey(_ id: String, secondary: Bool, to text: String) {
        change(id) { if secondary { $0.secondaryHotkey = text } else { $0.hotkey = text } }
    }

    public mutating func reset() { items = ToolbarItem.defaults }

    private mutating func change(_ id: String, _ body: (inout ToolbarItem) -> Void) {
        if let i = items.firstIndex(where: { $0.id == id }) { body(&items[i]) }
    }

    private mutating func apply(_ tokens: [Slot]) {
        var order: [ToolbarItem] = []
        var begins = false, width = 0, line = true
        for token in tokens {
            switch token {
            case .spacer(let w, let shows):
                // Spacers side by side become one.
                width = begins ? max(width, w) : w
                line = begins ? line || shows : shows
                begins = true
            case .item(let id):
                guard var item = item(id) else { continue }
                item.isVisible = true
                item.beginGroup = begins
                item.spacerWidth = begins ? width : 0
                item.showSpacerLine = !begins || line
                begins = false
                order.append(item)
            }
        }
        let shown = Set(order.map(\.id))
        let defaults = ToolbarItem.defaults.map(\.id)
        order += items.filter { !shown.contains($0.id) }
            .sorted { (defaults.firstIndex(of: $0.id) ?? 0) < (defaults.firstIndex(of: $1.id) ?? 0) }
            .map { item in
                var item = item
                item.isVisible = false
                item.beginGroup = false
                item.spacerWidth = 0
                item.showSpacerLine = true
                return item
            }
        items = order
    }

    /// Why the shortcuts cannot be saved, if they cannot.
    public var problem: String? {
        var used: [String: ToolbarItem] = [:]
        for item in items {
            for text in item.hotkeys {
                guard let shortcut = ToolbarShortcut(parsing: text) else {
                    return "Invalid hotkey for \(item.name). Use formats like R, Ctrl+R, or Ctrl+Shift+R."
                }
                if let other = used[shortcut.text], other.id != item.id {
                    return "\(item.name) and \(other.name) use the same hotkey (\(shortcut.text))."
                }
                used[shortcut.text] = item
            }
        }
        return nil
    }

    /// What is saved, with the shortcuts spelled the usual way.
    public var options: [ToolbarItemOptions] {
        items.map { item in
            var result = item.options
            result.hotkey = ToolbarShortcut(parsing: result.hotkey)?.text ?? result.hotkey
            result.secondaryHotkey = ToolbarShortcut(parsing: result.secondaryHotkey)?.text ?? result.secondaryHotkey
            return result
        }
    }
}
