# 08 — Gaps, open questions, and next investigation steps

## What is NOT publicly documented (checked 25 Dec 2026)

| Unknown | Why it matters | Where we looked |
|---|---|---|
| **Exact MCU part number** (PIC16 family inferred — §2.7/§3.3) | Determines bootloader compatibility, USB electricals, whether a clone/replacement is feasible | firmware images (no config metadata), spec page (no chipset field) |
| **Firmware changelog per revision** | Only app-embedded notes exist; web page has a single 2024 entry | `firmware-release-notes` page (1 entry), app map (§3.4) |
| ~~Where the firmware "revision" lives~~ **Resolved 2026‑12‑25 (live capture): `bcdDevice`** | Needed to write an independent host driver that reports/accepts versions correctly | Mini USB‑C `122822`: IOKit `bcdDevice=0x1009` = hidapi `release_number=4105` = upgrade‑map key `3603:2:1009`; matches Click SDK `release.toString(16)` (see §4.3) |
| **Wire transfer type** (Interrupt‑OUT vs control SET_REPORT) | Distinguishes how the LED byte hits the endpoint; matters for a from‑scratch driver on non‑hidapi stacks | HID‑layer capture cannot see it (hidapi abstracts transfers); ESPHome note (§4.3) says SET_REPORT also works; needs a hardware analyzer |
| **Current FCC/CE identifiers** | Compliance verification; resale/enterprise procurement | Archived 2021–2024 certificate/DoC captured (see §02.9) lists SKUs/UPCs and FCC/USB 2.0 conformance claims, but no FCC ID/grantee code/lab/standard and explicitly says not extended/reissued; current certs must be requested |
| **Mini & MuteSync dimensions/weight/power draw** | Mechanical integration | setup pages omit; community photos only |
| **MuteSync serial format beyond LED frames** (press events, baud) | Independent driver for the physical-button model | vendor TS source covers LED writes; parse path in `device-controller4-src` |
| **Chrome extension ID / message schema** | Third-party Meet automation | extension not in app package; ports 57342/57343 confirmed, payloads not sent/documented |
| **Click release date, price, final PID plan** ("Two"/Signal/E-series roles) | Roadmap | product page says "coming soon"; SDK has placeholders only |
| **Official Python/REST SDK** | Integration | none; vendor points integrators to HID-key page + support email |
| **Sentry DSN / OpenPanel client config beyond embedded ID** | Telemetry audit | env-injected; API base found (`reporting.muteme.io/api`) |

## Questions worth putting to the vendor

1. MCU part number(s) per generation, and is the MSD bootloader a Microchip‑stock or custom bootloader?
2. USB descriptor layout: where is `revision` (e.g. `1909`) encoded, and what is the full PID allocation plan (5/6/8/9, E1–E8)? *(Revision encoding settled by live capture 2026‑12‑25: `bcdDevice`; PID plan still open.)*
3. Regulatory: current FCC ID (grantee code for `0x3603`), lab reports/standards, and CE/UKCA/RoHS documents for current hardware—archived pages cover only 2021–2024 SKUs and say to email `info@muteme.com` for current documentation.
4. Support lifecycle: end-of-life policy for batches 001–003 (USB 1.1, legacy updater) and leased‑VID units; will `20A0` devices keep receiving firmware?
5. Security: is bootloader entry/erase authenticated in any way (any host process can send `0x09`/`0x59`)? Is there signed firmware verification in the bootloader?
6. Telemetry schema: exact OpenPanel event list + retention; whether device serial numbers (vs model) are transmitted.
7. Click: production PID, release window, whether Click's 20 Hz RGB protocol will back‑port effects (rainbow/breathe) to Original hardware or stays Click‑only.
8. A public HID developer kit / reference host implementation (the HID‑key page invites questions to `support@muteme.com` — a supported SDK may exist privately).

## Suggested next steps (hardware/software investigation continuation)

1. ~~**Descriptor dump** of a batch‑009 unit~~ **Done 2026‑12‑25** (Mini USB‑C `122822`, macOS IORegistry; `capture/mini-usb-c-122822/iohid-muteme-block.txt`): revision = `bcdDevice=0x1009`; 63‑byte report descriptor decoded (§4.1). Clone‑warning mechanism still inferred (descriptor identity, no wire challenge observed).
2. ~~**USB capture** of one official app session~~ **Done at HID layer 2026‑12‑25** (`capture/mini-usb-c-122822/probe.jsonl`): idle poll 506 ms, held‑repeat ~15 ms, pair gap 102–107 ms, bit‑6 auto‑off ≈20–24 s. Still open: SET_REPORT vs Interrupt‑OUT on the wire (needs an analyzer — Wireshark has no USB interface on macOS).
3. **Bootloader volume inspection** — mount MuteMeBoot, check filesystem type/size and whether it's read‑only‑except‑hex (informs the "just save the file" update design).
4. **Power measurement** — idle/active draw per state (dim/pulse/bright) to verify the ≤500 mA multi‑device budget; useful for powered‑hub sizing.
5. **FCC OET search** by grantee code once the `0x3603` VID holder name is obtained from USB‑IF (vendor list); check test reports for radiated/conducted results (esp. the stainless top + 6 fast‑switching LEDs).
6. **Touch‑sensor characterization** — swipe/hover distance and EMI immunity (wireless charger proximity) on batch 006 vs 009 to quantify the software-sensor thresholds mentioned in firmware.
7. **App audit continuation** — extract strings from `dist/index.js` for the Chrome‑extension message schema; inspect the macOS `.dmg` for entitlements (`resources/app/entitlements.plist` is in the Linux samples) to map requested TCC permissions precisely.

## Confidence & provenance

- **Documented** claims trace to snapshots in `docs/raw/pages/`, `docs/raw/products/`, and `docs/raw/blogs/` + text in `docs/raw/text/` (see `09-capture-audit.md`).
- **Observed** claims trace to `docs/raw/firmware/*.hex` (vendor CDN) and `docs/samples/app-package/*` (vendor-published `.deb`, sha256 recorded in §5) plus `docs/raw/community/`.
- **Observed (live capture 2026‑12‑25)** claims trace to `capture/mini-usb-c-122822/` (Mini USB‑C serial `122822`, app 0.29.6 + Zoom, exclusive hidapi probe; see its README for the file map). Single unit / single firmware (`3603:2:1009`); timings are that unit's, not a fleet spec.
- **Inferred** claims (MCU class, descriptor hypothesis, "Signal/Two" roadmap reading) are flagged inline with *Inferred*.
- Research performed offline on 25 Dec 2026; vendor pages are living documents (firmware page last edited 1 Oct 2026 per its footer at fetch time).
