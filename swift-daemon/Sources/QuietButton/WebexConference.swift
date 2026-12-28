import ApplicationServices
import Foundation
import QuietButtonCore

/// Webex via the shared AX engine. Primary signal: the `callControl_audio`
/// button title (action-naming: `Unmute` ⇔ muted), measured 14/14 flips,
/// persistent across stage/floating/share windows, no ~1 s lag. Element
/// pointers churn every poll, so the button is re-found by identifier on
/// every measurement — no retained refs, no zombie class.
///
/// Actuation is `AXPress` on that button (E6 PASS 2026-12-28: landed both
/// directions unfocused, ~25 ms convergence). Pid-posting ⌘⇧M does not
/// land while Webex is unfocused — its global shortcut fires for real
/// key events, but synthetic pid-posted events reach only the window-local
/// handler and are ignored. A failed press fails closed: the coordinator
/// re-measures and adopts the measured state.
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

    /// AXPress the audio button only when every surface's title still
    /// fuses to `currentMuted` — the same agreement `measureSignal`
    /// requires — so a stale surface can't be pressed past a state
    /// change that already reached the target.
    override func actuateMute(currentMuted: Bool) -> Bool {
        pressAudioButton(expectingMuted: currentMuted)
    }

    private func pressAudioButton(expectingMuted: Bool) -> Bool {
        guard case .parsed(let muted) = measureSignal(), muted == expectingMuted else { return false }
        guard let app = resolveAppElement() else { return false }
        guard let children = arrayAttribute(app, kAXChildrenAttribute) else { return false }
        for windowIdent in ["PopOutWindow", "FloatingMediaWindow"] {
            for window in children
            where stringAttribute(window, kAXRoleAttribute) == kAXWindowRole
                && stringAttribute(window, kAXIdentifierAttribute) == windowIdent {
                for button in elementsWithIdentifier(window, Self.audioButtonIdentifier) {
                    guard WebexSignals.audioButtonTitleMuted(stringAttribute(button, kAXTitleAttribute)) == expectingMuted else { continue }
                    let err = AXUIElementPerformAction(button, kAXPressAction as CFString)
                    dbg("webex AXPress callControl_audio in %@ err=%d", windowIdent, err.rawValue)
                    if err == .success { return true }
                    // A churned-away element proves non-delivery; any other
                    // error may still have landed, so fail closed.
                    if err != .invalidUIElement { return false }
                }
            }
        }
        dbg("webex no callControl_audio verified at muted=%@", expectingMuted.description)
        return false
    }

    private func mutedTitles(_ titles: [String?]) -> [Bool?] {
        titles.map { WebexSignals.audioButtonTitleMuted($0) }
    }
}
