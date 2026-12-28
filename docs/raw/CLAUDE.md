# CLAUDE.md — docs/raw/

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Immutable, as-fetched evidence. **Do not edit files here** (except by re-capturing an overwrite); corrections and interpretations belong in `../01–09` docs. This folder is also where a new agent should look *before* the web.

## Contents and naming

| Dir | Content | Notes |
|---|---|---|
| `pages/` | 107 English `muteme.com/pages/<slug>.html` snapshots | Includes runnable inline JS (e.g. `testwebhid.html` WebHID filters/commands) — page source is evidence |
| `products/` | Product/collection HTML (Original, Mini, MuteSync, Engraved, Enterprise Packs, hubs/cables) | |
| `blogs/` | 46 news articles | Hardware-relevant: prototypes, batch 06/07, +26 g, MuteSync acquisition, Teams API deprecation |
| `text/` | Plain-text extractions (`<slug>.txt`, `product-<x>.txt`, `blog-<x>.txt`) | **Search these first** — `grep -rin … ../raw/text` |
| `firmware/` | 24 modern Intel HEX (16 standard + `Firmware_Main_1E…8E` numbered) | Analyze with `../tools/fw_inspect.py`; numbered set differs only at word `0x3144` = `RETLW 0x3410–0x3417` |
| `files/` | Legacy artifacts: `MuteMeDrivers.zip` (+ `-extracted/` INF/scripts), `MuteMeFlashingTool.exe`, `legacy-flashing/` (`MuteMeFlash.sh`, `micronucleus`, `firmware/1XX.hex`…`5XX.hex`) | AVR/Digispark stack for batches 001–003. **Never execute** any of it |
| `scripts/custom-js/` | 19 vendor theme/tool JS files | Browser tests, demos, WebHID-adjacent code |
| `sitemaps/` | 6 Shopify sitemap XMLs | Source of the capture audit in `../09-capture-audit.md` |
| `agents.md` | Store agent/commerce discovery doc | UCP/Shop skill; out of scope for hardware analysis |
| `community/` | Third-party protocol notes/impls (mutemagic-rs, mutebtn, ESPHome, Arduino clone) | Independent observations; treat as Observed, not vendor-documented |

## Re-capture procedure

1. Fetch all English sitemap `<loc>` URLs (`sitemap_pages_1.xml`, `sitemap_products_1.xml`, `sitemap_articles_1.xml`, etc.).
2. Extract internal `/pages/*`, `/products/*`, `/blogs/*`, `/collections/*` and file-extension links from captured HTML; fetch anything missing (fixpoint).
3. Regenerate text: `uv run python ../tools/html2txt.py <page>.html > text/<slug>.txt` (product/blog prefixes as above).
4. Download any newly linked firmware/files into `firmware/` or `files/`; record sha256 in the audit doc.
5. Update `../09-capture-audit.md` counts/hashes and fold findings into the numbered docs.

Localized (`fr/de/es`) variants and generic Shopify/analytics JS are deliberately not mirrored — see the audit doc.
