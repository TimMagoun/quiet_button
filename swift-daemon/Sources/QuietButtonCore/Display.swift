import Foundation

/// Consistent UI snapshot read from the state machine in one actor hop.
public struct DisplaySnapshot: Equatable, Sendable {
    public var connected: Bool
    public var context: PadContext
    public var muted: Bool
    public var diverged: Bool
    public var conferenceConflict: Bool
    /// Meeting window present but mute state unreadable/unparsable.
    public var unverified: Bool

    public init(connected: Bool, context: PadContext, muted: Bool, diverged: Bool, conferenceConflict: Bool, unverified: Bool = false) {
        self.connected = connected
        self.context = context
        self.muted = muted
        self.diverged = diverged
        self.conferenceConflict = conferenceConflict
        self.unverified = unverified
    }

    public var statusText: String {
        if conferenceConflict { return "Multiple meetings active — pad paused" }
        if unverified { return "Meeting state unreadable — pad paused" }
        if !connected { return "Device disconnected" }
        if context == .outsideMeeting { return "Connected · outside meeting" }
        return muted ? "In meeting · muted" : "In meeting · unmuted"
    }
}
