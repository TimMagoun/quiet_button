import AppKit
import ApplicationServices
import Foundation
import QuietButtonCore

public enum ZoomObservation: Equatable {
    case outsideMeeting
    case inMeeting(muted: Bool)
}

/// Zoom state access (handoff §2 + A/B investigation):
/// - AXObserver delivers nothing in Zoom 7.3.0 (93366) -> adaptive polling.
/// - ONE signal: tab-group AXDescription ("<name>, Computer audio
///   muted|unmuted"; mini player appends ", Video on|off"), exact-segment
///   parse (ZoomSignals.tabGroupMuted). The audio-button signal is
///   deliberately NOT retained/pressed: Zoom materializes the toolbar
///   button only while the mouse is in the meeting window, its
///   description names the ACTION (not current state), lags the tab by
///   ~1.0 s after every toggle, and a retained ref keeps answering with
///   last-known values after teardown (probe-e1, 2026-12-26). Gating
///   AXPress on that signal caused the toolbar-visible freeze and the
///   rapid-double-tap collapse while hovered. ZoomSignals keeps the
///   button semantics as documentation of why it is not used.
/// - Toggle delivery: the configured mute shortcut (default Cmd+Shift+A,
///   Zoom's factory binding) synthesized via CGEventPostToPid to the
///   Zoom pid, always. Correctness comes from fresh tab re-measurement
///   immediately before posting (see commandToggle), never from blind
///   keystrokes.
/// All AX elements are retained for their lifetime; pid/elements re-resolved
/// on Zoom restart (borrowed refs SIGTRAP'd the spike).
@MainActor
final class ZoomService {
    var onObservation: ((ZoomObservation) -> Void)?

    /// Shortcut posted to Zoom on toggle. Set from the persisted config at
    /// startup and on every settings edit; defaults to Zoom's factory
    /// Cmd+Shift+A. Guarded by `isValid` at post time (fail-closed).
    var muteShortcut: KeyShortcut = .zoomMuteDefault

    private(set) var lastObservation: ZoomObservation = .outsideMeeting

    /// Target (muted?) of the last issued toggle not yet confirmed by a
    /// measured read. New commands in the opposite direction are refused
    /// while this is set (TOCTOU double-toggle guard).
    private var unconfirmedTargetMuted: Bool?

    private var pollTask: Task<Void, Never>?
    private var appElement: AXUIElement?
    private var windowElement: AXUIElement?
    private var tabGroupElement: AXUIElement?
    private var zoomPID: pid_t = 0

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
                case .inMeeting: delay = 250_000_000        // 250 ms proven in spike
                case .outsideMeeting:
                    delay = self.zoomPID != 0 ? 2_000_000_000 : 10_000_000_000 // Zoom-idle / Zoom-absent
                }
                try? await Task.sleep(nanoseconds: delay)
            }
        }
    }

    /// Current measured state. Re-resolves elements whenever needed.
    func readState() -> ZoomObservation {
        guard resolveElements(lineagePID: ProcessInfo.processInfo.processIdentifier) else {
            return .outsideMeeting
        }
        guard let tabDesc = stringAttribute(tabGroupElement, kAXDescriptionAttribute) else {
            return .outsideMeeting
        }
        let mutedOpt = ZoomSignals.tabGroupMuted(tabDesc)
        guard let muted = mutedOpt else {
            // tabDesc embeds the user's display name ("<Name>, Computer audio
            // muted"). Never log any substring of it: emit only its length,
            // segment count, and whether any whole comma segment exactly
            // matches a known non-PII audio phrase (allowlist). A future
            // Zoom format change surfaces as phraseSegment=false without
            // leaking the name into the log file.
            let segments = tabDesc.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let phraseSegment = segments.contains { $0 == "computer audio muted" || $0 == "computer audio unmuted" }
            dbg("Zoom tab-group description unparsable len=%d segs=%d phraseSegment=%@",
                tabDesc.count, segments.count, phraseSegment.description)
            return .outsideMeeting
        }

        // A measured read that matches the pending command confirms it.
        if let pending = unconfirmedTargetMuted, pending == muted {
            unconfirmedTargetMuted = nil
        }

        return .inMeeting(muted: muted)
    }

    /// One measured read-back used after commanding a toggle.
    func measureMuted() -> Bool? {
        switch readState() {
        case .inMeeting(let muted): return muted
        case .outsideMeeting: return nil
        }
    }

    /// Command Zoom toward `live`. Direction-aware and fail-closed (mic
    /// privacy): re-reads measured state immediately before acting and
    /// no-ops at target — a blind toggle could unmute on quit (Q25) or
    /// double-toggle on a raced tap. Refuses while a prior toggle toward
    /// the opposite state is still unconfirmed. Delivery is ALWAYS the
    /// pid-posted configured shortcut (default Cmd+Shift+A), gated on a fresh tab-group
    /// re-measure still showing current != target at post time. (No
    /// AXPress: the button element's presence depends on mouse-hover
    /// materialization and its description lags the tab by ~1 s —
    /// probe-e1, 2026-12-26. The tab signal alone is the measurement.)
    /// Returns true if an action ran.
    @discardableResult
    func commandToggle(live: Bool) -> Bool {
        guard let current = measureMuted() else { return false }
        let wantMuted = !live
        guard current != wantMuted else { return false } // already there: never blind-toggle

        if let pending = unconfirmedTargetMuted, current != pending {
            dbg("refusing Zoom command: prior toggle to muted=%@ unconfirmed (measured muted=%@)",
                pending.description, current.description)
            return false
        }
        unconfirmedTargetMuted = nil // reached here: confirmed above or none pending

        _ = resolveElements(lineagePID: ProcessInfo.processInfo.processIdentifier)

        // Shortcut delivery (the only mechanism): fresh authoritative
        // tab-group re-measure immediately before posting. If the fresh
        // read already shows the target state, no-op — never post a
        // blind toggle.
        guard let fresh = measureMuted(), fresh != wantMuted else { return false }
        guard zoomPID != 0 else { return false }
        let posted = postMuteShortcut(to: zoomPID)
        if posted { unconfirmedTargetMuted = wantMuted }
        return posted
    }

    private func postMuteShortcut(to pid: pid_t) -> Bool {
        // Fail-closed on the configured value: a modifier-less or corrupt
        // shortcut must never post stray keystrokes into the meeting.
        let shortcut = muteShortcut
        guard shortcut.isValid,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: false) else {
            dbg("refusing to post invalid Zoom mute shortcut %@", shortcut.displayName)
            return false
        }
        var flags: CGEventFlags = []
        if shortcut.control { flags.insert(.maskControl) }
        if shortcut.option { flags.insert(.maskAlternate) }
        if shortcut.shift { flags.insert(.maskShift) }
        if shortcut.command { flags.insert(.maskCommand) }
        down.flags = flags
        up.flags = flags
        dbg("posting Zoom mute shortcut %@ to pid %d", shortcut.displayName, pid)
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    // MARK: - Element resolution (retained refs)

    private func resolveElements(lineagePID: pid_t) -> Bool {
        if let appElement {
            // Cached path: AXUIElementGetPid success alone is NOT proof the
            // pid still belongs to Zoom (pid reuse after Zoom exit). Revalidate
            // against NSRunningApplication + bundle ID before trusting the
            // cache for actions; on mismatch, drop everything and re-find.
            var pidValue: pid_t = 0
            let pidOK = AXUIElementGetPid(appElement, &pidValue) == .success
                && pidValue == zoomPID && zoomPID != 0
                && cachedPIDIsZoom(zoomPID)
            if pidOK, windowElement != nil, tabGroupElement != nil {
                // Liveness probe (stage-2 wedge fix, 2026-12-25): a cache
                // taken while Zoom was mid-restart can hold dead element
                // refs whose pid still validates — attribute reads then
                // fail forever and every poll reports .outsideMeeting.
                // Probe the tab element's description; if unreadable, the
                // cache is stale: drop window/tab and re-resolve below
                // against the (still valid) app element.
                if stringAttribute(tabGroupElement, kAXDescriptionAttribute) != nil {
                    return true
                }
                dbg("Zoom element cache stale (tab unreadable); re-resolving subtree")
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
        if zoomPID != 0, appElement != nil {
            pid = zoomPID
        } else {
            guard let found = findZoomPID() else {
                zoomPID = 0
                return false
            }
            pid = found
            zoomPID = pid
            appElement = AXUIElementCreateApplication(pid)
            // Bound every AX round-trip (security review, CWE-400): a
            // wedged Zoom must not stall the main actor for AX's default
            // timeouts. 1 s is generous vs. the ~ms attribute reads.
            if let appElement {
                _ = AXUIElementSetMessagingTimeout(appElement, 1.0)
            }
        }
        guard let app = appElement else { return false }

        guard let children = arrayAttribute(app, kAXChildrenAttribute) else { return false }
        // Meeting windows, in preference order: the full "Zoom Meeting"
        // window, then the mini player (minimized meeting view). The mini
        // window's AXTitle is "" (Observed 2026-12-26, 240x135 —
        // capture/mini-player-2026-12-25/); an empty title alone is NOT
        // enough (other Zoom windows can be untitled), so a mini candidate
        // is accepted only when its tab-group description parses as an
        // audio state via ZoomSignals.tabGroupMuted. Preferring the full
        // window keeps one resolution path when both exist (they don't:
        // Zoom shows one or the other).
        var miniWindow: AXUIElement?
        var miniTab: AXUIElement?
        for child in children {
            guard stringAttribute(child, kAXRoleAttribute) == kAXWindowRole else { continue }
            let title = stringAttribute(child, kAXTitleAttribute)
            let isMeetingTitle = title == "Zoom Meeting"
            let isMiniCandidate = (title == nil || title == "")
            guard isMeetingTitle || isMiniCandidate else { continue }
            // Strong Swift references hold these elements for their lifetime
            // (the spike's borrowed-ref SIGTRAP lesson; ARC manages the CF refs).
            guard let kids = arrayAttribute(child, kAXChildrenAttribute) else { continue }
            let tab = kids.first { stringAttribute($0, kAXRoleAttribute) == kAXTabGroupRole }
            guard let tab else { continue }
            if isMeetingTitle {
                windowElement = child
                tabGroupElement = tab
                return true
            }
            // Mini candidate: keep the first one whose tab parses; a later
            // candidate is checked only if this one doesn't.
            if miniTab == nil,
               ZoomSignals.tabGroupMuted(stringAttribute(tab, kAXDescriptionAttribute)) != nil {
                miniWindow = child
                miniTab = tab
            }
        }
        if let miniWindow, let miniTab {
            windowElement = miniWindow
            tabGroupElement = miniTab
            return true
        }
        return false
    }

    private func clearElements() {
        appElement = nil; windowElement = nil; tabGroupElement = nil
        zoomPID = 0
    }

    /// Bundle IDs Zoom has shipped under. Identity is anchored here — never
    /// a display-name substring, since AX actions and CGEvents are posted
    /// to whatever pid this returns.
    private static let zoomBundleIDs = ["us.zoom.xos", "us.zoom.Zoom"]

    /// True iff pid is currently a running app whose bundle ID is Zoom's.
    private func cachedPIDIsZoom(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let bundleID = app.bundleIdentifier else { return false }
        return Self.zoomBundleIDs.contains(bundleID)
    }

    /// Called by the coordinator after a command attempt settles (matched,
    /// diverged, or failed to measure) so the unconfirmed-target gate never
    /// wedges permanently. Compare-and-clear (security review): only drops
    /// the pending target if it is still the one this command issued — a
    /// nested replayed command may have installed a newer pending target,
    /// which must survive the outer command's cleanup.
    func resolveUnconfirmed(expectedTargetMuted: Bool?) {
        guard unconfirmedTargetMuted == expectedTargetMuted else { return }
        unconfirmedTargetMuted = nil
    }

    private func findZoomPID() -> pid_t? {
        for bundleID in Self.zoomBundleIDs {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                return app.processIdentifier
            }
        }
        return nil
    }

    // MARK: - AX helpers (retain children, per spike lesson)

    private func stringAttribute(_ element: AXUIElement?, _ name: String) -> String? {
        guard let element else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let v = value else { return nil }
        return (v as? String)
    }

    private func arrayAttribute(_ element: AXUIElement?, _ name: String) -> [AXUIElement]? {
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
            result.append(el) // strong ref in the result array holds it (ARC)
        }
        return result
    }
}
