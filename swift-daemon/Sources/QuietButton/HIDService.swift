import Foundation
import IOKit.hid
import QuietButtonCore

/// Minimal IOHIDManager wrapper for the Mini USB-C (VID 0x3603, PID 0x0002).
/// No handshake/auth: enumerate -> open -> first LED write (FINDINGS).
/// Input uses raw report callbacks (the same shape hidapi reads): the device
/// reports are report-level byte buffers, not discrete elements, so value
/// callbacks may never fire. Output via IOHIDDeviceSetReport.
@MainActor
final class HIDService {
    /// Fired on the main actor for every input report (report bytes as sent
    /// by the device; reportID is prepended if absent so data[3] stays the
    /// touch byte either way — see normalizeReport).
    var onReport: (([UInt8]) -> Void)?
    /// Fired when a matching device appears/disappears.
    var onDeviceConnected: (() -> Void)?
    var onDeviceDisconnected: (() -> Void)?

    private(set) var isConnected = false

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    /// Retained for the service lifetime: C callbacks recover the service
    /// through this bridge.
    private var bridge: HIDBridge?
    private var lastReportLogAt: Date = .distantPast
    private var suppressedIdleReports = 0

    func start() {
        guard manager == nil else { return }
        let bridge = HIDBridge(service: self)
        self.bridge = bridge
        let context = Unmanaged.passUnretained(bridge).toOpaque()

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: 0x3603,
            kIOHIDProductIDKey: 0x0002,
        ]
        IOHIDManagerSetDeviceMatching(mgr, matching as CFDictionary)

        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, result, _, device in
            guard let ctx else { return }
            let svc = Unmanaged<HIDBridge>.fromOpaque(ctx).takeUnretainedValue().service
            DispatchQueue.main.async { svc.handleDeviceAnnounced(device, result: result) }
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, result, _, device in
            guard let ctx else { return }
            let svc = Unmanaged<HIDBridge>.fromOpaque(ctx).takeUnretainedValue().service
            DispatchQueue.main.async { svc.handleDeviceRemoved(device, result: result) }
        }, context)

        // Raw input reports: callback receives the exact report bytes
        // (including leading reportID if the device sends one). This is the
        // hidapi-equivalent path; value callbacks proved unreliable here.
        // Fail-closed: never touch the buffer unless the result is success
        // and the length is sane — clamp to the 8-byte wire reports this
        // device emits (plus a leading reportID when present).
        IOHIDManagerRegisterInputReportCallback(mgr, { ctx, result, _, _, reportID, report, reportLength in
            // Fail-closed in three parts: non-nil context + buffer, success
            // result, sane length. Never dereference on error.
            guard let ctx, result == kIOReturnSuccess, report != nil, reportLength > 0 else { return }
            let svc = Unmanaged<HIDBridge>.fromOpaque(ctx).takeUnretainedValue().service
            let clamped = min(Int(reportLength), 16)
            let bytes = Array(UnsafeBufferPointer(start: report, count: clamped))
            DispatchQueue.main.async { svc.handleRawReport(bytes, reportID: UInt8(truncatingIfNeeded: reportID), result: result) }
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        dbg("HID manager open result 0x%08x", openResult)
        manager = mgr

        // Devices already present may also be announced via the matching
        // callback when the run loop turns; probe once synchronously too.
        if let devices = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> {
            dbg("HID startup probe found %d device(s)", devices.count)
            if let first = devices.first {
                adopt(first, result: kIOReturnSuccess)
            }
        }
    }

    private func handleDeviceAnnounced(_ device: IOHIDDevice, result: IOReturn) {
        dbg("HID device announced result=0x%08x", result)
        adopt(device, result: result)
    }

    private func handleDeviceRemoved(_ device: IOHIDDevice, result: IOReturn) {
        if device === self.device {
            dbg("HID device removed result=0x%08x", result)
            self.device = nil
            isConnected = false
            onDeviceDisconnected?()
        }
    }

    private func adopt(_ dev: IOHIDDevice, result: IOReturn) {
        guard result == kIOReturnSuccess else {
            dbg("HID announce non-success result=0x%08x (ignored)", result)
            return
        }
        let openResult = IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        dbg("HID device open result 0x%08x", openResult)
        guard openResult == kIOReturnSuccess else {
            dbg("HID device open failed 0x%08x (writes will surface errors)", openResult)
            return
        }
        if let old = device, old !== dev {
            IOHIDDeviceClose(old, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        device = dev
        isConnected = true
        dbg("HID connected")
        onDeviceConnected?()
    }

    private func handleRawReport(_ bytes: [UInt8], reportID: UInt8, result: IOReturn) {
        guard result == kIOReturnSuccess else {
            dbg("HID input report non-success result=0x%08x len=%d", result, bytes.count)
            return
        }
        let normalized = Self.normalizeReport(bytes, reportID: reportID)
        let edge = PadEdge.decode(normalized)
        if edge == .none {
            suppressedIdleReports += 1
            // Idle reports arrive every ~506 ms; log a throttled heartbeat so
            // "no events" is distinguishable from "no input path at all".
            if Date().timeIntervalSince(lastReportLogAt) >= 5 {
                dbg("HID idle reports flowing (last 5s suppressed=%d, latest=%@)", suppressedIdleReports, Self.hex(normalized))
                suppressedIdleReports = 0
                lastReportLogAt = Date()
            }
        } else {
            dbg("HID report edge=%@ bytes=%@", String(describing: edge), Self.hex(normalized))
            lastReportLogAt = Date()
        }
        onReport?(normalized)
    }

    /// Raw callbacks may deliver either [reportID, ...payload] or payload
    /// only, depending on the device/driver. The spike's hidapi path always
    /// saw 8 payload bytes with touch at [3]. Normalize so index 3 is the
    /// touch byte in both shapes: if the buffer's [3] decodes to nothing but
    /// [4] is a valid touch code, it arrived with a leading reportID.
    static func normalizeReport(_ bytes: [UInt8], reportID: UInt8) -> [UInt8] {
        if bytes.count >= 5, bytes.first == reportID,
           PadEdge.decode(bytes) == .none,
           [1, 2, 4].contains(bytes[4]) {
            return Array(bytes.dropFirst())
        }
        return bytes
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    /// Write one LED report. Input is the internal [reportID, byte] shape;
    /// on the wire we send reportID 0 and the payload ONLY (drop byte 0).
    /// Live probe 2026-12-25 (3 variants, visual confirmation): only the
    /// payload-only form lit the LED (purple test byte); the full-buffer
    /// form delivered color 0x00 (off) to the firmware while the OS
    /// reported success (SetReportCnt climbed, ErrCnt stayed 0). This is
    /// the hidapi convention for devices without numbered output reports.
    @discardableResult
    func writeReport(_ report: [UInt8]) -> Bool {
        guard let device, report.count >= 2 else {
            dbg("HID write skipped (connected=%@ report=%@)", isConnected.description, Self.hex(report))
            return false
        }
        let payload = Array(report.dropFirst())
        let result = payload.withUnsafeBufferPointer { buf in
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]),
                                 buf.baseAddress!, CFIndex(payload.count))
        }
        if result != kIOReturnSuccess {
            dbg("HID SetReport FAILED result=0x%08x report=%@", result, Self.hex(report))
            return false
        }
        dbg("HID SetReport ok report=%@", Self.hex(report))
        return true
    }
}

/// Retained bridge so C callbacks can recover the Swift service.
final class HIDBridge {
    let service: HIDService
    init(service: HIDService) { self.service = service }
}
