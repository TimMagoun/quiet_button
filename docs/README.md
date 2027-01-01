# MuteMe — offline documentation set

A self-contained research pack about the **MuteMe** family of physical mute buttons (hardware, firmware, USB‑HID protocol, and companion software), gathered from publicly available sources on **25 Dec 2026** and stored locally so no further web access is needed to reuse it.

Everything here lives under `docs/` in the project root (`/Users/timmagoun/Projects/hw_profile_muteme/`).

## How to use this set

| File / folder | Contents |
|---|---|
| `01-overview.md` | What MuteMe is, why it exists, product lineup, company, pricing |
| `02-hardware.md` | Models and generations, mechanical/electrical specs, power, touch sensor, LEDs, certifications (or lack of), MuteSync & Click hardware |
| `03-firmware.md` | Firmware files, naming, memory map, PIC16 analysis, bootloader, variant diffs, embedded upgrade map |
| `04-usb-hid-protocol.md` | USB IDs (incl. undocumented/internal), HID reports for Original/Mini/Click/MuteSync serial, commands, Linux permissions |
| `05-software.md` | Desktop app architecture (Electron + native helpers), versions, sync levels, integrations by app, servers/ports, telemetry, updates |
| `06-compatibility-matrix.md` | App × OS sync matrix and meaning of sync levels 1–3 |
| `07-release-notes.md` | Condensed version-by-version history (hardware-relevant highlights called out) |
| `08-vendor-questions-and-gaps.md` | What is *not* public (modern MCU part number, current FCC ID/certificates, extension schema, etc.) and questions to ask the vendor |
| `09-capture-audit.md` | Completeness audit: sitemap/link checks, capture counts, hashes, and scope limits |
| `10-hardware-integration-guide.md` | Signals a new hardware button device must offer/accept to work with the official app and/or the QuietButton daemon (descriptors, input/output reports, Click/MuteSync variants, lifecycle, conformance checklist) |
| `raw/pages/` | Raw HTML snapshots of the complete English `/pages/*` set (107 pages, incl. the WebHID diagnostic tool page and conformity records) |
| `raw/products/` / `raw/blogs/` | Product, collection, and blog-article HTML snapshots (implementation-relevant posts retained) |
| `raw/text/` | Plain-text extractions of all captured pages (source for most of the above docs) |
| `raw/firmware/` | The 24 official application firmware images (16 standard + 8 numbered multi-device) |
| `raw/files/` | Legacy update artifacts: Windows driver ZIP (extracted), flashing tool, `MuteMeFlash.sh`, Micronucleus, and five legacy `1XX`–`5XX` AVR firmware variants |
| `raw/scripts/custom-js/` | Vendor website JavaScript for browser tests/demos/WebHID-adjacent pages |
| `raw/sitemaps/` / `raw/agents.md` | Site sitemaps and agent/commerce discovery document |
| `raw/community/` | Community reverse-engineering notes and reference implementations |
| `samples/app-package/` | Samples copied from the published Linux `.deb`: package metadata, helper shell scripts, device-controller TypeScript source, firmware-upgrade map, OBS protocol notes |
| `tools/fw_inspect.py` | Offline Intel-HEX inspector used for the firmware analysis |
| `tools/html2txt.py` | HTML→text extractor used to produce `raw/text/` |
| `../capture/mini-usb-c-122822/` | **Live capture 2026‑12‑25** (Mini USB‑C serial `122822`, app 0.29.6 + Zoom; HID‑layer, no analyzer): `FINDINGS.md` (canonical write‑up — handshake verdict, 506 ms idle poll, ~15 ms held‑repeat, 102–107 ms LED pair gap, bit‑6 ≈20–24 s auto‑off, 0.8–2.9 ms visual sync), `probe.jsonl`/`probe.py`, app‑log snapshots, descriptor dumps |
| `../capture/virtual-vs-daemon-research-2026-12-25.md` | macOS+Zoom decision research: OS-virtual dext vs in-daemon mock vs MCU clone vs real device; Swift/Rust/Python/community-driver comparison (*Inferred* recommendations; Apple-page caveats in its §8) |
| `../capture/zoom-spike-2026-12-25/` | **Throwaway Python prototype (not the daemon)** against the real Mini USB-C + Zoom 7.3.0.93366: `EXPERIMENTS.md` (full chronology/failures/limitations — canonical spike record), `README.md` (short summary), `spike.py`, `spike.jsonl`/`run-stdout.log` (final preserved run: 14 taps, 16 reverse-sync events) |

**Confidence labels used throughout:**

- **Documented** — stated on an official MuteMe page (snapshot in `raw/`).
- **Observed** — found in a shipped artifact the vendor publishes (firmware image, app package) and reproduced in `samples/`, or measured live on hardware (`capture/mini-usb-c-122822/` and `capture/zoom-spike-2026-12-25/`, flagged *live capture*/*spike* inline).
- **Inferred** — my engineering inference from the above; treat as a hypothesis.

App references are to the **Linux x64 build 0.29.6** unless noted. Internal/vendor codenames found in shipped code are flagged as *internal*.

## One-paragraph summary

MuteMe is a desktop “presence” button: a USB-C device with a capacitive touch pad and a ring of RGB LEDs that mirrors and controls your microphone mute state during video calls. It has no audio path of its own — a companion Electron app (Windows/macOS/Linux) watches your meeting apps and the OS audio stack, and talks to the button over USB HID so the light color always matches reality. Hardware generations moved from a leased USB VID (Clay Logic `0x20A0`) to MuteMe's own VID (`0x3603`) at batch 009; the touch sensor changed from a discrete hardware part (batches 001–005) to software sensing (006+), which firmware can tune. The current desktop app is version 0.29.6 and the current firmware revision series is `19xx` (high-speed) / `18xx` (long-range).

## Quick answers

- **What does it do?** Toggles mic mute with a physical control and shows status (red = muted, green = live, dim/pulse variants) so people nearby can see you're live. Modes: toggle, toggle-on-press (older), push-to-talk, push-to-mute. Optional MuteMe+ features add dictation and shortcut actions.
- **How does it connect?** Wired USB only (USB-C on Original; USB-A or USB-C on Mini). Driverless HID (no kernel driver) — but the companion app must be running for sync.
- **Does audio pass through it?** No. It never touches audio; it only switches the host's mic/app mute state.
- **Can other software drive it?** Yes — the protocol is simple enough that community drivers exist (Linux/ESP32/Home Assistant, Bitfocus Companion). See §4.

## Source list (primary)

- Vendor site: <https://muteme.com> — English pages, products, collections, blog articles, sitemaps, and `agents.md` snapshotted under `raw/` (see `09-capture-audit.md` for coverage and limits).
- Firmware images: 24 files in `raw/firmware/` from <https://muteme.com/pages/firmware> and the multi-device guide; legacy AVR variants and flashing tools in `raw/files/legacy-flashing/`.
- App package: `docs/samples/app-package/muteme-muteme-client_0.29.6_amd64.deb` (sha256 in `05-software.md`).
- Community: `raw/community/`.
- Live hardware capture (2026‑12‑25): `capture/mini-usb-c-122822/FINDINGS.md` + `probe.jsonl` (Mini USB‑C `3603:2:1009`, serial `122822`).
- Zoom spike (2026‑12‑25): `capture/zoom-spike-2026-12-25/EXPERIMENTS.md` + `spike.jsonl` (throwaway prototype; limits in §4).

> Note on dates: the vendor's release-note page uses an unusual date format (e.g. `11-12-2026` for 0.29.6); these are reproduced as published.
