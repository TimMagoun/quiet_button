# 10 — Hardware integration guide: building a button device for this software

Audience: a hardware designer whose physical mute button should work with
the software in this repo — either the official MuteMe desktop app
(0.29.6, documented in `05-software.md`) or the QuietButton macOS daemon
in `swift-daemon/`. Everything below is about **the signals your device
must offer and accept**; the host software owns all mute state, meeting
detection, and gesture interpretation.

Confidence labels follow `README.md`: **Documented** (official page),
**Observed** (shipped artifact or live capture
`capture/mini-usb-c-122822/FINDINGS.md`), **Inferred** (engineering
judgment). File citations are given so every claim stays auditable offline.

---

## 1. The one idea to design around

The device has **no audio path and no mute state of its own**
(*Documented*, `README.md`). It is a dumb sensor plus a light:

```
[ your touch sensor ] --input reports--> [ host software ] --output reports--> [ your LEDs ]
                                        |                                        |
                     measures meeting app / OS mic, decides, commands          |
                     the toggle, then renders the *measured* result -----------
```

Consequences that shape the whole interface:

- **All intelligence is host-side.** Gesture recognition (tap, hold,
  double-tap), press-to-talk vs toggle, and the decision of what the LED
  should show all happen in the host. Your firmware decodes contact
  edges and renders the last LED byte it received. It never needs to
  know whether a meeting exists or whether the mic is muted.
- **The host measures; it does not assume.** Both hosts read the real
  mute state back from the meeting app / OS and light the LED from the
  *measured* value (`StateMachine.swift`, `commandResolved`:
  measured ≠ intended is flagged as "diverged", never papered over).
  Your device must therefore accept a new LED command at any moment,
  including a rendering that contradicts what a previous tap implied.
- **There is no handshake and no pairing.** Connect is: enumerate → open
  → first LED write (*Observed (live capture)*, FINDINGS §1/§7). The
  device must work identically with no host process attached — the
  reference unit free-runs its idle reports and full touch waveform with
  nothing connected. Model differentiation is descriptor identity only.

## 2. Two host targets — pick your profile

| | Official MuteMe app 0.29.6 | QuietButton daemon (this repo) |
|---|---|---|
| Platforms | Windows 10/11, macOS 12+, Linux x64 (`05-software.md` §5.1) | macOS only |
| Devices recognized | Original/Mini HID families, MuteSync serial; Click routed but unreachable (§3.3) — by VID/PID/product string (§3 below) | **Only** `0x3603:0x0002` (Mini USB‑C), one device (`HIDService.swift:33-36`) |
| Meeting apps | Zoom, Teams, Webex, Discord, Slack, Meet (extension), FaceTime, GoToMeeting, OBS; OS mic everywhere (`05-software.md` §5.3) | Zoom, Webex (Accessibility) |
| Outside a meeting | Pad drives the OS mic | Pad tap is a complete no-op; CoreAudio never touched |
| Extensibility | Closed: discovery is a fixed VID/PID table in shipped code | Open: implement `ButtonDevice` (see guide §13) |

**The honest answer to "will the official app recognize my new device?"**
Only if it presents one of the already-allocated identities in §3 —
which means either licensing MuteMe's VID `0x3603` from them, or being
added to their discovery table by the vendor. A device with your own VID
and a new PID will enumerate fine on every OS and simply never be routed
to a runner. Designing to `discovery/match.ts` exactly is therefore a
*compatibility* exercise (a clone-class device), not an
extension mechanism. For a genuinely new product, the realistic paths are
(1) ask the vendor to add your PID (they invite integrator questions at
the HID-key page, `08-vendor-questions-and-gaps.md` §8), or (2) target
open hosts: the QuietButton daemon (§13 gives the exact seam), or a
community driver (§12). The wire protocols below are worth adopting
either way — they are proven with two independent host implementations.

## 3. USB identity: what enumeration must look like

### 3.1 The identity table the official app routes on

*Observed* (`device-controller4-src/discovery/match.ts`, `requiredRunners`;
`04-usb-hid-protocol.md` §4.1):

| VID | PID | Routed to | Notes |
|---|---|---|---|
| `0x3603` | `0x0001` | `originals1` | Original batch 009+ |
| `0x3603` | `0x0002`, `0x0003`, `0x0004` | `originals2` | Mini USB‑C / USB‑A / Generic |
| `0x3603` | `0x0005`, `0x0006` | `click1` on Linux, or anywhere the product string is `"MuteMe Click"`; otherwise `originals1` | Click dev identities — see trap in §3.3 |
| `0x3603` | `0x0007` | `originals1` | (in the `originals1` PID list) |
| `0x3603` | `0x0010`, `0x0011` | `originals1` | Multi-device E1–E2 |
| `0x3603` | `0x0012`–`0x0014` | `originals2` | E3–E5 |
| `0x3603` | `0x0015`–`0x0017` | `originals3` | E6–E8 |
| `0x20A0` | `0x42DA`, `0x42DB` | `originals3` | Leased-VID batches 001–008 |
| `0x16C0` | `0x27DB` | `originals3` | Prototype (Teensy) identity |
| `0x10C4` | `0xEA60` | `originals4` (serial) | MuteSync via CP210x — platform variants in §7 |

Runners are child processes spawned **only while a matching device is
attached**. Discovery is event-driven (rescans at 0/1/3/8 s after a USB
change or resume) with a 20 s reconcile poll on macOS/Linux, a 5 s
retry only after an enumeration error, no continuous polling on
Windows, and invalidate-without-replug HID recovery on Windows
(*Observed*, `discovery/monitor.ts`; `04-usb-hid-protocol.md` §4.7).
The `!isClick` guards in `match.ts` also apply to the leased/prototype
rows and to PIDs 1/7/`0x10`/`0x11`. Implication: enumeration must be
robust to repeated open/close cycles and to being opened ~0.4 s after
plug-in; there is no "attach handshake" to wait for.

PIDs `0x3603:0x0008/0x0009` route to **nothing** (asserted in
`discovery/__tests__/discovery.test.ts`) despite placeholder Click-SDK
entries — see the two-gate Click trap in §3.3. Do not ship on an
unlisted PID expecting the app to find it.

### 3.2 Descriptor-level requirements (Original/Mini profile)

*Observed (live capture, Mini USB‑C serial `122822`, `bcdDevice=0x1009`;
FINDINGS §2):*

- **USB 2.0, Full-Speed**, `bcdUSB=0x0200`, `bMaxPacketSize0=8`, one
  configuration. Bus-powered; budget up to 500 mA/device for hub sizing
  per the vendor multi-device guide (*Documented*, `02-hardware.md` §2.8);
  typical draw is unpublished.
- **Strings:** manufacturer `"muteme.com"`, product e.g.
  `"MuteMe Mini USB-C"`, serial a plain unit number (`"122822"`,
  `iSerialNumber=3`). The product string is load-bearing on macOS/
  Windows for Click routing (§3.1) and is reported to the app UI.
- **`bcdDevice` is the firmware revision** — this is the single most
  important descriptor field after VID/PID. It surfaces as IOKit/
  hidapi `release_number` and is the third component of the app's
  firmware-upgrade map key `VID:PID:revision` (hex), e.g.
  `3603:2:1009` → `MiniC_001 REV1909` (`firmware-map.json`, §4.3).
  The SDK also gates restart/erase commands on revision ranges (§5.2).
  A clone that gets `bcdDevice` wrong will be treated as the wrong
  firmware generation — or offered the wrong update file.
- **No serial string is a defect, not a simplification:** the app keys
  connected-device sets by `VID:PID:serialNumber` and dedupes connection
  events on it. Two units with identical identity are indistinguishable;
  that is precisely why the numbered E1–E8 firmware exists (§8).
- **HID interface:** usage page `0x0009` (Button), usage `0x0006`;
  `MaxInputReportSize=8`, `MaxOutputReportSize=1` (host sees just the
  report-ID byte; the payload is 1 byte), `MaxFeatureReportSize=0`.
  Report ID 0 throughout — there is no report-ID variation to handle.
- **Endpoint descriptors are unrecorded** (*Inferred* gap): no source in
  this repo captures endpoint addresses, `wMaxPacketSize`, or
  `bInterval` — only `MaxInput/OutputReportSize`. Capture them from
  your reference unit before freezing yours.
- **Naming trap:** vendor firmware suffixes "HighSpeed"/"LowSpeed" are
  *not* USB speeds — the device is Full-Speed 12 Mb/s either way; the
  words denote cable/hub-tolerance USB timing configurations
  (`03-firmware.md` §3.2).

### 3.3 The 63-byte report descriptor — copy this shape

*Observed (FINDINGS §2):* the reference descriptor declares one
application collection containing

1. Keyboard page, 1×8-bit **input** (byte 0), 1×8-bit **constant**
   (byte 1), then LED-page 5×1-bit **output** + 3-bit padding — this
   1-byte output field is the LED/command payload byte;
2. Keyboard page, 6×8-bit input array (bytes 2–7). The touch channel,
   byte 3, sits in slot 1 of this field.

Why the oddity — and the real obligation: the descriptor is
keyboard-shaped (macOS parses its fields as keys, hence the phantom
IOKit "Elements"), and **byte 3 is keyboard-array usage `0x04` —
usage "a", printable**. The reference shape does *not* suppress OS
keystroke delivery (*Observed*, FINDINGS §2); safety comes from the
host's exclusive raw open. Both hosts read raw reports and use byte 3,
ignoring parsed elements (vendor `node-hid`; daemon
`HIDService.normalizeReport`, tolerating a leading report-ID byte).
So: guarantee "byte 3 of an 8-byte input report carries the touch
code" (§4), and assume the OS may deliver your codes as keystrokes
unless your host holds the device exclusively — a device that also
types into the focused app will double-actuate.

Trap — **Click identity has two gates, and they disagree** (*Observed*):
discovery routes PID 5/6 to the `click1` runner (Linux, or product
string `"MuteMe Click"`; otherwise PID 5/6 go to `originals1`), but the
retained Click runner only enumerates placeholder PIDs `0x0008/0x0009`
(`MuteMeClick/sdk.ts` `supportedDevices`) — a PID 5/6 device is
spawned-then-rejected, and a PID 8/9 device is never routed at all.
PID 6 is labeled "Signal" in some artifacts, "Two" in others, and the
Click SDK's test script (a manual script, not a test; it even writes
`fn=0x00` at 10 ms cadence, contradicting the production path) lists
`0x0010/0x0011` as "ENT" devices. **A Click-profile device is not
connectable in retained 0.29.6 code on any PID.** Do not commit tooling
to a Click PID without shipping hardware or vendor confirmation
(`08-vendor-questions-and-gaps.md`).

## 4. Input reports: the press signal you must emit (Original/Mini)

*Observed (live capture, FINDINGS §3; `04-usb-hid-protocol.md` §4.2).
Timings below are from one Mini USB-C unit (`3603:2:1009`), not a
fleet spec (FINDINGS preamble).*

8-byte input reports, every byte zero except **byte 3**:

| `data[3]` | Meaning | Firmware obligation |
|---|---|---|
| `0` | idle | free-run one every ≈506 ms (505–507 measured), with or without a host attached |
| `4` | press start | **exactly once** per contact, as the leading edge |
| `1` | held | repeat every ≈15 ms (13–16 ms measured, ≈66 Hz) for the whole contact; never repeat `4` |
| `2` | press end | **exactly once**, trailing edge |

Measured (one unit): 286 ms tap = `4` + 18×`1` + `2`; 4.76 s hold
= 1×`4` + 323×`1` + `2`, no bounce/drops; double-tap bursts 181 ms
apart; sensor floor unprobed below ~50 ms, app registered 43–62 ms
tap halves. Preserve sub-100 ms taps in your debounce — hosts time
gestures from the `4`/`2` edges alone.

Notes and edge cases:

- `1` is **both** "legacy press start" (vendor SDK comment, for
  pre-`4` hardware) and the modern held-repeat. The daemon resolves the
  ambiguity by treating `4`=start, `1`=held, `2`=release and ignoring
  everything else (`PadEdge.decode`). If you emit `1` as a start edge on
  new hardware, the daemon will miss your presses entirely.
- The vendor feed is identical edges into a host-side
  `ButtonStateMachine` (`common/ButtonStateMachine.ts`); its
  long-press (1000 ms) / double-press (300 ms) detection defaults to
  **disabled** in shipped config, and live capture confirms a 2.16 s
  hold toggles exactly once on release. Don't implement your own
  long/double semantics; emit clean edges and let the host classify.
- Other bytes must stay zero — hosts key on byte 3, and stray data
  risks the OS keyboard layer (§3.3).
- Touch quality is yours to solve in firmware (EMI phantom-touches are
  a documented field failure, `02-hardware.md` §2.10): budget a
  threshold/tuning mechanism from day one.

## 5. Output reports: the LED/command signals you must accept (Original/Mini)

### 5.1 LED state — a 2-byte write pair, then a timer

*Observed* (vendor HID `sdk.ts` in the non-retained `device-controller3`
copy — not auditable in this repo, see §12; daemon `LED.swift`,
`MuteMeDevice.sendPair`; byte-exact live verification FINDINGS §4):

```
write report [0x00, color | effect]            # report ID 0 + payload byte
wait 100 ms                                     # measured 102–107 ms incl. overhead
write report [0x00, 0x40 | color | effect]     # bit 6 = arm the auto-off timer
```

Payload byte layout:

```
bits 0–2  color : 0=off 1=red 2=green 3=yellow 4=blue 5=purple 6=cyan 7=white
bits 4–5  effect: 0x00=bright 0x10=dim 0x20=fast pulse 0x30=slow pulse
bit  6    0x40  : arms the ≈20 s auto-off timer (see below)
bit  3           : unused by LED rendering — but see §5.2, it is part of
                   the command space
```

Obligations for your firmware:

- **Render effects on-device.** On Original/Mini the host sends only the
  preset byte; bright/dim/fast-pulse/slow-pulse (slow = breathing fade,
  *Observed*) are generated in your firmware. Exact pulse periods are
  **not published or precisely measured** — pick standards-compliant
  rates and document them; note the MuteSync host-side equivalents
  (fast = 1 s cycle, slow = 2 s cycle, §7) as a sane reference.
- **Implement bit 6 as a ≈20–24 s auto-off.** An unarmed write held the
  LED for a full 20 s listen with no expiry observed; an armed pair
  self-extinguished ≈20–24 s after the last armed write, and each
  rewrite resets the timer (*Observed*, FINDINGS §4.1). (The vendor
  code comment says "≈10 s" — live measurement supersedes it; plan on
  20 s. Bounds are one unit's, incl. human report latency; true
  timeout ≤ these figures.) The official app rewrites the pair every ~5 s and the daemon
  every 5 s; any cadence ≲10 s works, and a host may also simply never
  set bit 6. **Off (`0x00`) is never armed** — both hosts send a single
  unarmed `[0x00, 0x00]` for dark, including on shutdown.
- **Transfer type is unconfirmed — design for both.** The vendor app
  writes via node-hid and the daemon via control `SET_REPORT`
  (`IOHIDDeviceSetReport`, payload-only); a community ESPHome driver
  also uses `SET_REPORT`. But hidapi abstracts the wire and no analyzer
  capture exists — on macOS hidapi's `write` itself goes through
  `IOHIDDeviceSetReport`, so all three may be one transfer type seen
  three ways (*Inferred*, FINDINGS §8). Accept interrupt-OUT **and**
  control SET_REPORT output reports (report ID 0, 1-byte payload) if
  your controller allows it; don't treat identical behaviour on both
  as a conformance requirement.
- Last write wins; there is no readback, feature report, or ACK. Hosts
  tolerate a dead handle by re-enumerating (§9).

Host-side, both apps render a three-preset semantic state (outside /
muted / unmuted — daemon defaults off/red/green, each
recolorable to any byte above) into this byte; nothing in it carries
meeting context beyond the preset chosen. Your LED subsystem needs
exactly: 8 colors (pattern an RGB driver to the nearest preset), 2
brightness levels, 2 pulse modes, and the bit-6 timer.

### 5.2 Device commands share the payload byte — handle with care

*Observed* (`04-usb-hid-protocol.md` §4.3; revision gating per
`docs/03-firmware.md` §3.4's summary of the non-retained HID SDK copy
— the retained serial `sdk.ts` has no such gate; its `restartDevice`
is an LED-cycle test):

| Bytes | Meaning | Gate |
|---|---|---|
| `[0x00, 0x09]` | reboot into bootloader ("MuteMeBoot" MSD volume) | always (batch 004+) |
| `[0x00, 0x19]` | software restart | revision allowlist below |
| `[0x00, 0x59]` | erase application firmware | revision allowlist; support-directed only |

The app only sends restart/erase to revisions
`1604–1609, 1699, 1704–1709, 1804–1809, 1899, 1904–1909, 1998`
(reading the last two digits as batch). There is **no authentication**
— any local process with HID access can force bootloader/erase, and
`0x09` appears in the low nibble of the LED byte, so a rendering bug can
brick a session. Two design obligations follow:

1. Decode commands **before** LED rendering, and only on the exact byte
   values above. Note the collision surface: erase `0x59` =
   `0x40|0x19` — if your LED decoder masks bit 6 + effect + color
   without checking bit 3 first, `0x59` decodes as an armed dim-red
   and `0x19` (restart) as dim-red, and vice versa.
2. If you ship a bootloader, decide consciously whether entry is
   unauthenticated (the reference MSD design drops a `.hex` on a
   "MuteMeBoot" volume; signature verification unknown — §15).
   Restart is **not universal**: on some models `0x19` enters the
   bootloader instead (*Documented*, firmware page) — test your
   hardware, don't assume.

## 6. Click profile: four buttons, host-rendered RGB (observed, unreachable)

*Observed* (`device-controller4-src/sdks/MuteMeClick/sdk.ts`, `types.ts`;
`04-usb-hid-protocol.md` §4.5) — **protocol only**: per §3.3's
two-gate trap, no Click-profile device is connectable in retained
0.29.6 code on any PID. Treat this section as a design template for
your own multi-button device/host pair, not as app compatibility.
A richer device: mic (bottom), camera (top), two shortcut buttons
(left/right).

**Input** — same 8-byte report shape, byte 3 now multiplexes four
buttons, each with its own start/end pair:

| Button | start | end |
|---|---|---|
| bottom (mic) | 1 | 3 |
| top (camera) | 4 | 6 |
| left | 7 | 9 |
| right | 10 | 12 |

Warning: these codes **collide** with the Original/Mini meaning (`4` =
press-start; `1` = held). Routing is by identity (§3.1), so a device
must implement exactly one profile's code table — never blend them.
The four `ButtonStateMachine` instances are independent; long/double
detection config applies per button.

**Output** — the host renders everything; the device takes raw RGB:

```
report = [0x00, bottomRGB(3), topRGB(3), 0x01, 0x00]   # 9 bytes, fn=1
resent every 50 ms (20 Hz) for as long as connected
shutdown: nine zero bytes
```

Implemented effects (`bright/dim/slowPulse/fastPulse/pulse/rainbow/off`
— `bounce` exists only in the type union and falls through to black)
are composited host-side as `#RRGGBB` gradient sequences streamed at
20 Hz; your firmware stores the two latest RGB triples and applies
them. There is no bit-6 timer or keepalive concept — the stream *is*
the keepalive. Two behaviours are unobserved: what the reference
device keeps when the stream stops, and whether its firmware free-runs
idle reports when unhosted (the SDK handles only start/end codes and
ignores `0,2,5,8,11`). As a template: multi-button → this profile;
one-button → §4/§5.

## 7. MuteSync profile: serial, not HID

*Observed* (`device-controller4-src/sdks/MuteMeOriginals/sdk.ts` — in
this retained copy the "Originals" SDK *is* the MuteSync serial driver;
`04-usb-hid-protocol.md` §4.4). Included because a physical-button
designer may prefer push-button + UART over capacitive + HID.

- **Transport:** CP210x USB‑UART (`0x10C4:0xEA60`), **9600 baud**
  (UART format beyond that is `SerialPort`-default implied only),
  opened by path. Windows needs the Silicon Labs driver; macOS/Linux
  use OS drivers.
- **Discovery differs per OS** (*Observed*, `match.ts`/`findMuteSyncPorts`):
  macOS requires manufacturer containing `commutesync` **and** any
  serial number (`matchesManufacturer && (matchesSerial ||
  port.serialNumber)` — the string `"MuteSync Button"` is *not*
  required, contrary to a casual reading);
  Windows accepts any "Silicon" manufacturer candidate then confirms via
  a PowerShell WMI query that `BusReportedDeviceDesc` contains
  `"MuteSync Button"` before opening; Linux accepts VID:PID `10c4:ea60`,
  brand strings, or PnP ID match on a `/dev/ttyUSB|ACM` path. A generic
  CP210x board will be *rejected* on macOS/Windows — identity strings
  are the gate, again.
- **Output:** 13-byte frames `[65, R,G,B ×4 LEDs]` — start byte `0x41`
  plus four identical RGB triples (host computes color; static
  brightness scaling dim ×0.1 / bright ×0.7 is host-side). Pulse
  effects are streamed host-side every 50 ms as a 0→1.0 sine over full
  RGB (1 s fast / 2 s slow cycles); static colors get a 3 s keepalive
  rewrite. Framing has **no checksum or sequence number** and the RGB
  payload can itself contain byte `65` — resync behaviour is
  unspecified in the host; specify yours. The off-frame is repeated
  (×2, 100 ms apart + 250 ms settle) on close because the reference
  hardware can drop a frame.
- **Input:** single bytes on the same link — `51` (`'3'`) = press,
  `52` (`'4'`) = release, once per transition; the host debounces via
  an `isButtonPressed` flag into the same `ButtonStateMachine` as §4.
  Any other byte is logged as an error — keep the line clean.

## 8. Multiple devices

*Documented/Observed* (`03-firmware.md` §3.7; enterprise-pack page,
`docs/raw/text/product-product-muteme-enterprise-packs-clean.txt`): up to 8
units on one host. Standard units share an identity and support two
connections; numbered packs (E1–E8, `0x3603:0x10…0x17`, routed to
three separate runners per §3.1) give "independent control" and
independent role/LED coordination. For ≥3 units each must carry a
**distinct numbered identity**; duplicates are treated as faults.
Note the numbered files differ from *each other* by one parameter word
(`RETLW` at `0x3144`); `1E` vs standard Main 009 differs at 3,451
words — identity-by-firmware-build, not a runtime switch.
Budget ≥500 mA/device on a powered hub.

QuietButton daemon limitation: `HIDService.adopt` keeps a single device
and closes any previous one; multi-device support needs restructuring
there (§13).

## 9. Connection lifecycle your firmware must survive

*Observed* (FINDINGS §5–§6; vendor recovery notes §4.7):

1. **Plug-in → host opens → host writes LED pair.** No queries precede
   the first write. Enumeration-to-connected was ~0.4 s at app launch.
2. **Single owner.** Only one host process may hold the HID device
   (macOS exclusive open). The vendor WebHID diagnostic explicitly
   requires quitting the desktop app first. Your support tooling must
   assume contention, not retry blindly — the daemon, for instance,
   silently ignores a failed open and surfaces "disconnected".
3. **Steady state:** idle `0` reports (§4), held repeats during
   contact, LED pair rewrites every ~5 s. (The daemon logs idle
   *presence* at most every 5 s; neither host detects idle *absence*.)
4. **Unplug:** the open handle dies immediately (`OSError: read error`);
   it never recovers. Hosts re-enumerate (§3.1 event rescan + 20 s
   reconcile; daemon manager callbacks) and re-open as a new device,
   then repaint current state.
   On replug the host expects to repaint — don't persist an LED state
   across resets that contradicts a fresh write.
5. **Suspend/resume & shutdown:** hosts close handles and (official app)
   write `[0x00, 0x00]` first; MuteSync does an elaborate
   drain-and-settle. Expect abrupt disappearance at any point.
6. **Latency:** nothing here needs high-speed USB. Reference figures
   (*Observed (live capture)*, one unit): sensor ~50 ms (*Documented*,
   hardware reference), host visual sync after a decision 0.8–2.9 ms,
   ~150 ms full settle. Full-Speed with an 8-byte endpoint is the
   reference implementation.

## 10. OS permissions your descriptor triggers

*Documented/Observed* (`04-usb-hid-protocol.md` §4.6):

- **All OSes:** standard HID class driver, no kernel driver (except
  CP210x on Windows for the serial profile). But "driverless" ≠
  "permissionless": the official app generates Linux udev rules
  (`/etc/udev/rules.d/69-muteme.rules`, `MODE="0660"`,
  `TAG+="uaccess"`, `plugdev`→`input`→`dialout` fallback across
  `usb`/`hidraw`/`input`) — **a new VID:PID needs equivalent rules or
  the app cannot open the device on Linux**. Old `0666` world-writable
  rules are called out by the vendor as unsafe/obsolete; don't ship them.
- **macOS:** accessory-connection approval prompt (macOS 13+) may appear
  before enumeration; the *host* additionally needs Accessibility
  (meeting-app control). Nothing for your firmware to do, but expect
  support questions.
- **Windows:** no driver for HID; historical firewall prompts came from
  the app's loopback servers, not the device.

## 11. What is *not* part of the device interface

Common integration mistakes to avoid designing for:

- **Loopback HTTP/WS (`127.0.0.1:57343/:57342`)** is the Chrome-extension
  channel for Google Meet, and **obs-websocket (`127.0.0.1:4455`)** is the
  OBS client channel (`05-software.md` §5.2). Neither is a device API;
  your hardware will never speak to them.
- **Sync levels 1–3 are host properties** (`06-compatibility-matrix.md`):
  Level 1 = OS mic only; Level 2+ = host also drives the meeting-app
  button; Level 3 = host also reads app-side changes. The device
  protocol is identical at every level.
- **No device-side meeting/mute bits exist** — no field for "in
  meeting", camera (outside Click), or audio level. State knowledge
  can only arrive via the LED preset byte; needing more means a new
  output protocol and a new host (§13).

## 12. Reference implementations to copy from

- Vendor SDK source (shipped, *Observed*): `docs/samples/app-package/device-controller4-src/`
  — `sdks/MuteMeOriginals/sdk.ts` (MuteSync serial in this copy; the
  HID Originals SDK lives in the non-retained sibling copies and is
  summarized in §5.1/`04-usb-hid-protocol.md`),
  `sdks/MuteMeClick/sdk.ts` (Click), `common/ButtonStateMachine.ts`,
  `discovery/match.ts`. Firmware upgrade map: `firmware-map.json`.
- Live wire measurements: `capture/mini-usb-c-122822/FINDINGS.md` +
  `probe.jsonl` (506 ms idle, ~15 ms held, 102–107 ms pair gap,
  ≈20–24 s arm expiry, descriptor bytes).
- QuietButton daemon: `swift-daemon/Sources/QuietButton/HIDService.swift`,
  `MuteMeDevice.swift`; core logic in `Sources/QuietButtonCore/`
  (`PadEdge.swift`, `LED.swift`, `Device.swift`, `StateMachine.swift`).
- Community drivers proving the Original/Mini protocol from public info
  (`mutemagic-rs`, `mutebtn`, ESPHome, Companion): table in
  `04-usb-hid-protocol.md` §4.8.

## 13. Integrating with the QuietButton daemon specifically

If your target is this repo's macOS daemon rather than the official app,
the seam already exists. The core defines a device-agnostic protocol
(`swift-daemon/Sources/QuietButtonCore/Device.swift`):

```swift
@MainActor public protocol ButtonDevice: AnyObject {
    var onEdge: ((PadEdge) -> Void)? { get set }        // .pressStart/.held/.release/.none
    var onConnection: ((Bool) -> Void)? { get set }
    var isConnected: Bool { get }
    func start()
    func render(_ state: DeviceRenderState)             // context × muted × diverged
}
```

A conforming device translates its hardware signals into `PadEdge`s and
renders the semantic `DeviceRenderState` (outside-meeting / in-meeting ×
muted — `diverged` is informational) however it likes: LED preset byte
(current `MuteMeDevice`), raw RGB, Stream Deck-style icon, or nothing
(virtual device). **All behavior after the edge is inherited:**
toggle-on-release (or press-to-talk mode), outside-meeting no-op,
multi-app conflict pause, unverified-state pause, measure-then-adopt
reconciliation (fresh AX measure != target required before the host
posts ⌘⇧A-to-Zoom / ⌘⇧M-to-Webex to the app's pid; ~13×40 ms
convergence re-measure), and quit-safe-mute (mute the conference app if
live, verified by re-read, never unmute). See `StateMachine.swift` and
`DaemonCoordinator.swift` — read them before writing your adapter;
do not re-implement toggle logic.

Current-daemon constraints to change deliberately, not accidentally
(`HIDService.swift`): matching is hardcoded to VID `0x3603` / PID
`0x0002`; reports are clamped to 16 bytes and normalized for a possible
report-ID prefix so index 3 is the touch byte; output writes drop byte 0
and use control `SET_REPORT`; `adopt()` replaces (closes) any previous
device, so multi-device needs a map. Widening the matching dictionary
to a PID set is a five-line change; supporting a second simultaneous
device is a small refactor of `adopt`/`handleDeviceRemoved`.

## 14. Conformance checklist

A device is integration-ready when all of these pass with a
vendor-protocol host (official app or a community driver) and, if
targeted, the QuietButton daemon. Timings cited in §§4–5 are one
reference unit's (*Observed (live capture)*) — targets, not fleet
guarantees.

**Enumeration**
- [ ] VID/PID from §3.1's table (or agreed with the host owner);
      product string correct; unique serial per unit; `bcdDevice`
      encodes your revision in the upgrade-map key format
      (`VID:PID:<hex>`, e.g. `3603:2:1009` — §3.2), stable per release.
- [ ] HID usage page `0x0009`/usage `0x0006`; 8-byte input, 1-byte
      output, 0 feature; descriptor per §3.3 — remembering §3.3's
      keystroke warning: raw-byte-3 guarantee plus exclusive host open,
      not OS suppression.

**Input signal**
- [ ] Idle per §4, hostless and hosted; one start edge, held repeats,
      one end edge per contact; sub-100 ms taps and multi-second holds
      both clean; no bounce, no stray bytes.
- [ ] (Click profile) four independent start/end code pairs per §6.

**Output handling**
- [ ] LED pair + bit-6 behaviour per §5.1 (all colors × effects;
      `0x00` darkens; armed state expires on the §5.1 timer).
- [ ] Output accepted via interrupt-OUT and/or control SET_REPORT,
      per §5.1's evidence limits — record which your hardware takes.
- [ ] Commands `0x09/0x19/0x59` decoded safely, revision-gated,
      no collision with LED rendering (§5.2).

**Lifecycle & OS**
- [ ] Works with zero host writes from power-on; survives unplug/replug,
      suspend/resume, host kill mid-write; repaints cleanly on the
      host's first write after reconnect (§9).
- [ ] Linux udev access arranged for your VID:PID (§10, 0660/uaccess
      class, not 0666); macOS accessory prompt expected.
- [ ] Multi-unit: unique serial at minimum; numbered-identity plan if
      ≥3 units must coexist with the official app (§8).

## 15. Open unknowns — verify before committing tooling

*From `08-vendor-questions-and-gaps.md` and FINDINGS §8; do not build on
these without hardware confirmation:*

- Exact fast/slow pulse periods on Original/Mini firmware (unpublished).
- Unarmed-write LED ceiling (>20 s proven; eventual expiry unknown).
- Interrupt-OUT vs SET_REPORT on the wire (*Inferred* from three host
  implementations; no analyzer capture — §5.1), and endpoint
  descriptors (`wMaxPacketSize`, `bInterval`) which no source records.
- Click production PID/product string (§3.3 trap) and whether the
  20 Hz RGB stream holds or clears on stream stop.
- Bootloader signature verification, exact MCU part (PIC16-class
  inferred), and whether `0x19` restarts or enters bootloader on a
  given unit.
- Bootloader-mode USB identity (MuteMeBoot VID/PID, filesystem,
  whether the dropped `.hex` filename matters) — explicitly
  uninspected (`08-vendor-questions-and-gaps.md`).
- Whether the official app's clone warning triggers on descriptor
  mismatch alone (*Inferred*: yes — no wire challenge exists to detect
  anything else).
