import Foundation

/// Exact-segment parse of Zoom's tab-group `AXDescription`
/// ("<name>, Computer audio muted|unmuted"; mini-player appends
/// ", Video on|off"). Only whole comma segments exactly equal to a known
/// phrase count; conflicting segments or no match yield nil. Filenames may
/// embed a crafted display name — never log the string verbatim.
public enum ZoomSignals {
    public static func tabGroupMuted(_ desc: String?) -> Bool? {
        guard let desc else { return nil }
        var found: Bool?
        for segment in desc.split(separator: ",", omittingEmptySubsequences: false) {
            let phrase = segment.trimmingCharacters(in: .whitespaces).lowercased()
            let value: Bool?
            switch phrase {
            case "computer audio muted": value = true
            case "computer audio unmuted": value = false
            default: value = nil
            }
            guard let value else { continue }
            if let found, found != value { return nil }
            found = value
        }
        return found
    }
}
