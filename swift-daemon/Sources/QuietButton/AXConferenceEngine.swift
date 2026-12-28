import AppKit
import ApplicationServices
import Foundation
import QuietButtonCore

/// App-agnostic AX machinery shared by every conference adapter:
/// identity revalidation, retained-ref cache with liveness probe,
/// adaptive polling, and the direction-aware fail-closed command gate.
/// Enabled apps report `disabled` instead of polling.
@MainActor
class AXConferenceEngine: ConferenceApp {
    let id: String
    var onObservation: ((MeetingObservation) -> Void)?

    var muteShortcut: KeyShortcut
    var isEnabled: () -> Bool

    private let bundleIDs: [String]
    private let resolveMeeting: (AXConferenceEngine, AXUIElement, pid_t) -> Bool
    private let parseSignal: (String) -> Bool?
    private let onUnparsable: (String, Int, Int) -> Void

    private(set) var lastObservation: MeetingObservation = .outsideMeeting
    private var unconfirmedTargetMuted: Bool?
    private var pollTask: Task<Void, Never>?
    var appElement: AXUIElement?
    var windowElement: AXUIElement?
    var tabGroupElement: AXUIElement?
    var appPID: pid_t = 0

    init(
        id: String,
        bundleIDs: [String],
        muteShortcut: KeyShortcut = .zoomMuteDefault,
        isEnabled: @escaping () -> Bool = { true },
        resolveMeeting: @escaping (AXConferenceEngine, AXUIElement, pid_t) -> Bool,
        parseSignal: @escaping (String) -> Bool?,
        onUnparsable: @escaping (String, Int, Int) -> Void = { _, _, _ in }
    ) {
        self.id = id
        self.bundleIDs = bundleIDs
        self.muteShortcut = muteShortcut
        self.isEnabled = isEnabled
        self.resolveMeeting = resolveMeeting
        self.parseSignal = parseSignal
        self.onUnparsable = onUnparsable
    }

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let obs = self.readState()
                if obs != self.lastObservation {
                    self.lastObservation = obs
                    self.onObservation?(obs)
                }
                let delay: UInt64
                switch obs {
                case .inMeeting, .unverified: delay = 250_000_000
                case .outsideMeeting:
                    delay = self.appPID != 0 ? 2_000_000_000 : 10_000_000_000
                }
                try? await Task.sleep(nanoseconds: delay)
            }
        }
    }

    /// Pure read: no confirmation side effect (see `confirmIfMatching`).
    func measure() -> MeetingObservation {
        guard isEnabled() else { return .outsideMeeting }
        guard resolveElements() else { return .outsideMeeting }
        guard let desc = stringAttribute(tabGroupElement, kAXDescriptionAttribute) else {
            return .outsideMeeting
        }
        guard let muted = parseSignal(desc) else {
            let segCount = desc.split(separator: ",", omittingEmptySubsequences: false).count
            onUnparsable(desc, desc.count, segCount)
            return .unverified
        }
        return .inMeeting(muted: muted)
    }

    func readState() -> MeetingObservation { measure() }

    func measureMuted() -> Bool? { measure().muted }

    func confirmIfMatching(_ muted: Bool) {
        if let pending = unconfirmedTargetMuted, pending == muted {
            unconfirmedTargetMuted = nil
        }
    }

    @discardableResult
    func commandMute(live: Bool) -> Bool {
        guard isEnabled() else { return false }
        guard let current = measureMuted() else { return false }
        let wantMuted = !live
        guard current != wantMuted else { return false }
        if let pending = unconfirmedTargetMuted, current != pending {
            dbg("refusing %@ command: prior toggle to muted=%@ unconfirmed (measured muted=%@)",
                id, pending.description, current.description)
            return false
        }
        unconfirmedTargetMuted = nil
        guard let fresh = measureMuted(), fresh != wantMuted else { return false }
        guard appPID != 0 else { return false }
        let posted = postMuteShortcut(to: appPID)
        if posted { unconfirmedTargetMuted = wantMuted }
        return posted
    }

    @discardableResult
    func commandToggle(live: Bool) -> Bool { commandMute(live: live) }

    func resolveUnconfirmed(expectedTargetMuted: Bool?) {
        guard unconfirmedTargetMuted == expectedTargetMuted else { return }
        unconfirmedTargetMuted = nil
    }

    private func postMuteShortcut(to pid: pid_t) -> Bool {
        let shortcut = muteShortcut
        guard shortcut.isValid,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: false) else {
            dbg("refusing to post invalid %@ mute shortcut %@", id, shortcut.displayName)
            return false
        }
        var flags: CGEventFlags = []
        if shortcut.control { flags.insert(.maskControl) }
        if shortcut.option { flags.insert(.maskAlternate) }
        if shortcut.shift { flags.insert(.maskShift) }
        if shortcut.command { flags.insert(.maskCommand) }
        down.flags = flags
        up.flags = flags
        dbg("posting %@ mute shortcut %@ to pid %d", id, shortcut.displayName, pid)
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    // MARK: - Element resolution (retained refs)

    func resolveElements() -> Bool {
        if let appElement {
            var pidValue: pid_t = 0
            let pidOK = AXUIElementGetPid(appElement, &pidValue) == .success
                && pidValue == appPID && appPID != 0
                && cachedPIDIsApp(appPID)
            if pidOK, windowElement != nil, tabGroupElement != nil {
                if stringAttribute(tabGroupElement, kAXDescriptionAttribute) != nil {
                    return true
                }
                dbg("%@ element cache stale (tab unreadable); re-resolving subtree", id)
                windowElement = nil
                tabGroupElement = nil
            } else {
                windowElement = nil
                tabGroupElement = nil
                if !pidOK {
                    clearElements()
                }
            }
        }

        let pid: pid_t
        if appPID != 0, appElement != nil {
            pid = appPID
        } else {
            guard let found = findAppPID() else {
                appPID = 0
                return false
            }
            pid = found
            appPID = pid
            appElement = AXUIElementCreateApplication(pid)
            if let appElement {
                _ = AXUIElementSetMessagingTimeout(appElement, 1.0)
            }
        }
        guard let app = appElement else { return false }
        return resolveMeeting(self, app, pid)
    }

    func clearElements() {
        appElement = nil
        windowElement = nil
        tabGroupElement = nil
        appPID = 0
    }

    func cachePIDIsApp(_ pid: pid_t) -> Bool { cachedPIDIsApp(pid) }

    private func cachedPIDIsApp(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let bundleID = app.bundleIdentifier else { return false }
        return bundleIDs.contains(bundleID)
    }

    private func findAppPID() -> pid_t? {
        for bundleID in bundleIDs {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                return app.processIdentifier
            }
        }
        return nil
    }

    // MARK: - AX helpers (retain children)

    func stringAttribute(_ element: AXUIElement?, _ name: String) -> String? {
        guard let element else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let v = value else { return nil }
        return (v as? String)
    }

    func arrayAttribute(_ element: AXUIElement?, _ name: String) -> [AXUIElement]? {
        guard let element else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let v = value else { return nil }
        guard CFGetTypeID(v) == CFArrayGetTypeID() else { return nil }
        let array = unsafeBitCast(v, to: CFArray.self)
        let count = CFArrayGetCount(array)
        var result: [AXUIElement] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            guard let ptr = CFArrayGetValueAtIndex(array, i) else { continue }
            let el = Unmanaged<AXUIElement>.fromOpaque(ptr).takeUnretainedValue()
            result.append(el)
        }
        return result
    }
}
