# 03 — Firmware

Local copies: `docs/raw/firmware/` (24 modern files: 16 standard + 8 numbered multi-device); legacy batch 001–003 artifacts are in `docs/raw/files/legacy-flashing/`. Inspector: `docs/tools/fw_inspect.py` (run with `uv run python docs/tools/fw_inspect.py …`).

## 3.1 Where firmware comes from

*Documented* (`raw/text/firmware.txt`): Intel HEX files hosted on the vendor's Shopify CDN (`cdn.shopify.com/s/files/1/0522/8127/8617/files/…`). Two delivery paths:

1. **In-app auto-update** (default since app 0.23.4, Jul 2024): app detects the connected device's VID:PID:revision, picks the file from an embedded map (§3.4), sends the bootloader/erase/reset HID commands, and walks the user through saving the `.hex` to the bootloader volume.
2. **Manual page** (recovery/support-directed): user downloads the `.hex` and saves it directly onto the `MuteMeBoot` USB volume the device mounts in bootloader mode. The page warns to save *straight to the device* (not via the local disk first — "especially on macOS").

Also: two WebHID browser paths in desktop Chrome/Edge. The firmware page's minimal tool puts a device into bootloader mode; the standalone diagnostic page at `/pages/testwebhid` additionally sends a single LED color, clears color on disconnect, and sends `[0x19]` for restart. The saved page HTML contains the exact filter list and JavaScript. It does not download/install firmware and does not expose erase; quit the desktop app first because only one controller should own the device. Restart is not universal—on some models it can enter bootloader instead.

## 3.2 Naming scheme and current files

`Firmware_<Model>_<Batch>_<Speed>_UPD_REV<nnnn>.hex`

| Model token | Batch | High-speed (recommended) | Long-range / low-speed |
|---|---|---|---|
| `Main` (Original) | 004 | `…_REV1904.hex` | `…_REV1804.hex` |
| `Main` | 005 | `…_REV1905.hex` | `…_REV1805.hex` |
| `Main` | 006 | `…_REV1906.hex` | `…_REV1806.hex` |
| `Main` | 007 | `…_REV1907.hex` | `…_REV1807.hex` |
| `Main` | 008 | `…_REV1908.hex` | `…_REV1808.hex` |
| `Main` | 009 | `…_REV1909.hex` | `…_REV1809.hex` |
| `MiniA` (USB-A) | 001 | `…_REV1909.hex` | `…_REV1809.hex` |
| `MiniC` (USB-C) | 001 | `…_REV1909.hex` | `…_REV1809.hex` |

Revision reading: `19xx` = high‑speed series, `18xx` = long‑range series; the last two digits track the batch (`…04` … `…09`). The app's own command-allowlist (§4) also accepts older families `1604–1609`, `1699`, `1704–1709`, `1899`, `1998` (1938-style dev/test revisions exist: `Firmware_Main_000_…_REV1998/1899` are linked from the app map).

**Speed options:** *High speed* is "recommended for most users"; *long range / low speed* targets long cables and deep hub chains. These are **different USB operating configurations of the same copper** (see §3.3), not overclocking.

## 3.3 Binary analysis (observed)

All 24 modern files in `raw/firmware/` are Intel HEX (record types 00 data / 04 extended-linear / 01 EOF). Decoding with `docs/tools/fw_inspect.py`:

- **Instruction set:** Microchip **PIC16 enhanced midrange** (16‑bit little‑endian words; opcodes confirm `MOVLP` `0x3180–0x31FF`, `RETLW` `0x3400–0x34FF`, `MOVLW` `0x3000–0x30FF`, `GOTO` `0x2800+`, `CALL` `0x2000+`, bit ops). Entry code at `0x1000` begins `3188 281C 319C 2C6B 147E …` (MOVLP 8; GOTO; MOVLP 0x1C; CALL …).
- **Layout** (identical across all public images):

  | Byte range | Words | Content |
  |---|---|---|
  | `0x0000–0x0FFF` | — | **not present** in update files → resident bootloader |
  | `0x1000–0x1FFD` | app code | application start, vectors/trampolines at `0x1FF8+` |
  | `0x2000–0x2007`, `0x200A–0x31D1` | app code + tables | gap at `0x2008–0x2009`; `RETLW` string/table data ends ~`0x31D0` |
  | `0x31D2–0x343F/5A` | gap | varies by batch (004 starts later) |
  | `0x3440–0x3FFF` | app code | last page ends with `3FF8:3FC0 3FFA:083D 3FFC:3FC1 3FFE:0008` patterns (SFR‑shadow/config-ish tail in flash) |
  | `0x10000–0x10011` | 6 words `0x3FFF` | configuration words, factory-erased in every file |

  Application size ≈ 5,850–5,900 words (~11.7 KB). The 4K‑word (8 KB) hole at the bottom + mass‑storage bootloader presenting as "MuteMeBoot" is the classic **PIC32/PIC16 USB‑MSD bootloader** arrangement; the app portion is deliberately placed above it by the linker.
- **High‑speed vs long‑range:** Main 009 pair differs in **only 21 instruction words**, all at peripheral‑setup sites (`0x10AA, 0x10B0, 0x10BA, 0x1330–0x1418, 0x1D72, 0x20C0, 0x2B5C, 0x314A`) — `MOVLW` immediates and one `RETLW` byte (`0x3419` vs `0x3418`). I.e. a small set of register timing constants (USB oscillator/PLL trim, touch polling, timeouts) parameterizes the two builds from one codebase.
- **MiniA vs MiniC:** differ in **exactly 2 words**, both `RETLW` table entries (`0x3114`: `0x3441` vs `0x3443`; `0x318C`: `0x3403` vs `0x3402`) — consistent with a model‑ID/descriptor byte, not separate hardware logic.
- **Batch drift:** 004→009 has 1,075 differing words across 37 ranges (touch/USB/LED areas per vendor notes). No plaintext strings (no version banner).

Exact MCU part number cannot be proven from these images (no config metadata; config words ship erased). The usage pattern — PIC16 enhanced midrange + native USB HID + MSD bootloader in the first 4K words — narrows it to Microchip's USB‑capable PIC16F145x / PIC16F188xx‑class parts (8–32K words flash). Vendor has not published the part (§8).

## 3.4 The embedded upgrade map (in the app, observed)

The desktop app ships a built‑in table keyed by `VID:PID:revision` → target file, notes, and release date (all dated **2 Oct 2025** in 0.29.6). Extracted to `docs/samples/app-package/firmware-map.json`:

| Current device (VID:PID:rev) | → Install | Notes (abridged) |
|---|---|---|
| `3603:1:1998` | `Firmware_Main_000_LowSpeed_UPD_REV1899.hex` | "…move to a LowSpeed device with both reset and erase features…" |
| `3603:1:1899` | `Firmware_Main_000_HighSpeed_UPD_REV1998.hex` | inverse migration |
| `3603:1:1509` | `Firmware_Main_005_HighSpeed_UPD_REV1905.hex` | sleep fix, touch, brightness, reset cmd, bootloader entry |
| `20A0:42DA:1005` | `005A` REV1905 | same (leased‑VID units) |
| `20A0:42DA:1008` | `007` REV1907 | … |
| `20A0:42DA:1007` | `008` REV1908 | … |
| `20A0:42DA:1009` | `005A` REV1905 | … |
| `20A0:42DA:1309` | `006` REV1906 | … |
| `3603:1:1009` | `009` REV1909 | "Improved USB communication for longer cables/hubs…" |
| `3603:2:1009` | `MiniC_001` REV1909 | … |
| `3603:3:1009` | `MiniA_001` REV1909 | … |
| `20A0:42DB:2005` | `MiniGeneric_001` REV1909 | leased Mini → own VID `3603:4` |

Reading the revision encoding: the last two digits of the current revision = batch (04…09); units on the leased VID `20A0` report revisions in the `1xxx` family. Note `3603:1:1509` → target rev `1905` means a batch‑005 device on the new VID also gets the 1905 firmware, *not* a 1909 file — the page's "match your batch exactly" warning applies even across the VID migration.

App firmware features gating (`restartDevice`/`eraseDevice` accept revs `1604–1609, 1699, 1704–1709, 1804–1809, 1899, 1904–1909`, and `1998` for testing — from the SDK source).

## 3.5 Bootloader, erase, reset

| Action | HID command (§4) | Effect |
|---|---|---|
| Enter bootloader | `[0x00, 0x09]` | reboots into MSD mode; mounts as **MuteMeBoot**; drop the matching `.hex` on it |
| Software restart | `[0x00, 0x19]` | device resets without unplug (supported revs only) |
| Erase firmware | `[0x00, 0x59]` | wipes app; only the correct firmware restores it (support-directed only) |

`*` "Do not select erase mode unless Support has instructed it" (device-tools page). Exiting regular bootloader without updating = unplug/replug. BitLocker/organizational USB‑storage policies can block the write — the app detects BitLocker and warns (0.23.9).

Legacy batches 001–003 use a separate AVR/Digispark/Micronucleus flow and are excluded from the MSD method. Details and artifacts are in §3.8. Automatic-update failures usually involve cable/hub stability, blocked downloads, or permission to write the temporary `MuteMeBoot` removable volume. The vendor expressly says not to disable SIP, antivirus, or managed-device policy; erase does not bypass a USB-storage restriction (`raw/text/automatic-firmware-update-failure.txt`). On macOS, removable-volume access and USB-accessory approval are separate prompts.

## 3.6 Firmware release notes (public record is thin)

The dedicated page (`raw/text/firmware-release-notes.txt`) contains exactly **one** dated entry — the **22 Jul 2024** rollout (app 0.23.4), which introduced in‑app auto‑updates:

- Fixed sleep when no color selected; USB comm changed for cable/hub issues; brightness slightly up; device‑reset support; improved bootloader entry; touch interference reduced on batch 006+; unified codebase for batch 004+ with per‑model files; **adopted MuteMe‑specific VID/PIDs**.

Per‑file changelogs live in the app's embedded map (§3.4) rather than on the web. The Jul 2024 unification is visible in the binaries: all 004+ images share the same structure/entry code, and 006+ touch tuning is a parameter change, not a fork.

## 3.7 Multi-device firmware

For ≥3 devices, each unit must carry a **distinct numbered identity** (`Firmware_Main_1E_HighSpeed_UPD.hex` … `_8E_…`) so the host can tell buttons apart; duplicates are treated as faults. These set the `0x3603:0x10…0x17` (E1–E8) identities the app routes to separate "runner" processes (§4). Not interchangeable with the single‑device files above.

The eight numbered files are now saved locally and inspected: every one contains 11,716 data bytes / 5,858 words and differs from files 2E–8E at exactly **one word address (`0x3144`)**. The values are `RETLW` constants `0x3410` through `0x3417` for identities 1E–8E, making the numbered build a parameter-table selection rather than eight separate programs. By contrast, `1E` differs from standard Main 009 at 3,451 words, so the numbered enterprise firmware is an older/different application build—do not treat it as “009 plus an ID byte.” Example hashes: 1E `fd86213c…d5aa4a`, 8E `0be73e7e…477e0db1`.

Enterprise-pack product copy says standard devices effectively share IDs and support two connections, while numbered packs provide unique identities and independent role/LED coordination for up to eight units (`raw/text/product-muteme-enterprise-packs-clean.txt`).

## 3.8 Legacy batches 001–003: AVR/Digispark/Micronucleus stack

Saved artifacts (`raw/files/`):

- `MuteMeDrivers.zip` — 6.9 MB, sha256 `76fc1ec0…54303`
- `MuteMeFlashingTool.exe` — Windows GUI updater, 6.6 MB, sha256 `f4e275bc…b6ef9`
- `legacy-flashing/MuteMeFlash.sh` — macOS script, sha256 `106e0412…2efe2b3`
- `legacy-flashing/micronucleus` — Mach‑O x86‑64 host flashing utility, sha256 `5a1f6754…41d3`
- `legacy-flashing/firmware/1XX.hex` … `5XX.hex` — five legacy firmware variants

The macOS script downloads `micronucleus`, runs it with `--run <hex>`, and sequentially tries firmware B, A, C, D, E until the user stops. User prompts specifically test rapid presses, slow color changes, dimming >1 s, responsiveness, and LED flicker. Each variant is only ~15 KB of Intel HEX, addresses `0x0000–0x152B/0x152D`, and starts with AVR-like instruction bytes; they are **not** PIC16 images. `1XX` vs `2XX` differs at only 3 words; `3XX/4XX/5XX` are a related subgroup differing by 2–4 words from one another but ~773 words from `1XX`. That pattern is consistent with five empirical compatibility/timing variants for early USB behavior, not five product generations.

The extracted Windows driver package contains Digispark bootloader, DigiUSB/libusb‑win32, DigiSerial/lowcdc, DPinst installers, Zadig 2.5, and Micronucleus. Relevant INF IDs are `VID_16D0&PID_0753` (Digispark Bootloader), `VID_16C0&PID_05DF` (DigiUSB/libusb), `VID_16D0&PID_087E` (DigiSerial), and a CDC interface `VID_16D0&PID_078A&MI_00` in `DigiX.inf`. `install.bat` copies libusb files into System32/SysWOW64 and launches DPinst. `ChangeCDCSpeed.vbs` toggles registry value `HKLM\SYSTEM\CurrentControlSet\Services\lowcdc\UseBulk\On` — evidence that a legacy “low-speed CDC” workaround depended on bulk-transfer selection.

Security note: these are old third‑party-signed/unsigned-era components bundled as a recovery mechanism. Keep them as *reference artifacts only*; do not run them in a modern managed environment. They explain why batches 001–003 have a completely different firmware/identity/bootloader architecture from batch 004+ PIC devices.
