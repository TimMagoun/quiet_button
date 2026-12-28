# 01 — Overview: what MuteMe is

## The problem it solves

During video calls the mute button lives inside the meeting app, often hidden behind screen-share bars, other windows, or a small toolbar. People forget they're live, or fumble to re-mute. MuteMe puts a single physical control on the desk whose light always reflects the true mic state — glanceable by you and by anyone else in the room — and keeps that state in sync in both directions (touch the button → the app follows; mute in the app → the button follows).

## How it works (system view)

```
[ Touch pad ] --USB HID--> [ Companion app (Electron) ] --OS audio / UI automation--> [ mic + meeting app ]
[ LED ring  ] <--USB HID-- [ companion app ]            <--state readback---------------- [ same ]
```

1. Your finger on the pad produces a HID input report.
2. The companion app (must be running) maps that to a mute toggle at the OS level and/or presses the on-screen mute control in the meeting app (Level 2/3 sync, §6).
3. The app writes LED color/effect back to the device. A 5-second keepalive re-write keeps the "sleep timer" from extinguishing the light.
4. When you mute in the app instead, the app detects it (Accessibility/UI automation, audio-session queries, or the browser extension for Google Meet) and updates the light.

The device contains **no microphone and no audio circuitry** — it is a sensor + light + USB HID endpoint. All audio stays in the host.

## Product lineup (as currently sold)

| Product | Form / input | Approx. price (site) | Interface | Status |
|---|---|---|---|---|
| **MuteMe Original** (VQ1) | 2.3″×2.3″×1″ stainless-steel capacitive touch pad, polycarbonate body | $39.99 | USB-C (adapter incl.) | Shipping (batch 009+) |
| **MuteMe Mini** | Compact plug-in puck, capacitive touch | $24.99 | USB-A or USB-C plug-in | Shipping (batches 1–2) |
| **MuteSync** | Physical push button, upward-facing LEDs | $29.99 | USB-C, **serial** (CP210x) | Shipping; now driven by the MuteMe app |
| **MuteMe Click** | Four-way tactile pad: mic (bottom), camera (top), two mappable shortcut dots | "coming soon" (site) | USB HID (firmware in development in app 0.29.6) | Not yet released; launch list only |
| **MuteMe Engraved** | Original with custom laser engraving | varies | USB-C | Shipping variant |

Also in evidence inside shipped code and the public WebHID tool (*internal/dev*, labels inconsistent across artifacts): **"MuteMe Signal"**, **"MuteMe Two"**, **"MuteMe E1"–"E8"** (multi-device firmware identities), and placeholders for **"MuteMe Mini USB C8/A9"**. See §4.

## Modes and behavior

- **Toggle on release** (default?), **toggle on press** (legacy option), **push-to-talk** (hold), **push-to-mute** (inverted).
- **LED colors** assignable per state (idle/not-in-meeting, muted, unmuted): off, red, green, yellow, blue, purple, cyan, white — with effects *bright / dim / fast pulse / slow pulse*.
- **Audible feedback**: one beep on mute, two on unmute (from the host app).
- **Between meetings** ("Not in meeting" actions, MuteMe+): open URL, take screenshot, mute speakers, run custom command, etc.
- **MuteMe+ Dictation** (0.29.6): hold the button to dictate; on-device Whisper model (~148 MB download) or OS dictation; auto-paste/clipboard.
- **Multi-device**: up to 8 units on one host (conference-room style). All of them drive one shared host mute state — they do **not** mute individual participants' mics.
- **EdgeLighting / status bar** (MuteMe+): on-screen light overlay and persistent status bar.

## The company / software

- Vendor: **MuteMe LLC** (maintainer line in the `.deb` control file: `MuteMe LLC <info@muteme.com>`). Tagline on hardware spec page: *"Designed in California; made in China."*
- Support: in-app Support tab (preferred), `support@muteme.com`, orders `orders@muteme.com`.
- Software: one Electron desktop app for Windows 10/11 (x64), macOS 12+ (Intel + Apple Silicon), Linux x64 (`.deb`/`.rpm`); a Chrome/Edge browser extension for Google Meet; a WebHID browser tool for firmware recovery; an enterprise Windows `.msi`.
- Current production app: **0.29.6**. Current firmware series: **19xx** (high-speed, default) / **18xx** (long-range/low-speed), unified codebase for batch 004+ (§3).

## Compatibility at a glance

Level‑3 (full two-way sync) on Windows/macOS for Zoom, Teams, Webex, Discord, Slack, GoToMeeting, FaceTime (macOS only); Google Meet via extension; OBS Studio via WebSocket API on all desktop OSes; Linux is mostly Level‑1 (system mic only) plus OBS/Google Meet. Full matrix in §6.

## Privacy posture (summary)

No audio or meeting content is collected. The app sends diagnostics (OS/app/device versions, hardware IDs, IP, username, logs) to crash/analytics backends; an opt-out exists but still retains basic app-open/heartbeat/crash events (§5).
