import Foundation

/// Parser for Webex's `callControl_audio` AXButton title (action-naming:
/// `Unmute` ⇔ currently muted). Exact-match only — the participants
/// panel's `Mute all`/`Unmute all` must never parse.
public enum WebexSignals {
    /// Button title → muted. `Unmute` means muted, `Mute` means live.
    public static func audioButtonTitleMuted(_ title: String?) -> Bool? {
        guard let title else { return nil }
        switch title.trimmingCharacters(in: .whitespaces).lowercased() {
        case "unmute": return true
        case "mute": return false
        default: return nil
        }
    }

    /// Fuse every `callControl_audio` title found across meeting windows
    /// (stage + floating coexist during multitasking). nil when none parse
    /// or any two disagree.
    public static func fusedMuted(titles: [String?]) -> Bool? {
        var found: Bool?
        for title in titles {
            guard let value = audioButtonTitleMuted(title) else { continue }
            if let found, found != value { return nil }
            found = value
        }
        return found
    }
}
