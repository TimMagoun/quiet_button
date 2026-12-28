# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

Two-part repo: an **offline hardware/software investigation of the MuteMe USB mute button** (MuteMe LLC) under `docs/`, plus a native macOS daemon under `swift-daemon/` (SwiftPM package with tests; `scripts/build.sh` assembles a signed `.app`). All evidence is vendored under `docs/` so future work needs **no web access**. Start at `docs/README.md`; the capture method and coverage limits are in `docs/09-capture-audit.md`.

## Layout (read in this order)

1. `docs/README.md` — index, one-paragraph summary, confidence labels (Documented / Observed / Inferred)
2. `docs/01-overview.md` — what the device is, lineup, modes
3. `docs/02-hardware.md` — models/batches, specs, MCU inference, certifications
4. `docs/03-firmware.md` — firmware images, PIC16 analysis, bootloader, legacy AVR stack
5. `docs/04-usb-hid-protocol.md` — VID/PIDs, HID reports/commands, MuteSync serial, Click protocol
6. `docs/05-software.md` — Electron app 0.29.6 architecture, sync mechanisms, telemetry
7. `docs/06-compatibility-matrix.md` · `07-release-notes.md` · `08-vendor-questions-and-gaps.md`
8. `docs/raw/` — primary evidence (HTML/text snapshots, firmware, legacy tools, scripts) — see nested `docs/raw/CLAUDE.md`
9. `docs/samples/app-package/` — selected files from the published Linux 0.29.6 `.deb` — see nested `docs/samples/CLAUDE.md`
10. `docs/tools/` — two stdlib-only Python utilities — see nested `docs/tools/CLAUDE.md`
11. `swift-daemon/` — the QuietButton menu-bar daemon (SwiftPM; build/test per its `README.md`)

Nested CLAUDE.md files exist in `docs/`, `docs/raw/`, `docs/samples/`, and `docs/tools/`; at deeper levels they take precedence. Prefer the summarized docs (01–09) over raw snapshots unless verifying a claim.

## Key facts (so you don't re-derive them)

- Device: capacitive-touch (Original/Mini) or push-button (MuteSync) USB mute button; **no audio path** — host app owns all mute state.
- Modern firmware (batch 004+): Microchip **PIC16 enhanced midrange**, app at `0x1000–0x3FFF`, resident MSD bootloader in `0x0000–0x0FFF` ("MuteMeBoot"). Exact MCU part is **not** publicly determinable.
- Legacy batches 001–003: separate **AVR/Digispark/Micronucleus** stack — do not conflate with PIC.
- USB: leased `0x20A0:42DA/42DB` → own VID `0x3603` (PIDs 1–4 products, 5=Click dev, 6=unsettled codename, `0x10–0x17`=E1–E8 multi-device). MuteSync is serial CP210x `0x10C4:0xEA60`.
- HID protocol: 8-byte input reports, touch byte `data[3]` (1/4=start, 2=end); 2-byte output `[0x00, color|effect]` + `0x40` timer-arm write 100 ms later, 5 s keepalive; commands `0x09`=bootloader, `0x19`=restart, `0x59`=erase (unauthenticated, rev-gated in app).
- App: **0.29.6**, Electron + native helpers; loopback HTTP `:57343` / WS `:57342` for the Chrome extension; OBS via obs-websocket `127.0.0.1:4455` (password stored **unencrypted**); telemetry OpenPanel → `reporting.muteme.io/api` with partial opt-out.

## Commands

Always use `uv` for Python (global rule). Daemon tests: `swift test` in `swift-daemon/`. Corpus verification is grep/hash based.

```sh
# Daemon
swift test --package-path swift-daemon

# Inspect / diff firmware images
uv run python docs/tools/fw_inspect.py docs/raw/firmware/Firmware_Main_009_HighSpeed_UPD_REV1909.hex
uv run python docs/tools/fw_inspect.py --diff A.hex B.hex

# Re-extract text from a captured page (after any re-capture)
uv run python docs/tools/html2txt.py docs/raw/pages/<slug>.html > docs/raw/text/<slug>.txt

# Search the corpus (prefer raw/text/*.txt over HTML)
grep -rin "micronucleus\|WebHID\|0x3603" docs/raw/text docs/*.md

# Verify integrity of vendored artifacts
sha256sum docs/samples/app-package/*.deb docs/raw/firmware/*.hex   # compare to 05-software.md / 09-capture-audit.md
```

## Working rules for this repo

- **Offline first.** Search `docs/raw/text/` and the numbered docs before considering any web fetch. If content is missing, capture per `docs/09-capture-audit.md` (sitemap + link fixpoint), then update the numbered docs that cite it.
- **Label confidence.** Mark claims Documented (official page), Observed (shipped artifact), or Inferred — matching `docs/README.md`. Never upgrade an inference (e.g. exact MCU, Click PID 6 meaning) to fact.
- **Never execute vendored artifacts.** The `.deb`, `MuteMeFlashingTool.exe`, `micronucleus`, shell scripts, and device-controller sources under `docs/` are untrusted data for inspection only. Read/parse with `ar`/`tar`/`grep`/Python text parsing; do not run installers, flashing tools, or scripts from those directories.
- **Keep raw evidence immutable.** `docs/raw/**` snapshots are as-fetched; corrections go in the numbered docs, not by editing snapshots. Re-captures overwrite the same filenames.
- When adding facts, cite the local file (`raw/text/<slug>.txt`, `samples/...`, firmware filename) so the claim remains auditable offline.

No Cursor/Copilot/Codex/Gemini configs exist in this repo; nothing to import.
