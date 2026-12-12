# Performance and benchmark gate: p99 gate, PITCH CPU, Scanned Noise latency

Status: specced 2026-12-12 with the user, three Loop queue items (A, B, C), in that order.

## Item A: benchmark gate on p99 instead of the single-block max

Why: the whole-callback `cpuMax / budgetMs < 0.25` check (`Tests/GroovyBoxBench/StreamingBenchmarkTests.swift:532`) fails on unrelated cases in most runs (the Waveguide "... top" switching cases, "ladders switching", "all screams"): single-block spikes on this machine while mean and p99 are unchanged. Every item since the filter work has had to explain the same red lines away.

Decided with the user: **fail on p99 thread CPU over 25 % of the budget**. The max stays printed in the `BENCH` lines but no longer fails a run.

Scope: the benchmark assertion; `groovy-verify` step 6 wording (the max column is report-only; judge mean and p99, and p99 has a hard 25 % bar); CLAUDE.md benchmark line if it mentions the gate; `docs/testing.md`; close the two TODO "Benchmark max gate" lines in the filter section.

Done when: three consecutive release benchmark runs on `main` pass with no failing case (today each run fails 1-4 max checks); a case whose p99 is pushed over 25 % (a test-only load, not committed) fails the run.

## Item B: PITCH delay CPU at GRAIN 20

Why: open since the PITCH port: at GRAIN 20 (the UI minimum, most splices) the C++ PITCH p99 is above the old Swift one (0.1266 vs 0.111 ms per block, six tracks; the mean is lower, 0.0820). A bit-exact search speed-up in fix batch 0.9.2 (7) got part of the way; the 0.1221 ms bar was missed.

Scope: `Sources/GroovyDSP/PitchShift.cpp` (splice search and grain handling). A sound change is allowed if it is measured and stays below -90 dB peak against today's render; above that, stop and report (the item goes to `[?]`). If item A of `2026-12-12-post-migration-cleanup-design.md` has landed, there is no Swift twin to keep in step.

Done when: the PITCH bench at GRAIN 20 reads p99 at or under 0.1221 ms and mean not above 0.0820 ms, as the median of three interleaved release runs against the base; GRAIN 60 does not get worse; the PITCH fixtures (or fidelity tests) pass within the stated tolerance; zero audio-thread allocations.

## Item C: Scanned with the Noise exciter, first-note latency

Why: Scanned heavy with the Noise exciter (`sc_shape` 2) and drift takes 91 / 117 ms (1 / 4 notes, release, printed by the `calibrationLatency` bench) to its first publish, because its seed scales move with every knob, so phase 1 cannot reuse them. No faster phase 1 held the 0.5 dB level bar so far (`sc_nonlin` moves the Noise level up to about 16 dB).

This is research and may not succeed. Approach is the builder's: a cheaper Noise level estimate (an analytic or table estimate keyed by the knobs that move the level, a shorter calibration render with a correction, or a coarse first publish refined by a second one that ramps instead of jumping).

Done when: `calibrationLatency` for Scanned heavy Noise reads at most 50 ms (1 note) and 70 ms (4 notes) in release, and the per-seed level after the final publish stays within 0.5 dB of today's calibration on the existing level-match tests; if a two-stage publish is used, the step between stages is ramped (no click on the `StreamedSmoothing` check). If no approach meets both bars after a fair try, the item goes to `[!]` with the best figures found, without changing code on the loop branch.
