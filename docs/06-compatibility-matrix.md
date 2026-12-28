# 06 — Compatibility matrix & sync levels

*Documented* (`raw/text/tool-matrix.txt`, `raw/text/faqs.txt`, app 0.29.6).

## Sync levels

| Level | What syncs | Detection from the app's side |
|---|---|---|
| **1** | System default microphone only. The meeting app's icon does **not** change (may look like you're live on video while sending silence — "mute without others knowing" is the vendor's framing) | — |
| **2+** | System mic **and** meeting‑app mute button follow MuteMe. App‑side changes are **not** detected by MuteMe | May require app setup (global shortcut, visible controls) |
| **3+** | Full two‑way: MuteMe also sees when you mute in the app | May require setup; Google Meet needs the free extension |

Level ≥2 needs configuration in the meeting app (e.g. Zoom global mute shortcut, keeping controls visible). Slack Level‑3 on macOS requires app ≥0.29.6.

## Matrix (production 0.29.6)

| Meeting app | Windows | macOS | Linux | Chrome |
|---|---|---|---|---|
| Zoom | 3 | 3 | 1 | not integrated |
| Microsoft Teams | 3 | 3 | 1 | not integrated |
| Google Meet | 3* | 3* | 3* | extension + desktop app |
| Webex | 3 | 3 | 1 | not integrated |
| Discord | 3 | 3 | 1 | not integrated |
| Slack | 3 | 3 (≥0.29.6) | 1 | not integrated |
| GoToMeeting | 3 | 3 | 1 | not integrated |
| FaceTime | n/a | 3 | n/a | n/a |
| RingCentral | 1 | 1 | 1 | not integrated |
| OBS Studio | 3 (API) | 3 (API) | 3 (API) | not integrated |

\*Google Meet Level‑3 works at OS level plus the browser extension (tracks the active Meet tab).

## OS / hardware floor

- **Windows:** 10/11, 64‑bit. **macOS:** 12+ (separate Intel/Apple‑Silicon builds; Ventura‑era mic‑dot detection needs Monterey+). **Linux:** x64 `.deb`/`.rpm`.
- **No** ChromeOS desktop app, no iOS/iPadOS/Android companion (the ESPHome community bridge exists precisely because of this gap).
- Devices: Original batches 001–009, Mini (A/C), MuteSync; Click firmware in development in 0.29.6 app framework.
- Multi‑device: 2 units need no special firmware from 0.24.8; 3–8 need the numbered E‑firmwares (§3.7); ≤3 ft cable + powered hub (≥500 mA/device) recommended.
