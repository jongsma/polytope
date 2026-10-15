# Tune knob and KarplusStrong pitch section -- design

Date: 2026-10-14
Status: implemented (branch feat/tune-and-karplus)
Source: the user's B3 and B4 ear checks, 2026-10-14.
- Modal's Body Frequency and FM's pitch knob "don't work".
- On KarplusStrong, Bend and Feedback are inaudible and the Sub is hard to hear.

Builds on:
- `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` (B3 and B4 rulings, pitch slots);
- `docs/plans/2026-10-12-realtime-voices-b1-design.md` (Waveguide, fractional delay, pitch slot).

## Problem

**1. The pitch knob of every tonal engine is dead.**
- A tonal track always sends a note: the step's note from the note editor, or a fallback note.
- The engines read `params["note_hz"] ?? params[<pitch knob>]`, so the knob is always overridden. This was already true on `main` before the C++ ports. The C++ voice pool keeps the rule: the step's note replaces the engine's `pitchSlot`.
- It affects eight engines:
  - five that stream through the C++ core: Waveguide (`wg_pitch`), Modal (`body_freq`), FM2Op and FM4Op (`fm_pitch`), PhaseDist (`pd_pitch`);
  - three that still render in Swift: Vosim (`vo_pitch`), Pulsar (`pu_pitch`), Scanned (`sc_pitch`).
- A side effect: an LFO on the pitch knob pushes the note through the knob's range. Notes below its floor (C1 and D1 under a 40 Hz floor) jump up once the LFO moves (B3 ruling 11, B4 ruling 10).

**2. KarplusStrong's pitch section barely works.**
- **Bend:** `pitch_bend` (1 to 4) is added in semitones to a fixed swoop. Each hit starts at `note + note * 2^(bend/12)`, about 13 semitones up, and falls back to the note over `bend_time`. The knob only moves that start by about 1.6 semitones. The swoop reaches only the harmonics and sub layers, never the string.
- **Feedback:**
  - Notes below 80 Hz (the default 65 Hz bass included) use an additive bass voice, not the string loop. There, `ks_feedback` is a gain factor that `normalize` cancels.
  - `ks_brightness` and `ks_loop_drive` are ignored on that voice too.
  - Above 80 Hz, `body_decay` fades the hit anyway and masks most of Feedback's effect.
- **Sub:** the sub is a sine an octave below the note, about 33 Hz on the default C2 bass. That is below what most studio monitors reproduce well.

## Goal

Every tonal engine gets a pitch control that always works, and every KarplusStrong knob is audible on every note.

Success:
- Turning Tune on any of the eight engines shifts the pitch of every hit, at any note. Tune 0 sounds as today.
- An LFO on Tune moves the pitch around the step's note, at any note, C1 included.
- KarplusStrong Bend audibly drops the whole sound, string included, on every note.
- Ring, Brightness and Loop Drive change the sound on low notes as well as high ones.
- Sub Octave can put the sub at the note.
- Old presets, sessions and LFO bindings load and sound as before, apart from KarplusStrong's Bend now moving the string.

## Decisions (agreed with the user, 2026-10-14)

1. **Tune replaces the pitch knob** on all eight tonal engines that have one (option A of the pitch-knob question).
2. **Tune range:** -12 to +12 semitones, continuous, 0 in the middle. Larger moves are the pitch sequencer's job.
3. **Bend drops the whole sound:** string, harmonics and sub, from 0 to +24 semitones above the note.
4. **Feedback becomes Ring:** how long the string rings, on both the string loop and the additive bass voice.
5. **Sub Octave:** a menu with -1 octave (default) or at the note.
6. **Brightness and Loop Drive work on the additive bass voice too.** This was found during design; the user chose to include it.

## Design

### Part 1: Tune on the eight tonal engines

**Parameters.** Each pitch knob is replaced by a new key, so a stored Hz value can never be read as semitones:

| Engine | Old key (range) | New key |
|---|---|---|
| Waveguide | `wg_pitch` (20...4000 Hz) | `wg_tune` |
| Modal | `body_freq` (40...2000 Hz) | `body_tune` |
| FM2Op, FM4Op | `fm_pitch` (40...2000 Hz) | `fm_tune` |
| PhaseDist | `pd_pitch` (20...4000 Hz) | `pd_tune` |
| Vosim | `vo_pitch` (20...1000 Hz) | `vo_tune` |
| Pulsar | `pu_pitch` (20...2000 Hz) | `pu_tune` |
| Scanned | `sc_pitch` (20...2000 Hz) | `sc_tune` |

- Every new key has range -12...12, default 0, and a linear knob curve. Double-click resets to 0, which is the existing value-midpoint reset.
- The knob label is TUNE; help text: "Tune in semitones around the step's note".
- **Pitch:** each hit plays `noteHz * 2^(tune / 12)`, where `noteHz` is the step's note (or the fallback note) as today.
- **Swift references and the Swift-only engines** compute the pitch that way, in `Float`.
- **The C++ core:**
  - The pitch slot becomes an ordinary continuous slot holding Tune, so LFO offsets apply to it like any other knob.
  - Each voice keeps the note's frequency from the trigger, and computes its live pitch per sample (or per coefficient update, as each engine does today) from the note and the smoothed Tune.
  - `VoicePool::renderVoice` no longer overrides the pitch slot with `v.notePitch`, and `modulated()` no longer clamps the note into the old knob range. That removes the C1/D1 jump.
  - `EngineInfo.pitchSlot` becomes `tuneSlot`, which records which slot is Tune for the trigger path and tests.
  - Waveguide's fractional-length latch (B1) is set when Tune or Detune is modulated, as it is today for pitch or detune.
- **Waveguide** keeps its Detune knob (`wg_detune`) beside Tune.
- **Calibration:** per-note gain calibration already reruns on publish whenever a knob changes, so it calibrates the tuned pitches. Under an LFO the voice's gain stays at its calibrated value, as for every other knob (normalise before saturation).
- **Arithmetic:** C++ and Swift compute `noteHz * powf(2, tune / 12)` with the same expression order; `-ffp-contract=off` as always. The fidelity bound stays -60 dB RMS and 0.1 dB peak. FM's bit-exact operator loop (B4 ruling 2) holds at constant Tune, because the phase increment is computed from the same float pitch on both sides.

### Part 2: KarplusStrong

**Bend (`ks_bend`, replacing `pitch_bend`)**
- Range 0...24 semitones, default 13 (the old default's starting interval, rounded). `bend_time` keeps its range (0.01...0.1 s) and default (0.038 s).
- Pitch at time t after the trigger: `note * 2^((bend / 12) * exp(-t / bend_time))`. It falls evenly in semitones from `note * 2^(bend/12)` to the note.
- The string, the harmonics and the sub all follow this pitch:
  - **String loop** (note >= 80 Hz): the loop length follows `sr / pitch(t)` through a fractional-delay read (linear interpolation, as Waveguide's B1 fractional loop), so the drop is smooth.
  - **Additive bass voice** (note < 80 Hz): its partials are phase accumulators driven by `pitch(t)`.
  - Harmonics and sub use the same `pitch(t)`, as today's `freq[i]` does.
- **Default sound change:** the default bass keeps the same gesture (about 13 semitones over 38 ms), but the string now drops with it. This is the behaviour the user expected; it is recorded here as a deliberate change.

**Ring (`ks_ring`, replacing `ks_feedback`)**
- The time for the string to decay by 60 dB: range 0.05...8 s, default 4.0 s. The old default Feedback (0.985) converts to about 4.1 s at A2 (Part 3), so the default stays close to today's sound; `body_decay` (0.30 s default) still shapes the hit.
- **String loop:** the loop gain per pass is `g = 10^(-3 / (ring * pitch))`, recomputed when ring or pitch changes, then multiplied into the existing loop (before the in-loop drive). The loop's brightness filter loses a little more energy, so the real ring is a little shorter at low Brightness, as on a string.
- **Additive bass voice:** partial k (1...4) decays with `exp(-t * 6.91 / (ring / sqrt(k)))`, so higher partials fade faster.
- `body_decay` stays as the overall fade on top.

**Sub Octave (`sub_octave`, new menu param)**
- Two values: 0 = -1 octave (default), 1 = at the note.
- The sub sine runs at `pitch(t) * 0.5` or `pitch(t)`.
- It is KarplusStrong's first discrete param, so the registry's `discreteKeys` for KarplusStrong becomes `["sub_octave"]`. It fits in `GDSP_DISC_SLOTS` (8).

**Brightness and Loop Drive on the additive bass voice**
- **Brightness** (0.3...1) tilts the partial balance. Partial k's level is multiplied by `brightness^(k - 1)`, renormalised so the fundamental's share of the voice's peak stays comparable. 1.0 keeps today's balance (1, 0.35, 0.18, 0.08); lower values darken it.
- **Loop Drive** (0...1) saturates the additive sum with the same asymmetric tanh the string loop uses (bias `0.25 * drive`, gain `1 + 4 * drive`, minus `tanh(bias)`), before the body envelope.
- At drive 0 and brightness 1 the additive voice sounds as today apart from Ring.

### Part 3: Loading old presets, sessions and bindings

One pure conversion step runs on every synth-parameter dictionary loaded from a `.groovy` preset, a sound preset (`SoundPreset`) or the last session (`SessionPersistence`), before it reaches `PatternView` or an engine:
- **The eight tonal engines:** remove the old pitch key; set the Tune key to 0 if absent.
- **KarplusStrong:**
  - **Bend:** if `pitch_bend` is present and `ks_bend` absent, set `ks_bend = clamp(12 * log2(1 + 2^(pitch_bend / 12)), 0, 24)`, the semitone interval of the old swoop's start (1.8 becomes about 12.9). Then remove `pitch_bend`.
  - **Ring:** if `ks_feedback` is present and `ks_ring` absent, convert it at a reference of A2 (110 Hz): `ks_ring = clamp(-3 / (110 * log10(g)), 0.05, 8)` for `g < 1`, and 8 for `g >= 1`. Then remove `ks_feedback`.
  - **Sub Octave:** set `sub_octave = 0` if absent.
- **LFO bindings:** a binding whose `param` is an old key is renamed: pitch keys to their Tune key, `ks_feedback` to `ks_ring`, `pitch_bend` to `ks_bend`. The amount is unchanged and now acts on the new knob's range. Bindings resolve their slots afterwards, as today.
- The conversion is pure and idempotent, so loading a converted dictionary again changes nothing. Files are not rewritten on load; the next save writes the new keys.
- Old files from before this change sound as before for Tune (always 0, and the old pitch was never heard). KarplusStrong sounds close to before, with the string now bending, as decided.

### Randomisers

The sound randomisers range every knob through `ParamCurve`. Tune is linear, -12...12. To keep randomised drum pitches musical, a randomised Tune stays within -7...+7 semitones (a planning default; adjust by ear). Ring, Bend and Sub Octave randomise like the knobs they replace. The plan names the randomiser files.

## Testing

**C++ against Swift (five engines).**
- Existing fidelity tests keep the -60 dB RMS and 0.1 dB peak bound.
- They add Tune -12, 0 and +12 at the spec notes, plus an LFO-on-Tune sweep at the smoothing rate.
- FM full-feedback tests stay bit-exact at constant Tune.

**Tune by measurement (all eight engines).** At a mid note, Tune +12 doubles and Tune -12 halves the measured fundamental, within 1%. Pulsar, Vosim and Scanned are measured in Swift.

**No more C1/D1 jump.** The known-gap tests are inverted: a C1 note with an LFO on Tune measures C1 times the LFO's ratio, not 40 Hz or more.

**KarplusStrong by measurement, on both voices** (a note above 80 Hz and one below):
- **Bend:** Bend 24 starts within 5% of two octaves above the note, and is within 1% of the note after 5 Bend Times. Bend 0 has no drop.
- **Ring:** the measured 60 dB decay of the string, with `body_decay` at its maximum so it does not mask the ring, grows with Ring and is within 25% of the set value at 1 s.
- **Sub Octave:** the sub's measured frequency is half the note at 0 and the note at 1.
- **Brightness and Loop Drive:** on the additive voice they change the output; at 1 and 0 the partial balance matches today's.

**Old presets.**
- Fixture dictionaries in the old format convert to the expected values, including the Bend and Ring formulas at the defaults and at both ends.
- Conversion is idempotent.
- Bindings are renamed.
- A whole old `.groovy` fixture loads, and its tonal tracks play at Tune 0.

**Real time.** The allocation tests and the release CPU benchmark run again. The fractional string loop must keep KarplusStrong inside the 25% gate.

## Out of scope

- B5 streaming of Vosim, Pulsar and Scanned. They get Tune in Swift only.
- Changing which notes the fallback note uses.
- A fine-detune knob on engines other than Waveguide.
- Two-sided (negative) Bend.

## Docs to update when implemented

- `docs/engines/SYNTH_ENGINES.md`: Tune on the eight engines; the KarplusStrong section.
- `TODO.md`: remove the C1/D1 gap items; mark this round done.
- `docs/testing.md`; `CLAUDE.md` (pitch slot becomes the Tune slot).
- The B2-B5 spec: a note that `pitchSlot` was replaced by `tuneSlot`.

## Results

Implemented 2026-10-14 on `feat/tune-and-karplus` (plan `docs/plans/2026-10-14-tune-and-karplus-plan.md`).

### Planning rulings R1-R10

- R1. KarplusStrong's `note_hz` knob becomes `ks_tune`, so nine tonal engines get Tune. `note_hz` stays the injected per-note key for `SampleCache` and the fidelity harness.
- R2. Voices keep reading Hz at the Tune slot index: the pool converts semitones to Hz (`gdsp::tunedHz`) before a voice renders, the offline paths do the same, and `trigger` / `prepare` read `in.noteHz`.
- R3. A no-note trigger (and `noteHz <= 0` or NaN offline) uses the fallback note C2 (65.41 Hz, index 7) for pitch and calibrated gain. This also fixed the latent C1-gain mismatch.
- R4. TimbreDrift skips the Tune keys.
- R5. The randomiser rolls Tune within -7...+7; mutate keeps its span, clamped.
- R6. The KarplusStrong string is always fractional; its length target is recomputed per sample.
- R7. The Ring loop gain `10^(-3 / (ring * p))` is computed per sample from the current pitch on both sides.
- R8. Brightness on the additive voice is not renormalised; partial k is multiplied by `brightness^(k-1)`.
- R9. Loading fills new keys at their defaults (`ParamMigration.migrate`), because `sanitisedParams` drops unknown keys but does not add missing ones.
- R10. The Tune knob reads signed semitones with one decimal ("+7.0 st", "0.0 st", "-12.0 st"); VoiceOver reads the same.

### Implementation rulings

- R11. Waveguide's line-length target follows the per-sample smoothed pitch and detune once a voice is fractional and Tune or Detune is modulated. With a per-block target a Tune LFO stepped the read speed up to 1.5x for about 234 samples every block (click metric 84.5); the ramp reads 23.7. Unmodulated renders stay bit-identical. The change is local to `Waveguide.cpp`.
- R12. Click bounds were re-derived for the Tune slots (FM2 6.45, FM4 13.19, Modal 8.41, PhaseDist 7.44, Waveguide pool slot 0 44.8), because the old rows swept the Hz knob range. Modal `hp_freq` lost its mutant proof (bound 17.45 kept, unproven): its old proof depended on the C1-gain bug R3 fixed. KarplusStrong now proves 10 of 13 slots (was 2); `ks_bend` (m/s 1.51), `sub_decay` and `body_decay` do not prove.
- R13. The KarplusStrong in-loop drive is slope-bounded: `(tanh(g x + b) - tanh(b)) / g` with `g = 1 + 4 ld` and `b = 0.25 ld`, on both C++ and Swift. It is zero at zero, has peak slope 1 and small-signal slope sech^2(b) at most 1, so the loop gain is set by Ring (times the loop filter) and any Loop Drive is stable. The previous form had small-signal gain `1 + 4 ld` (1.6 at the default 0.15), so the string self-sustained and Ring did nothing (tail RMS 0.161 to 0.319 for Ring 0.2 to 8). Cost: the default string no longer self-sustains. Tail RMS at the default drive now reads 0 / 0.0025 / 0.0333 / 0.0494 for Ring 0.2 / 1 / 4 / 8.
- R14. The default C2 bass sounds darker than before: Brightness 0.72 now tilts the additive partials (R8), and the additive voice lost its fixed 0.985 scale. Flagged for an ear check.
- R15. LFO binding keys are renamed engine-aware at preset/session restore (`ParamMigration.migrateBindings` in `SessionPersistence.applyLFOs`, after the track engines are restored and before `resolveSynthSlots`), only for the engine that owned the old key: `body_freq` becomes `body_tune` on Modal but stays `body_freq` on PitchSweepDrum and DualOscNoise, where it is a live slot. Decoding no longer renames.

### Fidelity (streamed vs the seeded Swift reference, bound -60 dB RMS and 0.1 dB peak)

| Engine | Worst RMS error | Cases |
|---|---|---|
| Waveguide (sine burst) | -71.7 dB | Tune -12 / 0 / +12, notes 0 / 10 / 20 |
| Modal | -129.7 dB | same |
| FM2Op | -147.7 dB | same; full-feedback tests bit-exact |
| FM4Op | -150.8 dB | same; full-feedback tests bit-exact |
| PhaseDist | -130.0 dB | same |
| KarplusStrong (Task 2) | -106.9 dB | Tune -12 / 0 / +12 |
| KarplusStrong (rework) | -108.6 dB | defaults, bend 0 / 24, ring min / max, dark driven low, sub at note, tune +12; notes 0 / 7 / 10 / 20 |

Vosim, Pulsar and Scanned are Swift only (B5 streaming is out of scope); their pitch is measured instead: at note 110 Hz, Tune 0 / +12 / -12 gives 110.25 / 220.50 / 55.06 Hz (Vosim, Pulsar) and 110.0 / 220.0 / 55.0 Hz (Scanned, stable config). Measured pitch of the streamed-engine references at Tune -12 / 0 / +12 is within 0.5 Hz of 55 / 110 / 220 for all but Waveguide (54.96 / 109.87 / 218.95). A Tune LFO of +6 st lands Modal and FM2Op at 92.5 Hz with no note and 46.25 Hz on C1.

KarplusStrong Bend 24 (bend_time 0.1 s): the 55 Hz voice starts at 201.9 Hz and reads 77.0, 57.5, 55.34 and 55.06 Hz at 100 / 300 / 500 / 700 ms; the 110 Hz string starts at 391 Hz and settles within 1% after five bend times. Sub Octave NOTE moves a 220 Hz note's sub from 109.8 to 220.1 Hz.

### Benchmark

`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, whole callback, 6 tracks of one engine, 24 voices, thread CPU as a percent of the 11.61 ms budget. "Before" is the commit preceding this round (242514a), same machine, same run protocol.

| Case | Mean | p99 | Max | Max before |
|---|---|---|---|---|
| Waveguide | 5.12% | 6.65% | 10.20% | 7.18% |
| PitchSweepDrum | 5.83% | 7.50% | 10.81% | 8.42% |
| DualOscNoise | 7.37% | 9.48% | 12.93% | 10.06% |
| MetallicPartials | 5.40% | 7.00% | 10.73% | 9.34% |
| MetallicPartials heavy | 10.16% | 13.06% | 16.33% | 17.24% |
| LayeredTransient | 6.10% | 8.24% | 11.29% | 11.33% |
| KarplusStrong | 10.31% | 12.42% | 16.50% | 12.54% (mean 7.70%) |
| Modal | 4.82% | 5.69% | 9.03% | 8.50% |
| Modal heavy | 7.40% | 9.55% | 12.48% | 13.02% |
| FM2Op | 5.63% | 7.43% | 10.76% | 10.01% |
| FM4Op | 12.14% | 15.42% | 18.72% | 20.18% |
| FM4Op heavy | 17.85% | 21.89% | 28.43% | 26.74% |
| PhaseDist | 10.04% | 12.95% | 16.43% | 16.89% |

KarplusStrong's mean rose from 7.7% to 10.3% (per-sample pitch, `pow` loop gain and the additive voice's four `sin` / `pow` / `exp` / `sqrt`), but its max stays at 16.5%, well under the 25% gate, so no block-constant values were hoisted. FM4Op heavy fails the gate (28.4% and 26.7% in two runs of this branch's code), but it fails it on the commit before this round too (26.74%, same mean 17.9%), so the round did not cause it; it is the known TODO item.
