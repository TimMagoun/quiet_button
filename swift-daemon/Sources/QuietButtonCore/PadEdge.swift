import Foundation

/// Decoded capacitive-pad edges from 8-byte input reports (handoff §2).
/// Touch byte is `data[3]`: 4 = press start (once), 1 = held (~15 ms repeats),
/// 2 = release. All other bytes are zero; idle reports arrive every ~506 ms.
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
