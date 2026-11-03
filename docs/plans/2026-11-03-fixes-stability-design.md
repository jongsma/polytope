# Fixes, Stability, Filter Follow-ups and Small Features -- Design

Status: **approved by the user** (2026-11-03; builder check done, its questions settled as Claude's calls below). Four Loop queue items from one design: **A** fixes found during the manual work, **B** audio-thread safety, **C** filter follow-ups, **D** small features already in the backlog. Beta rule (user, 2026-11-03): fixes may change how existing presets and sessions sound; the batch report says what changed.

## A. Fixes found while writing the manual

Each is a correction of existing behaviour, found by the manual writers and reviewers (batch `loop/batch-2026-11-02b` report).

1. **BBD delay feedback must always die away.** The in-loop saturator's small-signal gain is above 1 (`2D/(D + tanh D)`), so FDBK above about 0.86 (DRIVE 1.2) or 0.67 (DRIVE 3) sustains forever. Make the loop's small-signal gain at most 1 at every DRIVE (the CLAUDE.md "gain above 1 inside a feedback loop" rule), so every FDBK setting below 1 decays.
2. **TAPE MIX comb filter.** Below 100 percent the wet signal arrives 256 samples after the dry one. Delay the dry path by the same amount (or remove the wet latency), so MIX blends without comb filtering.
3. **SPRING DRIVE level.** Level-compensate SPRING DRIVE so DRIVE changes character, not loudness (the engines' normalise-before-saturation rule).
4. **WGUIDE rings at FREQ.** The waveguide delay's coupled pair rings at about `1/(1/f1 + 1/f2)`, below the FREQ the user sets. Retune it so the strongest resonance sits at FREQ (and at the preset intervals relative to FREQ).
5. **Golomb orders 7 and 8.** Replace them with true Golomb rulers (every pairwise distance distinct; optimal rulers: order 7 = 0 1 4 10 18 23 25, order 8 = 0 1 4 9 15 22 32 34), fitted to the track length as today.
6. **VALVE tube presets get a control.** The valve stage has tube presets with no on-screen control; add a small TUBE pulldown to the VALVE panel.
7. **Tooltips that disagree with the code:** Drunk ("each pass" -- it reshuffles only on regenerate), CRUSH RATE (1 = no reduction, 44 about 1 kHz), STUTTER LEN (loops LEN steps), Karplus Strong HARMONICS (2nd and 3rd harmonics). Fix the tooltip text to match the code.
8. **Limiter knobs with DYNAMICS off.** The limiter keeps working when DYNAMICS is off but its knobs are hidden. Keep the limiter's knobs visible (it is the safety ceiling and stays active).
9. **Save and Open failures show a message.** Today they are only logged. Show an alert with the file name and a plain reason (as the export failure alert does).
10. **Stale engine notes.** Correct the stale parts of `docs/engines` the writers listed (Waveguide engine description, kick / snare / hat default tables, the tape parameter table).
11. **Manual follows the fixes.** Update the manual's Part 1 and Part 2 sections for 1-8.

**Done when:** tests show (1) BBD feedback at FDBK 0.95 and maximum DRIVE decays below -60 dB within a bounded time; (2) TAPE at MIX 50 percent on an impulse shows a single peak (no second copy 256 samples later); (3) SPRING output RMS changes by less than 1.5 dB across the DRIVE range on a fixed input; (4) the WGUIDE spectrum peak lies within 3 percent of FREQ for a few FREQ values; (5) Golomb orders 7 and 8 have all distances distinct; (6) the TUBE control writes the valve preset and it is saved; (9) a failed save returns a failure with a reason; and the full suite passes. The manual's completeness tests stay green.

## B. Audio-thread safety

From the backlog (no change in sound):

1. **`LFO.bindings` swap race.** The UI replaces the bindings array while the callback iterates it, which can release the old buffer on the audio thread. Hand it over the way patterns are handed over (pre-allocated slots and atomics; old contents released on the UI thread).
2. **Delay / reverb (and the other FX) parameter synchronisation.** Parameters are plain instance fields written on the UI thread and read on the audio thread; `updateType` swaps the effect reference unsynchronised. Publish parameter sets and effect swaps through a lock-free hand-off so the audio thread never sees a torn update or a released effect.
3. **PerBandDelay rebuild off the audio thread.** Changing BANDS rebuilds band state on the audio thread; build it off-thread and swap it in.
4. **Third pattern slot.** Removes the dirty path, the dependence on the 30 Hz poll for flushing, and the extra edit latency (up to about 33 ms plus a step).
5. **Test guard:** a Mirror-based test that the LFO key-path warm-up list matches the observed `LFO` properties.

**Done when:** `AudioThreadSafetyTests` cover a bindings swap, an FX type swap, a BANDS change and a rapid publish burst during rendering with zero allocations and frees on the render thread; a stress test with concurrent UI-side edits and rendering runs clean under Thread Sanitizer (or the debug equivalent); the identity guards stay green (no change in sound); the release bench means stay within noise.

## C. Filter follow-ups

1. **Prime filters with block-0 modulation** at Play and RING OUT export (both start alike).
2. **Skip per-sample coefficient and fade math when nothing ramps**, and compute only the active model's `screamFeedback` map in `sanitize`.
3. **Test gaps:** the `bitIdentity` test pins libm output (make it tolerance-based or architecture-aware); add off-after-fade transparency and `resonanceBound` at more frequencies.
4. **Benchmark:** the all-filters case adds the FREQ LFOs to the synth LFOs instead of replacing them.
5. **Ladder drift, always on** (user, 2026-11-03): small per-stage and left / right mismatch in the ladder, seeded per track, no control.
6. **Resonance level and self-oscillation level:** after listening to the A/B renders the user decided the SVF self-oscillation stays as it is (about 3 dB louder at 15 kHz than at 1 kHz is fine). Resonance compression with level also stays (loud and quiet compared well by ear). Both backlog lines are closed with no change.

**Done when:** tests show a filtered render with an LFO on FREQ starts with the modulated coefficient on block 0 at Play and export; a steady-FREQ render is bit-identical to before item C2 (the optimisation is behaviour-neutral); ladder drift gives different left and right outputs and differs between two tracks but repeats exactly for the same track seed; the release bench shows no slowdown (and the C2 cases a gain).

## D. Small features already in the backlog

1. **Unit readouts on engine knobs.** Engine params carry unit metadata (Hz, ms, dB, %, count, semitones), so every engine knob in the Sound editor shows its value with a unit, in the same style as the FX knobs.
2. **Brush cursor.** Over the step grid the pointer shows whether a brush stroke will paint (pencil) or erase (eraser), following what a press on that cell would do.
3. **Edit an LFO amount outside assign mode.** Option-drag on a knob that has an LFO binding changes that binding's amount (with a small readout while dragging); a plain drag still moves the knob. With several bindings on one knob, the most recently assigned one is edited (Claude's call).

**Done when:** tests show every engine param in `SynthEngines.all` has a unit and a formatted readout; the grid's cursor model returns pencil or eraser for a cell exactly as the brush would paint or erase it; an Option-drag on a bound knob changes that binding's amount and leaves the knob value untouched.

## Builder-check rulings (Claude's calls)

- **A1:** the in-loop saturator becomes `tanh(D*x)/D` (slope 1 at every DRIVE) with the current makeup moved to the wet output, so the first echo keeps today's level; the same for chip 3's hard clip. Test: FDBK 0.9 (the UI maximum), TIME 250 ms, maximum DRIVE decays below -60 dB within 30 s.
- **A2:** the dry path is delayed at every MIX value (no jump at 100 percent); the single-peak test sets flutter to 0.
- **A3:** the old "do not divide by drive" comment is overturned; level compensation is measured at a -12 dBFS input.
- **A4:** WGUIDE is retuned per block from the current IMPED so the strongest mode of the first pair (lines 0 and 3) lands at FREQ; the other pair keeps its preset interval relative to it. The scale is computed off the per-sample path. Test: Unison and Fifth presets at IMPED 1, 2 and 4, peak within 3 percent of FREQ (searched within half an octave, so it cannot land on an octave).
- **A5:** note that on a 16-step track order 7 gives fewer hits than today; accepted (beta rule).
- **A9:** saving is extracted into a testable function; the title changes only after a successful write.
- **B2 scope:** track and master FX controls (`applyControls`), FX type swaps, the master-bus chain (effects, bypass flags, rebuild), `FXSendGate.target`, and the LFO's `rateHz` / `shape` / `enabled`. Export snapshots are already private and stay as they are. Thread Sanitizer is run once and reported (best effort); the hard gate is the allocation-free tests plus a concurrent edit-while-render stress test.
- **B4:** the GroovyDSP C API may grow by an atomic exchange / compare-and-swap; the inherent wait until the next step boundary stays (only the extra poll latency goes).
- **C1:** export (RING OUT) primes its filters with block-0 modulation; Play does not reset the live filters (that would cut ringing tails), so Play is unchanged.
- **C ordering:** C2 lands and is proven bit-identical before C5; the C2 test uses the SVF and SCREAM and a ladder render taken before drift. C3's tolerance-based identity replaces libm pinning. B's no-change guards run before C5. C ships without C6 unless the user asks for a change after listening.
- **C5 drift:** a static per-stage cutoff mismatch of about +-1 percent and a left / right mismatch of about +-0.5 percent, seeded per track; the master filter has its own seed. No slow walk.
- **D1:** abstract 0..1 controls show percent; multipliers show "x"; counts show plain numbers.
- **D3:** with several bindings on one knob, Option-drag edits the binding of the lowest-numbered LFO; LFO edits are not in pattern undo today, so the Option-drag is not undoable either (like other LFO edits). Done-when changes to: the amount changes and the knob value does not.

## Claude's calls (for the user to check)

- A8: the limiter's knobs stay visible when DYNAMICS is off, instead of switching the limiter off too.
- A4: WGUIDE is retuned to ring at FREQ (the user chose "fix").
- B2 covers the whole FX chain and the master-bus effects, not only delay and reverb, since they share the pattern.
- D3: Option is the modifier; the most recently assigned binding is the one edited.
- Hand checks: A (by ear: BBD, TAPE, SPRING, WGUIDE), C5 (ladder drift by ear); B and D are covered by tests and the batch test.
