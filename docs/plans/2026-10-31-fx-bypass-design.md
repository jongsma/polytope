# FX Bypass -- Design

Status: **implemented 2026-11-01 (plan: docs/plans/2026-10-31-fx-bypass-plan.md), checked and approved by the user in the app** (approved by the user 2026-10-31). TODO.md v0.10 "Master BYPASS is unclear to new users" (user feedback 2026-10-18).

## Why

The FX panel's BYPASS button (the TRACK / MASTER / BYPASS column, `Sources/GroovyBox/Views/FX/FXPanel.swift`) bypasses only the master's FILTER, CRUSH and STUTTER, but every track has its own FX row too, and nothing on screen says which lane is bypassed: the button just turns red and the sections look the same. The user did not realise it was confusing until they saw two FX lanes (track and master). The fix: BYPASS acts on the lane you are looking at, and whatever is bypassed is unmistakable wherever you look.

## Goals

- BYPASS follows the FX panel's view: in TRACK view it bypasses the selected track's FX, in MASTER view the master's. Each track has its own bypass; the master has its own.
- A bypassed lane is obvious at a glance in every place it appears: the FX panel, the grid, and the Mixer.
- Bypass never loses settings: turning it off restores exactly what was set.

## Non-goals

- No change to the master bus chain (compressor, tape, transformer, valve, console, limiter) or its own per-stage bypass pills.
- No change to the per-section on/off pills (FILTER, CRUSH, ...) or the Mixer's existing DELAY / REVERB bypass toggles.
- No change to the export sheet's own "BYPASS FX" option.
- Not saved in presets or the session (see Behaviour 7).

## Anti-goals

- A bypass that is easy to miss: a bypassed lane must never look like an active one anywhere it is shown.
- A bypass that changes or forgets a knob, pill or model setting.
- A click, pop or filter reset when bypassing or un-bypassing (the existing master path keeps the filter's model / slope / bass for this reason, `TrackFXUIState.bypassedFXState()`).

## Behaviour (the user's decisions)

1. **The button follows the view.** TRACK view: BYPASS toggles the selected track's bypass, and its lit (red) state shows that track's bypass. MASTER view: it toggles and shows the master's bypass, as today.
2. **Master bypassed (FX panel, MASTER view):** the master's FX sections are dimmed under light diagonal stripes, with a small round "M" balloon at the top-right corner of the sections area (the approved mockup, top panel).
3. **A track bypassed, in the grid:** that track's name cell in the step grid gets the same light diagonal stripes and a small round balloon with a "bypassed" symbol (the approved mockup, option B). It shows whichever track is selected, so a bypassed kick stays visible while you edit the snare.
4. **A track bypassed, in the FX panel (TRACK view with that track selected):** its FX sections get the same stripes and dimming as the master, with the bypassed-symbol balloon.
5. **Mixer:** a bypassed track's channel strip and, when the master is bypassed, the master strip show the same stripes and balloon (bypassed symbol on track strips, "M" on the master strip).
6. **Delay and reverb tails ring out** (the user's decision): bypassing a track stops new sound going into its delay and reverb, and what is already echoing fades naturally, like a send mute on a desk. Un-bypassing picks up cleanly from there (no processor reset, no restart). FILTER, CRUSH and STUTTER switch off as the master's do today.
7. **Not saved:** like today's master bypass, track and master bypass are session-only UI state: a loaded preset, New Pattern or relaunch starts with nothing bypassed. (Claude's guess, accepted by the user.)

## Decisions Claude made (accepted by the user in conversation, or Claude's call)

- **What a track bypass covers** (accepted): all of the track's FX: FILTER, CRUSH, STUTTER, DELAY and REVERB. Settings are kept; un-bypassing restores them exactly.
- **The master balloon is also visible from TRACK view** (accepted): a small "M" balloon on the MASTER button while the master is bypassed, so a bypassed master is never unnoticed while editing a track.
- **Tooltip** (accepted): the BYPASS button's tooltip says what it acts on, e.g. "Bypass the kick's FX" / "Bypass the master FX" (and "Enable ..." when bypassed), using the track's display name; follows the existing `.tooltip` Preferences toggle.
- **Colours** (Claude's call): stripes and balloon use the theme's destructive colour (the colour BYPASS already lights in), stripes at low opacity so knob labels stay readable; balloon text black on the colour, like other track-colour pills (memory: text on bright pills is `.black`). Light and dark aware via theme tokens.
- **Knobs stay usable while bypassed** (Claude's call): dimmed, not disabled, so you can set up a sound while bypassed; edits apply when un-bypassed and must not un-bypass the lane by themselves. (A knob edit on a bypassed lane must not push audible FX to the audio thread.)
- **Export** (verified in the code): `offlineRenderWithFX` renders from the engine's live `masterFX` / `trackFX` / `trackDelays` / `trackReverbs`, so an export already honours the master bypass. A track bypass applied through the same engine setters exports the same way: what you hear is what you export. No extra export work; the export sheet's own BYPASS FX option and stem export are unaffected.
- **Which master sections get the look** (Claude's call): only the three sections the master BYPASS acts on (FILTER, CRUSH, STUTTER) get the stripes and dimming, and the "M" balloon sits at the top-right of that group. The Dynamics and analog sections (compressor, tape, transformer, valve, console) stay as they are, because they keep processing (non-goal; anti-goal "easy to miss" works both ways).
- **Pills and knobs on a bypassed lane** (Claude's call): every control stays usable and only changes the stored setting; nothing becomes audible until the lane is un-bypassed. That includes the section ON/OFF pills, the Mixer's DLY / RVB toggles and the delay / reverb section pills: on a bypassed lane they change what will come back, and stay silent.
- **Bypass wins over every push** (Claude's call): while a lane is bypassed, no path may make its FX audible: knob and pill edits, LFO modulation of its FX params, BPM-locked delay resync, modulation assign auto-enabling a section, and the load paths (`applyTrackFX` / `applyAllTrackFX`). The gating is centralised in one place (the engine-side setters or a single "effective FX state" function), not repeated at each call site.
- **Sound presets and track changes** (Claude's call): bypass belongs to the lane, not the sound. Loading a sound preset onto a bypassed track keeps it bypassed (still striped, still silent). Pattern load, New Pattern and relaunch clear every bypass (Behaviour 7).
- **How the tails ring out** (Claude's call, flagged): delay and reverb bypass cannot use type 0 (that resets the processor and cuts the tail). It needs an input-send gain on the existing per-track delay and reverb processors, ramped over a few milliseconds to avoid a click, published through the existing FX update path. Those processors still run in the Swift FX pass (moving them to C++ is a separate TODO item), so this adds a small amount of per-sample work there: one vDSP gain ramp per processor per block, only on tracks whose delay or reverb is active. CLAUDE.md's layer rule says no new per-sample work in the Swift callback; this is a deliberate, minimal exception inside existing Swift DSP, to be carried over when delay and reverb move to C++. The builder confirms it with `AudioThreadSafetyTests` (no allocation) and the release benchmark (CPU within noise).
- **One style** (Claude's call): the stripes-and-balloon look is one shared view modifier / component used by the FX panel, the grid and the Mixer, documented in `docs/UI_GUIDELINES.md` as the app's "bypassed" look.

## Constraints

- CLAUDE.md: Swift 6, `@Observable`, no dependencies; the audio thread gets new state only through the existing publish paths (`onFXChanged` / `setMasterFX`, `setTrackDelay` / reverb setters); no new per-sample work in the render callback; state the callback reads must follow the `@Observable` gotcha (warm or `@ObservationIgnored`).
- Use the existing bypass approach for filter / crusher / stutter (`bypassedFXState()`: sections off, filter model / slope / bass kept) so bypass does not reset the filter; delay and reverb bypass mutes their input and lets the tails ring out (Behaviour 6), without a click on either edge.
- Grid key handling: no new key handlers (CLAUDE.md gotcha on key presses).
- UI: `docs/UI_GUIDELINES.md` tokens, `.mono` fonts, accessibility labels on the balloons ("Master FX bypassed", "Kick FX bypassed").
- Tests (Swift Testing): bypass state per track and master, what the audio thread receives when bypassing / un-bypassing / editing while bypassed, restore exactness, reset on load / New Pattern. The look is checked by the user in the app.

## Left to the builder

- Where the per-track bypass flag lives (alongside `PatternView.masterFXBypassed`, e.g. a set of bypassed track ids) and how delay / reverb are silenced (type 0 versus a wet-level path), within the constraints above.
- Exact stripe width, angle and opacity; balloon size and position, within the mockup.
- The bypassed-symbol glyph (an SF Symbol such as `nosign` or `slash.circle`).

## Docs to update when built

TODO.md (tick the item), `docs/UI_GUIDELINES.md` (the bypassed look, the view-following BYPASS button), README.md if it describes BYPASS, `docs/testing.md`.

## As built

Decisions the build settled (details in the plan):

- Flags on `PatternView` (`fxBypassedTracks` keyed by track id, `masterFXBypassed`, `FXBypassScope`, `isFXBypassed(_:)`); changed only through `SequencerEngine.setFXBypassed(_:scope:)` / `toggleFXBypass(_:)`.
- One gate in the engine setters (`setTrackFX`, `setTrackDelay`, `setTrackReverb`, `setMasterFX`): a bypassed lane stores `FXState.bypassed()` and closes its sends, so every push path stays silent. The view-level master gate in `FXPanel` is gone.
- Delay and reverb use an input send gate (`FXSendGate`), not type 0: out = E(g * x) + (1 - g) * x, linear 5 ms ramp, tails ring out, no reset.
- Pattern load (`SessionPersistence.applyLoaded`) clears every bypass, so File > Open now clears a lit master BYPASS (a deliberate change); sound preset load and undo / redo keep it. Transport start settles the sends.
- One look (`bypassedLook`): stripes, balloon in `theme.destructive` with `.black` text, dimming to 0.45 in the FX panel only; the overlays stay in the view tree. "M" for the master, `nosign` for tracks; the MASTER button carries the "M" balloon in both views.
- Copy: "Bypass the master FILTER, CRUSH and STUTTER", "Bypass all \(name) FX" (display name, so a user's rename shows).
- Export honours a track bypass. Whole-file export calls larger than the gate scratch are gated in chunks (found by `exportHonoursTrackBypass`).

Release bench (Task 4, two runs, wall-clock mean of the 512-frame budget): "Waveguide" 5.55 and 5.53 (baseline 5.59 and 5.44); "Waveguide sends" 7.99 and 8.03; "Waveguide sends switching" 8.01 and 8.05. The gate cost (switching minus sends) is +0.02 points of mean in both runs, far under the 5% bar. The sends cases are about 2.5 points above "Waveguide", but that baseline already has reverb on tracks 4-5, so that difference is not attributed to delay and reverb alone. cpuMax >= 25% failures on unrelated cases appeared in both runs (the known noisy max).

User check (2026-11-01): approved; the Mixer strips use a lighter stripe weight (`BypassStripeWeight.light`) because the standard stripes were too strong on a whole strip. Pre-existing, found on the way and logged in TODO.md: two consecutive exports on one engine differ by about 0.045 even with no bypass.
