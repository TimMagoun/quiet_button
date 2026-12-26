import Foundation

/// A keyboard shortcut as (virtual key code + modifier flags) — the exact
/// ingredients `CGEvent(keyboardEventSource:virtualKey:keyDown:)` needs to
/// re-post it to the Zoom pid. Human-readable names for key codes live here
/// (pure, so they are unit-testable without AppKit).
public struct KeyShortcut: Codable, Equatable, Sendable {
    /// macOS virtual key code (CGEvent `virtualKey`), e.g. 0 = ANSI A.
    public var keyCode: UInt16
    public var control: Bool
    public var option: Bool
    public var shift: Bool
    public var command: Bool

    public init(
        keyCode: UInt16,
        control: Bool = false,
        option: Bool = false,
        shift: Bool = false,
        command: Bool = false
    ) {
        self.keyCode = keyCode
        self.control = control
        self.option = option
        self.shift = shift
        self.command = command
    }

    /// Zoom's factory "Mute/Unmute my audio" shortcut: Cmd+Shift+A
    /// (key code 0 = ANSI A). What the daemon posted before the shortcut
    /// became configurable, and the fallback for configs predating the field.
    public static let zoomMuteDefault = KeyShortcut(keyCode: 0, shift: true, command: true)

    /// A recordable/postable shortcut must carry at least one of ⌘/⌃/⌥:
    /// Zoom shortcuts always do, and a bare key (or ⇧ alone) would risk
    /// posting stray keystrokes into the meeting if mis-captured.
    public var isValid: Bool {
        command || control || option
    }

    /// "⌃⌥⇧⌘A" style label for the settings UI.
    public var displayName: String {
        var prefix = ""
        if control { prefix += "⌃" }
        if option { prefix += "⌥" }
        if shift { prefix += "⇧" }
        if command { prefix += "⌘" }
        return prefix + Self.keyName(keyCode)
    }

    /// Display name for a virtual key code. Covers the keys Zoom users
    /// realistically bind (letters, digits, punctuation, F-keys, arrows,
    /// whitespace/navigation); unknown codes fall back to "Key N" rather
    /// than guessing.
    public static func keyName(_ keyCode: UInt16) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "Return"
        case 37: return "L"
        case 38: return "J"
        case 39: return ";"
        case 40: return "K"
        case 41: return "'"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "Tab"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "Delete"
        case 53: return "Escape"
        case 65: return "."
        case 67: return "*"
        case 69: return "+"
        case 71: return "Clear"
        case 75: return "/"
        case 76: return "Enter"
        case 78: return "-"
        case 81: return "="
        case 82: return "0"
        case 83: return "1"
        case 84: return "2"
        case 85: return "3"
        case 86: return "4"
        case 87: return "5"
        case 88: return "6"
        case 89: return "7"
        case 91: return "8"
        case 92: return "9"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 99: return "F3"
        case 100: return "F8"
        case 101: return "F9"
        case 103: return "F11"
        case 109: return "F10"
        case 111: return "F12"
        case 118: return "F4"
        case 120: return "F2"
        case 122: return "F1"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 127: return "Help"
        default: return "Key \(keyCode)"
        }
    }
}
