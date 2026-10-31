# Filter MODEL Handovers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make MODEL / VOICE / SVF-SLOPE handovers phase-matched per tap, keep seeds into CLIP and DIODE on or under their own free ring (and under a ceiling below the oscillation point, where a kick body in the source's state blew the DIODE NOTCH up to +27.5 dBFS), and measure them with corrected bars, without changing any steady render.

**Architecture:** C++ only, in `FilterChannel::seedTap` (`Sources/GroovyDSP/Filter.h`) plus two pure helpers next to it; nothing per sample or per block. Tests in `Tests/GroovyBoxTests/ScreamFilterTests.swift` (the handover bars live there) and `LadderFilterTests.swift`; the bench unchanged. The bars are corrected first (Task 1) so A (Task 3) and B (Task 4) are measured against them; the loop blow-up bar (Task 2) is red against today's code.

**Tech Stack:** C++20 (`-std=c++20 -fno-exceptions -fno-rtti -ffp-contract=off`, `[[clang::nonblocking]]`), Swift Testing, the filter test helpers (`FilterTest.render` / `params`, `ScreamFilterTests.scr` / `loop` / `peak` / `dip`, `LadderFilterTests.handoverPeakDb`, `rmsDb`), the disabled diagnostic `FilterHandoverSweepTests` for records.

**Spec:** `docs/plans/2026-10-30-filter-handover-design.md` (approved 2026-10-30; What changes A / B / C, CPU budget, Acceptance targets, Decisions 1-6); research `docs/plans/2026-10-30-filter-handover-research.md` (phase table 3.2, free-ring table 3.3, blow-up 3.6, prototypes 6). The research's prototype diff (session scratch, `/tmp/handover-sweep/prototype.diff`, not in the repo) is reference only: every line here is written test-first.

## Global Constraints

- **Pins never move:** `bitIdentity`, `driveZeroPinned` (SVF), `ladderBitIdentity`, `clipPin`, `diodePin`. Every task runs `swift test --filter "FilterBankTests|LadderFilterTests|ScreamFilterTests"` and the pins must read unchanged; a moved pin means the change touched a steady path and is a bug, never a re-record.
- **Seed-time only:** all new code runs inside `FilterChannel::seedTap` (and helpers it calls), once per side per engine change. Nothing new in `tapsOne`, `gdsp_filter_process`'s frame loop, `mixWeights` or `advanceFades`. The fade stays raised-cosine equal-gain, `kEngineFade` 192, `kFade` 192.
- **C++ rules (CLAUDE.md):** every new function `GDSP_NONBLOCKING`; no allocation, locks or ObjC bridging (constants and arithmetic only: `std::cos`, `std::sin`, `std::atan2`, `std::sqrt`, `std::fmin`); `-ffp-contract=off`; nothing in Swift (the layer rule).
- **CPU gate:** 25 % max on the release bench; the RES 20 cases "screams switching top" (shipped 24.67 % max, documented spread 24.7-26.4) and "ladders switching top" (23.17 %) must read within the documented spread; "all ... top" cases within noise (research 6.2).
- **Spec constants:** phase table (design A; degrees): SVF LP 0 / HP 180 / BP +90; LADDER 24 LP 0 / HP 0 / BP 180; LADDER 12 LP +90 / HP -90 / BP 180; CLIP 12 LP 0 / BP +90 / HP `atan2(-c1 w0, -w0^2)` with `c1 = 2 - (1 - beta) k`, `w0 = sqrt(1 + beta k)`, `k = kClip`; CLIP 24 LP 0 / BP 180 / HP (CLIP 12 HP + 180); DIODE 24 LP 0 / BP 180 / HP `atan2(-3, w_r)` (-68.3); DIODE 12 LP `atan2(1.5 w_r, 1 - 0.5 w_r^2)` (+80.9) / HP `180 + atan2(5 w_r, 1 - w_r^2)` (274.1) / BP `90 + atan2(3 w_r, 1 - w_r^2)` (186.8), `w_r^2 = 10 / 7`; NOTCH 0 on every engine. Rotation: advance by `theta = phi_from - phi_to`: `lp' = lp cos theta + bp sin theta`, `bp' = bp cos theta - lp sin theta`. Free-ring caps (design B; RES 16.5 / 17 / 17.6 / 18.5 / 20): CLIP 0 / 0.076 / 0.170 / 0.328 / 0.662 in LP 12 output units (a CLIP 24 pair: / sqrt 2); DIODE 0 / 0.076 / 0.172 / 0.320 / 0.582 in y4 units; DIODE ceiling 0.1 below RES 16.5. The caps may be a table interpolated on RES or a fit in the engine's k, the implementer's choice, within 2 % of the table points.
- **Compatibility:** no param keys, no `GDSPFilterParams` change, no preset or session change; handovers at RES 10 and below untouched (amount 0).
- **Commits:** `test:` / `feat:` / `fix:` / `docs:`, first line under 70 characters, no emojis, ending with exactly `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01HiGG4KQyfgyzwJPQfmYSW3`. Branch `fix/filter-handovers`. Do not push.
- Nobody claims to have listened; the user listens after Task 4 and Task 6 with `swift run`.

## Review Focus

1. A MODEL change at RES 10 or below, and one into a tap whose phase table entry is 0, must be bit-identical to today (a zero pair rotated is zero; theta 0 is the identity up to the cos / sin of 0). Pinned in Task 3 (`handoverRotationIdentity`).
2. A seed into DIODE from a filter whose state holds a kick body, not a ring (RES 12-15 under a loop, FREQ 60): no burst. Pinned in Task 2 (`diodeSeedBlowUp`, red today) and Task 4.
3. A handover into CLIP 24 (pair at the clean section's output): the cap must be the LP 12 free ring / sqrt 2, or BP 24 into CLIP peaks +2.2 dB (research 6, the first-cut cap). Pinned in Task 4 (`clip24SeedCap`).
4. CLIP's HP phase depends on k; at the oscillation point c1 = 0 and the entry must read 180, at RES 20 156. Pinned in Task 3 (`clipHpTapPhase`).
5. A second engine change inside a running fade (the nested-fade retarget) still seeds from the loudest-weighted tap; the rotation uses that tap's phase, not `c.tap`'s. Pinned in Task 3 (`midFadeRetargetRotated`).

---

### Task 1: Corrected handover bars (C)

**Files:**
- Modify: `Tests/GroovyBoxTests/ScreamFilterTests.swift` (`dip(_:from:below:)` at line 835; `screamModelSwitchWhileOscillating` at 890; `clipHighFreqHandover`)
- Modify: `Tests/GroovyBoxTests/LadderFilterTests.swift` (`handoverPeakDb` at 449; `ladderNotchSeedCapBelowTop`)
- Modify: `docs/testing.md` (the two rows: the bar wording)

**Interfaces:**
- Produces: `ScreamFilterTests.dip(_ y: [Float], from start: Int, below ref: Float, window: Int = 441) -> Float` (window in samples; callers pass `max(441, Int(ceil(Float(T.sr) / freq)))`); `ScreamFilterTests.handoverBars(_ y: [Float], a: [Float], b: [Float], at: Int, freq: Float) -> (peakDb: Float, dipDb: Float, srcPreDb: Float)` with `peakDb` the post-switch peak over `max(larger steady peak, 0.1)` (-20 dBFS floor: NOTCH and BP residues are judged in absolute terms) and `dipDb` the period-windowed dip under `min(srcPreDb, dstEndDb)`, `srcPreDb` the source's RMS in the 0.5 s before the switch; a precondition that `|srcPreDb - srcEndDb| < 1` (the source is stationary) recorded as an `Issue` otherwise. Tasks 2-4 use it.

- [ ] **Step 1: Write the helper and the failing test** in `ScreamFilterTests`:

```swift
@Test("handover bars: period-long dip window, source level at the switch, -20 dBFS floor on the peak reference")
func handoverBarsHelper() {
    // A 60 Hz sine held steady: the 10 ms window reads up to -6 dB on its own, the period window 0.
    let x = renderSine(freq: 60, amp: 0.5, seconds: 6)
    let dip10 = Self.dip(x, from: 3 * T.sr, below: rmsDb(Array(x.suffix(T.sr / 2))))
    let dipP = Self.dip(x, from: 3 * T.sr, below: rmsDb(Array(x.suffix(T.sr / 2))), window: 735)
    #expect(dip10 < -3 && dipP > -0.5, "10 ms \(dip10), one period \(dipP)")
    // Two identical renders: bars read 0 / 0 and the source is stationary.
    let r = Self.handoverBars(x, a: x, b: x, at: 3 * T.sr, freq: 60)
    #expect(abs(r.peakDb) < 0.01 && abs(r.dipDb) < 0.5)
    // A peak reference under -20 dBFS is floored: a 0.03 steady and a 0.05 post-switch peak read 0 dB, not +4.4.
    let q = x.map { $0 * 0.06 }
    var z = q; for i in (3 * T.sr)..<z.count { z[i] *= 1.66 }
    #expect(Self.handoverBars(z, a: q, b: q, at: 3 * T.sr, freq: 60).peakDb <= 0.01)
}
```

- [ ] **Step 2: Run** `swift test --filter ScreamFilterTests/handoverBarsHelper` -> FAIL (no `window:` parameter, no `handoverBars`).
- [ ] **Step 3: Implement** `dip(..., window:)` and `handoverBars` in `ScreamFilterTests` (static; `handoverBars` computes the window as `max(441, Int((Float(T.sr) / freq).rounded(.up)))`, the peak reference `max(Self.peak(a[at...]), Self.peak(b[at...]), 0.1)`, the dip reference `min(rmsDb(a[(at - T.sr / 2)..<at]), rmsDb(b.suffix(T.sr / 2)))`).
- [ ] **Step 4: Switch the existing bars to it**: `screamModelSwitchWhileOscillating`, `clipHighFreqHandover`, `voiceSwitchWhileOscillating` (loop over the pairs unchanged; replace the inline peak / dip with `handoverBars`; bars stay `peakDb <= 1`, `dipDb > -3`, and `-6` where it was -6); `LadderFilterTests.handoverPeakDb` delegates to `handoverBars(...).peakDb`. Record in each test's comment the values before and after the change on the 440 Hz RES 20 grid (expected unchanged within 0.1 dB: every source there is stationary and the 10 ms window is 4.4 periods).
- [ ] **Step 5: Run** `swift test --filter "ScreamFilterTests|LadderFilterTests|FilterBankTests"` -> green, pins unchanged (no C++ touched).
- [ ] **Step 6: Commit** `test: handover bars on period windows and the source's level`.

### Task 2: The loop blow-up bar (red today)

**Files:**
- Modify: `Tests/GroovyBoxTests/ScreamFilterTests.swift` (after `clipHighFreqHandover`)

**Interfaces:**
- Consumes: `ScreamFilterTests.loop(hat:beats:tail:)`, `handoverBars` (Task 1).
- Produces: `diodeSeedBlowUp` (the bar Task 4 turns green), `loopHandoverSchedule(_ pa: GDSPFilterParams, _ pb: GDSPFilterParams) -> (y: [Float], a: [Float], b: [Float])`: 6 s of the loop offset by 100 ms (`[Float](repeating: 0, count: T.sr / 10) + loop(hat: true, beats: 13, tail: 0)`, cut to 6 s), switched at block 258, so the switch lands 126 ms after a kick and 105 ms before the hat.

- [ ] **Step 1: Write the failing test**:

```swift
@Test("a seed into DIODE from a kick body (loop, FREQ 60, RES 12 / 15 / 17) never bursts: post-switch peak within 1.5 x the larger steady peak",
      arguments: [Float(12), Float(15), Float(17)])
func diodeSeedBlowUp(res: Float) {
    // Research 3.6: SVF 12 -> DIODE NOTCH 12 at 60 Hz RES 15 reached |y| 21.5 (+26.6 dBFS) for 15 ms;
    // the DIODE seed puts about 8 x the pair into its first stage and the NOTCH 12 mix sums the clipped stages.
    // Every source engine, both slopes, NOTCH and LP (the two mixes that burst): peak <= 1.5 x.
    for from in [T.params(type: Self.notch, cutoff: 60, res: res, slope: 0),
                 T.params(type: Self.notch, cutoff: 60, res: res, slope: 1),
                 Self.scr(Self.clip, type: Self.notch, slope: 0, cutoff: 60, res: res),
                 T.params(type: Self.notch, cutoff: 60, res: res, model: Self.ladder, slope: 0)] {
        for (type, slope) in [(Self.notch, Int32(0)), (Self.notch, Int32(1)), (Self.lp, Int32(0))] {
            var src = from; src.type = type; src.slope = slope
            let to = Self.scr(Self.diode, type: type, slope: slope, cutoff: 60, res: res)
            let (y, a, b) = Self.loopHandoverSchedule(src, to)
            let bound = 1.5 * max(Self.peak(a[(258 * 512)...]), Self.peak(b[(258 * 512)...]))
            let after = Self.peak(y[(258 * 512)...])
            #expect(after <= bound, "RES \(res) model \(src.model)/\(src.voice) -> DIODE type \(type) slope \(slope): peak \(after) vs \(bound)")
        }
    }
}
```

- [ ] **Step 2: Run** `swift test --filter ScreamFilterTests/diodeSeedBlowUp` -> FAIL at RES 15 and 17 (SVF -> DIODE NOTCH 12 about 21 / 24 against a bound near 1.5; CLIP -> DIODE NOTCH 12 about 9 / 11).
- [ ] **Step 3: Commit the red test** `test: loop blow-up bar on seeds into DIODE (red)` (the body names the measured peaks; the suite is allowed red for this one test until Task 4; say so in the commit).

### Task 3: Tap-phase-matched seeding (A)

**Files:**
- Modify: `Sources/GroovyDSP/Filter.h` (`FilterChannel`: new `double handoverTapPhase(int tap) const GDSP_NONBLOCKING` near `seedTap`; the rotation in `seedTap` after `lp *= amount; bp *= amount;` and before the per-engine writes)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (test-only probe `float gdsp_debug_filter_tap_phase(int32_t model, int32_t voice, int32_t slope, int32_t type, float res)`: degrees, through a throwaway `FilterChannel` with `kClip = screamFeedback(CLIP, res)`), `Sources/GroovyDSP/Filter.cpp` (its definition, unmarked: not an audio-thread function)
- Test: `Tests/GroovyBoxTests/ScreamFilterTests.swift`, `LadderFilterTests.swift`

**Interfaces:**
- Consumes: `tapEngine(int)`, `kEngine*`, `ClipState::kBeta`, `kClip` (`FilterChannel`), `filterTap(model, slope, type, voice)`.
- Produces: `handoverTapPhase(tap)` in radians per the Global Constraints table; `gdsp_debug_filter_tap_phase` for tests.

- [ ] **Step 1: Write the failing tests**:

```swift
// ScreamFilterTests
@Test("tap phases re the (lp, bp) pair: the linear prototypes' values, degrees")
func tapPhaseTable() {
    func ph(_ model: Int32, _ voice: Int32, _ slope: Int32, _ type: Int32, _ res: Float = 20) -> Double {
        Double(gdsp_debug_filter_tap_phase(model, voice, slope, type, res))
    }
    let svf = Int32(0), lad = Self.ladder, scr = Self.scream
    #expect(ph(svf, 0, 1, Self.hp) == 180 && ph(svf, 0, 0, Self.bp) == 90 && ph(svf, 0, 0, Self.lp) == 0)
    #expect(ph(lad, 0, 1, Self.hp) == 0 && ph(lad, 0, 0, Self.hp) == -90 && ph(lad, 0, 0, Self.lp) == 90 && ph(lad, 0, 1, Self.bp) == 180)
    #expect(abs(ph(scr, Self.diode, 1, Self.hp) - (-68.3)) < 0.1 && abs(ph(scr, Self.diode, 0, Self.lp) - 80.9) < 0.1)
    #expect(abs(ph(scr, Self.diode, 0, Self.hp) - 274.1) < 0.1 && abs(ph(scr, Self.diode, 0, Self.bp) - 186.8) < 0.1)
    #expect(ph(scr, Self.clip, 1, Self.bp) == 180 && ph(scr, Self.clip, 0, Self.bp) == 90)
    for m in [svf, lad, scr] { #expect(ph(m, 0, 1, Self.notch) == 0 && ph(m, 1, 0, Self.notch) == 0) }
}

@Test("CLIP's HP tap phase follows k: 180 at the oscillation point, about 156 at RES 20, CLIP 24 180 further")
func clipHpTapPhase() {
    let p165 = Double(gdsp_debug_filter_tap_phase(Self.scream, Self.clip, 0, Self.hp, 16.5))
    let p20 = Double(gdsp_debug_filter_tap_phase(Self.scream, Self.clip, 0, Self.hp, 20))
    let p20_24 = Double(gdsp_debug_filter_tap_phase(Self.scream, Self.clip, 1, Self.hp, 20))
    #expect(abs(p165 - 180) < 0.5 && abs(p20 - 156.3) < 1 && abs(((p20_24 - p20 - 180) + 540).truncatingRemainder(dividingBy: 360) - 180) < 0.5)
}

@Test("LADDER -> SVF HP 24 at 110 Hz RES 20 (a 180 degree handover) no longer passes through a null")
func hp24PhaseMatchedHandover() {
    // Research 3.2 / 6: dip -3.53 dB shipped, -1.81 with the rotation (10 ms window); period window -2.63 -> -1.87 at 60 Hz.
    let silence = [Float](repeating: 0, count: 6 * T.sr)
    let a = T.params(type: Self.hp, cutoff: 110, res: 20, model: Self.ladder, slope: 1)
    let b = T.params(type: Self.hp, cutoff: 110, res: 20, slope: 1)
    let sa = T.render(silence, params: a), sb = T.render(silence, params: b)
    let y = T.render(silence, params: a, schedule: { k in k < 258 ? a : b })
    let r = Self.handoverBars(y, a: sa, b: sb, at: 258 * 512, freq: 110)
    #expect(r.dipDb > -2.5 && r.peakDb <= 1, "dip \(r.dipDb) peak \(r.peakDb)")
}

@Test("SVF -> LADDER LP 12 at 440 Hz RES 20 (a quarter-period handover) dips within 1 dB")
func lp12PhaseMatchedHandover() {
    // Shipped -2.02 dB (FILTERS.md), with the rotation -0.10.
    ... same shape as above with T.params(type: lp, 440, 20, slope: 0) -> ladder LP 12; #expect(r.dipDb > -1)
}

@Test("a rotation by a zero angle or of a zero pair changes nothing: SVF 12 -> LADDER LP 24 at RES 20 and every pair at RES 10 are bit-identical to the unrotated seed")
func handoverRotationIdentity() {
    // Pin the two renders' fingerprints before the change (Step 2 records them in the test) and assert equality after.
    ...
}

@Test("a second MODEL change inside a running fade seeds from the loudest-weighted tap's phase")
func midFadeRetargetRotated() {
    // SVF HP 24 -> LADDER HP 24 -> CLIP HP 24 at RES 20, 440 Hz, the second change 96 samples after the first (32-frame blocks):
    // the bars of Task 1 hold (peak <= 1, dip > -3) and the output is finite.
    ...
}
```

- [ ] **Step 2: Run** `swift test --filter "ScreamFilterTests/tapPhaseTable"` -> FAIL (probe missing); `hp24PhaseMatchedHandover` -> FAIL (dip about -3.5); `lp12PhaseMatchedHandover` -> FAIL (-2.02). Record the current fingerprints for `handoverRotationIdentity` (the SVF 12 -> LADDER LP 24 render at RES 20, and SVF -> CLIP at RES 10) in the test before the C++ changes.
- [ ] **Step 3: Implement** `handoverTapPhase` (a `switch` on `tapEngine(t)`, `t & 3`, `(t >> 2) & 1`; constants in radians; CLIP reads `kClip`), the rotation block in `seedTap` (`const double th = handoverTapPhase(from) - handoverTapPhase(t); const double c = std::cos(th), sn = std::sin(th); lp' / bp'` as the Global Constraints; skip the trig when `th == 0.0` so the identity cases stay bit-identical), and the probe.
- [ ] **Step 4: Run** `swift test --filter "ScreamFilterTests|LadderFilterTests|FilterBankTests|FilterIntegrationTests"` -> green, pins unchanged; `screamModelSwitchWhileOscillating` worst about +0.75 / -0.10 (record in its comment); `ladderHpSeededOnHandover`, `ladderNotchSeedCapBelowTop`, `ladderHpSeededHandoverKick` green; `swift test --filter AudioThreadSafetyTests`; full `swift test` (Task 2's test still red, expected).
- [ ] **Step 5: Commit** `feat: tap-phase-matched filter handover seeds` (body: the measured dips before / after, "pins unchanged").

### Task 4: Free-ring caps for CLIP and DIODE, the DIODE ceiling (B)

**Files:**
- Modify: `Sources/GroovyDSP/Scream.h` (`double clipFreeRing(float res) GDSP_NONBLOCKING`, `double diodeFreeRing(float res) GDSP_NONBLOCKING`: 0 at and below RES 16.5, the table points, the implementer's interpolation or fit; declared here next to `screamFeedback`, defined in `Scream.cpp` with the marker repeated)
- Modify: `Sources/GroovyDSP/Filter.h` (`seedTap`: after the rotation, the cap block for `te == kEngineClip` (`clipFreeRing(res)`, times `kInvSqrt2` for a 24 dB tap) and `te == kEngineDiode` (`diodeFreeRing(res)`); then for DIODE and `res < 16.5f` the ceiling 0.1)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (test-only `float gdsp_debug_scream_free_ring(int32_t voice, float res)`), `Scream.cpp` (definition)
- Test: `Tests/GroovyBoxTests/ScreamFilterTests.swift`

**Interfaces:**
- Consumes: Task 3's rotation (the cap follows it, phase kept); `res` (`FilterChannel::res`, the landed RES).
- Produces: `clipFreeRing` / `diodeFreeRing`, the probe; `diodeSeedBlowUp` (Task 2) green.

- [ ] **Step 1: Write the failing tests**:

```swift
@Test("CLIP and DIODE free-ring tables: 0 at RES 16.5, the measured points within 2 %, monotone")
func screamFreeRingTable() {
    let clip: [(Float, Float)] = [(16.5, 0), (17, 0.076), (17.6, 0.170), (18.5, 0.328), (20, 0.662)]
    let dio: [(Float, Float)] = [(16.5, 0), (17, 0.076), (17.6, 0.172), (18.5, 0.320), (20, 0.582)]
    for (r, v) in clip { #expect(abs(gdsp_debug_scream_free_ring(Self.clip, r) - v) <= 0.02 * max(v, 0.05)) }
    for (r, v) in dio { #expect(abs(gdsp_debug_scream_free_ring(Self.diode, r) - v) <= 0.02 * max(v, 0.05)) }
    #expect(gdsp_debug_scream_free_ring(Self.clip, 12) == 0 && gdsp_debug_scream_free_ring(Self.diode, 16.5) == 0)
}

@Test("a handover from a louder engine into DIODE at RES 17 starts at the DIODE's own ring: HP 12 / 24 and NOTCH 12 / 24 at 110 Hz within +1 dB",
      arguments: [(hp, Int32(0)), (hp, Int32(1)), (notch, Int32(0)), (notch, Int32(1))])
func diodeSeedCapped(type: Int32, slope: Int32) {
    // Research 3.3 / 6: LADDER -> DIODE HP 12 +3.90 dB -> +0.02; NOTCH 12 +21.4 -> +0.00 (the NOTCH reference floored at -20 dBFS by Task 1's bars).
    let silence = [Float](repeating: 0, count: 6 * T.sr)
    let a = T.params(type: type, cutoff: 110, res: 17, model: Self.ladder, slope: slope)
    let b = Self.scr(Self.diode, type: type, slope: slope, cutoff: 110, res: 17)
    let r = Self.handoverBars(T.render(silence, params: a, schedule: { k in k < 258 ? a : b }),
                              a: T.render(silence, params: a), b: T.render(silence, params: b), at: 258 * 512, freq: 110)
    #expect(r.peakDb <= 1, "type \(type) slope \(slope): peak \(r.peakDb)")
}

@Test("a CLIP 24 pair is capped at the clean section's level: DIODE -> CLIP BP 24 and LADDER -> CLIP BP 24 at 110 Hz RES 17 peak within +1 dB")
func clip24SeedCap() {
    // Research 6: +2.16 / +1.6 dB with the cap at the LP 12 ring, -0.18 / under 0 with / sqrt 2.
    ...
}
```

- [ ] **Step 2: Run** the three -> FAIL (`screamFreeRingTable`: probe missing; `diodeSeedCapped` HP 12 +3.9, NOTCH 12 +21.4; `clip24SeedCap` +2.16); `diodeSeedBlowUp` still red.
- [ ] **Step 3: Implement** per the Files list. The ceiling: `if (te == kEngineDiode && res < 16.5f) { a = sqrt(lp^2 + bp^2); if (a > 0.1) scale to 0.1 }`.
- [ ] **Step 4: Run** `swift test --filter "ScreamFilterTests|LadderFilterTests|FilterBankTests|FilterIntegrationTests"` -> green including `diodeSeedBlowUp` (expect peaks 1.0-1.2 x, record), pins unchanged; `screamSwitchSmooth` / `modelSlopeSwitchSmooth` unchanged at RES 6 / 14 (the ceiling only binds above 0.1 in y4 units; record the curvature readings); `AudioThreadSafetyTests`; full `swift test` green.
- [ ] **Step 5: Run the diagnostic record** `GROOVY_HANDOVER_SWEEP=1 GROOVY_HANDOVER_WINPERIOD=1 swift test --filter FilterHandoverSweep` and summarise (stationary free-ring misses expected 37 of 1172, all NOTCH relaxation at RES 17-18.5 but two HP dips; loop blow-ups 0) in the commit body and the spec's Results.
- [ ] **Step 6: Listen** (`swift run`): the design's listening checks 1 and 3 (MODEL cycle on a free ring at RES 20, 110 Hz, each TYPE at 24 dB; the kick loop at FREQ 60, RES 15, DIODE NOTCH 12, SVF -> DIODE).
- [ ] **Step 7: Commit** `fix: cap seeds into CLIP and DIODE at their free ring` (body: the before / after figures, the blow-up gone, pins unchanged).

### Task 5: CPU bench

**Files:**
- None modified (the four RES 20 cases exist: "Waveguide all screams top", "Waveguide screams switching top", "Waveguide all ladders top", "Waveguide ladders switching top").

- [ ] **Step 1: Run** `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` twice; record mean / p99 / max of the four cases.
- [ ] **Step 2: Compare** with the research's shipped run (16.38 / 18.25 / 21.44, 16.52 / 21.17 / 24.67, 17.32 / 19.37 / 23.97, 15.16 / 20.22 / 23.17 %): means within 0.5 point, max within the documented spread (24.7-26.4 % on "screams switching top"). The change adds nothing per sample, so a mean shift above 0.5 point is a bug: look for the cap or rotation running outside `seedTap`.
- [ ] **Step 3: Record** both runs in the spec's Results (no commit of its own; goes with Task 6).

### Task 6: Docs and the listening checklist

**Files:**
- Modify: `docs/engines/FILTERS.md` (Switching: the phase table and the rotation rule; Seeding and clearing on switches: the CLIP / DIODE caps and the DIODE ceiling, next to the ladder's Seed cap paragraph; Tests: `screamModelSwitchWhileOscillating`'s new figures, the bar definitions (period windows, source level, -20 dBFS floor), `diodeSeedBlowUp`, `diodeSeedCapped`, `clip24SeedCap`, `hp24PhaseMatchedHandover`, `lp12PhaseMatchedHandover`; Ladder tests table row "Handover into LADDER HP 24" re-read)
- Modify: `docs/testing.md` (`ScreamFilterTests` row: the new tests and bars)
- Modify: `docs/plans/2026-10-30-filter-handover-design.md` (Status `implemented 2026-10-xx (plan: ...)`, a Results section: every measured figure from Tasks 1-5, pins before / after (unchanged), the diagnostic record), `docs/plans/2026-10-30-filter-handover-research.md` (section 8: the prototype diff is superseded by the implementation)
- Modify: `TODO.md` (close the three 2026-10-28 handover items and the research line with a `[x]` summary; keep open: the loop DIODE -> SVF HP 24 collapse at 110 Hz RES 17-17.6 (Decision 6), near-threshold NOTCH / HP relaxation after listening (Decision 4); the listening checklist below), `README.md` only if it names handover behaviour.

- [ ] **Step 1: Update** the docs with the measured numbers; nobody claims to have listened.
- [ ] **Step 2: Listening checklist** (into `TODO.md` and the spec's Results, for the user with `swift run`):
  - a MODEL cycle SVF -> LADDER -> CLIP -> DIODE -> SVF on a free ring at RES 20, FREQ 110, each TYPE at 24 dB: no tick on the HP 24 steps, no bump into DIODE;
  - the same at RES 17 on NOTCH: the DIODE and ladder NOTCH blooms (relaxation, Decision 4), on a bare track and under the loop;
  - the kick loop at FREQ 60, RES 15, DIODE NOTCH 12, switching SVF -> DIODE: no click;
  - DIODE -> SVF HP 24 at FREQ 110, RES 17.6 under the loop (Decision 6: the open collapse);
  - a MODEL switch at RES 12 on the loop (the ceiling must not dull the input-driven switch).
- [ ] **Step 3: Run** the full `swift test` once more (green), then **commit** `docs: filter handover results and listening checklist`.

---

## Self-review notes

- Spec coverage: A (Task 3), B caps and ceiling (Task 4), C bars (Task 1) with the loop blow-up bar (Task 2), CPU (Task 5), docs and listening (Task 6); Decisions 4-6 are recorded as open items in Task 6. Non-goals untouched.
- Step scan: the three `...` test bodies (`lp12PhaseMatchedHandover`, `handoverRotationIdentity`, `midFadeRetargetRotated`, `clip24SeedCap`) are determined by the neighbouring full test and the named pairs / bars; the implementer writes them in that shape.
- Type consistency: `handoverBars` (Task 1) is used by Tasks 3 and 4 with the same signature; `handoverTapPhase` (Task 3) and `clipFreeRing` / `diodeFreeRing` (Task 4) are named the same in Files, Interfaces and steps; the probes are `gdsp_debug_filter_tap_phase` and `gdsp_debug_scream_free_ring`.
- Review Focus: each line names its pinning test and task.
- Proportion: the plan is shorter than the design and carries signatures, bars and values, not bodies.
