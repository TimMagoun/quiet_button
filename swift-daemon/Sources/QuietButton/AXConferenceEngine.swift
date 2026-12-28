import AppKit
import ApplicationServices
import Foundation
import QuietButtonCore

/// What one measurement found. `.noMeetingWindow` parses nothing because
/// no meeting window was resolved; `.unparsable` means a meeting window
/// exists but its signal did not parse — the caller keeps the window
/// (unverified) instead of adopting outside-meeting.
enum SignalReading {
    case noMeetingWindow
    case parsed(muted: Bool)
    case unparsable
}

/// App-agnostic AX machinery shared by every conference adapter: identity
/// revalidation, adaptive polling, and the direction-aware fail-closed
/// command gate. An adapter supplies only `measureSignal()` (its window
/// resolution + parse) and `actuateMute(currentMuted:)` (its delivery);
/// element caching strategy stays adapter-owned. An app that isn't
/// running reports `.outsideMeeting` without polling its tree.
@MainActor
class AXConferenceEngine: ConferenceApp {
    let id: String
    var onObservation: ((MeetingObservation) -> Void)?

    var muteShortcut: KeyShortcut

    private let bundleIDs: [String]

    private(set) var lastObservation: MeetingObservation = .outsideMeeting
    private var unconfirmedTargetMuted: Bool?
    private var pollTask: Task<Void, Never>?

    var appElement: AXUIElement?
    var appPID: pid_t = 0

    init(
        id: String,
        bundleIDs: [String],
        muteShortcut: KeyShortcut
    ) {
        self.id = id
        self.bundleIDs = bundleIDs
        self.muteShortcut = muteShortcut
    }

    /// Fresh measurement of this adapter's meeting signal. Pure read —
    /// no confirmation side effect (see `confirmIfMatching`).
    func measureSignal() -> SignalReading { .noMeetingWindow }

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
                    delay = self.isAppRunning ? 2_000_000_000 : 10_000_000_000
                }
                try? await Task.sleep(nanoseconds: delay)
            }
        }
    }

    /// Pure read: no confirmation side effect (see `confirmIfMatching`).
    /// An app that isn't running has no meeting — skip its AX tree.
    func measure() -> MeetingObservation {
        guard isAppRunning else {
            clearIdentity()
            return .outsideMeeting
        }
        switch measureSignal() {
        case .noMeetingWindow: return .outsideMeeting
        case .parsed(let muted): return .inMeeting(muted: muted)
        case .unparsable: return .unverified
        }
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
        let acted = actuateMute(currentMuted: fresh)
        if acted { unconfirmedTargetMuted = wantMuted }
        return acted
    }

    func resolveUnconfirmed(expectedTargetMuted: Bool?) {
        guard unconfirmedTargetMuted == expectedTargetMuted else { return }
        unconfirmedTargetMuted = nil
    }

    /// Deliver one toggle toward the opposite of `currentMuted`, which the
    /// caller just measured fresh. Returns true when an actuation was
    /// delivered; the coordinator re-measures to adopt the result. The
    /// adapter must re-verify its signal at actuation time — `currentMuted`
    /// can be stale by the time a multi-step actuation runs.
    @discardableResult
    func actuateMute(currentMuted: Bool) -> Bool {
        postMuteShortcut(to: appPID)
    }

    /// Post the configured mute shortcut to the app pid: nil-source
    /// events, back-to-back — the Zoom recipe. Webex ignores this form
    /// unfocused and overrides `actuateMute` instead.
    @discardableResult
    func postMuteShortcut(to pid: pid_t) -> Bool {
        let shortcut = muteShortcut
        guard shortcut.isValid else {
            dbg("refusing to post invalid %@ mute shortcut %@", id, shortcut.displayName)
            return false
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: false) else {
            dbg("%@ mute shortcut %@ could not be created", id, shortcut.displayName)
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

    // MARK: - Identity (revalidated on every use; pid reuse must not pass)

    /// Cheap running-app check (`NSRunningApplication` lookup, no AX
    /// messaging): false when no app for this adapter's bundle IDs is open.
    var isAppRunning: Bool { findAppPID() != nil }

    /// Resolve (once, then revalidate) the app element for this adapter's
    /// bundle IDs. Returns nil when the app is not running or the cached
    /// pid no longer belongs to the app.
    func resolveAppElement() -> AXUIElement? {
        if let appElement {
            var pidValue: pid_t = 0
            let pidOK = AXUIElementGetPid(appElement, &pidValue) == .success
                && pidValue == appPID && appPID != 0
                && cachedPIDIsApp(appPID)
            if pidOK { return appElement }
            clearIdentity()
        }
        guard let found = findAppPID() else {
            appPID = 0
            return nil
        }
        appPID = found
        appElement = AXUIElementCreateApplication(found)
        if let appElement {
            _ = AXUIElementSetMessagingTimeout(appElement, 1.0)
        }
        return appElement
    }

    func clearIdentity() {
        appElement = nil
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

    /// Bounded DFS collecting elements whose `AXIdentifier` matches, in
    /// walk order. Re-finding by identifier each call is the expected use
    /// for apps whose elements churn between polls.
    func elementsWithIdentifier(_ root: AXUIElement, _ identifier: String, maxNodes: Int = 6000) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var budget = maxNodes
        func rec(_ el: AXUIElement) {
            guard budget > 0 else { return }
            budget -= 1
            if stringAttribute(el, kAXIdentifierAttribute) == identifier {
                found.append(el)
            }
            for kid in arrayAttribute(el, kAXChildrenAttribute) ?? [] {
                rec(kid)
            }
        }
        rec(root)
        return found
    }
}
