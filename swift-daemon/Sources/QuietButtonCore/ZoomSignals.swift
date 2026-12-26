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
/// - Audio-button AXDescription names the ACTION, not current state
///   (live evidence superseding the earlier daemon-log reading: probe-e1
///   cell A, 2026-12-26T00:02:19Z manual Zoom toggles —
///   tab=unmuted -> desc "Mute my audio", AXHelp "Noise removal is on.
///   Mute my audio (⇧⌘A)"; tab=muted -> desc "Unmute my audio", AXHelp
///   "Press (⇧⌘A) to unmute…". Tab flips ~1.0 s before button desc catches
///   up in both directions — real lag, secondary.).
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

    /// Audio-button description -> muted? Action naming (live evidence
    /// 2026-12-26T00:02:19Z, probe-e1 cell A manual toggles + AXHelp):
    /// "Mute my audio" shown while UNMUTED (it offers muting),
    /// "Unmute my audio" shown while MUTED (it offers unmuting).
    public static func buttonMuted(_ desc: String?) -> Bool? {
        switch desc {
        case "Mute my audio": return false
        case "Unmute my audio": return true
        default: return nil
        }
    }

    /// Post-toggle state a press would produce, per the button's OWN
    /// reading: pressing flips whatever state the button currently names.
    /// Used to cross-check the commanded direction at press time.
    public static func expectedMutedAfterPress(buttonDesc: String?) -> Bool? {
        buttonMuted(buttonDesc).map { !$0 }
    }

    /// The press gate. AXPress may proceed only when ALL THREE agree:
    /// tab-group measurement == button measurement == !wantMuted.
    /// Any disagreement or unreadable signal refuses (fail-closed).
    public static func pressAllowed(tabMuted: Bool?, buttonMuted: Bool?, wantMuted: Bool) -> Bool {
        guard let tabMuted, let buttonMuted else { return false }
        return tabMuted == buttonMuted && buttonMuted != wantMuted
    }
}
