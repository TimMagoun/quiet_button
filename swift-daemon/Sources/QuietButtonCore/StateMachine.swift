import Foundation

/// What the state machine asks its owners to do. Pure values — the app layer
/// executes them (LED writes, Zoom toggle) and feeds measured results back.
public enum Effect: Equatable, Sendable {
    /// Paint this preset now (the LED writer handles the pair + keepalive).
    case paint(LEDPreset)
    /// Ask Zoom to reach `live` (unmute) or `muted`, then re-read and report
    /// the measured result via `zoomObserved(muted:)`. Never blind-toggle.
    case commandZoom(live: Bool)
    /// Structured log line (kind + detail), JSONL via the logging layer.
    case log(kind: String, detail: String)
}

/// Single owner of (context, muted) — all inputs serialized through one actor
/// (handoff §5: tap path vs watcher race; spike's `guiding` flag is made
/// structural here). Encodes grilling decisions:
///  - Q15/Q17: outside-meeting taps are a complete no-op (no command, no repaint).
///  - Q3: toggle fires on release; press-to-talk goes live on press and
///    release always ends muted.
///  - §2 spike lesson: after commanding, wait for the measured re-read;
///    adopt measured state, log divergence, and only then repaint.
public actor MuteStateMachine {
    public private(set) var config: DaemonConfig
    public private(set) var context: PadContext = .outsideMeeting
    public private(set) var muted: Bool = true

    /// True when the last commanded toggle did not land (measured state !=
    /// intended state) and nothing has reconciled it since — the pad LED
    /// still shows the *measured* state, so this is purely a "commanded vs
    /// measured disagree; something is wrong" signal for the UI (amber
    /// warning icon). Cleared by any measured read that matches the last
    /// intent, by leaving the meeting, and at startup.
    public private(set) var diverged: Bool = false

    /// True between issuing a Zoom command and receiving its measured re-read.
    /// Pad edges during this window do not issue commands (that was the
    /// spike's tap-path/watcher double-toggle race); instead the latest tap
    /// intent is queued in `pendingLiveIntent` and replayed on resolution
    /// iff it still differs from the measured state. Dropping taps outright
    /// made rapid taps vanish for ~1 s (user-reported 2026-12-25).
    private var awaitingMeasurement = false
    /// Target (muted?) of the most recent command not yet confirmed by a
    /// matching measured read. A watcher observation that doesn't match it
    /// is stale/pre-convergence and must NOT clear `awaitingMeasurement`
    /// (cleared only by commandResolved/quitResolved or a matching poll).
    private var pendingTargetMuted: Bool?
    /// True when the pending command originated from quitPlan() (the
    /// safe-mute-on-quit command). Quit-originated confirmations must
    /// NEVER replay a queued tap intent: a watcher-confirmed quit mute
    /// followed by a replayed "go live" would unmute during termination
    /// (security review 2026-12-25). Set by quitPlan(), cleared wherever
    /// awaitingMeasurement/pendingTargetMuted clear.
    private var pendingIsQuit = false
    /// Desired liveness from the most recent tap that arrived while a
    /// command was unconfirmed. Only the latest intent is kept. On
    /// resolution it replays as a fresh command iff still mismatched;
    /// repeated toggle taps flip its parity, so rapid taps coalesce
    /// (tap·tap·tap during one window = one net toggle) instead of
    /// toggling back. Cleared on every resolution path; never set while
    /// not awaiting.
    private var pendingLiveIntent: Bool?

    /// The `muted` value a command toward `live` is trying to reach.
    private func targetMuted(forLive live: Bool) -> Bool { !live }
    /// Press-to-talk tracking: a live command is in flight or was issued this press.
    private var pttActive = false

    public init(config: DaemonConfig = .defaults, context: PadContext = .outsideMeeting, muted: Bool = true) {
        self.config = config
        self.context = context
        self.muted = muted
    }

    // MARK: - Startup / context changes

    /// Adopt the initial measured state and paint. Called once at launch.
    public func startupAdopted(context: PadContext, muted: Bool) -> [Effect] {
        self.context = context
        self.muted = muted
        awaitingMeasurement = false
        pendingTargetMuted = nil
        pendingIsQuit = false
        pendingLiveIntent = nil
        pttActive = false
        diverged = false
        return [.paint(config.preset(for: context, muted: muted))]
    }

    /// Zoom watcher: meeting joined/left, or Zoom-side mute changed (reverse
    /// sync). While a command is unconfirmed, only an observation that
    /// *matches* the pending target confirms it — a pre-convergence poll
    /// still showing the old state must not release the gate (that was the
    /// spike's double-toggle race). Context changes (join/leave) always
    /// adopt immediately; the pending target is dropped on leaving.
    public func zoomObserved(context: PadContext, muted: Bool) -> [Effect] {
        if awaitingMeasurement, let target = pendingTargetMuted {
            if context == .inMeeting, muted == target {
                // Command confirmed by the watcher itself. Adopt, paint,
                // then replay any queued tap intent that still differs —
                // unless this confirmation resolves the quit-safe-mute
                // command, in which case the queue is dropped, never
                // replayed (security review: quit invariant bypass).
                awaitingMeasurement = false
                pendingTargetMuted = nil
                diverged = false // measured read matches the pending intent
                let wasQuit = pendingIsQuit
                pendingIsQuit = false
                let queuedIntent = pendingLiveIntent
                pendingLiveIntent = nil
                let changed = muted != self.muted
                self.muted = muted
                var effects: [Effect] = []
                if changed {
                    effects.append(.paint(config.preset(for: context, muted: muted)))
                }
                if wasQuit {
                    if queuedIntent != nil {
                        effects.append(.log(kind: "pad-edge-queued-dropped-quit",
                                             detail: "queued tap intent dropped: confirmation resolved quit-safe-mute"))
                    }
                } else {
                    effects.append(contentsOf: replayEffects(queuedIntent: queuedIntent, measuredMuted: muted))
                }
                return effects
            }
            if context == .outsideMeeting {
                // Left the meeting mid-command: abandon the expectation
                // and any queued tap (meaningless outside, Q15/Q17).
                awaitingMeasurement = false
                pendingTargetMuted = nil
                pendingIsQuit = false
                pendingLiveIntent = nil
                diverged = false // no meeting: nothing left to disagree about
                self.context = .outsideMeeting
                self.muted = muted
                return [.paint(config.preset(for: .outsideMeeting, muted: muted))]
            }
            // Stale/pre-convergence read: hold the gate, adopt nothing.
            return [.log(kind: "zoom-observe-stale",
                         detail: "observed muted=\(muted), pending target muted=\(target); holding gate")]
        }

        let changed = context != self.context || muted != self.muted
        self.context = context
        self.muted = muted
        guard changed else { return [] }
        // An externally-driven change was adopted (user toggled in Zoom
        // itself): measured state is authoritative again, so any earlier
        // divergence warning is resolved.
        diverged = false
        return [.paint(config.preset(for: context, muted: muted))]
    }

    /// Config changed (prefs): repaint the current state with the new preset.
    public func configUpdated(_ newConfig: DaemonConfig) -> [Effect] {
        config = newConfig
        pendingLiveIntent = nil // queued parity assumed the old mode; drop it
        return [.paint(newConfig.preset(for: context, muted: muted))]
    }

    // MARK: - Pad edges

    public func padEdge(_ edge: PadEdge) -> [Effect] {
        switch edge {
        case .none:
            return []
        case .held:
            return [] // repeats while held are ignored in both modes (§3d)
        case .pressStart:
            return handlePressStart()
        case .release:
            return handleRelease()
        }
    }

    private func handlePressStart() -> [Effect] {
        // Q15/Q17: outside a meeting a tap changes nothing. Also covers PTT
        // outside (Q16) — no OS-mic path exists in v1 (Q26).
        guard context == .inMeeting else { return [] }

        if awaitingMeasurement {
            // Don't drop the tap: queue the intent for replay on resolution.
            switch config.interactionMode {
            case .toggle:
                return [] // toggle acts on release; nothing to queue yet
            case .pressToTalk:
                pttActive = true
                pendingLiveIntent = true // press wants live (Q3)
                return [.log(kind: "pad-edge-queued", detail: "pressStart queued live intent while awaiting Zoom measurement")]
            }
        }

        switch config.interactionMode {
        case .toggle:
            return [] // toggle fires on release (§3d)
        case .pressToTalk:
            pttActive = true
            if muted {
                awaitingMeasurement = true
                pendingTargetMuted = targetMuted(forLive: true)
                return [.commandZoom(live: true)]
            }
            return [] // already live; release will still mute (Q3)
        }
    }

    private func handleRelease() -> [Effect] {
        guard context == .inMeeting else {
            pttActive = false
            return []
        }

        if awaitingMeasurement {
            // Queue, don't drop. Toggle: each queued release flips the
            // intent's parity, so rapid taps coalesce to net parity.
            // PTT: release always ends muted (Q3), so intent is muted.
            switch config.interactionMode {
            case .toggle:
                let base = pendingLiveIntent ?? !pendingTargetMuted!
                pendingLiveIntent = !base
                return [.log(kind: "pad-edge-queued", detail: "release queued toggle intent live=\(pendingLiveIntent!) while awaiting Zoom measurement")]
            case .pressToTalk:
                pttActive = false
                pendingLiveIntent = false
                return [.log(kind: "pad-edge-queued", detail: "release queued muted intent while awaiting Zoom measurement")]
            }
        }

        switch config.interactionMode {
        case .toggle:
            awaitingMeasurement = true
            pendingTargetMuted = targetMuted(forLive: muted)
            return [.commandZoom(live: muted)] // flip current measured state
        case .pressToTalk:
            pttActive = false
            if !muted {
                awaitingMeasurement = true
                pendingTargetMuted = targetMuted(forLive: false)
                return [.commandZoom(live: false)] // release always ends muted (Q3)
            }
            return []
        }
    }

    /// Replay a queued tap intent after a command resolves: if the measured
    /// state already satisfies the intent, nothing to do (log it); else
    /// issue a fresh command toward the intent and re-arm the gate.
    /// Pure decision on measured values — the layered never-blind-toggle
    /// guard lives in ZoomService.commandToggle as before.
    private func replayEffects(queuedIntent: Bool?, measuredMuted: Bool) -> [Effect] {
        guard let live = queuedIntent else { return [] }
        let wantMuted = !live
        guard measuredMuted != wantMuted else {
            return [.log(kind: "pad-edge-queued-satisfied",
                         detail: "queued intent live=\(live) already satisfied by measured muted=\(measuredMuted)")]
        }
        awaitingMeasurement = true
        pendingTargetMuted = wantMuted
        return [
            .log(kind: "pad-edge-queued-replay", detail: "replaying queued intent live=\(live) against measured muted=\(measuredMuted)"),
            .commandZoom(live: live),
        ]
    }

    // MARK: - Command reconciliation

    /// Result of a commanded Zoom toggle, measured by re-reading AX (the only
    /// acceptable confirmation — §2 "measure then adopt"). Adopts the measured
    /// value, logs divergence from intent, repaints.
    public func commandResolved(measuredMuted: Bool, intendedLive: Bool) -> [Effect] {
        awaitingMeasurement = false
        pendingTargetMuted = nil
        pendingIsQuit = false // a normal command resolving; quit flag belongs to quitPlan
        let queuedIntent = pendingLiveIntent
        pendingLiveIntent = nil
        let intendedMuted = !intendedLive
        var effects: [Effect] = []
        // Record divergence for the UI BEFORE any replay: a queued tap that
        // immediately replays re-arms awaitingMeasurement, but the failed
        // toggle still happened and the icon should warn until a later
        // resolution lands cleanly.
        diverged = measuredMuted != intendedMuted
        if diverged {
            effects.append(.log(
                kind: "zoom-toggle-diverged",
                detail: "intended muted=\(intendedMuted), measured muted=\(measuredMuted)"
            ))
        }
        muted = measuredMuted
        effects.append(.paint(config.preset(for: context, muted: muted)))
        effects.append(contentsOf: replayEffects(queuedIntent: queuedIntent, measuredMuted: measuredMuted))
        return effects
    }

    // MARK: - Quit (narrowed §4 per Q18/Q25/Q26)

    /// What a normal quit must do before exiting. CoreAudio is never touched
    /// (Q18); outside a meeting quit changes no audio at all. In a meeting:
    /// if Zoom reads live, command mute and let the caller verify by re-read;
    /// never blind-toggle, never unmute.
    public func quitPlan() -> [Effect] {
        guard context == .inMeeting else { return [] }
        if muted { return [] } // already muted: leave it (Q25)
        awaitingMeasurement = true
        pendingTargetMuted = true
        pendingIsQuit = true // confirmation must not replay queued taps
        return [.commandZoom(live: false)]
    }

    /// Measured result of the quit-time mute command. Only the mutedAdopted
    /// outcome is success; divergence is logged loudly, never claimed as success.
    public func quitResolved(measuredMuted: Bool) -> [Effect] {
        awaitingMeasurement = false
        pendingTargetMuted = nil
        pendingIsQuit = false
        pendingLiveIntent = nil // process is exiting; nothing replays
        if measuredMuted {
            muted = true
            return [
                .log(kind: "quit-safe-mute", detail: "Zoom verified muted on quit"),
                .paint(config.outside), // LED off after muting (§4.3)
            ]
        }
        muted = measuredMuted
        return [.log(
            kind: "quit-safe-mute-failed",
            detail: "Zoom still live after quit mute command; NOT claiming success"
        )]
    }
}
