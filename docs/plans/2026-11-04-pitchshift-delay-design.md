# PitchShift Delay Redesign in C++ -- Design

Status: **approved by the user** (2026-11-04; builder check done, its questions settled as Claude's calls below).

## Why

The PITCH delay (`PitchShiftDelay`, delay type 4) is out of tune. The 2026-06-12 delay audit measured up to about 109 cents of pitch error and about 68 % amplitude ripple at the default settings (SHIFT +7 semitones, GRAIN 60 ms). The cause is the grain anchor: each read head snaps back to `delaySamples` behind the write cursor at the end of every grain, so the output pitch is quantised to a comb of frequencies set by the delay time instead of following the SHIFT ratio. Only NaN recovery was fixed in the audit; the redesign was left in `TODO.md` (v0.9). `docs/engines/DELAY_EFFECTS.md` (PitchShift section) documents the limitation.

The user wants it redesigned now, and in C++: the layer rule in `CLAUDE.md` puts real-time DSP in GroovyDSP, and this is the first delay to move there (the v0.10 item "Move crush, stutter, delay and reverb to C++" can build on the same path later).

## Goals

1. **In tune.** Every echo is shifted by exactly SHIFT semitones (feedback echoes stack: +7 gives fifths, +12 octaves), independent of TIME and GRAIN.
2. **Smooth.** No audible amplitude ripple or grain flutter on sustained tones at the defaults; transients (drums are the main input) stay as clean as a grain shifter allows.
3. **Same controls, same meaning.** TIME (and sync / division), SHIFT, FDBK, GRAIN, FILTER, MIX keep their keys (`dl_time`, `dl_shift`, `dl_feedback`, `dl_grain`, `dl_filter`, `dl_mix`, `dl_sync`, `dl_div`), ranges and LFO targets, so sessions and presets load unchanged (their sound gets better, per the beta rule).
4. **SHIFT 0 is a plain delay.** At 0 semitones the effect is a clean feedback delay with the FILTER in the loop.
5. **Runs in C++.** The per-sample work lives in a GroovyDSP unit with a plain C API, wrapped on the Swift side by a small `DelayEffect` adapter (the way `FilterBank` wraps `Filter.cpp`). The Swift `PitchShiftDelay` is removed or kept only as a test reference (builder's call).

## Non-goals

- Moving the other delays, the reverbs, crush or stutter to C++ (the v0.10 item).
- New controls (formant, quality, stereo spread). The panel stays as it is.
- A different effect: it stays a pitch-shifting feedback delay, not a harmoniser with several voices.

## Anti-goals

- Nothing new allocates, locks or blocks on the audio thread (`GDSP_NONBLOCKING`, `AudioThreadSafetyTests` with a PitchShift case).
- Feedback must always die away: no gain above 1 inside the loop (CLAUDE.md gotcha), at every SHIFT, GRAIN and FILTER.
- No click when SHIFT, GRAIN or TIME move under an LFO or a knob drag.
- No CPU spike: the release bench with PITCH on all six tracks stays within budget.

## Decisions by the user

- Redesign the PitchShift delay now, in C++.

## Claude's calls (for the user to check)

- **Algorithm (builder's choice within this):** a continuous read pointer that moves at the pitch ratio relative to the write head, with two (or more) overlapping grains crossfaded by an equal-sum window, and **no snap-back to a fixed anchor**: when a grain restarts it is re-placed within the allowed delay window at the splice point that best matches the outgoing grain (short cross-correlation search), so the pitch is exact and sustained tones splice without cancelling. The average delay of each echo still follows TIME.
- **GRAIN** keeps its meaning (grain length, 10 ms and up); a longer grain gives smoother tones, a shorter one tighter drums.
- **Stereo:** left and right are processed independently, as today.
- **A/B first:** before the final review the loop renders A/B WAVs (old vs new; a sustained synth note, a bass line and a drum loop at SHIFT +7, +12, -12 and GRAIN 30 / 60 / 120 ms) for the user's ear (memory: ear over parity bars).

## Builder-check rulings (Claude's calls)

- **Short TIME:** when TIME is too short for the full grain to drift (TIME below about GRAIN x |ratio - 1|, e.g. 10 ms at +12 with a 30 ms grain), the grain shortens and the echo stays on TIME. Tempo-synced echoes landing on the beat matter more in a drum machine than the smoothest tone at very short times.
- **In tune everywhere:** the pitch is exact at every SHIFT (-24..+24), GRAIN and TIME; the Done-when grid is the test contract, plus spot checks at SHIFT +24 and -24.
- **Topology unchanged:** FILTER stays on the feedback path only, so the first echo is unfiltered and the filter shows from the second echo on.
- **Class and goldens:** `PitchShiftDelay` keeps its name as the C++-backed adapter (the existing tests construct it); `makeEffect` case 4 covers live, export and RING OUT. The ModulationGolden fingerprints `pitch-default` and `pitch-down` are re-recorded, with the reason in the commit.
- **SHIFT 0:** no splice search while the read head is not drifting, so SHIFT 0 (also while an LFO crosses it) is a plain delay.
- **Measurement:** FDBK 0, MIX 1, FILTER at maximum; pitch by phase slope or interpolated FFT over at least 200 ms of the echo's steady part; ripple from per-cycle peaks.
- **Feedback decay bound:** ceil(ln 0.001 / ln 0.95) echoes x TIME plus one grain, tested at a short TIME.
- **Bench:** a new "PITCH on all six tracks" case; the C++ PITCH is no slower than the old Swift PITCH in the same release run.

## Done when

1. Tests show, on a steady sine (220, 440 and 880 Hz) at SHIFT +7, +12 and -12 and GRAIN 30, 60 and 120 ms: the first echo's measured pitch is within 5 cents of the target, and its amplitude ripple (envelope peak to trough over the echo's steady part) is at most 1.5 dB (the old engine: about 109 cents and about 68 %).
2. Tests show SHIFT 0 is a plain delay (the first echo equals the delayed input within tolerance); feedback 0.95 at any SHIFT decays below -60 dB within a bounded time; LFO sweeps of SHIFT, GRAIN and TIME produce no clicks (the click metric the delay modulation tests use); `AudioThreadSafetyTests` render a PitchShift track with zero allocations; the release bench PITCH case is no slower than the old Swift PITCH.

`Check: hand` -- the user listens to the A/B renders and to PITCH in the app before the batch is merged.

## Left to the builder

- The exact splice search (window, range), the grain window shape, and the number of heads.
- The C API shape and how the Swift adapter publishes params (it must follow the lock-free FX control hand-off from audio-thread safety B2).
- Whether the old Swift class stays as a test reference.
- Updating `DELAY_EFFECTS.md` (PitchShift section), the manual's FX and In-depth delay pages, and the release note.
