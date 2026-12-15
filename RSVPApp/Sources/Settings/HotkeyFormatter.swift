import AppKit
import Carbon

/// Result of one key press seen by the shortcut recorder.
enum HotkeyCaptureOutcome: Equatable, Sendable {
    case record(keyCode: UInt32, carbonModifiers: UInt32)
    /// A bare Escape ends recording without changing the shortcut.
    case cancel
    /// A key without any modifier would fight with typing, so it is refused.
    case needsModifier
}

/// Human-readable Carbon shortcuts, for example `⌃⌥R` or `⌘⇧Space`.
enum HotkeyFormatter {
    static let escapeKeyCode: UInt32 = 53

    /// Modifier symbols in the macOS menu order: ⌃ ⌥ ⇧ ⌘.
    static func modifierSymbols(carbonModifiers: UInt32) -> String {
        var text = ""
        if carbonModifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text
    }

    /// The key name for a physical key code. Unknown codes show as `#code`, as the menu does.
    static func keyName(keyCode: UInt32) -> String {
        if let name = keyNames[keyCode] {
            return name
        }
        return "#\(keyCode)"
    }

    static func text(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        modifierSymbols(carbonModifiers: carbonModifiers) + keyName(keyCode: keyCode)
    }

    /// Decides what a key press means while recording. Pure, so tests can drive it directly.
    static func evaluate(keyCode: UInt32, carbonModifiers: UInt32) -> HotkeyCaptureOutcome {
        if keyCode == escapeKeyCode && carbonModifiers == 0 {
            return .cancel
        }
        guard carbonModifiers != 0 else {
            return .needsModifier
        }
        return .record(keyCode: keyCode, carbonModifiers: carbonModifiers)
    }

    /// Converts AppKit modifier flags into the Carbon bit mask that `RegisterEventHotKey` expects.
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        return modifiers
    }

    /// Physical (ANSI-position) key codes. Layout-independent, the same as the Reader's keys.
    private static let keyNames: [UInt32: String] = {
        let names: [UInt32: String] = [
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J",
            40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T",
            32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
            18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
            27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'", 42: "\\", 43: ",", 47: ".", 44: "/", 50: "`",
            49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        return names
    }()
}
