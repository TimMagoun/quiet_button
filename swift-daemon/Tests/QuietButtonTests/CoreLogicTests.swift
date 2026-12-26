import Foundation
import Testing
@testable import QuietButtonCore

// Milestone 2 gate (Q14/Q24): deterministic logic tests, no hardware.
// Covers LED byte mapping, edge decode, config defaults/persistence, and the
// state machine semantics incl. Q15/Q17 outside no-op, Q3/Q16 PTT,
// measure-then-adopt, and the narrowed quit policy (Q18/Q25/Q26).
// CLT has no XCTest, so this uses Swift Testing.

@Suite struct LEDTests {
    @Test func byteMapping() {
        #expect(LEDPreset(color: .red, effect: .bright).byte == 0x01)
        #expect(LEDPreset(color: .green, effect: .bright).byte == 0x02)
        #expect(LEDPreset(color: .off, effect: .bright).byte == 0x00)
        #expect(LEDPreset(color: .blue, effect: .dim).byte == 0x14)
        #expect(LEDPreset(color: .cyan, effect: .fastPulse).byte == 0x26)
        #expect(LEDPreset(color: .white, effect: .slowPulse).byte == 0x37)
    }

    @Test func armedByteSetsBit6Keepalive() {
        #expect(LEDPreset(color: .red, effect: .bright).armedByte == 0x41)
        #expect(LEDPreset(color: .green, effect: .fastPulse).armedByte == 0x62)
    }

    @Test func reportsPairAndOffSpecialCase() {
        #expect(LEDPreset(color: .red, effect: .bright).reports == [[0x00, 0x01], [0x00, 0x41]])
        // off: single unarmed report, never armed (§3c)
        #expect(LEDPreset(color: .off, effect: .bright).reports == [[0x00, 0x00]])
        #expect(LEDPreset(color: .off, effect: .dim).isOff)
    }
}

@Suite struct PadEdgeDecodeTests {
    private func report(_ b3: UInt8) -> [UInt8] { [0, 0, 0, b3, 0, 0, 0, 0] }

    @Test func decode() {
        #expect(PadEdge.decode(report(4)) == .pressStart)
        #expect(PadEdge.decode(report(1)) == .held)
        #expect(PadEdge.decode(report(2)) == .release)
        #expect(PadEdge.decode(report(0)) == .none)
        #expect(PadEdge.decode(report(3)) == .none)
        #expect(PadEdge.decode([0, 0]) == .none) // short report
        #expect(PadEdge.decode([]) == .none)
    }
}

// Zoom 7.3.0 (93366) fixtures, recorded live 2026-12-25 (A/B probe +
// daemon-log ground truth). The tab-group description flips
// "<Name>, Computer audio muted|unmuted" on every toggle; the audio
// button's description names the ACTION (corrected 2026-12-26: probe-e1
// cell A manual toggles at 2026-12-26T00:02:19Z + AXHelp strings showed
// tab=unmuted -> "Mute my audio", tab=muted -> "Unmute my audio" — the
// earlier current-state reading was inverted). These pin the semantics
// the fail-closed press gate depends on (security review 2026-12-25).
@Suite struct ZoomSignalTests {
    @Test func tabGroupParsing() {
        // Real recorded shape (display name varies; suffix is the signal).
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio muted") == true)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio unmuted") == false)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, computer audio muted") == true)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio UNMUTED") == false)
        // Anchored (security review 2026-12-25): only whole comma segments
        // exactly equal to a known phrase count. A crafted display name
        // must not invert the reading: conflicting segments (name carrying
        // the opposite phrase) are unparsable, never a guess.
        #expect(ZoomSignals.tabGroupMuted("computer audio unmuted, Computer audio muted") == nil)
        #expect(ZoomSignals.tabGroupMuted("Ada, Computer audio muted (host)") == nil)
        #expect(ZoomSignals.tabGroupMuted("Ada, Computer audio mutedd") == nil)
        #expect(ZoomSignals.tabGroupMuted("Ada, x Computer audio muted") == nil)
        // Repeated identical phrases agree and still parse.
        #expect(ZoomSignals.tabGroupMuted("Ada, Computer audio muted, Computer audio muted") == true)
        // Mini player (Observed 2026-12-26, capture/mini-player-2026-12-25):
        // "<Name>, Computer audio muted|unmuted, Video on|off" — the audio
        // phrase is the second-to-last segment, video state follows it.
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio muted, Video off") == true)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio unmuted, Video on") == false)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio muted, Video on") == true)
        // A crafted name cannot smuggle the opposite phrase past the mini
        // suffix either: conflicting segments stay unparsable.
        #expect(ZoomSignals.tabGroupMuted("Computer audio unmuted, Computer audio muted, Video off") == nil)
        // Whitespace around the tail is trimmed.
        #expect(ZoomSignals.tabGroupMuted("Ada,   Computer audio muted  ") == true)
        // Unparsable / missing -> nil (caller treats as outside meeting).
        #expect(ZoomSignals.tabGroupMuted("Ada Example") == nil)
        #expect(ZoomSignals.tabGroupMuted("") == nil)
        #expect(ZoomSignals.tabGroupMuted(nil) == nil)
    }

    @Test func buttonNamingIsAction() {
        // Action naming (live evidence 2026-12-26T00:02:19Z, probe-e1
        // cell A manual toggles + AXHelp): while UNMUTED the button reads
        // "Mute my audio" (tab=unmuted -> "Mute my audio", AXHelp "Noise
        // removal is on. Mute my audio (⇧⌘A)"); while MUTED it reads
        // "Unmute my audio" (tab=muted -> "Unmute my audio", AXHelp
        // "Press (⇧⌘A) to unmute…").
        #expect(ZoomSignals.buttonMuted("Mute my audio") == false)
        #expect(ZoomSignals.buttonMuted("Unmute my audio") == true)
        #expect(ZoomSignals.buttonMuted("Mute") == nil)
        #expect(ZoomSignals.buttonMuted("") == nil)
        #expect(ZoomSignals.buttonMuted(nil) == nil)
    }

    @Test func pressGateRequiresTripleAgreement() {
        // Legitimate toggles in both directions.
        #expect(ZoomSignals.pressAllowed(tabMuted: false, buttonMuted: false, wantMuted: true))
        #expect(ZoomSignals.pressAllowed(tabMuted: true, buttonMuted: true, wantMuted: false))
        // String-level (action naming, 2026-12-26 evidence): unmuted tab +
        // "Mute my audio" button -> muted=false, may press to mute;
        // muted tab + "Unmute my audio" button -> muted=true, may press to
        // go live. Under the old inverted mapping both refused (freeze).
        #expect(ZoomSignals.pressAllowed(tabMuted: false,
            buttonMuted: ZoomSignals.buttonMuted("Mute my audio"), wantMuted: true))
        #expect(ZoomSignals.pressAllowed(tabMuted: true,
            buttonMuted: ZoomSignals.buttonMuted("Unmute my audio"), wantMuted: false))
        // Already at target: refuse (never blind-toggle).
        #expect(!ZoomSignals.pressAllowed(tabMuted: true, buttonMuted: true, wantMuted: true))
        #expect(!ZoomSignals.pressAllowed(tabMuted: false, buttonMuted: false, wantMuted: false))
        // Divergence between signals: refuse under either semantics.
        #expect(!ZoomSignals.pressAllowed(tabMuted: false, buttonMuted: true, wantMuted: true))
        #expect(!ZoomSignals.pressAllowed(tabMuted: true, buttonMuted: false, wantMuted: false))
        // Unreadable signal: refuse.
        #expect(!ZoomSignals.pressAllowed(tabMuted: nil, buttonMuted: false, wantMuted: true))
        #expect(!ZoomSignals.pressAllowed(tabMuted: false, buttonMuted: nil, wantMuted: true))
        #expect(!ZoomSignals.pressAllowed(tabMuted: nil, buttonMuted: nil, wantMuted: true))
    }

    @Test func expectedAfterPressFlipsCurrentState() {
        // Action naming (2026-12-26 evidence): "Unmute my audio" button
        // means currently MUTED, so a press yields UNMUTED (false);
        // "Mute my audio" means currently UNMUTED, press yields MUTED (true).
        #expect(ZoomSignals.expectedMutedAfterPress(buttonDesc: "Unmute my audio") == false)
        #expect(ZoomSignals.expectedMutedAfterPress(buttonDesc: "Mute my audio") == true)
        #expect(ZoomSignals.expectedMutedAfterPress(buttonDesc: nil) == nil)
    }
}

@Suite struct ConfigTests {
    @Test func defaultsPerDecisions() {
        let c = DaemonConfig.defaults
        #expect(c.outside == LEDPreset(color: .off, effect: .bright))              // Q2
        #expect(c.inMeetingMuted == LEDPreset(color: .red, effect: .bright))       // Q27
        #expect(c.inMeetingUnmuted == LEDPreset(color: .green, effect: .bright))   // Q27
        #expect(c.interactionMode == .toggle)
        #expect(!c.launchAtLogin)                                                   // Q4
    }

    @Test func presetSelection() {
        let c = DaemonConfig.defaults
        #expect(c.preset(for: .outsideMeeting, muted: true) == c.outside)          // single preset (Q2)
        #expect(c.preset(for: .outsideMeeting, muted: false) == c.outside)
        #expect(c.preset(for: .inMeeting, muted: true) == c.inMeetingMuted)
        #expect(c.preset(for: .inMeeting, muted: false) == c.inMeetingUnmuted)
    }

    @Test func storeRoundTripAndFallbacks() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuietButtonTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = ConfigStore(applicationSupportDirectory: tmp)

        // missing file -> defaults, no warning
        let (missing, w1) = store.load()
        #expect(missing == .defaults)
        #expect(w1 == nil)

        var custom = DaemonConfig.defaults
        custom.inMeetingMuted = LEDPreset(color: .purple, effect: .fastPulse)
        custom.interactionMode = .pressToTalk
        try store.save(custom)
        let (loaded, w2) = store.load()
        #expect(loaded == custom)
        #expect(w2 == nil)

        // corrupt file -> defaults + warning, no crash
        try Data("not json".utf8).write(to: store.fileURL)
        let (fallback, w3) = store.load()
        #expect(fallback == .defaults)
        #expect(w3 != nil)
    }
}

@Suite struct StateMachineTests {
    private func makeMachine(
        mode: InteractionMode = .toggle,
        context: PadContext = .inMeeting,
        muted: Bool = true
    ) -> MuteStateMachine {
        var cfg = DaemonConfig.defaults
        cfg.interactionMode = mode
        return MuteStateMachine(config: cfg, context: context, muted: muted)
    }

    @Test func toggleFiresOnReleaseOnly() async {
        let sm = makeMachine(muted: true)
        #expect(await sm.padEdge(.pressStart) == []) // press records nothing visible (§3d)
        #expect(await sm.padEdge(.held) == [])
        #expect(await sm.padEdge(.release) == [.commandZoom(live: true)]) // muted -> go live
        let fx = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        #expect(fx == [.paint(LEDPreset(color: .green, effect: .bright))])
        #expect(await sm.muted == false)
    }

    @Test func toggleFromLiveGoesMuted() async {
        let sm = makeMachine(muted: false)
        #expect(await sm.padEdge(.release) == [.commandZoom(live: false)])
    }

    @Test func longHoldIsOneToggleNoBounce() async {
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.pressStart)
        for _ in 0..<100 { // ~1.5 s of held repeats at ~15 ms
            #expect(await sm.padEdge(.held) == [])
        }
        #expect(await sm.padEdge(.release) == [.commandZoom(live: true)])
    }

    @Test func pressToTalkLiveOnPressMutedOnRelease() async {
        let sm = makeMachine(mode: .pressToTalk, muted: true)
        #expect(await sm.padEdge(.pressStart) == [.commandZoom(live: true)])
        let resolvedLive = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        #expect(resolvedLive == [.paint(LEDPreset(color: .green, effect: .bright))])
        #expect(await sm.padEdge(.release) == [.commandZoom(live: false)])
        let resolvedMuted = await sm.commandResolved(measuredMuted: true, intendedLive: false)
        #expect(resolvedMuted == [.paint(LEDPreset(color: .red, effect: .bright))])
    }

    @Test func pressToTalkReleaseAlwaysMutesEvenIfPreLive() async {
        let sm = makeMachine(mode: .pressToTalk, muted: false) // already live
        #expect(await sm.padEdge(.pressStart) == [])           // already live, nothing to command
        #expect(await sm.padEdge(.release) == [.commandZoom(live: false)]) // Q3
    }

    @Test func outsideMeetingTapsAreCompleteNoOp() async {
        for mode in [InteractionMode.toggle, .pressToTalk] {
            let sm = makeMachine(mode: mode, context: .outsideMeeting, muted: false)
            for edge in [PadEdge.pressStart, .held, .release] {
                // Q15/Q17: every edge outside does nothing
                #expect(await sm.padEdge(edge) == [])
            }
        }
    }

    @Test func awaitingMeasurementQueuesPadEdges() async throws {
        // In-flight command: muted -> live. A second release during the
        // window queues a toggle intent (flip parity from pending target).
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.release) // command in flight, target live

        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let qkind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)"); return
        }
        #expect(qkind == "pad-edge-queued")

        // pressStart in toggle mode is inert even while awaiting.
        #expect(await sm.padEdge(.pressStart) == [])

        // Resolution measuring live: queued intent (muted) still differs,
        // so it replays as a fresh command after the paint.
        let resolved = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        try #require(resolved.count == 3)
        #expect(resolved[0] == .paint(LEDPreset(color: .green, effect: .bright)))
        guard case .log(let rkind, _) = resolved[1] else {
            Issue.record("expected replay log, got \(resolved)"); return
        }
        #expect(rkind == "pad-edge-queued-replay")
        #expect(resolved[2] == .commandZoom(live: false))

        // Resolve the replayed command; gate free again.
        _ = await sm.commandResolved(measuredMuted: true, intendedLive: false)
        #expect(await sm.padEdge(.release) == [.commandZoom(live: true)])
    }

    @Test func queuedToggleCoalescesToNetParity() async throws {
        // Two extra releases during one window flip parity back to the
        // in-flight target: resolution satisfies the intent, no replay.
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.release) // in flight: -> live
        _ = await sm.padEdge(.release) // queued intent: muted
        _ = await sm.padEdge(.release) // queued intent flips: live

        let resolved = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        try #require(resolved.count == 2)
        #expect(resolved[0] == .paint(LEDPreset(color: .green, effect: .bright)))
        guard case .log(let kind, _) = resolved[1] else {
            Issue.record("expected satisfied log, got \(resolved)"); return
        }
        #expect(kind == "pad-edge-queued-satisfied")
    }

    @Test func pttReleaseDuringAwaitQueuesMutedIntent() async throws {
        // PTT press commanded live; release arrives before confirmation:
        // queued intent is muted (Q3), so resolution replays mute.
        let sm = makeMachine(mode: .pressToTalk, muted: true)
        _ = await sm.padEdge(.pressStart) // in flight: -> live

        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let kind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)"); return
        }
        #expect(kind == "pad-edge-queued")

        let resolved = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        #expect(resolved[resolved.count - 1] == .commandZoom(live: false))
    }

    @Test func divergenceAdoptsMeasuredAndLogs() async throws {
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.release) // intended: go live
        let fx = await sm.commandResolved(measuredMuted: true, intendedLive: true)
        try #require(fx.count == 2)
        guard case .log(let kind, _) = fx[0] else {
            Issue.record("expected divergence log first, got \(fx)")
            return
        }
        #expect(kind == "zoom-toggle-diverged")
        #expect(fx[1] == .paint(LEDPreset(color: .red, effect: .bright))) // measured wins
        #expect(await sm.muted == true)
    }

    @Test func staleObservationHoldsMeasurementGate() async throws {
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.release) // toggle command issued (target: live/unmuted)

        // Pre-convergence poll still shows old state: must NOT clear the gate.
        let stale = await sm.zoomObserved(context: .inMeeting, muted: true)
        try #require(stale.count == 1)
        guard case .log(let kind, _) = stale[0] else {
            Issue.record("expected stale-hold log, got \(stale)")
            return
        }
        #expect(kind == "zoom-observe-stale")
        #expect(await sm.muted == true) // nothing adopted

        // Pad edges during the held gate queue instead of dropping: the
        // queued toggle intent (muted) replays on confirmation.
        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let qkind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)")
            return
        }
        #expect(qkind == "pad-edge-queued")

        // A poll matching the pending target confirms, releases the gate,
        // paints the confirmed state, then replays the queued intent.
        let confirmed = await sm.zoomObserved(context: .inMeeting, muted: false)
        try #require(confirmed.count == 3)
        #expect(confirmed[0] == .paint(LEDPreset(color: .green, effect: .bright)))
        guard case .log(let ckind, _) = confirmed[1] else {
            Issue.record("expected replay log, got \(confirmed)"); return
        }
        #expect(ckind == "pad-edge-queued-replay")
        #expect(confirmed[2] == .commandZoom(live: false))
        #expect(await sm.muted == false)
    }

    @Test func reverseSyncRepaints() async {
        let sm = makeMachine(muted: true)
        #expect(await sm.zoomObserved(context: .inMeeting, muted: false)
            == [.paint(LEDPreset(color: .green, effect: .bright))])
        #expect(await sm.zoomObserved(context: .inMeeting, muted: false) == [])
        #expect(await sm.zoomObserved(context: .outsideMeeting, muted: false)
            == [.paint(LEDPreset(color: .off, effect: .bright))])
    }

    @Test func startupAdoptionPaints() async {
        let sm = makeMachine(context: .outsideMeeting, muted: true)
        #expect(await sm.startupAdopted(context: .inMeeting, muted: false)
            == [.paint(LEDPreset(color: .green, effect: .bright))])
    }

    @Test func quitPolicy() async throws {
        // Outside a meeting: quit changes no audio at all (Q25/Q26).
        var sm = makeMachine(context: .outsideMeeting, muted: false)
        #expect(await sm.quitPlan() == [])

        // In meeting, already muted: leave it.
        sm = makeMachine(context: .inMeeting, muted: true)
        #expect(await sm.quitPlan() == [])

        // In meeting, live: command Zoom mute (the only quit command; Q18).
        sm = makeMachine(context: .inMeeting, muted: false)
        #expect(await sm.quitPlan() == [.commandZoom(live: false)])

        // Verified muted: success log + LED off (outside preset).
        let fx = await sm.quitResolved(measuredMuted: true)
        try #require(fx.count == 2)
        guard case .log(let kind, _) = fx[0] else {
            Issue.record("expected quit log, got \(fx)")
            return
        }
        #expect(kind == "quit-safe-mute")
        #expect(fx[1] == .paint(LEDPreset(color: .off, effect: .bright)))

        // Still live: loud failure, no paint, no success claim.
        sm = makeMachine(context: .inMeeting, muted: false)
        _ = await sm.quitPlan()
        let failed = await sm.quitResolved(measuredMuted: false)
        try #require(failed.count == 1)
        guard case .log(let fkind, _) = failed[0] else {
            Issue.record("expected failure log, got \(failed)")
            return
        }
        #expect(fkind == "quit-safe-mute-failed")
    }

    @Test func quitConfirmationNeverReplaysQueuedTap() async throws {
        // Security review 2026-12-25: quit-safe-mute issues a command; a tap
        // arriving during that window queues intent. If the WATCHER (not
        // commandResolved) confirms the quit mute, the queued "go live"
        // intent must be dropped — replaying it would unmute during
        // termination, bypassing the quit invariant.
        let sm = makeMachine(context: .inMeeting, muted: false) // live
        #expect(await sm.quitPlan() == [.commandZoom(live: false)])

        // Tap during the quit window queues a toggle intent (live).
        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let qkind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)"); return
        }
        #expect(qkind == "pad-edge-queued")

        // Watcher confirms the quit mute (muted == pending target).
        let fx = await sm.zoomObserved(context: .inMeeting, muted: true)
        // No commandZoom may appear: the intent is dropped, loudly logged.
        for e in fx {
            if case .commandZoom = e {
                Issue.record("quit confirmation replayed queued tap: \(fx)")
                return
            }
        }
        #expect(await sm.muted == true)
        guard case .log(let kind, _) = fx.last else {
            Issue.record("expected dropped-quit log last, got \(fx)"); return
        }
        #expect(kind == "pad-edge-queued-dropped-quit")
    }
}

@Suite struct ShortcutTests {
    @Test func defaultIsZoomFactoryBinding() {
        #expect(KeyShortcut.zoomMuteDefault == KeyShortcut(keyCode: 0, shift: true, command: true))
        #expect(KeyShortcut.zoomMuteDefault.isValid)
        #expect(KeyShortcut.zoomMuteDefault.displayName == "⇧⌘A")
    }

    @Test func validityRequiresCommandControlOrOption() {
        #expect(KeyShortcut(keyCode: 0, command: true).isValid)
        #expect(KeyShortcut(keyCode: 0, control: true).isValid)
        #expect(KeyShortcut(keyCode: 0, option: true).isValid)
        #expect(!KeyShortcut(keyCode: 0).isValid)
        #expect(!KeyShortcut(keyCode: 0, shift: true).isValid)
    }

    @Test func keyNamesCoverCommonKeys() {
        #expect(KeyShortcut.keyName(0) == "A")
        #expect(KeyShortcut.keyName(18) == "1")
        #expect(KeyShortcut.keyName(49) == "Space")
        #expect(KeyShortcut.keyName(9999) == "Key 9999")
    }

    @Test func displayNameOrdersModifiers() {
        let all = KeyShortcut(keyCode: 1, control: true, option: true, shift: true, command: true)
        #expect(all.displayName == "⌃⌥⇧⌘S")
    }

    @Test func configDefaultsAndRoundTripIncludeShortcut() throws {
        #expect(DaemonConfig.defaults.zoomMuteShortcut == .zoomMuteDefault)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuietButtonTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = ConfigStore(applicationSupportDirectory: tmp)
        var custom = DaemonConfig.defaults
        custom.zoomMuteShortcut = KeyShortcut(keyCode: 6, option: true, command: true)
        try store.save(custom)
        let (loaded, warning) = store.load()
        #expect(loaded == custom)
        #expect(warning == nil)
    }

    @Test func legacyConfigWithoutShortcutDecodesWithDefault() throws {
        // JSON as written by builds predating the shortcut setting: every
        // existing field, no zoomMuteShortcut key. Must load (presets kept)
        // with the factory ⌘⇧A substituted.
        let legacy = """
        {"schemaVersion":1,"outside":{"color":0,"effect":0},\
        "inMeetingMuted":{"color":1,"effect":0},\
        "inMeetingUnmuted":{"color":2,"effect":0},\
        "interactionMode":"toggle","launchAtLogin":true}
        """
        let cfg = try JSONDecoder().decode(DaemonConfig.self, from: Data(legacy.utf8))
        #expect(cfg.zoomMuteShortcut == .zoomMuteDefault)
        #expect(cfg.launchAtLogin)
        #expect(cfg.inMeetingMuted == LEDPreset(color: .red, effect: .bright))
    }

    @Test func modifierLessRecordedShortcutFallsBackToDefault() throws {
        let bad = """
        {"schemaVersion":1,"outside":{"color":0,"effect":0},\
        "inMeetingMuted":{"color":1,"effect":0},\
        "inMeetingUnmuted":{"color":2,"effect":0},\
        "interactionMode":"toggle","launchAtLogin":false,\
        "zoomMuteShortcut":{"keyCode":0,"control":false,"option":false,"shift":true,"command":false}}
        """
        let cfg = try JSONDecoder().decode(DaemonConfig.self, from: Data(bad.utf8))
        #expect(cfg.zoomMuteShortcut == .zoomMuteDefault)
    }
}

@Suite struct DivergenceFlagTests {
    private func makeMachine() -> MuteStateMachine {
        MuteStateMachine(config: .defaults, context: .inMeeting, muted: true)
    }

    @Test func failedToggleSetsDivergedAndCleanToggleClears() async {
        let sm = makeMachine()
        _ = await sm.padEdge(.release) // intend: go live
        _ = await sm.commandResolved(measuredMuted: true, intendedLive: true) // didn't land
        #expect(await sm.diverged)

        _ = await sm.padEdge(.release) // intend: go live again
        _ = await sm.commandResolved(measuredMuted: false, intendedLive: true) // lands
        #expect(await sm.diverged == false)
    }

    @Test func watcherConfirmationClearsDivergence() async {
        let sm = makeMachine()
        _ = await sm.padEdge(.release)
        _ = await sm.commandResolved(measuredMuted: true, intendedLive: true)
        #expect(await sm.diverged)

        _ = await sm.padEdge(.release) // new command in flight
        _ = await sm.zoomObserved(context: .inMeeting, muted: false) // watcher confirms
        #expect(await sm.diverged == false)
    }

    @Test func leavingMeetingClearsDivergence() async {
        let sm = makeMachine()
        _ = await sm.padEdge(.release)
        _ = await sm.commandResolved(measuredMuted: true, intendedLive: true)
        #expect(await sm.diverged)

        _ = await sm.zoomObserved(context: .outsideMeeting, muted: true)
        #expect(await sm.diverged == false)
    }
}
