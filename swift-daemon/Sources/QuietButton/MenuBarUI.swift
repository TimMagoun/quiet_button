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

    /// AppKit color matching the pad LED's configured color, so the
    /// menu-bar icon can mirror the physical button.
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

/// Owns the menu-bar status item and its popover. The status icon mirrors
/// the pad button: tinted with the active LED preset's color in a meeting,
/// amber with a "!" on divergence, plain template icon outside a meeting.
enum PopoverTab: String, CaseIterable {
    case settings = "Settings"
    case debug = "Debug"
}

// MARK: - Status-icon painting helpers

private extension NSImage {
    /// Non-template copy of this symbol image filled with `color`
    /// (source-over alpha mask), baked under `appearance`.
    /// Used so the menu-bar icon can mirror the pad LED's configured
    /// color while in a meeting.
    func copyForTint(_ color: NSColor, appearance: NSAppearance?) -> NSImage? {
        let out = NSImage(size: size)
        let imgSize = size
        let paint = {
            out.lockFocus()
            self.draw(at: .zero, from: NSRect(origin: .zero, size: imgSize), operation: .sourceOver, fraction: 1.0)
            // Fill with .sourceAtop: replaces color only where the glyph's
            // alpha is opaque, stays transparent elsewhere — a tinted glyph.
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

    /// Copy with an amber circle + "!" badge drawn bottom-right,
    /// baked under `appearance` like `copyForTint` — the divergence
    /// warning (commanded state != measured Zoom state). The badge is
    /// sized relative to the glyph (the symbol canvas has generous
    /// padding, so image-size fractions overshoot badly) and outlined
    /// in `labelColor` (resolved under `appearance`) so it separates
    /// from the glyph strokes on either menu-bar appearance. ("!"
    /// stays white: white on systemOrange is legible in both modes.)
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

/// SwiftUI-side recorder button: a real NSButton so key events reliably
/// reach it while focused; Esc cancels, any other combo is recorded.
private struct ShortcutRecorderButton: NSViewRepresentable {
    @ObservedObject var controller: MenuBarController

    func makeNSView(context: Context) -> ShortcutRecorderNSButton {
        let button = ShortcutRecorderNSButton()
        button.controller = controller
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.title = controller.config.zoomMuteShortcut.displayName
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
            : controller.config.zoomMuteShortcut.displayName
    }

    override func keyDown(with event: NSEvent) {
        guard let controller, controller.isRecordingShortcut else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 { // Escape (virtual key code 53)
            controller.finishRecordingShortcut(with: nil)
            syncTitle()
            return
        }
        // Ignore modifier-only presses; require a real key with ⌘/⌃/⌥.
        let flags = event.modifierFlags
        let hasRequiredModifier = flags.contains(.command)
            || flags.contains(.control)
            || flags.contains(.option)
        guard hasRequiredModifier else {
            controller.finishRecordingShortcut(with: nil)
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
        controller.finishRecordingShortcut(with: shortcut)
        syncTitle()
    }

    override func resignFirstResponder() -> Bool {
        if let controller, controller.isRecordingShortcut {
            controller.finishRecordingShortcut(with: nil)
            syncTitle()
        }
        return super.resignFirstResponder()
    }
}

@MainActor
final class MenuBarController: ObservableObject {
    @Published var config: DaemonConfig
    @Published private(set) var isAccessibilityTrusted: Bool
    /// Live daemon status ("In meeting · muted", "Device disconnected", …).
    @Published var daemonStatus: String = "Starting…"
    /// Latest coordinator snapshot driving the status icon (nil until the
    /// first publish; the icon then falls back to plain mic states).
    @Published private(set) var displayState: DisplayState?
    /// True while the shortcut recorder is armed (popover button focused,
    /// next non-Esc combo becomes the Zoom mute shortcut).
    @Published var isRecordingShortcut = false
    /// Selected popover tab (kept here because the CLT SwiftUI macro plugin
    /// cannot resolve @State in this toolchain).
    @Published var selectedTab: PopoverTab = .settings

    private let store = ConfigStore()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var appearanceObserver: NSObjectProtocol?
    private var synchronizingLaunchItem = false

    init() {
        let loaded = store.load()
        config = loaded.config
        if let warning = loaded.warning {
            dbg("%@", warning)
        }
        isAccessibilityTrusted = AccessibilityTrust.isTrusted()
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "QuietButtonStatusItem"
        if let button = item.button {
            button.toolTip = "QuietButton"
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseDown])
        }
        statusItem = item
        refreshStatusIcon()
        // The in-meeting icon is a baked bitmap (see refreshStatusIcon):
        // without this it keeps the appearance it was baked under when
        // the user toggles Dark Mode, because display-state publishes
        // only fire on Zoom/HID events. Repaint on appearance change.
        // (No public NSNotification name exists for this; KVO is the route.)
        // Observe the *button*, not NSApp: the status button's
        // effective appearance (VibrantLight/VibrantDark) is what the
        // menu bar uses and it does not track NSApp.effectiveAppearance
        // 1:1 (probed: forcing NSApp light/dark leaves the button
        // VibrantDark). KVO on the button fires on the real
        // light<->dark menu-bar transitions.
        if let button = item.button {
            appearanceObserver = button.observe(
                \NSStatusBarButton.effectiveAppearance, options: [.initial, .new]
            ) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.refreshStatusIcon() }
            }
        }

        let popover = NSPopover()
        popover.contentSize = NSSize(width: 340, height: 620)
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: MenuBarPopoverView(controller: self))
        self.popover = popover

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

    /// Set by AppDelegate after the coordinator exists; config edits are
    /// pushed through it so the state machine repaints immediately.
    var onConfigChanged: ((DaemonConfig) -> Void)?

    func persistConfigAfterUserEdit() {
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
        persistConfigAfterUserEdit()
    }

    func quit() {
        NSApp.terminate(nil)
    }

    /// Coordinator snapshot entry point (wired in main.swift next to
    /// `daemonStatus`): stores the state and repaints the status icon.
    func applyDisplayState(_ state: DisplayState) {
        displayState = state
        daemonStatus = state.statusText
        refreshStatusIcon()
    }

    /// Shortcut-recorder completion: a valid combo (⌘/⌃/⌥ carried) becomes
    /// the new Zoom mute shortcut and persists via the normal config path;
    /// Esc or a modifier-less key cancels without changing anything.
    func finishRecordingShortcut(with shortcut: KeyShortcut?) {
        isRecordingShortcut = false
        guard let shortcut, shortcut.isValid else { return }
        config.zoomMuteShortcut = shortcut
        persistConfigAfterUserEdit()
    }

    private func refreshStatusIcon() {
        guard let button = statusItem?.button else { return }
        let state = displayState
        let inMeeting = state?.context == .inMeeting
        let muted = state?.muted ?? true
        let symbolName: String
        if !isAccessibilityTrusted {
            symbolName = "mic.slash.fill"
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
        // The in-meeting tint is a baked (non-template) bitmap: bake it
        // under the *button's* effective appearance so dynamic colors
        // (labelColor for .white, secondaryLabelColor for .off, and the
        // light/dark variants of the system colors) resolve for the
        // menu bar this icon sits in, not for the app's appearance.
        // Tint + divergence overlay only apply in a meeting (the pad LED —
        // and its "same color as the button" mirror — only means something
        // there). Outside: plain adaptive template appearances.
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
                ? "QuietButton — state mismatch: the last toggle didn't land (see popover details)"
                : "QuietButton"
            return
        }
        base.isTemplate = true
        button.image = base
        button.imagePosition = .imageOnly
        button.toolTip = "QuietButton"
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let popover, let button = statusItem?.button else { return }
        refreshTrust()
        if popover.isShown {
            popover.performClose(sender)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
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

private struct MenuBarPopoverView: View {
    @ObservedObject var controller: MenuBarController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: controller.isAccessibilityTrusted ? "mic.fill" : "mic.slash.fill")
                    .font(.title3)
                    .foregroundStyle(controller.isAccessibilityTrusted ? Color.green : Color.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("QuietButton")
                        .font(.headline)
                    Text(statusSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            if controller.displayState?.diverged == true {
                Label("State mismatch — the last toggle didn't land. Zoom's actual state is shown; tap again or toggle in Zoom.",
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
                ForEach(PopoverTab.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if controller.selectedTab == .debug {
                DebugLogView()
            } else {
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

            presetEditor(title: "Outside meeting", preset: $controller.config.outside)
            presetEditor(title: "In meeting · muted", preset: $controller.config.inMeetingMuted)
            presetEditor(title: "In meeting · unmuted", preset: $controller.config.inMeetingUnmuted)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text("Zoom mute shortcut")
                        .frame(width: 132, alignment: .leading)
                    ShortcutRecorderButton(controller: controller)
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

            Divider()

            HStack {
                Text(controller.daemonStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Quit") {
                    controller.quit()
                }
                .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 340)
        .onAppear { controller.refreshTrust() }
        .onChange(of: controller.config) { _, _ in
            controller.persistConfigAfterUserEdit()
        }
    }

    private var statusSummary: String {
        if controller.isAccessibilityTrusted {
            return controller.daemonStatus
        }
        return "Accessibility needed for Zoom state"
    }

    @ViewBuilder
    private func presetEditor(title: String, preset: Binding<LEDPreset>) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
            GridRow {
                Text(title)
                    .frame(width: 132, alignment: .leading)
                Picker("Color", selection: preset.color) {
                    ForEach(LEDColor.allCases, id: \.self) { color in
                        Text(color.displayName).tag(color)
                    }
                }
                .labelsHidden()
                .frame(width: 86)
                Picker("Effect", selection: preset.effect) {
                    ForEach(LEDEffect.allCases, id: \.self) { effect in
                        Text(effect.displayName).tag(effect)
                    }
                }
                .labelsHidden()
                .frame(width: 96)
            }
        }
        .font(.caption)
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
                .frame(height: 250)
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
