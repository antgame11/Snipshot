// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's menus as the system's own, which macOS draws in its current style: Liquid Glass on
// macOS 26 and later.

import AppKit

struct MenuEntry {
    enum Toggle { case none, checkBox, radio }

    var title = ""
    var icon = ""
    var image: NSImage? = nil
    var shortcut = ""
    var isSeparator = false
    var isEnabled = true
    var isChecked = false
    var toggle = Toggle.none
    // Comes before the submenu closures so that a trailing closure is the action.
    var action: (() -> Void)? = nil
    var children: (() -> [MenuEntry])? = nil

    static var separator: MenuEntry { MenuEntry(isSeparator: true) }
}

/// A shortcut as the menu shows it, read from its symbols, such as ⌃⌥4 or ⇧⌫.
struct MenuKey: Equatable {
    var key: String
    var modifiers: NSEvent.ModifierFlags

    init?(_ text: String) {
        var rest = Substring(text)
        var modifiers: NSEvent.ModifierFlags = []
        let symbols: [Character: NSEvent.ModifierFlags] = ["⌃": .control, "^": .control, "⌥": .option, "⇧": .shift, "⌘": .command]
        while let first = rest.first, let flag = symbols[first] {
            modifiers.insert(flag)
            rest = rest.dropFirst()
        }
        let named: [String: Int] = ["⌫": NSBackspaceCharacter, "⌦": NSDeleteFunctionKey, "↩": NSCarriageReturnCharacter,
                                    "⇥": NSTabCharacter, "Space": 32, "←": NSLeftArrowFunctionKey, "→": NSRightArrowFunctionKey,
                                    "↑": NSUpArrowFunctionKey, "↓": NSDownArrowFunctionKey]
        let name = String(rest)
        if let code = named[name], let scalar = UnicodeScalar(code) {
            key = String(Character(scalar))
        } else if name.count == 1 {
            key = name.lowercased()
        } else if name.hasPrefix("F"), let number = Int(name.dropFirst()), (1...24).contains(number),
                  let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
            key = String(Character(scalar))
        } else {
            return nil
        }
        self.modifiers = modifiers
    }
}

/// Runs the command of a chosen item, and fills submenus as they open.
private final class MenuItemHandler: NSObject, NSMenuDelegate {
    var action: (() -> Void)?
    var children: (() -> [MenuEntry])?

    @objc func choose() {
        guard action != nil else { return }
        // Let the menu fade off the screen before the command runs, so captures do not include it.
        // The timer holds the handler, whose menu may be gone by then.
        let timer = Timer(timeInterval: 0.25, repeats: false) { _ in self.action?() }
        RunLoop.main.add(timer, forMode: .common)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let children else { return }
        NativeMenu.fill(menu, with: children())
    }
}

/// Shows menus built from entries.
final class NativeMenu {
    static let shared = NativeMenu()
    private weak var open: NSMenu?

    static func menu(_ entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu()
        fill(menu, with: entries)
        return menu
    }

    static func fill(_ menu: NSMenu, with entries: [MenuEntry]) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        for entry in entries { menu.addItem(item(entry)) }
    }

    private static func item(_ entry: MenuEntry) -> NSMenuItem {
        if entry.isSeparator { return .separator() }
        // The Mac writes an ellipsis as one character.
        let item = NSMenuItem(title: entry.title.replacingOccurrences(of: "...", with: "…"), action: nil, keyEquivalent: "")
        item.isEnabled = entry.isEnabled
        item.state = entry.isChecked && entry.toggle != .none ? .on : .off
        if let picture = entry.image?.copy() as? NSImage {
            picture.size = NSSize(width: 16, height: 16)
            item.image = picture
        } else if !entry.icon.isEmpty {
            item.image = Symbol.image(entry.icon)
        }
        if !entry.shortcut.isEmpty {
            if let key = MenuKey(entry.shortcut) {
                item.keyEquivalent = key.key
                item.keyEquivalentModifierMask = key.modifiers
            } else {
                item.badge = NSMenuItemBadge(string: entry.shortcut)
            }
        }
        // The item keeps its handler alive.
        let handler = MenuItemHandler()
        item.representedObject = handler
        if let children = entry.children {
            handler.children = children
            let submenu = NSMenu(title: entry.title)
            submenu.autoenablesItems = false
            submenu.delegate = handler
            item.submenu = submenu
        } else if let action = entry.action {
            handler.action = action
            item.target = handler
            item.action = #selector(MenuItemHandler.choose)
        }
        return item
    }

    /// Shows a menu with its top left corner at a point of the screen.
    func show(_ factory: @escaping () -> [MenuEntry], at point: NSPoint) {
        close()
        let menu = Self.menu(factory())
        open = menu
        // Showing a menu waits until it closes, so the event that asked for it is finished first.
        DispatchQueue.main.async { menu.popUp(positioning: nil, at: point, in: nil) }
    }

    func close() {
        open?.cancelTracking()
        open = nil
    }
}
