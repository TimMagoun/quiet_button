import Foundation

public enum InteractionMode: String, Codable, CaseIterable, Sendable {
    case toggle
    case pressToTalk = "press-to-talk"
}

/// Per-conference-app configuration.
public struct ConferenceConfig: Codable, Equatable, Sendable {
    public var muteShortcut: KeyShortcut
    public var enabled: Bool

    public init(muteShortcut: KeyShortcut, enabled: Bool = true) {
        self.muteShortcut = muteShortcut
        self.enabled = enabled
    }

    public static func zoomDefault() -> ConferenceConfig {
        ConferenceConfig(muteShortcut: .zoomMuteDefault)
    }
}

/// Persisted configuration: 3 MuteMe LED presets + interaction mode +
/// per-app conference shortcuts. Tolerant decode keeps older files loading.
public struct DaemonConfig: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var outside: LEDPreset
    public var inMeetingMuted: LEDPreset
    public var inMeetingUnmuted: LEDPreset
    public var interactionMode: InteractionMode
    public var launchAtLogin: Bool
    /// Mute shortcut posted to the active conference app.
    public var muteShortcut: KeyShortcut
    /// Per-app conference configuration keyed by ConferenceApp.id.
    public var conferences: [String: ConferenceConfig]

    public init(
        schemaVersion: Int = DaemonConfig.currentSchemaVersion,
        outside: LEDPreset = LEDPreset(color: .off, effect: .bright),
        inMeetingMuted: LEDPreset = LEDPreset(color: .red, effect: .bright),
        inMeetingUnmuted: LEDPreset = LEDPreset(color: .green, effect: .bright),
        interactionMode: InteractionMode = .toggle,
        launchAtLogin: Bool = false,
        muteShortcut: KeyShortcut = .zoomMuteDefault,
        conferences: [String: ConferenceConfig] = ["zoom": .zoomDefault()]
    ) {
        self.schemaVersion = schemaVersion
        self.outside = outside
        self.inMeetingMuted = inMeetingMuted
        self.inMeetingUnmuted = inMeetingUnmuted
        self.interactionMode = interactionMode
        self.launchAtLogin = launchAtLogin
        self.muteShortcut = muteShortcut
        self.conferences = conferences
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, outside, inMeetingMuted, inMeetingUnmuted
        case interactionMode, launchAtLogin, muteShortcut, zoomMuteShortcut, conferences
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        outside = try c.decode(LEDPreset.self, forKey: .outside)
        inMeetingMuted = try c.decode(LEDPreset.self, forKey: .inMeetingMuted)
        inMeetingUnmuted = try c.decode(LEDPreset.self, forKey: .inMeetingUnmuted)
        interactionMode = try c.decode(InteractionMode.self, forKey: .interactionMode)
        launchAtLogin = try c.decode(Bool.self, forKey: .launchAtLogin)
        let recorded = try c.decodeIfPresent(KeyShortcut.self, forKey: .muteShortcut)
            ?? c.decodeIfPresent(KeyShortcut.self, forKey: .zoomMuteShortcut)
        if let recorded, recorded.isValid {
            muteShortcut = recorded
        } else {
            muteShortcut = .zoomMuteDefault
        }
        var decodedConferences = try c.decodeIfPresent([String: ConferenceConfig].self, forKey: .conferences) ?? [:]
        if decodedConferences["zoom"] == nil {
            decodedConferences["zoom"] = ConferenceConfig(muteShortcut: muteShortcut)
        } else if let zoom = decodedConferences["zoom"], !zoom.muteShortcut.isValid {
            decodedConferences["zoom"] = ConferenceConfig(muteShortcut: muteShortcut, enabled: zoom.enabled)
        }
        conferences = decodedConferences
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(outside, forKey: .outside)
        try c.encode(inMeetingMuted, forKey: .inMeetingMuted)
        try c.encode(inMeetingUnmuted, forKey: .inMeetingUnmuted)
        try c.encode(interactionMode, forKey: .interactionMode)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
        try c.encode(muteShortcut, forKey: .muteShortcut)
        try c.encode(conferences, forKey: .conferences)
    }

    /// MuteMe LED preset for a semantic render state (MuteMe adapter concern).
    public func preset(for state: DeviceRenderState) -> LEDPreset {
        preset(for: state.context, muted: state.muted)
    }

    public func preset(for context: PadContext, muted: Bool) -> LEDPreset {
        switch context {
        case .outsideMeeting:
            return outside
        case .inMeeting:
            return muted ? inMeetingMuted : inMeetingUnmuted
        }
    }

    public func conferenceConfig(for appID: String) -> ConferenceConfig {
        conferences[appID] ?? ConferenceConfig(muteShortcut: muteShortcut)
    }

    public func shortcut(for appID: String) -> KeyShortcut {
        conferenceConfig(for: appID).muteShortcut
    }

    public func isConferenceEnabled(_ appID: String) -> Bool {
        conferences[appID]?.enabled ?? (appID == "zoom")
    }

    /// Record a shortcut for an app; keeps the legacy `muteShortcut` mirror
    /// in sync for the single-app build.
    public mutating func setShortcut(_ shortcut: KeyShortcut, for appID: String) {
        muteShortcut = shortcut
        var entry = conferences[appID] ?? ConferenceConfig(muteShortcut: shortcut)
        entry.muteShortcut = shortcut
        conferences[appID] = entry
    }

    public static let defaults = DaemonConfig()
}
