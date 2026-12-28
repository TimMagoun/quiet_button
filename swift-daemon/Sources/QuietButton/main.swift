import AppKit
import ApplicationServices
import QuietButtonCore

// QuietButton: menu-bar daemon for the MuteMe USB-C button.
// Outside-meeting taps are no-ops; CoreAudio is never touched; quit
// mutes the conference app only, by measurement.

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
        // Safe-mute quit: measured, conference-app only.
        Task { @MainActor in
            await coordinator.prepareForQuit()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
