import Foundation

/// LED presentation: color (low 3 bits) x effect (bits 4-5), per handoff section 2.
/// Wire format: report ID 0x00, then [color|effect] ("unarmed"), ~100 ms later
/// [0x40|color|effect] ("armed") which starts the ~20-24 s auto-off timer.
/// The daemon re-sends the armed pair on a <10 s keepalive. `off` is never armed.
public enum LEDColor: UInt8, Codable, CaseIterable, Sendable {
    case off = 0x00
    case red = 0x01
    case green = 0x02
    case yellow = 0x03
    case blue = 0x04
    case purple = 0x05
    case cyan = 0x06
    case white = 0x07
}

public enum LEDEffect: UInt8, Codable, CaseIterable, Sendable {
    case bright = 0x00
    case dim = 0x10
    case fastPulse = 0x20
    case slowPulse = 0x30
}

public struct LEDPreset: Codable, Equatable, Sendable {
    public var color: LEDColor
    public var effect: LEDEffect

    public init(color: LEDColor, effect: LEDEffect) {
        self.color = color
        self.effect = effect
    }

    /// The `off` preset is special: never armed (handoff §3c).
    public var isOff: Bool { color == .off }

    public var byte: UInt8 { color.rawValue | effect.rawValue }
    public var armedByte: UInt8 { byte | 0x40 }

    /// Reports to send, in order: [reportID, unarmed] then [reportID, armed] ~100 ms later.
    /// `off` sends only the unarmed report.
    public var reports: [[UInt8]] {
        isOff ? [[0x00, byte]] : [[0x00, byte], [0x00, armedByte]]
    }
}
