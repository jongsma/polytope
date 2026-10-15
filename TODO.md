# TODO

## v0.7 -- Native UI + Liquid Glass

Direction: drop the Catppuccin-first personality. Default chrome follows the OS (dark/light) with Liquid Glass surfaces on macOS 26+, falling back to `.regularMaterial` / `.ultraThinMaterial` on macOS 14/15. Catppuccin palettes move into an optional theme switcher.

- [x] UI guidelines document (`docs/UI_GUIDELINES.md`) -- complete. Captures all design principles, colour tokens, theme system, section/panel layouts, control patterns, accessibility rules, per-track vs master state, native toolbar conventions, tooltip rule, typography (11-tier mapping onto Apple text styles), and spacing (`@ScaledMetric` for text-tied padding; fixed-pitch surfaces enumerated).
- [x] Native UI refresh -- adopt Apple design language, OS-native dark/light mode, Liquid Glass on macOS 26+. Editor-panel migration to `@Environment(\.theme)` complete (see Done). All sub-items resolved (toolbar transport done; .bordered + Picker(.menu) shipped; .inspector/.sheet and NavigationSplitView rejected by mixer-experiment analogy; KnobView native-control attempt tried-and-reverted).
  - [x] Replace custom KnobView with native control where appropriate -- TRIED AND REVERTED. Migrated 18 integer pattern knobs in `AlgorithmControls/*` to `Stepper` (RULE used `TextField` + `Stepper`), but the layout looked wrong on a wide editor panel (label and chevrons disconnected; tried compact + horizontal layouts but visual inconsistency vs the surrounding knobs killed it). All algorithm-controls panels reverted to `KnobView` + `Double` casts. Synth / FX / Dynamics / SoundEditor knobs were never in scope. See `docs/plans/2026-05-06-knob-to-stepper-design.md` for the original design (kept for posterity).
  - [x] Use `.bordered` button styles + native `Picker(.menu)` where appropriate -- TAP TEMPO, algorithm-controls preset rows + Aksak `+2`/`+3`, and ExportView Cancel migrated to `.bordered`. 10 FXPanel `Menu`-disguised-as-pill pulldowns migrated to `Picker(.menu)`; `pulldownPill` helper deleted. Selection pills, REROLL, Aksak group cells, and accent-palette swatches stay custom (color = state identity). `.controlGroup` deferred. See `docs/plans/2026-05-07-bordered-buttons-design.md`.
  - [x] Adopt `.inspector` or `.sheet` for editor panel instead of custom overlay -- REJECTED by analogy with the mixer experiment. EditorPanel is richer than the mixer (horizontal knob rows in algorithm controls, multi-section FX panel, sound editor) and would not fit the narrow inspector column. `.sheet` would block the grid during editing, breaking the "tweak a sound while watching the pattern play" workflow. The current bottom drawer is the right shape for the content. Keep custom overlay.
    - [x] Mixer-as-inspector experiment -- tried, looked wrong (the rounded inspector capsule chops off the channel strips and competes with the grid panel). Keep the standalone Mixer window. Don't revisit.
  - [x] Use `.toolbar` for transport controls (play, BPM, volume) in the window toolbar
  - [x] Evaluate NavigationSplitView for track list + editor layout -- REJECTED. A step sequencer is fundamentally a "see all tracks at once" UI; the 6-track grid is the visual point. Pulling tracks into a sidebar forces one-at-a-time selection and loses pattern visibility. There is no natural list (tracks already shown in grid; patterns are single-session today; algorithms live in the editor tab). The window is already wide -- NavigationSplitView shines for hierarchical scrollable content, which GroovyBox's macOS UI is not. Note: the v1.0 "iPad layout adaptation with NavigationSplitView" bullet is a different use case (iPad screen widths benefit from a collapsible sidebar) and stays open.
- [x] Dynamic Type support -- create semantic font size tiers that scale
  - [x] Grid layout is fixed-pitch by design, but labels, controls, editor text should scale
  - [x] Use `@ScaledMetric` for padding and spacing values
- [x] Focus management -- KnobView accepts focus + arrow-key control (1% nudge, Shift fine 0.1%, Option coarse 10%). Tab order across the ~145 knob call sites falls out from `.focusable(true)`. Grid arrow-key navigation + transport / mixer / preferences keyboard shortcuts already shipped earlier in v0.7. Editor-region tab handoff and Cmd+1/2/3 editor-tab shortcuts deferred to a post-1.0 expansion if useful. See `docs/plans/2026-05-07-knob-keyboard-focus-design.md`.

## v0.9 -- Beta (TestFlight)

Re-scoped 2026-09-26: build 0.8.0 is already with testers, so v0.9 is "what beta testers need" -- beta infrastructure plus the features and fixes testers will hit first. The remaining v0.8 feature work moved to v0.10.

- [ ] **What's New splash screen** (high priority) -- a window shown at launch that summarises the current build for testers and users: **New** (features), **Changed** (behaviour, sound or UI changes, fixes), and **Known issues** (open bugs and limitations).
  - "Don't show this again" checkbox. The opt-out is stored per app version (`CFBundleShortVersionString` + build number in UserDefaults), so after an update the splash shows again once with the new notes.
  - Also reachable on demand from the Help menu ("What's New in Polytope"), regardless of the opt-out.
  - Content is bundled per version (not fetched), written at release time from the merged features, TODO and beta feedback. User-facing text says "Polytope".
  - Needs a spec and a plan first (CONTRIBUTING "Design Workflow"). Open questions for the spec: sheet over the main window vs separate window; markdown vs structured JSON for the notes; what to show on the very first launch (welcome text instead of a changelog?).
- [x] TestFlight beta distribution -- archive, sign, upload to App Store Connect
  - Packaging scaffolding and signing are COMPLETE (xcodegen project, icon, entitlements, sandboxed build verified locally, real team ID set). Build 0.8.0 is live for internal and external testers (2026-09-25). Runbook: `docs/TESTFLIGHT.md`.
  - [x] Apple Developer Program enrollment -- active (individual, team `AM3K2TRA8U`, renews 2027-07-01). (2026-09-20)
  - [x] Bundle identifier `com.tonefreak.groovybox` (set in `project.yml` / `GroovyBox.xcodeproj`)
  - [x] App sandbox entitlements (`GroovyBox.entitlements`: app-sandbox + user-selected file read-write; audio is output-only so no mic entitlement)
  - [x] App icon (1024x1024 base + full macOS `AppIcon.appiconset`, 10 size entries)
  - [x] Xcode app target for archiving (`GroovyBox.xcodeproj` generated from `project.yml` via xcodegen; sandboxed ad-hoc build verified to launch crash-free)
  - [x] Set real `DEVELOPMENT_TEAM` -- `AM3K2TRA8U` in both `settings.base` blocks of `project.yml`, `GroovyBox.xcodeproj` regenerated. Automatic signing; Xcode creates the distribution cert on first Archive. (2026-09-20)
  - [x] App Store Connect app record (macOS, bundle id com.tonefreak.groovybox, SKU). Store listing name is **Polytope: Drum Machine** -- "GroovyBox" is taken on the App Store. Bundle id and repo stay `GroovyBox`. (Superseded 2026-09-26: the display name under the icon is now Polytope too -- see the logo item below and README "Naming".) Rationale + rejected names in `docs/TESTFLIGHT.md`.
  - [x] Xcode archive -> upload to App Store Connect via Xcode Organizer -- 0.8.0 (1) uploaded 2026-09-20, universal (Intel + Apple silicon), signed against team `AM3K2TRA8U`. Trap hit and documented: archiving `Package.swift` instead of `GroovyBox.xcodeproj` yields a Generic Xcode Archive whose only Distribute option is Custom. (2026-09-20)
  - [x] Internal testing group -- created and build 0.8.0 (1) assigned. No Beta App Review needed, so it went live within minutes of processing finishing. (2026-09-21)
  - [x] External testing group -- Beta App Review passed for 0.8.0, build assigned, first external testers invited 2026-09-25. Review took 4 days (2026-09-21 submit -> 2026-09-25 approve), in line with the 2-7 day range. Later builds of 0.8.0 skip review. (2026-09-25)
- [x] Feedback collection -- TestFlight built-in screenshot + feedback workflow (live with external testing, 2026-09-25)
- [ ] Crash reporting -- integrate with Xcode Organizer crash logs from TestFlight builds
- [ ] Community + integrations -- give beta testers somewhere to chat and report alongside TestFlight's built-in feedback.
  - [ ] Matrix.org server on `matrix.codeberg.org` -- create a `#groovy-box` room (or similar) for user and contributor chat.
  - [ ] Codeberg <> Matrix integration -- wire the Codeberg repo so issue / PR activity posts to the Matrix room (webhook or the official Codeberg-Matrix bridge if available).
- [x] Timbre drift -- render a second sample with drifted synth params for multi-stem secondary voice. As built: stem B of Phase / Polyrhythm tracks plays a cached sample rendered with seeded per-track offsets of up to +/-(drift x 25%) on each continuous param (`DSP/TimbreDrift.swift`, `SampleCache` drifted variants), in live playback and export.
- [ ] Preset browser -- menu with factory presets and user presets folder, quick-load without file dialog
- [ ] Engine-param API surfaces unit metadata (Hz / ms / dB / % / count) so per-engine knobs in `SoundEditor` get the same always-on value readout the FX / Dynamics knobs have. Today only knobs whose call site hard-codes `unit:` show units; engine knobs fall back to a unit-less numeric.
- [ ] Modulation system -- 4 global LFOs + 4 envelope followers per track that can route to almost any parameter in the editor.
  - **4 global LFOs.** Rate in Hz OR BPM-synced (1/2, 1/4, 1/8, ...). Shapes: sine, triangle, saw, square, sample & hold. Phase offset. Each LFO has up to 4 destinations.
  - **4 envelope followers per track.** Same destination ceiling (4 each).
  - **MOD button in TransportToolbar** opens a dedicated modulation window using `NavigationSplitView`. (The v0.7 NavigationSplitView rejection was for the editor/grid layout where "see all tracks at once" is the point. Modulation routing is genuinely hierarchical -- sources -> destinations -- and drills naturally into one source at a time, which is what NavigationSplitView is for.)
  - **Routing UX -- Assign + click target.** User clicks "Assign" on a source. The editor enters a learn mode where assignable parameters glow. Clicking a target binds it; each binding has a depth control.
  - **Targets:** all synth engine knobs, track FX (filter / crusher / stutter / delay / reverb), track gain / pan / pan spread / timbre drift.
  - **Excluded targets:** Master FX (compressor, limiter, tape, transformer, valve, console), master volume, BPM, groove, step toggles.
  - **Storage:** `GroovyPreset.lfos: [LFOConfig × 4]` (global); `GroovyPreset.tracks[i].envFollowers: [EnvFollowerConfig × 4]` (per-track).
  - **Modulated-knob visualisation:** halo / marker showing current modulated value vs base. TBD at design time.
  - **Open design questions:** what does the envelope follower follow (track audio out, voice gate envelope, external input)? Unipolar vs bipolar depth semantics? Resolve as each slice lands.
  - **Implementation roadmap (slice plan):**
    - [x] **Slice A (shipped).** LFO core + audio-path block-rate evaluation + hardcoded routing (LFO 1 -> every track's filter cutoff). Per-LFO toggle + rate (Hz) + shape (sine / tri / saw / sq / S&H). Hardcoded depth (50% normalized swing). No persistence. Proves the audio loop end-to-end.
    - [x] **Slice B (shipped).** Configurable per-LFO routing: up to 4 bindings per LFO, target = (track + FX param), unipolar 0..1 depth. 24-target universe (filter freq / filter res / crusher rate / crusher bits x 6 tracks). Inline binding editor in the temporary popover. Preset + last-session persistence with `decodeIfPresent` back-compat. See `docs/plans/2026-05-09-modulation-lfo-slice-b-design.md`.
    - [x] **Slice C (shipped).** BPM-sync rate mode (8 straight divisions, 4 bars to 1/32) + phase offset (0..1 cycle fraction). Phase resets on transport start to align synced LFOs with the bar grid. Inline sync toggle + division picker + phase-offset slider in the temporary popover. Persistence with `decodeIfPresent` back-compat. See `docs/plans/2026-05-09-modulation-lfo-slice-c-design.md`.
    - [x] **Slice D (shipped).** Routing window (`Cmd+Shift+L`) with `NavigationSplitView` -- sidebar of 4 LFOs (status chips: enabled dot + name + rate + binding count) + detail panel hosting the slice-A/B/C controls. Assign-mode: click "+ Add binding" -> banner at top of main window + green ring on the 24 slice-B target knobs (filter freq / Q / crush rate / bits per track) -> click any target to bind. Esc / X cancels. ModPopover deleted; MOD toolbar button now opens the routing window. See `docs/plans/2026-05-09-modulation-lfo-slice-d-design.md`.
    - [x] **Slice E (shipped).** Modulated-knob halo: outer arc (theme accent) on each FX target knob (filterFreq / filterRes / crushRate / crushBits per track) tracking the live LFO offset at display refresh. Halo at 0.4 opacity when bound but inactive (static affordance), 0.85 when actively modulated. New `ModulationMonitorState` (lock-free `UnsafeMutablePointer<Double>` mirroring `MeterState`) bridges audio writes to UI reads via `TimelineView(.animation)` in `KnobView`. Slice-D `AssignmentBanner` updated to `theme.accent` for color consistency under Catppuccin variants. P-Lock dot affordance documented as future convention; not built. See `docs/plans/2026-05-09-modulation-lfo-slice-e-design.md`.
    - **Slice F.** Envelope followers -- 4 per track. Reuses routing infra; same destination mechanism. Resolves the "what does the env follower follow" design question.
- [ ] PitchShiftDelay grain-anchor redesign. The 2026-06-12 audit measured up to ~109 cents pitch error and ~68% AM ripple at default shift (7 semitones) and grain (60 ms) settings. Root cause: single-anchor granular pitch shifting quantizes output pitch to a comb -- each grain snaps back to `delaySamples` behind the write cursor, so only comb frequencies are represented. Fix requires phase-aligned splicing (align grain boundaries to pitch periods) or pitch-synchronous re-anchoring (read offset advances proportionally between anchors, not with a snap-back). Only NaN recovery was applied in the 2026-06-12 delay/reverb campaign; a redesign is needed. See `DELAY_EFFECTS.md` (PitchShift section) for the as-built limitation note.
- [x] Fibonacci generator -- range controls. As built (2026-09-28): `FibonacciGenerator` takes `begin` / `end` by value (default 0...55, snapped to Fibonacci numbers, capped at F48) plus an opt-in `wrap` that folds values past the step length via modulo (off drops them, matching the old behaviour). BEGIN/END fields step to adjacent Fibonacci numbers and stay ordered; readout shows resolved steps and dropped/folded values; saved in presets. See `docs/engines/RHYTHM_ALGORITHMS.md`. Original spec: previously the generator placed hits at a fixed slice of small Fibonacci numbers (0, 1, 2, 3, 5, 8, 13). Add `begin: Int` and `end: Int` controls so users can pick any range of the Fibonacci sequence. Numbers can be arbitrarily large; positions outside the current step length wrap via modulo so the lane is always within bounds (e.g. step 89 on a 16-step grid lands at position 9). Default `begin = 0`, `end = 34` so users see the wrap-modulo behaviour out of the box (Fibonacci values 21 and 34 wrap to positions 5 and 2 on a 16-step grid). Drop the static "Beats at Fibonacci positions:" descriptive text in favour of showing the resolved positions for the chosen range. Two new `FibonacciControls` inputs (likely small TextField + Stepper rows like the Cellular RULE pattern, since values can be large).
- [ ] Live recording -- capture master bus output to WAV/AIFF while playing for live jam recording
- [x] Export ignores single-stem track pan. Fixed 2026-09-28: `mixStep` now writes single-stem hits at `track.pan`; `AudioExporterTests` checks both channels against the live pan law and that hard-right silences the left. Original report: `AudioExporter.mixStep` writes single-stem tracks at pan 0 (`write(plain, pan: 0)`), while the live callback uses `track.pan`, so a panned track plays off-centre but exports centred. Fix: pass `track.pan` and add an exporter test asserting L/R balance for a panned single-stem track. Predates timbre drift; found during its review. (2026-09-26)
- [x] Step brush, fills, and shift (beta feedback, 2026-10-01). Drag paints/erases across rows; Manual panel FILL (4/4, 8ths, 16ths, Offbeat, Backbeat, Clear) and SHIFT `<` `>` replace ROTATE; touching a generated track converts it to Manual (Phase edits its source). Fixes Manual rotate compounding. Spec: `docs/plans/2026-10-01-step-brush-and-fills-design.md`.
- [ ] Beta feedback batch (2026-10-09, tester A):
  - [x] Show the loaded preset name at the top of the main window (window / document title). Done 2026-10-12: `GroovyPreset.name` (optional) + `PatternView.presetName`; the window title shows it (or "Polytope"); Open falls back to the file name; Save names the pattern after the file and the save panel suggests the current name; restored with the last session. No "Edited" marker (by design).
  - [ ] "Clear everything" / New (2026-10-12): one command (File > New, Cmd+N, with a confirmation) that resets the session to a blank state -- steps, rhythm modes, engines and synth params, track FX, LFOs and bindings, mixer (gain / pan / spread / mute / solo), master bus, BPM, randomise history. `SequencerEngine.clearAll()` exists but only clears steps and has no UI. Open questions for the spec: blank vs the startup default preset; whether to keep sound presets / colours / track names.
  - [x] Save / recall per-track sound presets (engine + params, possibly + track FX). Separate from the whole-pattern `.groovy` preset browser item above. As built (2026-10-09): SOUND pulldown next to ENGINE; `.groovysound` files in `Application Support/GroovyBox/Sounds/`; engine + params + track FX. Spec: `docs/plans/2026-10-09-sound-presets-design.md`.
  - [x] Track FX were never saved -- `.groovy` presets and the last session lost every track's filter / crusher / stutter / delay / reverb. Fixed 2026-10-09 (`TrackPreset.fx`, `SequencerEngine.applyAllTrackFX`). Decoded FX values are clamped to their control ranges, and preset synth params are clamped to each engine's paramRanges (a crafted file can no longer crash the app on load).
  - [ ] Master-bus state is not saved either (MASTER-view filter / crusher / stutter, dynamics, analog stages). Found while fixing track FX persistence.
  - [x] LFO destinations: all engine params and FX -- part A shipped (2026-10): every track FX knob, the track level, pan and pan spread are LFO targets, with click-to-bind rings and halos. Spec: `docs/plans/2026-10-09-lfo-all-targets-design.md`. Synth params *within* a hit are sub-project B (not started).
    - [x] ~~Synth engine params as LFO targets (sub-project B).~~ Split into B1 (shipped, below) and engine batches B2+. Original note: hits were pre-rendered by `SampleCache`, so sweeping inside a hit needs real-time voice rendering. Spike: `docs/plans/2026-10-09-realtime-voice-spike.md`.
    - [x] **B1 (shipped 2026-10-13): C++ render core + Waveguide.** `GroovyDSP` target (C++20, compile-time nonblocking checks), streaming voice pool, Waveguide streamed live, every continuous Waveguide parameter (pitch included) an LFO target, streamed export. Release benchmark of the whole callback with 24 streamed voices: mean 4.78%, p99 5.51%, max 6.32% of the 512-frame budget. Spec and results: `docs/plans/2026-10-12-realtime-voices-b1-design.md`.
    - [x] **B2 (implemented 2026-10-13, branch `feat/realtime-voices-b2`): percussion.** PitchSweepDrum, DualOscNoise, MetallicPartials and LayeredTransient stream through the C++ core (engine table, `VoiceSet`, `prepare` / aux, `VoiceRng`); every continuous kit knob is an LFO target except LayeredTransient's structural `body_layers`, `body_spread`, `air_start`. Worst fidelity -73.4 dB (DualOscNoise). Release benchmark, whole callback, worst case (MetallicPartials heavy: 10 partials, long decay, 24 live voices): mean 10.01%, p99 11.96%, max 14.76% of the 512-frame budget. Results: `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` "B2 results".
    - [x] ~~Waveguide `wg_excite_time` / `wg_position` LFO bindings did nothing on the stream~~ Fixed in B2 (ruling H): trigger-time target slots (`SlotInfo::atTrigger`) take the track's LFO offset at trigger (`handleTrigger`, `Sources/GroovyDSP/VoicePool.cpp`), so they modulate per hit, not within a hit.
    - [ ] Click sweeps prove only 15 of 42 percussion slots: the curvature-spike metric cannot see frequency / decay-rate steps (slope changes) or steps under always-on noise (`Tests/GroovyBoxTests/Support/StreamedSweep.swift`). `StreamedSmoothing` now proves every slot is smoothed; a slope-discontinuity metric would also bound the clicks.
    - [ ] The pitch / detune override in `renderVoice` ignores `SlotInfo.target`, and `noteHz` is not sanitised at trigger, calibrate or render_hit (`Sources/GroovyDSP/VoicePool.cpp`, `Engines.cpp`).
    - [ ] `PitchSweepVoice::kKSCap` (and Waveguide's line cap) assume 44.1 kHz (`Sources/GroovyDSP/PitchSweepDrum.h`).
    - [ ] MetallicPartials advances its FM and carrier phases even when `plate_shimmer` is off (`Sources/GroovyDSP/MetallicPartials.cpp`); harmless, a small CPU saving.
    - [ ] LayeredTransient `body_layers` Double -> Float truncation can differ just below an integer (`StreamedEngines.gdspParams` vs Swift `Int(...)`).
    - [ ] `StreamedEngines.isTarget` rebuilds the key array for every knob (`Sources/GroovyBox/SynthEngines/StreamedEngines.swift`).
    - [x] **B3 (implemented 2026-10-14, branch `feat/realtime-voices-b3`): strings and modal.** KarplusStrong (the default bass, so the whole default kit now streams) and Modal stream through the C++ core; every continuous knob is an LFO target except Modal's structural `body_modes`. KarplusStrong picks KS loop or additive bass once at trigger (ruling 3); both engines share the double-state output high-pass (`HighpassD`, `Sources/GroovyDSP/DSPCore.h`). Worst fidelity -100.3 dB (KarplusStrong `lp_cutoff` min). Release benchmark, whole callback, max thread CPU: KarplusStrong 10.81%, Modal heavy (8 modes, 1 s body, 200 BPM) 10.67% of the 512-frame budget. Results: `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` "B3 results".
    - [x] **B4 (implemented 2026-10-14, branch `feat/realtime-voices-b4`): FM and phase distortion.** FM2Op, FM4Op and PhaseDist stream through the C++ core; every continuous knob is an LFO target; menu params are held per hit (`GDSP_DISC_SLOTS` 8, ABI 4). Worst fidelity -129.9 dB (PhaseDist `pd_hp` max); FM2Op and FM4Op are below -147 dB. Release benchmark, whole callback, max thread CPU: FM2Op 7.19%, FM4Op 16.44%, FM4Op heavy 39.41% in the full run but 24.65% and 23.88% in two reruns (a one-off outlier; mean 17.4%), PhaseDist 13.74% of the 512-frame budget. Results: `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` "B4 results".
    - [x] **Tune and KarplusStrong pitch section (implemented 2026-10-14, branch `feat/tune-and-karplus`).** The nine tonal engines (Waveguide, KarplusStrong, Modal, FM2Op, FM4Op, PhaseDist, Vosim, Pulsar, Scanned) trade their dead Hz pitch knob for a signed-semitone Tune knob (-12...+12, `*_tune`); old sessions convert on load (`ParamMigration`). The C1/D1 jump, the Modal/FM pitch-knob gaps and the latent no-note gain mismatch are gone (no-note plays C2). KarplusStrong: Bend on the whole sound, Ring, Sub Octave, Brightness and Loop Drive on low notes. Worst streamed fidelity -71 dB (Waveguide sine burst), KarplusStrong -108.6 dB. Release benchmark, whole callback, max thread CPU: KarplusStrong 16.50% (mean 10.31%, was 12.54% / 7.70% before), Waveguide 10.20%, Modal 9.03%, FM2Op 10.76%, FM4Op 18.72%, PhaseDist 16.44%; FM4Op heavy 28.43% fails the gate as it already did before the round (see below). Results: `docs/plans/2026-10-14-tune-and-karplus-design.md` "Results".
    - [x] **FM4Op heavy CPU (fixed 2026-10-15, branch `perf/fm4op-cpu`, bit-identical).** FM4Op heavy (all four ops ringing 1 s on alt sine with feedback) failed the 25% gate in earlier sessions (26.7-28.4% max in the Tune round; 39% once in B4), though this session's baseline peaked just under it. `fmWave` now calls `std::sin(phase)` only for the waves that read it (alt sine and double sine used to compute it and throw it away), and `FM4Voice` caches each operator's phase increment, recomputing it only when Tune, or that op's ratio changes (bitwise compare). Output is bit-identical, pinned by `FMBitIdentityTests` (FNV-1a hashes of FM2Op/FM4Op streamed output, including live Tune/ratio modulation). Release benchmark, whole callback, thread CPU, three runs each, before -> after: FM4Op heavy mean 17.3% -> 16.1%, max 23.0-24.7% -> 20.6-20.9%; FM4Op mean 11.8% -> 10.5%, max 17.2-17.7% -> 13.9-15.5%; FM2Op mean 5.4% -> 5.1%, max 7.6-7.8% -> 6.7-6.9%.
    - [ ] Further FM4Op CPU candidate if needed: skip `ExactDecay`'s per-sample `expf` once the envelope is below -120 dB (`Sources/GroovyDSP/FM.cpp`, `DSPCore.h`). Not bit-identical (it changes operator outputs feeding the chaotic feedback loop), so it needs the -60 dB fidelity bound re-checked instead.
    - [ ] B4 click sweeps cannot bound some slots (FM2Op `fm_attack`, `fm_drive`, `fm_hp`, both decays, `op2_feedback`; FM4Op `op1_decay`, `op4_decay`, `op4_attack`; PhaseDist `pd_dist_decay`, `pd_detune`, `pd_hp`): they use a 2.5 x shipped sanity bound, and FM4Op `op2_decay` / PhaseDist `pd_body_decay` prove with thin margins (m/s 2.39 / 2.25). Wiring is proven by `smoothingIsWired`. Ear-check LFOs on these knobs.
    - [ ] B5 must revisit tests that now use `VosimEngine` as the non-streamed engine fixture (`ModTargetMenuModelTests`, `SynthTargetTests.soundPresetNonStreamedDeactivatesBinding`) when VOSIM streams.
    - [ ] FM4Voice repeats FM2Voice's output stage (high-pass, saturate, peak); PhaseDist adds a third copy. Consider a shared helper (`Sources/GroovyDSP/FM.cpp`, `PhaseDist.cpp`).
    - [ ] Click sweeps prove 10 of 13 KarplusStrong slots (not `sub_decay`, `body_decay`, `ks_bend`: the envelope or bend changes a rate without a level step, best m/s 1.51 for `ks_bend`) and 5 of 9 Modal slots (counted from `ModalStreamTests.sweepCases`: `body_tune`, `body_decay`, `body_spread`, `body_inharm`, `drive`; `hp_freq` lost its proof when the C1 gain bug went; its bound 17.45 is unproven). `ks_brightness` and `ks_loop_drive` prove only on the additive voice (`Tests/GroovyBoxTests/KarplusStreamTests.swift`). Ear-check a brightness LFO on the bass.
    - [ ] CPU headroom candidates (not needed for the gate): Modal `strikeEnv.set` runs every 16 samples without a change guard, also after the strike ends (`Sources/GroovyDSP/Modal.cpp`); KarplusStrong computes `std::pow(2, bend / 12)` and `std::tanh(bias)` every sample (`Sources/GroovyDSP/KarplusStrong.cpp`). Any change must stay bit-identical.
    - [ ] B5 (granular and stochastic): stream Vosim, Pulsar, Stochastic, Scanned.
  - [ ] Disable an LFO binding without deleting it (user request 2026-10-14): a per-binding on/off switch in the LFO window's bindings list, so a binding keeps its target and amount while muted. Needs a persisted `enabled` flag on `LFOBinding` (decoded with a default of true), the audio pass skipping disabled bindings, and the knob halo / range band treating a disabled binding like amount 0. Natural fit for the deferred bindings-list redesign.
    - [ ] Precompute tonal note indices for streamed tracks (ruling 4): today the callback does a per-step string lookup (`StreamedEngines.noteIndex`).
    - [ ] Chokes in export (ruling 7): neither the cached nor the streamed export path applies choke groups.
    - [ ] Per-hit noise variation for streamed engines (needs per-seed level handling).
    - [ ] Every streamed hit uses seed 0x5EED, including stem B on drifted multi-stem tracks, so the A and B stems share identical noise; the cached drift variants used independent noise (`kTriggerSeed`, `Sources/GroovyDSP/VoicePool.cpp`).
    - [x] ~~After a streamed-to-streamed engine switch, LFO offsets landed on the wrong engine's slots~~ Fixed (ruling J): each track's offset row is tagged with the engine its slots were resolved for (`LFOTarget.synthEngine`, `ModOffsetTable.synthEngines()`, `gdsp_render` `offsetEngines`, ABI 3), and the pool applies a row only to voices of that engine.
    - [ ] Waveguide knob changes recalibrate all 21 notes before publishing; measure latency in release and prioritise the playing note if needed.
    - [ ] Known divergence: a choke does not cancel a streamed trigger that is still deferred to a later block (needs a large groove offset plus a choke group).
    Known limitations and follow-ups:
    - [ ] Euclidean STEPS/TAPS change during active TIME modulation swaps taps without a crossfade (click).
    - [ ] Mix targets: `pan` is silent on multi-stem tracks and `panSpread` is silent on single-stem tracks, but the picker shows both as live.
    - [ ] Euclidean `retuneGains` (audio thread) vs `rebuildTaps` (UI thread) write race: fold into the delay/reverb thread-synchronization pass (v0.10).
    - [ ] Waveguide `lineGains` are computed from the target offsets, not the slewed offsets.
    - [ ] Sample-rate change: reverb slews glide to the new values instead of snapping.
    - [ ] Test-coverage follow-ups:
      - [ ] Fill `targetIsAudible` gaps (some implemented targets are untested).
      - [ ] Extend `rangesInsideClamp` to all targets.
      - [ ] Seed the stress-test RNG.
      - [ ] Add a Euclidean return-to-base test.
      - [ ] Add trailing-glide coverage on all 11 effects.
      - [ ] Make the BlockRamp `zeroLength` test bite.
    - [ ] Closing the editor while assigning leaves the grid disabled, so the editor cannot be reopened except by Esc or the banner X. Consider keeping a way to reopen it.
    - [ ] Forward compatibility: older builds drop bindings to targets they do not know.
  - [ ] Offline export ignores LFO modulation (live only).
  - [x] Modal reverb: `TrackFXUIState.rvTone` default 0.55 was shared with Spring (0...1), so a fresh Modal track sat at Modal's 20 Hz floor. Fixed 2026-10-12: separate `rvModalTone` (default 200 Hz); older files migrate on load and keep their sound.
  - [x] LFO "+ Add binding" looks like it does nothing. Fixed: hint inside the LFO window, assign-mode reveal of bypassed sections, and (2026-10) every track FX knob, LEVEL and the mixer fader / pan / spread are targets with green rings. Per-binding depth exists for the modulation-amount question.
  - [x] Randomise function for sound and pattern (one-click random engine params and/or steps). Distinct from Drunk and the "Hiccup mode" item. As built (2026-10-09): Mutate / Randomise / Back after RHYTHM (pattern) and ENGINE (sound), selected track only, 16-step history per section. Spec: `docs/plans/2026-10-09-randomise-design.md`.
  - [ ] EQ / high-low pass on sounds for mixing. The per-track FILTER already does LP / HP / BP but is hidden until its pill is on. Asked the tester whether that covers it or whether they want a separate mix EQ that leaves the filter free for creative use.
  - [ ] Bug (needs repro): "solo naar alles aan" -- solo logic looks correct (`SequencerPattern.isAudible`). Candidates: solo applies at the next step boundary; already-sounding voices and delay / reverb tails keep ringing. Asked the tester for steps.
  - [ ] Bug (needs repro): "kleur filter" -- unclear whether filter tone or a UI colour. Asked the tester for a screenshot / steps.
  - [ ] Sound-tab knob row overflows with no visible way to reach the right side. Engines with many params (e.g. Waveguide) run past the panel edge; the row only scrolls with a horizontal scroll wheel or trackpad swipe, because `SoundEditor.swift` uses `ScrollView(.horizontal, showsIndicators: false)`. Mouse-only users without a horizontal wheel cannot reach the last knobs or LEVEL. Options: show the indicator (as `FXPanel` does), add an edge fade plus chevron buttons that page the row, map vertical wheel to horizontal scroll over the row, or wrap groups onto a second row. Check every engine at the minimum window width.

## v0.10 -- Post-beta features

The v0.8 feature list minus the items pulled into v0.9 (and haptics, moved to v1.0 with the iPad work).

- [x] LFO panel redesign (2026-10-14, branch `feat/lfo-panel-redesign`): the rate text field and shape menu are replaced by icon shape buttons, a rate knob with SYNC, a phase knob and a live one-bar display. Spec and results: `docs/plans/2026-10-14-lfo-panel-redesign-design.md`.
- [ ] LFO bindings list redesign (deferred from the LFO panel redesign, spec decision 2).
- [ ] Free LFOs in export advance at `Const.sampleRate` even when exporting at another rate (`accumulateLFOs` in `Sequencer/SequencerCallback.swift`, called from `Export/StreamedExport.swift`); synced LFOs are fine (they read the grid).
- [ ] Sample-and-hold LFOs miss a draw when one block spans more than one cycle (wrap test `outputPhase < prevOutputPhase` in `LFO.tick`, `DSP/LFO.swift`), e.g. fast divisions with large buffers.
- [x] Synced LFOs drift against the step grid (2026-10-15, branch `fix/synced-lfo-drift`): a synced LFO's phase is now derived from the sequencer's absolute grid position (`SequencerPosition.stepsElapsed`) instead of accumulated from the exact BPM, so it stays locked to the rounded step grid, live and in export.
- [ ] Edit an LFO binding's amount outside assign mode (for example a modifier-drag on a bound knob). Out of scope of the amount and polarity design; revisit if assign mode proves clumsy.

- [ ] Undo (Cmd+Z) for pattern edits -- a stray click can now convert a generated track to Manual, losing its generator settings.
- [ ] Transform section for Manual rows, starting with Invert (flip every step).
- [ ] Show steps beyond 16 in the grid (32/64-step patterns are edited blind today; fills and shift already cover the full length).
- [ ] Velocity painting with the brush.
- [ ] Brush cursor for the step grid.
- [ ] Extend Drunk mode beyond the pattern to the sound -- "Hiccup mode". The `DrunkGenerator` currently only randomises step placement; add per-hit synth-param drift so the sound itself drifts the way the rhythm does. Two new `DrunkControls` params:
  - `hiccupAmount: Float` (0...1) -- scales the per-hit deviation. When 0 the sound stays locked to the engine's current params (today's behaviour).
  - `hiccupMode` -- `.reset` snaps each hit back to the original sound and applies a fresh deviation (bounded random walk per step); `.accumulate` lets each hit's deviation stack on the previous one so the sound drifts far from the original over time (unbounded random walk -- "out of control").

    Per-hit deviation nudges pitch / decay / drive / brightness etc. (engine-dependent). Avoid full re-rendering -- modulate at voice-trigger time so it stays cheap. Same drifting principle could later generalise to other rhythm modes via a shared "Humanise sound" toggle.
- [ ] Per-track lanes with their own settings (beta feedback, 2026-10-09, tester B). Tester wants each sequencer lane to carry its own settings: length, velocity, p-locks, automation. Status of the parts:
  - [ ] Per-lane length (polymeter, e.g. 12-step hat against a 16-step kick). New -- `stepCount` is pattern-wide today.
  - Velocity: per-step `velocities` already exist in the model; UI is the "Velocity painting with the brush" item above.
  - P-locks: the "Parameter locks" item below.
  - Automation: LFO modulation exists (all track FX, level, pan and pan spread); per-lane automation does not.
  - Design question: group these as per-lane settings next to the track row rather than as separate global editors.
- [ ] Single-window app (beta feedback, 2026-10-09, tester B). Tester prefers one-window apps; today the Mixer (Cmd+Shift+M) and LFO routing (Cmd+Shift+L) are separate windows, and the planned P-lock editor would add another. Two testers have now hit window friction (the "Add binding" issue is a symptom). Revisit the v0.7 "keep the standalone Mixer window" decision -- e.g. collapsible panels in the main window. Asked the tester which windows bother them most.
  - Tester B's answer (2026-10-12): the **mixer** must move into the main window first.
  - [ ] Armed mixer channel drives the editor (tester B, 2026-10-12): arming (selecting) a mixer channel makes that track the selected track, so its sound controls (engine knobs, FX) can be tweaked right away without clicking the grid first. Mixer, lane and sound editor all follow one selected track.
  - [ ] Lane of the selected mix channel (tester B, 2026-10-12, needs clarifying): "a track lane of the selected mix channel" next to the mixer. Most likely the selected track's step lane shown beside the mixer; possibly a strip with that channel's settings. Asked the tester which one he means.
- [ ] Parameter locks (S-MTX + F-MTX) -- per-step parameter overrides, Elektron-style, with up to 4 locked parameters per step.
  - **Two matrices:** S-MTX (synth-param locks) and F-MTX (FX-param locks). F-MTX can ship first; S-MTX depends on the Modulation system landing (synth params shape the cached sample, so per-step overrides need the same runtime param-modulation infra).
  - **MTX button(s) in TransportToolbar** open a `NavigationSplitView` editor (same shape as the modulation routing window). Review against the single-window request (2026-10-09) before building -- a third standalone window may be the wrong shape.
  - **Step-overlay edit mode.** When MTX is active, an overlay sits on top of the lanes; regular trigger steps are dimmed. Click a step -> NavigationSplitView shows the track name + step number + an Assign button.
  - **Routing UX -- Assign + turn a knob.** Click Assign on a step; the editor enters learn mode; turning a knob in the editor binds that param's current value as a P-lock for that step. Repeat up to 4 times per step.
  - **Indicator on the regular trigger editor.** A small dot in the top-right corner of the step cell signals "this step has a P-lock". Open: visual treatment if both S-MTX and F-MTX locks exist on the same step (two dots? colour-coded one?).
  - **Storage:** per-step `synthLocks: [String: Double]` and `fxLocks: [String: Double]` on the relevant `TrackPreset` step shape. Empty by default; bounded to 4 entries each per the per-step ceiling.
  - **Excluded targets:** same exclusion list as the modulation system (master FX / master volume / BPM / groove / step toggles).
  - **Open design questions:** one MTX button with an S/F sub-mode toggle, or two separate buttons in the toolbar? Indicator treatment for steps with both S- and F-locks? Edit-mode keyboard shortcuts to dismiss the overlay? Resolve in the formal brainstorm cycle.
- [ ] More bars (2, 4, 8)
- [ ] 32 and 64 steps per loop (data model supports it, UI needs work)
- [ ] Rethink groove/shuffle engine
- [ ] ADAA for transformer extreme-drive aliasing. The `TransformerSaturation` flux model cannot use the block-oversampler approach (the group delay inside the integrate->saturate->differentiate feedback loop shifts the in-band harmonic profile). Residual HF aliasing at extreme drive can be addressed via ADAA (antiderivative anti-aliasing) applied directly to the `fluxSaturate` polynomial -- zero added latency, no feedback-path change. Low priority (transformer aliases are audible only at `xform_drive >= 3.0`; default 1.8 is clean). See `MASTER_BUS_EFFECTS.md` (Transformer Swift notes) for the constraint.
- [ ] PerBandDelay rebuilds band state on the audio thread when BANDS changes.
- [ ] Delay/reverb thread synchronization pass. Per-track delay and reverb effects use typed instance-field parameters (updated by `updateParams` on the UI thread, read by `process` on the audio thread) with no synchronization -- the accepted torn-read posture of the codebase. `updateType` swaps the effect reference on the UI thread; the audio thread reads the old reference until the next call. This pattern applies chain-wide (filter, crusher, stutter, delay, reverb) and to the master-bus effects. A future pass to add lightweight synchronization (e.g. `nonisolated(unsafe)` or an atomic reference swap) would remove the potential for a torn read at a parameter update. Note: the current posture has been stable in practice; this is a correctness-not-a-crash concern.

## v1.0 -- Platform

- [ ] iPad layout adaptation with NavigationSplitView
- [ ] App Store distribution (replaces TestFlight beta)
- [ ] User manual -- comprehensive guide covering the application, all rhythm generators, and all synth engines with parameter descriptions, sound design tips, and example presets
- [ ] Companion website -- marketing / landing page with App Store links (macOS first, iPad when v1.0 lands), screenshots, feature highlights, link to the repo and the user manual.
- [ ] Haptic feedback on interactive controls (knob drags, step toggles, BPM changes)
- [x] Real logo design -- DELIVERED and shipped 2026-09-26, ahead of v1.0. Polytope mark: triangle (kick), square (hi-hat) and pentagon (clap) inscribed in one circle sharing the downbeat vertex -- three cycles of different length starting together, i.e. the polyrhythm the app generates, drawn as a polytope. Both open decision points resolved: it sits at the toolbar leading edge (`PolytopeLogo` as the first item of the `.navigation` group), and the colour follows the theme's *track* palette (`theme.kick` / `theme.hihat` / `theme.clap`) rather than `theme.accent`, so it re-tints per Catppuccin variant. New `AppIcon.appiconset` for macOS + iPadOS; the iOS 1024 was flattened to drop its alpha channel (App Store rejects `ITMS-90717` otherwise). App display name is now **Polytope** (`PRODUCT_NAME`, so `CFBundleName` / menu bar / Finder all agree); bundle id stays `com.tonefreak.groovybox`.

## v1.x -- midi out
- [ ] Full MIDI implementation. including a MIDI device for MIDI out, MIDI in for control surfaces support such as the Ableton Push. 
- [ ] Audio Unit support, create an Audio Unit version of Groovy.swift called Groovy.au.
  - **Render core will likely need to be C/C++, not Swift.** Under the macOS 27 SDK, `CA_REALTIME_API` is defined as `[[clang::nonblocking]]` (`CoreAudioTypes/CoreAudioBaseTypes.h`) and is applied across `AUAudioUnit`'s render, MIDI, and transport blocks -- `internalRenderBlock` included. AVFAudio gained realtime-safe twins of the render entry points in the same release (`AVAudioSourceNodeRenderBlockRealtimeSafe` + `initWithRealtimeSafeRenderBlock:`, plus the `AVAudioSinkNode` / `AVAudioIONode` equivalents), and every one of them carries `__SWIFT_UNAVAILABLE_MSG("Swift is not supported for use with audio realtime threads")`. So the new realtime-safe API has no Swift door, and Apple now states the position outright in the SDK. Nothing is broken today: the classic `initWithRenderBlock:` used by `SequencerEngine` is not deprecated and the app builds and passes its full suite under Swift 6.4. But the AU port should budget for moving the render callback into a small C/C++ translation unit with Swift above it, rather than carrying today's Swift-all-the-way-down callback into `Groovy.au`. (Noted 2026-09-20 against Xcode 27.0 / Swift 6.4 / MacOSX27.0.sdk.)
- [ ] Support for multiple patterns and a pattern sequencer. 

## v1.x -- alternative tunings (microtonal)
- [ ] Pluggable tuning systems for engines and sequencer pitch lanes. Spec: `docs/TUNING_SYSTEMS.md`. Introduces a `TuningSystem` protocol (`frequency(forDegree:)` + `degreesPerOctave` + reference pitch + label) and six concrete systems: N-TET (Blackwood / Darreg, covers 19/22/24/31/53), Just Intonation lattices (Pythagorean, 5-limit diatonic, 7-limit diamond, Partch 43), Wilson Combination Product Sets (Hexany / Dekany / Eikosany), Carlos non-octave (Alpha/Beta/Gamma), Xenakis sieves (algebraic data type that doubles as both a pitch scale and a rhythm generator over the same expression), and harmonic / subharmonic series (Otonality / Utonality). Engine integration is non-breaking: each engine's frequency parameter accepts an optional `(TuningSystem, degree)` override and falls back to the literal Hz value otherwise. Sequencer change: each step gets an integer `pitchDegree`; conversion to Hz happens at render time. Pairs especially well with the Modal engine and Modal reverb (mode ratios derived from the same lattice = a digital Cloud Chamber Bowls). Suggested build order in the spec: N-TET first, then JI lattices, then CPS, then harmonic series, then sieves, finally Carlos.

## vx.x -- port to other formats and cross platforms (a concept)
- [ ] Investigation into the feasability to support VST3 or CLAP for MacOS. 


      
---

## Done (post-v0.6)

v0.7 work landing incrementally. Most-recent first.

- [x] **LFO amount and polarity** (user feedback 2026-10-13) -- assign mode keeps the open editor tab instead of jumping to FX. A binding's knob position is where modulation starts: signed per-binding amount (default +0.15) set by dragging on the knob in assign mode, a bipolar / unipolar switch per LFO, a one-sided range band, and a signed amount slider with BI / UNI in the LFO window. See `docs/plans/2026-10-13-lfo-amount-polarity-design.md`.

- [x] **Dynamic Type support** -- new `Font.mono(_:Font.TextStyle, weight:)` overload maps the project's 11 raw font sizes onto Apple's 11 semantic text styles. All 89 numeric `.mono(N)` call sites migrated; deprecated overload deleted. `@ScaledMetric` applied to FXPanel pulldownPill, EditorPanel pulldownLabel, TrackRow pill width, and TrackIdentityPopover frame + name field. Step grid, knob circles, meter bars stay fixed-pitch per spec. Visual default-size UI grows ~30-45% (e.g. 11 pt knob labels render at 16 pt). Users tighten via System Settings -> Display -> Text Size. Spec: `docs/plans/2026-05-04-dynamic-type-design.md`. (2026-05-04)
- [x] **Tooltips coverage** -- ~220 tooltips across toolbar, FX/Dynamics panels, rhythm-mode pickers, every engine knob, track pill, and palette swatches. New `.tooltip(_:)` modifier (`Theme/Tooltip.swift`) wraps `.help(...)` and honours a `Preferences.tooltipsEnabled` toggle (Accessibility tab). Engine knobs read their help text from a new `SynthEngine.paramHelp` dict mined from `docs/engines/SYNTH_ENGINES.md`. `CONTRIBUTING.md` codifies a mandatory tooltip rule for all interactive controls + a `paramHelp` rule for new engine params. Spec: `docs/plans/2026-05-03-tooltips-design.md`. (2026-05-03)
- [x] **Native toolbar for transport** -- moved every transport / file / session control out of the in-body `TransportBar` HStack and into a native macOS `.toolbar` (`TransportToolbar` ToolbarContent struct). Native chrome via SF Symbol Buttons / Slider / Menu where SwiftUI has equivalents; custom views (`BPMControl`, `TapTempoButton`, `MeterView`) hosted inside ToolbarItems where no native equivalent fits. Play button shrunk from 48 pt circle to system-sized button tinted `theme.bass` (or `theme.destructive` when playing). `GROOVY.SWIFT` text logo deleted; real-logo design tracked separately. Spec: `docs/plans/2026-05-03-toolbar-transport-design.md`. (2026-05-03)
- [x] **Track identity popover** -- rename pill + colour palette moved out of `SoundEditor`'s SOUND tab and into a popover anchored to the track-name pill in the main grid. Triggers: double-click the pill or right-click → "Edit Track..." (single-click still selects). New `TrackColorPalette` view extracted for inline use; standalone `TrackColorPicker` deleted. SOUND tab is now purely engine + per-knob params. Spec: `docs/plans/2026-05-03-track-identity-popover-design.md`. (2026-05-03)
- [x] **Custom per-track colours** -- new `TrackColorPicker` next to the rename pill in `SoundEditor`. Optional `customColor: String?` on `TrackState` and `TrackPreset` (decodeIfPresent for legacy presets). `Theme.trackColor(_:custom:)` resolves the override when valid, falls back to the theme palette otherwise. New `TrackPalette` enum holds the curated 12-swatch set (Red / Orange / Yellow / Mint / Green / Cyan / Blue / Indigo / Purple / Pink / Brown / Gray) so the view layer never calls `Color(hex:)` directly. Picker shows a "Default" row to revert to theme. Spec: `docs/plans/2026-05-03-track-colours-design.md`. (2026-05-03)
- [x] **Limiter GR meter + master output meter** -- `BusLimiter` exposes peak per-block `gainReductionDb` mirroring `BusCompressor`. `DynamicsPanel` LIM section gains a 12 dB-scale LED column matching the existing 24 dB COMP column; shared `grMeter(value:maxDb:)` helper with proportional `ledColor` thresholds works for both scales. Transport bar gains a stereo master meter inside the volume capsule (reads `engine.meterUiState.masterLeft/Right`). Lifecycle of `MeterUiState` (renamed from `MixerViewState`) moved from `MixerWindow.onAppear/onDisappear` to `SequencerEngine.start/stop` so the transport-bar meter works regardless of mixer visibility. Spec: `docs/plans/2026-05-02-meters-design.md`. (2026-05-02)
- [x] **FM 4-operator engine** -- new `FM4OpEngine` alongside `FM2OpEngine`. 8 TX81Z-inspired routing algorithms, 8 sine-derived waveforms per op (slots 0..3 match FM2Op so character carries across), per-op AD envelopes and self-feedback, default patch tuned to a "Solid Bass" / "Lately Bass" archetype (algo 1 linear chain, cascading decays, Op4 self-feedback). Engine pulldown gains a nested "FM" sub-menu via a new optional `group: String?` field on the `SynthEngine` protocol; FM2Op stays alongside FM4Op so older / smaller iPads (post-v1.0) can pick the cheaper engine. SoundEditor renders the engine as five rows (FM / OP1 / OP2 / OP3 / OP4) via a one-line `stageOrder` extension. 12 unit tests cover params, all 8 algorithms, all 8 waveforms, feedback, pitch, and clamping. Spec: `docs/plans/2026-05-02-fm4op-engine-design.md`. (2026-05-02)
- [x] **Per-track FX overview in the mixer** -- each `ChannelStrip` now shows a vertical FLT / CRSH / STUT / DLY / RVB badge stack between the track name pill and the fader. Active badges fill in the track colour; bypassed ones use a dim neutral fill. Tapping a badge toggles bypass for that FX on that lane and pushes the change to the audio engine, so users can mute the reverb on the snare etc. without opening the editor. Delay / reverb badges remember the last-active type per track in transient `@State`, mirroring the editor's title-pill behaviour. M / S row moves to the bottom of the strip below the pan dial. Drive-by refactor: `TrackFXUIState.toFXState() / delayParams(bpm:) / reverbParams` extensions extract the audio-thread conversion logic that used to live inline in `FXPanel.pushState / pushDelayState / pushReverbState`; both editor and mixer now share the conversion. Master-bus FX badges still TODO. (2026-05-01)
- [x] **DELAY / REVERB title-pill bypass + chevron sweep on FX pulldowns** -- the title pill on the delay and reverb sections now toggles bypass like FILTER / CRUSH / STUTTER / DYNAMICS / TAPE / XFORM / VALVE / BUS, instead of opening the type menu. The type chip moves next to the title (only visible while the section is on) and remembers the user's last active type so toggling off and back on restores it. New `pulldownPill(_:compact:)` helper on `FXPanel` adds a small `chevron.down` glyph to all ten custom-styled menu pills (delay / reverb type, filter LP/HP/BP, BBD chip, bands, shift, preset, modal modes, tape speed, xform core) so it's visible they're pulldowns and not static labels. (2026-05-01)
- [x] **Pan as a circular dial at the bottom of the channel strip** -- replaces the cramped horizontal-slider pan indicator. Notch points up at centre and rotates +/-135 degrees for full L / R; vertical drag (up = right) gives 100pt of travel for the full -1...+1 sweep, so small pan offsets are easy to dial in. Double-click recentres. Pan slot moves to the bottom of the strip below the dB readout (both the dial and the existing PanSpreadIndicator for multi-stem tracks); M / S row slides up to fill the freed top slot. Drive-by: `liquidGlassBackground` now takes a Shape parameter (default Capsule for pill call sites); `themePanelBackground` clips system-theme glass to a Rectangle so the capsule's rounded ends stop bleeding through on wide panels. (2026-04-30)
- [x] **Tap-tempo button** -- new TAP pill in the transport bar between MIXER and BPM (keyboard shortcut: `T`). Uses a small `TapTempoTracker` struct that keeps the last four tap timestamps and reports BPM from the average inter-tap interval; gaps longer than 2 s clear the buffer so a stale sequence doesn't drag the readout. Output is clamped to BPMControl's 40-300 range. Tracker is unit-tested against fixed timestamps (8 cases, no wall-clock dependency). (2026-04-30)
- [x] **Per-track static pan** -- new `pan: Float` field on `TrackState` (range -1...1, default 0), wired through `SequencerCallback` so single-stem voices honour their lane's pan. Multi-stem (Phase / Polyrhythm) tracks continue to use `panSpread` and ignore `pan`; the two are mutually exclusive per track. Mixer `ChannelStrip` slot picks `PanIndicator` (single dot, drag horizontal, double-click recentres) for single-stem tracks and the existing `PanSpreadIndicator` for multi-stem ones. Persisted in `.groovy` presets via new `TrackPreset.pan` field; legacy presets decode with pan = 0 via `decodeIfPresent`. (2026-04-30)
- [x] **Liquid Glass gating** -- new `View.liquidGlassBackground()` helper in `Sources/GroovyBox/Theme/Materials.swift` switches between `.glassEffect()` (macOS 26+) and `.regularMaterial` (macOS 14 / 15) behind `if #available(macOS 26.0, *)`. All eight `.background(.regularMaterial)` call sites in `TransportBar`, `BPMControl`, and `ExportView` route through it. New `View.themePanelBackground(theme:)` companion picks Liquid Glass for the System theme and the opaque hex `theme.background` for Catppuccin variants -- replaces the old `Theme.panelBackground` ShapeStyle property. Mixer window's chrome now upgrades to Liquid Glass on 26+ in one place. Compile-tested against the macOS 26 SDK; deployment target stays macOS 14. (2026-04-29)
- [x] **Three small editor wins** -- (1) Mute / Solo M / S chips inline in the main sequencer grid alongside the mixer's, with the step row dimmed to opacity 0.4 when the track is silenced; (2) pitch editor's 16 columns now line up with the mini step lane (and thus the main grid) -- structural rewrite to mirror the mini lane's flat HStack with 56pt label + 4pt spacing under `.padding(.horizontal, 24)`; (3) delay/reverb type pulldowns gain `.help()` tooltips that surface the full type name on hover (the abbreviated pill text was already visible after the collapsible-FX work). (2026-04-27)
- [x] **Collapsible FX sections** -- per-section knob rows hide when the section is inactive (FILTER/CRUSH/STUTTER off, DELAY/REVERB type 0, DYNAMICS/TAPE/XFORM/VALVE/BUS bypassed). Title pill stays visible so tapping it re-enables + expands the section. Replaces the OFF placeholder text on DELAY/REVERB. Tightens the FX row to just what's actually in use; clicking back into a pill smoothly grows the row again. (2026-04-27)
- [x] **Preferences window (MVP)** -- standard `Cmd+,` Settings scene with tabbed layout (General / Editor / Accessibility). `Preferences` `@Observable` singleton wraps `UserDefaults` under `com.tonefreak.groovybox.preferences.*` and is injected via `@Environment(\.preferences)`. Wired prefs: theme picker (replaces the temporary `View > Theme` debug menu), hide-mini-step-lane override, mixer peak-hold duration (0.5...5.0 s, live-read by `MixerViewState`), respect-Reduce-Motion toggle (passthrough to OS). Heavier sections (expert mode, session defaults, per-track defaults, audio device, export defaults, startup behaviour) deferred -- TODO entry kept open. (2026-04-27)
- [x] **Per-track pitch editor** -- pitch editor now drives per-track `notes: [String]` (any track with a tonal engine, not just bass). `BassPitchEditor` -> `PitchEditor`, parameterized by `track`; track colour follows `theme.trackColor(track)`. PITCH tab visible whenever the selected track's engine is tonal; auto-dismisses when switching to a percussion track. SampleCache renders per-note samples for every tonal track (was bass-only). `GroovyPreset` carries notes per `TrackPreset`; legacy top-level `bassNotes` still decoded for backward compat with pre-2026-04-26 presets. AudioExporter and MIDIExporter follow the same generalised path. PitchSlider gesture: drag (or click) anywhere sets the note and activates the step in one action; double-click disables. `SimultaneousGesture` lets the double-tap fire alongside the zero-distance drag. (2026-04-26)
- [x] **Knob value display** -- `KnobView` always shows the current value above the param label, magnitude-aware decimals ("1.2k" / "120" / "12.0" / "0.50"). New `unit` and `valueScale` parameters wire up Hz / ms / dB / % / bit suffixes; FXPanel and DynamicsPanel knobs have units. Caller-supplied `displayLabel` (STUTTER's "1/4") still wins. (2026-04-25)
- [x] **Mute and Solo per track** -- M / S chip pair on every `ChannelStrip` in the Mixer window. Mute uses `theme.destructive`, solo uses `.yellow`. Standard solo semantics: when any track is soloed, only soloed (and unmuted) tracks remain audible; silenced tracks dim their fader + dB readout. State persists in `.groovy` presets. Future: surface inline in the main sequencer grid too (logged above). (2026-04-25)
- [x] **ExportView migration + `GroovyTheme.swift` deletion** -- final step of the legacy theme cleanup. ExportView migrates onto `@Environment(\.theme)` + semantic system colours. `Font.mono(_:weight:)` salvaged into `Sources/GroovyBox/Theme/Typography.swift` as a `Font` extension; `Color(hex:)` extension salvaged into `Theme.swift`. All 96 `GroovyTheme.mono(...)` call sites swept to `.mono(...)`. (2026-04-25)
- [x] **Editor panel theme migration + visual rework (v0.7)** -- 17 view files migrated off legacy `GroovyTheme.*` onto `@Environment(\.theme)`. Theme struct gained `mantle` and `crust` fields with Catppuccin canonical hexes. Section row pattern, Selector pill, Section title pill, and Pulldown menu recipes documented in `docs/UI_GUIDELINES.md`. Twin RHYTHM / ENGINE pulldowns at the editor header replace the `AlgorithmPicker` pill row. Mini step lane hides for algorithmic rhythms. FX row gains right-edge gradient fade for "more →" cue, vertically-stacked TRACK / MASTER / BYPASS column. KnobView slot width locked at 64 with uniform height. Audio-thread stutter fixes (pre-allocated buffers + per-loop re-capture + crossfade) carried in. Spec: `docs/plans/2026-04-24-editor-panel-migration-design.md`. (2026-04-24 to 2026-04-25)
- [x] **Twin RHYTHM / ENGINE pulldowns** -- replace the `AlgorithmPicker` pill row with two side-by-side pulldown menus in the editor header; engine picker lifted out of `SoundEditor`; algorithm tab button label is now static "RHYTHM" (toggles the controls panel; selection lives in the pulldown). `AlgorithmPicker.swift` deleted. Recipe in `docs/UI_GUIDELINES.md` under "Pulldown menu". (2026-04-24)
- [x] **MIX panel moved to transport bar** -- mixer is a global control, not per-track editor content. Standalone Window (Cmd+Shift+M) with vertical faders, post-fader dB peak meters + peak-hold, stem-spread indicator on Phase / Polyrhythm tracks, master strip with stereo meter. Spec: `docs/plans/2026-04-21-mixer-window-design.md`. (2026-04-21)
- [x] **v0.7 theme foundation** -- `Theme` struct + `@Environment(\.theme)`, System (Pure HIG) + Catppuccin Latte/Frappé/Macchiato/Mocha palettes, migrate core views (ContentView, SequencerGrid, TrackRow, TransportBar, GroovyBoxApp root), temporary `View > Theme` debug submenu. Spec: `docs/plans/2026-04-20-native-theme-foundation-design.md`. (2026-04-20)
- [x] **v0.7 keyboard shortcuts** -- Space play/stop, arrow keys navigate grid + Return toggles cursor, Cmd+S/O/E, Escape cascade. Spec: `docs/plans/2026-04-20-keyboard-shortcuts-design.md`. (2026-04-20)
- [x] **Engine picker indicates tonal vs percussion** -- icon on each engine menu item.
- [x] **Stutter FX** -- displays current division label (1/4, 1/8, 1/16, etc.) next to LEN knob.

## Done (v0.6.0)

- [x] Delay effects -- Euclidean, BBD/PT2399, Per-Band, Pitch-Shift, Waveguide Network (per-track)
- [x] Reverb effects -- FDN, Spring, Diffusion, Granular, Plate, Modal (per-track)
- [x] Master bus rework -- SSL-style compressor with NY parallel mix + soft-knee limiter
- [x] Master bus analog emulation -- Tape Machine, Transformer Saturation, Valve Amplifier, Console Bus
- [x] Delay time BPM sync -- optional tempo lock for Euclidean/BBD/Pitch-Shift with 17 divisions (simple + triplets + dotted) and live ms/division display

## Done (post-v0.5)

- [x] Karplus extreme feedback -- ks_feedback now 0.95...1.01, new ks_loop_drive knob (asymmetric tanh inside the feedback loop, default 0.15), karplusMaxRenderRatio raised 0.25 -> 0.80 so high feedback actually rings
- [x] Spring reverb finetune -- fix RT60 constant (only reverb that had it wrong), widen damping lowpass range, remove drive-as-volume divide, use all three springs in L/R stereo taps
- [x] Typed effect parameters -- replaced [String: Double] params dicts on all 17 master/reverb/delay effects with typed stored properties; eliminates the cross-thread dict race that crashed BusCompressor on startup
- [x] Tape machine finetune -- remove redundant tanh limiter (was dropping ~2 dB + flattening knob sweeps), add +3 dB makeup gain to compensate for Langevin saturation, preserve head-bump biquad state on knob touch (kills click), clamp Jiles-Atherton per-sample update (kills transient crackle)
- [x] Tape knob UI fixes -- add SPEED as a 3-value menu (7.5/15/30 ips, was missing from the UI), apply curve: 2.0 to SAT A and SAT K so knob travel concentrates in the audible zone
- [x] Valve knob responsiveness -- BIAS now measurably shifts harmonic balance (was near-zero across knob due to `bias/mu` scaling; centered at 0.5 with 3x signal-scale mapping), SAG gain reduction 3x for audible pumping, EVEN now generates real 2nd-harmonic content (was outL²*sign → odd function generating 3rd harmonic, corrected to outL²), safety clamp changed from tanh to hard clip at 0.98 so asymmetric BIAS peaks survive the limiter
- [x] Per-track FX UI state -- fix state bleed in FXPanel by moving per-track delay/reverb/filter/crusher/stutter UI state from @State into a per-track dict on PatternView; master-bus state stays as @State
- [x] SAT (was XFORM) master effect -- wire up CORE preset table so Neve/API/Vintage/Custom are audibly distinct, surface CORE as a discrete menu, rename button to SAT and SAT knob to AMOUNT, pre-scale flux 150x so AMOUNT bites at real audio levels, HP now a multiplier on preset base (works on all presets), widen RESO bandpass 3000->6000 and raise injection 3x, bump HARM coefficient 0.5->1.5 for audible reach
- [x] Export with FX -- BYPASS FX toggle now actually works. Mix mode + bypass OFF runs the full live FX chain (per-track FX, per-track delay/reverb, master FX, master bus chain). Mix + bypass ON stays dry. Stems always dry. New AudioExporter.renderWithFX + SequencerEngine.offlineRenderWithFX pause audio and reset processor state so live playback is clean after export.

## Done (v0.5.0)

- [x] vDSP/Accelerate throughout -- all 14 synth engines, DSP utilities, saturation, FX chain
- [x] Block-based audio pipeline -- 4-pass architecture (step scan, voice render, per-track FX, master bus)
- [x] VDSPBiquad -- C-level vDSP_biquad with explicit delay arrays for crackle-free sweeps
- [x] Block-based FX processor -- filter, bit crusher, stutter operate on buffers
- [x] Inout DSP variants -- zero-allocation expDecayEnvelope, pinkNoise, whiteNoise, BiquadFilter, ramp
- [x] SampleRef -- reference-counted sample wrapper, zero-copy voice activation
- [x] Pre-allocated scratch buffers for zero-alloc rendering
- [x] Async renderAll() on startup -- don't block main thread
- [x] Pre-convert groove offsets to sample counts during pattern swap
- [x] Extract magic numbers in DSP/engine code to named constants
- [x] Fix: waveguide impulse exciter energy injection (RMS 0.008 -> 0.044)
- [x] Fix: stochastic engine output level -- removed redundant compressor + 0.7 scaling
- [x] Fix: scanned engine physics timestep (was tied to audio sample rate, simulation frozen)
- [x] Fix: scanned nonlinear spring coefficient (0.5 -> 4.0, audible through decay)
- [x] Fix: sequencer playhead skipping off-beats (throttle was double-filtering)

## Done (v0.4.0)

- [x] Export -- WAV/AIFF/MIDI with track selection, stems, bypass FX
- [x] DJ/drum FX -- real-time filter sweep, bit crusher, stutter (per-track + master)
- [x] FX panel in editor -- replaces REV/DLY placeholder tabs
- [x] Audio callback refactored for per-track stereo accumulators + FX chain

## Done (v0.3.0)

- [x] Synth engine selector -- switch engine per track, dynamic knobs
- [x] Track rename -- editable display names per lane
- [x] Clap engine rework -- four-stage signal chain (smack/body/tone/air)
- [x] Snare fixes -- wire_tone, body_mode, head_ring, wire_ring controls
- [x] Kick fix -- pre-saturation asymmetric waveshaping, drive goes to 11
- [x] KarplusStrong -- biquad lowpass in delay loop
- [x] Decay/pitch knobs -- exponential curves for fine control
- [x] Discrete param menus -- labeled dropdowns for algo/waveform selectors
- [x] LEVEL knob in sound editor
- [x] Manual mode ROTATE + step preservation fix
- [x] SoundEditor stage grouping with signal flow ordering
- [x] 7 new synth engines:
  - [x] Modal -- struck object resonance
  - [x] FM 2-operator -- 4 algorithms, TX81Z waveforms
  - [x] Waveguide -- bidirectional delay, scattering junctions, tape degradation
  - [x] VOSIM -- vocal formant pulse synthesis
  - [x] Pulsar -- periodic burst synthesis (Curtis Roads)
  - [x] Stochastic -- Xenakis probability distributions, 6 interpolation modes
  - [x] Phase Distortion -- CZ-style, 10 waveforms, dual lines, ring mod
  - [x] Scanned -- mass-spring network, 8 initial shapes
  - [x] Quindar -- Apollo comm tones (CAPCOM easter egg)
- [x] Phase source editing in grid and editor
- [x] Mixer display names
- [x] Editor panel VStack layout (no overlay)
- [x] App foreground activation, SIGQUIT fix
- [x] Sample cache: fade-out, halved render buffer, stale render skipping
- [x] Bass pitch support for tonal engines (note_hz)

## Done (v0.2.0)

- [x] 8 rhythm generators -- Euclidean, Aksak, Polyrhythm, Phase, Golomb, Drunk, Fibonacci, Cellular
- [x] Per-voice panning -- multi-stem generators pan stems left/right
- [x] Editor panel redesign -- algorithm picker, per-algorithm controls, step sub-rows
- [x] Pattern rotation offset -- ROTATE knob on all algorithm views
- [x] Preset save/load -- .groovy JSON files via SAVE/OPEN buttons
- [x] Accessibility -- VoiceOver labels, adjustable actions, Reduce Motion
- [x] Sample cache stale render skipping -- eliminates knob lag
- [x] Transport controls work while editor is open

## Done (v0.1.0)

- [x] Native Swift synth engines -- PythonKit removed entirely
  - [x] SynthEngine protocol (render, parameter list, defaults)
  - [x] DSP primitives (biquad filters, envelopes, noise, saturation, Karplus-Strong)
  - [x] 5 engines: PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient, KarplusStrong
  - [x] Default engine assignments per track
  - [x] SampleCache renders via Swift directly
  - [x] Zero Python dependency
- [x] Native sequencer engine -- AVAudioSourceNode callback, zero-lag step response
- [x] RhythmGenerator protocol -- pluggable per-track algorithms
- [x] Double-buffered pattern state -- lock-free audio thread
- [x] Pre-rendered sample cache
- [x] Step position animation -- currentStep driven by audio callback
- [x] Choke groups -- hihat chokes openhat
- [x] Thread-safe pattern swap, sample cache, and needsSwap flag
- [x] Knob drag sensitivity fix -- captures start value, consistent feel
- [x] Master volume control
- [x] BPM control -- drag up/down or click to type
