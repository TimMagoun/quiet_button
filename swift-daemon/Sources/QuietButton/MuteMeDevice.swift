import Foundation
import QuietButtonCore

/// MuteMe USB-C button via HIDService: renders semantic state to LED
/// presets (unarmed+armed pair, 5 s keepalive) and forwards pad edges.
@MainActor
final class MuteMeDevice: ButtonDevice {
    var onEdge: ((PadEdge) -> Void)?
    var onConnection: ((Bool) -> Void)?

    var isConnected: Bool { hid.isConnected }

    /// MuteMe appearance config (the 3 presets); updated by the coordinator
    /// on every config edit.
    var config: DaemonConfig

    private let hid: HIDService
    private var keepaliveTask: Task<Void, Never>?
    private var current: LEDPreset?
    private var currentRenderState: DeviceRenderState?
    private var started = false

    private func presetForState(_ state: DeviceRenderState) -> LEDPreset {
        config.preset(for: state)
    }

    init(config: DaemonConfig) {
        self.config = config
        hid = HIDService()
    }

    func start() {
        guard !started else { return }
        started = true
        hid.onReport = { [weak self] bytes in self?.forwardReport(bytes) }
        hid.onDeviceConnected = { [weak self] in
            guard let self else { return }
            self.onConnection?(true)
            if let state = currentRenderState { paint(presetForState(state)) }
        }
        hid.onDeviceDisconnected = { [weak self] in self?.onConnection?(false) }
        hid.start()
    }

    func render(_ state: DeviceRenderState) {
        currentRenderState = state
        guard hid.isConnected else { return }
        paint(presetForState(state))
    }

    func repaintCurrent() {
        guard let state = currentRenderState else { return }
        paint(presetForState(state))
    }

    private func forwardReport(_ bytes: [UInt8]) {
        let edge = PadEdge.decode(bytes)
        guard edge != .none else { return }
        dbg("pad report edge=%@ bytes=%@", String(describing: edge), HIDService.hex(bytes))
        onEdge?(edge)
    }

    private func paint(_ preset: LEDPreset) {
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

    private func sendPair(_ preset: LEDPreset) {
        let reports = preset.reports
        guard let first = reports.first else { return }
        dbg("LED send pair reports=%@", reports.description)
        hid.writeReport(first)
        guard reports.count > 1 else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard let self else { return }
            self.hid.writeReport(reports[1])
        }
    }
}
