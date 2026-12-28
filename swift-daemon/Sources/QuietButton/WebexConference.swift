import ApplicationServices
import Foundation
import QuietButtonCore

/// Webex via the shared AX engine. Primary signal: the `callControl_audio`
/// button title (action-naming: `Unmute` ⇔ muted), measured 14/14 flips,
/// persistent across stage/floating/share windows, no ~1 s lag. Element
/// pointers churn every poll, so the button is re-found by identifier on
/// every measurement — no retained refs, no zombie class. Delivery needs
/// the HID-source recipe (nil-source posts do not land in Webex).
@MainActor
final class WebexConference: AXConferenceEngine {
    static let bundleID = "Cisco-Systems.Spark"

    /// Meeting windows that can carry controls: the popped-out stage and
    /// the floating surfaces (multitasking window, share control panel).
    /// The main `main_window` never carries `callControl_audio`.
    static let meetingWindowIdentifiers: Set<String> = ["PopOutWindow", "FloatingMediaWindow"]
    static let audioButtonIdentifier = "callControl_audio"

    init(muteShortcut: KeyShortcut = .webexMuteDefault, isEnabled: @escaping () -> Bool = { true }) {
        super.init(id: "webex", bundleIDs: [Self.bundleID], muteShortcut: muteShortcut, isEnabled: isEnabled)
    }

    override func measureSignal() -> SignalReading {
        guard let app = resolveAppElement() else { return .noMeetingWindow }
        guard let children = arrayAttribute(app, kAXChildrenAttribute) else { return .noMeetingWindow }
        var titles: [String?] = []
        var sawMeetingWindow = false
        for window in children
        where stringAttribute(window, kAXRoleAttribute) == kAXWindowRole
            && Self.meetingWindowIdentifiers.contains(stringAttribute(window, kAXIdentifierAttribute) ?? "") {
            sawMeetingWindow = true
            for button in elementsWithIdentifier(window, Self.audioButtonIdentifier) {
                titles.append(stringAttribute(button, kAXTitleAttribute))
            }
        }
        guard sawMeetingWindow else { return .noMeetingWindow }
        guard !titles.isEmpty else { return .unparsable }
        guard let muted = WebexSignals.fusedMuted(titles: titles) else {
            let lens = titles.map { $0?.count ?? -1 }
            dbg("Webex callControl_audio titles unparsable mutedTitles=%@ lens=%@", mutedTitles(titles).description, lens.description)
            return .unparsable
        }
        return .parsed(muted: muted)
    }

    /// HID-sourced events with a ~60 ms down→up gap — the only post form
    /// proven to land in Webex (both directions, ~115 ms convergence).
    override func postShortcut(to pid: pid_t) -> Bool {
        postKeyShortcut(to: pid, useHIDSource: true, downUpGapNanoseconds: 60_000_000)
    }

    private func mutedTitles(_ titles: [String?]) -> [Bool?] {
        titles.map { WebexSignals.audioButtonTitleMuted($0) }
    }
}
