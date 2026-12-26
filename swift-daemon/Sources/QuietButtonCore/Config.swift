import Foundation

/// Global pad interaction mode (handoff §3d, decision Q3).
public enum InteractionMode: String, Codable, CaseIterable, Sendable {
    /// Tap fires once on release (vendor default, spike-proven).
    case toggle
    /// Press goes live, release always ends muted.
    case pressToTalk = "press-to-talk"
}

/// Persisted configuration: exactly 3 LED presets (Q2 — outside is a single
/// preset, not split by OS state) + interaction mode + the Zoom mute
/// shortcut the pad posts. Stored as versioned JSON in Application Support
/// (Q6). CoreAudio is out of v1 scope (Q26), so there is no OS-mute
/// configuration here.
public struct DaemonConfig: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var outside: LEDPreset
    public var inMeetingMuted: LEDPreset
    public var inMeetingUnmuted: LEDPreset
    public var interactionMode: InteractionMode
    public var launchAtLogin: Bool
    /// Shortcut posted to Zoom to toggle mute (default ⌘⇧A, Zoom's factory
    /// binding). User-adjustable for people who rebind Zoom's shortcut.
    public var zoomMuteShortcut: KeyShortcut

    public init(
        schemaVersion: Int = DaemonConfig.currentSchemaVersion,
        outside: LEDPreset = LEDPreset(color: .off, effect: .bright),
        inMeetingMuted: LEDPreset = LEDPreset(color: .red, effect: .bright),
        inMeetingUnmuted: LEDPreset = LEDPreset(color: .green, effect: .bright),
        interactionMode: InteractionMode = .toggle,
        launchAtLogin: Bool = false,
        zoomMuteShortcut: KeyShortcut = .zoomMuteDefault
    ) {
        self.schemaVersion = schemaVersion
        self.outside = outside
        self.inMeetingMuted = inMeetingMuted
        self.inMeetingUnmuted = inMeetingUnmuted
        self.interactionMode = interactionMode
        self.launchAtLogin = launchAtLogin
        self.zoomMuteShortcut = zoomMuteShortcut
    }

    // Tolerant decode: configs written before `zoomMuteShortcut` existed
    // (every field except the new one) must keep their presets. A missing
    // or invalid (modifier-less) value falls back to Zoom's factory ⌘⇧A
    // instead of failing the whole config load. Synthesized encoding stays
    // used for writes, so the field persists once present.
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, outside, inMeetingMuted, inMeetingUnmuted
        case interactionMode, launchAtLogin, zoomMuteShortcut
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        outside = try c.decode(LEDPreset.self, forKey: .outside)
        inMeetingMuted = try c.decode(LEDPreset.self, forKey: .inMeetingMuted)
        inMeetingUnmuted = try c.decode(LEDPreset.self, forKey: .inMeetingUnmuted)
        interactionMode = try c.decode(InteractionMode.self, forKey: .interactionMode)
        launchAtLogin = try c.decode(Bool.self, forKey: .launchAtLogin)
        let recorded = try c.decodeIfPresent(KeyShortcut.self, forKey: .zoomMuteShortcut)
        if let recorded, recorded.isValid {
            zoomMuteShortcut = recorded
        } else {
            zoomMuteShortcut = .zoomMuteDefault
        }
    }

    /// Defaults per Q2/Q4/Q27: outside off, muted red/bright, unmuted green/bright,
    /// toggle mode, launch-at-login off.
    public static let defaults = DaemonConfig()

    public func preset(for context: PadContext, muted: Bool) -> LEDPreset {
        switch context {
        case .outsideMeeting:
            return outside
        case .inMeeting:
            return muted ? inMeetingMuted : inMeetingUnmuted
        }
    }
}

/// Where a pad tap lands. Outside a meeting the pad is a complete no-op
/// (Q15/Q17) — there is intentionally no OS-mic context (Q26).
public enum PadContext: Equatable, Sendable {
    case outsideMeeting
    case inMeeting
}
