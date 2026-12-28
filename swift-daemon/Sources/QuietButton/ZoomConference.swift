import ApplicationServices
import Foundation
import QuietButtonCore

/// Zoom via the shared AX engine. The tab-group description is the only
/// signal: the audio button materializes on hover, names the action, and
/// lags the tab by ~1 s, so it is never gated on or pressed. The window
/// and tab refs are retained and liveness-probed; a dead tab forces
/// re-resolution against the revalidated app element.
@MainActor
final class ZoomConference: AXConferenceEngine {
    static let bundleIDs = ["us.zoom.xos", "us.zoom.Zoom"]

    private var windowElement: AXUIElement?
    private var tabGroupElement: AXUIElement?

    init(muteShortcut: KeyShortcut = .zoomMuteDefault, isEnabled: @escaping () -> Bool = { true }) {
        super.init(id: "zoom", bundleIDs: Self.bundleIDs, muteShortcut: muteShortcut, isEnabled: isEnabled)
    }

    override func measureSignal() -> SignalReading {
        guard resolveElements() else { return .noMeetingWindow }
        guard let desc = stringAttribute(tabGroupElement, kAXDescriptionAttribute) else {
            return .noMeetingWindow
        }
        guard let muted = ZoomSignals.tabGroupMuted(desc) else {
            let segCount = desc.split(separator: ",", omittingEmptySubsequences: false).count
            dbg("Zoom tab-group description unparsable len=%d segs=%d phraseSegment=false", desc.count, segCount)
            return .unparsable
        }
        return .parsed(muted: muted)
    }

    override func clearIdentity() {
        super.clearIdentity()
        windowElement = nil
        tabGroupElement = nil
    }

    // MARK: - Retained-ref resolution with liveness probe

    private func resolveElements() -> Bool {
        if appElement != nil {
            if resolveAppElement() != nil, windowElement != nil, tabGroupElement != nil {
                if stringAttribute(tabGroupElement, kAXDescriptionAttribute) != nil {
                    return true
                }
                dbg("zoom element cache stale (tab unreadable); re-resolving subtree")
            }
            windowElement = nil
            tabGroupElement = nil
        }
        guard let app = resolveAppElement() else { return false }
        return resolveMeetingWindow(in: app)
    }

    private func resolveMeetingWindow(in app: AXUIElement) -> Bool {
        guard let children = arrayAttribute(app, kAXChildrenAttribute) else { return false }
        var miniWindow: AXUIElement?
        var miniTab: AXUIElement?
        for child in children {
            guard stringAttribute(child, kAXRoleAttribute) == kAXWindowRole else { continue }
            let title = stringAttribute(child, kAXTitleAttribute)
            let isMeetingTitle = title == "Zoom Meeting"
            let isMiniCandidate = title == nil || title == ""
            guard isMeetingTitle || isMiniCandidate else { continue }
            guard let kids = arrayAttribute(child, kAXChildrenAttribute) else { continue }
            let tab = kids.first { stringAttribute($0, kAXRoleAttribute) == kAXTabGroupRole }
            guard let tab else { continue }
            if isMeetingTitle {
                windowElement = child
                tabGroupElement = tab
                return true
            }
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
}
