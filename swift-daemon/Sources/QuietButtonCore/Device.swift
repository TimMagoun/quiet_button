import Foundation

/// Semantic state a button device renders. Each device maps this to its own
/// output (MuteMe LED preset, Stream Deck icon, virtual button: nothing).
public struct DeviceRenderState: Equatable, Sendable {
    public var context: PadContext
    public var muted: Bool
    public var diverged: Bool

    public init(context: PadContext, muted: Bool, diverged: Bool) {
        self.context = context
        self.muted = muted
        self.diverged = diverged
    }

    public static func outside(diverged: Bool = false) -> DeviceRenderState {
        DeviceRenderState(context: .outsideMeeting, muted: true, diverged: diverged)
    }
}

/// One hardware or virtual button source.
@MainActor
public protocol ButtonDevice: AnyObject {
    var onEdge: ((PadEdge) -> Void)? { get set }
    var onConnection: ((Bool) -> Void)? { get set }
    var isConnected: Bool { get }
    func start()
    func render(_ state: DeviceRenderState)
}
