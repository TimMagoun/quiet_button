# 04 — USB / HID / serial protocol

Sources: vendor HID‑key page (`raw/text/muteme-hid-key.txt`, *Documented*); the vendor's own shipped TypeScript in `docs/samples/app-package/device-controller*-src/` (*Observed*); community notes in `raw/community/` (*Observed* independently).

## 4.1 USB identities

| Device | VID | PID | Notes |
|---|---|---|---|
| Original prototypes | `0x16C0` | `0x27DB` | PJRC/Teensy VID; PID `27DB` = "Keyboard" in `usb.ids` |
| Original production (batches 001–008) | `0x20A0` | `0x42DA` | Clay Logic leased VID |
| Mini production (leased) | `0x20A0` | `0x42DB` | maps to `3603:4` after update (§3.4) |
| Original batch 009+ | `0x3603` | `0x0001` | MuteMe's own VID |
| Mini USB‑C | `0x3603` | `0x0002` | |
| Mini USB‑A | `0x3603` | `0x0003` | |
| Mini Generic | `0x3603` | `0x0004` | public name; some internal copies use “Signal” here, while the WebHID filter applies “Signal” to PID 6—treat codename mapping as inconsistent |
| Click (dev) | `0x3603` | `0x0005` | consistently labeled “MuteMe Click” in WebHID filter and SDKs |
| Unsettled dev identity | `0x3603` | `0x0006` | called “Signal” in the WebHID tool/some SDK copies, “Two” in others; do not assume retail meaning |
| Multi‑device E1…E8 | `0x3603` | `0x0010…0x0017` | internal; numbered by firmware (§3.7) |
| Future Mini C8/A9 placeholders | `0x3603` | `0x0008` / `0x0009` | internal |
| **MuteSync** (serial) | `0x10C4` | `0xEA60` | Silicon Labs CP210x USB‑UART |

Additional identity handling in discovery code (`device-controller4/src/discovery/match.ts`, *Observed*): on macOS the Click family is routed by product string "MuteMe Click" regardless of PID; on Linux PIDs 5/6 → Click runner, others → Originals runners; MuteSync is discovered serially (manufacturer contains `commutesync`, or CP210x VID:PID, plus a Windows PowerShell identity confirmation before opening the port).

HID interface (community `hidapitester` capture, `raw/community/MuteMe-arduino-README.md`): usage page **`0x0009`**, usage **`0x0006`**, no serial number string. The Arduino clone README notes the official app appears to do an extra model‑differentiation step (possibly reading the HID descriptor serial/usage) — clones at the same VID:PID trigger a warning; undocumented.

*Observed (live capture 2026-12-25, Mini USB‑C serial `122822`; `capture/mini-usb-c-122822/`):* this unit **does** carry a serial string (`"122822"`, `iSerialNumber=3`), manufacturer `"muteme.com"`, product `"MuteMe Mini USB-C"`, `bcdDevice=0x1009`, `bMaxPacketSize0=8`, Full‑Speed. IOKit reports `PrimaryUsagePage=9`, `PrimaryUsage=6`, `MaxInputReportSize=8`, `MaxOutputReportSize=1` (just the report‑ID byte; payload is the 1‑byte command), `MaxFeatureReportSize=0`. The 63‑byte HID report descriptor declares a single application collection containing a keyboard‑page input field (bytes 0–5, parsed by macOS as keys, hence the odd IOKit "Elements"), an 8‑byte constant input field, a 5‑bit LED‑page output field + 3‑bit padding, and a 6‑byte keyboard‑page input array — a keyboard‑shaped report whose byte 3 is the touch channel (§4.2). No handshake bytes were exchanged on connect in either app‑owned or probe‑owned sessions (enumerate → open → first LED write), which argues the "model‑differentiation" is descriptor identity (VID/PID/strings/`bcdDevice`), not a wire challenge.

WebHID tool filter (from the saved `/pages/testwebhid` HTML, valuable because it is runnable vendor code): `20A0:42DA`, `20A0:42DB`, `3603:0001`–`0006`. In that script PID 4 is simply “MuteMe Mini,” PID 5 is “MuteMe Click,” and PID 6 is “MuteMe Signal.”

## 4.2 Original / Mini — input reports (device → host)

8‑byte input reports; **byte 3** (0‑based; community doc says "byte 3") carries the touch state. Vendor SDK:

```
value = data[3]
value == 1  -> press start (legacy)
value == 4  -> press start (modern hardware)
value == 2  -> press end
value == 0  -> ignore (idle; 1 also re-sent while held = auto-repeat)
```

*Observed (live capture 2026-12-25, exclusive probe, app quit; `capture/mini-usb-c-122822/probe.jsonl`):* idle reports are `00 00 00 00 00 00 00 00` every **506 ms** (505–507 ms, n=29) with no host attached. A touch is exactly one `data[3]=4` report, then `data[3]=1` repeated every **~15 ms** (≈66 Hz) for the whole contact, then one `data[3]=2`; all other bytes stay zero. Measured: 286 ms tap = 1×`4` + 18×`1` + 1×`2`; 4.76 s hold = 1×`4` + 323×`1` (13–16 ms intervals, no bounce/drops) + 1×`2`; double‑tap = two such bursts 181 ms apart (touches of 110 ms / 95 ms). So `1` is the held‑state repeat on modern hardware too, not merely legacy — a host can time/dedupe gestures from the `4`/`2` edges alone.

The app feeds these into a `ButtonStateMachine` with optional long‑press / double‑tap detection; it does *not* send this over the wire — gesture recognition (e.g. double‑tap = "leave mic open") can be host‑side. *Observed live (app 0.29.6, this unit's `toggle` mode):* every burst toggled exactly once on release (`PRESS_START`→`PRESS_END`→sync), including 50–110 ms double‑tap halves and a 2.16 s hold — no long‑press or double‑contact special handling fired (consistent with those being disabled by default).

## 4.3 Original / Mini — output reports (host → device)

Vendor writes **2‑byte** HID output reports `[0x00, cmd]` via `node-hid` (`device-controller3/src/sdks/MuteMeOriginals/sdk.ts`):

### LED state

```
byteData = color | effect
  color : off 0x00 | red 0x01 | green 0x02 | yellow 0x03 | blue 0x04 | purple 0x05 | cyan 0x06 | white 0x07
  effect: bright +0x00 | dim +0x10 | fast pulse +0x20 | slow pulse +0x30
write [0x00, byteData]            # set color
sleep 100 ms
write [0x00, 0x40 | byteData]    # bit6 = "sleep timer" arm
```

Per the shipped code comment, bit 6 arms an ≈10 s LED‑off timer; the app's 5 s keepalive rewrite (both writes) is what keeps the light on. (Release note 0.27.6: an over‑eager reconcile loop produced 5 s LED flicker — direct evidence of this keepalive.) On shutdown the app writes `[0x00, 0x00]` (all off). *Live measurement revises the timer to ≈20–24 s — see below.*

*Observed (live capture 2026-12-25, exclusive probe):* the byte layout above is exact for all 8 colors × {bright, dim, fastPulse, slowPulse} (`off 0x00`, `red 0x01`, `green 0x02`, `yellow 0x03`, `blue 0x04`, `purple 0x05`, `cyan 0x06`, `white 0x07`; dim `+0x10`, fast `+0x20`, slow `+0x30`, armed `+0x40`; an app‑side LED sweep bright→dim→fastPulse→slowPulse→blue→red tracked the same `PREFS:SET` timestamps). Pair gap measured **102–107 ms** (documented 100 ms + transfer overhead). Timer semantics revised: a single **unarmed** `[00 01]` held the LED red for a full 20 s listen with no follow‑up writes, while an armed pair `[00 01]`+`[00 41]` self‑extinguished ≈20–24 s after the last write (user‑reported turn‑off; each 2 s rewrite in a ×3 keepalive run reset it). So bit 6 arms a **≈20 s auto‑off** (not ≈10 s), and only armed writes expire — the app's ~5 s rewrite cadence is comfortably inside that window. Whether the app's 5 s cadence is a fixed timer vs its ~5 s reconcile loop was not directly timed at the HID layer in app‑owned mode (see §4.7 note); an independent driver can safely use any cadence ≲10 s, or simply never set bit 6.

Note the community ESPHome implementation sends this as HID **SET_REPORT** with the LED byte in both report‑ID and payload (`wValue = reportType<<8 | value`, "Mirrors what the MuteMe app sends through hidapi"); the vendor app uses interrupt‑endpoint writes. Both work — the device accepts either transfer, arguably.

### Commands

| Bytes | Meaning | Firmware gate |
|---|---|---|
| `[0x00, 0x09]` | reboot into bootloader ("MuteMeBoot" MSD volume) | always (batch 004+) |
| `[0x00, 0x19]` | software restart device | rev list §3.4 |
| `[0x00, 0x59]` | erase app firmware | rev list §3.4 |

**DoS footnote (*Observed*, community note):** `mutemagic-rs` documents sending `0x09` in the *low nibble* of the LED byte (bits 3+0) as the bootloader trigger — consistent with `[0x00,0x09]`. Any process with HID access can force a reboot/reflash; there's no authentication challenge (observed: none in code).

### Device info

Device "revision" (e.g. `1909`) is available to the app via node‑hid device properties (the SDK logs `device.revision` for command gating). The exact descriptor field carrying it is not documented publicly; `strings` in the firmware show no version banner, so the revision is most likely packed into a USB descriptor (product/serial string) or a config‑word‑derived value. (*Inferred* — open question, §8.) **Resolved by live capture (2026‑12‑25):** the revision is `bcdDevice`, three‑way confirmed on Mini USB‑C serial `122822` — IOKit `bcdDevice=0x1009`/`VersionNumber=4105`, hidapi `release_number=4105` (`0x1009`), and the app upgrade‑map key `3603:2:1009` → `MiniC_001 REV1909` (§3.4). This matches the shipped Click SDK's `revision: device.release.toString(16)`. No string field carries it (serial is the plain unit number `122822`).

Vendor WebHID diagnostic confirms the same wire values from a second implementation: it calls `device.sendReport(0x00, Uint8Array([color]))`, `[0x09]` for bootloader, `[0x19]` for restart, and parses incoming reports by finding the first non-zero byte (`4`=Start Touch, `1`=Touching, `2`=End Touch). The desktop app more specifically uses report byte index 3 and also sends the `0x40` timer-arm second write.

## 4.4 MuteSync — serial protocol

USB‑CDC/421? No: CP210x UART bridge presenting a COM/`ttyUSB` port. Host writes **13‑byte frames**:

```
[65] [R G B x 4 LEDs]      # 0x41 start byte + 4× RGB triples
[65, 0,0,0,0, 0,0,0,0, 0,0,0,0]  # all off
```

(`device-controller4/src/sdks/MuteMeOriginals/sdk.ts`, *Observed*.) Colors are full RGB computed host‑side (brightness/pulse effects are generated as color sequences and streamed; the off‑pattern is repeated because "MuteSync can drop an LED frame"). Touch/press events arrive back over the same serial link. Baud rate is set by the CP210x default in `SerialPort` init (see source). On Linux a udev symlink `mutesync%n`/`mutesync-usb%n`/`mutesync-acm%n` is created (§4.6).

## 4.5 Click — RGB‑group HID protocol (in development)

*Observed* (`device-controller3/src/sdks/MuteMeClick/sdk.ts`):

```
out report = [0x00,                                         # report id 0
              bottomRGB(3), topRGB(3),                       # two LED groups
              0x01, 0x00]                                     # fn=1, extra=0
write cycle every 50 ms (20 Hz)
```

Top and bottom groups carry independent gradients (`generateBrightnessGradient/HueGradient/DimColor`, see saved `common/color.ts`) so effects are composited host‑side — unlike Originals, the device itself just takes raw RGB. Shutdown writes 9 zero bytes. Input side: `HandleReadFromDevice` parses button events (details in `samples/app-package/device-controller*-src/sdks/MuteMeClick/`).

## 4.6 OS enumeration & permissions

- **Driverless:** standard OS HID class driver everywhere (docs stress "standard HID support"). MuteSync needs the CP210x driver on Windows only.
- **Linux:** current rules are system‑generated at `/etc/udev/rules.d/69-muteme.rules` (`MODE="0660"`, `TAG+="uaccess"`, group `plugdev`→`input`→`dialout` fallback, covers `usb`, `hidraw`, `input` subsystems; MuteSync gets `dialout` + `ID_MM_DEVICE_IGNORE`). Historical 2024 rules (`99-muteme.rules`, `0666`, `plugdev`) are called out as unsafe/obsolete. Full generator: `docs/samples/app-package/dist-scripts/readRules.sh` / `updateRules.sh`. The app's in‑app "Update Rules" flow writes these via the distro helper (sudo/doas/pkexec aware).
- **macOS:** accessory‑connection approval prompt (macOS 13+ accessory security) may appear; Accessibility + Automation permissions; Full Disk Access for some features (§5).
- **Windows:** no driver; firewall prompt historically appeared because the app listens on localhost for the Chrome extension (fixed 0.22.0 "bind only to localhost").

## 4.7 Discovery/routing architecture (observed)

The app runs each device family in its own child process ("runners"): `originals1…4`, `click1`, spawned only while a matching device is attached; with one device attached two hardware processes run instead of eight (0.28.3). A discovery service enumerates HID + serial each ~5 s and starts/stops runners accordingly; Windows has HID‑recovery that invalidates a wedged handle without replug (0.28.1). Internal module names are literally `@muteme/device-controller{,2,3,4}` — four copies because the four runner slots each bundle their own SDK copy (hence `device-controller`, `…2`, `…3` for the three Original families and `…4` for MuteSync/serial; `device-controller4` also hosts Click placeholders).

*Observed live (macOS 0.29.6, PID 2):* `originals2` runner + `device-discovery` (device‑controller4) + `mac-zoom-control`/`mac-audio`/`mac-mic-in-use` helpers run concurrently; startup checks log `SDK 2 found 1 devices` within ~0.5 s of launch, and a second launch re‑checked 0 devices at T+0 ms then 1 device at T+~400 ms (enumeration is async). Quit kills the runners and unmutes the OS mic (`unmuting microphones due to app exit`, §5); unplug under an exclusive probe surfaces as an immediate `OSError: read error` and the stale handle never recovers — replug re‑enumerates as a new device (host must re‑open; the app does this via its ~5 s discovery).

## 4.8 Community implementations (local copies in `raw/community/`)

| Project | What it proves | Location |
|---|---|---|
| `daniel-thompson/mutemagic-rs` | Minimal Linux userspace driver; written protocol doc (§4.2/4.3 byte layout, 0x40 timer, `0x09` bootloader) | `raw/community/mutemagic-rs-muteme-protocol.md` |
| `merll/mutebtn` | Rust service, PulseAudio control, hybrid double‑tap mode, color config | `raw/community/mutebtn-README.md` |
| `spuder/MuteMe-arduino` | DIY clone (ATmega32U4/Teensy), documents VID:PID table + clone warning | `raw/community/MuteMe-arduino-README.md` |
| `dscarr10/muteme-esphome` | ESP32‑S3 USB‑host bridge to Home Assistant; shows SET_REPORT variant and ESPHome events | `raw/community/muteme-esphome-muteme.{h,cpp}` |
| `canoemoose/companion-surface-muteme` | Bitfocus Companion surface (touch=key down/up; LED follows button color) | GitHub (README summarized in research notes; not vendored) |
| `JnyJny/busylight` | multi‑vendor presence‑light CLI that supports MuteMe | GitHub |

Takeaway: the Original/Mini protocol is fully implementable from public info; Click/MuteSync need the shipped vendor source (§4.4/4.5) or a hardware capture.

## 4.9 Legacy batch 001–003 update protocol (not runtime HID)

Batches 001–003 predate the modern MSD bootloader. Their saved update stack is Digispark/Micronucleus-based:

- Windows IDs in the extracted INF files include `VID_16D0&PID_0753` (Digispark Bootloader), `VID_16C0&PID_05DF` (DigiUSB/libusb), `VID_16D0&PID_087E` (DigiSerial), and `VID_16D0&PID_078A&MI_00` (CDC interface).
- `micronucleus` uploads Intel HEX over USB using libusb-style control transfers; the macOS script invokes `./micronucleus --run 02XXstable.ino.hex` and subsequent variants.
- A bundled VBScript toggles `HKLM\SYSTEM\CurrentControlSet\Services\lowcdc\UseBulk\On`, indicating an optional bulk-transfer mode for a low-speed CDC workaround.

This legacy update transport should not be conflated with the modern runtime HID protocol in §4.2–4.3. Full inventory and hashes are in §03.8.
