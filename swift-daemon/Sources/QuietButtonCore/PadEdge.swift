import Foundation

/// Pad edges decoded from MuteMe 8-byte input reports: touch byte `data[3]`
/// is 4 = press start, 1 = held (~15 ms repeats), 2 = release.
public enum PadEdge: Equatable, Sendable {
    case pressStart
    case held
    case release
    case none

    public static func decode(_ report: [UInt8]) -> PadEdge {
        guard report.count >= 4 else { return .none }
        switch report[3] {
        case 4: return .pressStart
        case 1: return .held
        case 2: return .release
        default: return .none
        }
    }
}
