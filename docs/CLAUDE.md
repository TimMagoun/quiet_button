# CLAUDE.md — docs/

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

`docs/` is the entire deliverable: HTML capture, text extraction, and the vendor's shipped artifacts reproduced — so the investigation can be reused offline. Read `README.md` in this folder first (index + confidence labels), then the numbered files. `09-capture-audit.md` documents capture completeness and scope limits; consult it before claiming something is "not public".

## File roles

- `01-overview.md` … `08-vendor-questions-and-gaps.md` — hand-written synthesis. Edit these; cite evidence as `raw/text/<slug>.txt`, `samples/...`, or a firmware filename.
- `09-capture-audit.md` — coverage table, hashes, re-audit method. Update it whenever capture scope changes.
- `raw/` — immutable as-fetched evidence (see nested `raw/CLAUDE.md`).
- `samples/app-package/` — selected material from the published Linux 0.29.6 `.deb` (see nested `CLAUDE.md` there).
- `tools/` — `fw_inspect.py`, `html2txt.py` (see nested `CLAUDE.md` there). The daemon lives outside this directory under `swift-daemon/`; nothing here builds or runs it.

## Editing rules

- Keep the Documented / Observed / Inferred labeling scheme from `README.md`.
- Don't copy large raw passages into the numbered docs; link to `raw/text/<slug>.txt` instead (release-notes full text lives there, only a digest in `07-release-notes.md`).
- Date-sensitive facts (app 0.29.6, firmware 19xx/18xx, certs 2021–2024) are as of 25 Dec 2026 capture; refresh via re-capture, not memory.
- This directory has no build/test step (the daemon's suite is `swift test` in `swift-daemon/`). Verify edits with `grep` against `raw/text/` and, for firmware claims, re-run `tools/fw_inspect.py`.
