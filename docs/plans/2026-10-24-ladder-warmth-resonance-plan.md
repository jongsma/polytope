# Ladder Warmth and Resonance Character Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the LADDER its own character at RES 15-20 and warmth at every RES: asymmetric stage outputs (even harmonics), an 8 Hz output high-pass, a k law that sings from RES 17, a breathing resonance that ducks into each hit and swells back, and a thermal pitch sag, without changing the SVF, CLIP or DIODE renders.

**Architecture:** C++ only in `Sources/GroovyDSP` (`Ladder.h`, `Ladder.cpp`, `Filter.h`, `Filter.cpp`, one test-only probe in `include/GroovyDSP.h`); tests in `Tests/GroovyBoxTests/LadderFilterTests.swift` (new bars), `ScreamFilterTests.swift` (two cross-model bars re-anchored), `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (two RES 20 ladder cases). Each task is listenable on its own with `swift run`.

**Tech Stack:** C++20 (`-std=c++20 -fno-exceptions -fno-rtti -ffp-contract=off`, `[[clang::nonblocking]]`), Swift Testing, the existing filter test helpers (`FilterTest`, `LadderFilterTests.calKick` / `calBass` / `primed` / `dftAmp`, `ScreamFilterTests.loop`, `PitchMeasure`, `fingerprint`).

**Spec:** `docs/plans/2026-10-24-ladder-warmth-resonance-design.md` (approved 2026-10-24; parts 1-6, CPU budget, Acceptance targets, Decisions on open questions); research `docs/plans/2026-10-24-ladder-warmth-resonance-research.md` (method section 1, diagnosis 2, prototype 7, harshness follow-up 9: the approved variant is `s_all`).

## Global Constraints

- Constants (spec parts 1-6): stage-output biases `{+0.15, -0.125, +0.10, -0.15}` in units of H on y1...y4, u symmetric; pivot `(padeTanh(x + b) - tanh b) / ((1 - tanh^2 b) x)`, `1 - tb x` for `|x| < 1e-4`, `padeTanh` the [7/6] Pade of `ladderPivot` clamped to +-1 beyond `|x| >= 4.9718`; output HP 8 Hz, one per side on the ladder engine's output sum at 2x, coefficient `1 - exp(-2 pi 8 / (2 sr))` per block; law top `4 + (kTopK - 4) t^0.8` over RES 16.5...20; breathing depth 0.15, `t = clamp((RES - 15) / 5, 0, 1)`, detector attack 5 ms, release 300 ms, smoother 15 ms, own per-side state, k_eff once per frame per side, BASS floor / shelf / bassK and the type gains from k_eff, exactly nothing below RES 15; thermal sag tau 0.3 s on `|u| / H`, `g *= 1 - 0.004 min(therm, 1)`, static part folded into `ladderPitchTrim`; `kMakeupRef` stays 1.75 (fallback 1.47 documented, not shipped).
- Decisions on open questions: THD cap at RES 2 stays 12 %; if the final constants cross it, the biases become `{+0.12, -0.10, +0.08, -0.12}` (never widen the cap). HP stays 8 Hz. Breathing depth and release are named listening constants.
- Hard bars that must keep holding (spec Acceptance targets): `ladderSmallSignal` 0.1 dB, `ladderResLaw`, `ladderRes15Peak` +22 dB, oscillation start RES 16...17.5, RES 20 level -16...-5 dBFS, pitch 5 cents to 2 kHz / 15 above on the settled tail, `ladderRes20HeldTone` +1 dB, `ladderKickBound` 2.0, `ladderPassbandCompression` (-0.7...-2.6 dB, 3...12 %), `ladderAliasDrive1` -28.2 dB, `ladderDriveRange` 2.5x, `ladderWeightVsSVF`, `ladderKickAttack`, `ladderBassHarmonics`, BASS bars, switching and handover bars (`modelSwitchWhileOscillating` dip above -3 dB), prime / chunk / zero allocation / hostile / NaN, `AudioThreadSafetyTests`, SVF pins (`bitIdentity`, `driveZeroPinned`), SCREAM pins (`screamBitIdentity` for CLIP and DIODE: `clipPin`, `diodePin`) unchanged in every task. `ladderBitIdentity` is re-recorded in Task 2 and Task 4 only, and each commit says so.
- C++ rules (CLAUDE.md): every audio-thread function `GDSP_NONBLOCKING`, out-of-line definitions repeat the marker; no allocation, locks or ObjC bridging on the audio thread (new state is POD inside `FilterChannel` / `LadderState`, allocated at create time); `-ffp-contract=off`; no saturator in the loop with slope above 1 (the new pivots have unity slope at 0, local slope peaking at 1/n (1.0145) at x = -b, and a describing-function gain at or below 1; the breathing only lowers k; the thermal term only lowers g; the make-up stays on the outputs). Nothing changes in Swift; the layer rule holds.
- Compatibility: no param keys, no `GDSPFilterParams` change, no preset or session format change; SVF, CLIP and DIODE renders bit-identical (their pins prove it in every task).
- Measurements live in Swift tests from now on (the research scratchpad is gone). Nobody claims to have listened; the user listens after each task with `swift run`.
- Commits: `feat:` / `fix:` / `test:` / `docs:`, first line under 70 characters, no emojis, ending with exactly `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01HiGG4KQyfgyzwJPQfmYSW3`. Branch `feat/audio-thread-safety` (stacked; merges with the filter work).

## Review Focus

1. A RES LFO sweeping a LADDER track across 14...20 on a kick loop: the breathing gates in at 15 and must not click or step the level. Pinned by `ladderBreathFadeSmooth` (Task 3).
2. A MODEL switch SVF or DIODE -> LADDER at RES 20 mid-loop with a cold breathing detector: no spike, no dropout beyond the handover bars. Pinned by `ladderBreathHandover` (Task 3).
3. A sub-heavy kick at FREQ 60-100, RES 2, BASS 1: the 8 Hz HP must not thin it. Pinned by `ladderHpLowEnd` (Task 2) and the re-run `ladderWeightVsSVF`.
4. Silence after a loop with the ring on: the asymmetry's rectified DC must not leave an offset or a thump on the LP taps, and the state stays finite. Pinned by `ladderOutputDc` (Task 2).
5. A full-scale hit at RES 20, BASS 1, DRIVE 1 with the breathing active (the master channel sees the whole mix): bounded and recovering. Pinned by the re-run `ladderKickBound` and `ladderLoudKickRing` (Task 3) and `ladderNaNInput` with the new state (Tasks 2-4).

---

### Task 0: Baseline figures (no code change)

**Files:** none modified; figures go into the spec's Results.

- [ ] **Step 1: Run** `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` twice and record mean / p99 / max for "Waveguide all filters", "Waveguide all ladders", "Waveguide ladders switching", "Waveguide all screams top", "Waveguide screams switching top".
- [ ] **Step 2: Run** `swift test --filter LadderFilterTests` and `swift test --filter ScreamFilterTests` green; note the current `ladderBitIdentity` pin (`3232674499150411838`), `clipPin` (`11840324233866048634`), `diodePin` (`16189696343920220047`), `driveZeroKickPin` (`15428883427178877890`).
- [ ] **Step 3: Record** both in the spec's Results under "Baseline" (no commit yet; it goes with Task 1's commit).

### Task 1: Law top t^0.8 (the ladder sings from RES 17)

**Files:**
- Modify: `Sources/GroovyDSP/Ladder.cpp` (`ladderFeedback`, the quadratic top: `return 4.0f + (kTopK - 4.0f) * t * t;`)
- Test: `Tests/GroovyBoxTests/LadderFilterTests.swift`

**Interfaces:**
- Produces: `ladderFeedback(res)` returns k = 4.20 / 4.57 / 5.0 at RES 17 / 18.5 / 20 (unchanged below 16.5 and at 20). `T.ladderK(res)` (the debug API `gdsp_debug_ladder_feedback`) reports it to tests.

- [ ] **Step 1: Write the failing tests** in `LadderFilterTests`:

```swift
@Test("the ladder sings from RES 17: the free ring after 3 s at 440 Hz is -24...-17 dBFS, RES 16.5 stays silent")
func ladderRes17Sings() {
    let silence = [Float](repeating: 0, count: 4 * T.sr)
    let y17 = T.render(silence, params: Self.lad(cutoff: 440, res: 17))
    let ring = rmsDb(Array(y17.suffix(T.sr)))
    #expect(ring >= -24 && ring <= -17, "RES 17 free ring \(ring) dBFS")        // research s_all: -20.5
    let y165 = T.render(silence, params: Self.lad(cutoff: 440, res: 16.5))
    #expect(rmsDb(Array(y165.suffix(T.sr))) < -60)                               // -116
    #expect(abs(T.ladderK(17) - 4.20) < 0.02 && abs(T.ladderK(18.5) - 4.57) < 0.02 && T.ladderK(20) == 5)
}

@Test("130 BPM kick loop, LP FREQ 150, RES 18.5: the ladder's ring before the next kick is within 2 dB of SVF 24's")
func ladderRing185VsSvf() {
    let x = ScreamFilterTests.loop(hat: false)                                    // kick-only, 16 beats + 4 silent
    let beat = ScreamFilterTests.beat
    func pre(_ p: GDSPFilterParams) -> Float {                                    // 20 ms before kick 10
        let y = Self.primed(x, p); return rmsDb(Array(y[(10 * beat - 882)..<(10 * beat)]))
    }
    let lad = pre(Self.lad(cutoff: 150, res: 18.5)), svf = pre(T.params(type: Self.lp, cutoff: 150, res: 18.5, slope: Self.s24))
    #expect(abs(lad - svf) <= 2, "ladder \(lad) dBFS vs SVF 24 \(svf)")       // research: -18.8 vs -18.1
}
```

- [ ] **Step 2: Run** `swift test --filter LadderFilterTests/ladderRes17Sings` and `.../ladderRing185VsSvf` -> FAIL (RES 17 ring about -31 dBFS; the loop ring -22.3 vs -18.1).
- [ ] **Step 3: Implement**: in `ladderFeedback`, replace `t * t` with `std::pow(t, 0.8f)` (per block, inside `sanitize`; `std::pow` is already used by `ladderLawK`). Update the comment: "k rises as t^0.8 above the oscillation point so the ring sings from RES 17 (research 2026-10-24 P3); RES 18.5 ring at the SVF 24's level".
- [ ] **Step 4: Run** `swift build`, `swift test --filter LadderFilterTests` (expect green including `ladderOscillationStart`, start 17.0; `ladderBitIdentity` unchanged: its schedule runs at RES 12), `swift test --filter ScreamFilterTests` (handover bars), `swift test --filter AudioThreadSafetyTests`, full `swift test`.
- [ ] **Step 5: Listen** (`swift run`): LADDER LP, FREQ 150, RES 17 and 18.5 on a kick loop against the SVF.
- [ ] **Step 6: Commit** `feat: ladder sings from RES 17: k rises as t^0.8 above 16.5` (body: baseline bench figures from Task 0; pins unchanged).

### Task 2: Asymmetric stage outputs, 8 Hz output high-pass

**Files:**
- Modify: `Sources/GroovyDSP/Ladder.h` (`ladderPivot` neighbourhood: add `padeTanh`, `asymPivot`; `LadderState`: `kBias[4]`, `kBiasTanh[4]`, `kBiasNorm[4]` constexpr, `tick` pass-2 pivot lines; doc comment "Saturation")
- Modify: `Sources/GroovyDSP/Filter.h` (`FilterChannel`: `double ladHp[2] = {0, 0};` state and `float hpCoef` is not state; `resetEngine(kEngineLadder)` clears it; `finite()` includes it; `seedTap` into the ladder sets `ladHp[s] = 0`)
- Modify: `Sources/GroovyDSP/Filter.cpp` (`gdsp_filter_process`: `const float ladHpCoef = 1.0f - float(std::exp(-2.0 * kPi * 8.0 / (2.0 * double(sr))));` per block into `TickCtx`; `tapsOne`: apply the HP to the ladder's output in the steady case and to the ladder taps' weighted sum in the fade path, at 2x)
- Test: `Tests/GroovyBoxTests/LadderFilterTests.swift`, `Tests/GroovyBoxTests/ScreamFilterTests.swift` (two re-anchored bars)

**Interfaces:**
- Produces: `inline double padeTanh(double x) GDSP_NONBLOCKING` and `inline double asymPivot(double x, double b, double tb, double n) GDSP_NONBLOCKING` in `gdsp` (Ladder.h); `LadderState::kBias[4] = {0.15, -0.125, 0.10, -0.15}`; the one-pole HP `inline double hpTick(double &s, double x, float a) GDSP_NONBLOCKING` (y = x - s; s += a (x - s); the TPT form is equally fine, choose one and document it) in Filter.h. Task 4 keeps the same `tick` call shape and adds one argument.

- [ ] **Step 1: Write the failing tests** in `LadderFilterTests` and re-anchor the two SCREAM bars:

```swift
@Test("asymmetric stages: the free RES 20 ring at 440 Hz has H2 in -50...-38 dB re H1 and H3 at most -45 dB")
func ladderRingH2() {
    let y = T.render([Float](repeating: 0, count: 4 * T.sr), params: Self.lad(cutoff: 440, res: 20))
    let t = y.suffix(T.sr)
    let f0 = PitchMeasure.fundamental(Array(t), sampleRate: T.sr, from: 0, count: t.count, minHz: 220, maxHz: 880)
    let h1 = Self.dftAmp(t, f0), h2 = 20 * log10(Self.dftAmp(t, 2 * f0) / h1), h3 = 20 * log10(Self.dftAmp(t, 3 * f0) / h1)
    #expect(h2 >= -50 && h2 <= -38, "ring H2 \(h2) dB")                        // research s_all: -44.7
    #expect(h3 <= -45, "ring H3 \(h3) dB")                                       // -51.3
}

// ladderPassbandCompression: replace `#expect(h2 < -60, ...)` by the design's window at RES 2 and keep H3 the largest:
//   #expect(h2 >= -35 && h2 <= -27, "RES \(res): passband H2 \(h2) dB")         // research: -31.0 at RES 2, -30.6 at RES 10
// and retitle the test ("... H3-led, H2 -35...-27 dB (asymmetric stages)").

@Test("the ladder's output carries no DC: free RES 20 ring on LP 24 and LP 12, |mean| under -60 dBFS")
func ladderOutputDc() {
    for slope in [Self.s24, Self.s12] {
        let y = T.render([Float](repeating: 0, count: 4 * T.sr), params: Self.lad(slope: slope, cutoff: 440, res: 20))
        let mean = y.suffix(T.sr).reduce(0, +) / Float(T.sr)
        #expect(abs(mean) < 0.001, "slope \(slope) DC \(mean)")                 // -38 dBFS before the HP
    }
}

@Test("the 8 Hz output HP costs under 0.3 dB at 40 Hz (re 100 Hz, LP 24 FREQ 1000 RES 2, 0 dBFS)")
func ladderHpLowEnd() {
    let p = Self.char(res: 2)
    let d = Self.levelDb(p, freq: 40, amp: 1) - Self.levelDb(p, freq: 100, amp: 1)
    #expect(d > -0.3 && d <= 0.05, "40 Hz re 100 Hz \(d) dB")                   // design: -0.17
}
```

In `ScreamFilterTests.clipVsLadder12Asymmetry`: the ladder is asymmetric by design now. Replace the two `<= -60` assertions by the ladder's windows (`pl` and `bl` in -40...-25 dB; record the measured values in the comment) and the two "CLIP 20 dB above" assertions by "CLIP's peak H2 at least 6 dB above the ladder's" (CLIP measured -29.4 at the peak; if the ladder's peak H2 at RES 10 lands above -35.4 the 6 dB margin fails: then record the measured gap and set the bar 2 dB under it, with the reason "ladder asymmetry by design, 2026-10-24"). Retitle. In `screamRoughness`: the THD ratio compares DIODE against the ladder; change `Self.thd` for the ratio to odd-order THD (H3 + H5 + H7 over H1) so the ladder's intended H2 does not count, keep `thdRatio` 1.1, and record the new ladder figure in the comment.

- [ ] **Step 2: Run** `swift test --filter LadderFilterTests/ladderRingH2`, `.../ladderOutputDc`, `.../ladderPassbandCompression` -> FAIL (H2 about -170 dB; DC passes trivially before the asymmetry exists, so `ladderOutputDc` is the regression guard, not a red test; `ladderHpLowEnd` passes before and after).
- [ ] **Step 3: Implement**:
  - `Ladder.h`: `padeTanh` (the `ladderPivot` polynomial times x, `x > 0 ? 1 : -1` beyond `x2 >= 24.718664566625915`); `asymPivot(x, b, tb, n)` per the Global Constraints; in `LadderState`, `static constexpr double kBias[4] = {0.15, -0.125, 0.10, -0.15};` plus `kBiasTanh[4]` and `kBiasNorm[4]` written out as literals computed once offline (`tanh(0.15) = 0.14888503362331800`, `tanh(0.125) = 0.12435300177159621`, `tanh(0.10) = 0.099667994624955819`; `n = 1 - tb^2`; the negative biases use `-tb`); pass 2 of `tick` evaluates `sig[1..4] = asymPivot(y_i * ih, kBias[i-1], kBiasTanh[i-1], kBiasNorm[i-1])` and keeps `sig[0] = tanhXdX(u * ih)`. Pass 1 keeps the previous sample's gains as today. Update the "Saturation" doc comment (the stages are mismatched pairs; u is symmetric; why: research 2026-10-24 P1 and 9.2 `s_symu`).
  - `Filter.h` / `Filter.cpp`: the HP per the Files list; in `tapsOne` steady path `return float(hpTick(c.ladHp[s], double(ladderSelect(...)), x.ladHpCoef));`, fade path the same on the ladder taps' sum before `y += ...`. Clear in `resetEngine`, include in `finite()`, zero in `seedTap` when the incoming tap's engine is the ladder.
- [ ] **Step 4: Run** `swift build`; `swift test --filter LadderFilterTests` -> all green except `ladderBitIdentity`; check the readings: `ladderSelfOscillation` pitch (expected about -0.5 cents at RES 20, inside 5), `ladderPassbandCompression` THD at RES 2 (expected 11.9 %; if above 12.0 % apply the bias fallback `{0.12, -0.10, 0.08, -0.12}` and re-run `ladderRingH2`, which must still read inside -50...-38), `ladderAliasDrive1` (expected -29.1, cap -28.2), `ladderWeightVsSVF`, `ladderKickAttack`, `ladderBassHarmonics`, `ladderRes20HeldTone`, `ladderKickBound`, `ladderSmallSignal`.
- [ ] **Step 5: Re-record `ladderBitIdentity`**: set `pinnedFingerprint` to the printed value, extend its comment ("re-pinned for the asymmetric stage outputs and the 8 Hz output HP, 2026-10-24 Task 2").
- [ ] **Step 6: Run** `swift test --filter ScreamFilterTests` (expect green with the two re-anchored bars; `screamBitIdentity` CLIP and DIODE pins unchanged), `swift test --filter FilterBankTests` (`bitIdentity`, `driveZeroPinned` unchanged), `swift test --filter AudioThreadSafetyTests`, full `swift test`.
- [ ] **Step 7: Listen**: the C2 bass and the kick at LP FREQ 100-200, RES 2 / 8 / 15 / 20 against the SVF and against Task 1's build; a sub-heavy kick at FREQ 60-100, RES 2 (Review Focus 3).
- [ ] **Step 8: Commit** `feat: ladder asymmetric stage pairs and 8 Hz output HP` (body: H2 figures, THD, the re-anchored SCREAM bars with measured values, "ladderBitIdentity re-recorded: <old> -> <new>; SVF, CLIP and DIODE pins unchanged").

### Task 3: Breathing resonance (per frame, gated above RES 15)

**Files:**
- Modify: `Sources/GroovyDSP/Filter.h` (`FilterChannel`: `struct LadderBreath { float env = 0, envS = 0; }; LadderBreath breath[2]; float kEffLast[2];` cleared in `resetEngine(kEngineLadder)`, in `finite()`; `TickCtx`: `LadderStep ls[2]` instead of `ls`, plus `bool breathes`)
- Modify: `Sources/GroovyDSP/Filter.cpp` (anonymous namespace constants `kBreathDepth = 0.15f`, `kBreathResStart = 15.0f`, `kBreathResSpan = 5.0f`, `kBreathAttackS = 0.005f`, `kBreathReleaseS = 0.3f`, `kBreathSmoothS = 0.015f`; `gdsp_filter_process`: per-block coefficients, `breathRuns = ladderOn-or-fading && (c.res > 15 || t.res > 15)`, and inside the side loop after `ve` / `vo`: detect, smooth, `kEff`, build `x.ls[s]`; `tapsOne`: use `x.ls[s]` in the steady and fade ladder cases and pass `x.ls[s].k` / `.bassK` to `ladderSelect`; `seedTap`: `ladM` from `c.kEffLast[s]`)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (test-only probe `void gdsp_debug_filter_bypass_ladder_breath(GDSPFilterBank *b, int32_t bypass);`), `Filter.cpp` (its definition; `GDSPFilterBank::breathBypassed`), Swift side only if the test wrapper needs a declaration (the C header is imported by the tests as `gdsp_debug_filter_bypass_diode_top` is)
- Test: `Tests/GroovyBoxTests/LadderFilterTests.swift`

**Interfaces:**
- Consumes: `ScreamFilterTests.loop(_:gain:hat:beats:tail:)`, `ScreamFilterTests.beat`, `LadderFilterTests.primed`, `dftAmp`.
- Produces: `gdsp_debug_filter_bypass_ladder_breath(bank, 1)` forces `kEff == k` (used by `ladderBreathOffBelow15` and `ladderBreathing`); `c.kEffLast[s]` for handovers; `TickCtx.ls[2]`, which Task 4 does not touch.

- [ ] **Step 1: Write the failing tests** in `LadderFilterTests` (the loop is kick-only, LP 24, FREQ 150, BASS 1, DRIVE 0, rendered primed in 32-frame blocks as `ScreamFilterTests.topRender` does, with the breath probe instead of the DIODE one):

```swift
/// 10 ms RMS of `y` ending `ms` milliseconds after the start of beat `b`.
static func ringAt(_ y: [Float], beat b: Int, ms: Int) -> Float {
    let end = b * ScreamFilterTests.beat + ms * T.sr / 1000
    return rmsDb(Array(y[(end - 441)..<end]))
}

@Test("breathing at RES 20: the ring 300 ms after kick 9 is at least 3 dB under the ring before kick 10, which is within 2 dB of the free ring")
func ladderBreathing() {
    let p = Self.lad(cutoff: 150, res: 20)
    let y = Self.primed(ScreamFilterTests.loop(hat: false), p)
    let mid = Self.ringAt(y, beat: 8, ms: 300), pre = Self.ringAt(y, beat: 9, ms: ScreamFilterTests.beat * 1000 / T.sr - 20)
    #expect(mid <= pre - 3, "ring at 300 ms \(mid) dBFS vs before the next kick \(pre)")           // research s_all: -18 vs -14.0
    let free = rmsDb(Array(T.render([Float](repeating: 0, count: 4 * T.sr), params: p).suffix(T.sr / 2)))
    #expect(abs(pre - free) <= 2, "ring before the next kick \(pre) vs free ring \(free)")          // -14.0 vs -12.5
    #expect((y.map { abs($0) }.max() ?? 0) < Self.kickBar)
}

@Test("breathing contributes exactly nothing below RES 15 (bit-equal to the bypassed breathing at RES 14.9)")
func ladderBreathOffBelow15() {
    let p = Self.lad(cutoff: 150, res: 14.9)
    let x = ScreamFilterTests.loop(hat: false, beats: 4, tail: 1)
    let on = Self.primed(x, p), off = Self.primedBreathBypassed(x, p)               // helper: FilterBank + gdsp_debug_filter_bypass_ladder_breath(handle, 1) + prime
    #expect(on == off)
}

@Test("a RES triangle 14...20 per block on the kick loop does not click (curvature within 3x the steady RES 20)")
func ladderBreathFadeSmooth() { /* mirror ScreamFilterTests.diodeTopFadeSmooth with Self.lad(cutoff: 150, res:) and the 14...20 triangle; bar 3x */ }

@Test("SVF 24 and DIODE -> LADDER at RES 20 mid-loop: peak within 1 dB of the steady ladder, no dropout under -3 dB of the steady ring")
func ladderBreathHandover() { /* mirror ScreamFilterTests.diodeTopHandover: switch MODEL on beat 9; compare the 10 ms ring 150 ms after the switch and the peak against the steady ladder render */ }

@Test("ring x body intermodulation at the kick's pitch stays at the shipped ladder's level: +52 Hz sideband at most -22 dB re the ring (RES 20)")
func ladderRingSideband() {
    let y = Self.primed(ScreamFilterTests.loop(hat: false), Self.lad(cutoff: 150, res: 20))
    let b = ScreamFilterTests.beat, w = y[(8 * b + T.sr / 10)..<(8 * b + 2 * T.sr / 5)]          // 100...400 ms after kick 9
    let f0 = stride(from: 140.0, through: 160.0, by: 0.25).max { Self.dftAmp(w, $0) < Self.dftAmp(w, $1) }!
    let sb = 20 * log10(Self.dftAmp(w, f0 + 52) / Self.dftAmp(w, f0))
    #expect(sb <= -22, "+52 Hz sideband \(sb) dB re ring")                                          // research s_all: -24.4
}

@Test("the breathing leaves no broadband products: loop 2-5 kHz energy at RES 20 under -150 dBFS")
func ladderBreathClean() { /* Hann DFT energy of beats 8-9 over 2000...5000 Hz on a 1 Hz grid, 10 log10, bar < -150 (research: -159; the 1 ms-attack prototype read -131) */ }
```

- [ ] **Step 2: Run** `swift test --filter LadderFilterTests/ladderBreathing` -> FAIL (mid about -11.5 vs pre -12.7); `ladderBreathOffBelow15` fails to compile until the probe exists.
- [ ] **Step 3: Implement** per the Files list: detector per side per frame on `fmax(|ve|, |vo|)` of the drive output (one-pole attack / release in the linear domain as `DiodeTop::detect`), `envS += smooth (env - envS)`, `t = clamp((c.res - 15) / 5)`, `kEff = k (1 - kBreathDepth t fmin(envS, 1))` when `breathRuns && !breathBypassed`, else `kEff = k` and the two floats cleared; `x.ls[s] = {kEff, w b0 kEff, w (1 - b0) b kEff, kEff (b0 + (1 - b0) b), hLad}`; `c.kEffLast[s] = kEff`; `tapsOne` reads `x.ls[s]`; `seedTap` computes `ladM` with `c.kEffLast[s]`. Everything per frame; nothing new per 2x sample.
- [ ] **Step 4: Run** `swift build`; `swift test --filter LadderFilterTests` (expect green; `ladderBitIdentity` unchanged: RES 12 is below the gate; re-check `ladderKickBound` 0.66 / 0.68 harness figures, `ladderLoudKickRing`, `ladderRes20HeldTone` +0.03 / -1.20, `ladderSelfOscillation` unchanged: no input, env 0); `swift test --filter ScreamFilterTests` (DIODE top unaffected: own detector; handover bars); `swift test --filter FilterBankTests`; `swift test --filter AudioThreadSafetyTests`; full `swift test`.
- [ ] **Step 5: Listen**: kick loop at RES 15 / 17 / 18.5 / 20 (the duck and swell), a master LADDER above RES 15 on a full pattern (Decision 4), a RES LFO over 14...20.
- [ ] **Step 6: Commit** `feat: breathing ladder resonance above RES 15` (body: duck and swell figures, sideband, pins unchanged).

### Task 4: Thermal pitch sag and the pitch-trim re-fit

**Files:**
- Modify: `Sources/GroovyDSP/Ladder.h` (`LadderState`: `double therm = 0;`, `static constexpr double kThermCents = 0.004;` (the g factor `1 - 0.004 min(therm, 1)`), `tick(double xin0, double g0, double k, double h, double thermA)` with `g = g0 * ladderPitchTrim(k) * (1.0 - kThermCents * std::fmin(therm, 1.0))` and `therm += thermA * (std::fabs(u) * ih - therm)` after pass 2; `reset()` clears it, `finite()` includes it; `ladderPitchTrim`: new `kA`, `kB` from the fit and a comment with the five measured points)
- Modify: `Sources/GroovyDSP/Filter.h` (`seedTap` into the ladder: `n.reset()` already clears it), `Sources/GroovyDSP/Filter.cpp` (`thermA = 1.0 / (0.3 * 2.0 * double(sr))` per block into `TickCtx`; both `tick` call sites)
- Test: `Tests/GroovyBoxTests/LadderFilterTests.swift`

**Interfaces:**
- Consumes: `LadderState::tick` call shape from Task 2 / 3 plus the new `thermA` argument.
- Produces: `ladderPitchTrim(k)` re-fitted so the settled free ring is in tune; `LadderState::kThermCents`.

- [ ] **Step 1: Write the failing test**:

```swift
@Test("thermal sag: the RES 20 ring at 440 Hz starts 1...4 cents above the pitch it settles to after 3 s")
func ladderPitchSag() {
    let y = T.render([Float](repeating: 0, count: 4 * T.sr), params: Self.lad(cutoff: 440, res: 20))
    func pitch(_ from: Double, _ to: Double) -> Double {
        let a = Int(from * Double(T.sr)), n = Int((to - from) * Double(T.sr))
        return PitchMeasure.fundamental(y, sampleRate: T.sr, from: a, count: n, minHz: 220, maxHz: 880)
    }
    #expect(rmsDb(Array(y[(T.sr / 10)..<(T.sr / 5)])) > -40)                     // the ring is up by 100 ms (onset 0.03 s)
    let sag = T.cents(pitch(0.1, 0.2), pitch(3.0, 4.0))
    #expect(sag >= 1 && sag <= 4, "early pitch re settled \(sag) cents")        // research: +3.5
}
```

- [ ] **Step 2: Run** `swift test --filter LadderFilterTests/ladderPitchSag` -> FAIL (0.0 cents: the pitch is frozen).
- [ ] **Step 3: Implement the sag** per the Files list (trim untouched yet). Run `swift test --filter LadderFilterTests/ladderPitchSag` -> PASS; `ladderSelfOscillation` will now read about -3.8 cents at RES 20 (still inside 5) and `ladderOscillationStart` unchanged.
- [ ] **Step 4: Re-fit `ladderPitchTrim`**: add a temporary test (not committed) that sets nothing in C++ but prints, with the current trim, the settled cents at 440 Hz after 3 s of a 4 s render at RES 17 / 17.5 / 18 / 19 / 20 (`e = 0.20, 0.30, 0.39, 0.58, 1.0` with the Task 1 law: `e = k - 4`, read `T.ladderK`). Least-squares fit `residual(e) = A e + B e^2` to the printed cents, add `A` and `B` (cents) to the existing `11.5` and `-3.9` (the trim composes: new = old residual-corrected), set `kA`, `kB`, delete the temporary test. Re-run until every point is within 0.1 cents (the current fit's tolerance).
- [ ] **Step 5: Re-record `ladderBitIdentity`** (the sag runs at every RES: the RES 12 schedule changes); extend the pin comment ("thermal sag and re-fitted trim, 2026-10-24 Task 4").
- [ ] **Step 6: Run** `swift build`, `swift test --filter LadderFilterTests` (`ladderSelfOscillation` within 5 cents at 110 / 440 / 1760 and 15 at 7040 on the settled tail; `ladderRingH2`, `ladderBreathing`, `ladderRes17Sings` still inside), `swift test --filter ScreamFilterTests`, `swift test --filter FilterBankTests`, `swift test --filter AudioThreadSafetyTests`, full `swift test`.
- [ ] **Step 7: Listen**: the free ring at RES 20 after a quench (the sag), against Task 3's build.
- [ ] **Step 8: Commit** `feat: ladder thermal pitch sag, pitch trim re-fitted` (body: the five fit points and residuals; "ladderBitIdentity re-recorded: <old> -> <new>; SVF, CLIP and DIODE pins unchanged").

### Task 5: CPU bench and the 25 % gate

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (add `"Waveguide all ladders top"`, `"Waveguide ladders switching top"` to the `arguments` list; the existing `" top"` suffix handling sets RES 20 on every filter, nothing else to add)
- Possibly modify: `Sources/GroovyDSP/Filter.cpp` (only if the gate is missed; levers below)

- [ ] **Step 1: Add the two cases** and run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` twice. Record mean / p99 / max for every filter case.
- [ ] **Step 2: Compare** against Task 0: "Waveguide all filters" and "Waveguide all screams" / "screams switching" (SVF and SCREAM paths) within noise; "Waveguide all ladders" and "ladders switching" (RES 2: breathing gated off) within 0.5 point of Task 0; the two new RES 20 ladder cases under 25 % max in both runs. Expected ladder-channel cost about +10...12 % (spec CPU table).
- [ ] **Step 3: If a case misses the gate**, in this order, each followed by both bench runs and the full `swift test`: (a) confirm the breathing detector and `x.ls[s]` build run only when `breathRuns` (a RES 2 case must pay nothing); (b) hoist the per-side `LadderStep` to one shared step when `t == 0` for the frame; (c) replace the two per-side detectors by one on `fmax` of both sides when `left == right` for the frame (document the stereo caveat); (d) if "ladders switching top" alone misses by under one point with mean and p99 far under the gate, record it as the DIODE round's controller ruling did (a worst case beyond what the menus do) and stop. Never move DSP into Swift, never add per-2x-sample work.
- [ ] **Step 4: Run** `swift test --filter AudioThreadSafetyTests` and the full `swift test` (release bench does not run the unit suites).
- [ ] **Step 5: Commit** `test: RES 20 ladder bench cases for the breathing ladder` (body: all figures from both runs; or `perf: ...` if Step 3 changed code, with the lever named).

### Task 6: Docs and the listening checklist

**Files:**
- Modify: `docs/engines/FILTERS.md` ("Structure and nonlinearity": asymmetric stage outputs with the four biases, symmetric u, the Pade offset pivot, the 8 Hz output HP; remove "H2 is absent (the stages are symmetric)"; "RES -> k": the t^0.8 top with k 4.20 / 4.57 / 5.0; "Self-oscillation": new level and pitch figures, the RES 17 ring, the sag; new "Breathing resonance" paragraph (detector, depth, gating, k_eff and the BASS terms, master channel) and "Thermal pitch sag" paragraph; "Ladder tests" table with the new bars and re-recorded pins; "Ladder CPU" with the two new bench cases and both runs; Parameters unchanged)
- Modify: `docs/testing.md` (`LadderFilterTests` row: the new tests; `ScreamFilterTests` row: the re-anchored `clipVsLadder12Asymmetry` and `screamRoughness`; the bench cases)
- Modify: `docs/plans/2026-10-24-ladder-warmth-resonance-design.md` (Status `implemented 2026-10-xx (plan: ...)`, a Results section with every measured number from Tasks 1-5, deviations, pins before / after), `docs/plans/2026-10-24-ladder-warmth-resonance-research.md` (section 8: the renders and harness are gone with the scratchpad; the measurements live in `LadderFilterTests`)
- Modify: `docs/plans/2026-10-19-filter-character-research.md` (section 3.1 table: a one-line note that the "H2 below -60 dB" passband target and the frozen ring pitch are superseded by the 2026-10-24 design), `docs/plans/2026-10-21-ladder-fatness-diode-top-design.md` (one line under Results: the weight bars still hold under the 2026-10-24 design; the "nobody has listened" ladder follow-ups are superseded by the new listening checklist)
- Modify: `README.md` (the filter feature line, if it names the ladder's character), `TODO.md` (a `[x]` line "Filter: ladder warmth and resonance character (2026-10-24)" with the listening checklist below as open sub-items; close the 2026-10-21 ladder follow-ups it supersedes)

- [ ] **Step 1: Update** the docs with the numbers from the test runs and the benchmark; nobody claims to have listened.
- [ ] **Step 2: Listening checklist** (into `TODO.md` and the spec's Results, for the user, each against the SVF and against the pre-change build where it matters):
  - kick loop at LP FREQ 150, RES 15 / 17 / 18.5 / 20: singing from 17, the duck and swell at 18.5-20, ring level at 18.5;
  - C2 bass at RES 12-20: even harmonics, no roughness;
  - FREQ sweep 60-3000 Hz over the loop at RES 18.5;
  - snare at FREQ 1000 and hats at RES 17 (presence band);
  - a sub-heavy kick at FREQ 60-100, RES 2, BASS 1 (the 8 Hz HP; Decision 3);
  - a master-channel LADDER above RES 15 on a full pattern (Decision 4);
  - MODEL switches into and out of an oscillating LADDER at RES 20;
  - the make-up reference 1.75 against the documented fallback 1.47 if the ring feels loud (Decision 1), and the breathing depth / release (Decision 2);
  - DRIVE 1 on bright material (the alias cap, unchanged margin).
- [ ] **Step 3: Run** the full `swift test` once more (green), then **commit** `docs: ladder warmth and resonance results`.

---

## Self-review notes

- Spec coverage: part 1 -> Task 2; part 2 -> Task 2; part 3 -> Task 1; part 4 -> Task 3; part 5 -> Task 4; part 6 (make-up 1.75, fallback documented) -> Task 6 docs, no code; CPU budget -> Task 5 (+ Task 0 baseline); Compatibility -> pins checked in every task; every new bar in the spec's table has a test: ring H2 / H3 (`ladderRingH2`), passband H2 (`ladderPassbandCompression`), DC (`ladderOutputDc`), RES 17 ring (`ladderRes17Sings`), RES 18.5 ring vs SVF (`ladderRing185VsSvf`), breathing depth and recovery (`ladderBreathing`), nothing below 15 (`ladderBreathOffBelow15`), RES triangle (`ladderBreathFadeSmooth`), sideband (`ladderRingSideband`), 2-5 kHz (`ladderBreathClean`), pitch sag (`ladderPitchSag`), HP at 40 Hz (`ladderHpLowEnd`), bench (Task 5). The handover bar (`ladderBreathHandover`) covers Review Focus 2.
- Names used across tasks: `padeTanh`, `asymPivot`, `LadderState::kBias/kBiasTanh/kBiasNorm`, `FilterChannel::ladHp[2]`, `hpTick`, `TickCtx.ladHpCoef`, `LadderBreath`, `FilterChannel::breath[2]`, `kEffLast[2]`, `TickCtx.ls[2]`, `kBreathDepth/ResStart/ResSpan/AttackS/ReleaseS/SmoothS`, `gdsp_debug_filter_bypass_ladder_breath`, `LadderState::therm`, `kThermCents`, `tick(..., thermA)`; the test helpers `ringAt`, `primedBreathBypassed`.
- Risks: (1) `ladders switching top` may sit within a point of the 25 % gate (Task 5 Step 3 levers and the documented ruling); (2) the THD cap at RES 2 has 0.1 point of margin (bias fallback, Decision 5); (3) the two SCREAM cross-model bars change meaning (odd-order THD, H2 windows) and must be recorded as deviations; (4) the trim re-fit is a manual procedure with a deleted temporary test; its five points and residuals go into the commit body and the spec's Results so it can be repeated.
