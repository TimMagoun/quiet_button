# CLAUDE.md — docs/samples/

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Selected material copied from the vendor-published Linux x64 app package **0.29.6** (`.deb` kept here, sha256 in `../05-software.md`). This is primary evidence for the software/protocol claims in `../04` and `../05` — treat as Observed.

## Contents (`app-package/`)

- `muteme-muteme-client_0.29.6_amd64.deb` — full package (129 MB). **Do not install or execute.** Inspect read-only with `ar x` + `tar xf` into a scratch dir outside the repo if you need more than what's copied here.
- `app-package.json`, `app-update.yml` — identity (`@muteme/muteme-client` 0.29.6) and update feed (`https://muteme.io/update/linux_64/`).
- `firmware-map.json` — the app's embedded `VID:PID:revision → firmware file + notes` upgrade table (parsed offline; source of §03.4).
- `dist-scripts/*.sh` — udev-rule generator/reader, PulseAudio installer, tray-indicator installer. Read as text; they show Linux permission model (`69-muteme.rules`, `0660`/`uaccess`, sudo/doas/pkexec).
- `device-controller4-src/` — vendor TypeScript for the serial/MuteSync + discovery runners (`sdks/MuteMeOriginals`, `MuteMeClick`, `common/`, `discovery/match.ts`). HID Originals protocol is identical in the sibling controller copies referenced in `../04` §4.7; this copy is the one retained.
- `OBS_WEBSOCKET_PROTOCOL.md` — vendored obs-websocket 5.x notes backing §05's OBS section.

## Notes

- The full extracted app tree (508 MB, incl. minified `dist/index.js`) was inspected during research to derive ports/endpoints/telemetry; only the files above were kept. Re-extract from the `.deb` if you need other slices — parse as text, never run.
- Claims sourced here should be labeled **Observed** and cited by filename.
