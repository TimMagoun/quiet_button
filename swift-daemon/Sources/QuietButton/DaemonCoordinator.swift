import Foundation
import QuietButtonCore

/// UI snapshot pushed after anything that can change the icon/status.
/// `presetColor` mirrors the physical MuteMe button color.
struct DisplayState: Equatable {
    var connected: Bool
    var context: PadContext
    var muted: Bool
    var presetColor: LEDColor
    var diverged: Bool
    var conferenceConflict: Bool
    var unverified: Bool
    /// Adapter id driving the current meeting (e.g. "zoom", "webex").
    var conferenceAppID: String

    init(snapshot: DisplaySnapshot, presetColor: LEDColor, conferenceAppID: String = "zoom") {
        connected = snapshot.connected
        context = snapshot.context
        muted = snapshot.muted
        self.presetColor = presetColor
        diverged = snapshot.diverged
        conferenceConflict = snapshot.conferenceConflict
        unverified = snapshot.unverified
        self.conferenceAppID = conferenceAppID
    }

    var conferenceAppName: String { DaemonCoordinator.displayName(forAppID: conferenceAppID) }

    var statusText: String {
        if conferenceConflict { return "Multiple meetings active — pad paused" }
        if unverified { return "Meeting state unreadable — pad paused" }
        if !connected { return "Device disconnected" }
        if context == .outsideMeeting { return "Connected · outside meeting" }
        return muted ? "In \(conferenceAppName) meeting · muted" : "In \(conferenceAppName) meeting · unmuted"
    }
}

/// Composition root: ButtonDevice edges and ConferenceApp observations
/// flow into the state machine; machine effects flow back out to the
/// device and the conference registry. Multiple conference apps in
/// meetings at once is an error: pad commands are refused until a
/// single app remains.
@MainActor
final class DaemonCoordinator {
    let device: MuteMeDevice
    let zoom: ZoomConference
    let webex: WebexConference
    let conferences: ConferenceRegistry
    private let machine: MuteStateMachine
    private var didStartupAdopt = false
    private var quitting = false
    private var activeConferenceID: String

    var onStatusChange: ((String) -> Void)?
    var onDisplayChange: ((DisplayState) -> Void)?

    init(config: DaemonConfig) {
        activeConferenceID = "zoom"
        machine = MuteStateMachine(config: config)
        let zoomEnabled = config.isConferenceEnabled("zoom")
        let webexEnabled = config.isConferenceEnabled("webex")
        zoom = ZoomConference(
            muteShortcut: config.shortcut(for: "zoom"),
            isEnabled: { zoomEnabled }
        )
        webex = WebexConference(
            muteShortcut: config.shortcut(for: "webex"),
            isEnabled: { webexEnabled }
        )
        conferences = ConferenceRegistry(apps: [zoom, webex])
        device = MuteMeDevice(config: config)

        device.onEdge = { [weak self] edge in self?.handleEdge(edge) }
        device.onConnection = { [weak self] _ in self?.publishStatus() }
        conferences.onActiveObservation = { [weak self] appID, observation in
            self?.handleObservation(appID: appID, observation: observation)
        }
        conferences.onActiveAppChange = { [weak self] appID in
            guard let self, appID != self.activeConferenceID else { return }
            self.activeConferenceID = appID
        }
        conferences.onConflictChange = { [weak self] conflict, ids in
            self?.handleConflict(conflict: conflict, inMeetingAppIDs: ids)
        }
    }

    func start() {
        device.start()
        conferences.start()
        Task { [weak self] in
            guard let self else { return }
            let initial = self.activeConference().measure()
            let (ctx, muted): (PadContext, Bool)
            switch initial {
            case .outsideMeeting:
                (ctx, muted) = (.outsideMeeting, true)
            case .inMeeting(let m):
                (ctx, muted) = (.inMeeting, m)
            case .unverified:
                (ctx, muted) = (.inMeeting, true)
            }
            var effects = await self.machine.startupAdopted(context: ctx, muted: muted)
            if initial == .unverified {
                effects += await self.machine.meetingUnverified()
            }
            self.didStartupAdopt = true
            await self.apply(effects)
            self.publishStatus()
        }
    }

    func configUpdated(_ config: DaemonConfig) async {
        device.config = config
        for app in conferencesApps() {
            if let engine = app as? AXConferenceEngine {
                engine.muteShortcut = config.shortcut(for: app.id)
                let appID = app.id
                engine.isEnabled = { [config] in config.isConferenceEnabled(appID) }
            }
        }
        let effects = await machine.configUpdated(config)
        await apply(effects)
        publishStatus()
    }

    func prepareForQuit() async {
        guard !quitting else { return }
        quitting = true
        let plan = await machine.quitPlan()
        guard !plan.isEmpty else { return }
        await apply(plan, isQuitCommand: true)
    }

    // MARK: - Inputs

    private func conferencesApps() -> [any ConferenceApp] {
        [zoom, webex]
    }

    private func activeConference() -> any ConferenceApp {
        conferences.app(withID: activeConferenceID) ?? zoom
    }

    /// Display name for an adapter id, used in user-facing strings.
    nonisolated static func displayName(forAppID id: String) -> String {
        switch id {
        case "zoom": return "Zoom"
        case "webex": return "Webex"
        default: return id
        }
    }

    private func handleEdge(_ edge: PadEdge) {
        Task { [weak self] in
            guard let self else { return }
            let effects = await self.machine.padEdge(edge)
            await self.apply(effects)
        }
    }

    private func handleObservation(appID: String, observation: MeetingObservation) {
        activeConferenceID = appID
        dbg("conference observation app=%@ %@", appID, String(describing: observation))
        Task { [weak self] in
            guard let self else { return }
            let effects: [Effect]
            switch observation {
            case .outsideMeeting:
                effects = await self.machine.meetingObserved(context: .outsideMeeting, muted: true)
            case .inMeeting(let muted):
                effects = await self.machine.meetingObserved(context: .inMeeting, muted: muted)
            case .unverified:
                effects = await self.machine.meetingUnverified()
            }
            await self.apply(effects)
            self.publishStatus()
        }
    }

    private func handleConflict(conflict: Bool, inMeetingAppIDs: [String]) {
        dbg("conference conflict=%@ apps=%@", conflict.description, inMeetingAppIDs.joined(separator: ","))
        Task { [weak self] in
            guard let self else { return }
            let effects = await self.machine.conferenceConflictChanged(conflict, inMeetingAppIDs: inMeetingAppIDs)
            await self.apply(effects)
            self.publishStatus()
        }
    }

    // MARK: - Effect pump

    private func apply(_ effects: [Effect], isQuitCommand: Bool = false) async {
        for effect in effects {
            switch effect {
            case .render(let state):
                dbg("effect render context=%@ muted=%@ diverged=%@", String(describing: state.context), state.muted.description, state.diverged.description)
                device.render(state)
            case .log(let kind, let detail):
                dbg("%@: %@", kind, detail)
            case .commandMute(let live):
                dbg("effect commandMute live=%@ quit=%@", live.description, isQuitCommand.description)
                await executeCommand(live: live, isQuit: isQuitCommand)
            }
        }
    }

    private func executeCommand(live: Bool, isQuit: Bool) async {
        let app = activeConference()
        let acted = app.commandMute(live: live)
        dbg("conference commandMute(live=%@) acted=%@", live.description, acted.description)
        let wantMuted = !live
        var measured: Bool?
        if acted {
            for _ in 0..<13 {
                if let m = measuredMuted(of: app), m == wantMuted { measured = m; break }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            if measured == nil { measured = measuredMuted(of: app) }
            if let measured { app.confirmIfMatching(measured) }
        } else {
            measured = measuredMuted(of: app)
            if let measured { app.confirmIfMatching(measured) }
        }
        dbg("conference measured muted=%@", measured.map { $0.description } ?? "nil")
        var effects: [Effect]
        if let measured {
            if isQuit {
                effects = await machine.quitResolved(measuredMuted: measured)
            } else {
                effects = await machine.commandResolved(measuredMuted: measured, intendedLive: live)
            }
        } else {
            dbg("conference measure failed after command (live=%@)", live.description)
            if isQuit {
                effects = await machine.quitResolved(measuredMuted: false)
            } else {
                let current = await machine.muted
                effects = await machine.commandResolved(measuredMuted: current, intendedLive: live)
                if app.measure() == .unverified {
                    effects += await machine.meetingUnverified()
                }
            }
        }
        await apply(effects, isQuitCommand: isQuit)
        app.resolveUnconfirmed(expectedTargetMuted: acted ? wantMuted : nil)
        publishStatus()
    }

    private func measuredMuted(of app: any ConferenceApp) -> Bool? {
        app.measure().muted
    }

    private func publishStatus() {
        let connected = device.isConnected
        Task { [weak self] in
            guard let self else { return }
            let snapshot = await self.machine.displaySnapshot(connected: connected)
            let cfg = await self.machine.config
            let preset = cfg.preset(for: DeviceRenderState(
                context: snapshot.context, muted: snapshot.muted, diverged: snapshot.diverged))
            let state = DisplayState(snapshot: snapshot, presetColor: preset.color, conferenceAppID: self.activeConferenceID)
            self.onStatusChange?(state.statusText)
            self.onDisplayChange?(state)
        }
    }
}
