import Foundation
import QuietButtonCore

/// Pair semantics (handoff §2): [00, byte] then ~100 ms later [00, 0x40|byte]
/// arms the ~20 s auto-off; re-send on a 5 s keepalive (vendor cadence, well
/// inside the 20-24 s window). `off` is a single unarmed write, no keepalive.
@MainActor
final class LEDWriter {
    private let hid: HIDService
    private var current: LEDPreset?
    private var keepaliveTask: Task<Void, Never>?

    init(hid: HIDService) {
        self.hid = hid
    }

    func paint(_ preset: LEDPreset) {
        current = preset
        keepaliveTask?.cancel()
        keepaliveTask = nil
        dbg("LED paint color=%@ effect=%@ byte=0x%02x connected=%@", String(describing: preset.color), String(describing: preset.effect), preset.byte, hid.isConnected.description)
        guard hid.isConnected else {
            dbg("LED paint deferred: HID not connected (will repaint on connect)")
            return
        }
        sendPair(preset)
        guard !preset.isOff else { return }
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, let self, let preset = self.current, !preset.isOff else { return }
                self.sendPair(preset)
            }
        }
    }

    /// Re-apply the last preset (e.g. after replug).
    func repaintCurrent() {
        guard let current else { return }
        paint(current)
    }

    private func sendPair(_ preset: LEDPreset) {
        let reports = preset.reports
        guard let first = reports.first else { return }
        dbg("LED send pair reports=%@", reports.description)
        hid.writeReport(first)
        guard reports.count > 1 else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000) // ~100 ms between pair writes
            guard let self else { return }
            self.hid.writeReport(reports[1])
        }
    }
}
