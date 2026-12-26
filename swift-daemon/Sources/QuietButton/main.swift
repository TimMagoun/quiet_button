import AppKit
import ApplicationServices
import QuietButtonCore

// QuietButton: native menu-bar daemon for the USB-C mute button + Zoom.
// Entry point wires MenuBarUI <-> DaemonCoordinator (HID, LED, Zoom poll).
// Grounded behavior (grilling decisions): outside-meeting taps are no-ops
// (Q15/Q17), CoreAudio untouched (Q18/Q26), quit mutes Zoom-only (Q25).

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // LSUIElement menu-bar app: no Dock icon

let delegate = AppDelegate()
app.delegate = delegate
app.run()

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?
    private var coordinator: DaemonCoordinator?
    private var quitPrepared = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let trusted = AXIsProcessTrustedWithOptions(nil)
        dbg("AX trusted=%@ — starting daemon (log: %@)", trusted.description, DebugLog.shared.logFilePath)

        let controller = MenuBarController()
        let coord = DaemonCoordinator(config: controller.config)
        controller.onConfigChanged = { [weak coord] cfg in
            Task { await coord?.configUpdated(cfg) }
        }
        coord.onStatusChange = { [weak controller] text in
            controller?.daemonStatus = text
        }
        coord.onDisplayChange = { [weak controller] state in
            controller?.applyDisplayState(state)
        }
        controller.install()
        coord.start()

        menuBarController = controller
        coordinator = coord
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator, !quitPrepared else { return .terminateNow }
        quitPrepared = true
        // Safe-mute quit (Q25): Zoom-first, measured. CoreAudio never touched (Q18).
        Task { @MainActor in
            await coordinator.prepareForQuit()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
