import Foundation

/// Pure parsing of Zoom's two AX text signals, kept in core so the
/// semantics are pinned by unit tests rather than comments (security
/// review 2026-12-25: a fail-closed guard was flipped on an unverified
/// observation). Live evidence base:
/// - Tab-group AXDescription: "<display name>, Computer audio muted|unmuted"
///   (Zoom 7.3.0 (93366), A/B probe /tmp/zoom-ab-diff.out: flipped 10/10
///   user toggles; AXObserver delivered 0 notifications, so we poll).
/// - Mini-player window (same tab-group element): "<name>, Computer audio
///   muted|unmuted, Video on|off" — the audio phrase is the SECOND-TO-LAST
///   segment and an extra video-state segment follows it (Observed
///   2026-12-26, `capture/mini-player-2026-12-25/minisuffix-mini.jsonl`:
///   audio segment + following segment "Video off"). The parser therefore
///   accepts the phrase as any exactly-matching comma segment (see
///   `tabGroupMuted`), not only as the final tail.
public enum ZoomSignals {
    /// Tab-group description -> muted? nil = unparsable (treated as
    /// outside-meeting by the caller; never logged verbatim — it embeds
    /// the user's display name).
    ///
    /// Exact-segment parse (security review 2026-12-25, extended for the
    /// mini player 2026-12-26): a comma segment whose trimmed, lowercased
    /// text EXACTLY equals "computer audio muted|unmuted" is the audio
    /// signal — final segment in the full meeting window, second-to-last
    /// in the mini player ("…, Computer audio muted, Video off"). The
    /// display name is attacker-influenceable (any meeting participant
    /// can set theirs); an unanchored substring match let a crafted name
    /// containing "computer audio unmuted" invert the measurement. So:
    /// only exact whole-segment matches count, and if segments disagree
    /// (crafted name containing the opposite phrase) or none matches, the
    /// result is nil (fail-closed -> outside-meeting), never invented.
    /// Repeated identical phrases (same value) agree and still parse.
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
            if let found, found != value { return nil } // conflicting segments: refuse
            found = value
        }
        return found
    }
}
