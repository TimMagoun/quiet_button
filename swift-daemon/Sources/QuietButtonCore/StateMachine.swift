import Foundation

/// What the state machine asks its owners to do. Pure values — the app
/// layer executes them and feeds measured results back.
public enum Effect: Equatable, Sendable {
    case render(DeviceRenderState)
    case commandMute(live: Bool)
    case log(kind: String, detail: String)
}

/// Single owner of (context, muted); all inputs serialized through one actor.
public actor MuteStateMachine {
    public private(set) var config: DaemonConfig
    public private(set) var context: PadContext = .outsideMeeting
    public private(set) var muted: Bool = true

    /// Last commanded toggle did not land (measured != intended) and
    /// nothing has reconciled it since. Device rendering shows measured
    /// state regardless; this drives the UI warning only.
    public private(set) var diverged: Bool = false

    /// True while a multi-app conflict blocks pad commands.
    public private(set) var conferenceConflict: Bool = false

    /// Meeting window present but mute state unreadable. Blocks pad
    /// commands (a fresh parse is required) without adopting outside.
    public private(set) var unverified: Bool = false

    private struct PendingCommand {
        var targetMuted: Bool
        var isQuit: Bool
    }

    /// Command issued, measured confirmation outstanding. Pad edges never
    /// issue a second command in this state; they queue an intent instead.
    private var pending: PendingCommand?
    /// Latest tap intent queued while a command was unconfirmed. Replayed
    /// on resolution iff it still differs from the measured state.
    private var pendingLiveIntent: Bool?

    private var pttActive = false

    public init(config: DaemonConfig = .defaults, context: PadContext = .outsideMeeting, muted: Bool = true) {
        self.config = config
        self.context = context
        self.muted = muted
    }

    /// Consistent UI snapshot in one actor hop.
    public func displaySnapshot(connected: Bool) -> DisplaySnapshot {
        DisplaySnapshot(
            connected: connected,
            context: context,
            muted: muted,
            diverged: diverged,
            conferenceConflict: conferenceConflict,
            unverified: unverified
        )
    }

    private func renderState(context: PadContext? = nil, muted: Bool? = nil, diverged: Bool? = nil) -> DeviceRenderState {
        DeviceRenderState(
            context: context ?? self.context,
            muted: muted ?? self.muted,
            diverged: diverged ?? self.diverged
        )
    }

    // MARK: - Startup / context changes

    public func startupAdopted(context: PadContext, muted: Bool) -> [Effect] {
        self.context = context
        self.muted = muted
        pending = nil
        pendingLiveIntent = nil
        pttActive = false
        diverged = false
        unverified = false
        return [.render(renderState())]
    }

    /// Set/clear the multi-app conflict. While set, pad edges queue no
    /// intent and issue no command; a pending command still resolves by
    /// measurement so its gate never wedges.
    public func conferenceConflictChanged(_ conflict: Bool, inMeetingAppIDs: [String]) -> [Effect] {
        guard conflict != conferenceConflict else { return [] }
        conferenceConflict = conflict
        if conflict {
            pendingLiveIntent = nil
            pttActive = false
            return [.log(
                kind: "conference-conflict",
                detail: "multiple conference apps in meetings (\(inMeetingAppIDs.joined(separator: ","))); pad commands refused"
            )]
        }
        return [.log(kind: "conference-conflict-cleared", detail: "single conference app in meeting or none; pad commands resumed")]
    }

    /// Conference watcher: meeting joined/left, or mute changed on the
    /// conference side. While a command is unconfirmed, only an
    /// observation matching the pending target confirms it.
    public func meetingObserved(context: PadContext, muted: Bool) -> [Effect] {
        if let pending {
            if context == .inMeeting, muted == pending.targetMuted {
                self.pending = nil
                diverged = false
                unverified = false
                let queuedIntent = pendingLiveIntent
                pendingLiveIntent = nil
                let changed = muted != self.muted
                self.muted = muted
                var effects: [Effect] = []
                if changed {
                    effects.append(.render(renderState()))
                }
                if pending.isQuit {
                    if queuedIntent != nil {
                        effects.append(.log(kind: "pad-edge-queued-dropped-quit",
                                             detail: "queued tap intent dropped: confirmation resolved quit-safe-mute"))
                    }
                } else if !conferenceConflict {
                    effects.append(contentsOf: replayEffects(queuedIntent: queuedIntent, measuredMuted: muted))
                }
                return effects
            }
            if context == .outsideMeeting {
                self.pending = nil
                pendingLiveIntent = nil
                diverged = false
                unverified = false
                self.context = .outsideMeeting
                self.muted = muted
                return [.render(renderState())]
            }
            return [.log(kind: "meeting-observe-stale",
                         detail: "observed muted=\(muted), pending target muted=\(pending.targetMuted); holding gate")]
        }

        let changed = context != self.context || muted != self.muted
        self.context = context
        self.muted = muted
        guard changed else { return [] }
        diverged = false
        unverified = false
        return [.render(renderState())]
    }

    /// Meeting window present but its state string did not parse.
    /// Keeps last-known (context, muted); blocks pad commands until a
    /// measurable observation arrives. A pending command stays pending:
    /// only a measured read may confirm or abandon it.
    public func meetingUnverified() -> [Effect] {
        guard !unverified else { return [] }
        unverified = true
        context = .inMeeting
        pttActive = false
        return [.log(kind: "meeting-unverified",
                     detail: "meeting window present but mute state unreadable; keeping last-known muted=\(muted), pad refused")]
    }

    /// Config changed (prefs): re-render the current state.
    public func configUpdated(_ newConfig: DaemonConfig) -> [Effect] {
        config = newConfig
        pendingLiveIntent = nil
        return [.render(renderState())]
    }

    // MARK: - Pad edges

    public func padEdge(_ edge: PadEdge) -> [Effect] {
        switch edge {
        case .none:
            return []
        case .held:
            return []
        case .pressStart:
            return handlePressStart()
        case .release:
            return handleRelease()
        }
    }

    private func handlePressStart() -> [Effect] {
        guard context == .inMeeting else { return [] }
        guard !conferenceConflict else {
            return [.log(kind: "conference-conflict-blocked", detail: "pressStart refused: multiple conference apps in meetings")]
        }
        guard !unverified else {
            return [.log(kind: "meeting-unverified-blocked", detail: "pressStart refused: mute state unreadable")]
        }

        if pending != nil {
            switch config.interactionMode {
            case .toggle:
                return []
            case .pressToTalk:
                pttActive = true
                pendingLiveIntent = true
                return [.log(kind: "pad-edge-queued", detail: "pressStart queued live intent while awaiting measurement")]
            }
        }

        switch config.interactionMode {
        case .toggle:
            return []
        case .pressToTalk:
            pttActive = true
            if muted {
                pending = PendingCommand(targetMuted: false, isQuit: false)
                return [.commandMute(live: true)]
            }
            return []
        }
    }

    private func handleRelease() -> [Effect] {
        guard context == .inMeeting else {
            pttActive = false
            return []
        }
        guard !conferenceConflict else {
            pttActive = false
            return [.log(kind: "conference-conflict-blocked", detail: "release refused: multiple conference apps in meetings")]
        }
        guard !unverified else {
            pttActive = false
            return [.log(kind: "meeting-unverified-blocked", detail: "release refused: mute state unreadable")]
        }

        if let pending {
            switch config.interactionMode {
            case .toggle:
                let base = pendingLiveIntent ?? !pending.targetMuted
                let intent = !base
                pendingLiveIntent = intent
                return [.log(kind: "pad-edge-queued", detail: "release queued toggle intent live=\(intent) while awaiting measurement")]
            case .pressToTalk:
                pttActive = false
                pendingLiveIntent = false
                return [.log(kind: "pad-edge-queued", detail: "release queued muted intent while awaiting measurement")]
            }
        }

        switch config.interactionMode {
        case .toggle:
            pending = PendingCommand(targetMuted: !muted, isQuit: false)
            return [.commandMute(live: muted)]
        case .pressToTalk:
            pttActive = false
            if !muted {
                pending = PendingCommand(targetMuted: true, isQuit: false)
                return [.commandMute(live: false)]
            }
            return []
        }
    }

    private func replayEffects(queuedIntent: Bool?, measuredMuted: Bool) -> [Effect] {
        guard let live = queuedIntent else { return [] }
        let wantMuted = !live
        guard measuredMuted != wantMuted else {
            return [.log(kind: "pad-edge-queued-satisfied",
                         detail: "queued intent live=\(live) already satisfied by measured muted=\(measuredMuted)")]
        }
        pending = PendingCommand(targetMuted: wantMuted, isQuit: false)
        return [
            .log(kind: "pad-edge-queued-replay", detail: "replaying queued intent live=\(live) against measured muted=\(measuredMuted)"),
            .commandMute(live: live),
        ]
    }

    // MARK: - Command reconciliation

    /// Measured result of a commanded toggle. Adopts the measured value;
    /// divergence from intent is logged and flagged, never assumed away.
    public func commandResolved(measuredMuted: Bool, intendedLive: Bool) -> [Effect] {
        pending = nil
        unverified = false
        let queuedIntent = pendingLiveIntent
        pendingLiveIntent = nil
        let intendedMuted = !intendedLive
        var effects: [Effect] = []
        diverged = measuredMuted != intendedMuted
        if diverged {
            effects.append(.log(
                kind: "conference-toggle-diverged",
                detail: "intended muted=\(intendedMuted), measured muted=\(measuredMuted)"
            ))
        }
        muted = measuredMuted
        effects.append(.render(renderState()))
        if !conferenceConflict {
            effects.append(contentsOf: replayEffects(queuedIntent: queuedIntent, measuredMuted: measuredMuted))
        }
        return effects
    }

    // MARK: - Quit

    /// Quit plan: in a meeting and live, command mute; the caller verifies
    /// by re-read. Never unmute. Outside a meeting or verified-muted:
    /// nothing. Unverified-in-meeting is treated as potentially live:
    /// attempt the mute; `quitResolved` reports honestly either way.
    public func quitPlan() -> [Effect] {
        guard context == .inMeeting else { return [] }
        if muted, !unverified { return [] }
        pending = PendingCommand(targetMuted: true, isQuit: true)
        return [.commandMute(live: false)]
    }

    /// Measured result of the quit-time mute command.
    public func quitResolved(measuredMuted: Bool) -> [Effect] {
        pending = nil
        pendingLiveIntent = nil
        if measuredMuted {
            muted = true
            return [
                .log(kind: "quit-safe-mute", detail: "conference app verified muted on quit"),
                .render(DeviceRenderState.outside()),
            ]
        }
        muted = measuredMuted
        return [.log(
            kind: "quit-safe-mute-failed",
            detail: "conference app still live after quit mute command; NOT claiming success"
        )]
    }
}
