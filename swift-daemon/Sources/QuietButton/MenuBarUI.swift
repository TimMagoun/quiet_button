import AppKit
import ApplicationServices
import QuietButtonCore
import ServiceManagement
import SwiftUI

private enum AccessibilityTrust {
    static func isTrusted() -> Bool {
        AXIsProcessTrustedWithOptions(nil)
    }

    static func requestPrompt() {
        let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

private extension LEDColor {
    var displayName: String {
        switch self {
        case .off: return "Off"
        case .red: return "Red"
        case .green: return "Green"
        case .yellow: return "Yellow"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .cyan: return "Cyan"
        case .white: return "White"
        }
    }

    /// AppKit color matching the pad LED color.
    var nsColor: NSColor {
        switch self {
        case .off: return .secondaryLabelColor
        case .red: return .systemRed
        case .green: return .systemGreen
        case .yellow: return .systemYellow
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .cyan: return .systemCyan
        case .white: return .labelColor
        }
    }
}

private extension LEDEffect {
    var displayName: String {
        switch self {
        case .bright: return "Bright"
        case .dim: return "Dim"
        case .fastPulse: return "Fast pulse"
        case .slowPulse: return "Slow pulse"
        }
    }
}

private extension InteractionMode {
    var displayName: String {
        switch self {
        case .toggle: return "Toggle"
        case .pressToTalk: return "Press-to-talk"
        }
    }
}

/// Owns the menu-bar status item, its `NSMenu`, and the Settings window.
/// The status icon mirrors the pad button: tinted with the active LED
/// preset's color in a meeting, amber with a "!" on divergence, plain
/// template icon outside a meeting.
enum SettingsTab: String, CaseIterable {
    case settings = "Settings"
    case debug = "Debug"
}

// MARK: - Status-icon painting helpers

private extension NSImage {
    /// Non-template symbol copy tinted with `color`, baked under
    /// `appearance` so dynamic colors resolve for the menu bar.
    func copyForTint(_ color: NSColor, appearance: NSAppearance?) -> NSImage? {
        let out = NSImage(size: size)
        let imgSize = size
        let paint = {
            out.lockFocus()
            self.draw(at: .zero, from: NSRect(origin: .zero, size: imgSize), operation: .sourceOver, fraction: 1.0)
            // .sourceAtop fills only where the glyph is opaque.
            color.setFill()
            NSRect(origin: .zero, size: imgSize).fill(using: .sourceAtop)
            out.unlockFocus()
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance { paint() }
        } else {
            paint()
        }
        out.isTemplate = false
        return out
    }

    /// Amber circle + "!" badge, bottom-right, sized relative to the
    /// glyph and outlined in `labelColor` for both appearances.
    func drawingWarningBadge(appearance: NSAppearance?) -> NSImage? {
        let glyph = max(size.width, size.height) * 0.62
        let badgeDiameter = glyph * 0.42
        let out = NSImage(size: size)
        let imgSize = size
        let paint = {
            out.lockFocus()
            self.draw(at: .zero, from: NSRect(origin: .zero, size: imgSize), operation: .sourceOver, fraction: 1.0)
            let badgeRect = NSRect(
                x: imgSize.width / 2 + glyph / 2 - badgeDiameter * 0.82,
                y: imgSize.height / 2 - glyph / 2 - badgeDiameter * 0.18,
                width: badgeDiameter,
                height: badgeDiameter
            )
            let outlinePath = NSBezierPath(ovalIn: badgeRect.insetBy(
                dx: -badgeDiameter * 0.07, dy: -badgeDiameter * 0.07))
            NSColor.labelColor.setFill()
            outlinePath.fill()
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: badgeRect).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: badgeDiameter * 0.72, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let text = "!" as NSString
            let textSize = text.size(withAttributes: attrs)
            text.draw(
                at: NSPoint(
                    x: badgeRect.midX - textSize.width / 2,
                    y: badgeRect.midY - textSize.height / 2
                ),
                withAttributes: attrs
            )
            out.unlockFocus()
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance { paint() }
        } else {
            paint()
        }
        out.isTemplate = false
        return out
    }
}

/// NSButton recorder: Esc cancels, any other valid combo is recorded.
private struct ShortcutRecorderButton: NSViewRepresentable {
    @ObservedObject var controller: MenuBarController
    var appID: String

    func makeNSView(context: Context) -> ShortcutRecorderNSButton {
        let button = ShortcutRecorderNSButton()
        button.controller = controller
        button.appID = appID
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.title = controller.config.shortcut(for: appID).displayName
        button.target = button
        button.action = #selector(ShortcutRecorderNSButton.beginRecording)
        return button
    }

    func updateNSView(_ nsView: ShortcutRecorderNSButton, context: Context) {
        nsView.controller = controller
        nsView.syncTitle()
    }
}

private final class ShortcutRecorderNSButton: NSButton {
    weak var controller: MenuBarController?
    var appID: String = "zoom"

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    @objc func beginRecording() {
        guard let controller else { return }
        controller.isRecordingShortcut = true
        window?.makeFirstResponder(self)
        syncTitle()
    }

    func syncTitle() {
        guard let controller else { return }
        title = controller.isRecordingShortcut
            ? "Press shortcut… (Esc to cancel)"
            : controller.config.shortcut(for: appID).displayName
    }

    override func keyDown(with event: NSEvent) {
        guard let controller, controller.isRecordingShortcut else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 { // Escape (virtual key code 53)
            controller.finishRecordingShortcut(with: nil, for: appID)
            syncTitle()
            return
        }
        // Require a real key with ⌘/⌃/⌥.
        let flags = event.modifierFlags
        let hasRequiredModifier = flags.contains(.command)
            || flags.contains(.control)
            || flags.contains(.option)
        guard hasRequiredModifier else {
            controller.finishRecordingShortcut(with: nil, for: appID)
            syncTitle()
            return
        }
        let shortcut = KeyShortcut(
            keyCode: event.keyCode,
            control: flags.contains(.control),
            option: flags.contains(.option),
            shift: flags.contains(.shift),
            command: flags.contains(.command)
        )
        controller.finishRecordingShortcut(with: shortcut, for: appID)
        syncTitle()
    }

    override func resignFirstResponder() -> Bool {
        if let controller, controller.isRecordingShortcut {
            controller.finishRecordingShortcut(with: nil, for: appID)
            syncTitle()
        }
        return super.resignFirstResponder()
    }
}

@MainActor
final class MenuBarController: NSObject, ObservableObject, NSMenuDelegate {
    @Published var config: DaemonConfig {
        didSet { persistConfigAfterUserEdit() }
    }
    @Published private(set) var isAccessibilityTrusted: Bool
    /// Live daemon status text.
    @Published var daemonStatus: String = "Starting…"
    /// Latest coordinator snapshot driving the status icon.
    @Published private(set) var displayState: DisplayState?
    /// True while the shortcut recorder is armed.
    @Published var isRecordingShortcut = false
    @Published var selectedTab: SettingsTab = .settings

    private let store = ConfigStore()
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var appearanceObserver: NSObjectProtocol?
    private var synchronizingLaunchItem = false

    override init() {
        let loaded = store.load()
        config = loaded.config
        if let warning = loaded.warning {
            dbg("%@", warning)
        }
        isAccessibilityTrusted = AccessibilityTrust.isTrusted()
        super.init()
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "QuietButtonStatusItem"
        if let button = item.button {
            button.toolTip = "QuietButton"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        refreshStatusIcon()
        // Repaint the baked icon on appearance change. Observe the
        // button (not NSApp): its effective appearance is what the
        // menu bar uses and does not track NSApp's 1:1.
        if let button = item.button {
            appearanceObserver = button.observe(
                \NSStatusBarButton.effectiveAppearance, options: [.initial, .new]
            ) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.refreshStatusIcon() }
            }
        }

        if !isAccessibilityTrusted {
            AccessibilityTrust.requestPrompt()
        }
    }

    func refreshTrust() {
        isAccessibilityTrusted = AccessibilityTrust.isTrusted()
        refreshStatusIcon()
    }

    func requestAccessibility() {
        AccessibilityTrust.requestPrompt()
        refreshTrust()
    }

    /// Set by AppDelegate after the coordinator exists.
    var onConfigChanged: ((DaemonConfig) -> Void)?

    private func persistConfigAfterUserEdit() {
        do {
            try store.save(config)
        } catch {
            dbg("failed to save config: %@", error.localizedDescription)
        }
        refreshTrust()
        synchronizeLaunchItem()
        onConfigChanged?(config)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        config.launchAtLogin = enabled
    }

    func quit() {
        NSApp.terminate(nil)
    }

    /// Stores the coordinator snapshot and repaints the status icon.
    func applyDisplayState(_ state: DisplayState) {
        displayState = state
        daemonStatus = state.statusText
        refreshStatusIcon()
    }

    /// A valid combo becomes the new mute shortcut for `appID` (persisted
    /// via `.onChange`); Esc or a modifier-less key cancels.
    func finishRecordingShortcut(with shortcut: KeyShortcut?, for appID: String) {
        isRecordingShortcut = false
        guard let shortcut, shortcut.isValid else { return }
        config.setShortcut(shortcut, for: appID)
    }

    private func refreshStatusIcon() {
        guard let button = statusItem?.button else { return }
        let state = displayState
        let inMeeting = state?.context == .inMeeting
        let conflict = state?.conferenceConflict == true || state?.unverified == true
        let muted = state?.muted ?? true
        let symbolName: String
        if !isAccessibilityTrusted {
            symbolName = "mic.slash.fill"
        } else if conflict {
            symbolName = "exclamationmark.triangle.fill"
        } else if inMeeting {
            symbolName = muted ? "mic.slash.fill" : "mic.fill"
        } else {
            symbolName = "mic.fill"
        }
        let base = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: "QuietButton"
        )?.withSymbolConfiguration(
            .init(pointSize: 14, weight: .regular)
        )
        guard let base else {
            button.image = nil
            return
        }
        // Bake tint under the button's effective appearance so dynamic
        // colors resolve for the menu bar. Tint/badge only in a meeting.
        if conflict {
            button.image = base
            button.imagePosition = .imageOnly
            button.toolTip = "QuietButton — multiple meetings active; pad paused (see Settings)"
            return
        }
        if inMeeting, let state {
            let appearance = button.effectiveAppearance
            let amber = NSColor.systemOrange
            let tinted = base.copyForTint(
                state.diverged ? amber : state.presetColor.nsColor,
                appearance: appearance)
            button.image = state.diverged
                ? tinted?.drawingWarningBadge(appearance: appearance)
                : tinted
            button.imagePosition = .imageOnly
            button.toolTip = state.diverged
                ? "QuietButton — state mismatch: the last toggle didn't land (see Settings)"
                : "QuietButton"
            return
        }
        base.isTemplate = true
        button.image = base
        button.imagePosition = .imageOnly
        button.toolTip = "QuietButton"
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        populate(menu)
    }

    private func populate(_ menu: NSMenu) {
        refreshTrust()
        menu.removeAllItems()

        func disabled(_ title: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            return item
        }

        menu.addItem(disabled(statusSummary))

        let state = displayState
        let hasDiverged = state?.diverged == true
            && state?.conferenceConflict != true && state?.unverified != true
        if !isAccessibilityTrusted || hasDiverged {
            menu.addItem(.separator())
            if hasDiverged {
                menu.addItem(disabled("State mismatch — tap again"))
            }
            if !isAccessibilityTrusted {
                let grant = NSMenuItem(
                    title: "Grant Accessibility…", action: #selector(requestAccessibilityFromMenu(_:)),
                    keyEquivalent: "")
                grant.target = self
                menu.addItem(grant)
            }
        }

        menu.addItem(.separator())
        menu.addItem(interactionItem())

        menu.addItem(disabled("LED Behavior"))
        for slot in BehaviorSlot.allCases {
            menu.addItem(behaviorItem(slot: slot, preset: preset(for: slot)))
        }

        menu.addItem(launchAtLoginItem())

        menu.addItem(.separator())
        let settings = NSMenuItem(
            title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = .command
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quitFromMenu(_:)), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = .command
        quit.target = self
        menu.addItem(quit)
    }

    private var statusSummary: String {
        isAccessibilityTrusted ? daemonStatus : "Accessibility needed for meeting state"
    }

    private func interactionItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: "Interaction: \(config.interactionMode.displayName)",
            action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for mode in InteractionMode.allCases {
            let entry = NSMenuItem(
                title: mode.displayName, action: #selector(selectInteractionMode(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = mode.rawValue
            entry.state = mode == config.interactionMode ? .on : .off
            sub.addItem(entry)
        }
        item.submenu = sub
        return item
    }

    /// Flat behavior submenu: 8 colors, separator, 4 effects — one level.
    private func behaviorItem(slot: BehaviorSlot, preset: LEDPreset) -> NSMenuItem {
        let item = NSMenuItem(
            title: "\(slot.menuTitle): \(preset.color.displayName) · \(preset.effect.displayName)",
            action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for color in LEDColor.allCases {
            let entry = NSMenuItem(
                title: color.displayName, action: #selector(selectBehaviorColor(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = "\(slot.rawValue)|\(color.rawValue)"
            entry.state = color == preset.color ? .on : .off
            sub.addItem(entry)
        }
        sub.addItem(.separator())
        for effect in LEDEffect.allCases {
            let entry = NSMenuItem(
                title: effect.displayName, action: #selector(selectBehaviorEffect(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = "\(slot.rawValue)|\(effect.rawValue)"
            entry.state = effect == preset.effect ? .on : .off
            sub.addItem(entry)
        }
        item.submenu = sub
        return item
    }

    private enum BehaviorSlot: Int, CaseIterable {
        case outside, muted, unmuted

        var menuTitle: String {
            switch self {
            case .outside: return "Outside meeting"
            case .muted: return "In meeting · muted"
            case .unmuted: return "In meeting · unmuted"
            }
        }
    }

    private func launchAtLoginItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: "Launch at Login: \(config.launchAtLogin ? "On" : "Off")",
            action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for enabled in [true, false] {
            let entry = NSMenuItem(
                title: enabled ? "On" : "Off", action: #selector(selectLaunchAtLogin(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = enabled
            entry.state = enabled == config.launchAtLogin ? .on : .off
            sub.addItem(entry)
        }
        item.submenu = sub
        return item
    }

    @objc private func requestAccessibilityFromMenu(_ sender: NSMenuItem?) {
        requestAccessibility()
    }

    @objc private func selectInteractionMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = InteractionMode(rawValue: raw) else { return }
        config.interactionMode = mode
    }

    @objc private func selectBehaviorColor(_ sender: NSMenuItem) {
        applyBehaviorSelection(sender, isColor: true)
    }

    @objc private func selectBehaviorEffect(_ sender: NSMenuItem) {
        applyBehaviorSelection(sender, isColor: false)
    }

    private func applyBehaviorSelection(_ sender: NSMenuItem, isColor: Bool) {
        guard let packed = sender.representedObject as? String else { return }
        let parts = packed.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2, let slotRaw = Int(parts[0]), let slot = BehaviorSlot(rawValue: slotRaw)
        else { return }
        var preset = preset(for: slot)
        if isColor {
            guard let value = UInt8(parts[1]), let color = LEDColor(rawValue: value) else { return }
            preset.color = color
        } else {
            guard let value = UInt8(parts[1]), let effect = LEDEffect(rawValue: value) else { return }
            preset.effect = effect
        }
        setPreset(preset, for: slot)
    }

    private func preset(for slot: BehaviorSlot) -> LEDPreset {
        switch slot {
        case .outside: return config.outside
        case .muted: return config.inMeetingMuted
        case .unmuted: return config.inMeetingUnmuted
        }
    }

    private func setPreset(_ preset: LEDPreset, for slot: BehaviorSlot) {
        switch slot {
        case .outside: config.outside = preset
        case .muted: config.inMeetingMuted = preset
        case .unmuted: config.inMeetingUnmuted = preset
        }
    }

    @objc private func selectLaunchAtLogin(_ sender: NSMenuItem) {
        guard let enabled = sender.representedObject as? Bool else { return }
        setLaunchAtLogin(enabled)
    }

    @objc private func openSettings(_ sender: NSMenuItem?) {
        NSApp.activate(ignoringOtherApps: true)
        let window: NSWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false)
            created.title = "QuietButton Settings"
            created.contentViewController = NSHostingController(
                rootView: SettingsWindowView(controller: self))
            created.isReleasedWhenClosed = false
            created.center()
            settingsWindow = created
            window = created
        }
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func quitFromMenu(_ sender: NSMenuItem?) {
        quit()
    }

    private func synchronizeLaunchItem() {
        guard !synchronizingLaunchItem else { return }
        synchronizingLaunchItem = true
        defer { synchronizingLaunchItem = false }

        do {
            if config.launchAtLogin {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            dbg("launch-at-login sync failed: %@", error.localizedDescription)
        }
    }
}

private struct SettingsWindowView: View {
    @ObservedObject var controller: MenuBarController

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            if controller.displayState?.unverified == true {
                Label("Meeting state unreadable — pad paused. Mute state could not be read; check the conference app or the debug log.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if controller.displayState?.conferenceConflict == true {
                Label("Multiple meetings active — pad paused. Leave all but one meeting to resume.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if controller.displayState?.diverged == true {
                Label("State mismatch — the last toggle didn't land. \(controller.displayState?.conferenceAppName ?? "The conference app")'s measured state is shown; tap again or toggle in the app.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !controller.isAccessibilityTrusted {
                Button("Grant Accessibility…") {
                    controller.requestAccessibility()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Picker("Tab", selection: $controller.selectedTab) {
                ForEach(SettingsTab.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if controller.selectedTab == .debug {
                DebugLogView()
            } else {
                SettingsTabView(controller: controller)
            }
        }
        .padding(16)
        .frame(minWidth: 520)
        }
        .onAppear { controller.refreshTrust() }
    }
}

private struct SettingsTabView: View {
    @ObservedObject var controller: MenuBarController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()

            Text("Settings")
                .font(.subheadline.weight(.semibold))

            Picker("Interaction", selection: $controller.config.interactionMode) {
                ForEach(InteractionMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text("Zoom mute shortcut")
                        .frame(width: 132, alignment: .leading)
                    ShortcutRecorderButton(controller: controller, appID: "zoom")
                        .frame(width: 180, alignment: .leading)
                }
                GridRow {
                    Text("Webex mute shortcut")
                        .frame(width: 132, alignment: .leading)
                    ShortcutRecorderButton(controller: controller, appID: "webex")
                        .frame(width: 180, alignment: .leading)
                }
            }
            .font(.caption)

            Toggle("Launch at login", isOn: Binding(
                get: { controller.config.launchAtLogin },
                set: { controller.setLaunchAtLogin($0) }
            ))
        }
    }

}

private struct DebugLogView: View {
    @ObservedObject private var debugLog = DebugLog.shared

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Log")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(plainText, forType: .string)
                }
                .controlSize(.small)
                Button("Open File") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: debugLog.logFilePath))
                }
                .controlSize(.small)
                Button("Clear") {
                    debugLog.clear()
                }
                .controlSize(.small)
            }

            Text(debugLog.logFilePath)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if debugLog.entries.isEmpty {
                            Text("No log entries yet.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(debugLog.entries) { entry in
                            Text("\(Self.timeFormatter.string(from: entry.timestamp))  \(entry.message)")
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.id)
                        }
                    }
                    .padding(8)
                }
                .frame(minHeight: 250)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.25))
                )
                .onAppear { scrollToLast(proxy) }
                .onChange(of: debugLog.entries.count) { _, _ in scrollToLast(proxy) }
            }
        }
    }

    private var plainText: String {
        debugLog.entries.map { "\(Self.timeFormatter.string(from: $0.timestamp))  \($0.message)" }
            .joined(separator: "\n")
    }

    private func scrollToLast(_ proxy: ScrollViewProxy) {
        guard let last = debugLog.entries.last else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}
