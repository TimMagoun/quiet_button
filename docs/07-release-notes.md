# 07 — Release-notes digest (software + hardware signals)

Condensed from the vendor's release-notes page (full text: `docs/raw/text/release-notes.txt`, 75 KB) and search-indexed history. Only items bearing on hardware/firmware/protocol/architecture are detailed; UI-only items are summarized in one line each. Versions ≥0.20 are dated as published (the page's `M-D-YYYY` format is non-ISO).

## Current production: 0.29.6 (11‑12‑2026)

- **#433 MuteMe+ Dictation** — button speech-to-text (OS dictation Win/Mac; on-device Whisper everywhere else). ~148 MB model, optional.
- **Slack Huddles** native on macOS, restored on Windows (mic + camera sync).
- **macOS Teams** updated for new UI; camera indicators no longer report rejected changes.
- **macOS Zoom** detection fix (join-time miss needing restart). **Mic detection** fixes (Windows; Linux paused streams).
- **Linux in-app updates** for DEB/RPM (one manual upgrade from older builds).
- **Updater UX overhaul** (#435/#441): background download, progress window, countdown, retained verified downloads; shutdown reliability (#450: MuteSync lights-off wait, extension connection close, settings/log save).

## 0.28.x (Aug–Sep 2026) — controller architecture hardening

- **Lazy audio helpers** (#423): helpers load on demand, exit when idle (mac/win mic-in-use + Zoom/Teams/WebEx/Discord/OBS/FaceTime/GoTo controllers); anti-stuck-muted safeguards on helper restart.
- **Device controller runners** (#425): HW processes exist only while a device is connected; 1 device = 2 HW processes (was 8). **Controller extraction** (#327): device read/write split into dedicated modules with unit tests, shared with upcoming Click.
- **Windows HID self-recovery** (0.28.1): automatic recovery from HID errors without restart/replug (Original + Click).
- **Micro Mode** (compact draggable mute window), **Welcome Screen** redesign, light/dark popup themes, macOS automation-permission checks.
- macOS Zoom/Teams/WebEx: event-driven AXObserver replacing polling; accessibility renewal ~30 s; mute ping-pong and latch bugs fixed. Teams/Zoom state policy centralized (Win).

## 0.27.x (Jun–Jul 2026) — leaks, Teams migration, OBS

- **Teams:** Microsoft phasing out the legacy Teams API → controller re-engineered around native UI automation (0.27.2 #396); hold/park detection ("resume button", "hold timer") added (0.27.6); Playwright-era remnants removed.
- **Memory:** unbounded leaks in Zoom macOS (#401), WebEx mac/Win (#403 PowerShell spawner regression); memory-monitoring service + stress tests (#403).
- **OBS Studio integration** (#405): obs-websocket 5.x on all three OSes (Level 3 API), in-app enable prompt; password handling in logs fixed; connection-settings bug fixed.
- **FaceTime** Level 3 (menu-bar state via Accessibility) (#390). **Skype removed** (#371, EOL), **Amazon Chime removed** (#408, AWS EOL).
- **Copilot hotkey** standalone action (#406). **Updater** silent-failure fix (#395). **MuteSync firmware-rev reporting fix** (#394, Windows recognition). **Telemetry migrated Mixpanel → OpenPanel** (#364).
- **Electron Forge + signing cert** refreshed (0.27.6 #409).

## 0.26.2 (18 Mar 2026) — platform unification + Click groundwork

- **Unified Linux client** built on same core as Win/Mac (system hotkeys, HW integration incl. Click, tray status, theme sync) (#391); first non-OS integration on Linux: Google Meet via extension (#085).
- **MuteMe Click foundations** (#333): USB handshake, lighting-effect protocols, UI/UX — *disabled until shipping (loosely "Q3 2026" in this entry)*; broad app changes but no user-visible Click yet.
- Zoom 6.7.5 UI refactor support (#392); breakout-room detection both OSes (#386); macOS Tahoe mic-detection method (#384); **EdgeLighting** multi-monitor/DPI fixes (#387); Windows Zoom crash mitigations (#385); Plus-trial expiry fix (#388).

## 0.25.8 (7 Nov 2025) — features

- MuteMe+ **status bar**, **not-in-meeting actions**, global-hotkey-simulates-button (#336), toggle-on-press legacy option (#372), macOS Tahoe Electron fix (#373), loopback-only extension server fix (#369, Windows 11 firewall prompts gone), Google Meet multi-tab extension fix (#360), Mini generic-controller connect bugfix (#378), MuteSync lighting consistency (#370).

## 0.24.8 (25 Nov 2024) — multi-device + firmware

- **Multi-device support** (#366): up to 8 units, shared host mute state.
- **MuteSync in the MuteMe app** (#362): uninstall old app; no firmware update needed.
- **Firmware updater** rebuilt (#365): high-speed files default, macOS entitlement fix.
- macOS audio memory leak (#242) fixed; Google Meet advanced-color Level-3 flag fixed (#367).

## 0.23.x (2024) — firmware automation & identity

- **Automatic firmware updates** (#282, 0.23.4/0.23.9): bootloader-mode detection, BitLocker detection, minimal-intervention updates (touch response, power management, USB comm). Rollout note on the firmware page: unified 004+ codebase, software touch tuning, **own VID/PID adoption**, device-reset command.
- Skype Level 3 Win/Mac (#261/#200). Chrome extension 1.6.2 (#330).

## 0.22–0.16 (2023–2024)

- **USB VID/PID migration** (0.16.0, Jun 2023, #297): *"MuteMe acquired its own USB Vendor ID and updated product IDs"* — the public root of the `0x3603` migration (batch 009 hardware Feb 2024, app-side guidance follows).
- Zoom 5.17.5 breakage + macOS update interplay (#345); Teams new-client macOS/Win support; Zoom/Teams/Discord controllers stepped from polling to reactive models; Amazon Chime added (later removed); mac-audio rewritten in Objective‑C (#340); Zoom feature-flag incident: corporate networks blocking `gitlab.com` broke flags → moved to opened controller (#313); **performance-data opt-out added** (#300); **Signed Windows update packages** (#176) to cut AV false positives; first production PIDs/VIDs noted as early as 0.3.0.

## 0.15–0.8 (2021–2023)

- Google Meet Level 3 (#283, extension); Ventura mic-in-use (#270); framework upgrades Electron/TS/Webpack/Node (#86); GoToMeeting Level 3 (#034); Teams level-3 macOS (#195); intelligent mic detection (#216); firmware *reporting* groundwork (#240, batch-004 updater button #190); dual-device Mini+Original (#208); **signed packages**, auto-start/login items, onboarding "Welcome Screen" established.

## 0.7–0.1 (2020–2021) — origins

- Mic-controller overhaul, multi-mic, tray controls, Discord support, ARM-mac beta, macOS signing/notarization, device sleep/power monitoring (`0.1.2`), Linux builds updated for Mini firmware (0.0.5/0.0.6) — the product's Linux support predates the current unified client by years.

### Hardware-approach takeaways

1. **Firmware is tunable after sale** — touch sensitivity, USB timing, sleep, brightness, reset/erase commands all shipped as `.hex` updates; the mass-storage bootloader + HID command set is the primitive everything since 2024 is built on.
2. **Identity migrated late and deliberately** — leased VID (2021) → own VID (2023/2024) with an in-app upgrade map so old units receive new-VID firmware (the `20A0→3603` rows) rather than being orphaned.
3. **The app, not the device, owns capability growth** — every new app integration (OBS, FaceTime, Meet multi-tab, Click placeholders) landed software-side first; hardware protocols stayed tiny (one LED byte + three commands).
4. **Click signals a protocol step-change** — host-rendered RGB groups at 20 Hz vs 8-color index+offered effects; expect future hardware (Signal/Two/E-series placeholders) on the richer protocol.
