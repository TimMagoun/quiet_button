import Foundation
import Testing
@testable import QuietButtonCore

// Deterministic logic tests, no hardware (Swift Testing; no XCTest in CLT).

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
        // off: single unarmed report.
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

// Exact-segment tab-group parse fixtures.
@Suite struct ZoomSignalTests {
    @Test func tabGroupParsing() {
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio muted") == true)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio unmuted") == false)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, computer audio muted") == true)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio UNMUTED") == false)
        // Only exact whole segments count; conflicts are unparsable.
        #expect(ZoomSignals.tabGroupMuted("computer audio unmuted, Computer audio muted") == nil)
        #expect(ZoomSignals.tabGroupMuted("Ada, Computer audio muted (host)") == nil)
        #expect(ZoomSignals.tabGroupMuted("Ada, Computer audio mutedd") == nil)
        #expect(ZoomSignals.tabGroupMuted("Ada, x Computer audio muted") == nil)
        // Repeated identical phrases agree and still parse.
        #expect(ZoomSignals.tabGroupMuted("Ada, Computer audio muted, Computer audio muted") == true)
        // Mini-player shape: audio phrase second-to-last.
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio muted, Video off") == true)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio unmuted, Video on") == false)
        #expect(ZoomSignals.tabGroupMuted("Ada Example, Computer audio muted, Video on") == true)
        #expect(ZoomSignals.tabGroupMuted("Computer audio unmuted, Computer audio muted, Video off") == nil)
        #expect(ZoomSignals.tabGroupMuted("Ada,   Computer audio muted  ") == true)
        #expect(ZoomSignals.tabGroupMuted("Ada Example") == nil)
        #expect(ZoomSignals.tabGroupMuted("") == nil)
        #expect(ZoomSignals.tabGroupMuted(nil) == nil)
    }
}

@Suite struct WebexSignalTests {
    @Test func audioButtonTitleParsing() {
        // Action-naming measured live: title names the press action.
        #expect(WebexSignals.audioButtonTitleMuted("Unmute") == true)
        #expect(WebexSignals.audioButtonTitleMuted("Mute") == false)
        #expect(WebexSignals.audioButtonTitleMuted("unmute") == true)
        #expect(WebexSignals.audioButtonTitleMuted(" MUTE ") == false)
        // Host roster buttons and near-misses never parse.
        #expect(WebexSignals.audioButtonTitleMuted("Mute all") == nil)
        #expect(WebexSignals.audioButtonTitleMuted("Unmute all") == nil)
        #expect(WebexSignals.audioButtonTitleMuted("Unmuted") == nil)
        #expect(WebexSignals.audioButtonTitleMuted("") == nil)
        #expect(WebexSignals.audioButtonTitleMuted(nil) == nil)
    }

    @Test func fusedTitlesAgreeOrFailClosed() {
        // Stage + floating windows coexist; agreeing titles parse.
        #expect(WebexSignals.fusedMuted(titles: ["Unmute", "Unmute"]) == true)
        #expect(WebexSignals.fusedMuted(titles: ["Mute", "Mute"]) == false)
        // One unparsable title does not veto a parsable one.
        #expect(WebexSignals.fusedMuted(titles: ["Unmute", nil]) == true)
        #expect(WebexSignals.fusedMuted(titles: [nil, "Mute"]) == false)
        // Disagreement, no titles, or nothing parsable fails closed.
        #expect(WebexSignals.fusedMuted(titles: ["Unmute", "Mute"]) == nil)
        #expect(WebexSignals.fusedMuted(titles: []) == nil)
        #expect(WebexSignals.fusedMuted(titles: [nil, nil]) == nil)
        #expect(WebexSignals.fusedMuted(titles: ["Mute all"]) == nil)
    }

    @Test func webexFactoryBindingAndConfigSeeding() throws {
        #expect(KeyShortcut.webexMuteDefault == KeyShortcut(keyCode: 46, shift: true, command: true))
        #expect(KeyShortcut.webexMuteDefault.displayName == "⇧⌘M")
        #expect(DaemonConfig.defaults.shortcut(for: "webex") == .webexMuteDefault)
        #expect(DaemonConfig.defaults.shortcut(for: "zoom") == .zoomMuteDefault)

        // Legacy v1 file (Zoom only) gains a correct Webex entry, never
        // Zoom's binding.
        let legacy = """
        {"schemaVersion":1,"outside":{"color":0,"effect":0},\
        "inMeetingMuted":{"color":1,"effect":0},"inMeetingUnmuted":{"color":2,"effect":0},\
        "interactionMode":"toggle","launchAtLogin":false}
        """
        let cfg = try JSONDecoder().decode(DaemonConfig.self, from: Data(legacy.utf8))
        #expect(cfg.shortcut(for: "webex") == .webexMuteDefault)
        #expect(cfg.isConferenceEnabled("webex"))

        // Recorded Webex shortcut round-trips independently of Zoom's.
        var custom = DaemonConfig.defaults
        custom.setShortcut(KeyShortcut(keyCode: 5, control: true), for: "webex")
        #expect(custom.shortcut(for: "webex") == KeyShortcut(keyCode: 5, control: true))
        #expect(custom.shortcut(for: "zoom") == .zoomMuteDefault)
        #expect(custom.muteShortcut == KeyShortcut(keyCode: 5, control: true))
    }

    @MainActor @Test func activeAppChangeFiresWhenForwardedValueUnchanged() {
        let a = StubConferenceApp(id: "a")
        let b = StubConferenceApp(id: "b")
        let registry = ConferenceRegistry(apps: [a, b])
        var activeChanges: [String] = []

        registry.onActiveAppChange = { activeChanges.append($0) }

        // b becomes active after a leaves, with the same forwarded value
        // (muted) — the app-change callback must still fire.
        a.emit(.inMeeting(muted: true))
        #expect(registry.activeAppID == "a")
        a.emit(.outsideMeeting)
        b.emit(.inMeeting(muted: true))
        #expect(registry.activeAppID == "b")
        #expect(activeChanges == ["a", "b"])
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
        #expect(await sm.padEdge(.pressStart) == [])
        #expect(await sm.padEdge(.held) == [])
        #expect(await sm.padEdge(.release) == [.commandMute(live: true)])
        let fx = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        #expect(fx == [.render(DeviceRenderState(context: .inMeeting, muted: false, diverged: false))])
        #expect(await sm.muted == false)
    }

    @Test func toggleFromLiveGoesMuted() async {
        let sm = makeMachine(muted: false)
        #expect(await sm.padEdge(.release) == [.commandMute(live: false)])
    }

    @Test func longHoldIsOneToggleNoBounce() async {
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.pressStart)
        for _ in 0..<100 {
            #expect(await sm.padEdge(.held) == [])
        }
        #expect(await sm.padEdge(.release) == [.commandMute(live: true)])
    }

    @Test func pressToTalkLiveOnPressMutedOnRelease() async {
        let sm = makeMachine(mode: .pressToTalk, muted: true)
        #expect(await sm.padEdge(.pressStart) == [.commandMute(live: true)])
        let resolvedLive = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        #expect(resolvedLive == [.render(DeviceRenderState(context: .inMeeting, muted: false, diverged: false))])
        #expect(await sm.padEdge(.release) == [.commandMute(live: false)])
        let resolvedMuted = await sm.commandResolved(measuredMuted: true, intendedLive: false)
        #expect(resolvedMuted == [.render(DeviceRenderState(context: .inMeeting, muted: true, diverged: false))])
    }

    @Test func pressToTalkReleaseAlwaysMutesEvenIfPreLive() async {
        let sm = makeMachine(mode: .pressToTalk, muted: false) // already live
        #expect(await sm.padEdge(.pressStart) == [])
        #expect(await sm.padEdge(.release) == [.commandMute(live: false)])
    }

    @Test func outsideMeetingTapsAreCompleteNoOp() async {
        for mode in [InteractionMode.toggle, .pressToTalk] {
            let sm = makeMachine(mode: mode, context: .outsideMeeting, muted: false)
            for edge in [PadEdge.pressStart, .held, .release] {
                #expect(await sm.padEdge(edge) == [])
            }
        }
    }

    @Test func awaitingMeasurementQueuesPadEdges() async throws {
        // In-flight command muted -> live; second release queues parity flip.
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.release) // command in flight, target live

        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let qkind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)"); return
        }
        #expect(qkind == "pad-edge-queued")

        #expect(await sm.padEdge(.pressStart) == [])

        let resolved = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        try #require(resolved.count == 3)
        #expect(resolved[0] == .render(DeviceRenderState(context: .inMeeting, muted: false, diverged: false)))
        guard case .log(let rkind, _) = resolved[1] else {
            Issue.record("expected replay log, got \(resolved)"); return
        }
        #expect(rkind == "pad-edge-queued-replay")
        #expect(resolved[2] == .commandMute(live: false))

        _ = await sm.commandResolved(measuredMuted: true, intendedLive: false)
        #expect(await sm.padEdge(.release) == [.commandMute(live: true)])
    }

    @Test func queuedToggleCoalescesToNetParity() async throws {
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.release) // in flight: -> live
        _ = await sm.padEdge(.release) // queued intent: muted
        _ = await sm.padEdge(.release) // queued intent flips: live

        let resolved = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        try #require(resolved.count == 2)
        #expect(resolved[0] == .render(DeviceRenderState(context: .inMeeting, muted: false, diverged: false)))
        guard case .log(let kind, _) = resolved[1] else {
            Issue.record("expected satisfied log, got \(resolved)"); return
        }
        #expect(kind == "pad-edge-queued-satisfied")
    }

    @Test func pttReleaseDuringAwaitQueuesMutedIntent() async throws {
        // PTT release before confirmation queues muted intent.
        let sm = makeMachine(mode: .pressToTalk, muted: true)
        _ = await sm.padEdge(.pressStart) // in flight: -> live

        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let kind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)"); return
        }
        #expect(kind == "pad-edge-queued")

        let resolved = await sm.commandResolved(measuredMuted: false, intendedLive: true)
        #expect(resolved[resolved.count - 1] == .commandMute(live: false))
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
        #expect(kind == "conference-toggle-diverged")
        #expect(fx[1] == .render(DeviceRenderState(context: .inMeeting, muted: true, diverged: true))) // measured wins
        #expect(await sm.muted == true)
    }

    @Test func staleObservationHoldsMeasurementGate() async throws {
        let sm = makeMachine(muted: true)
        _ = await sm.padEdge(.release) // toggle command issued (target: live/unmuted)

        // Pre-convergence poll must not clear the gate.
        let stale = await sm.meetingObserved(context: .inMeeting, muted: true)
        try #require(stale.count == 1)
        guard case .log(let kind, _) = stale[0] else {
            Issue.record("expected stale-hold log, got \(stale)")
            return
        }
        #expect(kind == "meeting-observe-stale")
        #expect(await sm.muted == true) // nothing adopted

        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let qkind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)")
            return
        }
        #expect(qkind == "pad-edge-queued")

        let confirmed = await sm.meetingObserved(context: .inMeeting, muted: false)
        try #require(confirmed.count == 3)
        #expect(confirmed[0] == .render(DeviceRenderState(context: .inMeeting, muted: false, diverged: false)))
        guard case .log(let ckind, _) = confirmed[1] else {
            Issue.record("expected replay log, got \(confirmed)"); return
        }
        #expect(ckind == "pad-edge-queued-replay")
        #expect(confirmed[2] == .commandMute(live: false))
        #expect(await sm.muted == false)
    }

    @Test func reverseSyncRepaints() async {
        let sm = makeMachine(muted: true)
        #expect(await sm.meetingObserved(context: .inMeeting, muted: false)
            == [.render(DeviceRenderState(context: .inMeeting, muted: false, diverged: false))])
        #expect(await sm.meetingObserved(context: .inMeeting, muted: false) == [])
        #expect(await sm.meetingObserved(context: .outsideMeeting, muted: false)
            == [.render(DeviceRenderState(context: .outsideMeeting, muted: false, diverged: false))])
    }

    @Test func startupAdoptionPaints() async {
        let sm = makeMachine(context: .outsideMeeting, muted: true)
        #expect(await sm.startupAdopted(context: .inMeeting, muted: false)
            == [.render(DeviceRenderState(context: .inMeeting, muted: false, diverged: false))])
    }

    @Test func quitPolicy() async throws {
        // Outside a meeting: quit changes no audio.
        var sm = makeMachine(context: .outsideMeeting, muted: false)
        #expect(await sm.quitPlan() == [])

        // In meeting, already muted: leave it.
        sm = makeMachine(context: .inMeeting, muted: true)
        #expect(await sm.quitPlan() == [])

        // In meeting, live: command mute.
        sm = makeMachine(context: .inMeeting, muted: false)
        #expect(await sm.quitPlan() == [.commandMute(live: false)])

        // Verified muted: success log + outside render.
        let fx = await sm.quitResolved(measuredMuted: true)
        try #require(fx.count == 2)
        guard case .log(let kind, _) = fx[0] else {
            Issue.record("expected quit log, got \(fx)")
            return
        }
        #expect(kind == "quit-safe-mute")
        #expect(fx[1] == .render(DeviceRenderState(context: .outsideMeeting, muted: true, diverged: false)))

        // Still live: failure log, no render, no success claim.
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
        // A quit confirmation must never replay a queued tap intent.
        let sm = makeMachine(context: .inMeeting, muted: false) // live
        #expect(await sm.quitPlan() == [.commandMute(live: false)])

        // Tap during the quit window queues a toggle intent (live).
        let queued = await sm.padEdge(.release)
        try #require(queued.count == 1)
        guard case .log(let qkind, _) = queued[0] else {
            Issue.record("expected queue log, got \(queued)"); return
        }
        #expect(qkind == "pad-edge-queued")

        // Watcher confirms the quit mute (muted == pending target).
        let fx = await sm.meetingObserved(context: .inMeeting, muted: true)
        // No commandMute may appear.
        for e in fx {
            if case .commandMute = e {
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
        #expect(DaemonConfig.defaults.muteShortcut == .zoomMuteDefault)
        #expect(DaemonConfig.defaults.shortcut(for: "zoom") == .zoomMuteDefault)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuietButtonTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = ConfigStore(applicationSupportDirectory: tmp)
        var custom = DaemonConfig.defaults
        custom.setShortcut(KeyShortcut(keyCode: 6, option: true, command: true), for: "zoom")
        try store.save(custom)
        let (loaded, warning) = store.load()
        #expect(loaded == custom)
        #expect(warning == nil)
    }

    @Test func legacyConfigWithoutShortcutDecodesWithDefault() throws {
        // Missing shortcut key loads with the factory default.
        let legacy = """
        {"schemaVersion":1,"outside":{"color":0,"effect":0},\
        "inMeetingMuted":{"color":1,"effect":0},\
        "inMeetingUnmuted":{"color":2,"effect":0},\
        "interactionMode":"toggle","launchAtLogin":true}
        """
        let cfg = try JSONDecoder().decode(DaemonConfig.self, from: Data(legacy.utf8))
        #expect(cfg.muteShortcut == .zoomMuteDefault)
        #expect(cfg.shortcut(for: "zoom") == .zoomMuteDefault)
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
        #expect(cfg.muteShortcut == .zoomMuteDefault)
        #expect(cfg.shortcut(for: "zoom") == .zoomMuteDefault)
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
        _ = await sm.meetingObserved(context: .inMeeting, muted: false) // watcher confirms
        #expect(await sm.diverged == false)
    }

    @Test func leavingMeetingClearsDivergence() async {
        let sm = makeMachine()
        _ = await sm.padEdge(.release)
        _ = await sm.commandResolved(measuredMuted: true, intendedLive: true)
        #expect(await sm.diverged)

        _ = await sm.meetingObserved(context: .outsideMeeting, muted: true)
        #expect(await sm.diverged == false)
    }
}


@Suite struct ConferenceConflictTests {
    private func makeMachine() -> MuteStateMachine {
        MuteStateMachine(config: .defaults, context: .inMeeting, muted: true)
    }

    @Test func conflictRefusesPadCommands() async throws {
        let sm = makeMachine()
        let raised = await sm.conferenceConflictChanged(true, inMeetingAppIDs: ["zoom", "other"])
        #expect(await sm.conferenceConflict)
        try #require(raised.count == 1)
        guard case .log(let kind, _) = raised[0] else {
            Issue.record("expected conflict log, got \(raised)"); return
        }
        #expect(kind == "conference-conflict")

        let blocked = await sm.padEdge(.release)
        try #require(blocked.count == 1)
        guard case .log(let bkind, _) = blocked[0] else {
            Issue.record("expected blocked log, got \(blocked)"); return
        }
        #expect(bkind == "conference-conflict-blocked")

        let cleared = await sm.conferenceConflictChanged(false, inMeetingAppIDs: ["zoom"])
        #expect(await sm.conferenceConflict == false)
        try #require(cleared.count == 1)
        guard case .log(let ckind, _) = cleared[0] else {
            Issue.record("expected cleared log, got \(cleared)"); return
        }
        #expect(ckind == "conference-conflict-cleared")
        #expect(await sm.padEdge(.release) == [.commandMute(live: true)])
    }

    @Test func snapshotCarriesConflict() async {
        let sm = makeMachine()
        _ = await sm.conferenceConflictChanged(true, inMeetingAppIDs: ["a", "b"])
        let snap = await sm.displaySnapshot(connected: true)
        #expect(snap.conferenceConflict)
        #expect(snap.statusText.contains("Multiple meetings"))
    }
}

@MainActor
private final class StubConferenceApp: ConferenceApp {
    let id: String
    var onObservation: ((MeetingObservation) -> Void)?
    var stubbed: MeetingObservation = .outsideMeeting
    private(set) var commands: [Bool] = []

    init(id: String) { self.id = id }

    func start() {}
    func measure() -> MeetingObservation { stubbed }
    func confirmIfMatching(_ muted: Bool) {}
    @discardableResult func commandMute(live: Bool) -> Bool {
        commands.append(live)
        return true
    }
    func resolveUnconfirmed(expectedTargetMuted: Bool?) {}

    func emit(_ observation: MeetingObservation) {
        stubbed = observation
        onObservation?(observation)
    }
}

@Suite @MainActor struct ConferenceRegistryTests {
    @Test func twoInMeetingRaisesConflictAndSuppressesForwarding() {
        let a = StubConferenceApp(id: "a")
        let b = StubConferenceApp(id: "b")
        let registry = ConferenceRegistry(apps: [a, b])
        var forwarded: [MeetingObservation] = []
        var conflicts: [Bool] = []
        registry.onActiveObservation = { _, obs in forwarded.append(obs) }
        registry.onConflictChange = { conflict, _ in conflicts.append(conflict) }

        a.emit(.inMeeting(muted: true))
        #expect(registry.activeAppID == "a")
        #expect(!registry.isInConflict)

        b.emit(.inMeeting(muted: false))
        #expect(registry.isInConflict)
        #expect(registry.activeAppID == nil)
        #expect(conflicts == [true])
        #expect(forwarded == [.inMeeting(muted: true)])

        b.emit(.outsideMeeting)
        #expect(!registry.isInConflict)
        #expect(conflicts == [true, false])
        #expect(forwarded == [.inMeeting(muted: true)])
    }
}


@Suite struct UnverifiedMeetingTests {
    private func makeMachine(muted: Bool = true) -> MuteStateMachine {
        MuteStateMachine(config: .defaults, context: .inMeeting, muted: muted)
    }

    @Test func unverifiedKeepsLastKnownAndRefusesPad() async throws {
        let sm = makeMachine(muted: false) // last-known live
        let fx = await sm.meetingUnverified()
        #expect(await sm.unverified)
        #expect(await sm.context == .inMeeting)
        #expect(await sm.muted == false)
        try #require(fx.count == 1)
        guard case .log(let kind, _) = fx[0] else {
            Issue.record("expected unverified log, got \(fx)"); return
        }
        #expect(kind == "meeting-unverified")

        let blocked = await sm.padEdge(.release)
        try #require(blocked.count == 1)
        guard case .log(let bkind, _) = blocked[0] else {
            Issue.record("expected blocked log, got \(blocked)"); return
        }
        #expect(bkind == "meeting-unverified-blocked")

        // A measurable observation clears it and adopts normally.
        _ = await sm.meetingObserved(context: .inMeeting, muted: true)
        #expect(await sm.unverified == false)
        #expect(await sm.muted == true)
    }

    @Test func quitAttemptsMuteWhenUnverified() async {
        // Last-known muted but unreadable now: quit must still attempt.
        let sm = makeMachine(muted: true)
        _ = await sm.meetingUnverified()
        #expect(await sm.quitPlan() == [.commandMute(live: false)])
    }

    @Test func quitSkipsWhenVerifiedMuted() async {
        let sm = makeMachine(muted: true)
        #expect(await sm.quitPlan() == [])
    }
}

