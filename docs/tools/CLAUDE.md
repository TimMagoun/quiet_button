# CLAUDE.md — docs/tools/

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Two stdlib-only Python utilities (the daemon under `swift-daemon/` is separate Swift code). Always run via `uv` (project rule). There are no tests — verify by running against known inputs and comparing to the numbers recorded in `../03-firmware.md` / `../09-capture-audit.md`.

## `fw_inspect.py` — Intel HEX firmware inspector

```sh
uv run python docs/tools/fw_inspect.py docs/raw/firmware/Firmware_Main_009_HighSpeed_UPD_REV1909.hex
uv run python docs/tools/fw_inspect.py --diff raw/firmware/Firmware_Main_1E_HighSpeed_UPD.hex raw/firmware/Firmware_Main_8E_HighSpeed_UPD.hex
```

Parses record types 00/02/04, builds little-endian 16-bit word maps, prints populated ranges, entry/config regions, and word-level diffs (grouped ranges). Expectations to validate against: Main 009 has 5,837 words over `0x1000–0x10011`; HS vs LS 009 differ in 21 words; MiniA vs MiniC in 2 words (`RETLW` table); numbered 1E–8E differ only at `0x3144`. Works on legacy AVR hex too (byte ranges differ; word view is still useful for diffs). The `.hex` inputs are data — the script only parses them as text; don't import/execute anything from `raw/files/`.

## `html2txt.py` — captured-page text extractor

```sh
uv run python docs/tools/html2txt.py docs/raw/pages/<slug>.html > docs/raw/text/<slug>.txt
```

HTMLParser-based; skips script/style/svg, captures `main`/`article`/page-content regions when present. Used to produce all of `../raw/text/`. After any re-capture of a page, regenerate its `.txt` with this tool so text and HTML stay in sync. Known limitation: imperfect on heavily script-driven pages (e.g. outlet demos) — the HTML in `raw/pages|products|blogs` remains the source of truth.
