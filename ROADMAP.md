# Roadmap

> This file is a carbon copy of the GitHub issues, kept so the roadmap can also be read on Codeberg. Don't edit it: change the issue, then run `scripts/roadmap.sh`.

The issues: https://github.com/jongsma/polytope/issues

## v0.10

### #1 Envelope followers

https://github.com/jongsma/polytope/issues/1 · enhancement, needs spec

Add envelope followers as a modulation source: four per track, routed like the LFOs, so a sound or an effect can follow how a track plays. What they follow (the track's audio output, the voice's gate envelope, or something else) and how depth works are still open, so this needs a spec first. Planned as slice F of the modulation work, moved from v0.9 to v0.10 on 2026-11-04.

##### Notes from TODO.md

- [ ] Envelope followers (modulation Slice F, moved from v0.9 on 2026-11-04): 4 per track, routed like the LFOs; resolve what they follow (track audio out, voice gate envelope). Spec with the user first.
  - **4 envelope followers per track.** Same destination ceiling (4 each).
  - **Storage:** `GroovyPreset.lfos: [LFOConfig × 4]` (global); `GroovyPreset.tracks[i].envFollowers: [EnvFollowerConfig × 4]` (per-track).
  - **Open design questions:** what does the envelope follower follow (track audio out, voice gate envelope, external input)? Unipolar vs bipolar depth semantics? Resolve as each slice lands.

### #2 Filter listening: LADDER

https://github.com/jongsma/polytope/issues/2 · listening

Ear checks on the LADDER filter that measurements cannot settle. Much of the ladder was tuned by measurement; these settings still need listening, against the SVF and, where it matters, against the build before the warmth change (`cdcc5e0`). Any change comes from what is heard.

##### Notes from TODO.md

- [ ] Listening checks (user, spec Results): ladder bassline and kick weight, RES 20 sine, DRIVE sweep, MODEL / SLOPE switches while playing, old sessions.
- [ ] Listening checks: ladder cream at RES 10-15 and the 0.2 output blend; a RES LFO across 16-20 on the ladder at DRIVE 1 (the make-up is oscillation-only since the final review; RES 20 screams at -12.4 dBFS since the ladder fatness pass referenced the make-up to H 1.75, -14 dBFS before); quiet material at RES <= 10, A/B the three models; CLIP vs LADDER distinctness; CLIP vs DIODE at BASS 0; DIODE at high RES (HP / NOTCH passband 28-50 dB down at RES 17-20) and DIODE BASS 0 at RES 18-20 (-8.0 / -8.7 dB); a kick through CLIP at RES 20 above 7 kHz (loses 0.7 / 2.2 / 5.5 dB at 7 / 12 / 19 kHz); roughness of CLIP and DIODE; MODEL / VOICE switches and the SLOPE jump while playing.
- [ ] Listening: kick loop at LP FREQ 150, RES 15 / 17 / 18.5 / 20: singing from 17, the duck and swell at 18.5-20, the ring level at 18.5; the RES knob feel just above 16.5 (steep start of the `t^0.8` top).
- [ ] Listening: C2 bass at RES 12-20 (even harmonics, no roughness).
- [ ] Listening: FREQ sweep 60-3000 Hz over the loop at RES 18.5.
- [ ] Listening: snare at FREQ 1000 and hats at RES 17 (presence band).
- [ ] Listening: a sub-heavy kick at FREQ 60-100, RES 2, BASS 1 (the 8 Hz high-pass must not thin it).
- [ ] Listening: a master-channel LADDER above RES 15 on a full pattern (the whole mix breathes).
- [ ] Listening: MODEL switches into and out of an oscillating LADDER at RES 20.
- [x] Make-up reference: the user chose the fallback 1.47 ("quieter ring overall", 2026-10-25); `ladderRing185VsSvf` re-anchored to -4...+1 dB re SVF 24, `ladderBreathClean` to +3.5 / +3 dB (the make-up follows k_eff; see the design doc's follow-up). Still to listen: the breathing depth and release (`kBreathDepth` 0.15, `kBreathReleaseS` 0.3).
- [ ] Listening: DRIVE 1 on bright material (the alias cap, unchanged margin).
- [ ] Listening: breathing on LP 12 and HP 12 at RES 18.5-20 on the kick loop: the ring ducks into each hit as on LP 24, no swell (the type gains read the steady k since the final fix wave; measured at RES 20, 300 ms after a kick: LP 12 -8.1 dB, HP 12 -3.7 dB re the bypassed breathing).

### #3 Filter listening: SCREAM (CLIP and DIODE)

https://github.com/jongsma/polytope/issues/3 · listening

Ear checks on the SCREAM filter's CLIP and DIODE voicings: sweeps, the scream at high RES, the DIODE top stage's pumping, and MODEL and VOICE switches while playing. The ladder's character-pass checklist, which also covers CLIP and DIODE, is in the LADDER listening issue.

##### Notes from TODO.md

- [ ] Listening checks (user, spec Results): a drum loop through CLIP and DIODE with a FREQ sweep at RES 8-14 (rough, unlike the ladder); RES 20 on both voicings (a rough scream that does not drown the drum); DRIVE sweep (grit early); MODEL A/B LADDER <-> SCREAM while playing; VOICE switch while playing; old sessions unchanged; the ladder TYPE + SLOPE tick (HP 24 <-> LP 12) while playing; a BASS LFO on DIODE LP at RES 10-16 (the character pass bounded the level span at about 6.5 dB); a RES LFO on DIODE HP across 16-20.
- [ ] Listening: DIODE HP / NOTCH at RES 17-20 sit 28-48 dB down in the passband (HP -36.9 dB at RES 20), so a MODEL switch to them there is a level jump (accepted by ruling). With the DIODE top stage the clipper's scream harmonics land in the passband (HP 4 kHz probe +27.7 dB).
- [ ] Listening: DIODE at RES 17-20 on a loop: pumping depth (GR about 1.7 / 5 / 10 dB at RES 17.5 / 18.5 / 20), release (`kReleaseS` 180 ms; try 150-250) and make-up (`kMakeupDb` +3 dB; try 0...+5).
- [ ] Listening: DIODE at RES 20 with BASS 0 and DRIVE 1.

### #4 Checks at the minimum window width

https://github.com/jongsma/polytope/issues/4 · listening

Look at the control bar and the filter rows at the 1080 pt minimum window width. On GitHub's macOS 27.0.1 runner the volume slider overflows at 1020 pt where 27.3 still fits it, and the margin up to 1080 pt was never measured there; the LADDER and SCREAM filter rows were never checked by eye at the minimum width.

##### Notes from TODO.md

- [ ] Check the control bar at the 1080 pt minimum on macOS 27.0: on the CI runner (27.0.1) the volume slider overflows at 1020 pt, where 27.3 still fits it, and the margin up to 1080 pt is not measured there.
  - [ ] Check the 7-slot LADDER FILTER row by eye at the 1080 pt minimum window, in TRACK and MASTER views.
  - [ ] Check the 8-slot SCREAM FILTER row by eye at the 1080 pt minimum window, in TRACK and MASTER views.

### #5 Filter handovers still open

https://github.com/jongsma/polytope/issues/5 · bug

Some MODEL, TYPE and SLOPE switches on a ringing filter still dip or overshoot. The handover work fixed most cells and the user approved its sound on 2026-10-31; these are the cells that remain, with the measurements. Some may be relaxed after listening.

##### Notes from TODO.md

- [ ] Filter: LADDER NOTCH ring-up overshoot at RES 17-18.5 when the handover source barely rings (pre-existing; the seed cap does not bind): up to +6.78 dB at 5 kHz from SVF 24 at RES 17, +5.20 dB at 440 Hz from SVF 12 at RES 18.5, +1.02 dB at 440 Hz RES 17.6 from CLIP 12 (bar +1). Remains open as handover item (b) below; the free-ring caps did not change the ladder path.
- [ ] Filter handovers, still open: (a) the loop DIODE -> SVF HP 24 collapse at 110 Hz RES 17-17.6 (under both steady renders, final -20.8 / -16.0 dB at RES 17 / 17.6 for 40-50 ms; shipped `a198c40` -15.0 / -19.7; Decision 6); (b) near-threshold NOTCH / HP settling at RES 17-18.5 (Decision 4; relax after listening); (c) BP switches SVF / LADDER <-> DIODE at RES 12-15 read 5-16 x the steady curvature (pre-existing, no test); (d) CLIP -> DIODE NOTCH 12 at 60 Hz RES 18.5 still jumps +7.4 dB (shipped +7.8; on the first grid 41 free-ring peaks over +1 remained, shipped 58, all NOTCH at RES 17-20, 6 of them at RES 17 under the -20 dBFS floor); (e) what remains worse than shipped `a198c40` on the research grid after the FREQ law and the rule: 37 audible cells of 1822 fail a bar (shipped 161), 22 free-ring and 15 loop, 22 of them shipped's own. Free ring: shipped's NOTCH relaxation into DIODE at RES 17.6-20, 60-220 Hz (18 cells, worst CLIP -> NOTCH 12 at 60 Hz RES 18.5 +7.4, shipped +7.8) and LADDER -> DIODE HP 12 / 24 at RES 16.8, 110 Hz +6.4 / +6.1 (shipped +7.5 / +7.4), 220 Hz +2.4 / +2.3 (shipped +6.2 / +5.9; the taper's price, next lever the tap-gain-matched seed, research 4). Loop: SVF -> DIODE HP 24 at 60 Hz RES 12 / 15 / 16.5 -3.1 / -4.1 / -3.9 dB for 17 ms (shipped -0.0 / -0.6 / -0.4; the rule's cost), CLIP -> DIODE HP 24 at 110 Hz RES 15 -8.3 for 20 ms (shipped -0.0), at 220 Hz RES 15 -8.3 and RES 17.6 -6.3, CLIP -> DIODE BP 24 at 110 Hz RES 15 -6.3, SVF -> DIODE HP 24 at 440 Hz RES 17 / 17.3 -8.0 / -3.9 (shipped -0.6 / -0.0) and at 880 Hz RES 16.8 -10.0 (shipped -5.8), CLIP -> DIODE NOTCH 12 at 110 Hz RES 17.6 -6.2, SVF -> DIODE NOTCH 24 at 60 Hz RES 17.6 -4.7 and at 220 Hz RES 18.5 -7.4; peaks SVF -> DIODE HP 24 at 440 Hz RES 16.6 +1.5 (shipped +0.7), LADDER -> DIODE HP 12 at 5000 Hz RES 16.6 +1.2 (shipped +1.1). Worst dip against shipped -8.3 dB. Design Results B3 has the cell table. The 110 Hz loop dips into DIODE HP at RES 16.6-17.3 stay within 3 dB of shipped (`diodeSeedBandDips`), as do 440 / 880 Hz at RES 16.5-17.3 (`diodeSeedFreqBand`) except the cells named; DIODE -> LADDER HP 24 at 110 Hz RES 17 -4.57 dB (shipped -3.74).
- [ ] CLIP 24 HP -> LP while screaming at 50 Hz peaked +0.97 dB (bar +1) before the character pass (pre-pass figure, not re-measured).

### #6 DIODE and ladder near the top of RES and FREQ

https://github.com/jongsma/polytope/issues/6 · listening

Measured oddities at high RES or high FREQ that have no test and need an ear check first: the ladder HP sits a few dB above the SVF HP at RES 20 and the ladder NOTCH has an upper-skirt dip; the DIODE scream drifts flat above 10 kHz and folds near Nyquist. If any of it is audible, fix it; otherwise close it.

##### Notes from TODO.md

- [ ] Ladder HP self-oscillates 2.7 / 4.7 dB above the SVF HP at RES 20 (12 / 24 dB); ladder NOTCH has an upper-skirt dip (worst -3.9 dB at BASS 1; pre-pass figures: the skirt floor is now -6 dB, worst -5.17, and the HP offsets predate the RES 20 make-up). Ear check; no test beyond the skirt floor.
- [ ] DIODE RES 20 tuning above 10 kHz: -42.9 cents at 12 kHz, and above about 14 kHz the scream sits near 14.7 kHz (FILTERS.md); no test row.
- [ ] DIODE RES 20 near-Nyquist folds (pre-existing, not from the top stage): the scream alone folds at -15...-23 dB at FREQ 12-19 kHz (the DIODE loop's saturators at 2x; the stage bypassed reads the same). Ear check on a bright scream; if audible, look at the loop saturators / oversampling, not the stage.

### #7 Ladder BASS and warmth choices

https://github.com/jongsma/polytope/issues/7 · listening

Choices in the ladder's sound that were made by measurement and are still to be confirmed by ear: BASS as a low shelf instead of the feedback high-pass the spec preferred, the shared BASS boost in TYPE fades, and the stage biases that set the warmth.

##### Notes from TODO.md

- [ ] BASS is now a low shelf on the loop input (corner FREQ / 4) with a -8 dB floor (filter character pass), not the feedback high-pass the spec preferred (see FILTERS.md); confirm by ear.
- [ ] Ladder BASS boost in TYPE fades is still the shared one (the SCREAM engines rescale per tap); doing the same moves `ladderBitIdentity`.
- [ ] Warmth lever: re-measure the stage-1 bias +0.15 now the output HP is seeded on a handover (it failed only the HP 24 handover bar with the HP zeroed, +1.19 dB).
- [ ] Listening: compare the warmth against the research's `s_all` biases {+0.15, -0.125, +0.10, -0.15}; the shipped set is the softer fallback with stage 3 at the research's +0.10 (about 0.5 dB less passband H2 than `s_all`); more costs `ladderWeightVsSVF` bass at RES 8 (-1.515, floor -1.6).

### #8 Filter CPU worst case on a slower machine

https://github.com/jongsma/polytope/issues/8 · performance

The heaviest filter case (every track switching MODEL at RES 20) peaks around 25 % of the 512-frame budget on the bench machine. Check for glitches on a slower Mac.

##### Notes from TODO.md

- [ ] CPU on device: the worst case (every track switching MODEL at RES 20) peaks 24.5-26.4 % max on the bench machine (mean 15-18 %, p99 21 %); watch for glitches there, especially on older iPads. Accepted under lever (d); "screams switching top" is the same class.

### #9 Manual checks in the sandboxed build

https://github.com/jongsma/polytope/issues/9 · listening

Hand checks that only the signed, sandboxed Xcode build can show: text editing in the file panels' name fields, Edit menu refresh, and the rhythm row at the minimum window width.

##### Notes from TODO.md

- [ ] Manual checks still pending in the sandboxed Xcode build: paste and Cmd+Z in the Save Preset, Open and Export filename fields; Edit menu titles and enabled state refresh after edits; the rhythm row does not clip at the minimum window width (1080 pt).

### #10 Hiccup mode: Drunk mode for the sound

https://github.com/jongsma/polytope/issues/10 · enhancement, needs spec

Drunk mode only moves steps. Hiccup mode would let the sound drift per hit the same way (pitch, decay, drive, brightness, depending on the engine), either snapping back each hit or wandering further over time. Done at voice trigger, so it stays cheap.

##### Notes from TODO.md

- [ ] Extend Drunk mode beyond the pattern to the sound -- "Hiccup mode". The `DrunkGenerator` currently only randomises step placement; add per-hit synth-param drift so the sound itself drifts the way the rhythm does. Two new `DrunkControls` params:
  - `hiccupAmount: Float` (0...1) -- scales the per-hit deviation. When 0 the sound stays locked to the engine's current params (today's behaviour).
  - `hiccupMode` -- `.reset` snaps each hit back to the original sound and applies a fresh deviation (bounded random walk per step); `.accumulate` lets each hit's deviation stack on the previous one so the sound drifts far from the original over time (unbounded random walk -- "out of control").

    Per-hit deviation nudges pitch / decay / drive / brightness etc. (engine-dependent). Avoid full re-rendering -- modulate at voice-trigger time so it stays cheap. Same drifting principle could later generalise to other rhythm modes via a shared "Humanise sound" toggle.

### #11 Per-track lane settings

https://github.com/jongsma/polytope/issues/11 · enhancement, needs spec

Tester B asked for each lane to carry its own settings. Length and velocity are built; parameter locks have their own issue. What remains is per-lane automation and the question of grouping these settings next to the track row instead of in separate editors.

##### Notes from TODO.md

- [ ] Per-track lanes with their own settings (beta feedback, 2026-10-09, tester B). Tester wants each sequencer lane to carry its own settings: length, velocity, p-locks, automation. Status of the parts:
  - [x] Per-lane length (polymeter): built in "Track length, pages and Follow" (2026-11-02), set on the new TRACK tab.
  - [x] Velocity: built in "Velocity editing" (2026-11-02): hold a step and drag, or hold several and turn VELOCITY on the TRACK tab.
  - P-locks: the "Parameter locks" item below.
  - Automation: LFO modulation exists (all track FX, level, pan and pan spread); per-lane automation does not.
  - Design question: group these as per-lane settings next to the track row rather than as separate global editors.

### #12 Mixer in the main window

https://github.com/jongsma/polytope/issues/12 · enhancement, needs spec

Tester B prefers one window, and the mixer should move into the main window first. Selecting a mixer channel should also select that track, so the sound editor follows it. Revisits the v0.7 decision to keep a separate Mixer window.

##### Notes from TODO.md

- [ ] Single-window app (beta feedback, 2026-10-09, tester B). Tester prefers one-window apps; today the Mixer (Cmd+Shift+M) and LFO routing (Cmd+Shift+L) are separate windows, and the planned P-lock editor would add another. Two testers have now hit window friction (the "Add binding" issue is a symptom). Revisit the v0.7 "keep the standalone Mixer window" decision -- e.g. collapsible panels in the main window. Asked the tester which windows bother them most.
  - Tester B's answer (2026-10-12): the **mixer** must move into the main window first.
  - [ ] Armed mixer channel drives the editor (tester B, 2026-10-12): arming (selecting) a mixer channel makes that track the selected track, so its sound controls (engine knobs, FX) can be tweaked right away without clicking the grid first. Mixer, lane and sound editor all follow one selected track.
  - [ ] Lane of the selected mix channel (tester B, 2026-10-12, needs clarifying): "a track lane of the selected mix channel" next to the mixer. Most likely the selected track's step lane shown beside the mixer; possibly a strip with that channel's settings. Asked the tester which one he means.

### #13 Parameter locks

https://github.com/jongsma/polytope/issues/13 · enhancement, needs spec

Elektron-style per-step parameter overrides, up to four per step: FX locks (F-MTX) first, synth locks (S-MTX) after. The editor's shape should be reviewed against the single-window request before building.

##### Notes from TODO.md

- [ ] Parameter locks (S-MTX + F-MTX) -- per-step parameter overrides, Elektron-style, with up to 4 locked parameters per step.
  - **Two matrices:** S-MTX (synth-param locks) and F-MTX (FX-param locks). F-MTX can ship first; S-MTX depends on the Modulation system landing (synth params are fixed in each track's streamed setup, so per-step synth locks need per-trigger param overrides on the streamed setup).
  - **MTX button(s) in TransportToolbar** open a `NavigationSplitView` editor (same shape as the modulation routing window). Review against the single-window request (2026-10-09) before building -- a third standalone window may be the wrong shape.
  - **Step-overlay edit mode.** When MTX is active, an overlay sits on top of the lanes; regular trigger steps are dimmed. Click a step -> NavigationSplitView shows the track name + step number + an Assign button.
  - **Routing UX -- Assign + turn a knob.** Click Assign on a step; the editor enters learn mode; turning a knob in the editor binds that param's current value as a P-lock for that step. Repeat up to 4 times per step.
  - **Indicator on the regular trigger editor.** A small dot in the top-right corner of the step cell signals "this step has a P-lock". Open: visual treatment if both S-MTX and F-MTX locks exist on the same step (two dots? colour-coded one?).
  - **Storage:** per-step `synthLocks: [String: Double]` and `fxLocks: [String: Double]` on the relevant `TrackPreset` step shape. Empty by default; bounded to 4 entries each per the per-step ceiling.
  - **Excluded targets:** same exclusion list as the modulation system (master FX / master volume / BPM / groove / step toggles).
  - **Open design questions:** one MTX button with an S/F sub-mode toggle, or two separate buttons in the toolbar? Indicator treatment for steps with both S- and F-locks? Edit-mode keyboard shortcuts to dismiss the overlay? Resolve in the formal brainstorm cycle.

### #14 Rethink the groove and shuffle engine

https://github.com/jongsma/polytope/issues/14 · enhancement, needs spec

Rethink how groove and shuffle work. There are no notes yet beyond the title, so this starts with a conversation.

##### Notes from TODO.md

- [ ] Rethink groove/shuffle engine

## v1.0

### #15 Feedback channel

https://github.com/jongsma/polytope/issues/15 · enhancement

Give users a way to reach the developer once the app is public: probably a static page and an e-mail address, a Help menu item and a line in the manual. Until then, feedback goes through TestFlight.

##### Notes from TODO.md

- [ ] Community + feedback channel -- give users a way to reach the developer (moved from v0.9 on 2026-11-05: beta testers are known personally and use TestFlight feedback). User, 2026-11-05: probably a static page with a dedicated e-mail address instead of Matrix (Matrix and a Codeberg bridge set aside for now). The address will be polytope@moderated.studio (user, 2026-11-25); create it before going live; until then the About window says "Send feedback through TestFlight". When the address / page exists: a Help menu item ("Send Feedback..." opening a mailto: or the page) and a line in the manual's beta cover.

### #16 VST3 plugin

https://github.com/jongsma/polytope/issues/16 · enhancement, needs spec

A VST3 plugin of Polytope for macOS, built on the C++ render core. Replaced the iPad layout in v1.0 (2026-12-15). The spec settles VST3 alone or with CLAP, how it relates to the Audio Unit issue, and whether the remaining portable libm work comes first.

##### Notes from TODO.md

- [ ] VST3 plugin of Polytope for macOS (user, 2026-12-15: replaces the iPad layout in v1.0; spec with the user first). Builds on the C++ render core (FX to C++, post-migration clean-ups A and B). The spec settles VST3 alone or VST3 plus CLAP (the former "feasibility of VST3 or CLAP" line), how it relates to the Audio Unit item under v1.x, and whether the Portable libm follow-up comes first. What still runs on Darwin libm after the portable libm follow-up (2026-12-16): the engine voices (bit identical to the Swift reference engines), the four FX exemptions (filter FREQ-ramp prewarp, ladder input stage, Granular window, Plate MOD), and Swift-side math feeding C++ beyond the knob law (LFO shapes unchecked); the bench gate ran on Apple Silicon only.

### #17 App Store release

https://github.com/jongsma/polytope/issues/17

Move from the TestFlight beta to App Store distribution.

##### Notes from TODO.md

- [ ] App Store distribution (replaces TestFlight beta)

### #18 Example presets and sound-design tips

https://github.com/jongsma/polytope/issues/18 · documentation

The in-app manual already covers every engine, rhythm mode, filter, delay, reverb and master stage, and `ManualCompletenessTests` keeps it complete. What the old "User manual" item asked for beyond that: sound-design tips and example presets.

##### Notes from TODO.md

- [ ] User manual -- comprehensive guide covering the application, all rhythm generators, and all synth engines with parameter descriptions, sound design tips, and example presets

### #19 Companion website

https://github.com/jongsma/polytope/issues/19 · enhancement

A landing page with App Store links, screenshots, feature highlights and links to the repository and the manual.

##### Notes from TODO.md

- [ ] Companion website -- marketing / landing page with App Store links (macOS app, and the VST3 plugin when v1.0 lands), screenshots, feature highlights, link to the repo and the user manual.

## v1.x

### #20 Settable master length

https://github.com/jongsma/polytope/issues/20 · enhancement, needs spec

Let a pattern's master length be set on its own instead of always being the longest track (for example a 12-step pattern with a 16-step hat that keeps running). Touches the pattern format, song timing and the page bar.

##### Notes from TODO.md

- [ ] Settable master length (user, 2026-12-12): today the master length is always the longest track, and RESET AT MASTER on the TRACK tab suggests it can be set. Let the user set a pattern's master length independently of the track lengths (for example a 12-step pattern with a 16-step hat that keeps running). Touches the pattern format, song timing and the step grid's page bar. Spec with the user first.

### #21 Ableton Link

https://github.com/jongsma/polytope/issues/21 · enhancement, needs spec

Tempo, beat and start/stop sync with other apps and devices on the network. The Link SDK would be the project's first external dependency, and an App Store build needs Ableton's proprietary licence.

##### Notes from TODO.md

- [ ] Ableton Link -- tempo, beat and start/stop sync with other apps and devices on the network (user, 2026-11-05). Spec with the user first. Notes: the Link SDK is a C++ library under GPL-2.0 or a separate proprietary licence from Ableton (an App Store build needs the latter, and it is the project's first external dependency); the sequencer clock must follow Link's beat timeline while keeping every step derived from `stepsElapsed` (CLAUDE.md tempo-sync gotcha).

### #22 MIDI in and out

https://github.com/jongsma/polytope/issues/22 · enhancement, needs spec

A full MIDI implementation: MIDI out as a device, and MIDI in for control surfaces such as Ableton Push.

##### Notes from TODO.md

- [ ] Full MIDI implementation. including a MIDI device for MIDI out, MIDI in for control surfaces support such as the Ableton Push.

### #23 Audio Unit

https://github.com/jongsma/polytope/issues/23 · enhancement, needs spec

An Audio Unit version of Polytope, where held MIDI notes trigger patterns (C3 plays pattern 1, C#3 pattern 2, and so on). The realtime-safe render API has no Swift door, so the render callback may need to move into C or C++.

##### Notes from TODO.md

- [ ] Audio Unit support, create an Audio Unit version of Polytope (working name Groovy.au). In the plugin, MIDI notes trigger patterns while held: C3 plays pattern 1, C#3 pattern 2, and so on (user, 2026-12-06; project 3 of 3, spec with the user first).
  - **Render core will likely need to be C/C++, not Swift.** Under the macOS 27 SDK, `CA_REALTIME_API` is defined as `[[clang::nonblocking]]` (`CoreAudioTypes/CoreAudioBaseTypes.h`) and is applied across `AUAudioUnit`'s render, MIDI, and transport blocks -- `internalRenderBlock` included. AVFAudio gained realtime-safe twins of the render entry points in the same release (`AVAudioSourceNodeRenderBlockRealtimeSafe` + `initWithRealtimeSafeRenderBlock:`, plus the `AVAudioSinkNode` / `AVAudioIONode` equivalents), and every one of them carries `__SWIFT_UNAVAILABLE_MSG("Swift is not supported for use with audio realtime threads")`. So the new realtime-safe API has no Swift door, and Apple now states the position outright in the SDK. Nothing is broken today: the classic `initWithRenderBlock:` used by `SequencerEngine` is not deprecated and the app builds and passes its full suite under Swift 6.4. But the AU port should budget for moving the render callback into a small C/C++ translation unit with Swift above it, rather than carrying today's Swift-all-the-way-down callback into `Groovy.au`. (Noted 2026-09-20 against Xcode 27.0 / Swift 6.4 / MacOSX27.0.sdk.)

### #24 Tuning systems

https://github.com/jongsma/polytope/issues/24 · enhancement

Pluggable tuning systems for the engines and the sequencer's pitch lanes: equal temperaments, just intonation, combination product sets, non-octave scales, sieves and harmonic series.

##### Notes from TODO.md

- [ ] Pluggable tuning systems for engines and sequencer pitch lanes. Spec: [`docs/plans/2026-11-07-tuning-systems-design.md`](https://github.com/jongsma/polytope/blob/main/docs/plans/2026-11-07-tuning-systems-design.md). Introduces a `TuningSystem` protocol (`frequency(forDegree:)` + `degreesPerOctave` + reference pitch + label) and six concrete systems: N-TET (Blackwood / Darreg, covers 19/22/24/31/53), Just Intonation lattices (Pythagorean, 5-limit diatonic, 7-limit diamond, Partch 43), Wilson Combination Product Sets (Hexany / Dekany / Eikosany), Carlos non-octave (Alpha/Beta/Gamma), Xenakis sieves (algebraic data type that doubles as both a pitch scale and a rhythm generator over the same expression), and harmonic / subharmonic series (Otonality / Utonality). Engine integration is non-breaking: each engine's frequency parameter accepts an optional `(TuningSystem, degree)` override and falls back to the literal Hz value otherwise. Sequencer change: each step gets an integer `pitchDegree`; conversion to Hz happens at render time. Pairs especially well with the Modal engine and Modal reverb (mode ratios derived from the same lattice = a digital Cloud Chamber Bowls). Suggested build order in the spec: N-TET first, then JI lattices, then CPS, then harmonic series, then sieves, finally Carlos.

## v2.x

### #25 ANS engine

https://github.com/jongsma/polytope/issues/25 · enhancement, needs spec

An engine after Murzin's photo-optical ANS synthesizer: a drawn or imported image of 720 sine rows played back as sound. Its asset path for user material could also open the way to sampling.

##### Notes from TODO.md

- [ ] ANS engine: an emulation of Murzin's photo-optical ANS synthesizer as a new streamed engine, where a drawn or imported "plate" (an image of 720 sine rows over time) is played back as sound. Research and design proposal: [`docs/plans/2026-11-08-ans-synthesizer-design.md`](https://github.com/jongsma/polytope/blob/main/docs/plans/2026-11-08-ans-synthesizer-design.md) (Part A the instrument, Part B the engine, with a phased plan). Its asset path for user material (plates, imported images) is meant to be generic, so it also opens the door to sampling-like features in Polytope. Spec with the user first (user, 2026-11-08).

## No milestone

### #26 Portable libm: the last four exemptions

https://github.com/jongsma/polytope/issues/26 · performance

Four FX sites still call Darwin libm because a portable form costs too much CPU. Each needs a cheaper portable form (a table or a lower-degree fit with its own goldens) before it can move.

##### Notes from TODO.md

- [ ] Portable libm, remaining FX exemptions (from the portable libm follow-up, 2026-12-16; costs measured in its plan's As built): filter FREQ-ramp prewarp `tan` (+2.5-2.9 % batched), `ladderTanhXdX` (+1.7-5.0 %), Granular grain-window `cos` (+4-6 %), Plate MOD `sin` (+1.7 % alone, over the gate with the send path). Each needs a cheaper portable form (a table or a lower-degree fit with its own goldens) before it can move off libm.

### #27 PITCH delay: saturated loop CPU

https://github.com/jongsma/polytope/issues/27 · performance

The PITCH delay's saturated feedback loop costs 10-12 % more per unit with the portable tanh (accepted in ruling R-9). Cheap first attempts are listed below.

##### Notes from TODO.md

- [ ] PITCH saturated loop (loop gain > 0.95) is +10-12 % per unit with the portable tanh (ruling R-9, accepted); cheapest first attempt: `always_inline` on `kneeSat` / `softSat`, then a four-tanh batch.

### #28 Scanned: sensitive to code alignment

https://github.com/jongsma/polytope/issues/28 · performance

Scanned heavy read 4 % slower after a link-order shift with no code change. If it comes back, consider an explicit alignment.

##### Notes from TODO.md

- [ ] `ScannedVoice::step` is sensitive to code alignment: a link-order shift (56 to 8 mod 64) read +4 % on Scanned heavy with no code change (portable libm Task 11); consider an explicit alignment if it recurs.

### #29 Stem export runs the master bus for nothing

https://github.com/jongsma/polytope/issues/29 · performance

A stem export runs the whole master bus (four times oversampled Valve included) for every block and throws the result away (see [`Sources/GroovyBox/Export/OfflineRender.swift`](https://github.com/jongsma/polytope/blob/main/Sources/GroovyBox/Export/OfflineRender.swift), near line 640). Skipping it would make stem exports faster. Found as a note under a finished item in `TODO.md`.

##### Notes from TODO.md

- Related speed-up: stem exports run the whole master bus (4x Valve included) and throw it away.

### #30 iPad layout

https://github.com/jongsma/polytope/issues/30 · enhancement, needs spec

Adapt the interface to the iPad. Moved out of v1.0 on 2026-12-15: the interface has grown complex enough that an iPad layout costs a lot, and the VST3 plugin is more interesting. Haptic feedback (knob drags, step toggles, BPM changes) was a separate v1.0 item tied to this work and is folded in here; a Mac with a Force Touch trackpad could use it too.

##### Notes from TODO.md

- [ ] iPad layout adaptation (moved out of v1.0 on 2026-12-15, user: the interface has grown complex enough that an iPad layout is costly and less interesting than the VST3 plugin). Note: NavigationSplitView was evaluated and rejected for the grid in v0.7.
- [ ] Haptic feedback on interactive controls (knob drags, step toggles, BPM changes)

### #31 Codeberg as a pull mirror of GitHub

https://github.com/jongsma/polytope/issues/31

Stop pushing to Codeberg from the local client. Today `origin` has two push URLs (GitHub and Codeberg), so one `git push` updates both; a client error or a half-done push can leave the two repos out of sync. Codeberg should follow GitHub on the server side instead, with GitHub as the one source of truth.

GitHub has no built-in push mirror, and a GitHub Action pushing to Codeberg would need a stored credential, which the CI rules rule out. The route is a Codeberg pull mirror.

##### Steps

- [ ] On Codeberg (maintainer): a mirror can only be made when the repo is created, so delete or rename the current codeberg.org/jongsma/polytope, then create it again with "New migration", source https://github.com/jongsma/polytope, "This repository will be a mirror" ticked, and a sync interval.
- [ ] Check the mirror: a push to GitHub shows up on Codeberg after the interval (or after "Synchronise now").
- [ ] Remove the Codeberg push URL from `origin`, so `git push` goes to GitHub only.
- [ ] Update CLAUDE.md "Conventions" (the push line) and CONTRIBUTING.md to say Codeberg is a pull mirror and is never pushed to.
- [ ] Codeberg repo settings: pull requests off, description says it is a mirror.

Until the mirror is checked, keep pushing as now.

