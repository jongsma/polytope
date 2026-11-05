# v0.9 Known Issues: Scanned Knob Latency and the LayeredTransient Cut -- Design

Status: **approved by the user** (2026-11-05: "spec them and add to the queue"; builder check below).

## Why

Two known issues are left in the v0.9 section of `TODO.md` after the v0.9 clean-ups. The user wants v0.9 finished.

1. **Scanned knob latency.** After a knob change, two-phase calibration publishes the playing notes first. On Scanned heavy (128 masses, sim speed 4) with drift and 3-4 notes playing, phase 1 still takes about 66 ms (50 ms with one note). So a knob drag is heard up to about 70 ms late, against the 50 ms bar.
2. **LayeredTransient cut.** The body layers end with a hard cut at 50 ms, at about 6 % of their envelope (`Sources/GroovyDSP/LayeredTransient.*`). That is a step in the waveform, and it can click.

## Goals

1. **Scanned stays under 50 ms.** For every engine, including Scanned heavy with drift and up to 4 playing notes, a knob change reaches its first publish within 50 ms (release, worst of 9 runs, the `calibrationLatency` method). The full publish still follows as today, and the final setup stays byte-identical to today's full calibration.
2. **No hard cut in LayeredTransient.** The body layers end smoothly: no step at the end of a layer. The level elsewhere does not change audibly. The sound may change slightly at the tail (beta rule).
3. **Housekeeping.** Tick the "Modulation system" line in `TODO.md`. Everything but the envelope followers is done, and they moved to v0.10.

## Non-goals

- Making calibration itself cheaper for every engine, or changing the engines' sound beyond the LayeredTransient tail.
- Parallel calibration across cores (memory: GCD parallelism is slower in debug, and it is not needed if phase 1 does less).

## Anti-goals

- Nothing new on the audio thread.
- Every identity guard stays unchanged, except those that render LayeredTransient's body tail. Those are re-recorded on purpose, with the reason in the commit.

## Claude's calls (for the user to check)

- **Scanned phase 1 does less work:** it reuses the previous setup's per-seed level scales and calibrates only the playing notes' gains. Phase 2 recomputes everything, the seed scales included, so the final setup is unchanged. If a knob moves far enough that the old seed scales are off, phase 1's levels may be off by a fraction of a dB for up to one phase-2 run (about 230 ms on Scanned heavy). The builder may choose another way to meet the bar, as long as the final setup stays byte-identical.
- **LayeredTransient:** a short fade (about 5 ms, raised-cosine) ends each body layer before its cut, or the layer runs on until -60 dB if that costs nothing. The builder chooses and records the choice. The Swift reference engine follows, so the fidelity tests still compare like with like.

## Done when

1. The `calibrationLatency` bench asserts at most 50 ms to the first publish, worst of 9 runs, for Waveguide, Waveguide with drift, and Scanned heavy with drift at 1 and at 4 playing notes. A test shows the final setup equals a full one-shot calibration byte for byte.
2. A test shows no LayeredTransient body layer ends with a step: the largest sample-to-sample jump in the last 10 ms of each layer is below a click bar calibrated against the old hard cut (the old code must fail it). The RMS of the first 40 ms of a hit changes by less than 0.1 dB. The streamed fidelity test still passes.

No `Check: hand` (the LayeredTransient tail goes on the batch hand-check list).

## Left to the builder

- The exact phase-1 shortcut and the fade shape.
- Docs: SYNTH_ENGINES.md (Scanned latency, the LayeredTransient tail), the manual if it mentions either, the release note, and the TODO lines.
