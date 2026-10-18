# Filter DRIVE Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the filter's DRIVE stage with option B of the research (full-scale trim, 32x law, drive-scaled asymmetry, 25 Hz DC blocker, first-order ADAA), keeping DRIVE 0 bit-identical.

**Architecture:** All DSP changes are in the drive stage in front of the SVF in `Sources/GroovyDSP/Filter.cpp` (plus per-side state in `FilterChannel` in `Filter.h`). The SVF loop, halfband, dither, fades, C API and the whole Swift side are untouched. Tests live in `Tests/GroovyBoxTests/FilterBankTests.swift`.

**Tech Stack:** C++20 (GroovyDSP target), Swift Testing.

**Spec:** `docs/plans/2026-10-18-filter-drive-design.md` (research: `docs/plans/2026-10-18-filter-drive-research.md`, sections 3.2 and 4).

## Global Constraints

- DRIVE 0 output is bit-identical to today (old sessions sound the same). The DRIVE-0 pins recorded in Task 1 step 1 must never move.
- Untouched: `SvfState`, `kLoopHeadroom` 2.5, `kNlDamp` 1.85, `svfDamping`, `Halfband2x`, dither, fades, cutoff / R ramps, the C API (`GroovyDSP.h`), `ModTarget.filterDrive` range, UI, presets.
- C++ rules (`CLAUDE.md`): `GDSP_NONBLOCKING` on every audio-thread function including out-of-line definitions; no allocation, locks or exceptions on the audio thread; `-ffp-contract=off` is already set.
- Constants: `kDriveMaxLog2 = 5` (1x...32x), `kDriveBias = 0.5` (tanh units, times DRIVE), DC blocker one-pole high-pass at 25 Hz at the 2x rate, blended with `w = min(1, 10 d)`; ADAA midpoint fallback below `|u - u1| < 1e-4`.
- No emojis. Commit prefixes `feat:` / `fix:` / `test:` / `docs:`, first line under 70 chars, with the two trailer lines:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and
  `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- Run tests with `swift test --filter FilterBankTests` while iterating, then `swift test` (full suite, about 10 s) before each commit.

## Review Focus

1. A DRIVE automation that ramps to exactly 0 and back (LFO at its floor): the switch between ADAA-bypassed and ADAA blocks must not click. Pinned by `driveSweepSmooth` (Task 2).
2. DRIVE held at a non-zero value across blocks must give the same output for any block size (export parity). Pinned by the existing `chunkInvariance` (drive 0.6), which must still pass unchanged.
3. Very loud input (snare peaks at +3.4 dBFS, hostile params, 1e9 drive) must not produce NaN or overflow in `ln cosh`. Pinned by the existing `hostileParams` and by `adaaLargeInput` (Task 2).
4. DRIVE above 0 on a held bass note must not leave DC that pumps the master compressor. Pinned by `driveDC` (Task 1).
5. Self-oscillation at RES 20 must keep its level when DRIVE is up. Pinned by `selfOscillationDriven` (Task 1).

---

### Task 1: Drive stage B (law, asymmetry, full-scale trim, DC blocker, block constants)

**Files:**
- Modify: `Sources/GroovyDSP/Filter.cpp` (constants, `DriveStage`, `driveStage`, `applyDrive`, `filterOne`, the per-sample loop in `gdsp_filter_process`)
- Modify: `Sources/GroovyDSP/Filter.h` (`FilterChannel`: blocker state per side, cleared in `resetDsp`)
- Test: `Tests/GroovyBoxTests/FilterBankTests.swift`

**Interfaces:**
- Produces: `struct DriveStage { float gain, trim, bias, biasOff, w; }` (file-local in `Filter.cpp`); `DriveStage driveStage(float d)`, which for `d == 0` returns exactly `{1, trim0, 0, 0, 0}` where `trim0` is today's DRIVE-0 trim computed with today's expression (`0.25f / (4.0f * std::tanh(1.0f * 0.25f / 4.0f))`), so the bits match. Task 2 adds ADAA inside the saturator call and relies on these fields.
- Produces: `FilterChannel::dcLp[2]` (float, one per side), zeroed in `resetDsp()`.

- [ ] **Step 1: Record the DRIVE-0 pins on the current code (must pass before any DSP change)**

Add test `driveZeroPinned` to the Drive section: three renders at DRIVE 0, each fingerprinted with `fingerprint(_:)`, compared against three `static let` pins:
- noise (SplitMix seed 42, 1 s) through a schedule of `T.params(type: Self.bp, cutoff: Float(300 + b * 60), res: 12, drive: 0)`;
- 6 s of silence through `T.params(type: Self.lp, cutoff: 440, res: 20)` (self-oscillation from dither);
- the synthetic kick from `resonanceBound` through `T.params(type: Self.lp, cutoff: 100, res: 20)`.

Run once, paste the printed fingerprints in as the pins, run again: PASS. Commit on its own (`test: pin DRIVE 0 filter renders before the drive redesign`). These pins never change in this plan.

- [ ] **Step 2: Write the failing tests**

Replace `driveLevel` and add tests (all at `cutoff: 19000`, LP, RES 0.707 unless named):
- `driveLevel` ("DRIVE keeps full-scale peaks and adds asymmetry"): 100 Hz sine at amp 1.0, 1 s; for DRIVE 0, 0.25, 0.5, 0.75, 1, on the last 0.5 s: peak within -1 / +1 dB of 1.0; RMS within -2 / +1 dB of the DRIVE-0 RMS; THD (H2...H7 via `T.toneAmp` at 200...700 Hz over H1) strictly rising with DRIVE; at DRIVE 0.5, H2 / H1 > 0.02.
- `driveSmallSignal` ("quiet material rises at most 13 dB at DRIVE 1"): 100 Hz sine at amp 0.0316 (-30 dBFS); `T.toneAmp` at 100 Hz, DRIVE 1 vs DRIVE 0: rise <= 13 dB and > 6 dB.
- `driveDC` ("the asymmetry leaves no DC"): 100 Hz sine at amp 1.0, 1 s, DRIVE 1: mean of the last 0.5 s has `abs < 0.005`. Then the calibrated kick `StreamedFidelity.streamed(PitchSweepDrum(), PitchSweepDrum().defaultParams)` at DRIVE 1 vs DRIVE 0: means of the first 50 ms (2205 samples) differ by less than 0.03.
- `selfOscillationDriven` ("RES 20 keeps its level at DRIVE 1"): as `selfOscillation` at 440 Hz with `drive: 1`; level of the last 0.5 s within -12...-3 dBFS and within 1 dB of the same render at DRIVE 0.
- `resonanceBoundDriven`: the `resonanceBound` kick at `drive: 1`; finite, peak < 2.1.
- `aliasFloor`: keep the signal; change the bar from -50 to -28 dB and its title to say so (Task 2 tightens it to -45).

- [ ] **Step 3: Run them to verify they fail**

Run: `swift test --filter FilterBankTests`
Expected: `driveLevel`, `driveSmallSignal`, `driveDC` FAIL on the current stage (hits drop in level, H2 is 0); `driveZeroPinned` PASSES.

- [ ] **Step 4: Implement the stage in `Filter.cpp` / `Filter.h`**

- Constants: `kDriveMaxLog2` 4 -> 5; add `kDriveBias = 0.5f`, `kDcHz = 25.0f`; `kDriveRef` goes (the trim no longer references -12 dBFS) except as needed to compute `trim0` with today's exact expression.
- `driveStage(d)`: `gain = exp2(kDriveMaxLog2 * d)`, `a = gain / H`, `bias = kDriveBias * d`, `biasOff = tanh(bias)`, `trim = trim0 * tanh(1/H) / max(tanh(a + bias) - biasOff, biasOff - tanh(bias - a))`, `w = min(1, 10 d)`. Return the exact DRIVE-0 values when `d == 0` (see Interfaces).
- `applyDrive(x, s)`: `H * (tanh(s.gain * x / H + s.bias) - s.biasOff) * s.trim`, then the DC blocker on that side: `lp += c * (y - lp); y -= s.w * lp`, with `c = 1 - exp(-2 pi kDcHz / (2 sr))` computed once per block. At `w == 0` the subtraction leaves `y` unchanged bit for bit; the blocker state still runs.
- Block constants: compute `driveStage` at the block start (`c.drive`) and end (`t.drive`) and ramp each field linearly per sample, replacing the per-sample `driveStage(c.drive)` call. When both ends are equal the ramp step is 0 and the values stay exact (keeps `chunkInvariance` and DRIVE-0 bit identity).
- The blocker's state lives in `FilterChannel` (`dcLp[2]`), threaded into `filterOne` with the side index `s`; it runs for both oversampled sub-samples in order (even, then odd).

- [ ] **Step 5: Run the tests**

Run: `swift test --filter FilterBankTests`
Expected: all PASS except `bitIdentity` (its schedule uses DRIVE 0.5, an intended change). Re-pin `bitIdentity`'s `pinnedFingerprint` from the printed value. `driveZeroPinned` must pass without any change to its pins; if it fails, the DRIVE-0 path is not bit-identical and must be fixed, not re-pinned.

- [ ] **Step 6: Full suite and commit**

Run: `swift test` (all green, including `FilterIntegrationTests`, `chunkInvariance`, `hostileParams`, the zero-allocation test).
Commit: `feat: filter DRIVE keeps full-scale level, adds asymmetry` (body: the `bitIdentity` re-pin is an intended DSP change at DRIVE 0.5; DRIVE-0 pins unchanged).

---

### Task 2: First-order ADAA on the drive saturator

**Files:**
- Modify: `Sources/GroovyDSP/Filter.cpp` (the saturator inside `applyDrive`, the block loop for the bypass decision)
- Modify: `Sources/GroovyDSP/Filter.h` (`FilterChannel::adaaU1[2]`, zeroed in `resetDsp`)
- Test: `Tests/GroovyBoxTests/FilterBankTests.swift`

**Interfaces:**
- Consumes: `DriveStage { gain, trim, bias, biasOff, w }` and `driveStage(d)` from Task 1.
- Produces: `FilterChannel::adaaU1[2]` (float, last saturator argument per side).

- [ ] **Step 1: Write the failing tests**

- `aliasFloor`: bar -28 -> -45 dB (same signal: 12 kHz, amp 0.25, LP 19000 RES 10, DRIVE 1); title updated.
- `driveSweepSmooth` ("a DRIVE sweep through 0 does not click"): 220 Hz sine amp 0.5, 4 s, LP 2000 RES 2. Schedule per 512-frame block: DRIVE held at 0 for 8 blocks, then a triangle 0 -> 1 -> 0 over 80 blocks, then 0 for 8 blocks, repeating. Assert `maxCurvatureSpikeRatio` of the swept render (skip the first 0.25 s) is at most 3x the larger of the same measure on unswept renders at DRIVE 0 and DRIVE 1.
- `adaaLargeInput` ("huge drive input stays finite"): a 50 Hz sine at amp 100 (far past full scale) at DRIVE 1, and a step from 0 to 100: output finite and peak < 10.

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test --filter FilterBankTests`
Expected: `aliasFloor` FAILS (about -30 dB measured without ADAA); the others may pass already.

- [ ] **Step 3: Implement ADAA in `Filter.cpp`**

- With `u = gain * x / H` (the tanh argument before bias), replace `tanh(u + bias)` by the first-order ADAA estimate `(F(u + bias) - F(u1 + bias)) / (u - u1)` with `F(v) = ln cosh(v)`, evaluated overflow-free as `|v| + log1p(exp(-2|v|)) - ln 2`; when `|u - u1| < 1e-4` use `tanh((u + u1) / 2 + bias)`. Then store `u1 = u`. Bias may ramp within the block; use the current sample's bias for both `F` terms.
- Bypass: when the block's DRIVE is 0 at both ends, use the plain `tanh` path from Task 1 (DRIVE-0 bit identity) but still update `u1` every sample, so the first ADAA sample after a bypassed block has a current history and does not click.
- Compute `F` in `double` if `float` cancellation makes `aliasFloor` or `driveSweepSmooth` miss; record which in the report.

- [ ] **Step 4: Run the tests**

Run: `swift test --filter FilterBankTests`
Expected: all PASS; `driveZeroPinned` untouched. `bitIdentity` changes again (ADAA at DRIVE 0.5): re-pin it.

- [ ] **Step 5: Full suite and commit**

Run: `swift test` (all green).
Commit: `feat: ADAA on the filter drive saturator` (body: `bitIdentity` re-pinned for the intended change; DRIVE-0 pins unchanged).

---

### Task 3: Benchmark and docs

**Files:**
- Modify: `docs/engines/FILTERS.md` (drive stage section, a "DRIVE contract" section with the spec's knob law table and level contract, the tests list, the "DRIVE 0 is not a bypass" note)
- Modify: `TODO.md` (v0.10: a done entry for the DRIVE redesign pointing at the spec)
- Modify: `docs/plans/2026-10-17-track-filter-design.md` (Results: one line pointing at the drive spec)
- Modify: `docs/plans/2026-10-18-filter-drive-design.md` (status to implemented; a Results section: measured THD / level per DRIVE on the 0 dBFS sine from `driveLevel`, alias floor, benchmark numbers, deviations)
- Modify: `docs/testing.md` (the new `FilterBankTests` cases)

- [ ] **Step 1: Run the release benchmark**

Run: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`
Expected: the "Waveguide all filters" case (DRIVE 0.5 on every track and the master) stays under its 25 % budget. Record its number, and the shipped number from `docs/engines/FILTERS.md`, in the spec Results.

- [ ] **Step 2: Update the docs listed above**

Numbers in docs come from the test runs and the benchmark, not from the research doc. Keep the open tuning range (`kDriveBias` 0.3...0.7, law top 4.5...6, blocker 20...30 Hz) in `FILTERS.md` as "tunable by ear".

- [ ] **Step 3: Commit**

Run: `swift test` (all green).
Commit: `docs: filter DRIVE redesign results and reference`.
