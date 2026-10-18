# Track Filter Stage 1 (SVF) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the per-track and master RBJ biquad filter with a C++ nonlinear zero-delay-feedback state-variable filter (LP / HP / BP / NOTCH, DRIVE, per-sample ramps, 2x oversampling), give the master its own saved filter / crush / stutter state, and migrate old presets.

**Architecture:** A new C++ `GDSPFilterBank` (7 stereo channels: 6 tracks + master) in `GroovyDSP` processes audio in place; Swift passes each block's target cutoff (Hz), RES (knob value) and DRIVE, and C++ ramps to them per sample. `FXProcessor.process` calls it first in the per-track and master FX chain, live and in export. The FREQ knob becomes exponential, a new `ModTarget.filterDrive` makes DRIVE an LFO target, and the master view's filter / crush / stutter bind to their own `TrackFXUIState` saved in presets.

**Tech Stack:** C++20 (`Sources/GroovyDSP`, plain C API, `[[clang::nonblocking]]`), Swift 6, SwiftUI, Swift Testing, SwiftPM; xcodegen for the committed Xcode project.

**Spec:** `docs/plans/2026-10-17-track-filter-design.md` (approved 2026-10-17). Background and sources: `docs/plans/2026-10-17-filter-research.md`.

## Global Constraints

- No emojis anywhere (code, comments, docs, commit messages).
- "Polytope" in user-facing strings, "GroovyBox" in code. Never change the bundle id, the Application Support folder or the `.groovy` extension.
- C++ rules (CLAUDE.md): flags `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off` are already set for the target; every audio-thread function is marked `GDSP_NONBLOCKING` and an out-of-line definition repeats the marker; no allocation, locks or ObjC on the audio thread; all storage is allocated in `gdsp_filter_create`.
- Swift audio thread (`sequencerRender`, `FXProcessor.process`): no allocation, locks or ObjC bridging.
- Normalise before saturation: DRIVE changes character, not level.
- Old presets keep loading: `filterType` codes 0 LP, 1 HP, 2 BP stay; 3 NOTCH is new; `filterFreq` / `filterRes` keep units and ranges (20...20000 Hz, 0.5...20); new `filterDrive` decodes with default 0.
- RES knob display stays 0.5...20; the SVF maps it internally (Task 1).
- Master FX (filter, crush, stutter) are not LFO targets (unchanged).
- Fonts via `.font(.mono(...))`; tooltips via `.tooltip(_:)`.
- Commit prefixes `feat:` / `fix:` / `test:` / `docs:` / `refactor:` / `chore:`, first line under 70 characters, every commit message ending with exactly:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q
  ```
- Work on branch `feat/track-filter`. Do not push, do not merge.
- Verify with `swift build` and `swift test` (full suite about 10 s). Any task that adds a source file runs `xcodegen generate` and commits `GroovyBox.xcodeproj`.

## Rulings made while planning (record in the spec's Results)

1. **Self-oscillation needs a slightly negative damping.** A trapezoidal SVF at R = 0 is lossless and never grows from the dither, so RES 10...20 maps R from 0.05 to **-0.01** (spec said "to 0"); the in-loop nonlinear damping sets the oscillation level.
2. **Nonlinearity form.** The in-loop saturation is an amplitude-dependent damping, `k = 2R + 2 * kNlDamp * (1 - tanh(v1/H)/(v1/H))`, solved per sample with the previous sample's linearisation gain (fixed-pivot). At small signals it is the linear SVF; loud resonance gets more damping (compression, bounded self-oscillation, odd harmonics). The drive saturator runs after upsampling.
3. **Response reference.** The filter runs at 2x, so its linear response equals the RBJ biquad **evaluated at twice the sample rate** (both are bilinear transforms prewarped at the cutoff). Tests compare against that, not the 44.1 kHz RBJ (which cramps near Nyquist, research section 1 item 8).
4. **Small-signal level.** The small-signal response test uses -20 dBFS at Q 0.707 and 2, and -40 dBFS at Q 10 (at Q 10 a -20 dBFS sine at the cutoff drives the band state to about 0 dBFS, where compression is the intended behaviour).
5. **Export parity** is tested as chunk invariance (one long call equals 512-frame blocks, bit for bit), because export calls the same function on one long buffer; plus an exporter test that the filter is applied.
6. **YAGNI on primitives.** `OnePoleTPT` and a rational tanh (spec Architecture) arrive with the ladder in stage 2; stage 1 adds only `tanhXdX` and `Halfband2x` to `DSPCore.h`.
7. **Master halo.** Master-view knobs show no LFO halo (they showed the selected track's halo before).

## Review Focus

1. **Binding DRIVE to an LFO switches the filter on.** Assign-mode commit on `.filterDrive` must enable a bypassed filter, like FREQ / RES (`ModulationAssignState.enableTargetSection` keys on `group == .filter`, so `filterDrive.group` must be `.filter`, not the `default: .reverb`). Test in Task 2 (`driveBindingEnablesFilter`).
2. **Editing the master filter leaves the selected track alone.** Test in Task 4 (`masterEditLeavesTrack`).
3. **A 20 Hz cutoff at high RES decays cleanly** (no limit cycle, no denormal stall): after the input stops, the output falls to the dither floor. Test in Task 1 (`lowCutoffDecays`).
4. **Removing a FREQ modulation returns the cutoff** (the old stuck-coefficient bug), through the real `FXProcessor` path. Test in Task 3 (`noStuckCutoff`).
5. **Turning a self-oscillating filter off and on again starts clean** (no burst of old state). Test in Task 1 (`offOnStartsClean`).

---

## File Structure

| File | Change | Responsibility |
|---|---|---|
| `Sources/GroovyDSP/include/GroovyDSP.h` | Modify | filter C API, params struct, test probes, ABI 5 |
| `Sources/GroovyDSP/DSPCore.h` | Modify | `tanhXdX`, `Halfband2x` |
| `Sources/GroovyDSP/Filter.h`, `Filter.cpp` | Create | `GDSPFilterBank`, SVF, ramps, fades, drive |
| `Sources/GroovyDSP/GroovyDSP.cpp` | Modify | ABI version 5 |
| `Sources/GroovyBox/Sequencer/FilterBank.swift` | Create | Swift owner of the bank |
| `Sources/GroovyBox/Models/ParamCurve.swift` | Modify | exponential curve |
| `Sources/GroovyBox/Models/ModTarget.swift` | Modify | exponential FREQ, `filterDrive` |
| `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` | Modify | `filterDrive`, NOTCH clamp |
| `Sources/GroovyBox/Models/GroovyPreset.swift`, `ParamMigration.swift`, `SessionPersistence.swift` | Modify | `filterCurve` marker, FREQ binding conversion, `masterFX` |
| `Sources/GroovyBox/Sequencer/FXState.swift` | Modify | drop biquads, add drive, call the bank |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `SequencerEngine.swift`, `Export/AudioExporter.swift` | Modify | pass the bank |
| `Sources/GroovyBox/Sequencer/PatternView.swift`, `Views/FX/FXPanel.swift`, `Views/FX/TrackFXSections.swift`, `Views/FX/FXControls.swift` | Modify | master state, DRIVE knob, NOTCH |
| Tests (new): `FilterBankTests.swift`, `FilterParamsTests.swift`, `FilterIntegrationTests.swift`, `MasterFXStateTests.swift`, `Support/FilterTestSupport.swift` | Create | |
| Tests (modify): `FXTests.swift`, `ModOffsetTableTests.swift`, `ModTargetTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` | Modify | |
| Docs: `docs/engines/FILTERS.md` (create), `CLAUDE.md`, `README.md`, `TODO.md`, `docs/UI_GUIDELINES.md`, `docs/testing.md`, the spec | Modify | |

---

### Task 1: C++ filter bank (SVF, ramps, fades, drive, 2x halfband)

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/DSPCore.h`, `Sources/GroovyDSP/GroovyDSP.cpp`
- Create: `Sources/GroovyDSP/Filter.h`, `Sources/GroovyDSP/Filter.cpp`, `Sources/GroovyBox/Sequencer/FilterBank.swift`
- Test: `Tests/GroovyBoxTests/Support/FilterTestSupport.swift`, `Tests/GroovyBoxTests/FilterBankTests.swift` (create)
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `gdsp::Rng` (`DSPCore.h`, `bipolar()` returns a float in -1...1), `gdsp_alloc_counter_begin/end`, test helpers `renderSine`, `rmsDb`, `harmonicAmplitude`, `worstNonHarmonicFoldDb`, `fingerprint`, `maxCurvatureSpikeRatio` (`Tests/GroovyBoxTests/DSPProbeHelpers.swift`), `PitchMeasure.fundamental(_:sampleRate:from:count:minHz:maxHz:)`.
- Produces (C): `GDSPFilterParams { int32_t on, model, type; float cutoffHz, res, drive; }`, `GDSP_FILTER_CHANNELS` (= 7), `GDSP_FILTER_LP/HP/BP/NOTCH` (0/1/2/3), `gdsp_filter_create(int32_t sampleRate) -> GDSPFilterBank *`, `gdsp_filter_destroy`, `gdsp_filter_reset(bank, channel)`, `gdsp_filter_process(bank, channel, float *left, float *right, int32_t frames, const GDSPFilterParams *) GDSP_NONBLOCKING`, test probes `gdsp_debug_filter_disable_ramps(bank, int32_t)`, `gdsp_debug_halfband_up(const float *in, float *out2x, int32_t frames)`, `gdsp_debug_halfband_down(const float *in2x, float *out, int32_t frames)`.
- Produces (Swift): `final class FilterBank` with `static let masterChannel: Int` (6), `static let channelCount: Int` (7), `init(sampleRate: Int)`, `func process(channel: Int, left: inout [Float], right: inout [Float], count: Int, params: GDSPFilterParams)`, `func reset(channel: Int)`, `func resetAll()`, `let handle: OpaquePointer`.

- [ ] **Step 1: Write the test support file**

Create `Tests/GroovyBoxTests/Support/FilterTestSupport.swift`:

```swift
import Foundation
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the filter tests: render a mono signal through one
/// filter channel in 512-frame blocks, and the analytic RBJ biquad response.
enum FilterTest {
    static let sr = 44100

    static func params(on: Bool = true, type: Int32 = Int32(GDSP_FILTER_LP), cutoff: Float = 1000,
                       res: Float = 0.707, drive: Float = 0) -> GDSPFilterParams {
        GDSPFilterParams(on: on ? 1 : 0, model: 0, type: type, cutoffHz: cutoff, res: res, drive: drive)
    }

    /// Mono in, left channel out (right gets the same input). `schedule`
    /// returns the params for block `b`; the default holds `params`.
    static func render(_ input: [Float], params: GDSPFilterParams, block: Int = 512,
                       bank: FilterBank = FilterBank(sampleRate: sr), channel: Int = 0,
                       schedule: ((Int) -> GDSPFilterParams)? = nil) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        var l = [Float](repeating: 0, count: block)
        var r = [Float](repeating: 0, count: block)
        var start = 0, b = 0
        while start < input.count {
            let n = min(block, input.count - start)
            for i in 0..<n { l[i] = input[start + i]; r[i] = input[start + i] }
            bank.process(channel: channel, left: &l, right: &r, count: n, params: schedule?(b) ?? params)
            for i in 0..<n { out[start + i] = l[i] }
            start += n; b += 1
        }
        return out
    }

    /// Peak amplitude of the sine at integer `freq` Hz in the last half
    /// second of `x` (exact DFT bin: window 22050 samples, freq even).
    static func toneAmp(_ x: [Float], freq: Int) -> Float {
        let w = Array(x.suffix(22050))
        return harmonicAmplitude(signal: w, bin: freq * w.count / sr, fundamental: Float(freq), sr: Float(sr))
    }

    /// |H| in dB of the RBJ cookbook biquad (type 0 LP, 1 HP, 2 BP with
    /// constant 0 dB peak) at `f`, designed and evaluated at `rate`.
    static func rbjDb(type: Int, fc: Double, q: Double, f: Double, rate: Double) -> Double {
        let w0 = 2 * Double.pi * fc / rate
        let alpha = sin(w0) / (2 * q), c = cos(w0)
        let b: [Double]
        switch type {
        case 1: b = [(1 + c) / 2, -(1 + c), (1 + c) / 2]
        case 2: b = [alpha, 0, -alpha]
        default: b = [(1 - c) / 2, 1 - c, (1 - c) / 2]
        }
        let a = [1 + alpha, -2 * c, 1 - alpha]
        let w = 2 * Double.pi * f / rate
        func eval(_ k: [Double]) -> (Double, Double) {
            (k[0] + k[1] * cos(-w) + k[2] * cos(-2 * w), k[1] * sin(-w) + k[2] * sin(-2 * w))
        }
        let (nr, ni) = eval(b), (dr, di) = eval(a)
        return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }

    static func cents(_ measured: Double, _ expected: Double) -> Double {
        1200 * log2(measured / expected)
    }
}
```

- [ ] **Step 2: Write the failing tests**

Create `Tests/GroovyBoxTests/FilterBankTests.swift`:

```swift
import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The C++ filter bank (spec 2026-10-17-track-filter-design, stage 1 SVF).
@Suite("Filter bank")
struct FilterBankTests {
    typealias T = FilterTest
    static let lp = Int32(GDSP_FILTER_LP), hp = Int32(GDSP_FILTER_HP)
    static let bp = Int32(GDSP_FILTER_BP), notch = Int32(GDSP_FILTER_NOTCH)

    // MARK: - Halfband

    @Test("the 2x halfband round trip is flat to 16 kHz")
    func halfbandPassband() {
        for f in [100, 1000, 10000, 16000] {
            let x = renderSine(freq: Float(f), amp: 0.5, seconds: 1)
            var up = [Float](repeating: 0, count: x.count * 2)
            var down = [Float](repeating: 0, count: x.count)
            gdsp_debug_halfband_up(x, &up, Int32(x.count))
            gdsp_debug_halfband_down(up, &down, Int32(x.count))
            let db = 20 * log10(T.toneAmp(down, freq: f) / 0.5)
            #expect(abs(db) < 0.1, "\(f) Hz: \(db) dB")
        }
    }

    @Test("the decimator rejects 2x-rate content that would alias")
    func halfbandStopband() {
        let n = 44100
        for f in [28000.0, 33000.0, 40000.0] {
            var x2 = [Float](repeating: 0, count: 2 * n)
            for i in 0..<(2 * n) { x2[i] = 0.5 * Float(sin(2 * Double.pi * f * Double(i) / 88200)) }
            var down = [Float](repeating: 0, count: n)
            gdsp_debug_halfband_down(x2, &down, Int32(n))
            // A tone above 22.05 kHz at the 2x rate folds to 44.1 kHz - f
            // after decimation (16.1, 11.1 and 4.1 kHz: even, exact bins).
            let aliasHz = Int((44100 - f).rounded())
            let db = 20 * log10(max(T.toneAmp(down, freq: aliasHz), 1e-9) / 0.5)
            #expect(db < -60, "\(f) Hz at 2x: alias \(db) dB")
        }
    }

    // MARK: - Linear response

    @Test("small-signal response equals the RBJ biquad at 2x the rate", arguments: [
        (Int32(GDSP_FILTER_LP), 0.707, Float(0.1)), (Int32(GDSP_FILTER_LP), 2.0, Float(0.1)),
        (Int32(GDSP_FILTER_LP), 10.0, Float(0.01)),
        (Int32(GDSP_FILTER_HP), 0.707, Float(0.1)), (Int32(GDSP_FILTER_HP), 2.0, Float(0.1)),
        (Int32(GDSP_FILTER_HP), 10.0, Float(0.01)),
        (Int32(GDSP_FILTER_BP), 0.707, Float(0.1)), (Int32(GDSP_FILTER_BP), 2.0, Float(0.1)),
        (Int32(GDSP_FILTER_BP), 10.0, Float(0.01)),
    ])
    func smallSignal(type: Int32, q: Double, amp: Float) {
        let fc = 1000.0
        for f in [100, 1000, 2000, 8000] {
            let x = renderSine(freq: Float(f), amp: amp, seconds: 1)
            let y = T.render(x, params: T.params(type: type, cutoff: Float(fc), res: Float(q)))
            let got = Double(20 * log10(T.toneAmp(y, freq: f) / amp))
            let want = T.rbjDb(type: Int(type), fc: fc, q: q, f: Double(f), rate: 88200)
            guard want > -40 else { continue }
            #expect(abs(got - want) < 0.1, "type \(type) Q \(q) at \(f) Hz: \(got) vs \(want)")
        }
    }

    @Test("NOTCH removes the cutoff frequency")
    func notchDepth() {
        let x = renderSine(freq: 1000, amp: 0.1, seconds: 1)
        let y = T.render(x, params: T.params(type: Self.notch, cutoff: 1000, res: 2))
        #expect(20 * log10(T.toneAmp(y, freq: 1000) / 0.1) < -40)
    }

    // MARK: - Resonance

    @Test("RES 20 self-oscillates in tune at a stable level", arguments: [110.0, 440.0, 1760.0, 7040.0])
    func selfOscillation(freq: Double) {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let y = T.render(silence, params: T.params(type: Self.lp, cutoff: Float(freq), res: 20))
        let tail = Array(y.suffix(T.sr))
        let f0 = PitchMeasure.fundamental(tail, sampleRate: T.sr, from: 0, count: tail.count,
                                          minHz: freq / 2, maxHz: min(freq * 2, 20000))
        let tol = freq <= 2000 ? 5.0 : 15.0
        #expect(abs(T.cents(f0, freq)) <= tol, "\(freq) Hz: measured \(f0)")
        let last = rmsDb(Array(y.suffix(T.sr / 2)))
        let before = rmsDb(Array(y.suffix(T.sr).prefix(T.sr / 2)))
        #expect(abs(last - before) < 1, "\(freq) Hz level drifts: \(before) -> \(last)")
        #expect(last > -12 && last < -3, "\(freq) Hz level \(last) dBFS")
    }

    @Test("full-scale kick through RES 20 stays bounded")
    func resonanceBound() {
        var kick = [Float](repeating: 0, count: T.sr)
        var phase = 0.0
        for i in 0..<Int(0.3 * Double(T.sr)) {
            let t = Double(i) / Double(T.sr)
            phase += 2 * Double.pi * (50 + 100 * exp(-t * 20)) / Double(T.sr)
            kick[i] = Float(sin(phase) * exp(-t * 8))
        }
        let y = T.render(kick, params: T.params(type: Self.lp, cutoff: 100, res: 20))
        #expect(y.allSatisfy(\.isFinite))
        #expect((y.map { abs($0) }.max() ?? 0) < 2.0)
    }

    @Test("a 20 Hz cutoff at RES 10 decays to the dither floor")
    func lowCutoffDecays() {
        var x = [Float](repeating: 0, count: 3 * T.sr)
        var g = SplitMix(seed: 3)
        for i in 0..<T.sr / 2 { x[i] = Float(g.next() % 2001) / 2000 - 0.5 }
        let y = T.render(x, params: T.params(type: Self.lp, cutoff: 20, res: 10))
        #expect(y.allSatisfy(\.isFinite))
        #expect(rmsDb(Array(y.suffix(T.sr / 4))) < -90)
    }

    // MARK: - Drive

    @Test("DRIVE keeps the level and adds odd harmonics")
    func driveLevel() {
        let x = renderSine(freq: 100, amp: 0.25, seconds: 1)
        var lastH3: Float = -1
        let ref = rmsDb(Array(T.render(x, params: T.params(cutoff: 19000, drive: 0)).suffix(T.sr / 2)))
        for d in [Float(0), 0.25, 0.5, 0.75, 1] {
            let y = Array(T.render(x, params: T.params(cutoff: 19000, drive: d)).suffix(T.sr / 2))
            let peakDb = 20 * log10((y.map { abs($0) }.max() ?? 0) / 0.25)
            #expect(abs(peakDb) < 1, "drive \(d) peak \(peakDb) dB")
            let rel = rmsDb(y) - ref
            #expect(rel > -1 && rel < 3, "drive \(d) rms \(rel) dB")
            let h3 = T.toneAmp(y, freq: 300)
            #expect(h3 >= lastH3, "drive \(d) H3 \(h3) after \(lastH3)")
            lastH3 = h3
        }
    }

    @Test("DRIVE 1 on a 12 kHz tone keeps aliasing below -50 dB")
    func aliasFloor() {
        let x = renderSine(freq: 12000, amp: 0.25, seconds: 1)
        let y = T.render(x, params: T.params(type: Self.lp, cutoff: 19000, res: 10, drive: 1))
        #expect(worstNonHarmonicFoldDb(y, fundamental: 12000, sr: T.sr) < -50)
    }

    // MARK: - Modulation and switching

    @Test("cutoff steps every block glide instead of clicking")
    func modulationSmooth() {
        let x = renderSine(freq: 220, amp: 0.3, seconds: 2)
        let still = T.render(x, params: T.params(cutoff: 400, res: 4))
        let step: (Int) -> GDSPFilterParams = { b in T.params(cutoff: b % 2 == 0 ? 400 : 4000, res: 4) }
        let shipped = T.render(x, params: T.params(), schedule: step)
        let mutantBank = FilterBank(sampleRate: T.sr)
        gdsp_debug_filter_disable_ramps(mutantBank.handle, 1)
        let mutant = T.render(x, params: T.params(), bank: mutantBank, schedule: step)
        let base = maxCurvatureSpikeRatio(Array(still.dropFirst(T.sr / 4)))
        let s = maxCurvatureSpikeRatio(Array(shipped.dropFirst(T.sr / 4)))
        let m = maxCurvatureSpikeRatio(Array(mutant.dropFirst(T.sr / 4)))
        #expect(s <= 3 * base, "shipped \(s) vs unmodulated \(base)")
        #expect(s <= m, "ramps must not be worse than steps: \(s) vs \(m)")
    }

    @Test("TYPE and on / off switches on a ringing filter do not click")
    func switchesSmooth() {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 2)
        let still = T.render(x, params: T.params(type: Self.lp, cutoff: 800, res: 8))
        let types = [Self.lp, Self.bp, Self.hp, Self.notch]
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(on: (b / 7) % 3 != 2, type: types[(b / 3) % 4], cutoff: 800, res: 8)
        }
        let y = T.render(x, params: T.params(), schedule: sched)
        let base = maxCurvatureSpikeRatio(Array(still.dropFirst(T.sr / 4)))
        let s = maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4)))
        #expect(s <= 3 * base, "switched \(s) vs still \(base)")
    }

    @Test("turning a self-oscillating filter off and on starts clean")
    func offOnStartsClean() {
        let bank = FilterBank(sampleRate: T.sr)
        let silence = [Float](repeating: 0, count: 3 * T.sr)
        _ = T.render(silence, params: T.params(cutoff: 440, res: 20), bank: bank)
        _ = T.render([Float](repeating: 0, count: 2048), params: T.params(on: false, cutoff: 440, res: 20), bank: bank)
        let back = T.render([Float](repeating: 0, count: 512), params: T.params(cutoff: 440, res: 20), bank: bank)
        #expect(rmsDb(back) < -90, "old oscillation leaked back: \(rmsDb(back)) dB")
    }

    @Test("off is bit-transparent")
    func offIsTransparent() {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 0.5)
        let y = T.render(x, params: T.params(on: false, cutoff: 200, res: 15, drive: 1))
        #expect(y == x)
    }

    // MARK: - Robustness

    @Test("one long call equals 512-frame blocks bit for bit")
    func chunkInvariance() {
        var x = [Float](repeating: 0, count: T.sr)
        var g = SplitMix(seed: 7)
        for i in x.indices { x[i] = Float(g.next() % 2001) / 2000 - 0.5 }
        let p = T.params(type: Self.bp, cutoff: 1500, res: 12, drive: 0.6)
        let blocks = T.render(x, params: p)
        let whole = T.render(x, params: p, block: x.count)
        #expect(blocks == whole)
    }

    @Test("hostile params keep the output finite and bounded")
    func hostileParams() {
        let x = renderSine(freq: 200, amp: 0.8, seconds: 10)
        let bad: [Float] = [.nan, .infinity, -.infinity, 0, 1e9, -1e9]
        let sched: (Int) -> GDSPFilterParams = { b in
            GDSPFilterParams(on: 1, model: Int32(b % 5) - 1, type: Int32(b % 9) - 2,
                             cutoffHz: bad[b % 6], res: bad[(b + 1) % 6], drive: bad[(b + 2) % 6])
        }
        let y = T.render(x, params: T.params(), schedule: sched)
        #expect(y.allSatisfy(\.isFinite))
        #expect((y.map { abs($0) }.max() ?? 0) < 10)
    }

    @Test("the render path never allocates")
    func zeroAllocation() {
        let bank = FilterBank(sampleRate: T.sr)
        var l = [Float](repeating: 0.1, count: 512), r = l
        gdsp_alloc_counter_begin()
        for b in 0..<2000 {
            let p = GDSPFilterParams(on: b % 50 == 49 ? 0 : 1, model: 0, type: Int32(b / 20 % 4),
                                     cutoffHz: Float(100 + (b % 40) * 200), res: Float(0.5 + Double(b % 39) * 0.5),
                                     drive: Float(b % 11) / 10)
            bank.process(channel: b % FilterBank.channelCount, left: &l, right: &r, count: 512, params: p)
        }
        #expect(gdsp_alloc_counter_end() == 0)
    }

    @Test("a fixed render is pinned (catches accidental DSP changes)")
    func bitIdentity() {
        var x = [Float](repeating: 0, count: T.sr)
        var g = SplitMix(seed: 42)
        for i in x.indices { x[i] = Float(g.next() % 2001) / 2000 - 0.5 }
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(type: Self.bp, cutoff: Float(300 + b * 60), res: 12, drive: 0.5)
        }
        let y = T.render(x, params: T.params(), schedule: sched)
        #expect(fingerprint(y) == Self.pinnedFingerprint, "fingerprint \(fingerprint(y))")
    }
    /// Recorded from the first green run of this task; update only for an
    /// intended DSP change, and say so in the commit.
    static let pinnedFingerprint: UInt64 = 0
}

/// Deterministic test noise.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
```

Notes for the implementer:
- If `SplitMix` clashes with an existing test type, rename it `FilterTestNoise`.
- `bitIdentity`: run once, read the printed fingerprint from the failure message, set `pinnedFingerprint` to it, and re-run.

- [ ] **Step 3: Run the tests to verify they fail**

Run: `swift test --filter FilterBankTests`
Expected: build failure, "cannot find 'gdsp_debug_halfband_up' in scope", "cannot find type 'FilterBank' in scope".

- [ ] **Step 4: Add the C API**

In `Sources/GroovyDSP/include/GroovyDSP.h`, inside the `extern "C"` block after the existing render API, add:

```c
/* ---- Track / master filter bank (stage 1: SVF) ----
   One bank holds GDSP_FILTER_CHANNELS stereo channels: the tracks, then
   the master (index GDSP_MAX_TRACKS). The live callback and the offline
   exporter each own a bank. */
enum { GDSP_FILTER_CHANNELS = GDSP_MAX_TRACKS + 1 };
enum { GDSP_FILTER_MODEL_SVF = 0 };
enum { GDSP_FILTER_LP = 0, GDSP_FILTER_HP = 1, GDSP_FILTER_BP = 2, GDSP_FILTER_NOTCH = 3 };

/* Targets for one block. cutoffHz 20...20000 (clamped to 0.45 x the
   sample rate); res is the RES knob value 0.5...20 (each model maps it);
   drive 0...1. The filter ramps from the previous block's targets to
   these across the block. NaN / infinite / out-of-range values are
   clamped. */
typedef struct {
    int32_t on;
    int32_t model;
    int32_t type;
    float cutoffHz;
    float res;
    float drive;
} GDSPFilterParams;

typedef struct GDSPFilterBank GDSPFilterBank;

GDSPFilterBank *gdsp_filter_create(int32_t sampleRate);
void gdsp_filter_destroy(GDSPFilterBank *b);
/* Clears one channel's state (setup / export / tests; not the audio thread). */
void gdsp_filter_reset(GDSPFilterBank *b, int32_t channel);
/* Audio thread. In place, any frame count. */
void gdsp_filter_process(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                         int32_t frames, const GDSPFilterParams *params) GDSP_NONBLOCKING;

/* Test-only probes. */
void gdsp_debug_filter_disable_ramps(GDSPFilterBank *b, int32_t disable);
void gdsp_debug_halfband_up(const float *in, float *out2x, int32_t frames);
void gdsp_debug_halfband_down(const float *in2x, float *out, int32_t frames);
```

In `Sources/GroovyDSP/GroovyDSP.cpp`, change `return 4;` to `return 5;`. Update any test that pins the ABI version to 5 (search `gdsp_abi_version` in `Tests/`).

- [ ] **Step 5: Add the shared primitives**

In `Sources/GroovyDSP/DSPCore.h`, inside `namespace gdsp`, after `HighpassD`, add:

```cpp
/// tanh(x) / x, the gain a tanh applies at x (1 at 0). Used to linearise
/// a saturator around the previous sample's operating point
/// (fixed-pivot method, research 2.8).
inline double tanhXdX(double x) GDSP_NONBLOCKING {
    if (std::fabs(x) < 1e-4) { return 1.0 - x * x / 3.0; }
    return std::tanh(x) / x;
}

/// 2x polyphase IIR halfband (two chains of four first-order allpasses at
/// the base rate; Niemitalo's coefficients). Minimum-phase, so it can wrap
/// a whole nonlinear filter without a long delay. `up` turns one base-rate
/// sample into two; `down` turns two back into one.
struct Halfband2x {
    static constexpr int kOrder = 4;
    static constexpr float kA[kOrder] = {0.6923878f, 0.9360654322959f, 0.9882295226860f, 0.9987488452737f};
    static constexpr float kB[kOrder] = {0.4021921162426f, 0.8561710882420f, 0.9722909545651f, 0.9952884791278f};

    struct Chain {
        float x1[kOrder] = {}, y1[kOrder] = {};
        float process(float x, const float *a) GDSP_NONBLOCKING {
            for (int i = 0; i < kOrder; ++i) {
                const float y = a[i] * (x - y1[i]) + x1[i];
                x1[i] = x;
                y1[i] = y;
                x = y;
            }
            return x;
        }
        void reset() GDSP_NONBLOCKING {
            for (int i = 0; i < kOrder; ++i) { x1[i] = 0; y1[i] = 0; }
        }
    };

    Chain upA, upB, downA, downB;
    float downPrevOdd = 0;

    /// H(z) = (A(z^2) + z^-1 B(z^2)) / 2 on a zero-stuffed input, times 2.
    void up(float x, float &even, float &odd) GDSP_NONBLOCKING {
        even = upA.process(x, kA);
        odd = upB.process(x, kB);
    }
    /// The same H(z), keeping every other output.
    float down(float even, float odd) GDSP_NONBLOCKING {
        const float y = 0.5f * (downA.process(even, kA) + downB.process(downPrevOdd, kB));
        downPrevOdd = odd;
        return y;
    }
    void reset() GDSP_NONBLOCKING {
        upA.reset(); upB.reset(); downA.reset(); downB.reset();
        downPrevOdd = 0;
    }
};
```

If the halfband tests fail, first try swapping `kA` and `kB` between the two chains (both in `up` and `down`); if they still fail, the coefficients are wrong: stop and report (do not loosen the thresholds).

- [ ] **Step 6: Write the filter**

Create `Sources/GroovyDSP/Filter.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

/// Nonlinear trapezoidal (zero-delay-feedback) state-variable filter, one
/// channel at the oversampled rate. Damping k = 2R plus an amplitude-
/// dependent term, linearised with the previous sample's band output, so
/// loud resonance compresses and self-oscillation settles at a stable
/// level (plan ruling 2). Double state for low cutoffs (research item 9).
struct SvfState {
    static constexpr double kLoopHeadroom = 3.0;  // band level where the damping term grows
    static constexpr double kNlDamp = 1.0;        // extra damping at full saturation

    double s1 = 0, s2 = 0, sigma = 1;

    struct Out { double lp, bp, hp; };

    Out tick(double v0, double g, double r) GDSP_NONBLOCKING {
        const double k = 2.0 * r + 2.0 * kNlDamp * (1.0 - sigma);
        const double v1 = (g * (v0 - s2) + s1) / (1.0 + g * (k + g));
        const double v2 = g * v1 + s2;
        const double hp = v0 - k * v1 - v2;
        s1 = 2.0 * v1 - s1;
        s2 = 2.0 * v2 - s2;
        sigma = tanhXdX(v1 / kLoopHeadroom);
        return {v2, v1, hp};
    }
    void reset() GDSP_NONBLOCKING { s1 = 0; s2 = 0; sigma = 1; }
    bool finite() const GDSP_NONBLOCKING { return std::isfinite(s1) && std::isfinite(s2); }
};

/// RES knob (0.5...20) -> SVF damping R. 0.5...10 is today's Q exactly
/// (R = 1/(2q)); 10...20 runs R from 0.05 to -0.01, so the top of the knob
/// self-oscillates from the dither (plan ruling 1).
inline float svfDamping(float q) GDSP_NONBLOCKING {
    q = std::fmin(std::fmax(q, 0.5f), 20.0f);
    if (q <= 10.0f) { return 1.0f / (2.0f * q); }
    return 0.05f - 0.006f * (q - 10.0f);
}

struct FilterChannel {
    SvfState svf[2];
    Halfband2x hb[2];
    Rng dither;
    bool primed = false;
    float logHz = 0, r = 0, drive = 0;
    int type = 0, prevType = 0, typeFade = 0;
    bool on = false;
    float onGain = 0;

    void resetDsp() GDSP_NONBLOCKING {
        for (int s = 0; s < 2; ++s) { svf[s].reset(); hb[s].reset(); }
    }
};

} // namespace gdsp

struct GDSPFilterBank {
    float sampleRate = 44100;
    bool rampsDisabled = false;
    gdsp::FilterChannel ch[GDSP_FILTER_CHANNELS];
};
```

Create `Sources/GroovyDSP/Filter.cpp`:

```cpp
#include "Filter.h"

using namespace gdsp;

namespace {
constexpr int kFade = 64;                  // samples for type and on / off crossfades
constexpr float kInputHeadroom = 4.0f;     // drive saturator: H * tanh(x / H)
constexpr float kDriveRef = 0.25f;         // -12 dBFS peak stays put at every drive
constexpr float kDriveMaxLog2 = 4.0f;      // DRIVE 1 = 16x (+24 dB) into the saturator
constexpr float kDither = 1e-6f;           // -120 dBFS, starts self-oscillation from silence
constexpr float kMinHz = 20.0f;
constexpr float kMaxHzFraction = 0.45f;
constexpr float kMinBpR = 0.025f;          // BP normalisation floor (Q 20)
constexpr double kPi = 3.14159265358979323846;

struct Targets { float logHz, r, drive; int type; bool on; };

float clampf(float v, float lo, float hi) GDSP_NONBLOCKING { return std::fmin(std::fmax(v, lo), hi); }

Targets sanitize(const GDSPFilterParams &p, float sr) GDSP_NONBLOCKING {
    const float hz = std::isfinite(p.cutoffHz) ? clampf(p.cutoffHz, kMinHz, kMaxHzFraction * sr) : 1000.0f;
    const float res = std::isfinite(p.res) ? p.res : 2.0f;
    const float drive = std::isfinite(p.drive) ? clampf(p.drive, 0.0f, 1.0f) : 0.0f;
    const int type = p.type < 0 ? 0 : (p.type > 3 ? 3 : int(p.type));
    return {std::log(hz), svfDamping(res), drive, type, p.on != 0};
}

struct DriveStage { float gain, trim; };

DriveStage driveStage(float d) GDSP_NONBLOCKING {
    const float gain = std::exp2(kDriveMaxLog2 * d);
    const float trim = kDriveRef / (kInputHeadroom * std::tanh(gain * kDriveRef / kInputHeadroom));
    return {gain, trim};
}

float applyDrive(float x, DriveStage s) GDSP_NONBLOCKING {
    return kInputHeadroom * std::tanh(s.gain * x / kInputHeadroom) * s.trim;
}

float select(int type, const SvfState::Out &o, float bpGain) GDSP_NONBLOCKING {
    switch (type) {
    case GDSP_FILTER_HP: return float(o.hp);
    case GDSP_FILTER_BP: return float(o.bp) * bpGain;
    case GDSP_FILTER_NOTCH: return float(o.lp + o.hp);
    default: return float(o.lp);
    }
}

/// One oversampled sample: drive, dither, SVF, type output (crossfaded).
float filterOne(FilterChannel &c, int s, float x, double g, double r, DriveStage ds,
                float bpGain, float typeMix) GDSP_NONBLOCKING {
    const double v0 = double(applyDrive(x, ds) + kDither * c.dither.bipolar());
    const SvfState::Out out = c.svf[s].tick(v0, g, r);
    const float cur = select(c.type, out, bpGain);
    if (typeMix >= 1.0f) { return cur; }
    const float prev = select(c.prevType, out, bpGain);
    return prev + (cur - prev) * typeMix;
}

uint64_t ditherSeed(int channel) { return 0x5EEDF117ull + uint64_t(channel); }
} // namespace

extern "C" GDSPFilterBank *gdsp_filter_create(int32_t sampleRate) {
    auto *b = new GDSPFilterBank();
    b->sampleRate = float(sampleRate > 0 ? sampleRate : 44100);
    for (int i = 0; i < GDSP_FILTER_CHANNELS; ++i) { b->ch[i].dither = Rng(ditherSeed(i)); }
    return b;
}

extern "C" void gdsp_filter_destroy(GDSPFilterBank *b) { delete b; }

extern "C" void gdsp_filter_reset(GDSPFilterBank *b, int32_t channel) {
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return; }
    FilterChannel &c = b->ch[channel];
    c = FilterChannel();
    c.dither = Rng(ditherSeed(channel));
}

extern "C" void gdsp_filter_process(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                                    int32_t frames, const GDSPFilterParams *params) GDSP_NONBLOCKING {
    if (!b || !params || !left || !right || frames <= 0 || channel < 0 || channel >= GDSP_FILTER_CHANNELS) {
        return;
    }
    FilterChannel &c = b->ch[channel];
    const float sr = b->sampleRate;
    const Targets t = sanitize(*params, sr);

    // Off and fully faded: audio untouched. Turning on from there starts
    // from cleared state.
    if (t.on && !c.on && c.onGain <= 0.0f) { c.resetDsp(); c.primed = false; }
    c.on = t.on;
    if (!c.on && c.onGain <= 0.0f) { return; }

    if (!c.primed || b->rampsDisabled) {
        c.logHz = t.logHz; c.r = t.r; c.drive = t.drive;
    }
    if (!c.primed) { c.type = c.prevType = t.type; c.typeFade = 0; c.primed = true; }
    if (t.type != c.type) { c.prevType = c.type; c.type = t.type; c.typeFade = kFade; }

    const float inv = 1.0f / float(frames);
    const float dLog = (t.logHz - c.logHz) * inv;
    const float dR = (t.r - c.r) * inv;
    const float dD = (t.drive - c.drive) * inv;
    const float fadeStep = 1.0f / float(kFade);
    const double piOverOs = kPi / (2.0 * double(sr));
    float *io[2] = {left, right};

    for (int i = 0; i < frames; ++i) {
        c.logHz += dLog; c.r += dR; c.drive += dD;
        const double g = std::tan(piOverOs * std::exp(double(c.logHz)));
        const DriveStage ds = driveStage(c.drive);
        const double r = double(c.r);
        const float bpGain = 2.0f * std::fmax(c.r, kMinBpR);
        float typeMix = 1.0f;
        if (c.typeFade > 0) {
            typeMix = 1.0f - float(c.typeFade) / float(kFade);
            --c.typeFade;
        }
        c.onGain = c.on ? std::fmin(1.0f, c.onGain + fadeStep) : std::fmax(0.0f, c.onGain - fadeStep);
        for (int s = 0; s < 2; ++s) {
            const float dry = io[s][i];
            float e = 0, o = 0;
            c.hb[s].up(dry, e, o);
            const float ye = filterOne(c, s, e, g, r, ds, bpGain, typeMix);
            const float yo = filterOne(c, s, o, g, r, ds, bpGain, typeMix);
            const float wet = c.hb[s].down(ye, yo);
            io[s][i] = dry + (wet - dry) * c.onGain;
        }
    }
    // Land exactly on the targets (no float drift across blocks).
    c.logHz = t.logHz; c.r = t.r; c.drive = t.drive;

    if (!c.svf[0].finite() || !c.svf[1].finite()) { c.resetDsp(); }
    if (!c.on && c.onGain <= 0.0f) { c.resetDsp(); c.primed = false; }
}

extern "C" void gdsp_debug_filter_disable_ramps(GDSPFilterBank *b, int32_t disable) {
    if (b) { b->rampsDisabled = disable != 0; }
}

extern "C" void gdsp_debug_halfband_up(const float *in, float *out2x, int32_t frames) {
    Halfband2x hb;
    for (int i = 0; i < frames; ++i) { hb.up(in[i], out2x[2 * i], out2x[2 * i + 1]); }
}

extern "C" void gdsp_debug_halfband_down(const float *in2x, float *out, int32_t frames) {
    Halfband2x hb;
    for (int i = 0; i < frames; ++i) { out[i] = hb.down(in2x[2 * i], in2x[2 * i + 1]); }
}
```

Tuning allowance: the acceptance thresholds in the tests are fixed. If the self-oscillation level, resonance bound or small-signal tests miss, you may tune only `SvfState::kLoopHeadroom` (2...4) and `SvfState::kNlDamp` (0.5...2); report the final values and which test needed them. If no values in those ranges pass every test, stop and report BLOCKED with the measurements.

- [ ] **Step 7: Write the Swift owner**

Create `Sources/GroovyBox/Sequencer/FilterBank.swift`:

```swift
import Foundation
import GroovyDSP

/// Swift owner of a GroovyDSP filter bank: one stereo filter per track
/// plus the master (`masterChannel`). `process` is audio-thread safe (no
/// allocation, no locks); `reset` / `resetAll` are not.
final class FilterBank: @unchecked Sendable {
    static let channelCount = Int(GDSP_FILTER_CHANNELS)
    static let masterChannel = Int(GDSP_MAX_TRACKS)

    /// The `GDSPFilterBank *` (opaque in Swift).
    let handle: OpaquePointer

    init(sampleRate: Int) {
        handle = gdsp_filter_create(Int32(sampleRate))
    }

    deinit { gdsp_filter_destroy(handle) }

    /// Filters `count` samples of `left` / `right` in place.
    func process(channel: Int, left: inout [Float], right: inout [Float], count: Int,
                 params: GDSPFilterParams) {
        var p = params
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_filter_process(handle, Int32(channel), l.baseAddress, r.baseAddress,
                                    Int32(min(count, l.count, r.count)), &p)
            }
        }
    }

    func reset(channel: Int) { gdsp_filter_reset(handle, Int32(channel)) }

    func resetAll() {
        for c in 0..<Self.channelCount { reset(channel: c) }
    }
}
```

- [ ] **Step 8: Regenerate the Xcode project and run the tests**

Run:
```bash
xcodegen generate
swift build
swift test --filter FilterBankTests
```
Expected: all FilterBankTests pass except `bitIdentity` on the first run (records the fingerprint, Step 2 note); pin it and re-run until all pass. Then run the full suite: `swift test`, all pass.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyDSP Sources/GroovyBox/Sequencer/FilterBank.swift \
  Tests/GroovyBoxTests/Support/FilterTestSupport.swift Tests/GroovyBoxTests/FilterBankTests.swift \
  GroovyBox.xcodeproj
git add -u Tests
git commit -m "feat: C++ nonlinear SVF filter bank with 2x oversampling

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 2: Filter parameters: exponential FREQ, DRIVE target, NOTCH, migration

**Files:**
- Modify: `Sources/GroovyBox/Models/ParamCurve.swift`, `Sources/GroovyBox/Models/ModTarget.swift`, `Sources/GroovyBox/Sequencer/TrackFXUIState.swift`, `Sources/GroovyBox/Sequencer/FXState.swift` (add the `filterDrive` field only), `Sources/GroovyBox/Models/GroovyPreset.swift`, `Sources/GroovyBox/Models/ParamMigration.swift`, `Sources/GroovyBox/Models/SessionPersistence.swift`
- Modify tests: `Tests/GroovyBoxTests/ModTargetTests.swift` (count / index expectations if they list literals)
- Test: `Tests/GroovyBoxTests/FilterParamsTests.swift` (create)

**Interfaces:**
- Consumes: nothing from Task 1.
- Produces: `ParamCurve.exponential: Double` (curve value 0 = equal travel per octave, needs a positive lower bound); `ModTarget.filterDrive` (raw value `"filterDrive"`, index 47, `ModTarget.count == 48`, group `.filter`, knob `ModKnob(0...1)`, display name "Filter drive"); `ModTarget.filterFreq.knob()` = `ModKnob(20...20000, curve: ParamCurve.exponential)`; `TrackFXUIState.filterDrive: Double` (default 0, clamp 0...1) and `filterType` clamp 0...3; `FXState.filterDrive: Float` (default 0); `GroovyPreset.filterCurve: Int?` (written as 2); `ParamMigration.convertFilterFreqAmount(_ amount: Double, base: Double) -> Double`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/FilterParamsTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

/// Filter parameter model (spec 2026-10-17-track-filter-design).
@Suite("Filter params")
@MainActor
struct FilterParamsTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("the exponential curve gives equal travel per octave")
    func exponentialCurve() {
        let r = 20.0...20000.0
        let mid = ParamCurve.denormalise(0.5, range: r, curve: ParamCurve.exponential)
        #expect(abs(mid - sqrt(20 * 20000)) < 0.01)
        for hz in [20.0, 100, 1000, 5000, 20000] {
            let n = ParamCurve.normalise(hz, range: r, curve: ParamCurve.exponential)
            #expect(abs(ParamCurve.denormalise(n, range: r, curve: ParamCurve.exponential) - hz) < 1e-6 * hz)
        }
        #expect(ParamCurve.normalise(10, range: r, curve: ParamCurve.exponential) == 0)
        #expect(ParamCurve.normalise(.nan, range: r, curve: ParamCurve.exponential) == 0)
    }

    @Test("FREQ is exponential and DRIVE is a filter target")
    func targets() throws {
        let f = try #require(ModTarget.filterFreq.knob())
        #expect(f.range == 20...20000 && f.curve == ParamCurve.exponential)
        let d = try #require(ModTarget.filterDrive.knob())
        #expect(d.range == 0...1 && d.curve == 1)
        #expect(ModTarget.filterDrive.group == .filter)
        #expect(ModTarget.filterDrive.rawValue == "filterDrive")
        #expect(ModTarget.filterDrive.displayName == "Filter drive")
        #expect(ModTarget.count == ModTarget.allCases.count)
    }

    @Test("binding DRIVE in assign mode switches a bypassed filter on")
    func driveBindingEnablesFilter() {
        let engine = SequencerEngine()
        #expect(engine.patternView.trackFX("kick").filterOn == false)
        engine.modAssign.begin(forLFOIndex: 0)
        engine.modAssign.commit(target: LFOTarget(trackIndex: 0, kind: .filterDrive), on: engine)
        #expect(engine.lfos[0].bindings.first?.target.kind == .filterDrive)
        #expect(engine.patternView.trackFX("kick").filterOn == true)
    }

    @Test("old FX JSON loads with DRIVE 0; NOTCH survives the clamp")
    func uiStateDecode() throws {
        var fx = TrackFXUIState()
        fx.filterType = 3
        fx.filterDrive = 0.4
        let back = try JSONDecoder().decode(TrackFXUIState.self, from: JSONEncoder().encode(fx))
        #expect(back.clampedToUIRanges().filterType == 3)
        #expect(back.filterDrive == 0.4)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(fx)) as? [String: Any])
        json.removeValue(forKey: "filterDrive")
        let old = try JSONDecoder().decode(TrackFXUIState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.filterDrive == 0)
        var wild = TrackFXUIState()
        wild.filterDrive = 7
        #expect(wild.clampedToUIRanges().filterDrive == 1)
    }

    @Test("a converted FREQ amount reaches the same Hz on the new curve")
    func convertAmount() {
        let old = 20.0...20000.0
        for (base, amount) in [(1000.0, 0.2), (1000.0, -0.15), (200.0, 0.5), (8000.0, 0.3)] {
            let nOld = ParamCurve.normalise(base, range: old, curve: 2)
            let wantHz = ParamCurve.denormalise(nOld + amount, range: old, curve: 2)
            let a = ParamMigration.convertFilterFreqAmount(amount, base: base)
            let nNew = ParamCurve.normalise(base, range: old, curve: ParamCurve.exponential)
            let gotHz = ParamCurve.denormalise(nNew + a, range: old, curve: ParamCurve.exponential)
            #expect(abs(gotHz - wantHz) < 0.01 * wantHz, "base \(base) amount \(amount): \(gotHz) vs \(wantHz)")
            #expect(a >= -1 && a <= 1)
        }
    }

    @Test("an old file's FREQ bindings convert once; a re-saved file does not convert again")
    func migrationRunsOnce() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = SequencerEngine()
        var fx = source.patternView.trackFX("kick")
        fx.filterFreq = 1000
        source.patternView.setTrackFX("kick", fx)
        source.lfos[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: 0.2),
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterRes), amount: 0.2),
        ]
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        // Re-saved by this build: carries filterCurve 2, no conversion.
        let fresh = try SessionPersistence.loadPreset(from: dir)
        #expect(fresh.filterCurve == 2)
        let a = SequencerEngine()
        a.patternView.loadPreset(fresh)
        SessionPersistence.applyLFOs(from: fresh, to: a)
        #expect(a.lfos[0].bindings[0].amount == 0.2)

        // The same file without the marker is an old file: FREQ converts, RES does not.
        var old = fresh
        old.filterCurve = nil
        let b = SequencerEngine()
        b.patternView.loadPreset(old)
        SessionPersistence.applyLFOs(from: old, to: b)
        let want = ParamMigration.convertFilterFreqAmount(0.2, base: 1000)
        #expect(abs(b.lfos[0].bindings[0].amount - want) < 1e-12)
        #expect(b.lfos[0].bindings[1].amount == 0.2)
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter FilterParamsTests`
Expected: build failure ("type 'ParamCurve' has no member 'exponential'", "type 'ModTarget' has no member 'filterDrive'").

- [ ] **Step 3: Exponential curve**

In `Sources/GroovyBox/Models/ParamCurve.swift`, add to `enum ParamCurve`:

```swift
    /// Curve value for an exponential law: equal knob travel per octave
    /// (`lower * (upper / lower)^n`). Needs a positive lower bound.
    static let exponential: Double = 0
```

and at the top of `normalise`, after `guard span > 0, value.isFinite else { return 0 }`:

```swift
        if curve == exponential {
            guard range.lowerBound > 0, value > range.lowerBound else { return 0 }
            return min(1, log(value / range.lowerBound) / log(range.upperBound / range.lowerBound))
        }
```

and at the top of `denormalise`, after `let n = min(1, max(0, norm))`:

```swift
        if curve == exponential, range.lowerBound > 0 {
            return range.lowerBound * pow(range.upperBound / range.lowerBound, n)
        }
```

Update the type's doc comment: "Normalised position `n` maps to `lower + n^curve * span`, or `lower * (upper/lower)^n` for `exponential`."

- [ ] **Step 4: ModTarget**

In `Sources/GroovyBox/Models/ModTarget.swift`:
- add `case filterDrive` as the **last** case, after `case synth`, with the comment `// Filter drive (2026-10-17; appended so existing indices stay)`;
- `static let count = 48`;
- `index`: `case .filterDrive: return 47`;
- `group`: change `case .filterFreq, .filterRes: return .filter` to `case .filterFreq, .filterRes, .filterDrive: return .filter`;
- `displayName`: `case .filterDrive: return "Filter drive"`;
- `knob`: `case .filterFreq: return ModKnob(20...20000, curve: ParamCurve.exponential)` and `case .filterDrive: return ModKnob(0...1)`.

Fix any other exhaustive `switch` over `ModTarget` the compiler reports, putting `.filterDrive` with `.filterFreq` / `.filterRes`. Update `ModTargetTests` literals that pin the count or the last index.

- [ ] **Step 5: UI state and FXState field**

In `Sources/GroovyBox/Sequencer/TrackFXUIState.swift`:
- add `var filterDrive: Double = 0` after `filterRes`;
- in `init(from:)` add `try read(.filterDrive, \.filterDrive)` after the `filterRes` read;
- in `fxGroupDoubles` add `\.filterDrive` after `\.filterRes`;
- in `clampedToUIRanges` change `clamp(\.filterType, 0...2, whole: true)      // LP / HP / BP menu` to `clamp(\.filterType, 0...3, whole: true)      // LP / HP / BP / NOTCH menu` and add `clamp(\.filterDrive, 0...1)                 // DRIVE knob`;
- in `toFXState()` add `s.filterDrive = Float(filterDrive)` after `s.filterRes = ...`.

In `Sources/GroovyBox/Sequencer/FXState.swift` add `var filterDrive: Float = 0` after `filterRes`, and change the `filterType` comment to `// 0=LP, 1=HP, 2=BP, 3=NOTCH`. (Task 3 removes the biquads.)

In `SequencerEngine.setTrackFX` and `setMasterFX`, copy the new field: `trackFX[index].filterDrive = state.filterDrive` / `masterFX.filterDrive = state.filterDrive`.

- [ ] **Step 6: Migration**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, add to `struct GroovyPreset` after `name`:

```swift
    /// FREQ knob law the file's LFO amounts were written for: nil = the
    /// old quadratic law (files before 2026-10-17), 2 = exponential. Old
    /// files' FREQ bindings are converted once on load (`applyLFOs`).
    var filterCurve: Int? = nil
```

and in `GroovyPreset.from(...)` pass `filterCurve: 2` (add the argument after `name:`).

In `Sources/GroovyBox/Models/ParamMigration.swift`, add:

```swift
    /// A FREQ LFO amount written for the old quadratic knob law (curve 2),
    /// converted for the exponential law so the binding still reaches the
    /// same Hz at `base + amount`. Clamped to -1...+1.
    static func convertFilterFreqAmount(_ amount: Double, base: Double) -> Double {
        let range = 20.0...20000.0
        let nOld = ParamCurve.normalise(base, range: range, curve: 2)
        let hz = ParamCurve.denormalise(nOld + amount, range: range, curve: 2)
        let nNew = ParamCurve.normalise(base, range: range, curve: ParamCurve.exponential)
        let reach = ParamCurve.normalise(hz, range: range, curve: ParamCurve.exponential)
        return min(1, max(-1, reach - nNew))
    }

    /// Converts every `.filterFreq` binding with its track's saved cutoff.
    static func convertFilterFreqBindings(_ bindings: [LFOBinding], cutoff: (Int) -> Double) -> [LFOBinding] {
        bindings.map { b in
            guard b.target.kind == .filterFreq else { return b }
            var out = b
            out.amount = convertFilterFreqAmount(b.amount, base: cutoff(b.target.trackIndex))
            return out
        }
    }
```

In `Sources/GroovyBox/Models/SessionPersistence.swift`, in `applyLFOs`, replace the bindings assignment with:

```swift
            var bindings = ParamMigration.migrateBindings(config.bindings, in: engine.patternView.pending)
            if preset.filterCurve == nil {
                // Pre-2026-10-17 file: FREQ amounts were written for the
                // quadratic knob law (track FX are already loaded).
                bindings = ParamMigration.convertFilterFreqBindings(bindings) { t in
                    guard t >= 0, t < Const.tracks.count else { return 1000 }
                    return engine.patternView.trackFX(Const.tracks[t]).filterFreq
                }
            }
            engine.lfos[i].bindings = bindings
```

- [ ] **Step 7: Run the tests**

Run: `swift test --filter FilterParamsTests`, then `swift test`.
Expected: all pass.

- [ ] **Step 8: Commit**

```bash
git add -A Sources/GroovyBox Tests/GroovyBoxTests
git commit -m "feat: exponential FREQ, DRIVE target, NOTCH, FREQ LFO migration

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 3: Run every track and master filter through the bank (live and export)

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/FXState.swift`, `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `Sources/GroovyBox/Export/AudioExporter.swift`, `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (drop the `recalculateFilter` call)
- Modify tests: `Tests/GroovyBoxTests/FXTests.swift`, `Tests/GroovyBoxTests/ModOffsetTableTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`
- Test: `Tests/GroovyBoxTests/FilterIntegrationTests.swift` (create)

**Interfaces:**
- Consumes: Task 1 `FilterBank`, `GDSPFilterParams`; Task 2 `FXState.filterDrive`, `ModTarget.filterDrive`.
- Produces: `FXProcessor.process(left:right:count:state:stepSamples:filter:channel:modulation:)` (the `filter: FilterBank, channel: Int` parameters are new and required); `SequencerEngine.filterBank: FilterBank` (internal `let`); `sequencerRender(..., filterBank: FilterBank, ...)`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/FilterIntegrationTests.swift`:

```swift
import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The filter bank wired into FXProcessor, the engine and export.
@Suite("Filter integration")
struct FilterIntegrationTests {
    static func block(_ x: [Float], from: Int, _ n: Int) -> [Float] { Array(x[from..<(from + n)]) }

    @Test("removing a FREQ modulation returns the cutoff")
    func noStuckCutoff() {
        var state = FXState()
        state.filterOn = true
        state.filterFreq = 200
        state.filterRes = 0.707
        let bank = FilterBank(sampleRate: 44100), refBank = FilterBank(sampleRate: 44100)
        let table = ModOffsetTable(trackCount: 1)
        let tone = renderSine(freq: 2000, amp: 0.3, seconds: 2)
        var out: [Float] = [], ref: [Float] = []
        var refState = state
        for b in 0..<(tone.count / 512) {
            table.zero()
            if b < 40 { table.add(0.6, track: 0, target: .filterFreq) }   // modulated, then released
            let m = table.modulation(track: 0)
            var l = Self.block(tone, from: b * 512, 512), r = l
            FXProcessor.process(left: &l, right: &r, count: 512, state: &state, stepSamples: 5000,
                                filter: bank, channel: 0, modulation: m.hasAnyOffset ? m : nil)
            out += l
            var rl = Self.block(tone, from: b * 512, 512), rr = rl
            FXProcessor.process(left: &rl, right: &rr, count: 512, state: &refState, stepSamples: 5000,
                                filter: refBank, channel: 0)
            ref += rl
        }
        let tail = Array(out.suffix(22050)), refTail = Array(ref.suffix(22050))
        let got = harmonicAmplitude(signal: tail, bin: 1000, fundamental: 2000, sr: 44100)
        let want = harmonicAmplitude(signal: refTail, bin: 1000, fundamental: 2000, sr: 44100)
        #expect(abs(20 * log10(got / want)) < 0.5, "after release: \(got) vs \(want)")
    }

    @Test("DRIVE modulation reaches the filter")
    func driveModulation() {
        var state = FXState()
        state.filterOn = true
        state.filterFreq = 19000
        let tone = renderSine(freq: 100, amp: 0.25, seconds: 1)
        func run(_ offset: Double) -> Float {
            let bank = FilterBank(sampleRate: 44100)
            let table = ModOffsetTable(trackCount: 1)
            var st = state, out: [Float] = []
            for b in 0..<(tone.count / 512) {
                table.zero()
                table.add(offset, track: 0, target: .filterDrive)
                var l = Self.block(tone, from: b * 512, 512), r = l
                FXProcessor.process(left: &l, right: &r, count: 512, state: &st, stepSamples: 5000,
                                    filter: bank, channel: 0, modulation: table.modulation(track: 0))
                out += l
            }
            let w = Array(out.suffix(22050))
            return harmonicAmplitude(signal: w, bin: 150, fundamental: 100, sr: 44100)  // H3 = 300 Hz
        }
        #expect(run(1) > 10 * run(0))
    }

    @Test("export applies the track filter")
    func exportFilters() {
        var pattern = SequencerPattern()
        pattern.bpm = 120
        let idx = pattern.trackIndex(for: "snare") ?? 1
        pattern.tracks[idx].engine = DualOscNoise()
        pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
        pattern.tracks[idx].velocities = [Float](repeating: 0.8, count: pattern.stepCount)
        pattern.recomputeGrooveSamples(stepSamples: 0)
        let setups = makeStreamedSetups(pattern: pattern)
        func render(filterOn: Bool) -> [Float] {
            var trackFX = (0..<pattern.tracks.count).map { _ in FXState() }
            trackFX[idx].filterOn = filterOn
            trackFX[idx].filterFreq = 300
            var masterFX = FXState()
            let chain = MasterBusChain()
            return AudioExporter.renderWithFX(
                pattern: pattern, trackIndices: [idx], steps: 16, repetitions: 1, setups: setups,
                trackFX: &trackFX,
                trackDelays: (0..<pattern.tracks.count).map { _ in DelayProcessor() },
                trackReverbs: (0..<pattern.tracks.count).map { _ in ReverbProcessor() },
                masterFX: &masterFX, masterBusChain: chain, sampleRate: Const.sampleRate).left
        }
        let open = render(filterOn: false), closed = render(filterOn: true)
        // High-frequency energy (first difference) drops with an LP at 300 Hz.
        func hf(_ x: [Float]) -> Float { zip(x.dropFirst(), x).map { ($0 - $1) * ($0 - $1) }.reduce(0, +) }
        #expect(hf(closed) < 0.25 * hf(open))
    }
}
```

(`makeStreamedSetups(pattern:)` is the existing test helper used by `AudioExporterTests`.)

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter FilterIntegrationTests`
Expected: build failure ("extra arguments 'filter', 'channel' in call").

- [ ] **Step 3: FXState and FXProcessor**

In `Sources/GroovyBox/Sequencer/FXState.swift`:
- delete `filterL`, `filterR` and `recalculateFilter(...)`;
- delete `FXProcessor.applyFilter`;
- add `import GroovyDSP` at the top;
- change `FXProcessor.process` to:

```swift
    static func process(
        left: inout [Float], right: inout [Float], count: Int,
        state: inout FXState, stepSamples: Int,
        filter: FilterBank, channel: Int,
        modulation: FXModulation? = nil
    ) {
        // Filter: fresh targets every block (base + LFO offset in knob
        // space); the C++ bank ramps to them per sample, so a released
        // modulation can never leave the cutoff stuck.
        let m = modulation ?? .zero
        let params = GDSPFilterParams(
            on: state.filterOn ? 1 : 0,
            model: Int32(GDSP_FILTER_MODEL_SVF),
            type: Int32(state.filterType),
            cutoffHz: Float(ModTarget.filterFreq.modulated(Double(state.filterFreq), by: m[.filterFreq])),
            res: Float(ModTarget.filterRes.modulated(Double(state.filterRes), by: m[.filterRes])),
            drive: Float(ModTarget.filterDrive.modulated(Double(state.filterDrive), by: m[.filterDrive])))
        filter.process(channel: channel, left: &left, right: &right, count: count, params: params)
```

keeping the crusher and stutter code that follows unchanged.

In `TrackFXUIState.toFXState()` delete the line `s.recalculateFilter(sampleRate: Float(Const.sampleRate))`.

- [ ] **Step 4: Engine, callback and export**

- `SequencerEngine`: add `let filterBank = FilterBank(sampleRate: Const.sampleRate)` next to `masterFX`. In `setTrackFX` and `setMasterFX` delete the "Reset filter instances" blocks and the `recalculateFilter` calls (keep copying `filterOn`, `filterType`, `filterFreq`, `filterRes`, `filterDrive`). In `resetFXState` delete the `filterL` / `filterR` lines and add `filterBank.resetAll()`. Pass `filterBank: self.filterBank` to `sequencerRender`.
- `sequencerRender` (`SequencerCallback.swift`): add the parameter `filterBank: FilterBank` after `masterFX: inout FXState`; the per-track call passes `filter: filterBank, channel: t`; the master call passes `filter: filterBank, channel: FilterBank.masterChannel`.
- `AudioExporter.renderWithFX`: create `let filterBank = FilterBank(sampleRate: sampleRate)` at the top; pass `filter: filterBank, channel: trackIdx` to the per-track call and `filter: filterBank, channel: FilterBank.masterChannel` to the master call. Any other `FXProcessor.process` caller gets a bank the same way.

- [ ] **Step 5: Update existing tests and the benchmark**

- `FXTests.swift`: rewrite the filter test that used `recalculateFilter` / `applyFilter` (around lines 10-25) to run its input through `FXProcessor.process(..., filter: FilterBank(sampleRate: 44100), channel: 0)` with the same `FXState` settings and the same assertion; add `filter:` / `channel:` to the `process` call around line 74.
- `ModOffsetTableTests.swift`: add `filter: FilterBank(sampleRate: 44100), channel: 0` to both `process` calls (create the bank once per test, outside any loop).
- `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`: replace `trackFX[t].recalculateFilter(...)` with nothing (the bank needs no setup) and make sure the benchmarked render passes a `FilterBank`; add a case "all 7 filters on" that sets `filterOn = true`, `filterDrive = 0.5` and an LFO on FREQ for every track and the master, and reports it like the others.

- [ ] **Step 6: Run the tests**

Run: `swift build`, `swift test --filter "FilterIntegrationTests|FXTests|ModOffsetTableTests"`, then `swift test`. Then the benchmark once: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` and copy its filter-case line into the report.
Expected: all pass; the filter case stays under the existing 25% gate.

- [ ] **Step 7: Commit**

```bash
git add -A Sources/GroovyBox Tests
git commit -m "feat: track and master filters run on the C++ filter bank

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 4: Master FX state, FILTER UI and docs

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`, `Sources/GroovyBox/Models/GroovyPreset.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`applyAllTrackFX`), `Sources/GroovyBox/Views/FX/FXPanel.swift`, `Sources/GroovyBox/Views/FX/TrackFXSections.swift`, `Sources/GroovyBox/Views/FX/FXControls.swift`
- Docs: create `docs/engines/FILTERS.md`; modify `CLAUDE.md` (docs layout list), `README.md`, `TODO.md`, `docs/UI_GUIDELINES.md`, `docs/testing.md`, `docs/plans/2026-10-17-track-filter-design.md`
- Test: `Tests/GroovyBoxTests/MasterFXStateTests.swift` (create)

**Interfaces:**
- Consumes: Task 2 `TrackFXUIState.filterDrive`, `ModTarget.filterDrive`; Task 3 engine path.
- Produces: `PatternView.masterFXKey: String` (`"__master"`, a `trackFXUIState` key no track uses), `GroovyPreset.masterFX: TrackFXUIState?`, `ModKnobView.showsModulation: Bool` (default true).

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/MasterFXStateTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

/// The master's own filter / crush / stutter state (spec 2026-10-17).
@Suite("Master FX state")
@MainActor
struct MasterFXStateTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("editing the master filter leaves the selected track alone")
    func masterEditLeavesTrack() {
        let pv = SequencerEngine().patternView
        let before = pv.trackFX("kick")
        var m = pv.trackFX(PatternView.masterFXKey)
        m.filterOn = true
        m.filterFreq = 400
        m.filterDrive = 0.3
        pv.setTrackFX(PatternView.masterFXKey, m)
        #expect(pv.trackFX("kick") == before)
        #expect(pv.trackFX(PatternView.masterFXKey).filterFreq == 400)
    }

    @Test("the master's filter, crush and stutter survive save and restore")
    func masterRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = SequencerEngine()
        var m = TrackFXUIState()
        m.filterOn = true; m.filterType = 3; m.filterFreq = 2500; m.filterRes = 6; m.filterDrive = 0.7
        m.crushOn = true; m.crushBits = 8
        m.stutterOn = true; m.stutterLen = 2
        source.patternView.setTrackFX(PatternView.masterFXKey, m)
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        let preset = try SessionPersistence.loadPreset(from: dir)
        target.patternView.loadPreset(preset)
        let back = target.patternView.trackFX(PatternView.masterFXKey)
        #expect(back.filterOn && back.filterType == 3 && back.filterFreq == 2500)
        #expect(back.filterRes == 6 && back.filterDrive == 0.7)
        #expect(back.crushOn && back.crushBits == 8 && back.stutterOn && back.stutterLen == 2)
    }

    @Test("a file without master FX loads the master as all off")
    func oldFileMasterOff() throws {
        let source = SequencerEngine()
        var m = TrackFXUIState()
        m.filterOn = true
        source.patternView.setTrackFX(PatternView.masterFXKey, m)
        var preset = GroovyPreset.from(patternView: source.patternView, engine: source)
        preset.masterFX = nil
        let target = SequencerEngine()
        var t = TrackFXUIState()
        t.filterOn = true
        target.patternView.setTrackFX(PatternView.masterFXKey, t)
        target.patternView.loadPreset(preset)
        #expect(target.patternView.trackFX(PatternView.masterFXKey) == TrackFXUIState())
    }

    @Test("the master key is never a track name")
    func keyIsFree() {
        #expect(!Const.tracks.contains(PatternView.masterFXKey))
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter MasterFXStateTests`
Expected: build failure ("type 'PatternView' has no member 'masterFXKey'").

- [ ] **Step 3: Master state in the model**

- `PatternView`: add `static let masterFXKey = "__master"` with the doc comment "Key of the master's filter / crush / stutter state in `trackFXUIState`. Not a track name; only those three groups are used." In `loadPreset`, after the per-track FX loop, add `trackFXUIState[Self.masterFXKey] = (preset.masterFX ?? TrackFXUIState()).clampedToUIRanges()` (match how track FX are clamped on load if they are; if track FX are not clamped there, do the same as tracks).
- `GroovyPreset`: add `var masterFX: TrackFXUIState? = nil` with the comment "Master filter / crush / stutter. nil in files before 2026-10-17 (master loads all off)." and pass `masterFX: patternView.trackFX(PatternView.masterFXKey)` in `from(...)`.
- `SequencerEngine.applyAllTrackFX()`: after the track loop add `setMasterFX(state: patternView.trackFX(PatternView.masterFXKey).toFXState())`, so a preset open or session restore pushes the master too.

- [ ] **Step 4: Master state in the FX panel**

In `Sources/GroovyBox/Views/FX/FXPanel.swift`:
- add `private var fxTrack: String { showMaster ? PatternView.masterFXKey : track }` and pass `track: fxTrack` to `FilterSection`, `CrushSection` and `StutterSection` (keep `trackIndex`);
- split `pushState()`: the track push stays `onFXChanged(trackIndex, patternView.trackFX(track).toFXState())`; add

```swift
    private func pushMasterState() {
        guard !masterBypass else { return }
        onMasterFXChanged(patternView.trackFX(PatternView.masterFXKey).toFXState())
    }
```

- the existing `onChange(of: patternView.trackFX(track))` calls the track push only; add `.onChange(of: patternView.trackFX(PatternView.masterFXKey)) { old, new in if !old.fxGroupEquals(new) { pushMasterState() } }`;
- the bypass button's "else" branch calls `pushMasterState()`; any other place that pushed the master from `pushState()` calls `pushMasterState()`.

In `Sources/GroovyBox/Views/FX/FXControls.swift`, add `var showsModulation: Bool = true` to `ModKnobView` and pass `modulationLookup: showsModulation ? engine.modulationLookup(trackIndex: trackIndex, kind: target) : nil`. In `FilterSection`, `CrushSection` and `StutterSection`, pass `showsModulation: !isMasterView` to every `ModKnobView` (plan ruling 7).

- [ ] **Step 5: FILTER section UI**

In `Sources/GroovyBox/Views/FX/TrackFXSections.swift`, `FilterSection`:
- the doc comment becomes "Filter section: enable pill + FREQ / RES / DRIVE knobs + TYPE menu.";
- RES `help:` becomes `"Filter resonance (0.5-20); the top of the range self-oscillates"`;
- after the RES knob add:

```swift
                    ModKnobView(label: "DRIVE", target: .filterDrive, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.filterDrive, color: color, help: "Filter drive: pushes the signal into the filter's saturation", assigning: assigning, knobOpacity: isOn ? 1 : 0.5, showsModulation: !isMasterView)
```

- the TYPE options become `("LP", Double(0)), ("HP", Double(1)), ("BP", Double(2)), ("NOTCH", Double(3)),`.

Build and launch once (`swift run`) to confirm the section lays out without clipping in both TRACK and MASTER views; note the result in the report.

- [ ] **Step 6: Docs**

- Create `docs/engines/FILTERS.md`: title "Filters"; sections: Overview (the C++ `GDSPFilterBank`, 7 channels, live and export each own one, order filter -> crush -> stutter -> delay -> reverb); SVF model (topology, nonlinear damping with the final `kLoopHeadroom` / `kNlDamp` values, drive stage with `kInputHeadroom`, `kDriveRef`, 16x max, 2x Niemitalo halfband, per-sample ramps, 64-sample type and on / off fades, -120 dBFS dither); Parameters table (FREQ exponential 20...20000, RES 0.5...20 with the R mapping including the -0.01 top, DRIVE 0...1, TYPE LP / HP / BP / NOTCH); Migration (filterType codes, filterDrive default, `filterCurve` marker and FREQ amount conversion, `masterFX`); Tests (list the suites); Stages 2 and 3 (ladder, MS-20 / Diode) as "planned".
- `CLAUDE.md`, "Docs layout" `docs/engines/` bullet: add `FILTERS.md` to the list.
- `README.md`: in the FX feature description, the filter is now "a nonlinear state-variable filter (LP / HP / BP / NOTCH) with DRIVE, self-oscillation at the top of RES, on every track and the master".
- `TODO.md`: tick the beta-feedback filter complaint if it is listed, and the master-bus persistence item for filter / crush / stutter (leave dynamics and analog stages open, reworded); add backlog items: "Filter stage 2: transistor ladder (12 / 24 dB, BASS), MODEL and SLOPE menus", "Filter stage 3: MS-20 with a Diode option (Synthi AKS target)", "Ladder drift (per-stage and L/R mismatch, seeded per track)", "Move crush, stutter, delay and reverb to C++", and keep the existing export FX LFO item.
- `docs/UI_GUIDELINES.md`: in "Per-track vs master state" add that the master view's FILTER / CRUSH / STUTTER bind to `trackFXUIState[PatternView.masterFXKey]` and are saved as `GroovyPreset.masterFX`; master-view knobs pass `showsModulation: false`. Mention the DRIVE knob in the FX controls list.
- `docs/testing.md`: rows for `FilterBankTests`, `FilterParamsTests`, `FilterIntegrationTests`, `MasterFXStateTests` (matching the file's format), and that sound quality is checked by ear (spec manual checks).
- The spec: Status "approved 2026-10-17; stage 1 implemented on `feat/track-filter`"; append `## Results (stage 1)` with the test counts, the benchmark line, the final tuning constants, and the plan rulings 1-7 as deviations.

- [ ] **Step 7: Run everything**

Run: `swift build`, `swift test`, and `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO 2>&1 | tail -3` (if the scheme name differs, list schemes with `xcodebuild -list -project GroovyBox.xcodeproj`).
Expected: all tests pass; `** BUILD SUCCEEDED **`.

- [ ] **Step 8: Commit**

```bash
git add -A Sources/GroovyBox Tests docs CLAUDE.md README.md TODO.md GroovyBox.xcodeproj
git commit -m "feat: master FX state, FILTER DRIVE and NOTCH, filter docs

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

Manual checks for the user (listed in the hand-off, not run by the implementer): the spec's listening plan (kick weight with LP 60-150 Hz and high RES; a KarplusStrong line under a slow LP sweep; HP / BP on hats and claps with RES high; self-oscillation at RES 20; S&H and square LFOs on FREQ with no clicks; a master DJ sweep; a DRIVE sweep on the Waveguide sound; old presets sound the same); the master view edits only the master; DRIVE and NOTCH appear and fit.
