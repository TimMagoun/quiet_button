import AppKit
import Foundation
import QuietButtonCore

/// Snapshot pushed to the menu-bar UI after anything that can change what
/// the icon/status line show. `presetColor` is the configured LED color for
/// the current state (what the pad button shows) so the menu-bar icon can
/// match it; `diverged` flags a commanded-vs-measured mismatch.
struct DisplayState: Equatable {
    var connected: Bool
    var context: PadContext
    var muted: Bool
    var presetColor: LEDColor
    var diverged: Bool

    var statusText: String {
        if !connected { return "Device disconnected" }
        if context == .outsideMeeting { return "Connected · outside meeting" }
        return muted ? "In meeting · muted" : "In meeting · unmuted"
    }
}

/// Wires HID <-> state machine <-> Zoom <-> LED, and owns the effect pump.
/// Target semantics (handoff §2 latency honesty): repaint the best-known
/// state immediately on pad events; reconcile Zoom asynchronously and adopt
/// the measured value — never block the visible LED path on AX reads.
@MainActor
final class DaemonCoordinator {
    private let hid = HIDService()
    private lazy var ledWriter = LEDWriter(hid: hid)
    private let zoom = ZoomService()
    private let machine: MuteStateMachine
    private var didStartupAdopt = false
    private var quitting = false

    /// Menu-bar status line updated from coordinator state.
    var onStatusChange: ((String) -> Void)?

    /// Rich display snapshot (icon color + divergence warning) pushed
    /// alongside the status text.
    var onDisplayChange: ((DisplayState) -> Void)?

    init(config: DaemonConfig) {
        machine = MuteStateMachine(config: config)
        zoom.muteShortcut = config.zoomMuteShortcut
    }

    func start() {
        hid.onReport = { [weak self] bytes in
            self?.handleReport(bytes)
        }
        hid.onDeviceConnected = { [weak self] in
            guard let self else { return }
            self.ledWriter.repaintCurrent()
            self.publishStatus()
        }
        hid.onDeviceDisconnected = { [weak self] in
            self?.publishStatus()
        }
        zoom.onObservation = { [weak self] obs in
            self?.handleZoomObservation(obs)
        }

        hid.start()
        zoom.start()

        // Startup adoption: measure Zoom first, then paint (handoff §3).
        Task { [weak self] in
            guard let self else { return }
            let initial = self.zoom.readState()
            let (ctx, muted): (PadContext, Bool)
            switch initial {
            case .outsideMeeting:
                (ctx, muted) = (.outsideMeeting, true)
            case .inMeeting(let m):
                (ctx, muted) = (.inMeeting, m)
            }
            let effects = await self.machine.startupAdopted(context: ctx, muted: muted)
            self.didStartupAdopt = true
            await self.apply(effects)
            self.publishStatus()
        }
    }

    /// Config edits from the popover: persist is the UI's job; here we push
    /// the new config into the machine and repaint.
    func configUpdated(_ config: DaemonConfig) async {
        zoom.muteShortcut = config.zoomMuteShortcut
        let effects = await machine.configUpdated(config)
        await apply(effects)
        publishStatus()
    }

    /// Safe-mute quit (Q18/Q25/Q26): Zoom-only, measured, never CoreAudio.
    /// Returns after the quit command resolves (or immediately outside a
    /// meeting / when already muted). Called from AppDelegate termination.
    func prepareForQuit() async {
        guard !quitting else { return }
        quitting = true
        let plan = await machine.quitPlan()
        guard !plan.isEmpty else { return }
        await apply(plan, isQuitCommand: true)
    }

    // MARK: - Inputs

    private func handleReport(_ bytes: [UInt8]) {
        let edge = PadEdge.decode(bytes)
        // Idle heartbeats (edge == .none, ~2/s) are logged throttled in
        // HIDService; don't flood the debug log with a line per heartbeat.
        guard edge != .none else { return }
        dbg("pad report edge=%@ bytes=%@", String(describing: edge), HIDService.hex(bytes))
        Task { [weak self] in
            guard let self else { return }
            let effects = await self.machine.padEdge(edge)
            await self.apply(effects)
        }
    }

    private func handleZoomObservation(_ obs: ZoomObservation) {
        dbg("Zoom observation: %@", String(describing: obs))
        Task { [weak self] in
            guard let self else { return }
            let effects: [Effect]
            switch obs {
            case .outsideMeeting:
                effects = await self.machine.zoomObserved(context: .outsideMeeting, muted: true)
            case .inMeeting(let muted):
                effects = await self.machine.zoomObserved(context: .inMeeting, muted: muted)
            }
            await self.apply(effects)
            self.publishStatus()
        }
    }

    // MARK: - Effect pump

    private func apply(_ effects: [Effect], isQuitCommand: Bool = false) async {
        for effect in effects {
            switch effect {
            case .paint(let preset):
                dbg("effect paint color=%@ effect=%@", String(describing: preset.color), String(describing: preset.effect))
                ledWriter.paint(preset)
            case .log(let kind, let detail):
                dbg("%@: %@", kind, detail)
            case .commandZoom(let live):
                dbg("effect commandZoom live=%@ quit=%@", live.description, isQuitCommand.description)
                await executeZoomCommand(live: live, isQuit: isQuitCommand)
            }
        }
    }

    private func executeZoomCommand(live: Bool, isQuit: Bool) async {
        // Repaint best-known state now is impossible (intent unmeasured);
        // instead: command, then measure, then adopt — the visible LED
        // follows within one poll interval (handoff §6.1 target).
        let acted = zoom.commandToggle(live: live)
        dbg("Zoom commandToggle(live=%@) acted=%@", live.description, acted.description)
        // Poll for convergence instead of a fixed settle: Zoom's own state
        // converges with a ~150 ms tail (spike), so re-measuring every 40 ms
        // and resolving the moment the target is measured keeps tap-to-LED
        // at the fast end while staying honest (measured, never assumed).
        // Cap ~520 ms; on timeout fall through to the divergence path.
        let wantMuted = !live
        var measured: Bool?
        if acted {
            for _ in 0..<13 {
                if let m = zoom.measureMuted(), m == wantMuted { measured = m; break }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            if measured == nil { measured = zoom.measureMuted() }
            if let measured { zoom.confirmIfMatching(measured) }
        } else {
            measured = zoom.measureMuted()
            if let measured { zoom.confirmIfMatching(measured) }
        }
        dbg("Zoom measured muted=%@", measured.map { $0.description } ?? "nil")
        let effects: [Effect]
        if let measured {
            if isQuit {
                effects = await machine.quitResolved(measuredMuted: measured)
            } else {
                effects = await machine.commandResolved(measuredMuted: measured, intendedLive: live)
            }
        } else {
            dbg("Zoom measure failed after command (live=%@)", live.description)
            if isQuit {
                effects = await machine.quitResolved(measuredMuted: false)
            } else {
                // Adopt nothing; machine keeps prior measured state. Resolve
                // divergence explicitly so awaitingMeasurement clears.
                let current = await machine.muted
                effects = await machine.commandResolved(measuredMuted: current, intendedLive: live)
            }
        }
        // Delegate to apply(): resolved effects may include a replayed
        // .commandZoom from a tap queued during the awaiting window, which
        // must execute like any other command (recursion is bounded — each
        // replay consumes the queued intent). Cleanup is compare-and-clear:
        // if the nested replay installed a newer pending target in
        // ZoomService, this outer command's resolve must not wipe it.
        await apply(effects, isQuitCommand: isQuit)
        zoom.resolveUnconfirmed(expectedTargetMuted: acted ? wantMuted : nil)
        publishStatus()
    }

    private func publishStatus() {
        let connected = hid.isConnected
        Task { [weak self] in
            guard let self else { return }
            let context = await self.machine.context
            let muted = await self.machine.muted
            let diverged = await self.machine.diverged
            let state = DisplayState(
                connected: connected,
                context: context,
                muted: muted,
                presetColor: await self.machine.config.preset(for: context, muted: muted).color,
                diverged: diverged
            )
            self.onStatusChange?(state.statusText)
            self.onDisplayChange?(state)
        }
    }
}
