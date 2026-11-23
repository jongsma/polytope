# Fix Batch 0.9.2 (7) -- Design

Status: **approved by the user** (2026-11-23); builder-check findings are folded into the plan as rulings.

## Why

The beta is in testers' hands. Before any new feature, the user wants the open small fixes done and shipped quickly as 0.9.2 (7). Following the build-number rule (2026-11-23), only the build number changes, so the build skips a new Beta App Review. All five items are invisible: none adds interface.

## Goals

1. **LFO sample-and-hold off the system generator.** `LFO.tick` draws the S&H value with `Float.random` (`Sources/GroovyBox/DSP/LFO.swift` ~453). That calls the system random source, which may enter the kernel on the audio thread. Replace it with an in-process seeded generator (the repo's `SplitMix64`).
   - S&H stays different on every play: the UI thread draws a fresh seed at transport start and publishes it with the LFO config.
   - An export uses the seed of the playback it renders, so export equals playback.
2. **Scanned Noise knob latency.** Scanned heavy (128 masses, sim speed 4) with the Noise exciter (`sc_shape` 2) and drift still takes about 95 ms (1 note) and 126 ms (4 notes) to its first publish after a knob change. That is the one case the v0.9 known-issues item left over (`TODO.md` v0.9). Bring it under 50 ms, as for every other engine. A likely route is a cheaper level estimate for the Noise seeds in phase 1 (fewer or shorter stats renders), with phase 2 still recomputing exactly. The final setup must stay byte-identical to a full calibration.
3. **Flaky "Clap Engine Tests".** The suite failed once in a parallel full run (2026-11-04). It passes alone and on reruns. Find the shared state or timing it depends on and fix the root cause, in the test or the code. If the cause is in the app, the fix ships too.
4. **SVF peak at RES 20.** SVF 12 at 440 Hz, RES 20, DRIVE 1 peaks at 2.114 on a full-scale kick, against the 2.1 bound (`resonanceBoundGridDriven`, marked `withKnownIssue`). Bring the peak within the bound and remove the known issue.
   - Change the sound only at that extreme. Every SVF identity guard and reference must stay unchanged, unless the change is confined to RES above about 18 with DRIVE.
   - If it is not confined, rule on it and say so in the batch report (beta rule).
5. **PITCH CPU spike at GRAIN 20.** The C++ PITCH's p99 at GRAIN 20 is above the old Swift engine's (0.128 against 0.111 ms per block over six tracks), while its mean is lower. Bring the p99 at or below 0.111 ms without changing the sound. The PITCH goldens and pitch tests stay bit-exact. A likely route is spreading the correlation search so six tracks do not search in the same block.
6. **Release.** 0.9.2 (7): `CURRENT_PROJECT_VERSION` 7, `MARKETING_VERSION` unchanged. A What's New entry for 0.9.2 (7) with a short Changed list:
   - smoother knob response on Scanned with the Noise exciter;
   - LFO sample-and-hold is safer on the audio thread;
   - a rare filter overshoot at extreme resonance is fixed.

   The entry also keeps the known issues that still apply and the Coming next list.

## Non-goals

- New features or interface changes.
- Any change to the sound beyond item 4's extreme corner.

## Anti-goals

- Nothing new allocates, locks or makes a system call on the audio thread (`AudioThreadSafetyTests`).
- No identity guard moves, except one confined to item 4, stated in the commit.

## Builder-check rulings (Claude's calls)

- **Clap (3):** the flake is unseeded randomness in the tests (`Float.random`, `UInt32.random` in `LayeredTransient.render`), not shared state. "Root cause" means that: move the affected tests (`smackLevelZero`, `airLevelZero` and the other `engine.render` checks) to seeded renders. The gate stays 10 green parallel full runs.
- **S&H (1):** the generator state lives in `LFO` (`@ObservationIgnored`); the seed travels in `LFOConfig` and is reseeded at adoption when it changes. The UI draws a fresh seed at transport start. An export replays from the play's seed at bar 1, and "export equals playback" is tested for a play that starts at bar 1. The test pins the draw sequence to the seed. Update `SplitMix64`'s header, which says production keeps the system generator.
- **Scanned Noise (2):** the bar is the first publish (phase 1). Phase 1 may be approximate within the existing 0.5 dB `staleScalesBounded` level-error bar, and the final setup stays byte-identical.
- **SVF peak (4):** a trim confined to RES 18-20 on SVF 12 only, at every DRIVE, is accepted under the beta rule and reported in the batch report. `svf24Damping` keeps its own guards. The full `resonanceBoundGridDriven` grid and `FilterSteadyIdentityTests` run before and after.
- **PITCH p99 (5):** only a bit-exact speedup of the correlation search counts; spreading searches over blocks would change the sound and is out. Bar: GRAIN 20 p99 at or below 0.111 ms (10 % tolerance for machine noise), mean no higher than today. If a bit-exact speedup cannot reach it, record the measured gain and leave the item open in TODO rather than change the sound.

## Addendum: deterministic engine tests (user, 2026-11-23)

The Clap flake recurred because the May fix (a45485b) seeded one check, not the cause. Every engine's `render(sampleCount:sampleRate:params:)` draws its own random noise seed per call (wanted in the app), and 72 test calls in 17 test files use it for level and threshold checks; only LayeredTransient has a seeded `renderForTesting`.

Goal 3 grows to:
- **A seeded entry point on every engine.** The `SynthEngine` protocol gets a seeded render (for example `render(sampleCount:sampleRate:params:seed:)`, with the existing call forwarding a random seed), implemented by every engine. LayeredTransient's `renderForTesting` folds into it.
- **All test calls seeded.** Every test call of the self-seeding render moves to the seeded one.
- **A guard.** A test fails if any file under `Tests/` calls the self-seeding `render(sampleCount:sampleRate:params:)`.
- **A Gotcha** in CLAUDE.md, approved by the user: "Tests must never render with unseeded randomness. Each engine's `render` draws a random noise seed per call, so a level or threshold check on it flakes when the dice land badly (the Clap flake, fixed for one check in May, came back from the same cause). Use the seeded render. Fix a flaky test for its whole class, and add a guard."

Done when also includes: the guard passes; every engine implements the seeded render and two renders with the same seed are identical; no identity guard moves.

## Done when

1. Tests show:
   - S&H draws from the seeded generator (a test fails if the system generator is called from `LFO.tick`, or the draw is pinned to the seed), varies between plays, and export equals playback;
   - the `calibrationLatency` bench case "Scanned heavy drift Noise" at 1 and 4 notes asserts 50 ms or less (worst of 9, release), with the final setup byte-identical;
   - the Clap suite's root cause is named and fixed, and 10 consecutive parallel full runs are green;
   - `resonanceBoundGridDriven` passes without `withKnownIssue`;
   - the PITCH bench case at GRAIN 20 has a p99 at or below 0.111 ms and an unchanged mean, with the PITCH goldens bit-exact.
2. The full suite is green, and the version is 0.9.2 (7) with its What's New.

No `Check: hand`; the batch report lists what to listen to: the SVF corner, if it changed, and a Scanned Noise drag.
