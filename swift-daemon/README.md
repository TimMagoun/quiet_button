# QuietButton daemon

Native macOS menu-bar daemon for the MuteMe USB-C mute button. It reads
Zoom or Webex meeting/mute state via Accessibility, posts the configured
mute shortcut to the active app's pid (never blind-toggling), and mirrors
state on the button's LED. Outside a meeting, pad taps are a complete
no-op.
If two or more conference apps report in-meeting at once, the pad is
paused and the menu shows an error until one remains. A meeting
window whose mute state cannot be parsed likewise pauses the pad
(last-known state kept) instead of reading as outside-meeting.

## Build & test

Requires Swift 6 (Command Line Tools are sufficient; no Xcode needed).

```sh
swift test                      # 43 logic tests, no hardware needed
```

## Install

One-time: create the stable self-signed codesigning identity (see
`scripts/SIGNING.md`) **before** the first Accessibility grant — TCC
trust follows the signing identity, and adhoc rebuilds reset it.

```sh
./scripts/build.sh              # release build, assemble QuietButton.app, sign, install to ~/Applications
open ~/Applications/QuietButton.app   # grant Accessibility when prompted
```

Configuration persists as versioned JSON in
`~/Library/Application Support/QuietButton/config.json`. The debug log
is at `~/Library/Logs/QuietButton/daemon.jsonl` (also in the Settings
window's Debug tab).

## Layout

- `Sources/QuietButtonCore/` — pure logic: `MuteStateMachine`
  (measure-then-adopt, queued tap intent, quit-safe-mute, multi-app
  conflict gate), config, exact-match signal parsing (`ZoomSignals`,
  `WebexSignals`), and the `ButtonDevice` / `ConferenceApp` protocols
  with `ConferenceRegistry`.
- `Sources/QuietButton/` — AppKit layer: `DaemonCoordinator`
  (composition root), `MuteMeDevice` (HID + LED),
  `AXConferenceEngine` (shared AX poll/command machinery template),
  `ZoomConference` / `WebexConference` (per-app adapters), `MenuBarUI`.
- `Tests/QuietButtonTests/` — Swift Testing suites for the core logic.
