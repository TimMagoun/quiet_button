---
name: conference-toggle-detection
description: >
  Detect conference-software state and control mic/video/share toggles on macOS
  (Zoom, Teams, Meet, Webex, Slack, Discord, browsers) via Accessibility (AX)
  polling, AX-tree probing, and pid-posted shortcuts. Use this whenever a task
  involves detecting whether a meeting is in progress, reading mute/video/share
  status, toggling mute/video/sharing without window focus, debugging a
  "button stopped working" / false outside-meeting / mini-player / floating-window
  detection failure, or integrating a new conferencing app into a daemon, menu-bar
  app, Stream Deck, hotkey tool, or physical mute button — even if the user never
  says "Accessibility", "AX", or "probe". Also use when a toggle works in the full
  window but fails minimized, unfocused, hovered, or after the conferencing app
  restarts. Worked example throughout: Zoom 7.3 on macOS (proven, 2026-12-26).
license: MIT
metadata:
  version: "1.1.0"
  author: "quiet_button project (hw_profile_muteme)"
---

# Conference Toggle Detection (macOS Accessibility)

Find, for any conferencing app: **(a)** is a meeting in progress?
**(b)** what is each toggle's current state? **(c)** how do I drive it to a
*target* state without focus and without ever blind-toggling?

The recipe below is proven end-to-end on Zoom. Generalize it shell-first,
app-second: discover the app's own signals empirically, then reuse the
parser / command / cache machinery unchanged for audio, video, and sharing.

## Zoom cheat sheet (proven 2026-12-26 — the 30-second answers)

| Question | Answer (Zoom 7.3.0 93366, macOS) |
|---|---|
| In a meeting? | A `us.zoom.xos` window resolves **and** its tab-group `AXDescription` exact-segment-parses (below). Full window title `Zoom Meeting`; mini-player title `""` 240×135 — accept an untitled window only if its tab parses. |
| Muted? | Any comma segment exactly equal to `computer audio muted` → muted; `…unmuted` → live. Full: `"<Name>, Computer audio muted\|unmuted"`. Mini: `…, Computer audio muted\|unmuted, Video on\|off` (audio is second-to-last segment). Conflicting segments ⇒ unreadable ⇒ fail closed. |
| Press to unmute (or mute)? | Never blind: fresh-measure `current != target`, then post the configured shortcut (default `⌘⇧A`, keyCode 0) via `CGEventPostToPid(zoomPID)`, then re-measure (~40 ms convergence polls, cap ~520 ms) and adopt the measured value. Requires Zoom's global-shortcut setting. |
| Outside a meeting? | This repo: pad taps are a complete no-op, no OS-mic path — a stated decision (Q15/Q17/Q26), not a default (Step 4). |

*Caveats, honestly labeled:* mini-player **detection** is Observed
(fixed daemon log `inMeeting(muted: true)` while minimized);
pad-tap **toggle delivery while in mini** follows the unchanged
pid-posted path but was still pending live verification when recorded
(`capture/mini-player-2026-12-25/ISSUE.md` §5) — run Step 8's gates
before claiming it. The hover-materialized audio button
(`"Mute my audio"` = action naming, ~1 s lag, zombie-prone) is
documentation only; never gate on it.

## The one rule everything hangs on

**Measure, then command, then re-measure and adopt the measurement.**
Never assume a commanded state change worked, and never toggle blind:
a blind toggle that arrives when you are already at the target *inverts*
your intent (worst case: unmutes a live mic on quit, or unmutes in a
meeting you meant to keep muted). Every gate below exists to make a
blind toggle structurally impossible.

- Correctness comes from a **fresh measurement immediately before acting**
  showing `current != target`, plus a **post-command re-measure** whose
  value is adopted (and divergence logged) — never from the command itself.
- Fail closed: unreadable, unparsable, or conflicting signal ⇒ no-op
  (and log *why*, name-safely), never a guess.

## Workflow

### 0. Bounds and preconditions (before touching a live app)

- **Discovery probes are read-only.** Only AX attribute reads
  (`AXUIElementCopyAttributeValue`). No `AXPress`, no keystrokes, no HID
  writes during discovery. The *user* performs every in-app toggle,
  window move, and minimize/restore; you correlate timestamps afterwards.
- **Privacy:** conferencing AX strings embed the user's display name
  (e.g. Zoom tab description `"<Name>, Computer audio muted"`). Never log,
  store, or print the name-bearing substring. Log lengths, segment
  counts, and allowlist phrase flags only (see Parser). Redact before
  writing probe output to disk.
- **Permissions/signing:** AX reads need Accessibility trust for your
  process identity. Pick a stable codesign identity *before* the first
  grant (TCC follows identity; adhoc rebuilds reset trust). Trigger the
  prompt from the app (`AXIsProcessTrustedWithOptions`), and treat
  "not trusted" as a setup state to surface, not a detection failure.
- **Declare every ctypes/CF function you call** (`restype`/`argtypes`)
  in Python probes. An undeclared `CFGetTypeID` returns a truncated int
  under ctypes and segfaults the probe — a probe bug that mimics an app
  crash. (The bundled probe declares everything; copy its preamble.)

### 1. Identify the app and enumerate *all* its window variants

Anchor identity on bundle ID + pid, never on window-title substrings
(titles are localizable, duplicated, and — see mini-player — sometimes
empty). You will post keystrokes/`AXPress` to the pid you resolve, so
this anchor is a security boundary.

1. Resolve pid via `NSRunningApplication.runningApplications(withBundleIdentifier:)`
   over the app's known bundle IDs (Zoom: `us.zoom.xos`, legacy
   `us.zoom.Zoom`). Re-validate on every use: pid success alone is not
   proof (pid reuse after exit) — check the running app's bundle ID
   still matches before acting.
2. Enumerate **every** window: title, size, position, `AXMain`,
   `AXFocused`, `AXMinimized`. Meeting UIs mutate windows:
   - full meeting window (Zoom: `Zoom Meeting`)
   - **mini-player / floating / picture-in-picture** (Zoom: title `""`,
     240×135) — the classic false-outside-meeting trap
   - webinar stage, breakout room, settings/pre-meeting, share stage,
     "Zoom Workplace"-style home windows that coexist with the meeting
3. Treat "window exists" as a *candidate*, never as "in meeting."
   A variant is a meeting window only when its state signal (Step 2)
   actually parses. Prefer the full window when several candidates parse.

### 2. Find the authoritative status signal (discovery)

Walk the **entire** app AX tree read-only (bundled probe:
`scripts/axprobe.py`, § Probe usage) and catalogue every node: role,
subrole, identifier, title, description, help, value, enabled, focused,
selected, position, size, depth/path. Look, in this preference order, for:

| Candidate signal | Where it hides | Zoom example |
|---|---|---|
| **Container description embedding state** | tab-group / group / toolbar `AXDescription` with a state phrase appended | Tab-group: `"<Name>, Computer audio muted\|unmuted"` — **the winner** |
| Button state | `AXDescription`/`AXHelp`/`AXValue`/`AXSelected` on the toggle button | `"Mute my audio"` / `"Unmute my audio"` (see semantics trap below) |
| Adjacent static text | `AXStaticText` near the button | — |
| Geometry correlate | element width flips with state | Self-view button 88×26 unmuted / 104×26 muted — corroboration only, never primary |

Qualify a candidate before trusting it — all four tests, by having the
user toggle manually (both directions, ≥5 flips):

1. **Fidelity:** flips on *every* user toggle, follows the UI state.
2. **Semantics — measure, never assume.** Button text may name the
   **current state** ("Mute my audio" = you are muted) *or the action*
   ("Mute my audio" = pressing will mute you, i.e. you are live). Zoom's
   button names the **action** while its tab-group names the **state** —
   assuming one convention for both inverted a shipping gate and froze
   toggles for an evening. Record the mapping from observed pairs
   `(other-signal, button-string)`; pin it with a unit test.
3. **Latency/order:** signals update asynchronously. Zoom's button lags
   its tab-group by ~1.0 s in both directions. Gate commands only on the
   *fastest reliable* signal; treat lagging ones as documentation.
4. **Persistence across variants:** does the signal exist/read correctly
   in mini-player, toolbar-hidden, and unfocused states? A signal that
   only exists while hovered cannot be your measurement (Step 5).

Also test **AXObserver** once (register for value/title changes, user
toggles ×10). Zoom 7.3 delivered **zero** notifications — polling turned
out to be mandatory, mirroring the vendor's own fallback. Never ship
observer-only detection without that A/B. Where a manual toggle flips
the signal but the observer stays silent, also check the *notification
delivery queue* before blaming the app: observer callbacks arrive on a
run loop you control; a probe that never pumps its run loop manufactures
the same "zero notifications" result (Step 5's probe-bug class). Record
which of the two you actually measured.

If the native tree is a shallow shell (depth ≤3 over a CEF/Electron
renderer, as in Zoom's meeting window; typical for Meet/Teams-web),
expect few native buttons. The container-description trick above is
exactly how Zoom leaks state through the shell — hunt for it before
concluding "no AX signal exists." For browser apps, also consider the
page/tab axis (extension protocol, DOM via devtools) as a *separate*
integration, and label it as such.

### 3. Parse exactly (attacker-shaped names are real)

Display names are participant-controlled: anyone in the meeting can set
theirs to `Computer audio unmuted`. An unanchored substring/`contains`
parse lets a crafted name invert your measurement. Therefore:

- Split the string on the app's delimiter (Zoom: `","`), trim +
  lowercase each segment, and accept only a segment that **exactly
  equals** a known state phrase (`computer audio muted`).
- **Position-independent, conflict-refusing:** the phrase may be the
  final segment (full window) or second-to-last (mini: `…, Computer
  audio muted, Video off`). Accept iff all exactly-matching segments
  agree; **conflicting segments ⇒ nil (fail closed)**, never first/last
  wins. Repeated identical phrases agree and parse.
- No match ⇒ nil ⇒ caller treats as outside-meeting/no-op. This is safe
  but silent — log a name-safe diagnostic (`len`, segment count,
  `phraseSegment=<allowlist hit?>`) so a format change is visible
  without leaking the name.
- Phrases are localized and version-sensitive: keep the phrase list in
  *one* place, log raw tails (name-stripped) on mismatch during
  discovery, and pin every observed format as a unit-test fixture:
  full, mini, crafted-name conflict, trailing junk (`…muted (host)` ⇒ nil),
  near-miss (`mutedd` ⇒ nil), case/whitespace variants.
- Why this matters beyond Zoom: mini-player bugs are almost always
  "assumed one window title + one string format." Enumerate variants
  (Step 1) and make the parser segment-based (this step) and both
  classes of bug disappear together.

### 4. Actuate — direction-aware, fail-closed, focus-independent

Preference order (stop at the first that verifies live):

1. **App's global shortcut, pid-posted.** `CGEventPostToPid(zoomPID)`
   with modifiers (Zoom audio default: `⌘⇧A`, virtualKey 0). Works focused *and*
   unfocused **iff** the user enabled the app's global-shortcut setting —
   verify that setting exists and tell the user to enable it; delivery
   failure must be detected by re-measure (below), not assumed. The
   binding itself is usually user-configurable (this repo:
   `zoomMuteShortcut`): post the *configured* value, validate it carries
   a strong modifier (⌘/⌃/⌥) before posting, and fail closed — refuse to
   post — on a bare/modifier-less or corrupt value rather than emitting
   stray keystrokes into a meeting. Tolerant config decode should fall
   back to the factory binding, never to nothing-posted-silently.
   Session-tap posting (`CGEventPost`) is focus-dependent (observed
   stuck streaks); `osascript`/System Events commonly fails `-1743`
   from non-scripting-app lineage. Treat both as last resorts.
2. **`AXPress` on the button** — only under a triple-agreement gate:
   authoritative signal == button signal == ¬target, re-measured
   atomically at press time, element identity re-verified. In Zoom this
   path was ultimately *removed*: the button materializes only on hover,
   lags ~1 s, and retained refs freeze (Step 5) — gating on it caused
   the toolbar-visible freeze. Only use `AXPress` if discovery (Step 2)
   proves the button is persistent, current-state-named, and lag-free.
3. Browser/app-specific APIs (extension commands, deep links) — app by app.

Command algorithm (per toggle; adapt names to your state type):

```
current = measure()                     # authoritative signal, fresh
if current == nil: refuse               # unreadable: no-op
if current == target: no-op             # already there: never blind-toggle
if prior opposite command still unconfirmed: refuse   # TOCTOU guard
fresh = measure()                       # immediately before posting
if fresh == nil or fresh == target: no-op
post actuation to pid; pendingTarget = target
poll measure() every ~40 ms, cap ~520 ms, until == target  # convergence tail
adopt measured value; log divergence if != target
clear pendingTarget compare-and-clear   # a nested replay's newer pending survives
```

Ownership: serialize tap-path vs watcher through **one actor/queue**
(the watcher confirming a command races the tap issuing it — the
classic double-toggle). Queue taps arriving mid-convergence instead of
dropping them; coalesce toggle-parity (tap·tap·tap during one window =
one net toggle); replay a queued intent on resolution **iff** still
mismatched. A quit-originated mute confirmation must *never* replay a
queued "go live" intent (termination-time unmute).

Quit/safety policies are app- and user-specific — decide explicitly
(e.g. in this repo: normal quit mutes Zoom only after verifying it is
live, never unmutes, never touches CoreAudio; crash/SIGKILL cannot run
cleanup — say so, don't pretend otherwise).

**Outside-meeting context is a design decision, not a default.** In this
repo, pad taps outside a meeting are a *complete no-op* (Q15/Q17) and
there is deliberately no OS-mic path (Q26) — the vendor app's CoreAudio
mute fallback was *excluded*, not forgotten. State yours explicitly
(no-op / OS-mic toggle / app-shortcut-when-open-but-idle) and pin it in
tests: whichever you choose, a false outside-meeting read turns into
"button stopped working" (the mini-player symptom), so the failure-mode
visibility of Step 3's name-safe diagnostic matters doubly. Keep the
state machine's context type closed (`inMeeting` / `outsideMeeting`)
so a new context is a reviewed decision, not an accident.

### 5. Cache, lifetime, and volatility pitfalls (the freeze catalog)

Zoom burned three evenings here. Generalize each:

- **Retain what you cache.** Hold strong/CF-retained refs to app, window,
  and signal elements. Borrowed refs from a released children array
  SIGTRAP/garbage-read. (Swift ARC strong refs; ctypes: `CFRetain` each
  child, release after use.)
- **Pid-valid ≠ element-live (zombies).** A retained element whose
  subtree Zoom rebuilt keeps answering with *last-known* attribute
  values while the pid still validates — frozen descriptions, phantom
  "in meeting" after exit, LED-off delays ≫ poll interval. Defenses:
  a **liveness probe** (signal attribute must still be readable; if not,
  drop window+signal and re-resolve against the valid app element),
  plus generation-awareness (window/tab/button from the same
  incarnation; re-check container identity at press time).
- **Toolbar materialization.** Buttons may exist only while the mouse
  hovers the toolbar / window is focused+visible, and vanish on
  hide/unfocus. Presence then correlates with *mouse position*, not
  state — and any gate on that button freezes exactly when the user
  looks at Zoom. This is why Step 2 prefers a persistent container
  signal, and why "works unfocused, freezes focused" ⇒ suspect the
  button signal, not delivery. (Confound warning: clicking a window
  moves focus *and* mouse together; deconfound with a focus×hover
  factorial before theorizing.)
- **Lag misread as divergence.** Two live signals legitimately disagree
  for ~1 s after a toggle. A divergence-threshold that retires elements
  ("4 polls disagree ⇒ stale") bets against pure lag; if lag is the
  truth you've weakened your cross-check for nothing. Measure lag in
  Step 2 before adding staleness logic.
- **Restart wedges.** Cache taken mid-restart can hold dead refs that
  fail every read forever (⇒ permanent false outside-meeting). The
  liveness probe + re-resolution (above) is the fix; also re-resolve
  pid/elements wholesale on pid change. Zoom restart, daemon restart,
  app update: all must self-heal without a relaunch of your tool.
- **Bound every AX round-trip** (e.g. 1 s messaging timeout) and cap
  deep searches (node budget + cooldown): a wedged app must not stall
  your main actor/queue.
- **"Freed" ≠ "error."** Detached elements variously error, return nil,
  or freeze (above). Treat *any* of unreadable/frozen/unparsable as
  cache-invalid → re-resolve, rather than trusting the cached value.
- **Fresh-walk vs retained-read disagreements indict the cache, not the
  app — probe first, daemon second.** When the daemon's reading and a
  read-only probe disagree, do a retained-vs-fresh comparison (Step 2 /
  `--retain`) and confirm *which binary is running* (pid start-time vs
  install time; `launchAtLogin` + kill-during-install made one retest
  ambiguous in this repo) before crediting or blaming any build. Most
  "Zoom changed its AX" reports are cache incarnations, not app changes.
- **Compound defects hide each other.** The mini-player failure was
  *two* independent gates (title resolver + tail parser), either alone
  sufficient — and the first silently short-circuited the second, so
  zero `unparsable` log lines proved nothing about the parser. When a
  variant fails, enumerate *every* gate its path traverses (resolver →
  liveness → parser → command gate) and verify each independently;
  fix-and-retest one gate at a time only if you can observe the next.
- **Probe bugs wear app-bug costumes.** Two in this repo: a stripped-down
  ctypes probe segfaulted for want of a declared `CFGetTypeID` (fixed by
  declaring it — check your probe's declarations before reporting an app
  crash), and a daemon log's *absence* of a signature was caused by an
  upstream gate, not by the signature's layer being healthy. Reproduce
  probe anomalies with the simplest one-element read before theorizing.

### 6. Poll adaptively (observers usually don't fire)

With no working observer: **~250 ms in-meeting** (fast enough for LED/UI
repaint honesty; proven on Zoom), **~2 s app-running/no-meeting**,
**~10 s app-absent**. The 2 s outside cadence bounds exit-detection
latency (LED-off on leave) — if users feel that as a bug, it's a product
decision above, not a wedge (a wedge looks like ≫2.5 s with continued
in-meeting reads: Step 5 zombies). Emit observations only on change.
Post-command convergence polling is separate and fast (Step 4: 40 ms).

### 7. Generalize per toggle with a ToggleSpec

Fill one row per controllable state — including Zoom's own already-seen
`Video on/off` segment in mini descriptions. Do not assume symmetry:

| Field | Audio (Zoom, proven) | Video | Sharing |
|---|---|---|---|
| State phrases (exact segments) | `computer audio muted/unmuted` | discover (`video on/off`?) in *every* window variant | discover; "pause" vs "stop" may be *different* controls, not a toggle pair |
| Signal element/attribute | tab-group `AXDescription` | same element, other segment? (mini already appends it) | toolbar/share-stage indicators; may exist only while sharing |
| Semantics (measured) | tab=state naming; button=action naming | measure both candidates | measure; pause-button presence itself may be the state |
| Actuation | `⌘⇧A` pid-posted (global shortcut req.) | app shortcut if any; first-run camera-permission prompts can break naive toggling | often two actions (pause, resume/stop) — model explicitly, confirm before any stop |
| Hazards | privacy-critical: fail toward muted intent; quit never unmutes | permission dialogs steal focus | stopping a share is visible/destructive — never blind |

Other apps — starting hypotheses to *verify by probing*, never facts:
Teams (native): hunt toolbar buttons' selected/value + descriptions,
compact/floating call window variant, documented mute shortcut.
Meet (browser): native AX of Chrome is web-area heavy — expect to need
the browser/extension axis; shortcut help lives in-product.
Webex/Slack/Discord: run Steps 1–2 fresh; floating/mini windows and
hover-only toolbars are the norm, so assume Step 5 applies until disproven.
Label every app-specific claim **Documented** (official page),
**Observed** (your probe/log), or **Inferred** — never upgrade an
inference (exact strings, semantics) to fact in code or docs.

### 8. Verification gates (do not skip the boring variant)

1. **Forward:** tap toggles focused *and* unfocused; every window variant
   (full, mini, restore — no outside-meeting flicker across minimize);
   adoption is measured in logs, never assumed.
2. **Reverse:** user toggles in-app UI / presses app shortcut ⇒ your
   indicator repaints within one poll interval.
3. **Every toggle** in your ToggleSpec, both directions, ≥2 flips; rapid
   taps coalesce (no collapse when hovered/focused).
4. **Restart:** quit+relaunch the conferencing app (and your tool)
   mid-session ⇒ re-resolves, still toggles; joining/leaving meetings
   repaints promptly (exit latency ≈ outside cadence, Step 6).
5. **Quit matrix** per your safety policy (live-in-meeting, already-safe,
   outside, app-unreadable) — verify by read-back, log the record.
6. **Failure-signature triage** when something freezes:

| Signature | Likely layer | First move |
|---|---|---|
| HID/input edges arrive, no command logged | false outside-meeting (Steps 1/3) | check which window variant + parser branch |
| `acted=false`, signals disagree at press time | lagging/zombie secondary signal (Steps 2/5) | compare retained vs fresh-walk element |
| Command posted, measured unchanged | shortcut not global / wrong pid / app ignored it | verify global-shortcut setting + target pid |
| `unparsable … phraseSegment=false` | format/locale changed | name-stripped tail capture; extend fixtures |
| Continued in-meeting reads after leaving | zombie tab/container (Step 5) | liveness probe; fresh walk shows window gone? |
| Works unfocused, freezes hovered/focused | toolbar-materialized signal gated on | Step 2 persistence test; drop that signal |

## Deliverables when integrating a new app/toggle

1. **ToggleSpec table** (Step 7) with every row's evidence labeled.
2. **Probe captures** (name-safe JSONL) per window variant × toggle state.
3. **Parser + unit fixtures** for every observed format incl. conflicts.
4. **Resolver variant list** (titles/sizes that count, in preference order).
5. **Verification log** hitting every Step 8 gate, incl. restart + quit.

## Reference map

- `references/zoom-case-study.md` — the proven Zoom instance in full:
  signals, formats (full/mini), shortcut, bundle IDs, and the
  stage-1/2/3 failure timeline that produced Steps 2–6. Read it before
  debugging any "works in one window state, freezes in another" report.
- `scripts/axprobe.py` — read-only whole-tree AX walker with
  `--retain` zombie test and name redaction (adapted from the Zoom
  investigation; declares all CF signatures — see Step 0).

## Probe usage

```sh
# One snapshot (read-only; user must be in the target state):
uv run python -I scripts/axprobe.py --seconds 0 --out /tmp/ax-snap.jsonl
# Timed series while the USER toggles/minimizes (markers via a file):
uv run python -I scripts/axprobe.py --seconds 180 --retain \
  --out capture/<app>-probe.jsonl --marker-file markers.txt
```

`--retain` latches the first audio button + tab-group and re-reads those
retained refs each poll beside fresh walks — the retained-vs-fresh zombie
test (Step 5). The probe's tab classifier now mirrors the daemon's
exact-segment parser (position-independent: full window last-segment and
mini-player second-to-last both classify; conflicts ⇒ None) — keep the
two in lockstep and pin both to the same fixtures when formats change.
For an unrecognized format, inspect the raw `tree` tab-group nodes
(description lengths/segments), as was done for Zoom mini-player.
Always settle *which binary/build is running* (pid start-time vs install
time) before concluding a fix "didn't work."
