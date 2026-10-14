# Real-time voices B4 (FM2Op, FM4Op, PhaseDist) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stream FM2Op, FM4Op and PhaseDist live through the GroovyDSP voice pool, so every continuous Sound knob of the three phase-accumulator engines can take an LFO inside a hit.

**Architecture:** All three join the engine table as tonal engines (21-note calibration, 1 s hit). Each gets a C++ voice that reproduces its Swift render sample by sample. None uses noise, so the fidelity reference is the plain Swift render. FM self-feedback at full depth is chaotic, so the operator loop is made bit-exact: the Swift references switch to scalar `expf` envelopes and scalar attack ramps, and the C++ voices compute the same expressions until a knob is modulated. FM4Op has five menu params, one more than `GDSPParams.disc` holds, so the discrete array grows to 8 (ABI 4).

**Tech Stack:** C++20 (GroovyDSP, `[[clang::nonblocking]]`), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` (B4 row; the B2 and B3 results and rulings still hold). Builds on `docs/plans/2026-10-12-realtime-voices-b1-design.md`.

## Global Constraints

- C++ flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off`. Every audio-thread function is `GDSP_NONBLOCKING`, repeated on out-of-line definitions. Setup functions (create, destroy, publish, calibrate, prepare, render_hit, reset) are unmarked and never run on the audio thread.
- No allocation, locks, ObjC bridging, virtual calls or function pointers on the audio thread. All storage is allocated in `gdsp_create`.
- Normalise before saturation: the calibrated per-note gain is applied exactly where Swift calls `normalize`.
- Engine ids are append-only. Existing: `GDSP_ENGINE_WAVEGUIDE = 1` ... `GDSP_ENGINE_MODAL = 7`. New: `GDSP_ENGINE_FM2 = 8`, `GDSP_ENGINE_FM4 = 9`, `GDSP_ENGINE_PHASEDIST = 10`.
- Every streamed trigger and every calibration uses seed `0x5EED` (unused by these engines: no noise).
- Fidelity bound per engine: RMS error <= -60 dB and peak within 0.1 dB against the Swift render. A looser per-engine bound only by a recorded ruling with the measured value.
- CPU gate: whole callback max (thread CPU) < 25% of the 512-frame budget (11.61 ms), release, 6 tracks of one engine, 24 voices, FX on, 2 synth LFOs.
- `GroovyDSP` handle size < 4 MB (`static_assert` in `VoicePool.h`).
- New C++ files need `xcodegen generate` and the regenerated `GroovyBox.xcodeproj` committed.
- C++ `std::pow` with an `int` exponent promotes to `double`. Where Swift calls `pow(Float, 2)`, write `std::pow(x, 2.0f)`.
- "Polytope" in UI text, "GroovyBox" in code. Never change the bundle id, session folder or `.groovy` extension.
- No emojis. Commit prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:` (first line < 70 chars), ending with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- Work on branch `feat/realtime-voices-b4`, cut from `feat/realtime-voices-b3` (B3 is waiting for the user's ear check). If B3 is squash-merged first, rebase with `git rebase --onto main feat/realtime-voices-b3 feat/realtime-voices-b4`. Never push. Never touch the upstream remote.
- Test commands: `swift build`, `swift test --filter <TypeName>` (the filter matches type names such as `FM2StreamTests`, not `@Suite` display names), full `swift test` before each commit (look for `Test run with N tests in M suites passed`; the second, 1-test line is the bench target). Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build` (and `Release` in Task 5).

## Rulings made while planning (copied into the spec in Task 5)

1. **Pitch slots.** FM2Op and FM4Op `fm_pitch` (slot 0) and PhaseDist `pd_pitch` (slot 0) are the engines' `EngineInfo.pitchSlot`. As in B3, the step's note replaces the slot on every track; the knob is the pitch only when no note is sent. No detune slot (`detuneSlot = -1`): `pd_detune` is an ordinary target, since no delay line latches a length.
2. **Bit-exact operator loop.** FM self-feedback at full depth adds up to 2 pi radians of the previous sample to the phase, which is chaotic: an ulp of difference between `vvexpf` (Swift `expDecayEnvelope`) and a C++ envelope would grow until the outputs decorrelate. So:
   - The Swift references of all three engines build their decay envelopes with a new scalar helper, `expDecayEnvelopeScalar` (`exp(Float(i) * rate)` per sample, libm `expf`), and their FM attack ramps with `attackRampScalar` (`min(max(Float(i) * step, 0), 1)`), instead of `vDSP_vramp` / `vvexpf` / `vDSP_vclip` (B2 ruling B).
   - C++ `ExactDecay` returns `expf(float(i) * rate0)` verbatim while the live decay equals its trigger value. The first time it differs (checked at each 16-sample coefficient update), it latches a `DecayEnv` started at the current level, so the rate changes and the level does not jump.
   - With identical envelopes, identical float phase arithmetic (ruling 7), the same libm `sinf` / `cosf` / `tanhf` / `powf` and `-ffp-contract=off`, the operator loop is bit-exact unmodulated. What remains is the gain (Swift divides by the peak, C++ multiplies by `1 / peak`) and the saturation, which sit after the loop.
   - PhaseDist uses the same helpers: its Staircase and Fractal waves quantise the distortion amount (`Int(d * 30)`, `Int(d * 4)`), so an ulp in the distortion envelope could move a step by a sample.
3. **Attack ramp under modulation.** C++ `AttackRamp` keeps a `double` accumulator of `1 / (sr * attack)`. While the step is constant the accumulator holds `i * step` exactly (a 24-bit mantissa times `i < 2^29` fits in 53 bits), so `float(acc)` equals Swift's correctly rounded `Float(i) * step` (the B3 ruling 8 argument). A live step changes the slope without a jump. Once the ramp reaches 1 it stays there: an attack LFO acts only during the ramp and never re-attacks.
4. **Discrete capacity.** FM4Op has five menu params (`fm_algo`, `op1_wave` ... `op4_wave`); `GDSPParams.disc` holds four, and `StreamedEngines.gdspParams` silently drops a key past the end. `disc` grows to 8 (`GDSP_DISC_SLOTS = 8`), which changes `GDSPParams` and `GDSPTrackSetup`: ABI 4. A test pins every registry entry's `discreteKeys.count` to the capacity. Each voice clamps its discrete params at trigger (FM2Op algo 1-4, waves 0-3; FM4Op algo 1-8, waves 0-7; PhaseDist waves 0-9), so an out-of-range preset value renders as the nearest valid one, as Swift's `max(lo, min(hi, Int(...)))` does.
5. **Discrete order** is the registry's `discreteKeys` order: FM2Op `fm_algo, op1_wave, op2_wave`; FM4Op `fm_algo, op1_wave, op2_wave, op3_wave, op4_wave`; PhaseDist `pd_wave1, pd_wave2`. (The spec's "FM4Op uses 28 of 32 slots" counted these: 23 continuous slots plus 5 discrete.)
6. **Output filters.** `fm_hp` and `pd_hp` go down to 20 Hz, so both sides use the double-state high-pass (B3 ruling 4): the Swift references call `highpassDouble`, the voices use `HighpassD`. PhaseDist's brightness low-pass (cutoff >= 200 Hz) stays a float `Biquad` on both sides. B3 ruling 10 applies if it misses the bound: add `float pi = float(M_PI)` as a last parameter of `Biquad::setLowpass`, pass `kSwiftPi` from `PhaseDistVoice`, and record before and after numbers.
7. **Phase arithmetic mirrors Swift in float** (B2 ruling 4: Swift accumulates in `Float`, so C++ does too, same expression order). Increments are computed per sample from the smoothed live values, so a pitch or ratio LFO moves the frequency without a phase jump:
   - FM2Op: `phase += (twoPi * (pitch * ratio)) / sr`, `twoPi = Float.pi * 2`.
   - FM4Op: `phase += ((twoPi * pitch) * ratio) / sr` (Swift's `dPhase`).
   - PhaseDist: `phase1 += pitch / sr; phase1 -= Float(Int(phase1))`, and `phase2` with `pitch * (1 + detune)`.
8. **No structural params, no look-ahead.** Every continuous param of the three engines is an LFO target. The only whole-buffer step is `normalize`, replaced by calibration. PhaseDist's 3 ms attack ramp has a constant length (`min(Int(sr * 0.003), n)` = 132).
9. **No noise, no aux.** The engines keep only `render(sampleCount:sampleRate:params:)`; the protocol's seeded `render(..., seed:)` forwards to it and is the fidelity reference. `voicePrepare` returns true without writing aux.
10. **Known gap: FM notes below 40 Hz.** `fm_pitch` starts at 40 Hz; notes C1 (32.7 Hz) and D1 (36.7 Hz) play at the note pitch unmodulated, but jump to at least 40 Hz once an `fm_pitch` LFO is non-zero (`modulated()` clamps the base first), as Modal's `body_freq` does (B3 ruling 11). `pd_pitch` starts at 20 Hz and covers every note. Recorded in TODO.md.
11. **Inherent steps.** PhaseDist Staircase (wave 9) and Fractal (wave 8) step through shapes as the distortion amount moves; a `pd_dist1` / `pd_dist2` / `pd_dist_decay` LFO on those waves steps audibly, as the Swift envelope already does within a hit. That is the engine's sound, not a smoothing fault. The click sweeps run at the default waves (Sawtooth and Double Sine). FM operators above Nyquist (pitch x ratio up to 32 kHz) alias as in Swift.

## Review Focus

1. **Full FM feedback.** `op2_feedback` 1 (FM2Op, algorithms 2 and 4) and every FM4Op op at feedback 1, in every algorithm: chaotic in theory, must still match Swift (ruling 2). Tests in Tasks 2 and 3.
2. **The fifth menu param reaches the voice.** FM4Op `op4_wave` is `disc[4]`. Changing it must change the streamed hit and match Swift; the registry capacity test fails if a future engine overflows `disc`. Tests in Tasks 1 and 3.
3. **Out-of-range menu values from a preset file.** `fm_algo` 0 or 99, a wave of -1 or `Int32.max`: finite output, rendered exactly as the nearest valid value (ruling 4). Helper in Task 1, used in Tasks 2-4.
4. **Attack LFO after the ramp.** An `fm_attack` offset that starts after the attack has finished must leave the hit bit-identical (no re-attack, ruling 3). Test in Task 2.
5. **Decay LFO starting mid-hit.** Samples before the first modulated block stay bit-identical to the unmodulated hit, and the level does not jump at the latch (ruling 2). Test in Task 2.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyDSP/include/GroovyDSP.h` (modify) | `GDSP_DISC_SLOTS = 8`, `disc[8]`; ids 8, 9, 10. |
| `Sources/GroovyDSP/GroovyDSP.cpp` (modify) | ABI 4. |
| `Sources/GroovyDSP/DSPCore.h` (modify) | `ExactDecay`, `AttackRamp`, `clampDisc`. |
| `Sources/GroovyDSP/FM.h/.cpp` (create) | `fmWave`, `FM2Voice` + `kFM2Slots` (Task 2), `FM4Voice` + `kFM4Slots` (Task 3). |
| `Sources/GroovyDSP/PhaseDist.h/.cpp` (create) | `PhaseDistVoice`, `kPhaseDistSlots`. |
| `Sources/GroovyDSP/EngineTable.cpp`, `Voices.h`, `Voices.cpp` (modify) | Register and dispatch the three engines. |
| `Sources/GroovyBox/DSP/DSPEnvelope.swift` (modify) | `expDecayEnvelopeScalar`, `attackRampScalar`. |
| `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`, `FM4OpEngine.swift`, `PhaseDistEngine.swift` (modify) | Scalar envelopes, `highpassDouble`, `streamKind`. |
| `Sources/GroovyBox/SynthEngines/StreamedEngines.swift` (modify) | Three registry entries. |
| `Tests/GroovyBoxTests/Support/StreamedFidelity.swift` (modify) | `checkHostileDiscrete`. |
| `Tests/GroovyBoxTests/Support/StreamedSweep.swift` (modify) | `StreamedSmoothing` takes optional params. |
| `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`, `GroovyDSPScaffoldTests.swift` (modify) | ABI 4, capacity, scalar helpers. |
| `Tests/GroovyBoxTests/FM2StreamTests.swift`, `FM4StreamTests.swift`, `PhaseDistStreamTests.swift` (create) | Per-engine tests. |
| `Tests/GroovyBoxTests/StreamedKitTests.swift` (modify) | Mixed B4 allocation test. |
| `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (modify) | FM2Op, FM4Op, FM4Op heavy, PhaseDist cases. |
| Docs (Task 5) | `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, the spec. |

Voice sizes: each voice is a `Smoother` (384 bytes) plus under 300 bytes of state, so `VoiceSet` grows by about 2 KB and the handle by about 70 KB (from 2.00 MB). Task 5 records the measured `sizeof` values.

---

### Task 1: Groundwork (disc capacity, exact envelopes, test helpers)

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/GroovyDSP.cpp`, `Sources/GroovyDSP/DSPCore.h`, `Sources/GroovyBox/DSP/DSPEnvelope.swift`, `Tests/GroovyBoxTests/Support/StreamedFidelity.swift`, `Tests/GroovyBoxTests/Support/StreamedSweep.swift`
- Test: `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`, `Tests/GroovyBoxTests/GroovyDSPScaffoldTests.swift`

**Interfaces:**
- Consumes: nothing new.
- Produces:
  - C: `GDSP_DISC_SLOTS = 8`; `GDSPParams.disc[8]`; `GDSP_ENGINE_FM2 = 8`, `GDSP_ENGINE_FM4 = 9`, `GDSP_ENGINE_PHASEDIST = 10`; `gdsp_abi_version() == 4`.
  - C++ (`DSPCore.h`): `struct ExactDecay { void trigger(float decay, float sr); void set(int i, float decay, float sr); float next(int i); }`, `struct AttackRamp { float next(float attack, float sr); }`, `int clampDisc(int32_t v, int lo, int hi)`.
  - Swift: `func expDecayEnvelopeScalar(into: inout [Float], count: Int, decay: Float, sampleRate: Int)`, `func attackRampScalar(into: inout [Float], count: Int, attack: Float, sampleRate: Float)`, `StreamedFidelity.checkHostileDiscrete(_:kind:)`, `StreamedSmoothing.difference(_:slot:note:params:)`.

- [ ] **Step 1: Write the failing tests**

In `GroovyDSPFoundationTests.swift` and `GroovyDSPScaffoldTests.swift`, change `#expect(gdsp_abi_version() == 3)` to `== 4`. Add to `GroovyDSPFoundationTests` (inside the suite struct):

```swift
    @Test("every registry entry's menu params fit GDSPParams.disc (B4 ruling 4)")
    func discreteCapacity() {
        #expect(Int(GDSP_DISC_SLOTS) == 8)
        #expect(MemoryLayout.size(ofValue: GDSPParams().disc) == Int(GDSP_DISC_SLOTS) * 4)
        for e in StreamedEngines.registry {
            #expect(e.discreteKeys.count <= Int(GDSP_DISC_SLOTS), "\(e.name)")
        }
    }

    @Test("scalar envelope helpers track the vDSP ones (B4 rulings 2, 3)")
    func scalarEnvelopes() {
        var a = [Float](repeating: 0, count: 44100), b = a
        expDecayEnvelope(into: &a, count: 44100, decay: 0.3, sampleRate: 44100)
        expDecayEnvelopeScalar(into: &b, count: 44100, decay: 0.3, sampleRate: 44100)
        #expect(zip(a, b).allSatisfy { abs($0 - $1) <= 1e-6 })
        #expect(b[100] == exp(Float(100) * (-1.0 / (Float(44100) * 0.3))))
        var r = [Float](repeating: 0, count: 1000)
        attackRampScalar(into: &r, count: 1000, attack: 0.003, sampleRate: 44100)
        let step: Float = 1.0 / (Float(44100) * 0.003)
        #expect(r[0] == 0 && r[66] == Float(66) * step && r[999] == 1)
    }
```

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | tail -3`
Expected: compile errors (`GDSP_DISC_SLOTS`, `expDecayEnvelopeScalar` not found).

- [ ] **Step 3: C API**

In `include/GroovyDSP.h`:

```c
enum { GDSP_SYNTH_SLOTS = 32, GDSP_AUX_SLOTS = 16, GDSP_DISC_SLOTS = 8 };
enum { GDSP_ENGINE_NONE = 0, GDSP_ENGINE_WAVEGUIDE = 1, GDSP_ENGINE_PITCHSWEEP = 2,
       GDSP_ENGINE_DUALOSC = 3, GDSP_ENGINE_METALLIC = 4, GDSP_ENGINE_LAYERED = 5,
       GDSP_ENGINE_KARPLUS = 6, GDSP_ENGINE_MODAL = 7, GDSP_ENGINE_FM2 = 8,
       GDSP_ENGINE_FM4 = 9, GDSP_ENGINE_PHASEDIST = 10 };

typedef struct {
    float cont[32];      /* continuous params, engine slot order */
    int32_t disc[8];     /* discrete params, registry discreteKeys order
                            (Waveguide: disc[0] = excite); GDSP_DISC_SLOTS */
} GDSPParams;
```

In `GroovyDSP.cpp`: `return 4;`. Search the C++ sources for any other `disc[4]` or literal 4 tied to the discrete array (`grep -n "disc" Sources/GroovyDSP/*.cpp Sources/GroovyDSP/*.h`) and change it to `GDSP_DISC_SLOTS`.

- [ ] **Step 4: C++ helpers**

Append to `Sources/GroovyDSP/DSPCore.h`, before the closing namespace brace:

```cpp
/// Discrete param clamped to [lo, hi] at trigger (B4 ruling 4), like
/// Swift's max(lo, min(hi, Int(...))).
inline int clampDisc(int32_t v, int lo, int hi) GDSP_NONBLOCKING {
    return v < lo ? lo : (v > hi ? hi : int(v));
}

/// Swift's scalar envelope exp(Float(i) * rate) (expDecayEnvelopeScalar),
/// verbatim while the live decay equals its trigger value, so FM feedback
/// loops stay bit-exact (B4 ruling 2). set() runs at each coefficient
/// update; the first time the live decay differs it latches a DecayEnv
/// started at the current level, so the rate changes and the level does
/// not jump. Call next(i) once per sample.
struct ExactDecay {
    float decay0 = 1, rate0 = 0;
    bool latched = false;
    DecayEnv env;
    void trigger(float decay, float sr) GDSP_NONBLOCKING {
        decay0 = decay;
        rate0 = -1.0f / (sr * std::fmax(decay, 0.0001f));
        latched = false;
        env = DecayEnv{};
    }
    void set(int i, float decay, float sr) GDSP_NONBLOCKING {
        if (!latched && decay != decay0) {
            latched = true;
            env.value = double(std::exp(float(i) * rate0));
        }
        if (latched) { env.set(decay, sr); }
    }
    float next(int i) GDSP_NONBLOCKING { return latched ? env.next() : std::exp(float(i) * rate0); }
};

/// Swift's scalar attack ramp min(max(Float(i) * step, 0), 1) with
/// step = 1 / (sr * attack) (attackRampScalar; B4 ruling 3). While the
/// step is constant the double accumulator holds i * step exactly, so
/// float(acc) is Swift's correctly rounded product. A live step changes
/// the slope without a jump; once at 1 the ramp stays there (no re-attack).
struct AttackRamp {
    double acc = 0;
    bool done = false;
    float next(float attack, float sr) GDSP_NONBLOCKING {
        if (done) { return 1.0f; }
        float v = float(acc);
        if (v >= 1.0f) { done = true; return 1.0f; }
        acc += double(1.0f / (sr * std::fmax(attack, 0.0001f)));
        return v;
    }
};
```

- [ ] **Step 5: Swift helpers**

Append to `Sources/GroovyBox/DSP/DSPEnvelope.swift`:

```swift
/// Scalar `expDecayEnvelope`: `exp(Float(i) * rate)` with libm `expf` per
/// sample instead of `vvexpf`. Streamed-engine references use it where the
/// C++ voice must match bit for bit (C++ `ExactDecay`; B4 ruling 2).
func expDecayEnvelopeScalar(into output: inout [Float], count: Int, decay: Float, sampleRate: Int) {
    let sr = Float(sampleRate)
    let d = max(decay, Const.minDecay)
    let rate = -1.0 / (sr * d)
    for i in 0..<count { output[i] = exp(Float(i) * rate) }
}

/// Scalar attack ramp `min(max(Float(i) * step, 0), 1)`, step
/// `1 / (sr * attack)`, replacing `vDSP_vramp` + `vDSP_vclip` in streamed
/// references (C++ `AttackRamp`; B4 ruling 3).
func attackRampScalar(into output: inout [Float], count: Int, attack: Float, sampleRate sr: Float) {
    let step: Float = 1.0 / (sr * attack)
    for i in 0..<count { output[i] = min(max(Float(i) * step, 0), 1) }
}
```

- [ ] **Step 6: Test helpers**

In `Tests/GroovyBoxTests/Support/StreamedSweep.swift`, give `StreamedSmoothing.difference` and `render` an optional params argument (default behaviour unchanged):

```swift
    static func difference(_ e: any SynthEngine, slot: Int, note: Int32 = -1,
                           params: [String: Double]? = nil) -> (before: Float, after: Float) {
        let on = render(e, slot: slot, note: note, smooth: true, params: params)
        let off = render(e, slot: slot, note: note, smooth: false, params: params)
        // ... unchanged ...
    }

    static func render(_ e: any SynthEngine, slot: Int, note: Int32, smooth: Bool,
                       params: [String: Double]? = nil) -> [Float] {
        // ... as before, but:
        var s = StreamedEngines.setup(engine: e, params: params ?? e.defaultParams, drift: 0, trackName: "kick")
        // ... unchanged ...
    }
```

Add to `StreamedFidelity` (after `checkHostile`):

```swift
    /// Out-of-range discrete params (presets are decoded unclamped) render
    /// finite, and exactly as the nearest valid value (B4 ruling 4: the
    /// voice clamps at trigger).
    static func checkHostileDiscrete(_ engine: any SynthEngine, kind: Int32) {
        let keys = StreamedEngines.entry(kind: kind)?.discreteKeys ?? []
        let n = hitLength(engine)
        func render(_ p: inout GDSPParams) -> [Float] {
            let g = gdsp_calibrate(kind, &p, 0, Int32(sr))
            var out = [Float](repeating: 0, count: n)
            _ = gdsp_render_hit(kind, &p, 0, g, seed, Int32(sr), &out, Int32(n))
            return out
        }
        for (k, key) in keys.enumerated() {
            let r = engine.paramRanges[key]!
            let lo = Int32(r.lowerBound), hi = Int32(r.upperBound)
            for (bad, edge) in [(Int32.min, lo), (lo - 1, lo), (hi + 1, hi), (Int32.max, hi)] {
                var p = StreamedEngines.gdspParams(engine: engine, params: engine.defaultParams)
                var q = p
                withUnsafeMutableBytes(of: &p.disc) { $0.bindMemory(to: Int32.self)[k] = bad }
                withUnsafeMutableBytes(of: &q.disc) { $0.bindMemory(to: Int32.self)[k] = edge }
                let a = render(&p), b = render(&q)
                #expect(a.allSatisfy { $0.isFinite }, "\(engine.name) \(key)=\(bad)")
                #expect(a == b, "\(engine.name) \(key)=\(bad) renders as \(edge)")
            }
        }
    }
```

- [ ] **Step 7: Run, full suite, commit**

Run: `swift test --filter GroovyDSPFoundationTests`, then `swift test --filter GroovyDSPScaffoldTests`. Expected: PASS.

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests
git commit -m "refactor: grow discrete params to 8, add exact envelope helpers"
```

---

### Task 2: FM2Op streams

**Files:**
- Create: `Sources/GroovyDSP/FM.h`, `Sources/GroovyDSP/FM.cpp`, `Tests/GroovyBoxTests/FM2StreamTests.swift`
- Modify: `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 `ExactDecay`, `AttackRamp`, `clampDisc`, `GDSP_ENGINE_FM2`, `expDecayEnvelopeScalar`, `attackRampScalar`, `checkHostileDiscrete`, `StreamedSmoothing.difference(params:)`. From B2/B3: `Smoother`, `HighpassD`, `saturate`, `kSwiftPi`, `VoiceInit`, `highpassDouble`, `StreamedFidelity`, `StreamedSweep`.
- Produces: `gdsp::fmWave(float phase, int wave)` (all 8 waves; Task 3 uses it), `gdsp::FM2Voice`, `kFM2Slots`, `F2_*` slot enum, `FM2OpEngine.streamKind`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/FM2StreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("FM2Op stream")
struct FM2StreamTests {
    static let engine = FM2OpEngine()
    static let kind = Int32(GDSP_ENGINE_FM2)

    /// Params for one slot's smoothing and sweep checks: op2_feedback acts
    /// only in the feedback algorithms (2 and 4).
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key == "op2_feedback" { p["fm_algo"] = 2 }
        return p
    }

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "fm_pitch")
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(FM2OpEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    /// Spec: tonal engines at notes 0, 10 and 20. Note 0 (C1, 32.7 Hz) is
    /// below fm_pitch's range (ruling 10) and must still match.
    @Test("bass notes match the Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams,
                               hz: Const.bassNotes[name]!)
    }

    @Test("full op2 feedback matches in every algorithm (ruling 2)", arguments: 1...4)
    func feedbackMax(algo: Int) {
        var p = Self.engine.defaultParams
        p["fm_algo"] = Double(algo)
        p["op2_feedback"] = 1
        p["op2_level"] = 1
        StreamedFidelity.check(Self.engine, "algo \(algo) feedback 1", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("out-of-range menu values render as the nearest valid one")
    func hostileDiscrete() { StreamedFidelity.checkHostileDiscrete(Self.engine, kind: Self.kind) }

    @Test("tonal setup: one calibration per note")
    func tonalSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "bass")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count > 1)
    }

    @Test("an attack LFO after the ramp has ended changes nothing (ruling 3)")
    func attackAfterRamp() {
        let slot = 1
        #expect(Self.key(slot) == "fm_attack")
        let p = Self.engine.defaultParams
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0)
        // Block 10 starts at 5120 samples; the longest attack (0.05 s) ends at 2205.
        let late = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 1, fromBlock: 10)
        #expect(plain == late)
        let early = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 1)
        #expect(early != plain)
    }

    @Test("a decay LFO from mid-hit keeps the samples before it exact, without a jump (ruling 2)")
    func decayLatch() {
        let slot = 6
        #expect(Self.key(slot) == "op1_decay")
        let p = Self.engine.defaultParams
        let from = 8, start = 8 * 512
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0.5, fromBlock: from)
        #expect(Array(plain[0..<start]) == Array(mod[0..<start]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
        let maxStep = zip(plain.dropFirst(), plain).map { abs($0 - $1) }.max() ?? 0
        for i in start..<(start + 64) { #expect(abs(mod[i] - mod[i - 1]) <= 2 * maxStep, "sample \(i)") }
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let k = Self.key(slot)
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.params(for: k))
            #expect(d.before == 0, "\(k)")
            #expect(d.after > 0, "\(k)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 7).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: Array(0..<11))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let p = Self.params(for: k)
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter FM2StreamTests`
Expected: failures (`gdsp_slot_count(8) == 0`, sweep table empty).

- [ ] **Step 3: The Swift reference**

In `FM2OpEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_FM2) }`.
- Replace both `expDecayEnvelope(into: ...)` calls with `expDecayEnvelopeScalar(into: ...)` (same arguments).
- Replace the attack block (from `var attackRamp = [Float](...)` through the `vDSP_vclip` call) with:

```swift
        // Scalar attack ramp (B4 ruling 3): the C++ AttackRamp matches it bit for bit.
        var attackEnvArray = [Float](repeating: 0, count: n)
        attackRampScalar(into: &attackEnvArray, count: n, attack: attack, sampleRate: sr)
```

- Replace `var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)` and its `processInPlace` line with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)` (ruling 6).
- Change nothing else.

Registry entry in `StreamedEngines.registry`:
`Entry(name: "FM2Op", kind: Int32(GDSP_ENGINE_FM2), discreteKeys: ["fm_algo", "op1_wave", "op2_wave"]),`

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/FM.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

/// FM2OpEngine / FM4OpEngine fmWaveform, verbatim. Waves 0-3 are shared;
/// 4-7 are FM4Op only. Swift max(0, s) is `s >= 0 ? s : 0`.
inline float fmWave(float phase, int wave) GDSP_NONBLOCKING {
    float s = std::sin(phase);
    switch (wave) {
    case 1: return s >= 0 ? s : 0.0f;
    case 2: return std::fabs(s);
    case 3: return s * s;
    case 4: { float t = std::sin(phase * 2); return t >= 0 ? t : 0.0f; }
    case 5: {
        float two = std::sin(phase * 2);
        float p = std::fmod(phase, 2 * kSwiftPi);
        float pp = p < 0 ? p + 2 * kSwiftPi : p;
        return pp < kSwiftPi ? two : 0.0f;
    }
    case 6: { float h = s >= 0 ? s : 0.0f; return h * h; }
    case 7: { float a = std::fabs(s); return a * a; }
    default: return s;
    }
}

enum F2Slot : int {
    F2_PITCH = 0, F2_ATTACK, F2_DRIVE, F2_HP, F2_OP1_FREQ, F2_OP1_LEVEL, F2_OP1_DECAY,
    F2_OP2_FREQ, F2_OP2_LEVEL, F2_OP2_DECAY, F2_OP2_FEEDBACK, F2_SLOT_COUNT
};

/// Must match FM2OpEngine.paramRanges and ParamCurve.knobCurve(for:).
/// fm_pitch is the pitch slot (B4 ruling 1).
inline constexpr SlotInfo kFM2Slots[F2_SLOT_COUNT] = {
    {"fm_pitch", 40, 2000, 2}, {"fm_attack", 0.001f, 0.05f, 1}, {"fm_drive", 0.5f, 11, 1},
    {"fm_hp", 20, 400, 1}, {"op1_freq", 0.5f, 16, 2}, {"op1_level", 0, 1, 1},
    {"op1_decay", 0.01f, 2, 2}, {"op2_freq", 0.5f, 16, 2}, {"op2_level", 0, 1, 1},
    {"op2_decay", 0.01f, 2, 2}, {"op2_feedback", 0, 1, 1},
};

/// Streamed port of FM2OpEngine.render (Swift), per sample. disc: algo,
/// op1 wave, op2 wave (B4 ruling 5), clamped at trigger.
struct FM2Voice {
    int algo = 1, wave1 = 0, wave2 = 0, i = 0, hitLength = 44100;
    float sr = 44100, gain = 1;
    float phase1 = 0, phase2 = 0, op2Prev = 0;
    AttackRamp attack;
    ExactDecay env1, env2;
    HighpassD hp;
    float lastHp = -1;
    Smoother sm;

    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/FM.cpp`:

```cpp
#include "FM.h"

namespace gdsp {

void FM2Voice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    algo = clampDisc(in.disc[0], 1, 4);
    wave1 = clampDisc(in.disc[1], 0, 3);
    wave2 = clampDisc(in.disc[2], 0, 3);
    phase1 = 0; phase2 = 0; op2Prev = 0;
    attack = AttackRamp{};
    env1.trigger(in.cont[F2_OP1_DECAY], sr);
    env2.trigger(in.cont[F2_OP2_DECAY], sr);
    hp.reset(); lastHp = -1;
}

float FM2Voice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, F2_SLOT_COUNT, frames);
    const float *c = sm.cur;
    const float twoPi = kSwiftPi * 2;
    const bool fbOn = algo == 2 || algo == 4;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            env1.set(i, c[F2_OP1_DECAY], sr);
            env2.set(i, c[F2_OP2_DECAY], sr);
            if (c[F2_HP] != lastHp) { hp.set(c[F2_HP], sr); lastHp = c[F2_HP]; }
        }
        float att = attack.next(c[F2_ATTACK], sr);
        float e1 = att * env1.next(i);
        float e2 = att * env2.next(i);

        float fb = fbOn ? (op2Prev * c[F2_OP2_FEEDBACK]) * twoPi : 0.0f;
        float op2Out = fmWave(phase2 + fb, wave2) * e2;
        op2Prev = op2Out;
        float sig;
        if (algo <= 2) {            // serial: op2 modulates op1
            float mod = (op2Out * c[F2_OP2_LEVEL]) * twoPi;
            sig = (fmWave(phase1 + mod, wave1) * e1) * c[F2_OP1_LEVEL];
        } else {                    // parallel: both carriers
            float out1 = (fmWave(phase1, wave1) * e1) * c[F2_OP1_LEVEL];
            float out2 = op2Out * c[F2_OP2_LEVEL];
            sig = out1 + out2;
        }
        float pitch = c[F2_PITCH];
        phase1 += (twoPi * (pitch * c[F2_OP1_FREQ])) / sr;
        phase2 += (twoPi * (pitch * c[F2_OP2_FREQ])) / sr;

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[F2_DRIVE]) * 0.45f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes (keep them true when editing):
- Swift `env1 = attackEnv * op1EnvDecay` (vDSP_vmul a * b); `fb = op2Prev * op2Feedback * twoPi`; serial `fmWaveform(op1Phase + mod, w) * env1 * op1Level`; parallel `out1 + out2`; `op1Phase += twoPi * freq1 / sr` with `freq1 = pitch * op1Freq`. Swift evaluates left to right, as written above.
- Swift's pitch is `note_hz` unclamped; the pool passes the note pitch in the pitch slot unclamped while unmodulated (ruling 10).
- The final `* 0.45` follows the saturation, as Swift's `vDSP_vsmul` does.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "FM.h"` and add `{GDSP_ENGINE_FM2, kFM2Slots, F2_SLOT_COUNT, true, F2_PITCH, -1},`.
- `Voices.h`: `#include "FM.h"` and add `FM2Voice f2;` to `VoiceSet`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_FM2: v.f2.trigger(in); break;` in `voiceTrigger`
  - `case GDSP_ENGINE_FM2: return v.f2.render(live, out, frames, false);` in `voiceRender`
  - `case GDSP_ENGINE_FM2: v.f2.render(live, out, frames, true); break;` in `voicePreSaturation`
  - `case GDSP_ENGINE_FM2: return true;   // no whole-buffer constants` in `voicePrepare`

Run `xcodegen generate`.

- [ ] **Step 6: Fidelity**

Run `swift test --filter FM2StreamTests`. Every fidelity, notes and feedback case must pass. Expect the operator loop to be bit-exact unmodulated (ruling 2), so errors should be far below -60 dB (roughly -100 dB or lower, from the output high-pass and gain).
- If a case misses, bisect by stage with a throwaway local edit that returns early from both the Swift render and the C++ voice: envelopes, op2, op1, high-pass. A large error in the loop means an expression-order or envelope mismatch; fix the port, do not loosen the bound.
- Record the worst case per group (spec cases, notes, feedback) in the report.

- [ ] **Step 7: Sweep table**

Measure `StreamedSweep.ratio` shipped and mutant for each of the 11 slots, with `Self.params(for:)` and `cut` 2048 (after the attack). Fill `sweepCases` by B2 ruling 6: if mutant / shipped >= 2, k = sqrt(shipped x mutant) and provable; otherwise k = 2.5 x shipped, not provable. Put the measured numbers in a doc comment above the table (slot, params, cut, shipped, mutant, m/s, provable, k). `fm_attack` acts only during the ramp, so it will not be provable at cut 2048; that is expected. Run again: all PASS.

- [ ] **Step 8: Full suite and commit**

FM2Op now streams wherever it is used. A test that needed FM2Op as a cached sample is a cache-mechanics test: move it to `CachedTestEngine(tonal: true)` (as B2 Task 3 did) and name it in the report. Do not weaken any assertion.

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream FM2Op through the C++ voice pool"
```

---

### Task 3: FM4Op streams

**Files:**
- Create: `Tests/GroovyBoxTests/FM4StreamTests.swift`
- Modify: `Sources/GroovyDSP/FM.h`, `Sources/GroovyDSP/FM.cpp`, `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`

**Interfaces:**
- Consumes: Task 1 helpers and `GDSP_ENGINE_FM4`; Task 2 `fmWave` (in `FM.h`), `FM2StreamTests` as the test pattern.
- Produces: `gdsp::FM4Voice`, `kFM4Slots`, `F4_*` slot enum, `f4Slot(op, field)`, `FM4OpEngine.streamKind`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/FM4StreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("FM4Op stream")
struct FM4StreamTests {
    static let engine = FM4OpEngine()
    static let kind = Int32(GDSP_ENGINE_FM4)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "fm_pitch")
        #expect(gdsp_slot_count(Self.kind) == 23)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(FM4OpEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("bass notes match the Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams,
                               hz: Const.bassNotes[name]!)
    }

    @Test("every op at full feedback matches in every algorithm (ruling 2)", arguments: 1...8)
    func feedbackMax(algo: Int) {
        var p = Self.engine.defaultParams
        p["fm_algo"] = Double(algo)
        for op in 1...4 { p["op\(op)_feedback"] = 1 }
        StreamedFidelity.check(Self.engine, "algo \(algo) feedback 1", p)
    }

    @Test("every waveform on all four ops matches", arguments: 0...7)
    func allOpsWave(wave: Int) {
        var p = Self.engine.defaultParams
        for op in 1...4 { p["op\(op)_wave"] = Double(wave) }
        StreamedFidelity.check(Self.engine, "all ops wave \(wave)", p)
    }

    /// op4_wave is disc[4], past the old 4-entry array (ruling 4).
    @Test("the fifth menu param (op4_wave) reaches the voice")
    func op4WaveReaches() {
        var a = Self.engine.defaultParams, b = a
        a["op4_wave"] = 0
        b["op4_wave"] = 3
        #expect(StreamedFidelity.streamed(Self.engine, a) != StreamedFidelity.streamed(Self.engine, b))
        StreamedFidelity.check(Self.engine, "op4_wave 3", b)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("out-of-range menu values render as the nearest valid one")
    func hostileDiscrete() { StreamedFidelity.checkHostileDiscrete(Self.engine, kind: Self.kind) }

    @Test("tonal setup: one calibration per note")
    func tonalSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "bass")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count > 1)
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot)
            #expect(d.before == 0, "\(Self.key(slot))")
            #expect(d.after > 0, "\(Self.key(slot))")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 6).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: Array(0..<23))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let shipped = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
```

At defaults (algorithm 1, a 4-3-2-1 chain) every op and every feedback slot is live, so the smoothing and sweep checks need no per-slot params. If one does, add a `params(for:)` override as `FM2StreamTests` does and say why in a comment.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter FM4StreamTests`
Expected: failures (`gdsp_slot_count(9) == 0`).

- [ ] **Step 3: The Swift reference**

In `FM4OpEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_FM4) }`.
- Replace the body of `buildEnv` with the scalar helpers (rulings 2 and 3):

```swift
    /// Build a per-op AD envelope: attack ramp clamped to [0,1] times exp
    /// decay, both scalar so the C++ voice matches bit for bit (B4 rulings 2, 3).
    private func buildEnv(attack: Float, decay: Float, n: Int,
                           sr: Float, sampleRate: Int) -> [Float] {
        var decayEnv = [Float](repeating: 0, count: n)
        expDecayEnvelopeScalar(into: &decayEnv, count: n, decay: decay, sampleRate: sampleRate)
        var attackEnv = [Float](repeating: 0, count: n)
        attackRampScalar(into: &attackEnv, count: n, attack: attack, sampleRate: sr)
        var env = [Float](repeating: 0, count: n)
        for i in 0..<n { env[i] = attackEnv[i] * decayEnv[i] }
        return env
    }
```

- Replace the `BiquadFilter.highpass` lines with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)`.
- Change nothing else.

Registry entry:
`Entry(name: "FM4Op", kind: Int32(GDSP_ENGINE_FM4), discreteKeys: ["fm_algo", "op1_wave", "op2_wave", "op3_wave", "op4_wave"]),`

- [ ] **Step 4: The C++ voice**

Append to `FM.h` (inside the namespace):

```cpp
enum F4Slot : int { F4_PITCH = 0, F4_DRIVE, F4_HP, F4_OP_BASE, F4_SLOT_COUNT = F4_OP_BASE + 4 * 5 };
/// Per-op fields; op 0-3 is op1-op4.
enum F4Field : int { F4_FREQ = 0, F4_LEVEL, F4_ATTACK, F4_DECAY, F4_FEEDBACK };
inline constexpr int f4Slot(int op, int field) { return F4_OP_BASE + 5 * op + field; }

/// Must match FM4OpEngine.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kFM4Slots[F4_SLOT_COUNT] = {
    {"fm_pitch", 40, 2000, 2}, {"fm_drive", 0.5f, 11, 1}, {"fm_hp", 20, 400, 1},
    {"op1_freq", 0.5f, 16, 2}, {"op1_level", 0, 1, 1}, {"op1_attack", 0.001f, 0.5f, 1},
    {"op1_decay", 0.01f, 2, 2}, {"op1_feedback", 0, 1, 1},
    {"op2_freq", 0.5f, 16, 2}, {"op2_level", 0, 1, 1}, {"op2_attack", 0.001f, 0.5f, 1},
    {"op2_decay", 0.01f, 2, 2}, {"op2_feedback", 0, 1, 1},
    {"op3_freq", 0.5f, 16, 2}, {"op3_level", 0, 1, 1}, {"op3_attack", 0.001f, 0.5f, 1},
    {"op3_decay", 0.01f, 2, 2}, {"op3_feedback", 0, 1, 1},
    {"op4_freq", 0.5f, 16, 2}, {"op4_level", 0, 1, 1}, {"op4_attack", 0.001f, 0.5f, 1},
    {"op4_decay", 0.01f, 2, 2}, {"op4_feedback", 0, 1, 1},
};

/// Streamed port of FM4OpEngine.render (Swift), per sample. disc: algo,
/// op1-op4 waves (B4 ruling 5), clamped at trigger. The routing tables
/// are resolved at trigger into per-op modulator lists in Swift's edge
/// order, so the phase sums add in the same order.
struct FM4Voice {
    int algo = 1, i = 0, hitLength = 44100;
    int wave[4] = {};
    int inCount[4] = {}, inSrc[4][3] = {};   // 0-based modulators of each op
    int carrierCount = 1, carriers[4] = {};
    float sr = 44100, gain = 1;
    float phase[4] = {}, outv[4] = {}, prev[4] = {};
    AttackRamp attack[4];
    ExactDecay env[4];
    HighpassD hp;
    float lastHp = -1;
    Smoother sm;

    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};
```

Append to `FM.cpp` (inside the namespace):

```cpp
namespace {
/// FM4OpEngine.algoEdges / algoCarriers (1-based ops), verbatim.
struct Edge { int src, tgt; };
constexpr Edge kEdges[8][3] = {
    {{4, 3}, {3, 2}, {2, 1}}, {{4, 2}, {3, 2}, {2, 1}}, {{4, 3}, {3, 1}, {2, 1}},
    {{4, 3}, {2, 1}, {0, 0}}, {{4, 1}, {3, 1}, {2, 1}}, {{4, 3}, {0, 0}, {0, 0}},
    {{3, 2}, {0, 0}, {0, 0}}, {{0, 0}, {0, 0}, {0, 0}},
};
constexpr int kEdgeCount[8] = {3, 3, 3, 2, 3, 1, 1, 0};
constexpr int kCarriers[8][4] = {
    {1}, {1}, {1}, {1, 3}, {1}, {1, 2, 3}, {1, 2, 4}, {1, 2, 3, 4},
};
constexpr int kCarrierCount[8] = {1, 1, 1, 2, 1, 3, 3, 4};
}

void FM4Voice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    algo = clampDisc(in.disc[0], 1, 8);
    for (int op = 0; op < 4; ++op) {
        wave[op] = clampDisc(in.disc[1 + op], 0, 7);
        inCount[op] = 0;
        phase[op] = 0; outv[op] = 0; prev[op] = 0;
        attack[op] = AttackRamp{};
        env[op].trigger(in.cont[f4Slot(op, F4_DECAY)], sr);
    }
    const int a = algo - 1;
    for (int e = 0; e < kEdgeCount[a]; ++e) {
        int tgt = kEdges[a][e].tgt - 1;
        inSrc[tgt][inCount[tgt]++] = kEdges[a][e].src - 1;
    }
    carrierCount = kCarrierCount[a];
    for (int k = 0; k < carrierCount; ++k) { carriers[k] = kCarriers[a][k] - 1; }
    hp.reset(); lastHp = -1;
}

float FM4Voice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, F4_SLOT_COUNT, frames);
    const float *c = sm.cur;
    const float twoPi = kSwiftPi * 2;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            for (int op = 0; op < 4; ++op) { env[op].set(i, c[f4Slot(op, F4_DECAY)], sr); }
            if (c[F4_HP] != lastHp) { hp.set(c[F4_HP], sr); lastHp = c[F4_HP]; }
        }
        // Ops in topological order 4 -> 1 (every edge has src > tgt).
        for (int op = 3; op >= 0; --op) {
            float ph = phase[op];
            ph += (prev[op] * c[f4Slot(op, F4_FEEDBACK)]) * twoPi;
            for (int j = 0; j < inCount[op]; ++j) {
                int s = inSrc[op][j];
                ph += (outv[s] * c[f4Slot(s, F4_LEVEL)]) * twoPi;
            }
            float e = attack[op].next(c[f4Slot(op, F4_ATTACK)], sr) * env[op].next(i);
            outv[op] = fmWave(ph, wave[op]) * e;
        }
        for (int op = 0; op < 4; ++op) { prev[op] = outv[op]; }
        float sig = 0;
        for (int k = 0; k < carrierCount; ++k) {
            int cr = carriers[k];
            sig += outv[cr] * c[f4Slot(cr, F4_LEVEL)];
        }
        for (int op = 0; op < 4; ++op) {
            phase[op] += ((twoPi * c[F4_PITCH]) * c[f4Slot(op, F4_FREQ)]) / sr;
        }

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[F4_DRIVE]) * 0.45f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}
```

Mirroring notes (keep them true when editing):
- Swift adds the feedback term even when the feedback is 0 (`phaseIn += prev * fb * twoPi`), then each incoming edge in `algoEdges` order: `phaseIn += out[src] * opLevel[src] * twoPi`. The C++ order is the same.
- Swift `out[op] = s * env[op][i]` with `env = attack * decay`; carriers sum from 0 in `algoCarriers` order; `dPhase = twoPi * pitch * opFreq / sr` evaluates `((twoPi * pitch) * ratio) / sr`, which differs from FM2Op's order on purpose.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `{GDSP_ENGINE_FM4, kFM4Slots, F4_SLOT_COUNT, true, F4_PITCH, -1},`.
- `Voices.h`: add `FM4Voice f4;` to `VoiceSet`.
- `Voices.cpp`: the four `case GDSP_ENGINE_FM4:` lines, as for FM2 (`v.f4`).

- [ ] **Step 6: Measure, set the sweep table, run**

1. Run `swift test --filter FM4StreamTests`. Every fidelity case must pass, by the bisect-and-fix procedure of Task 2 Step 6 (stages: per-op envelopes, op 4 to op 1, carrier sum, high-pass). Record the worst case per group.
2. Sweep table: the 23 slots with `cut` 2048. op4's defaults decay fast (0.04 s), so its slots may show nothing at 2048; give a slot its own cut (for example 256) or params where needed, as in B3 ruling N, and say so in the doc comment. Fill `sweepCases` by B2 ruling 6, measured numbers in the doc comment.
3. Run again: all PASS.

- [ ] **Step 7: Full suite and commit**

As in Task 2 Step 8 (move any cache-mechanics test that used FM4Op to `CachedTestEngine`).

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream FM4Op through the C++ voice pool"
```

---

### Task 4: PhaseDist streams

**Files:**
- Create: `Sources/GroovyDSP/PhaseDist.h`, `Sources/GroovyDSP/PhaseDist.cpp`, `Tests/GroovyBoxTests/PhaseDistStreamTests.swift`
- Modify: `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/PhaseDistEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 helpers and `GDSP_ENGINE_PHASEDIST`; Task 2 test pattern. From B2/B3: `Biquad`, `HighpassD`, `saturate`, `kSwiftPi`.
- Produces: `gdsp::PhaseDistVoice`, `kPhaseDistSlots`, `PD_*` slot enum, `PhaseDistEngine.streamKind`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/PhaseDistStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("PhaseDist stream")
struct PhaseDistStreamTests {
    static let engine = PhaseDistEngine()
    static let kind = Int32(GDSP_ENGINE_PHASEDIST)

    /// Params for one slot's smoothing and sweep checks: pd_res_freq acts
    /// only in the Resonance waves (5-7).
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key == "pd_res_freq" { p["pd_wave1"] = 5 }
        return p
    }

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "pd_pitch")
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(PhaseDistEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("bass notes match the Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams,
                               hz: Const.bassNotes[name]!)
    }

    /// Both lines on one wave at full distortion, ring and line 2 up: the
    /// Fractal and Staircase quantisers (ruling 2) and the dirty path.
    @Test("every wave at full distortion matches", arguments: 0...9)
    func fullDistortion(wave: Int) {
        var p = Self.engine.defaultParams
        p["pd_wave1"] = Double(wave)
        p["pd_wave2"] = Double(wave)
        p["pd_dist1"] = 1
        p["pd_dist2"] = 1
        p["pd_ring"] = 0.5
        p["pd_line2_level"] = 1
        StreamedFidelity.check(Self.engine, "wave \(wave) dist 1", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("out-of-range menu values render as the nearest valid one")
    func hostileDiscrete() { StreamedFidelity.checkHostileDiscrete(Self.engine, kind: Self.kind) }

    @Test("tonal setup: one calibration per note")
    func tonalSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "bass")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count > 1)
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let k = Self.key(slot)
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.params(for: k))
            #expect(d.before == 0, "\(k)")
            #expect(d.after > 0, "\(k)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 6).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: Array(0..<12))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let p = Self.params(for: k)
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter PhaseDistStreamTests`
Expected: failures (`gdsp_slot_count(10) == 0`).

- [ ] **Step 3: The Swift reference**

In `PhaseDistEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_PHASEDIST) }`.
- Replace both `expDecayEnvelope(into: ...)` calls with `expDecayEnvelopeScalar(into: ...)`.
- Replace `var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)` and its `processInPlace` line with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)`. Keep the brightness low-pass as it is.
- Change nothing else.

Registry entry:
`Entry(name: "PhaseDist", kind: Int32(GDSP_ENGINE_PHASEDIST), discreteKeys: ["pd_wave1", "pd_wave2"]),`

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/PhaseDist.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum PDSlot : int {
    PD_PITCH = 0, PD_DIST1, PD_DIST_DECAY, PD_DIST2, PD_DETUNE, PD_LINE2_LEVEL, PD_RING,
    PD_BODY_DECAY, PD_BRIGHTNESS, PD_DRIVE, PD_HP, PD_RES_FREQ, PD_SLOT_COUNT
};

/// Must match PhaseDistEngine.paramRanges and ParamCurve.knobCurve(for:).
/// pd_pitch is the pitch slot (B4 ruling 1).
inline constexpr SlotInfo kPhaseDistSlots[PD_SLOT_COUNT] = {
    {"pd_pitch", 20, 4000, 2}, {"pd_dist1", 0, 1, 1}, {"pd_dist_decay", 0.01f, 2, 2},
    {"pd_dist2", 0, 1, 1}, {"pd_detune", 0, 0.05f, 1}, {"pd_line2_level", 0, 1, 1},
    {"pd_ring", 0, 1, 1}, {"pd_body_decay", 0.05f, 2, 2}, {"pd_brightness", 0, 1, 1},
    {"pd_drive", 0.5f, 11, 1}, {"pd_hp", 20, 400, 1}, {"pd_res_freq", 0.5f, 8, 2},
};

/// Streamed port of PhaseDistEngine.render (Swift), per sample. disc:
/// line 1 wave, line 2 wave (B4 ruling 5), clamped at trigger.
struct PhaseDistVoice {
    int wave1 = 0, wave2 = 3, i = 0, hitLength = 44100, attackSamples = 132;
    float sr = 44100, gain = 1, phase1 = 0, phase2 = 0;
    ExactDecay bodyEnv, distEnv;
    Biquad lp;
    HighpassD hp;
    float lastLp = -1, lastHp = -1;
    Smoother sm;

    /// PhaseDistEngine.distortPhase, verbatim.
    static float distortPhase(float p, int waveform, float d, float resFreq) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/PhaseDist.cpp`:

```cpp
#include "PhaseDist.h"

namespace gdsp {

float PhaseDistVoice::distortPhase(float p, int waveform, float d, float resFreq) GDSP_NONBLOCKING {
    switch (waveform) {
    case 0:   // Sawtooth
        return p < 0.5f ? p * (1 + d) : (1 + d) * 0.5f + (p - 0.5f) * (1 - d);
    case 1: { // Square
        float curved = p + (d * 0.5f) * std::sin((2 * kSwiftPi) * p);
        return curved - float(int(curved));
    }
    case 2: { // Pulse
        float stretched = p * (1 + d * 7);
        return stretched - float(int(stretched));
    }
    case 3:   // Double sine
        return p + (d * 0.5f) * std::sin((4 * kSwiftPi) * p);
    case 4: { // Saw-pulse
        if (p < 0.5f) { return p * (1 + d * 2); }
        float sp = (p - 0.5f) * (1 + d * 5);
        return (0.5f + sp) - float(int(sp));
    }
    case 5: { // Resonance 1
        float window = std::sin(kSwiftPi * p);
        return ((p * resFreq) * (1 + d * 3)) * window;
    }
    case 6: { // Resonance 2 (powf, not the double pow)
        float window = std::pow(std::sin(kSwiftPi * p), 2.0f);
        return ((p * resFreq) * (1 + d * 4)) * window;
    }
    case 7: { // Resonance 3
        float window = std::pow(std::sin(kSwiftPi * p), 4.0f);
        return ((p * resFreq) * (1 + d * 6)) * window;
    }
    case 8: { // Fractal
        float fp = p * (1 + d * 3);
        int folds = int(d * 4) + 1;
        for (int k = 0; k < folds; ++k) { fp = std::fabs(fp * 2 - 1); }
        return fp;
    }
    case 9: { // Staircase
        float steps = std::fmax(2.0f, float(3 + int(d * 30)));
        return std::floor(p * steps) / steps;
    }
    default: return p;
    }
}

void PhaseDistVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    wave1 = clampDisc(in.disc[0], 0, 9);
    wave2 = clampDisc(in.disc[1], 0, 9);
    int a = int(sr * 0.003f);
    attackSamples = a < hitLength ? a : hitLength;
    phase1 = 0; phase2 = 0;
    bodyEnv.trigger(in.cont[PD_BODY_DECAY], sr);
    distEnv.trigger(in.cont[PD_DIST_DECAY], sr);
    lp.reset(); hp.reset(); lastLp = -1; lastHp = -1;
}

float PhaseDistVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, PD_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(i, c[PD_BODY_DECAY], sr);
            distEnv.set(i, c[PD_DIST_DECAY], sr);
            float lc = 200 + (c[PD_BRIGHTNESS] * sr) * 0.4f;
            if (lc != lastLp) { lp.setLowpass(lc, sr); lastLp = lc; }
            if (c[PD_HP] != lastHp) { hp.set(c[PD_HP], sr); lastHp = c[PD_HP]; }
        }
        float att = i < attackSamples ? float(i) / float(attackSamples) : 1.0f;
        float de = distEnv.next(i);
        float d1 = c[PD_DIST1] * de;
        float d2 = c[PD_DIST2] * de;

        float out1 = std::cos((2 * kSwiftPi) * distortPhase(phase1, wave1, d1, c[PD_RES_FREQ]));
        float out2 = std::cos((2 * kSwiftPi) * distortPhase(phase2, wave2, d2, c[PD_RES_FREQ]));
        float ring = c[PD_RING];
        float clean = out1 + out2 * c[PD_LINE2_LEVEL];
        float ringProduct = out1 * out2;
        float crossMod = std::tanh(out1 * (1 + (out2 * ring) * 3));
        float dirty = std::tanh(ringProduct * 2 + crossMod * 0.5f);
        float sig = ((clean * (1 - ring) + dirty * ring) * bodyEnv.next(i)) * att;

        float pitch = c[PD_PITCH];
        phase1 += pitch / sr;
        phase1 -= float(int(phase1));
        phase2 += (pitch * (1 + c[PD_DETUNE])) / sr;
        phase2 -= float(int(phase2));

        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[PD_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes (keep them true when editing):
- Swift `freq2 = pitch * (1 + detune)` and `phase2 += freq2 / sr`; `lpCutoff = 200 + brightness * sr * 0.4`; `sig = (clean * (1 - ring) + dirty * ring) * bodyEnv[i] * attackRamp`; `cos(2 * Float.pi * warped)`. Left-to-right evaluation, as written above.
- `Int(x)` in Swift truncates toward zero, as C++ `int(x)` does; `.rounded(.down)` is `std::floor`.
- Brightness low-pass: float `Biquad` on both sides (ruling 6; B3 ruling 10 if needed).

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "PhaseDist.h"` and `{GDSP_ENGINE_PHASEDIST, kPhaseDistSlots, PD_SLOT_COUNT, true, PD_PITCH, -1},`.
- `Voices.h`: `#include "PhaseDist.h"` and add `PhaseDistVoice pd;` to `VoiceSet`.
- `Voices.cpp`: the four `case GDSP_ENGINE_PHASEDIST:` lines (`v.pd`), `voicePrepare` returning true.

Run `xcodegen generate`.

- [ ] **Step 6: Measure, set the sweep table, run**

1. Run `swift test --filter PhaseDistStreamTests`. Every fidelity case must pass (stages for the bisect: envelopes, line 1, line 2, ring mix, low-pass, high-pass). Record the worst case per group.
2. Sweep table: the 12 slots, `Self.params(for:)`, `cut` 2048. Fill `sweepCases` by B2 ruling 6, measured numbers in the doc comment.
3. Run again: all PASS.

- [ ] **Step 7: Full suite and commit**

As in Task 2 Step 8.

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream PhaseDist through the C++ voice pool"
```

---

### Task 5: Integration, allocation, CPU, docs

**Files:**
- Modify: `Tests/GroovyBoxTests/StreamedKitTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`

**Interfaces:**
- Consumes: everything above. The registry-parameterised `PipelineTests` and `StreamedExportTests` cases pick up the three engines automatically; they must pass.
- Produces: the mixed B4 allocation test, benchmark numbers, docs.

- [ ] **Step 1: Write the allocation test**

Add to `StreamedKitTests` (inside the suite struct), modelled on `noAllocationMixedTonal`:

```swift
    @Test("FM and phase-distortion engines mixed on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixedB4() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var fm4 = FM4OpEngine().defaultParams
        for op in 1...4 { fm4["op\(op)_feedback"] = 1 }
        let tracks: [(any SynthEngine, [String: Double])] = [
            (FM2OpEngine(), FM2OpEngine().defaultParams), (FM4OpEngine(), fm4),
            (PhaseDistEngine(), PhaseDistEngine().defaultParams),
            (KarplusStrongEngine(), KarplusStrongEngine().defaultParams),
            (ModalEngine(), ModalEngine().defaultParams), (PitchSweepDrum(), PitchSweepDrum().defaultParams),
        ]
        for (t, (e, p)) in tracks.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: p, drift: 0.3, trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = tracks.map(\.0.streamKind)
        var ev = [GDSPEvent](repeating: GDSPEvent(), count: 16)
        gdsp_alloc_counter_begin()
        for b in 0..<2_000 {
            var n = 0
            for t in 0..<6 where (b + t) % 3 == 0 {
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: t < 5 ? Int32((b / 3 % 3) * 10) : -1, velocity: 1, gain: 1, pan: 0,
                                  panRole: Int32(b % 3 - 1), stemB: Int32(b % 2))
                n += 1
            }
            for t in 0..<6 { for s in 0..<Int(GDSP_SYNTH_SLOTS) {
                offsets[t * Int(GDSP_SYNTH_SLOTS) + s] = sin(Double(b) * 0.3 + Double(s))
            } }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    tags.withUnsafeBufferPointer { tp in
                        gdsp_render(h, evp.baseAddress, Int32(n), ob.baseAddress, Int32(GDSP_SYNTH_SLOTS),
                                    tp.baseAddress, nil, 512)
                    }
                }
            }
        }
        #expect(gdsp_alloc_counter_end() == 0)
        for t in 0..<6 {
            let out = UnsafeBufferPointer(start: gdsp_track_output(h, Int32(t), 0), count: 512)
            #expect(out.allSatisfy { $0.isFinite })
        }
    }
```

The offsets move every slot of every track, so the latched envelopes, live attack ramps and live phase increments all run.

- [ ] **Step 2: Run the integration suites**

Run: `swift test --filter StreamedKitTests`, `swift test --filter PipelineTests`, `swift test --filter StreamedExportTests`.
Expected: PASS, including the registry-parameterised cases for "FM2Op", "FM4Op" and "PhaseDist". A failure here is an integration bug in Tasks 1-4: fix it at its source and name the task in the report.

- [ ] **Step 3: CPU benchmark**

In `StreamingBenchmarkTests.wholeCallbackCPU`, add `"FM2Op"`, `"FM4Op"`, `"FM4Op heavy"` and `"PhaseDist"` to the arguments. Replace the heavy-params `if engineName == "MetallicPartials" { ... } else { ... }` with a switch, so "FM4Op heavy" gets its own settings:

```swift
            switch engineName {
            case "MetallicPartials":
                p["decay"] = 0.3
                p["tone_partials"] = 10
            case "Modal":
                p["body_modes"] = 8
                p["body_decay"] = 1.0
                p["strike_decay"] = 0.2
            case "FM4Op":
                // Every op rings the full 1 s hit on the costliest wave (alt
                // sine: two sinf and an fmodf), with feedback on.
                for op in 1...4 {
                    p["op\(op)_decay"] = 2.0
                    p["op\(op)_wave"] = 5
                    p["op\(op)_feedback"] = 0.5
                }
            default: break
            }
```

Update the comment above it to describe "FM4Op heavy". Run:

```bash
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
```

Record mean, p99, max (wall) and max (thread CPU) as a percentage of the 11.61 ms budget, and the minimum live voices, for every case (all cases in one run, B1-B3 rows as re-measurements). Gate: max (thread CPU) < 25% for every case. If a case misses, profile the voice and optimise it (for example: compute each op's phase increment only when its pitch or ratio changed; skip `ExactDecay`'s per-sample `expf` once the envelope is below -120 dB), and record before and after. Optimisations must keep fidelity unchanged.

- [ ] **Step 4: Release build and size check**

Run: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Release build 2>&1 | tail -2`, then `nm` on the built binary filtered for `alloc_counter`.
Expected: BUILD SUCCEEDED and no counter symbols. Record `sizeof(GDSPHandle)`, `sizeof(VoiceSet)` and the three new voice sizes (print them from a throwaway local test, or read them from a `static_assert` failure message; do not commit the probe).

- [ ] **Step 5: Docs**

- `docs/engines/SYNTH_ENGINES.md`: for FM2Op, FM4Op and PhaseDist, add "Streamed (C++, B4): every continuous param is an LFO target", the pitch slot, the menu params held per hit, and that an attack LFO acts only during the ramp (FM).
- `TODO.md`: tick the B4 line. Add ruling 10 (FM notes C1 / D1 below `fm_pitch`'s 40 Hz floor jump under a pitch LFO, `Sources/GroovyDSP/VoicePool.cpp` `renderVoice` pitch slot) next to B3's Modal entry, and any follow-ups found, with file references.
- `docs/testing.md`: add `FM2StreamTests`, `FM4StreamTests`, `PhaseDistStreamTests`, `StreamedKitTests.noAllocationMixedB4` and the `checkHostileDiscrete` helper.
- `CLAUDE.md` GroovyDSP section: the engine list gains FM2Op, FM4Op and PhaseDist; mention `ExactDecay` and `AttackRamp` among the shared primitives in `DSPCore.h`.
- Spec: set `Status:` to "B2 implemented; B3 implemented (branch `feat/realtime-voices-b3`); B4 implemented (branch `feat/realtime-voices-b4`)". Append a "B4 results" section: the planning rulings 1-11 above, implementation rulings (lettered from O on), the fidelity table (worst RMS error per engine and its case), the sweep tables, the benchmark table, the handle size, ABI 4, and known gaps.

- [ ] **Step 6: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Tests docs TODO.md CLAUDE.md Sources
git commit -m "docs: B4 results, mixed FM allocation test and benchmark"
```

## Manual checks for the user (after merge-ready)

`swift run`, with each engine on the bass and on one other track:
1. A/B FM2Op, FM4Op and PhaseDist against the previous build on low (C1-D2), middle and high notes: same character and level.
2. LFO on `fm_pitch` / `pd_pitch`, an op ratio (`op2_freq`), an op level and `op2_feedback`: smooth sweeps, no clicks. Full feedback should sound the same as before (gritty, not broken).
3. LFO on an op decay and on `pd_body_decay`: the tail lengthens and shortens smoothly. LFO on `fm_attack` changes only the onset.
4. Change the algorithm and wave menus while a pattern plays: each new hit takes the new setting; none of the menus shows a green ring in assign mode.
5. PhaseDist Staircase or Fractal with an LFO on `pd_dist1`: steps through shapes (expected, ruling 11).
6. Export a WAV with stems: the stems are present and match playback.
