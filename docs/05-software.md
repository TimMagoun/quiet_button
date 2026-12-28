# 05 — Companion software

Primary evidence: `docs/samples/app-package/` (selected files from the published Linux 0.29.6 `.deb`: `app-package.json`, `app-update.yml`, `dist-scripts/*.sh`, `device-controller*-src/`, `firmware-map.json`, `OBS_WEBSOCKET_PROTOCOL.md`) plus the vendor's spec/FAQ pages in `docs/raw/text/`.

App identity (`app-package.json`): **name `@muteme/muteme-client`, productName `MuteMe-Client`, version `0.29.6`, author `MuteMe LLC <info@muteme.com>`**, Electron bundle (Chromium `36.9.5`), `main: ./dist/index.js`. `.deb` sha256 **`c9cf1a2958db69a7eb0280dd0dde2db880d7150b5425f36f3222707a380d517c`** (file kept locally at `docs/samples/app-package/muteme-muteme-client_0.29.6_amd64.deb`). Installed size ≈ 482 MB (Electron + vendored node‑modules incl. full Chromium libs).

## 5.1 Build / distribution matrix

| OS | Artifacts (0.29.6) | Notes |
|---|---|---|
| Windows 10/11 x64 | `MuteMe-Client-0.29.6 Setup.exe`, enterprise `MuteMe-Client-0.29.6.msi` | code‑signed; MSI via IT |
| macOS 12+ Intel | `MuteMe-Client-0.29.6-x64.dmg` | notarized |
| macOS 12+ Apple Silicon | `MuteMe-Client-0.29.6-arm64.dmg` | notarized |
| Linux x64 | `.deb` (Debian/Ubuntu), `.rpm` (Fedora/RHEL) | Polkit‑mediated in‑app updates; tested Ubuntu 20.04/24.04/24.10, Fedora 40 |
| Chrome extension | Chrome Web Store (current page notes v1.6.4, Sep 2024) | Google Meet Level‑3; requires desktop app + meeting Chrome profile |

Download hosts: primary `downloads.muteme.com/download/flavor/default/0.29.6/…`; mirror `muteme-releases.s3.us-east-1.amazonaws.com/releases/0.29.6/…`. Update feed (`app-update.yml`): generic provider at **`https://muteme.io/update/linux_64/`**, channel `latest`; beta/alpha channels exist (`beta.muteme.io`, `alpha.muteme.io`).

## 5.2 Architecture (observed)

```
Electron main process (dist/index.js, bundled/minified)
├── Renderer UI (React bundle in dist/static/)
├── Device controllers (child processes, §4.7): originals1-4, click1
│     └── node-hid / serialport (CP210x) via SDKs (@muteme/device-controller*)
├── OS audio control (native helpers)
│     ├── mac-audio (.node, CoreAudio)          ├── win-audio
│     └── linux-audio (PulseAudio/PipeWire client libs)
├── Meeting-app controllers (native helpers, lazily loaded)
│     ├── mac-*-control: zoom, teams, webex, discord, slack, gtm, facetime, chime, obs
│     ├── win-*-control: zoom, teams, webex, discord, slack, gtm, chime, obs
│     └── linux-obs-control
├── Mic-in-use detection: mac-mic-in-use (.node), win-mic-in-use (.node)
├── mac-permissions (.node: Accessibility/Automation checks)
├── Local servers (127.0.0.1 only):
│     ├── HTTP  :57343  (health {"status":"running"}; Chrome extension)
│     └── WebSocket :57342 (extension push channel)
├── OBS client: WebSocket 5.x to obs-websocket (default localhost:4455)
├── Updater: electron-updater (background download, countdown install)
└── Telemetry: OpenPanel SDK → https://reporting.muteme.io/api ; Sentry SDK present
```

Dependencies observed in the shipped `node_modules`: `node-hid`, `usb-detection`, `serialport`, `electron-updater`, `@sentry/{node,core,…}`, `@openpanel/sdk`, `@nut-tree-fork/nut-js` (synthetic keyboard/mouse — used to press app mute buttons), `electron-squirrel-startup`, logging (`winston`-family: triple-beam, etc.), zip/tar tooling. The `@muteme/*` native helpers are first-party (.node addons with prebuilds per ABI `linux-x64-135`).

Extension notes captured from `/pages/chromeextensionreleasenotes`: v1.6.4 fixed ended/non-active Meet tabs incorrectly driving the active meeting back to muted and fixed sync loss when the browser window was resized smaller. The extension/status flow requires the desktop app running, extension enabled in the same Chrome profile, and Meet integration enabled; support asks for both desktop and extension versions. The public page does not publish the extension ID or the loopback message schema.

Key design points called out in release notes that match the code:

- **Lazy helpers** (0.28.3): audio/meeting helpers load on demand and exit when idle; device runners start/stop with device presence (1 device = 2 HW processes).
- **Loopback only** (0.25.8): extension servers bind `127.0.0.1` — the root cause of earlier Windows firewall prompts.
- **Event-driven macOS** (0.28.0): AXObserver + adaptive polling replaced busy polling for Zoom/Teams/WebEx/Discord (CPU), with 30 s accessibility‑connection renewal.
- **State machines everywhere:** button gestures, mute‑state ping‑pong guards, held‑meeting detection for Teams (resume‑button/hold‑timer UI elements), Zoom breakout‑room handling.

## 5.3 How sync works per app (mechanisms)

| Target | Mechanism |
|---|---|
| OS mic (all) | macOS CoreAudio set‑mute on the default/input device; Windows audio‑endpoint volume/mute; Linux PulseAudio/PipeWire source mute. Subject to driver exposing a mute control — not all mics do (Realtek/RØDE/Shure/B&O/HyperX reports); lowering volume ≠ mute, and a lit LED is not proof of silence. |
| Zoom | UI automation (Windows UIA / macOS Accessibility) plus the configured global mute shortcut. Vendor setup expects the default toggle (`Alt+A` Windows/Linux, `⌘⇧A` macOS), global-shortcut enabled, and Keep meeting controls visible; Level 2 is the shortcut-only fallback |
| Microsoft Teams | **Legacy local third-party device API → replaced (0.27.2+) by native per-OS Accessibility/UI automation.** Vendor blog says Microsoft is turning the API off in summer 2026; before that it worked only for paid accounts, while the native replacement is intended to include free Teams. Detects hold/park states |
| Google Meet | Browser extension content script + loopback HTTP/WS to the app (extension reports the active Meet tab's mute state; OS-level-only mode exists but won't move Meet's button or observe clicks in Meet) |
| Webex | UI automation (Qt6 interface on Windows since 0.27.9) |
| Discord | UI/window‑state automation |
| Slack (Huddles) | Native integration macOS 0.29.6+, Windows restored |
| GoToMeeting | Window‑focus + control pressing (must not be minimized to tray) |
| FaceTime (macOS) | Accessibility: menu‑bar checkmark state |
| OBS Studio | **obs‑websocket 5.x** — bundled with OBS 28+; default `127.0.0.1:4455`, authentication strongly recommended. MuteMe stores the OBS password locally **without encryption** (vendor guide), so it must be a dedicated password. Connection alone does not create an OBS audio source—the selected mic still has to be routed through OBS's mixer |
| Amazon Chime | **Removed** in 0.27.6 (AWS discontinued the service) |

Meeting detection (for the idle/in‑meeting LED split) can come from (a) mic‑in‑use detection (macOS process/audio state, Windows active capture sessions, Linux active streams) and/or (b) a Level‑3 integration reporting "in meeting" (`detection-strategy` settings; pre‑Monterey macOS forced to (b)). Mic activity outside calls also counts, which matters for recording tools and room-device discovery. A newly detected meeting cancels local Whisper dictation and returns the button to meeting control.

*Observed live (macOS 0.29.6 + Zoom, Mini USB‑C `3603:2:1009`; `capture/mini-usb-c-122822/`):* press→LED ("visual sync") completes in **0.8–2.9 ms** in every direction (device tap, Zoom shortcut poll `result: muted/unmuted`, tray toggle) with a ≈150–156 ms full sync, a ≈+500 ms status re‑poll, and an explicit ping‑pong guard (`ignoring a zoom status update because we are still syncing`). While in a Zoom meeting the app **skips OS‑mic control** (`skipped OS mic mute/unmute while in a meeting`). Quitting the app unmutes only the OS mic — Zoom‑internal mute **persists** across quit/relaunch, and the relaunched app re‑adopts it from its first Zoom poll (observed: `zoom poll: muted` at T+~0.2 s → LED red before discovery finished), so the LED tracks the meeting app, not the OS device. Loopback servers on 57342/57343 listened as documented (§5.2) but carried no payloads during Zoom (pcap headers only; A5's mouse‑click path was skipped by the user — the log shows the same AX‑observer polls with `duration: 0` for shortcut changes).

## 5.4 Permissions

- **macOS:** Accessibility (native meeting-app control; after a new grant MuteMe restarts automatically), Automation→System Events only for specific MuteMe+ actions (shortcuts/screenshots/scripts), Microphone (MuteMe only needs it for local Whisper dictation; ordinary sync doesn't require recording), Camera/Screen Recording belong to the calling app, and Full Disk Access is not a general sync requirement (specific firmware/removable-volume tasks may ask narrower file/volume access). `mac-permissions` helper checks these continuously.
- **Windows:** generally runs unelevated; needs the correct mic driver for OS‑level mute; enterprise installs via MSI. Raw Input/HID access is user‑mode. No kernel driver for Original/Mini; CP210x driver for MuteSync.
- **Linux:** udev rules (§4.6) + audio service (PulseAudio or PipeWire). Mic-use detection uses active capture sessions/streams: in 0.29.6 Windows checks active capture sessions rather than older history, Linux paused recording streams don't count, and unreadable audio service state is **unknown**, not idle. Dictation requires `pactl` connectivity to PulseAudio/PipeWire's PulseAudio server. Wayland paste uses clipboard; supported X11 uses auto-paste.

## 5.5 Features beyond mute

- **Dictation (0.29.6, #433):** hold‑to‑talk with local Whisper Base (`ggml-base.bin`, also mirrored on Hugging Face `ggerganov/whisper.cpp`), OS dictation on Win/Mac. Download is ~148 MB, works offline after setup, and setup performance-checks with bundled sample audio (no mic recording, API key, Python, or external app). Features include silence timer, live preview, mic selector, feedback colors, auto-paste vs clipboard. A loaded model can retain several hundred MB RAM (plus GPU memory where applicable); unload timeout/live-preview settings control that.
- **Not‑in‑meeting actions:** open URL, emoji keyboard, mute speakers, screenshot, custom command (MuteMe+).
- **Micro Mode:** draggable mini mute‑button window w/ custom icons (MuteMe+).
- **EdgeLighting:** screen‑edge light overlay (DPI‑aware per display).
- **Status bar / tray:** persistent mic state in menu bar/tray; Copilot global hotkey action.
- **OBS control:** scene switching, recording/streaming toggles from button gestures.

## 5.6 Telemetry, updates, support plumbing

- **OpenPanel** (`@openpanel/sdk`): client id embedded in bundle; API base default `https://reporting.muteme.io/api`, overridable via `OPENPANEL_API_URL`; kill switch `OPENPANEL_DISABLED=true`. Events: app open/close, heartbeat, feature/mute transactions, crash exceptions; global props include OS username/arch/version, app version, device type/firmware/connection. Opt-out ("Opt-out of sharing app performance data") filters performance events but **retains** app‑open/heartbeat/crash events and support uploads.
- **Sentry SDK** vendored (`@sentry/node` etc.) — crash reporting path (policy: automatic crash reports, no full memory dumps). No DSN in the Linux bundle slice inspected (env‑injected).
- **Support uploads:** `https://data.muteme.io/upload.php` (logs the user attaches) and support API `https://r2uk4gj0me.execute-api.us-east-1.amazonaws.com/v1/support`.
- **Feature flags:** GitLab Unleash endpoint referenced (`gitlab.com/api/v4/feature_flags/unleash/28027902`) — explains a 2023 outage on corporate networks blocking gitlab.com.
- **Updates:** electron-updater; background download, notify‑when‑ready, user‑chosen install with countdown; Linux uses Polkit auth and retains it post‑restart (0.29.6). Signed packages (0.8.2+) to avoid AV false positives.
- **Marketing/website** (not the app): GA4, Meta Pixel, Klaviyo, Shopify, Reamaze (from privacy policy) — kept separate from desktop telemetry.

Privacy commitments (policy): no mic audio, no meeting content recorded/collected; diagnostics retained "as needed"; CCPA opt‑out page exists. Local operational logs can be sent with support reports; Windows path documented as `%APPDATA%\MuteMe-Client`. Resetting app data in 0.29.6 also removes the downloaded Whisper model/setup data.

## 5.7 Known software quirks (documented)

- Teams (new) small‑window/minimized control loss; Zoom UI refactors (5.17.5, 6.7.5) breaking element IDs; Discord window‑state flapping; WebEx Qt6 migration; Slack sync needs app ≥0.29.6 on macOS; Linux is Level‑1 except OBS/Meet and has distro variance; pre‑Monterey macOS mic‑in‑use detection unavailable; multiple "mute‑cycling" root causes (EMI §2.10, sync loops, conflicting mic apps) — the app suggests disabling periodic mute‑status checks when diagnosing.
- Memory/CPU history: repeated controller leaks (Zoom/macOS, WebEx, audio) prompted the lazy‑helper + memory‑monitoring work (0.27–0.28); historical 2022 footprint figures (20k LOC, ~90–130 MB download then) are marked obsolete by the vendor.

### Performance numbers (historical, vendor‑labelled obsolete)

2022 page figures: 20,000 lines, ~300 MB disk, 90–130 MB download, 4 GB RAM recommended, 50–300 MB runtime. Current Linux install is ~482 MB (Electron 36 + helpers). Treat historic numbers as marketing archaeology only.
