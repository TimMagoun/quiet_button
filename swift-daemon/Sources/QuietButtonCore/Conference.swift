import Foundation

/// One conferencing app. Contract for every adapter: fresh-measure showing
/// current != target before posting, convergence re-measure after, adopt
/// the measured value. `measure()` is a pure read; confirmation of an
/// unconfirmed command is the explicit `confirmIfMatching` step.
@MainActor
public protocol ConferenceApp: AnyObject {
    var id: String { get }
    var onObservation: ((MeetingObservation) -> Void)? { get set }
    func start()
    func measure() -> MeetingObservation
    func confirmIfMatching(_ muted: Bool)
    @discardableResult func commandMute(live: Bool) -> Bool
    func resolveUnconfirmed(expectedTargetMuted: Bool?)
}

/// Registered conference adapters plus the active-app arbitration.
///
/// Exactly one app in a meeting: its observations are forwarded as active.
/// More than one: a conflict is raised and nothing is forwarded — the
/// coordinator flags the error and the state machine refuses pad commands
/// until a single app remains.
@MainActor
public final class ConferenceRegistry {
    private let registeredApps: [any ConferenceApp]
    public private(set) var observations: [String: MeetingObservation] = [:]
    public var onActiveObservation: ((String, MeetingObservation) -> Void)?
    public var onConflictChange: ((_ conflict: Bool, _ inMeetingAppIDs: [String]) -> Void)?
    /// Fired whenever the single active app changes (join/leave), even
    /// when the forwarded observation value is unchanged.
    public var onActiveAppChange: ((String) -> Void)?

    private var conflictRaised = false
    private var forwarded: MeetingObservation?
    private var forwardedAppID: String?

    public init(apps: [any ConferenceApp]) {
        registeredApps = apps
        for app in apps {
            app.onObservation = { [weak self, weak app] observation in
                guard let self, let app else { return }
                observations[app.id] = observation
                reconcile()
            }
        }
    }

    public func start() {
        for app in registeredApps where observations[app.id] == nil {
            observations[app.id] = app.measure()
        }
        reconcile()
        for app in registeredApps { app.start() }
    }

    public func app(withID id: String) -> (any ConferenceApp)? {
        registeredApps.first { $0.id == id }
    }

    /// IDs of apps currently reporting a meeting window (measured or
    /// unverified), in registration order.
    public var inMeetingAppIDs: [String] {
        registeredApps.compactMap { observations[$0.id]?.isInMeetingWindow == true ? $0.id : nil }
    }

    public var isInConflict: Bool { inMeetingAppIDs.count > 1 }

    /// The single in-meeting app, or nil when zero or several are in meetings.
    public var activeAppID: String? {
        let ids = inMeetingAppIDs
        return ids.count == 1 ? ids.first : nil
    }

    private func reconcile() {
        let inMeeting = inMeetingAppIDs
        if inMeeting.count > 1 {
            if !conflictRaised {
                conflictRaised = true
                onConflictChange?(true, inMeeting)
            }
            return
        }
        if conflictRaised {
            conflictRaised = false
            onConflictChange?(false, inMeeting)
        }
        let id: String
        let observation: MeetingObservation
        if let only = inMeeting.first {
            id = only
            observation = observations[only] ?? .outsideMeeting
        } else {
            id = forwardedAppID ?? registeredApps.first?.id ?? ""
            observation = .outsideMeeting
        }
        let appChanged = id != forwardedAppID
        guard observation != forwarded || appChanged else { return }
        forwarded = observation
        forwardedAppID = id
        if appChanged { onActiveAppChange?(id) }
        onActiveObservation?(id, observation)
    }
}
