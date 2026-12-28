import AppKit
import ApplicationServices
import Foundation
import QuietButtonCore

/// Zoom via the shared AX engine. The tab-group description is the only
/// signal: the audio button materializes on hover, names the action, and
/// lags the tab by ~1 s, so it is never gated on or pressed.
@MainActor
final class ZoomConference: AXConferenceEngine {
    static let bundleIDs = ["us.zoom.xos", "us.zoom.Zoom"]

    init(muteShortcut: KeyShortcut = .zoomMuteDefault, isEnabled: @escaping () -> Bool = { true }) {
        super.init(
            id: "zoom",
            bundleIDs: Self.bundleIDs,
            muteShortcut: muteShortcut,
            isEnabled: isEnabled,
            resolveMeeting: { engine, app, _ in
                guard let children = engine.arrayAttribute(app, kAXChildrenAttribute) else { return false }
                var miniWindow: AXUIElement?
                var miniTab: AXUIElement?
                for child in children {
                    guard engine.stringAttribute(child, kAXRoleAttribute) == kAXWindowRole else { continue }
                    let title = engine.stringAttribute(child, kAXTitleAttribute)
                    let isMeetingTitle = title == "Zoom Meeting"
                    let isMiniCandidate = title == nil || title == ""
                    guard isMeetingTitle || isMiniCandidate else { continue }
                    guard let kids = engine.arrayAttribute(child, kAXChildrenAttribute) else { continue }
                    let tab = kids.first { engine.stringAttribute($0, kAXRoleAttribute) == kAXTabGroupRole }
                    guard let tab else { continue }
                    if isMeetingTitle {
                        engine.windowElement = child
                        engine.tabGroupElement = tab
                        return true
                    }
                    if miniTab == nil,
                       ZoomSignals.tabGroupMuted(engine.stringAttribute(tab, kAXDescriptionAttribute)) != nil {
                        miniWindow = child
                        miniTab = tab
                    }
                }
                if let miniWindow, let miniTab {
                    engine.windowElement = miniWindow
                    engine.tabGroupElement = miniTab
                    return true
                }
                return false
            },
            parseSignal: { ZoomSignals.tabGroupMuted($0) },
            onUnparsable: { _, len, segCount in
                dbg("Zoom tab-group description unparsable len=%d segs=%d phraseSegment=false", len, segCount)
            }
        )
    }
}
