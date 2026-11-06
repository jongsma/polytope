# PitchShift Delay in C++ Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the out-of-tune Swift PITCH delay (delay type 4) with an in-tune, smooth, allocation-free GroovyDSP unit behind the same `PitchShiftDelay` class, keys, ranges and LFO targets.

**Architecture:** A new C++ unit `Sources/GroovyDSP/PitchShift.cpp` (plain C API in `GroovyDSP.h`, ABI 8 -> 9) runs a two-head splicing pitch shifter: read heads drift at the exact pitch ratio, share one equal-sum crossfade clock, and each new grain is placed by a short cross-correlation search around the nominal start, so pitch is exact and splices do not cancel. `PitchShiftDelay.swift` becomes a thin adapter (typed params, LFO offsets, BlockRamp mix, one `gdsp_pitchshift_process` call per block), built and freed on the UI thread through the existing `DelayProcessor` `TripleBuffer` hand-off. The old Swift engine survives, renamed `LegacyPitchShiftDelay`, only as the measurement / A/B / bench reference.

**Tech Stack:** C++20 (GroovyDSP, `-fno-exceptions -fno-rtti -Wfunction-effects -ffp-contract=off`), Swift 6, Swift Testing, Accelerate (tests only), AVFoundation (A/B WAVs).

**Spec:** `docs/plans/2026-11-04-pitchshift-delay-design.md` (approved, including the Builder-check rulings). Read it before any task.

## Global Constraints

- Keys, ranges and LFO targets unchanged: `dl_time`, `dl_shift`, `dl_feedback`, `dl_grain`, `dl_filter`, `dl_mix`, `dl_sync`, `dl_div` (plus `dl_bpm`); targets `dlMix`, `dlFeedback`, `dlFilter`, `dlGrain`, `dlShift` (stepped), `dlTime`, `dlDivPitch`. Engine clamps kept: TIME >= 1 ms, FDBK 0...0.95, GRAIN >= 10 ms, FILTER >= 20 Hz, MIX 0...1.
- Topology unchanged: FILTER (one-pole low-pass) only on the feedback path; the first echo is unfiltered. L and R processed independently (own buffers, heads, search, filter state).
- Every audio-thread C++ function is `GDSP_NONBLOCKING`, repeated on out-of-line definitions. No allocation, lock or ObjC on the audio thread; all storage allocated in `gdsp_pitchshift_create`.
- Layer rule: all per-sample work in C++. The Swift adapter does per-block glue only.
- No gain above 1 inside the feedback loop at any SHIFT, GRAIN, FILTER (CLAUDE.md gotcha).
- `PitchShiftDelay` keeps its name; `DelayProcessor.makeEffect` case 4 keeps returning it (live, export, RING OUT).
- No emojis. Commit prefixes `feat:` / `test:` / `docs:`; first line < 70 chars; end commit messages with the attribution lines from the session's system reminder.
- New files under `Sources/` need `xcodegen generate`, and the regenerated `GroovyBox.xcodeproj` is committed in the same commit.
- Work only in `/Users/grandcru/git/groovy-box-wt/item-pitchshift` (branch `item/pitchshift-cpp`).

## Rulings (Claude's calls; no human is available)

- Ruling: **algorithm** = two heads, one shared crossfade clock, correlation-placed grains, heads in absolute `double` delay — exact pitch needs constant drift `1 - ratio` per sample and no re-anchoring; equal-sum is guaranteed by complementary weights rather than by two independent Hann phases, so GRAIN modulation cannot break it — cost if wrong: transients smear more than a PSOLA design would; the A/B decides.
- Ruling: **head positions and the TIME centre are `double`** — a `float` delay near 1e5 samples accumulating `1 - ratio` each sample rounds systematically (ulp 0.008 against steps of 0.06) and detunes by whole percent — cost if wrong: none beyond 8 bytes per head.
- Ruling: **linear interpolation** (as the old engine) — every loop stage is then a convex combination (interp, crossfade, one-pole LP) so the loop's peak gain is provably <= FDBK <= 0.95; a cubic interpolator can overshoot to 1.25 in peak — cost if wrong: repeats a little duller than cubic; switch only if the user's ear asks, after re-running the decay test.
- Ruling: **search parameters** `L = 512` correlation samples, search radius `S = 10 ms` (`lround(0.010 * sr)`, covers a full period down to 50 Hz), coarse pass on every 4th candidate over the contiguous `L / 4` samples at the window's centre, fine pass +-3 candidates over the full contiguous `L`, score `C / sqrt(E_cand + 1e-12 * L)` on the signed correlation (phase match, not anti-phase); the pick is the candidate nearest the nominal start among those scoring at least 0.98 x the best (plan review 3) — cost if wrong: bass below 50 Hz may splice with partial cancellation; if the bench fails, first halve `L` to 256, then coarse step 8, re-running Task 3 each time.
- Ruling: **no parabolic sub-sample refinement** — integer candidates relative to the outgoing head keep the residual <= 0.5 sample: <= 0.004 dB of ripple, and a worst-case pitch bias of about 2.6 cents (all splice residuals of one sign, at the shortest grain and highest output frequency of the grid), under the 5-cent limit — cost if wrong: add it if Task 3 numbers sit near the limit.
- Ruling: **shared grain clock and window for L and R**, separate heads and search per channel — halves the `cos` work; the spec's "independent" concerns the signal path — cost if wrong: none audible (the old engine also ran both channels on identical phases).
- Ruling: **TIME**: one centre per unit, slewed at <= 0.5 samples per sample (as `SlewedLength`) while TIME / DIV is LFO-modulated or still gliding, and the running heads move with the centre (tape bend like the other delays). An unmodulated knob change snaps the centre once settled, but does not move running heads: the next grains land on the new TIME, crossfaded. While the unit is fresh (no sample processed since create / reset) a snap also moves the heads — cost if wrong: a knob turn takes one grain to land on the new time.
- Ruling: **short TIME**: `avail = D - 2`, `S_eff = min(S, avail / 4)`, `hi = 2 * (avail - S_eff) / |1 - r|`, `Ge = min(max(G, 64), max(hi, 16))` (plan review 6: never a clamp with hi < lo); heads are clamped to `[2, dMax]` and clamps are counted for tests — implements the spec's "grain shortens, echo stays on TIME" — cost if wrong: very short TIME at +24 gets audibly short grains.
- Ruling: **SHIFT 0** (`shift == 0`, so `r == 1` exactly): no search, the incoming head starts at the centre — spec ruling — cost if wrong: none.
- Ruling: **NaN / inf**: a non-finite wet sample counts as 0 and a non-finite write is stored as 0 (the buffer never holds NaN, so the search never sees one); the per-block flush of the old engine is kept as a backstop. `|lp| < 1e-20` flushes to 0 (Intel denormals) — cost if wrong: none.
- Ruling: **legacy reference stays in `Sources/GroovyBox/DSP/LegacyPitchShiftDelay.swift`** (unregistered) — both `GroovyBoxTests` and the release-only `GroovyBoxBench` need it, and only the app module is shared — cost if wrong: about 300 dead lines in the binary until the follow-up TODO removes it after the user signs off the A/B.
- Ruling: **bench comparison**: a direct timing test in the bench target (six stereo instances, same input, old against new in one run) asserts `newMean <= oldMean * 1.05` (5 % is run-to-run timer noise), plus a whole-callback "Waveguide PITCH sends" case for the budget — `DelayProcessor` cannot host the legacy class in a release build without a hook in app code — cost if wrong: the whole-callback comparison is by eye against the "Waveguide sends" row.
- Ruling: **`longestDelaySamples`** = TIME + `|1 - r| * GRAIN / 2` + `S` in samples at `Const.sampleRate`, as the protocol says (from base params) — a grain's echo can land up to that late, and RING OUT must not end between echoes — cost if wrong: RING OUT a few ms longer than needed.
- Ruling (plan review 1): `shortTimeStaysInTune` and the TIME-1-ms test judge clicks with a threshold scaled to the output: `1.5 * 2 * pi * A * f_out / sr` (A the input amplitude, `f_out` the shifted frequency), since a clean 1760 Hz sine at 0.5 already moves 0.125 per sample — cost if wrong: none, the scale only removes false failures.
- Ruling (plan review 2): the click mutants run with the search disabled (`gdsp_debug_pitchshift_disable_search`), because an aligned search can hide a moved head on a sine; and a drum-like click case (`goldenProbeSignal`, impulse plus noise plus sine) uses `maxCurvatureSpikeRatio` with its `k` calibrated per the helper's doc: shipped passes, mutant fails, `k` the geometric mean — cost if wrong: none.
- Ruling (plan review 3): among candidates scoring >= 0.98 x the best, take the one nearest the nominal start — on tones the near-equal period multiples otherwise let echoes jitter by up to +-10 ms; tested by `|d_in - dNom| <= one period` at 440 Hz — cost if wrong: a slightly worse match on noisy material.
- Ruling (plan review 4): the ring buffer is mirrored: capacity `N` (power of two `>= 2.5 * sr`) plus a guard of `L + 2 * S + 16` samples, each write below the guard also stored at `idx + N`, so every correlation window and read is one contiguous span and both search passes are contiguous dot products (four partial sums). The bench prints per-block mean, p99 and max, and the six instances start together, so they search in the same callback: the max is that spike — cost if wrong: one extra store per sample.
- Ruling (plan review 5): `feedbackDecays` uses a 5 ms burst and a reference window `[TIME, TIME + 10 ms)` after the burst starts; its bound is derived from the maximum read delay `dRead = TIME + |1 - r| * Ge / 2 + S_eff` (computed before running, from the short-TIME formula): `T = 135 * dRead + Ge`. If `T` exceeds the spec's `135 * TIME + GRAIN`, the implementer reports it to the controller; the DSP is not loosened — cost if wrong: the spec bound needs a ruling from the user.
- Ruling (plan review 7): when `dOut >= L / 2 + 2` the correlation window is centred on the outgoing head (`j` in `-L/2 ..< L/2` around `a0`, the samples about to be crossfaded); otherwise it trails (`j` in `0 ..< L` behind `a0`) — cost if wrong: none.
- Ruling (plan review 8): the adapter drives the C++ unit at its init sample rate and ignores `process`'s `sampleRate` argument (in the app both are `Const.sampleRate`); `pitchShiftTrackNoAlloc` expects `searches > 0` as well as `splices > 0`.
- Ruling: **goldens** `pitch-default` and `pitch-down` are re-recorded in Task 2 (reason in the commit), and again in Task 4 if the A/B changes the DSP — spec ruling — cost if wrong: none.

## Review Focus

1. A drum hit after silence: the outgoing segment is silent, so the search must fall back to the nominal start, never divide by zero, and the hit must still echo (Task 3, `hitAfterSilence`).
2. Export renders a whole file in one `process` call (`DelayProcessor` passes the full frame count): one big call must equal 512-frame blocks bit for bit at constant params (Task 3, `oneCallEqualsBlocks`).
3. An LFO that crosses SHIFT 0 and stops there: within two grains it must become a plain delay again, not keep a stale excursion (Task 3, `shiftReturnsToZeroIsPlain`).
4. 48 kHz: buffer capacity, `S` and grain lengths scale with the sample rate; pitch stays within 5 cents (Task 3, `pitchAt48k`).
5. Very short TIME at the SHIFT extremes: finite output, no clicks, pitch exact, and no head clamping at the UI's minimum TIME (Task 3, `shortTimeStaysInTune`).

---

## The algorithm (binding for Task 2)

Per unit: sample rate `sr`; per channel `buf` (mirrored: power-of-two `N >= 2.5 * sr` plus a guard of `L + 2 * S + 16`, zeroed; every write at `idx < guard` is also stored at `idx + N`), `w` (int64 count of written samples), heads `d[2]` (double, delay in samples behind `w`), `lp` (float). Shared: grain phase `phi` in [0, 1), `inHead` (0 / 1), centre `D` (double), `lastTarget` (double), `fresh` flag.

Per block (`gdsp_pitchshift_process`), from `GDSPPitchShiftParams`:
- clamp inputs (NaN -> defaults: delay 200 ms, shift 0, grain 60 ms, fb 0, filter 20 kHz, mix 0); `r = exp2(shift / 12)`, `delta = 1 - r`; `c = 1 - exp(-2 pi min(filterHz, 0.49 sr) / sr)`; `fb = clamp(feedback, 0, 0.95)`.
- TIME: `target = clamp(delaySamples, 2, dMax)` with `dMax = capacity - L - 8`. If `target != lastTarget`: if `!modulated && D == lastTarget` then `D = target` (and, if `fresh`, both heads of both channels `= target`). `lastTarget = target`.
- backstop flush per channel: if `!isfinite(lp)` or the last written sample is non-finite, clear the buffer, `lp = 0`, heads `= D`.
- grain length `Ge` from the short-TIME ruling with `D` = `target`; `inc = 2 / Ge`.

Per sample `i` (both channels inside one loop, so any frame count works without scratch):
1. `dD` = centre move toward `target`, at most 0.5 (land exactly, as `SlewedLength`); `D += dD`.
2. `wIn = 0.5 - 0.5 * cos(pi * phi)`, `wOut = 1 - wIn`; `mix = mixStart + (mixEnd - mixStart) * (i + 1) / frames`.
3. Per channel: `wet = wIn * read(d[inHead]) + wOut * read(d[1 - inHead])` (linear interpolation at absolute position `w - d`); non-finite -> 0. `lp += c * (wet - lp)`, denormal flush. Write `dry + fb * lp` (non-finite -> 0), `w += 1`. Output `dry * (1 - mix) + wet * mix`. Both heads `d += delta + dD`, clamped to `[2, dMax]` (count clamps).
4. `phi += inc`; if `phi >= 1`: `phi -= 1`, `inHead ^= 1`, and per channel place the new incoming head (its weight is 0 now, so moving it is silent):
   - `delta == 0`: `d_in = D`.
   - else `dOut = d[1 - inHead]`, `dNom = D - delta * Ge / 2` (pitch up starts behind the centre, pitch down ahead), `a0 = floor(w - dOut)`, `ref[j] = x[a0 - j]`, `cand_m[j] = x[a0 - m - j]` with `j` over the centred window `-L/2 ..< L/2` when `dOut >= L/2 + 2`, else the trailing window `0 ..< L`; `m` over the integers with `|dOut + m - dNom| <= S_eff`, and the candidate window inside `[2, dMax]` (its newest sample at delay >= 2, its oldest <= dMax). If the range is empty, the search is disabled (test switch) or `sum(ref^2) < 1e-10 * L`: `d_in = dNom`. Else coarse then fine search per the search ruling; `d_in = dOut + m_best`. Clamp to `[2, dMax]`. Count searches and splices, and keep `maxAbsOffset = max |d_in - dNom|` over searched splices.
5. `fresh = false` after the first sample.

---

### Task 1: Measurement harness and the old engine's numbers

**Files:**
- Create: `Sources/GroovyBox/DSP/LegacyPitchShiftDelay.swift` (verbatim copy of today's `PitchShiftDelay.swift`, class renamed `LegacyPitchShiftDelay`, header comment: "The pre-2026-11 Swift PITCH delay, kept only as the reference for tests, A/B renders and the bench. Not registered in `DelayProcessor.makeEffect`.")
- Create: `Tests/GroovyBoxTests/PitchShiftProbe.swift` (helpers)
- Create: `Tests/GroovyBoxTests/PitchShiftContractTests.swift` (harness self-tests and legacy numbers; Task 2 and 3 add to it)
- Modify: `GroovyBox.xcodeproj` (via `xcodegen generate`)

**Interfaces:**
- Produces (in `PitchShiftProbe.swift`, all internal):
  - `func measuredPitchHz(_ x: [Float], range: Range<Int>, expectedHz: Float, sr: Float = 44100) -> Float` — Hann window over `range`, zero-pad x4 to a power of two, vDSP real FFT, strongest bin within `[expectedHz / 2, expectedHz * 2]`, Gaussian interpolation (parabola on log magnitude of the peak and its neighbours).
  - `func cents(_ hz: Float, from ref: Float) -> Float` — `1200 * log2(hz / ref)`.
  - `func rippleDb(_ x: [Float], range: Range<Int>, periodSamples: Float) -> Float` — split `range` into consecutive windows of `ceil(periodSamples)` samples (stepping by `periodSamples`, rounded per window), take `max |x|` per window, return `20 * log10(maxPeak / minPeak)`.
  - `struct EchoProbe { let cents: Float; let rippleDb: Float }`
  - `func probeFirstEcho(_ make: () -> any DelayEffect, sineHz: Float, shift: Double, grainMs: Double, timeMs: Double = 250, sr: Int = 44100) -> EchoProbe` — 2 s sine at amp 0.5 into L and R; params `dl_time timeMs, dl_shift shift, dl_feedback 0, dl_grain grainMs, dl_filter 20000, dl_mix 1`; `driveDelayModulated` with no offsets, 512 blocks; analyse `[0.5 s, 1.5 s)`; target `sineHz * 2^(shift/12)`.
  - `static let contractGrid: [(hz: Float, shift: Double, grain: Double)]` on `PitchShiftContractTests`: 220 / 440 / 880 x +7 / +12 / -12 x 30 / 60 / 120 (27 cases).

- [ ] **Step 1: Write the harness self-tests (failing: helpers missing)**

```swift
@Test("harness: interpolated FFT reads a pure sine within 0.2 cents")
func harnessPitch() {
    let x = renderSine(freq: 330.3, amp: 0.5, seconds: 1.2)
    #expect(abs(cents(measuredPitchHz(x, range: 4410..<48510, expectedHz: 330), from: 330.3)) < 0.2)
}
@Test("harness: per-cycle peaks read a known AM depth within 0.1 dB")
func harnessRipple() {
    // 440 Hz carrier, 1 + 0.1 sin(2 pi 7 t): peak to trough 20 log10(1.1 / 0.9) = 1.743 dB
    let x = (0..<44100).map { i -> Float in let t = Float(i) / 44100
        return (1 + 0.1 * sin(2 * .pi * 7 * t)) * 0.5 * sin(2 * .pi * 440 * t) }
    #expect(abs(rippleDb(x, range: 0..<44100, periodSamples: 44100 / 440) - 1.743) < 0.1)
}
```

- [ ] **Step 2: Run, expect FAIL (undefined helpers):** `swift test --filter PitchShiftContractTests`
- [ ] **Step 3: Implement the helpers and copy the legacy class.** Run `xcodegen generate`.
- [ ] **Step 4: Add the legacy-numbers test** — `@Test("the old engine misses the contract (the measurement bites)") func legacyFailsContract()`: run `probeFirstEcho` with `LegacyPitchShiftDelay` over `contractGrid`, print one line per case (`LEGACY hz shift grain cents ripple`), and `#expect` that at least the default case (440 Hz, +7, 60 ms) has `abs(cents) > 5 || rippleDb > 1.5`, and that the worst case over the grid exceeds both limits. Copy the printed worst numbers into a comment above the test (spec reference: about 109 cents, about 68 %).
- [ ] **Step 5: Run, expect PASS:** `swift test --filter PitchShiftContractTests`. If `legacyFailsContract` fails, the harness is wrong: debug the harness, never the limit.
- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/DSP/LegacyPitchShiftDelay.swift Tests/GroovyBoxTests/PitchShiftProbe.swift Tests/GroovyBoxTests/PitchShiftContractTests.swift GroovyBox.xcodeproj
git commit -m "test: pitch and ripple probes; old PITCH misses the contract"
```

---

### Task 2: The C++ unit, its C API and the Swift adapter

**Files:**
- Create: `Sources/GroovyDSP/PitchShift.h`, `Sources/GroovyDSP/PitchShift.cpp`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (new section after the filter bank), `Sources/GroovyDSP/GroovyDSP.cpp` (`gdsp_abi_version` -> 9)
- Modify: `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`, `Tests/GroovyBoxTests/GroovyDSPScaffoldTests.swift` (expect 9)
- Rewrite: `Sources/GroovyBox/DSP/PitchShiftDelay.swift` (adapter)
- Modify: `Tests/GroovyBoxTests/ModulationGoldenTests.swift` (`pitch-default`, `pitch-down` expected values)
- Modify: `Tests/GroovyBoxTests/PitchShiftContractTests.swift`
- Modify: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 probes and `contractGrid`.
- Produces (C API, `GroovyDSP.h`):

```c
/* ---- PITCH delay (delay type 4) ---- */
typedef struct {
    float delaySamples;  /* TIME incl. sync and LFO; clamped to [2, max] */
    int32_t modulated;   /* 1: TIME / DIV LFO active, glide; 0: snap once settled */
    float shiftSemis;    /* effective SHIFT, -24...24 */
    float grainSamples;  /* effective GRAIN; floored to 64 */
    float feedback;      /* clamped to [0, 0.95] */
    float filterHz;      /* feedback low-pass; clamped to [20, 0.49 sr] */
    float mixStart;      /* mix before the block's first frame */
    float mixEnd;        /* mix at the last frame; == mixStart: constant */
} GDSPPitchShiftParams;
typedef struct { int64_t splices, searches, clamps; double maxAbsOffset; } GDSPPitchShiftStats;
typedef struct GDSPPitchShift GDSPPitchShift;
GDSPPitchShift *gdsp_pitchshift_create(int32_t sampleRate);
void gdsp_pitchshift_destroy(GDSPPitchShift *p);
/* Setup only: clear buffers and filter, heads and centre at delaySamples, fresh. */
void gdsp_pitchshift_reset(GDSPPitchShift *p, float delaySamples);
/* Audio thread. In place, any frame count; left and right must not alias. */
void gdsp_pitchshift_process(GDSPPitchShift *p, float *left, float *right, int32_t frames,
                             const GDSPPitchShiftParams *params) GDSP_NONBLOCKING;
/* Test-only. */
void gdsp_debug_pitchshift_stats(const GDSPPitchShift *p, GDSPPitchShiftStats *out);
void gdsp_debug_pitchshift_disable_search(GDSPPitchShift *p, int32_t disable);
```

- Produces (Swift): `final class PitchShiftDelay: DelayEffect` with `init(sampleRate: Int)`, the `DelayEffect` members, `var handleForTesting: OpaquePointer` and `var longestDelaySamples: Int` (per the ruling). Same typed fields, `Offsets`, `mixRamp: BlockRamp` as today. `init` creates the handle (UI thread), `deinit` destroys it (UI thread, where `TripleBuffer` frees slots).

- [ ] **Step 1: Write the contract test (fails against the old body)**

```swift
@Test("first echo within 5 cents and 1.5 dB ripple", arguments: PitchShiftContractTests.contractGrid)
func contract(_ c: (hz: Float, shift: Double, grain: Double)) {
    let p = probeFirstEcho({ PitchShiftDelay(sampleRate: 44100) }, sineHz: c.hz, shift: c.shift, grainMs: c.grain)
    #expect(abs(p.cents) <= 5, "\(c): \(p.cents) cents")
    #expect(p.rippleDb <= 1.5, "\(c): \(p.rippleDb) dB")
}
@Test("spot checks at SHIFT +24 and -24", arguments: [24.0, -24.0])
func extremes(_ shift: Double) { /* 440 Hz, GRAIN 60: same two expects */ }
```

Also update the two ABI tests to expect 9.

- [ ] **Step 2: Run, expect FAIL** (contract on the old body, ABI 8): `swift test --filter "PitchShiftContractTests|GroovyDSPFoundationTests|GroovyDSPScaffoldTests"`
- [ ] **Step 3: Implement `PitchShift.h/.cpp`** per "The algorithm" above. State in a `struct GDSPPitchShift` (channels, shared clock, debug counters, `searchDisabled`). Every helper called from `process` is `GDSP_NONBLOCKING`; the coarse and fine dot products use four independent partial sums so they vectorise without fast-math. Bump the ABI. Run `xcodegen generate`.
- [ ] **Step 4: Rewrite `PitchShiftDelay.swift` as the adapter.** `updateParams` / `applyModulation` unchanged in behaviour. `process`: compute the effective values exactly as today (`ModTarget.modulated(..., delayType: 4)`, `DelayDivision.modulatedMs(...)`), `delaySamples = min(effMs / 1000 * sr, 2 * sr - 1)`, `modulated = off.time != 0 || off.div != 0`, mix via `mixRamp.beginBlock`: ramping -> `mixStart` = ramp's `current` before the block, `mixEnd` = target, then `land()`; settled -> both = target. Call `gdsp_pitchshift_process` inside `withUnsafeMutableBufferPointer` on both arrays (as `FilterBank.process`). `reset()` calls `gdsp_pitchshift_reset(handle, cachedDelay)` and resets offsets and the ramp. Sample-rate conversions use the init rate (plan review 8).
- [ ] **Step 5: Run the delay suites, expect PASS except the two goldens:** `swift test --filter "PitchShiftContract|DelayTests|DelayStability|DelayModulation|TypedParamsStress|ModulationGolden|GroovyDSP"`. Then re-record `pitch-default` and `pitch-down` from the failure messages (and only those two).
- [ ] **Step 6: Full suite:** `swift test` — PASS.
- [ ] **Step 7: Commit** (body says why the goldens moved)

```bash
git add Sources/GroovyDSP Sources/GroovyBox/DSP/PitchShiftDelay.swift Tests/GroovyBoxTests GroovyBox.xcodeproj
git commit -m "feat: in-tune PITCH delay in C++ (GroovyDSP ABI 9)"
# body: pitch-default / pitch-down goldens re-recorded: the PITCH engine
# was replaced (spec 2026-11-04), so its output changed by design.
```

---

### Task 3: The remaining Done-when tests

**Files:**
- Modify: `Tests/GroovyBoxTests/PitchShiftContractTests.swift`
- Modify: `Tests/GroovyBoxTests/DelayModulationTests.swift` (click sweeps for type 4)
- Modify: `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`

**Interfaces:**
- Consumes: `PitchShiftDelay.handleForTesting`, `gdsp_debug_pitchshift_stats`, `gdsp_debug_pitchshift_disable_search`, the Task 1 probes.

- [ ] **Step 1: Write the tests**
  - `shiftZeroIsPlainDelay`: `goldenProbeSignal()`, SHIFT 0, TIME 200 ms, FDBK 0, MIX 1, GRAIN 30 and 120: `out[n] == in[n - 8820]` within `1e-6` for every `n` in `8820..<count`, and `stats.searches == 0`.
  - `feedbackDecays` (arguments SHIFT -24, -12, 0, +7, +12, +24 x GRAIN 30, 120): TIME 20 ms, FDBK 0.95 (engine clamp; pass 0.99 to prove the clamp), FILTER 20000, MIX 1; input a 5 ms 220 Hz burst then silence. Reference: RMS of `[TIME, TIME + 10 ms)` after the burst start. Bound `T = 135 * dRead + Ge` with `dRead` and `Ge` from the plan review 5 ruling, computed before the run; RMS of every 10 ms window after `burstEnd + T` is >= 60 dB below the reference; output finite throughout. Print `T` next to the spec bound `135 * TIME + GRAIN`; if `T` is larger, report it to the controller.
  - `noJitterOnTones`: 440 Hz, SHIFT +7, +12, -12, GRAIN 60: `stats.maxAbsOffset <= 44100 / 440` (one period).
  - `tinyTimeIsSafe` (SHIFT +24, -24): TIME 1 ms, 220 Hz at 0.25: finite, `maxSampleJump` under the plan review 1 threshold after 0.5 s.
  - `hitAfterSilence`: 1 s silence then a unit impulse, SHIFT +12, TIME 250 ms: finite, echo energy in `[impulse + 200 ms, impulse + 400 ms)` > 1e-4.
  - `oneCallEqualsBlocks`: the same 3 s `goldenProbeSignal` + sine through two fresh instances, one `process` call against 512-frame blocks, SHIFT +7, GRAIN 60: outputs bit-identical.
  - `shiftReturnsToZeroIsPlain`: base SHIFT 0, `dlShift` offset 0.5 for the first second, then none; after `1 s + 2 * GRAIN` the output equals the input delayed by TIME within `1e-6`.
  - `pitchAt48k`: `probeFirstEcho(..., sr: 48000)` at 440 Hz, +12 and -12, GRAIN 60: within 5 cents and 1.5 dB.
  - `shortTimeStaysInTune` (SHIFT +12, +24, -24 x GRAIN 30, 120): TIME 10 ms, 440 Hz: within 5 cents, finite, `maxSampleJump < 1.5 * 2 * pi * 0.5 * f_out / 44100` after 0.5 s (plan review 1), `stats.clamps == 0`.
  - `searchMutantFails`: with `gdsp_debug_pitchshift_disable_search(h, 1)`, the contract grid must violate the ripple limit in at least one case (proves the ripple test bites on the new design).
  - `DelayModulationTests`: add `(4, .dlShift)`, `(4, .dlGrain)` to a new `pitchSweepNoClicks` (same body as `lineLengthNoClicks`'s non-waveguide branch, `maxSampleJump < clickThreshold`); `timeSweepNoClicks` already covers type 4. Add `pitchDrumSweepNoClicks` (`.dlShift`, `.dlGrain`, `.dlTime` on type 4): `goldenProbeSignal()` looped to 3 s, FDBK 0, MIX 1, `maxCurvatureSpikeRatio(tail) < k`, `k` calibrated in Step 3 (plan review 2).
  - `AudioThreadSafetyTests`: `pitchShiftTrackNoAlloc` — kick on every 4th step, delay type 4; render one step to warm; then 64 blocks of 256 frames, before each block (outside the count) toggle `dlShift` between 7 and -12 and `dlGrain` between 30 and 120 via `editKickFX`; `gdsp_malloc_counter_begin/end` around each `rig.render(frames: 256)` gives 0; output finite; at least one splice and one search happened (`stats.splices > 0`, `stats.searches > 0`, through the adopted effect's `handleForTesting`).
- [ ] **Step 2: Run, expect PASS:** `swift test --filter "PitchShiftContract|DelayModulation|AudioThreadSafety"`. Any FAIL is a DSP defect: fix `PitchShift.cpp`, never a limit.
- [ ] **Step 3: Prove the click and decay tests bite** (not committed): temporarily, with the search disabled (`gdsp_debug_pitchshift_disable_search`), (a) move the incoming head while its weight is 1 (place it at `phi = 0.5` instead of the wrap), confirm `pitchSweepNoClicks` and `pitchDrumSweepNoClicks` fail, and set the drum case's `k` from the shipped and mutant ratios (geometric mean, documented above the test); (b) let `fb` reach 1.05 and confirm `feedbackDecays` fails. Revert; note both results in the commit body.
- [ ] **Step 4: Full suite** `swift test`, then `swift test --filter AudioThreadSafetyTests` alone. PASS.
- [ ] **Step 5: Commit**

```bash
git add Tests/GroovyBoxTests
git commit -m "test: PITCH plain delay, decay, clicks, allocation, edge cases"
```

---

### Task 4: A/B WAV renders for the user's ear

**Files:**
- Create: `Tests/GroovyBoxTests/PitchShiftABRender.swift` (gated by `GROOVY_AB=1`, returns early otherwise)

**Interfaces:**
- Consumes: `LegacyPitchShiftDelay`, `PitchShiftDelay`, `SynthEngines.all` Swift reference engines' `render(sampleCount:sampleRate:params:)`.

- [ ] **Step 1: Write `@Test("A/B renders") func renderAB()`**. Sources (44.1 kHz mono, fed to L and R, each followed by 2 s of silence for tails):
  - `synth`: band-limited saw, 220 Hz, 20 harmonics `sin(2 pi k f t) / k`, 3 s, 10 ms fades, peak 0.5.
  - `bass`: 2 bars of 8th notes at 120 BPM, Hz `[55, 55, 65.41, 73.42, 82.41, 73.42, 65.41, 49.0]` repeated, each from the `KarplusStrong` engine (`defaultParams` plus `note_hz`), summed, peak 0.5.
  - `drums`: 2 bars at 120 BPM: kick (`PitchSweepDrum`) on 1, 5, 9, 13; snare (`DualOscNoise`) on 5, 13; hat (`MetallicPartials`) on every even 16th; default params; peak 0.5.
  - Grid: SHIFT +7 / +12 / -12 x GRAIN 30 / 60 / 120 x {old, new}; other params TIME 250 ms, FDBK 0.5, FILTER 12000, MIX 0.5; 512-frame blocks via `driveDelayEngineStereo`.
  - Write 24-bit stereo WAVs with `AVAudioFile` to `/Users/grandcru/Desktop/pitchshift-ab/<source>_shift<+7|+12|-12>_grain<30|60|120>_<old|new>.wav` (create the folder; outside the repo; 54 files), plus each dry source as `<source>_dry.wav`.
- [ ] **Step 2: Run:** `GROOVY_AB=1 swift test --filter PitchShiftABRender` — then `ls /Users/grandcru/Desktop/pitchshift-ab | wc -l` prints 57. Spot-check one new file: peak < 1, not silent.
- [ ] **Step 3: Commit** (the WAVs are not in the repo)

```bash
git add Tests/GroovyBoxTests/PitchShiftABRender.swift
git commit -m "test: opt-in A/B renders of the old and new PITCH delay"
```

The renders go on the batch hand-check list (`Check: hand`). If the reviewer or the user's ear later changes the DSP, re-render, re-run Tasks 2-3 tests and re-record the two goldens.

---

### Task 5: The bench case

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`

**Interfaces:**
- Consumes: `LegacyPitchShiftDelay`, `PitchShiftDelay`.

- [ ] **Step 1: Add `"Waveguide PITCH sends"`** to the `wholeCallbackCPU` arguments: as "Waveguide sends" with `sfx.delayType = 4` on all six tracks (default PITCH params); document it in the case comment block.
- [ ] **Step 2: Add `@Test("PITCH delay: C++ against the old Swift") func pitchShiftCppVsSwift()`** (gated by `GROOVY_BENCH`, user-interactive QoS as the other cases): six stereo instances of each class, default params (TIME 200 ms, SHIFT +7, GRAIN 60, FDBK 0.5, FILTER 12000, MIX 0.5), the same deterministic 512-frame input stream (`goldenProbeSignal`-style sine plus noise, regenerated in the bench file since the helpers live in the other target); 2 000 warm-up and 20 000 timed blocks, interleaved old / new per block; print `BENCH PITCH old mean / p99 / max ... | new mean / p99 / max ... | ratio ...` per block (the six instances start together, so they search in the same callback and the max shows that spike); also print the per-block p99 and max for the "Waveguide PITCH sends" case (already printed by `wholeCallbackCPU`); `#expect(newMean <= oldMean * 1.05)`. Repeat at GRAIN 20 (the UI minimum, most splices) and print it; the expectation applies to both.
- [ ] **Step 3: Run:** `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` — PASS; copy the "Waveguide sends", "Waveguide PITCH sends" and both PITCH ratio lines into the commit body. If the ratio fails: apply the search ruling's fallbacks in order, re-running Task 3 tests after each.
- [ ] **Step 4: Commit**

```bash
git add Tests/GroovyBoxBench/StreamingBenchmarkTests.swift
git commit -m "test: bench PITCH on all six tracks, C++ against old Swift"
```

---

### Task 6: Docs, release note and the gate

**Files:**
- Modify: `docs/engines/DELAY_EFFECTS.md` (section 4)
- Modify: `Sources/GroovyBox/Manual/Pages/DepthDelaysPage.swift` (PITCH: "How it works", GRAIN and TIME bullets), `Sources/GroovyBox/Manual/Pages/FXPage.swift` (PITCH row only if it now says something untrue)
- Modify: `Sources/GroovyBox/Models/ReleaseNotes.swift` (the DRAFT 0.8.0 build 3 entry, `changed`)
- Modify: `TODO.md`

- [ ] **Step 1: `DELAY_EFFECTS.md`**: as-built sync line (2026-11-04, C++), remove the KNOWN LIMITATION block, describe the algorithm (drifting heads at the exact ratio, shared equal-sum crossfade, correlation-placed grains, `L`, `S`, short-TIME rule, SHIFT 0, the loop-gain argument), the new signal chain, the files (`PitchShift.cpp`, adapter), the measured numbers (old vs new worst over the grid from Tasks 1 and 3), and fix the parameter table to the real UI ranges and defaults (`TrackFXUIState` and its clamps). LFO table: `dlGrain` continuous (complementary crossfade weights), `dlShift` stepped.
- [ ] **Step 2: Manual PITCH page**: rewrite "How it works" for users (heads read at the shifted speed; each new grain starts where it best lines up with the one fading out, so held notes stay in tune and steady; at very short TIME the grains get shorter so echoes stay on time; SHIFT 0 is a plain delay). GRAIN bullet: longer is smoother on held notes, shorter is tighter on drums. No internal names (`ManualCompletenessTests`, `ManualMarkdownTests` rules).
- [ ] **Step 3: Release note**, one line in `changed`: "The PITCH delay is now in tune: every echo is shifted by exactly SHIFT semitones, and held notes no longer warble." (no internal names, per the file's rules).
- [ ] **Step 4: `TODO.md`**: under v0.9 add "- [ ] Delete `LegacyPitchShiftDelay` (and its A/B, bench and legacy-numbers tests' use of it) once the user has signed off the PITCH A/B." Leave the Loop-queue tick to the loop.
- [ ] **Step 5: Run** `swift test --filter "Manual|ReleaseNotes"` — PASS.
- [ ] **Step 6: Commit**

```bash
git add docs/engines/DELAY_EFFECTS.md Sources/GroovyBox/Manual Sources/GroovyBox/Models/ReleaseNotes.swift TODO.md
git commit -m "docs: PITCH delay redesign in the engine doc, manual, notes"
```

- [ ] **Step 7: Gate** — run the `groovy-verify` skill with `BASE` = the branch this item started from, including step 6 (release bench, since `Sources/GroovyDSP` changed). Report `VERIFY: GREEN (<n> tests)` and the bench means for "Waveguide sends", "Waveguide PITCH sends" and the PITCH old / new ratios. Hand-check list for the batch: the 57 WAVs in `/Users/grandcru/Desktop/pitchshift-ab/`, and PITCH in the app with an LFO on SHIFT, GRAIN and TIME.
