# 09 — Capture audit: what's offline, and what's out of scope

Audit performed 25 Dec 2026 against Shopify sitemaps, internal `/pages/*` links, product/collection/blog links, file links, and custom script references.

## Coverage

| Area | Captured locally | Verification |
|---|---:|---|
| English `/pages/*` HTML | 107 pages in `raw/pages/` | All 107 sitemap page URLs captured; fixpoint check found no missing linked `/pages/*` slug |
| Plain text | 171 text files in `raw/text/` | Includes pages, products (`product-*.txt`), blogs (`blog-*.txt`), collections |
| Products | 15 HTML/product texts in `raw/products/` + `raw/text/` | Original, Mini, MuteSync, Engraved, Enterprise Packs, Evaluation Package, Personalized Engravings, hubs/cables |
| Blog/articles | 46 HTML files in `raw/blogs/` | Sitemap article set captured; hardware-relevant posts analyzed (prototypes, batch 06/07, +26 g, MuteSync acquisition, Teams API/accessibility, Intel Mac support, Whisper dictation) |
| Collections | accessories/devices/enterprise-customs pages saved as `raw/collections-*.html` | Included for completeness |
| Sitemaps / agent docs | 6 XML sitemaps in `raw/sitemaps/`; `raw/agents.md` | English sitemaps used for audit; localized FR/DE/ES sitemaps not separately mirrored (same handles) |
| Firmware | 24 modern `.hex` in `raw/firmware/` | 16 standard + 8 numbered multi-device (`Firmware_Main_1E…8E`) |
| Legacy update files | `raw/files/`, `raw/files/legacy-flashing/` | Driver ZIP + extracted INF/scripts, Windows flashing EXE, macOS `MuteMeFlash.sh`, `micronucleus`, five legacy AVR firmware variants `1XX`–`5XX` |
| Custom website JS | 19 files in `raw/scripts/custom-js/` | Includes WebHID-adjacent/demo/download/release-note/microphone/webcam tooling scripts; inline WebHID tool code is inside `raw/pages/testwebhid.html` |
| App package | Linux `.deb` and selected extracted source/metadata in `samples/app-package/` | sha256 in §05 |

## Notable implementation content now captured

- **WebHID diagnostic tool** (`/pages/testwebhid`): exact device filter list, `sendReport(0x00, [color])`, `[0x09]` bootloader, `[0x19]` restart, incoming touch parsing. This is runnable vendor JavaScript preserved in the page HTML.
- **Compliance records**: archived 2021–2024 FCC/USB 2.0 certificates/DoCs with SKUs/UPCs/HS code (`raw/text/certificate-of-conformity.txt`, `raw/text/declaration-of-conformity.txt`), plus vendor instruction to request current documents from `info@muteme.com`.
- **Meeting-app implementation guides**: Zoom global shortcut + visible controls + Accessibility; Teams native Accessibility migration and deprecated local API history/deprecation in summer 2026; Google Meet/OS-level-only distinction; OBS WebSocket auth/port and unencrypted local password storage; Slack Full Sync on macOS 0.29.6; Discord/Webex/FaceTime/GoToMeeting permission and window-state caveats.
- **Extension**: current published notes say v1.6.4 (Sep 2024), multi-tab and resize fixes, Chrome-profile + desktop-app requirements. Extension ID/message schema remains unpublished.
- **Dictation**: Whisper Base model, 148 MB download, offline operation, sample-audio speed check, live preview/silence timer/unload behavior, platform paste differences.
- **Deployment/support**: enterprise MSI commands (`msiexec /i … /quiet /norestart`, `/x` uninstall), per-user vs system-wide install, beta/production channels, rollback guidance, log locations, app-data reset effects.
- **Legacy flashing stack**: Micronucleus/Digispark/libusb/CDC drivers and five AVR firmware variants, preserved but **not executed**.
- **Browser tools**: microphone/webcam/meeting-readiness pages and their local-processing/limits (do not upload media; tab-memory retention/quotas).

## Scope limits (deliberate)

- **Localizations excluded:** `fr/`, `de/`, `es/` page/product variants were not separately mirrored. English handles are captured; localized HTML would duplicate the same technical content.
- **Storefront/analytics JS:** generic Shopify/checkout/analytics bundles were not mirrored except vendor custom theme/tool scripts. Commerce checkout behavior is out of scope for the hardware/software investigation.
- **Large installer binaries:** only the Linux 0.29.6 `.deb` is retained locally. Windows/macOS installers and the beta Linux packages are referenced by URL in `raw/pages/*` and §05; the captured sitemap/link audit found no additional public firmware/protocol files beyond those inventoried.
- **EULA/terms:** captured (`policies-app-eula`, `terms-of-service`, app privacy statement) and summarized where relevant; they state non-reversibility/non-derivative restrictions but do not disclose protocols.

## Hashes for key newly captured artifacts

```text
fd86213c72342dd85e89adbf876a2d0640f725150f00768bdf31335d7dd5aa4a  raw/firmware/Firmware_Main_1E_HighSpeed_UPD.hex
0be73e7eab74691b1d0e764fdae935e5fcc865b4eb34d4cda9b8077614f8e137  raw/firmware/Firmware_Main_8E_HighSpeed_UPD.hex
76fc1ec08bc0c36dbb397d94f6c662b62c12af0372ec45bd20a58fbc9ff54303  raw/files/MuteMeDrivers.zip
f4e275bc72222a19772d28c9237de0f4df9dc3c6e79189dfae1f2db8e0db6ef9  raw/files/MuteMeFlashingTool.exe
106e0412ce71d36fc89a58658d67c9a7c8e33db828c95fd14406e8ce58efe2b3  raw/files/legacy-flashing/MuteMeFlash.sh
5a1f6754c8b24a614e4b9e49924c419fe722295ba653658df3d9ab643d8541d3  raw/files/legacy-flashing/micronucleus
b905be23a6dec59ea7f9499c03ad5d3bdbf4c94a3e493abed9f06cf110e1c0c6  raw/files/legacy-flashing/firmware/1XX.hex
d0d19c06c17e31a640455e1c8fc2975b6689295038773442c856d835f7111c07  raw/files/legacy-flashing/firmware/2XX.hex
10eab5dd26bdb87ebcacc0d21a6cfda3a786fd3aae0d62c052af18d221416bba  raw/files/legacy-flashing/firmware/3XX.hex
e6cc45f303176fb6748fb05eff8cc2edcb358e6850fa405541bba4a7b8c90024  raw/files/legacy-flashing/firmware/4XX.hex
be5fb9b74ce754f9bd3b450487b26fbaf7b40fd7b58200266cd7f37fac591894  raw/files/legacy-flashing/firmware/5XX.hex
```

## Re-audit method

1. Download English sitemaps (`sitemap_pages_1.xml`, `sitemap_products_1.xml`, `sitemap_collections_1.xml`, `sitemap_articles_1.xml`, `sitemap_blogs_1.xml`, `sitemap_agentic_discovery.xml`).
2. Extract every `<loc>` and compare against `raw/pages`, `raw/products`, `raw/blogs`.
3. Extract all internal `/pages/*`, `/products/*`, `/blogs/*`, `/collections/*`, and file-extension links from captured HTML; fetch any slug/file not present.
4. Re-run targeted searches in `raw/text/` for `WebHID`, `bootloader`, `Accessibility`, `Automation`, `WebSocket`, `4455`, `57342`, `57343`, `MuteMeBoot`, `erase`, `micronucleus`, `Digispark`, `CP210`, `Whisper`, `MSI`, and `log`.
