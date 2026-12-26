# Zoom case study — the proven instance (macOS, Zoom 7.3.0 93366)

The generic workflow in `SKILL.md` was distilled from this investigation
(2026-12-25/26, repo `quiet_button` — formerly `hw_profile_muteme`).
Everything below marked *Observed* was measured live; treat it as the
template for qualifying any other app, not as transferable fact.

## Contents

- [Identity and windows](#identity-and-windows)
- [Signals](#signals)
- [Delivery](#delivery)
- [Failure timeline → lessons](#failure-timeline--lessons)
- [Mini-player fix](#mini-player-fix)

## Identity and windows

- Bundle IDs: `us.zoom.xos` (current), `us.zoom.Zoom` (legacy). Both
  anchored; pid re-validated via `NSRunningApplication` bundle ID.
- Windows coexist: `Zoom Meeting` (full) + `Zoom Workplace` (home).
  Mini-player *replaces* the full window: title `""`, 240×135, one
  `AXTabGroup` containing an `AXImage` (81×81) and the self-view button.
- Meeting window AX is a shallow native shell (depth ≤3) over a CEF
  renderer. No pressable audio element exists in either window's native
  tree in most states (whole-tree walk: 305 elements, none the audio
  button).

## Signals

**Authoritative — tab-group `AXDescription`** (flips 10/10 manual toggles):

```
Full:  "<Name>, Computer audio muted|unmuted"
Mini:  "<Name>, Computer audio muted|unmuted, Video on|off"
```

Exact-segment parse (see SKILL.md Step 3); conflicts → nil. AXObserver
registered cleanly but delivered **zero** notifications across 10 toggles
⇒ adaptive polling (250 ms in-meeting / 2 s idle / 10 s absent).

**Secondary — audio button `AXDescription`** (deliberately unused for gating):

- Names the **action**: unmuted ⇒ `"Mute my audio"`, muted ⇒
  `"Unmute my audio"` (AXHelp corroborates: `"Press (⇧⌘A) to unmute…"`,
  `"Noise removal is on. Mute my audio (⇧⌘A)"`). An early build assumed
  current-state naming (the opposite) and refused every muted→live toggle.
- **Lags the tab-group by ~1.0 s** in both directions.
- Exists only while materialized (toolbar hover/visible states);
  retained refs answer with last-known values after teardown.

**Corroboration — self-view button width:** 88×26 unmuted / 104×26 muted.
Useful sanity signal; never primary.

## Delivery

Synthesized `⌘⇧A` (virtualKey 0, Command+Shift, down+up) via
`CGEventPostToPid(zoomPID)` — works focused and unfocused; requires
Zoom's global mute-shortcut setting enabled by the user. Session-tap
posting was focus-dependent (8-tap stuck streak); `osascript`/System
Events failed `-1743`.

Command gate (shipping): fresh tab measurement `current != target`
immediately before posting (no-op at target — never blind-toggle),
unconfirmed-opposite-target refusal, then 40 ms convergence polling
(cap ~520 ms; Zoom's own tail ≈150 ms) adopting the measured value.
Single-actor state ownership; mid-convergence taps queue with parity
coalescing and replay iff still mismatched; quit-confirmed mutes never
replay queued intent. Quit policy (user decision): mute Zoom only if
measured live, verify by re-read, never unmute, never touch CoreAudio.

## Failure timeline → lessons

Full records: `capture/zoom-toolbar-focus-freeze-2026-12-25/ISSUE.md`,
`capture/mini-player-2026-12-25/ISSUE.md` in the repo.

1. **Frozen button veto.** Cached button stuck at `"Mute my audio"` while
   tab was correct ⇒ every tap refused. → Zombie retained element (H1) /
   lag (H4) ambiguity; persistent-divergence retirement (4 polls) added.
2. **Deaf daemon.** Resolved mid-restart; dead refs read as permanent
   outside-meeting while a fresh probe saw a healthy meeting. → Tab
   liveness probe in resolution (readable ⇒ cache valid, else drop +
   re-resolve).
3. **Ghost re-latching loop.** Re-resolution re-latched the same divergent
   element, resetting counters, cycling ~1/s until a resolution found
   nothing. → Description-matching fallback search removed; identifier-only
   selection. (Later superseded: button signal dropped entirely.)
4. **Toolbar-visible freeze.** Focused+bar-visible froze; unfocused worked.
   Root: gating on the hover-materialized, lagging, freezable button.
   → Shortcut-only delivery gated on the tab signal alone; rapid-double-tap
   collapse while hovered fixed by the same removal.
5. **Mini-player false outside-meeting.** Title `""` + trailing
   `, Video off` segment defeated both resolver and parser (each alone
   sufficient). Detection log flipped `inMeeting`↔`outsideMeeting` exactly
   on minimize/restore; zero `unparsable` lines pre-fix (title gate
   short-circuited first — silent failure). →
   `capture/mini-player-2026-12-25/ISSUE.md`: resolver prefers full window,
   accepts untitled window only if its tab parses; exact-segment parser.
   Post-fix log: `inMeeting(muted: true)` + red LED while minimized.
6. **Probe forensics guidance.** Retained-vs-fresh comparison (`--retain`
   in `scripts/axprobe.py`) discriminates zombie (retained frozen ≠ fresh
   live) from teardown-error and from pure lag (retained == fresh).
   Focus×hover factorial deconfounds "focused freezes" (clicking moves
   focus *and* mouse). Always confirm which binary is running (pid
   start-time vs install time) before crediting/blaming a build —
   `launchAtLogin` + kill-during-install made one retest ambiguous.

## Transfer checklist for the next app

Re-run, per app/toggle: window-variant enumeration (incl. floating/mini),
whole-tree read-only walk, candidate qualification (fidelity/semantics/
lag/persistence), AXObserver A/B, exact-segment parser + fixtures,
shortcut discovery + global-shortcut requirement, zombie/lag tests,
restart + quit verification. The Zoom rows in SKILL.md §7 are the worked
example of the *output* of that process — fill them empirically every time.
