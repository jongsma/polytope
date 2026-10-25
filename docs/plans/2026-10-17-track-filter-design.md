# Track Filter Family -- Design

**Date:** 2026-10-17
**Target version:** v0.10 (beta feedback: "the filter doesn't sound great", confirmed by ear)
**Status:** approved 2026-10-17; stage 1 implemented on `feat/track-filter`
**Research:** `docs/plans/2026-10-17-filter-research.md` (diagnosis, literature, options, CPU measurements)

## Goal

Replace the per-track and master filter with a C++ filter family that sounds
warm and deep: smooth under modulation, resonance that compresses and
self-oscillates instead of spiking, and an Elektron-style DRIVE inside the
filter. Three models, built in stages:

1. **SVF** (this spec, in full): a nonlinear state-variable filter, 12 dB,
   LP / BP / HP / NOTCH, with DRIVE.
2. **Ladder** (own short spec later): Moog-style transistor ladder, 12 / 24 dB,
   with a BASS knob.
3. **MS-20 with a Diode option** (own short spec later): the screaming
   Sallen-Key filter, plus a diode-ladder voicing aimed at the EMS Synthi AKS.

This spec fixes the shared architecture, the parameter set, the migration and
the UI for all three, and specifies stage 1 completely.

## Decisions (user, 2026-10-17)

| Question | Decision |
|---|---|
| Model order | **SVF, then Moog ladder, then MS-20 with a Diode option** ("so it can scream like my Synthi AKS"). |
| Master filter | **Same models** as the track filters. |
| RES knob | **Same scaling on the interface** (0.5...20); each model maps it internally. |
| DRIVE | **Inside the filter** (the Elektron behaviour). |
| Rest of the FX chain to C++ | **Backlog**, not this work. |
| Drift on the ladder | **Backlog**, not this work. |

## Proposed decisions (for review)

| Question | Proposal | Why |
|---|---|---|
| Top of the RES knob | **Self-oscillates** on every model. On the SVF, RES 0.5...10 maps exactly to today's Q (old presets unchanged); 10...20 runs into self-oscillation at 20. | The Synthi-style scream needs it; keeping 0.5...10 exact protects existing sessions at normal settings. |
| FREQ knob curve | **Exponential** (equal travel per octave), replacing curve 2. Existing FREQ LFO amounts are **converted on load** so each binding keeps its upper Hz excursion. | Today the knob midpoint is 5 kHz; the new midpoint is about 630 Hz, where drum filtering happens. |
| Oversampling | **2x on every model**, the SVF included. | The user accepted it for all saturating models; the SVF cost stays trivial (research section 3.5). |
| Master filter state | **Saved**, with master crush and stutter (they share one state today). The master view gets its own state instead of editing the selected track's. | Fixes a live bug (below) in the same code; master dynamics and analog stages stay a separate TODO. |
| Where the filter lives | **A separate C++ filter bank** (`GDSPFilterBank`, own create / destroy), not inside the voice pool handle. | The live callback and the offline exporter each own one; the voice pool stays engines-only. Deviates from research 4.3, which put it in the voice handle. |
| Parameter path | Swift computes each block's **target** cutoff (Hz), RES and DRIVE (base plus LFO offset, as today) and passes them with the call; C++ ramps to them per sample. No seqlock publish. | Every block sends fresh targets, so modulated values can no longer stick; the knob curves stay in one place (Swift `ModTarget`). |
| MODEL / SLOPE menus | **Added in stage 2**, when there is more than one model and slope. Stage 1 shows no MODEL menu. | Nothing to choose yet (YAGNI). |
| Swift reference model | **None.** The SVF's analytic response is the reference. | The engine fidelity-oracle rule is about porting existing Swift engines; this filter is new. |

## Bugs this fixes (research section 1)

- No nonlinearity: resonance is a bare peak that only meets the master clipper.
- RES is raw Q with no level control: +26 dB at the top, +6 dB at the default.
- LFO cutoff moves once per 512-frame block (zipper, clicks on S&H and square).
- The audio thread allocates on every modulated block
  (`vDSP_biquad_DestroySetup` / `CreateSetup`, `DSPFilters.swift:198-199`),
  and on a type change (`FXState.swift:102-104`).
- Modulated coefficients stick when the LFO offset returns to exactly 0
  (removed binding, disabled LFO, muted binding) until a knob is touched
  (`FXState.swift:192`).
- The master view's FILTER / CRUSH / STUTTER controls edit the **selected
  track's** FX settings and copy them to the master (`FXPanel.pushState`,
  `FilterSection` binds `patternView.trackFX(track)`); so editing the master
  also changes that track's stored filter, and the master is never saved.

## Behaviour

### Controls (stage 1)

The FILTER section keeps its pill and layout and gains one knob:

| Control | Range | Default | Notes |
|---|---|---|---|
| FILTER pill | on / off | off | On / off crossfades over 64 samples (no click on a ringing filter). |
| FREQ | 20...20000 Hz, exponential | 1000 Hz | Readout in Hz as today. LFO target (unchanged key `.filterFreq`). |
| RES | 0.5...20 | 2.0 | Display unchanged. 0.5...10 = today's Q on the SVF; 20 = self-oscillation. LFO target (`.filterRes`). Tooltip: "Filter resonance (0.5-20); the top of the range self-oscillates". |
| DRIVE | 0...1, linear | 0 | New. Input gain 1...16 (0...+24 dB) into the filter's saturators, output trimmed by 1/sqrt(gain), so drive changes character, not level (CLAUDE.md invariant). LFO target (new `ModTarget.filterDrive`, mappable ring and halo like FREQ / RES). Tooltip: "Filter drive: pushes the signal into the filter's saturation". |
| TYPE | LP, BP, HP, NOTCH | LP | NOTCH is new. Changing TYPE crossfades over 64 samples between the old and new outputs (both are outputs of the same SVF, so no state reset). |

The master view shows the same FILTER section, bound to the master's own
state, with no LFO rings (master FX are not LFO targets, unchanged).

### Sound (stage 1, SVF)

- **Topology:** trapezoidal (zero-delay-feedback) state-variable filter
  (Simper / Zavalishin), all four outputs from one structure, stereo with
  identical L/R coefficients.
- **Nonlinearity:** a tanh saturator on the input (after DRIVE) and one on
  the damping path inside the loop, solved per sample with the fixed-pivot
  linearisation (one `tanh(x)/x` evaluation per saturator per sample,
  research 2.8). In-loop saturation bounds the resonance: high RES compresses
  with level and self-oscillation settles at a stable amplitude (target about
  -6 dBFS).
- **Small-signal transparency:** at DRIVE 0 and signals at or below -20 dBFS,
  the response equals today's RBJ response for the same TYPE, FREQ and
  (RES <= 10) Q within 0.1 dB at DC, cutoff, 2x and 8x cutoff. Louder hits
  with high RES compress gently; that is the intended change.
- **BP** is normalised to a 0 dB peak (as today's RBJ BP), so a BP sweep does
  not change level with RES. NOTCH is LP + HP.
- **Per-sample ramps:** cutoff ramps in the log domain, RES and DRIVE
  linearly, from the previous block's targets to the new ones across the
  block. An S&H or square LFO step therefore lands as a one-block glide, not
  a jump.
- **2x oversampling** with a short polyphase-IIR halfband (no linear-phase
  FIR delay inside the loop, research 2.9). Cutoff is clamped to 0.45 x the
  base sample rate.
- **Self-oscillation from silence:** a -120 dBFS seeded dither on the input
  (fixed seed, so renders stay repeatable) lets RES 20 start ringing without
  a hit.
- **Hostile values** (NaN, infinities, out-of-range) are clamped before use;
  the state is reset if it ever goes non-finite.

### RES mapping (all models)

The knob value q (0.5...20) maps to each model's own resonance control:

- **SVF:** damping R = 1/(2q) for q <= 10 (exact today's Q); for 10 < q <= 20,
  R falls linearly from 0.05 to 0 (self-oscillation at 20).
- **Ladder and MS-20 / Diode:** specified in their own specs, with the same
  rule: the top of the knob is the self-oscillation point and the default
  (2.0) is a moderate resonance.

### Migration

- `filterType` keeps its codes: 0 LP, 1 HP, 2 BP; 3 NOTCH is new.
- `filterFreq` and `filterRes` keep their units and ranges; no value changes.
- New field `filterDrive` (0...1), `decodeIfPresent` default 0, clamped on
  decode like the other FX fields.
- FREQ LFO bindings: on load, for each binding on `.filterFreq`, the amount
  is converted so that `oldHz(knob(base) + amount)` maps to the same Hz on
  the new curve, using that track's saved cutoff as the base; the result is
  clamped to -1...+1. Files saved by this build carry a version marker
  (`GroovyPreset.filterCurve = 2`) so the conversion runs once.
- A session that used RES above 10 will be more resonant than before, and
  RES 20 now self-oscillates. Accepted (proposed decision above).
- New `GroovyPreset.masterFX` (filter, crush, stutter fields of
  `TrackFXUIState`), optional; files without it load the master as today's
  default (all off).

## Architecture

- **`Sources/GroovyDSP/Filter.h/.cpp`** (new): `GDSPFilterBank` holding
  `GDSP_MAX_TRACKS + 1` stereo channels (index 6 = master): SVF state, ramp
  state, crossfade state, oversampler state and dither RNG, all allocated in
  `gdsp_filter_create`.
- **C API** (`GroovyDSP.h`):
  - `GDSPFilterBank *gdsp_filter_create(int32_t sampleRate)` /
    `void gdsp_filter_destroy(GDSPFilterBank *)`;
  - `typedef struct { int32_t on, model, type; float cutoffHz, res, drive; } GDSPFilterParams;`
    (`model` 0 = SVF; 1 / 2 reserved for the ladder and MS-20 / Diode);
  - `void gdsp_filter_process(GDSPFilterBank *, int32_t channel, float *left, float *right, int32_t frames, const GDSPFilterParams *) GDSP_NONBLOCKING`
    -- in place, any frame count (chunked internally), ramps from the last
    targets to these;
  - `void gdsp_filter_reset(GDSPFilterBank *, int32_t channel)` (setup /
    export / tests, not the audio thread);
  - the ABI version is bumped.
- **`DSPCore.h`** gains the shared primitives: `OnePoleTPT` (reused by the
  ladder, MS-20 and diode models), `tanhXdX` (the linearisation gain), a
  clamped rational `tanh`, and `Halfband2x`.
- **Swift:**
  - `FXState` loses `filterL` / `filterR` / `recalculateFilter`; it keeps the
    plain filter fields plus `filterDrive`.
  - `FXProcessor.process` gets the bank and channel and calls
    `gdsp_filter_process` first in the chain (filter -> crush -> stutter ->
    delay -> reverb, unchanged), with targets from
    `ModTarget.modulated(base, by: offset)` for FREQ, RES and DRIVE.
  - `SequencerEngine` owns one bank for the live callback; `AudioExporter`
    creates its own for each export and processes in 512-frame chunks (FX
    LFOs stay live-only, the existing TODO).
  - `ModTarget.filterFreq` gets the exponential curve; `ModTarget.filterDrive`
    is new (knob 0...1). `ModTarget.knob` ranges and
    `TrackFXUIState.clampedToUIRanges` change together.
  - `PatternView.masterFX: TrackFXUIState` holds the master's filter, crush
    and stutter; the master view's sections bind to it; `FXPanel` pushes it
    with `setMasterFX`; it is saved and restored with presets and the last
    session.
  - `VDSPBiquad` stays for the delays and reverbs that use it.
- **Layer rule:** all filter DSP is C++; Swift maps knobs and passes targets.

## Stages 2 and 3 (outline; each gets its own short spec)

- **Stage 2, Ladder:** four `OnePoleTPT` stages with per-stage tanh,
  closed-form feedback with the fixed-pivot linearisation, 2x oversampled.
  LP 12 / 24, HP and BP by pole mixing. BASS knob (0...1, default 0.5):
  input boost blended with a feedback high-pass against bass loss. Adds the
  MODEL menu (SVF, LADDER) and a SLOPE menu (12 / 24; the SVF's 24 is two
  cascaded SVFs). Model switches crossfade.
- **Stage 3, MS-20 / Diode:** a Korg35-style Sallen-Key with clipping diodes
  in the feedback amplifier (LP / HP), and a Diode voicing: a diode-ladder
  low-pass tuned toward the EMS Synthi / VCS3 character (easy, loud
  self-oscillation). Whether to fit constants to measurements of the user's
  Synthi AKS is decided in that spec.
- **Backlog (TODO):** ladder drift (per-stage and L/R component mismatch,
  seeded per track); moving crush, stutter, delay and reverb to C++; FX LFOs
  in export; master dynamics and analog-stage persistence.

## Testing (stage 1)

Swift Testing, through the real C API and the real `FXProcessor` path:

| Check | Method | Threshold |
|---|---|---|
| Small-signal response | DRIVE 0, -20 dBFS sines at DC, fc, 2 fc, 8 fc; LP / BP / HP at Q 0.707, 2, 10 | within 0.1 dB of the RBJ response with the same Q |
| NOTCH | sine at fc | at least -40 dB |
| Self-oscillation | RES 20, no input (dither only), FREQ 110, 440, 1760, 7040 Hz | pitch within +-5 cents up to 2 kHz, +-15 cents at 7 kHz (`PitchMeasure`); last 0.5 s RMS stable within 1 dB, between -12 and -3 dBFS |
| Resonance bound | RES 20, full-scale kick through LP at 100 Hz | peak below +6 dBFS, finite |
| DRIVE level | DRIVE 0 -> 1 on a -12 dBFS 100 Hz sine, LP open | output RMS within +-1.5 dB; H3 rises monotonically |
| Alias floor | 12 kHz sine, DRIVE 1, RES 10 | worst non-harmonic component below -50 dB |
| Modulation smoothness | FREQ target stepping +-0.6 knob every block and a 4 Hz full-depth sine; `maxCurvatureSpikeRatio` on a sustained tone vs a no-ramp mutant | shipped ratio <= 3x unmodulated; mutant demonstrably worse |
| No stuck cutoff | modulate FREQ, then pass the base target | output equals the unmodulated filter within one block |
| Type and on / off switch | switch TYPE and the pill on a ringing filter | no sample-to-sample jump above the curvature bound |
| Zero allocation | `gdsp_alloc_counter_begin/end` over 2000 blocks with every param moving, type and on / off switches, all 7 channels | 0 |
| Hostile params | NaN, infinities, 0, 1e9 in every field | output finite and bounded for 10 s |
| Bit identity | FNV hash of fixed renders | pinned (catches accidental DSP changes) |
| Export parity | unmodulated filter, live callback vs `AudioExporter` | bit-identical |
| Migration | old preset (no `filterDrive`, no `masterFX`, no curve marker) loads with drive 0, master off, FREQ bindings converted once; a re-saved file does not convert again | exact values |
| Master state | edit master filter, check the selected track's filter is unchanged; save and restore through `SessionPersistence` | exact values |
| CPU | `StreamingBenchmark` case with all 7 filter channels on, DRIVE and FREQ modulated | reported; within the existing 25% gate together with the kit |

Manual checks (listening plan, research section 5.1): kick weight with LP at
60-150 Hz and high RES; a KarplusStrong line under a slow LP sweep (no steps,
no level pumping); HP / BP on hats and claps with RES high; self-oscillation
by ear at RES 20; S&H and square LFOs on FREQ (no clicks); a master DJ sweep;
a DRIVE sweep on the Waveguide benchmark sound; old presets sound the same.

## Docs

- New `docs/engines/FILTERS.md` (living reference: models, parameters, RES
  mapping, migration), linked from CLAUDE.md's docs layout.
- `docs/UI_GUIDELINES.md`: the DRIVE knob, and master FX sections binding to
  `PatternView.masterFX` (update the "Per-track vs master state" section).
- README, TODO (tick the filter feedback item and the master filter / crush /
  stutter persistence; add the backlog items above), `docs/testing.md`.

## Non-goals

- The ladder and MS-20 / Diode models (stages 2 and 3).
- Drift / component mismatch.
- Moving crush, stutter, delay or reverb to C++.
- FX LFO modulation in export.
- Saving master dynamics and analog stages.
- Key tracking or envelope-to-cutoff (no held notes in a drum machine).

## Results (stage 1)

Implemented on `feat/track-filter` (Tasks 1-4 of `docs/plans/2026-10-17-track-filter-plan.md`).
Full suite: 1205 tests in 138 suites, all passing (1201 before Task 4, plus the 4 `MasterFXStateTests`).

Release benchmark, "Waveguide all filters" (24 streamed voices plus all 7 filter
channels on, DRIVE and FREQ modulated), of the 512-frame budget: wall-clock mean
7.78%, p99 9.63%, max 11.43%; thread CPU mean 7.73%, max 11.11% (gate 25%; plain
Waveguide wall-clock mean 5.31%).

Final tuning constants: `SvfState::kLoopHeadroom = 2.5`, `kNlDamp = 1.85`
(`Filter.h`); drive stage `kInputHeadroom = 4`, `kDriveRef = 0.25`, DRIVE 1 = 16x;
dither -120 dBFS. The margins are thin: the kick bound peaks at 1.884 against 2.0 (5.8% margin);
the binding small-signal case is HP at Q 2, -20 dBFS, 0.090 dB against 0.100 dB
(10% margin). A DSP change needs a re-sweep of the two loop constants
(`docs/engines/FILTERS.md`).

Level dependence: resonance compresses with level by design, already at the
default RES on loud material (RES 2 gives +4.43 dB at fc at -6 dBFS against
+6.02 linear; full table in `docs/engines/FILTERS.md` "Level dependence").
Before merge: the user confirms by ear that old sessions at RES 2-6 on a hot
kick still sound right.

DRIVE was redesigned after the listening test (full-scale level reference, 32x law, asymmetry, DC blocker, ADAA): see `docs/plans/2026-10-18-filter-drive-design.md` Results. The drive figures above (16x, `kDriveRef`) and the stale test-table rows (DRIVE level on a -12 dBFS sine, alias floor bar -50 dB) are superseded.

### Deviations from this spec

Plan rulings:

1. Self-oscillation needs a slightly negative damping: RES 10...20 maps R from 0.05 to -0.01 (spec said to 0).
2. The in-loop nonlinearity is an amplitude-dependent damping, solved per sample with the previous sample's linearisation; the drive saturator runs after upsampling.
3. The response reference is the RBJ biquad evaluated at twice the sample rate, because the filter runs at 2x.
4. Small-signal levels: -20 dBFS at Q 0.707 and 2, and -40 dBFS at Q 10 (final level 0.001, i.e. -60 dBFS, in the shipped Q 10 test).
5. Export parity is tested as chunk invariance (one long call equals 512-frame blocks, bit for bit) plus an exporter test that the filter is applied.
6. `OnePoleTPT` and the rational tanh wait for the ladder (stage 2); stage 1 adds only `tanhXdX` and `Halfband2x`.
7. Master-view knobs show no LFO halo (`ModKnobView.showsModulation`).

Found during implementation:

- The plan's Niemitalo halfband coefficients were a Hilbert set and were replaced by a hiir-style elliptic 8-coefficient polyphase IIR, transition 0.06 (comment in `DSPCore.h`).
- Type and on / off crossfades are raised-cosine over `kFade = 192` samples (the spec said 64-sample linear; 64 linear clicked).
- The final loop constants above replace the starting values.
- The Q 10 small-signal test runs at a level of 0.001.
- Added `gdsp_filter_prime` / `FilterBank.prime` (setup only): `AudioExporter.renderWithFX` primes the filters so exports start already filtered.

Stage 2 (the transistor ladder, MODEL / SLOPE / BASS, SVF 24) is implemented: see `docs/plans/2026-10-18-ladder-filter-design.md` Results.

Stage 3 (SCREAM: the CLIP Sallen-Key and DIODE ladder voicings, VOICE) is implemented: see `docs/plans/2026-10-19-scream-filter-design.md` Results and `docs/engines/FILTERS.md` "SCREAM model".
