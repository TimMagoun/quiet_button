import Foundation

/// Where a pad tap lands. Outside a meeting the pad is a complete no-op.
public enum PadContext: Equatable, Sendable {
    case outsideMeeting
    case inMeeting
}

/// Measured state from a conference adapter. `.unverified`: meeting
/// window present, state unparsable — refuse commands, keep context.
public enum MeetingObservation: Equatable, Sendable {
    case outsideMeeting
    case inMeeting(muted: Bool)
    case unverified

    /// Muted value when measured in a meeting; nil outside or unverified.
    public var muted: Bool? {
        switch self {
        case .outsideMeeting, .unverified: return nil
        case .inMeeting(let muted): return muted
        }
    }

    /// True when a meeting window is present, measured or not.
    public var isInMeetingWindow: Bool {
        switch self {
        case .outsideMeeting: return false
        case .inMeeting, .unverified: return true
        }
    }
}
