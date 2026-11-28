// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import SnipshotCore

extension ToolbarShortcut {
    /// Keys known by their position, with ShareX's names for them.
    private static let keyCodes: [UInt16: String] = [
        48: "Tab", 49: "Space", 36: "Return", 76: "Return", 51: "Back", 117: "Delete", 114: "Insert", 115: "Home", 119: "End",
        116: "PageUp", 121: "PageDown", 123: "Left", 124: "Right", 125: "Down", 126: "Up", 53: "Escape",
        82: "NumPad0", 83: "NumPad1", 84: "NumPad2", 85: "NumPad3", 86: "NumPad4", 87: "NumPad5", 88: "NumPad6", 89: "NumPad7",
        91: "NumPad8", 92: "NumPad9", 65: "Decimal", 67: "Multiply", 69: "Add", 75: "Divide", 78: "Subtract",
        29: "D0", 18: "D1", 19: "D2", 20: "D3", 21: "D4", 23: "D5", 22: "D6", 26: "D7", 28: "D8", 25: "D9",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11",
        111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        24: "OemPlus", 27: "OemMinus", 43: "OemComma", 47: "OemPeriod", 41: "OemSemicolon", 44: "OemQuestion", 50: "OemTilde",
        33: "OemOpenBrackets", 42: "OemPipe", 30: "OemCloseBrackets", 39: "OemQuotes"
    ]

    /// The shortcut a key press spells: Control is Ctrl, Option is Alt and Command is Meta.
    init?(event: NSEvent) {
        var modifiers: Modifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.alt) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.meta) }
        guard let name = Self.keyCodes[event.keyCode] ?? event.charactersIgnoringModifiers else { return nil }
        self.init(name, modifiers: modifiers)
    }
}
