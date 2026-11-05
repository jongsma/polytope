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

## Builder-check rulings (Claude's calls)

- **Reachable:** reusing the seed scales drops about 14 of the ~24-30 one-second renders in phase 1, so Scanned heavy with drift and 4 notes is expected at about 30 ms.
- **Cancellable scales:** the seed-scale step gets stale checks per seed, so a phase-2 job that is already scaling yields to a newer knob value.
- **Cache scope:** the reused scales are keyed by engine and drift, and are not used after an engine switch (full phase 1 then). During a long drag phase 2 may never finish, so the reused scales can drift over the whole drag. A test sweeps a knob widely and bounds the phase-1 level error against fresh scales (at most 0.5 dB).
- **Bench bar:** a hard assert at 50 ms (worst of 9, release, opt-in bench). If one run trips, it reruns once and both results are printed; this machine has occasional one-off spikes.
- **LayeredTransient:** fade inside each layer's existing length, without extending it (a longer layer would change `prepare`'s pink-peak normalisation and with it the whole body level). C++ (`LTLayout` and the render) and the Swift reference change together. The test renders one isolated body layer (smack, tone and air at 0, drive and fold 0) and requires the energy in the layer's last 1 ms to be below -40 dB of its peak. The old hard cut (about -24 dB) must fail that. The level bar is RMS over the whole hit (within 0.1 dB), not just the first 40 ms. Guards that hash LayeredTransient are re-recorded with the reason.

## Done when

1. The `calibrationLatency` bench asserts at most 50 ms to the first publish, worst of 9 runs, for Waveguide, Waveguide with drift, and Scanned heavy with drift at 1 and at 4 playing notes. A test shows the final setup equals a full one-shot calibration byte for byte.
2. A test shows an isolated LayeredTransient body layer ends below -40 dB of its peak in its last 1 ms (the old hard cut fails); the whole-hit RMS changes by less than 0.1 dB; a wide knob sweep keeps the phase-1 level error at most 0.5 dB; the streamed fidelity test still passes.

No `Check: hand` (the LayeredTransient tail goes on the batch hand-check list).

## Left to the builder

- The exact phase-1 shortcut and the fade shape.
- Docs: SYNTH_ENGINES.md (Scanned latency, the LayeredTransient tail), the manual if it mentions either, the release note, and the TODO lines.
