# 02 — Hardware

## 2.1 Models at a glance

| | Original (VQ1) | Mini | MuteSync | Click (upcoming) |
|---|---|---|---|---|
| Input | Capacitive touch (stainless top) | Capacitive touch | Physical push button | 4-way tactile pad |
| Controls | 1 (mic) | 1 (mic) | 1 (mic) | mic + camera + 2 shortcut buttons |
| LEDs | 6 RGB, side-facing, 360° diffused | ring (per manual imagery) | upward-facing | separate mic & camera RGB groups, host-rendered |
| Connector | USB-C | USB-A **or** USB-C plug-in | USB-C (side) | USB-C (inferred from 0x3603 PIDs) |
| Protocol | USB HID (driverless) | USB HID (driverless) | USB **serial** (CP210x UART bridge) | USB HID, RGB groups (see §4) |
| Body | Polycarbonate + 304 stainless steel | polycarbonate | polycarbonate | n/a |

## 2.2 MuteMe Original (VQ1, batch 006+ spec)

*Documented* (`raw/text/muteme-hardware-specifications.txt`):

- **Dimensions:** 2.3 × 2.3 × 1 in (58.4 × 58.4 × 25.4 mm)
- **Weight:** 5–6 oz (142–170 g); batch 009 added ~26 g over earlier units ("increased weight" is the batch‑009 change note)
- **Materials:** polycarbonate plastic + 304 stainless steel
- **Power:** USB (bus-powered). Per-device budget up to 500 mA (multi-device page) — that's a USB 2.0 high-power budget figure, not a typical draw.
- **Touch:** capacitive; historical response figure ~50 ms (vs ~500 ms class for the competition at launch). The number is described as a hardware reference, not end-to-end latency.
- **Lighting:** six RGB LEDs; seven colors + off; effects bright/dim/fast-pulse/slow-pulse.
- **USB:** USB 2.0 HID (batch 004+; batches 001–003 are USB 1.1).

*Inferred* from firmware: the touch sensor on batches 006–008 and 009 is **software-based** (firmware-tunable sensitivity/threshold) — EMI fixes were shipped as firmware for those batches, whereas batch 005 and earlier use a different hardware touch sensor that cannot be recalibrated in firmware (`raw/text/electromagnetic-interference-capacitive-touch.txt`). Batch 006 = "software touch sensor testing, faster"; 007 = "ultra-fast touch response"; 008 = no change from 007; 009 = weight + firmware changes. The EMI page names batch 006 as the start of the software-sensor family, consistent with the batch table.

## 2.3 Generations and batch history

*Documented* (HID-key page batch table, `raw/text/muteme-hid-key.txt`):

| Gen | Batch | Change | Released |
|---|---|---|---|
| 0 | Prototype | handmade, 3D-printed | Oct 2020 |
| 0 | 000 | manufactured, **Micro-USB**, pre-production | Dec 2020 |
| 1 | 001 | USB-C, improved illumination | Feb 2021 |
| 1 | 002 | high-end USB cable support fix | Apr 2021 |
| 1 | 003 | internal LED + sleep-mode fixes | Jul 2021 |
| 2 | 004 | better USB module, **USB 2.0** | Oct 2021 |
| 2 | 005 | new touch sensor testing | Oct 2021 |
| 3 | 006 | software touch sensor, faster | Oct 2021 |
| 3 | 007 | ultra-fast touch response, faster device | Apr 2022 |
| 3 | 008 | no change from 007 | Mar 2023 |
| 3 | 009 | increased weight, firmware changes | Feb 2024 |

After batch 009 the USB identity changed to MuteMe's own VID (`0x3603`) and the firmware series unified to `180x/190x` (Jul 2024 rollout, `03-firmware.md`). Firmware files beyond batch 009 are *not* published per-batch — the app auto-selects by device revision (§3.4).

Packaging (*Documented*): retail sleeve 4.9×4.2×1.4 in, inner black box 4.8×4.1×1.3 in. Box contents: device, USB-C↔USB-C cable, USB-C→USB-A adapter. *(05A note: some batches shipped with a "high-end" cable; change cables is the first troubleshooting step everywhere.)*

Blog history adds two useful hardware-development facts: the first prototype initially used an Arduino 101 because it was available and was then switched to Nano/ATmega328P-class controllers (`raw/text/blog-first-prototype.txt`); and the batch 006/07 generation was described by the company as having a new faster touch sensor, USB 2.0 module, more onboard memory for smoother lighting, ~10× faster initial boot, removal of the always-on internal power LED, and better sleep/wake handling (`raw/text/blog-now-shipping-improved-muteme.txt`). This supports treating batches 001–003 separately from modern PIC firmware: their public update path uses Digispark/Micronucleus-era AVR tooling (see §03.8).

## 2.4 MuteMe Mini

- Plug-in puck; order the USB-A or USB-C version to match the port. The two are *different firmware identities* (PIDs `0x3603:0x0002` USB‑C, `0x3603:0x0003` USB‑A) that differ by only two instruction words — essentially the same design with connector/identity configuration (§3.3).
- Mini firmware revisions share the `19xx/18xx` series (currently rev 1909 high-speed / 1809 long-range, batch "001").
- A third identity, "Mini Generic" (`0x3603:0x0004`, publicly) — internally named **MuteMe Signal** in code; includes older units on the leased VID `0x20A0:0x42DB` mapped to it in the upgrade map.
- No published Mini dimensions/weight. (*Observed:* `MuteMe Mini USB C8` / `A9` at `0x3603:0x0008/0x0009` exist in the Click driver as placeholders for future devices.)

## 2.5 MuteSync (physical button)

- Separate product line ("CommuteSync/MuteSync" brand strings appear in detection code), acquired/adopted into the MuteMe app; the old standalone MuteSync app must be uninstalled — it holds the serial port open, which blocks the MuteMe app. The company announced the acquisition on 1 Nov 2024, including transfer of IP, designs, software, firmware, inventory, trademarks/domains, support infrastructure, and transition work with the former MuteSync team (`raw/text/blog-muteme-acquires-mutesync.txt`).
- **Interface:** USB **serial** via a Silicon Labs **CP210x USB‑to‑UART bridge** (VID `0x10C4`, PID `0xEA60`). Windows needs the Silicon Labs CP210x driver (via Windows Update optional drivers); macOS uses the OS‑built-in driver.
- Detection in code is belt-and-braces: CP210x VID:PID, manufacturer containing `commutesync`, serial containing `mutesync`, or on Windows a PowerShell WMI query for the BusReportedDeviceDesc of CP210x devices. Device is identified publicly only by the string "MuteSync Button" in its serial number.
- Firmware is **not** updatable through the MuteMe app (only the vendor's legacy flow) — there is a dedicated recovery page (`mutesyncfirmwarefailure`).

## 2.6 MuteMe Click (hardware in development inside app 0.29.6)

*Documented* (product page): four-way tactile control — top = camera on/off (own light), bottom = mic mute (own light), left dot / right dot = two mappable shortcut buttons (raise hand, share screen, screenshot, volume ±, end call, custom command). Preset demo modes: Meeting / Creator / Focus.

*Observed* in shipped code (`04-usb-hid-protocol.md`): Click speaks a different, richer HID protocol — two independent RGB LED groups (top and bottom) updated at a 20 Hz write cycle, with the host sending gradient color sequences so effects (rainbows, breathing) are rendered host-side. The WebHID tool and shipped SDKs consistently place **Click at `0x3603:0x0005`**; labels for `0x0006` conflict across artifacts (“Signal” in the WebHID filter/some SDK copies, “Two” in others, and a future‑Mini placeholder in one driver copy), so PID `0x0006` should not be treated as a settled retail identity. This is consistent with product hardware still in pre-release while the app framework has shipped.

## 2.7 MCU / silicon (inference — vendor does not publish part numbers)

*Inferred from `raw/firmware/*.hex` (analysis in §3):*

- The application firmware is **Microchip PIC16 enhanced midrange** code (instruction encoding `MOVLP` `0x31xx`, `MOVLW` `0x30xx`, `RETLW` `0x34xx`, `GOTO/CALL` `0x28xx/0x2Cxx`, bit ops `0x14xx–0x1Fxx`).
- The image occupies a 16K‑word flash window (addresses `0x1000–0x3FFF` are populated; `0x0000–0x0FFF` is reserved and empty in the update files) → there is a resident bootloader in the first 4K words (see "MuteMeBoot" below).
- `MOVLW`-initialized peripheral tables around `0x1330–0x1418` differ between the high‑speed and long‑range builds — consistent with USB timing/oscillator configuration inside those tables.
- Config words at the high end (`0x10000+`) are all `0x3FFF` (the erased/factory state) in every public image — i.e. configuration is left to the bootloader/factory programming, not shipped in the update file. The exact part (candidates in the enhanced‑midrange USB family are the PIC16F145x/PIC16F188xx class) is **not** determinable from the public images alone; no `LIST`/config metadata is embedded. Flagged as an open question for the vendor (§8).

USB lineage note: the prototype identity `0x16C0:0x27DB` is the PJRC/Teensy ("Van Ooijen Technische Informatica") VID with PID `0x27DB` = "Keyboard" in `usb.ids` — consistent with early prototypes being built on the Teensy ecosystem (the DIY clone `MuteMe-arduino` also targets ATmega32U4/Teensy-class boards). Production batches 001–008 used **`0x20A0`** (Clay Logic, a VID‑licensing house) with PIDs `0x42DA` (Original) / `0x42DB` (Mini). Batch 009+ uses MuteMe's own VID **`0x3603`** (PIDs 1–4 products; 5 = Click dev; 6 = "Two"; `0x10–0x17` = E1–E8 multi-device identities, in code only).

Legacy-generation caveat: batches 001–003 must not be assumed to use the modern PIC16 application architecture. Their public flashing artifacts use Digispark/Micronucleus drivers and five small AVR-style Intel HEX images (`raw/files/legacy-flashing/firmware/1XX.hex`–`5XX.hex`), analyzed in §03.8. The vendor blog states the first prototype used an Arduino 101 and then Nano/ATmega328P-class boards before production. *(Text extraction note: one secondary summary rendered a tool name as “Firdig” in the legacy-driver discussion; the saved INF/EXE names in `raw/files/MuteMeDrivers-extracted/` are Digispark/DigiUSB/Micronucleus.)*

## 2.8 Power & multi-device budget

- Single device: standard bus power. The multi-device guide instructs to budget **up to 500 mA per device**, so 8 devices need a ≥4 A powered hub (check per-port rating, not just the PSU label).
- Bootloader mode ("MuteMeBoot") behaves like a USB mass-storage device the OS mounts; a reliable ≤3 ft data cable directly on the host is prescribed for flashing (cables/hubs are the top failure cause in every vendor guide).

## 2.9 Certifications and conformity records

Archived vendor records now captured in `raw/text/certificate-of-conformity.txt` and `raw/text/declaration-of-conformity.txt` state coverage for **2021–2024 only** and say the statements were not extended/reissued by the page update. They list:

- MuteMe — SKUs `MuteMe02`–`MuteMe04`, UPC `756014335590`
- MuteMe Mini USB‑A — SKU `MuteMeMiniA`, UPC `756014335583`
- MuteMe Mini USB‑C — SKU `MuteMeMiniC`, UPC `756014335576`
- HS code `8471.60`; polycarbonate + 304 stainless steel; USB 2.0; Prop 65‑compliant supplied cords; low‑voltage USB operation/no batteries therefore no UL-style high-voltage testing in vendor's rationale; seven-color indicator.

The archived text claims independent-lab FCC/EMI conformance but does **not** publish an FCC ID, grantee code, lab name, test standard/clause, CE/UKCA/IC identifiers, or current certificate. For current procurement/compliance documents the vendor directs requesters to email `info@muteme.com` with model/SKU and destination market. Given the batch‑009 VID change, ask specifically whether the 2021–2024 records cover current `0x3603` hardware (§8).

## 2.10 Known hardware quirks (documented)

1. **EMI / capacitive touch (batches 006–009):** nearby wireless chargers, motorized desks, treadmill motors, desk fans or high-powered radios can cause repeated mute cycling ("phantom touches"). The software touch sensor is tunable in firmware; relocating the unit often resolves it without flashing. Batch ≤005 hardware sensors can't be retuned this way.
2. **Cable sensitivity:** early USB hardware (Gen 1) is intolerant of some cables/hubs; a lit LED does **not** prove data connectivity. A charging-only cable yields a lit device that never enumerates.
3. **Sleep bugs:** firmware 1905 fixed "prevented device from sleeping when no color was selected"; 388/… a device-sleep issue on Linux was also fixed in the 1905-series notes.
4. **Click/LED flicker (SW, fixed 0.27.6):** overly aggressive reconcile logic flickered the LED every 5 s and raced the HID write path — instructive about the 5 s keepalive (see §4).
