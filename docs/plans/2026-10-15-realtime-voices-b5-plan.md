# Real-time voices B5 (VOSIM, Pulsar, Stochastic, Scanned) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stream the last four engines (VOSIM, Pulsar, Stochastic, Scanned) live through the GroovyDSP voice pool, so every continuous Sound knob of every registered engine can take an LFO inside a hit.

**Architecture:** All four join the engine table: VOSIM, Pulsar and Scanned as tonal engines (21-note calibration, 1 s hit, Tune slot), Stochastic as percussion (one calibration, 0.5 s hit). Each gets a C++ voice that reproduces its Swift render per sample. The Swift pulse loops (VOSIM, Pulsar) become per-sample period counters with closed-form pulse values, so no pulse buffer is needed. Stochastic's control points are generated lazily, two points ahead. Scanned's mass-spring chain is fixed-size per-voice state. The Swift references gain seeded noise (`VoiceRng` streams), the double-state output high-pass, and, for Scanned, scalar physics loops so the C++ chain can match them exactly.

**Tech Stack:** C++20 (GroovyDSP, `[[clang::nonblocking]]`), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` (B5 row; the B2, B3 and B4 results and rulings still hold). Builds on `docs/plans/2026-10-12-realtime-voices-b1-design.md` and the Tune round, `docs/plans/2026-10-14-tune-and-karplus-design.md` (Tune slots, rulings R1-R15).

## Global Constraints

- C++ flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off`. Every audio-thread function is `GDSP_NONBLOCKING`, repeated on out-of-line definitions. Setup functions (create, destroy, publish, calibrate, prepare, render_hit, reset) are unmarked and never run on the audio thread.
- No allocation, locks, ObjC bridging, virtual calls or function pointers on the audio thread. All storage is allocated in `gdsp_create`.
- Normalise before saturation: the calibrated per-note gain is applied exactly where Swift calls `normalize`.
- Engine ids are append-only. Existing: `GDSP_ENGINE_WAVEGUIDE = 1` ... `GDSP_ENGINE_PHASEDIST = 10`. New: `GDSP_ENGINE_VOSIM = 11`, `GDSP_ENGINE_PULSAR = 12`, `GDSP_ENGINE_STOCHASTIC = 13`, `GDSP_ENGINE_SCANNED = 14`.
- Tune slots (Tune round ruling R2): the pool converts the `*_tune` slot (semitones, -12...12) to Hz before the voice renders, so a voice reads Hz at its tune slot index. A no-note trigger plays C2.
- Every streamed trigger and every calibration uses seed `0x5EED`. Noise draws follow the spec's draw-order rule: each independent random source has its own stream `streamRng(seed, k)` / `VoiceRng.stream(seed, k)`; within a stream, draws follow sample order.
- Fidelity bound per engine: RMS error <= -60 dB and peak within 0.1 dB against the seeded Swift render. A looser per-engine bound only by a recorded ruling with the measured value.
- CPU gate: whole callback max (thread CPU) < 25% of the 512-frame budget (11.61 ms), release, 6 tracks of one engine, 24 voices, FX on, 2 synth LFOs.
- `GroovyDSP` handle size < 4 MB (`static_assert` in `VoicePool.h`).
- New C++ files need `xcodegen generate` and the regenerated `GroovyBox.xcodeproj` committed.
- C++ `std::pow` with an `int` exponent promotes to `double`. Where Swift calls `pow(Float, Float)`, pass two floats.
- Swift evaluates arithmetic left to right; C++ ports keep the same grouping (written out with parentheses below).
- "Polytope" in UI text, "GroovyBox" in code. Never change the bundle id, session folder or `.groovy` extension.
- No emojis. Commit prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:` (first line < 70 chars), ending with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- Work on branch `feat/realtime-voices-b5`, cut from `main`. Never push. Never touch the upstream remote.
- Test commands: `swift build`, `swift test --filter <TypeName>` (the filter matches type names such as `VosimStreamTests`, not `@Suite` display names), full `swift test` before each commit (look for `Test run with N tests in M suites passed`; the second, 1-test line is the bench target). Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build` (and `Release` in Task 6).

## Rulings made while planning (copied into the spec in Task 6)

1. **Pulse engines latch per period.** VOSIM and Pulsar compute their burst layout once per pitch period in Swift (`pitchPeriod = Int(sr / max(pitch, 20))`, pulse lengths, pulsaret length, oscillator frequency). The voices keep a sample counter `q` within the current period and latch these values when `q` returns to 0, from the smoothed live params:
   - VOSIM latches: the period (from the Tune slot, in Hz), both formants (pulse lengths), the pulse count, and the gap-fill burst length.
   - Pulsar latches: the period, the masked duty, the width, the formant, the formant mix, the masking depth and rate, and the pulsaret length.
   - All other params act per sample: VOSIM `vo_f2_level`, `vo_pulse_decay`, `vo_brightness`, `vo_body_decay`, `vo_noise`, `vo_density`, `vo_drive`, `vo_hp`; Pulsar `pu_body_decay`, `pu_brightness`, `pu_noise`, `pu_drive`, `pu_hp`.
   - Unmodulated, this is the Swift render exactly. Under an LFO, a latched param moves in steps at the period rate. That is the engines' structure (Swift's period is an integer), not a smoothing fault. Pitch therefore moves in whole-sample period steps: about 2.5 cents at C2 and about 10 cents at C4.
2. **Closed-form pulses, no pulse buffer.** The spec expected "a per-voice pulse buffer sized to the longest pulse". Every pulse sample is a pure function of its index within the period and the latched values, so the voices compute it directly:
   - VOSIM pulse index `p = q / ps`, offset `s = q - p * ps`.
   - Pulsar window and oscillator at `q`.
   - No buffer exists, so none needs sizing.
3. **Noise streams.**
   - VOSIM: formant 1 noise draws from stream 0 and formant 2 noise from stream 1. Swift draws formant 1's whole burst before formant 2's, so one shared stream would interleave differently per sample.
   - Pulsar: stream 0.
   - Stochastic: the control-point source (chaos, then the distribution draws, per point) is stream 0; the Drunk wobble is stream 1.
   - Scanned: the Noise shape's initial displacement is stream 0, drawn at trigger.
   - Draws happen only where Swift draws: a noise level at or below 0.001 draws nothing. A live noise LFO crossing that threshold therefore changes the stream position from then on. That is acceptable, because the earlier samples stay exact.
4. **Uniform draws.** Swift `Float.random(in: a...b)` in the references becomes a `VoiceRng` draw:
   - `Float.random(in: -1...1)` becomes `bipolar()`.
   - `Float.random(in: -x...x)` becomes `x * bipolar()`.
   - `Float.random(in: 0...1)` becomes `unit()`.
   - `Float.random(in: 0.05...0.95)` becomes `0.05 + 0.9 * unit()`.
   - `unit()` is new on both sides: `Float(Double(next() >> 40) * (1.0 / 2^24))`, in [0, 1). It is `bipolar()` without the `* 2 - 1`.
   - Production renders forward to the seeded render with a random seed, as DualOscNoise does, so production keeps per-render variation until the engine streams. After that, the streamed voice plays seed `0x5EED`, as every streamed engine does.
5. **Output high-pass.** `vo_hp`, `pu_hp`, `st_hp` and `sc_hp` go down to 20 Hz, so both sides use the double-state high-pass (B3 ruling 4): the Swift references call `highpassDouble`, the voices use `HighpassD`. The brightness low-passes (VOSIM none; Pulsar >= 500 Hz; Scanned >= 200 Hz) and Stochastic's resonant band-pass stay float `Biquad` on both sides. B3 ruling 10 applies if one misses the bound: add `float pi = float(M_PI)` as a last parameter of the `Biquad` setter, pass `kSwiftPi`, and record the before and after numbers.
6. **Stochastic control points.**
   - **Lazy generation.** Swift generates `numPoints = n / spp + 2` points up front, then interpolates; cubic reads points `idx0 - 1 ... idx0 + 2`, clamped to `numPoints - 1`. The voice keeps the last four points in a ring and generates point `k` when playback reaches point `k - 2`, in index order from stream 0. So it draws the same sequence and needs no look-ahead. The clamp cap `numPoints - 1` is computed at trigger from the voice's hit length.
   - **Density LFO.** Swift's position is `Float(i) / Float(spp)`. The voice instead counts samples `j` within the current point segment and re-reads `spp` from the live density at each segment boundary. A density LFO therefore changes the point rate from the next point on, without a jump in position. Unmodulated, `idx0 = i / spp` exactly; `frac = Float(j) / Float(spp)` differs from Swift's `pointPos - Float(idx0)` by at most a few ulps.
   - **Cap under modulation.** Once the live `spp` differs from the trigger value, the cap is lifted, so a faster density never runs out of points before the hit ends.
   - **When the walk params act.** `st_walk`, `st_step`, `st_chaos` act when a point is generated, two points ahead of playback.
   - **Per-sample params.** `st_body_decay`, `st_crush`, `st_resonance`, `st_res_freq`, `st_fold`, `st_hp` and `st_drive` act per sample.
7. **Stochastic resonance filter.** Swift runs the band-pass only when `st_resonance > 0.01`, over the whole buffer. The voice runs it on every sample and mixes it in only when the live resonance is above 0.01, so the filter state is continuous under an LFO. Unmodulated, the output is identical: below 0.01 the filtered signal is discarded, and above it both sides filter from sample 0.
8. **Scanned physics is scalar on both sides.**
   - **Why.** Swift's `vDSP_vsma` may fuse its multiply-add; the C++ build forbids fusing (`-ffp-contract=off`).
   - **What changes.** The Swift reference's physics step becomes three plain scalar loops with the vDSP expressions in the same order: forces from the old positions, then velocities, then positions with the clip.
   - **Result.** The C++ loops are identical, so the chain is bit-exact unmodulated. The remaining differences are only the body envelope (`vvexpf` against `DecayEnv`) and the output filters, which sit after the chain.
   - **Production.** Unaffected: the Swift render only plays until the engine streams.
9. **Scanned trigger-time params.**
   - **Structural.** `sc_masses` sizes the chain, so it is structural (`target = false`, read at trigger), like Modal's `body_modes`.
   - **Per hit.** `sc_strike` and `sc_strike_pos` only shape the initial displacement, so they are trigger-time targets (`atTrigger = true`, B2 ruling H): an LFO on them changes each new hit, as on Waveguide's `wg_position`.
   - **Level.** `sc_strike` scales a linear chain that `normalize` later rescales, so it only changes the sound through `sc_nonlin` and the +-2 clip.
   - **Live.** `sc_sim_speed` is live: the voice counts down to the next physics step and reloads the interval `max(1, Int(8 / simSpeed))` from the live value at each step. Unmodulated, that is Swift's `i % simInterval == 0`.
10. **Integer-valued continuous params.** These are LFO targets that move in steps, as the Swift render quantises them:
    - `vo_pulses` (1-16, `Int(...)`, latched per period);
    - `st_crush` (quantiser levels);
    - Pulsar and VOSIM pulse lengths.

    The click sweeps measure them like any other slot, and the B2 ruling 6 procedure decides whether they are provable.
11. **Non-streamed test fixtures.** After B5 every registered engine streams. Two tests needed a registered engine that does not stream:
    - `ModTargetMenuModelTests.soundSectionComingSoon` switches to `CachedTestEngine()`, an unregistered test engine: the "coming soon" path still serves unregistered names.
    - `SynthTargetTests.soundPresetNonStreamedDeactivatesBinding` becomes `soundPresetWithoutTheKeyDeactivatesBinding`. A `wg_hp` binding goes dead when the track's sound switches to PhaseDist, a streamed engine without that key. Same assertions.
    - Both move in Task 2, when VOSIM starts streaming.
12. **Out of scope.** These follow B5, as the spec's "After B5" section says, and stay in TODO.md:
    - removing `SampleCache` pre-rendering and its audio-thread lock;
    - deciding the Swift engines' future.

## Review Focus

1. **A full-depth Tune LFO on the pulse engines.** VOSIM and Pulsar at C1 and at B3 (the highest note), with a +-1 offset on the tune slot: every period keeps a length >= 1 (VOSIM) or >= 2 (Pulsar), and the hit stays finite and non-silent. The tests are in Tasks 2 and 3.
2. **A Stochastic density LFO that pushes past the trigger-time point count.** An offset of +1 on `st_density` from block 2 (the fastest points, 3 samples each): the hit keeps changing until its end and never holds the last point, and it stays finite. The test is in Task 4.
3. **Scanned at its extremes:** 128 masses, `sc_sim_speed` 4, `sc_nonlin` 0.5, `sc_stiffness` 1, `sc_damping` 0.9999. It stays finite and matches Swift. The test is in Task 5.
4. **A noise LFO crossing the 0.001 threshold mid-hit** (`vo_noise`, `pu_noise`). The samples before the first modulated block are bit-identical to the unmodulated hit, and the output stays finite (ruling 3). The tests are in Tasks 2 and 3.
5. **Saved sessions with LFO bindings on these engines.** A VOSIM binding saved while VOSIM did not stream (`synthSlot` -1) resolves to its slot on load once VOSIM streams. The test is in Task 2.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyDSP/include/GroovyDSP.h` (modify) | Ids 11-14; `gdsp_debug_rng_unit`. |
| `Sources/GroovyDSP/GroovyDSP.cpp` (modify) | `gdsp_debug_rng_unit`. |
| `Sources/GroovyDSP/DSPCore.h` (modify) | `Rng::unit()`. |
| `Sources/GroovyDSP/Vosim.h/.cpp` (create) | `VosimVoice`, `kVosimSlots`. |
| `Sources/GroovyDSP/Pulsar.h/.cpp` (create) | `PulsarVoice`, `kPulsarSlots`. |
| `Sources/GroovyDSP/Stochastic.h/.cpp` (create) | `StochasticVoice`, `kStochasticSlots`. |
| `Sources/GroovyDSP/Scanned.h/.cpp` (create) | `ScannedVoice`, `kScannedSlots`. |
| `Sources/GroovyDSP/EngineTable.cpp`, `Voices.h`, `Voices.cpp` (modify) | Register and dispatch the four engines. |
| `Sources/GroovyBox/DSP/VoiceRng.swift` (modify) | `unit()`. |
| `Sources/GroovyBox/SynthEngines/VosimEngine.swift`, `PulsarEngine.swift`, `StochasticEngine.swift`, `ScannedEngine.swift` (modify) | Seeded render, `highpassDouble`, `streamKind`; Scanned scalar physics. |
| `Sources/GroovyBox/SynthEngines/StreamedEngines.swift` (modify) | Four registry entries. |
| `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift` (modify) | `unit()` parity. |
| `Tests/GroovyBoxTests/VosimStreamTests.swift`, `PulsarStreamTests.swift`, `StochasticStreamTests.swift`, `ScannedStreamTests.swift` (create) | Per-engine tests. |
| `Tests/GroovyBoxTests/ModTargetMenuModelTests.swift`, `SynthTargetTests.swift` (modify) | Ruling 11. |
| `Tests/GroovyBoxTests/StreamedKitTests.swift` (modify) | Mixed B5 allocation test. |
| `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (modify) | Four engines plus VOSIM heavy and Scanned heavy. |
| Docs (Task 6) | `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, `README.md` if it lists streamed engines, the spec. |

Voice sizes: Scanned holds three 128-float arrays (1.5 KB) plus filters and a `Smoother` (384 bytes); the other three are under 600 bytes each. `VoiceSet` grows by about 3.5 KB and the handle by about 115 KB. Task 6 records the measured `sizeof` values.

---

### Task 1: Groundwork (ids, unit draws)

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/GroovyDSP.cpp`, `Sources/GroovyDSP/DSPCore.h`, `Sources/GroovyBox/DSP/VoiceRng.swift`, `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`

**Interfaces:**
- Produces: `GDSP_ENGINE_VOSIM = 11`, `GDSP_ENGINE_PULSAR = 12`, `GDSP_ENGINE_STOCHASTIC = 13`, `GDSP_ENGINE_SCANNED = 14`; `gdsp::Rng::unit()`; `VoiceRng.unit()`; C function `void gdsp_debug_rng_unit(uint32_t seed, int32_t stream, int32_t count, float *out)`.

- [ ] **Step 1: Write the failing test**

Add to `GroovyDSPFoundationTests` (inside the suite struct, next to the existing `gdsp_debug_rng` test):

```swift
    @Test("VoiceRng.unit matches gdsp::Rng::unit for 10,000 draws of three seeds and two streams")
    func unitParity() {
        for seed: UInt32 in [0x5EED, 1, 0xFFFF_FFFF] {
            for stream in 0..<2 {
                var c = [Float](repeating: 0, count: 10_000)
                gdsp_debug_rng_unit(seed, Int32(stream), 10_000, &c)
                var r = VoiceRng.stream(seed, stream)
                for i in 0..<10_000 {
                    let v = r.unit()
                    #expect(v == c[i], "seed \(seed) stream \(stream) draw \(i)")
                    #expect(v >= 0 && v < 1)
                    if v != c[i] { return }
                }
            }
        }
    }

    @Test("B5 engine ids are appended after PhaseDist")
    func b5Ids() {
        #expect(GDSP_ENGINE_VOSIM == 11)
        #expect(GDSP_ENGINE_PULSAR == 12)
        #expect(GDSP_ENGINE_STOCHASTIC == 13)
        #expect(GDSP_ENGINE_SCANNED == 14)
    }
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter GroovyDSPFoundationTests`
Expected: build failure (`gdsp_debug_rng_unit`, `GDSP_ENGINE_VOSIM`, `unit()` undefined).

- [ ] **Step 3: Implement**

`GroovyDSP.h`: extend the engine enum:

```c
enum { GDSP_ENGINE_NONE = 0, GDSP_ENGINE_WAVEGUIDE = 1, GDSP_ENGINE_PITCHSWEEP = 2,
       GDSP_ENGINE_DUALOSC = 3, GDSP_ENGINE_METALLIC = 4, GDSP_ENGINE_LAYERED = 5,
       GDSP_ENGINE_KARPLUS = 6, GDSP_ENGINE_MODAL = 7, GDSP_ENGINE_FM2 = 8,
       GDSP_ENGINE_FM4 = 9, GDSP_ENGINE_PHASEDIST = 10, GDSP_ENGINE_VOSIM = 11,
       GDSP_ENGINE_PULSAR = 12, GDSP_ENGINE_STOCHASTIC = 13, GDSP_ENGINE_SCANNED = 14 };
```

and, next to `gdsp_debug_rng`:

```c
/* Test only: `count` Rng::unit() draws of stream `stream` of `seed`. */
void gdsp_debug_rng_unit(uint32_t seed, int32_t stream, int32_t count, float *out);
```

`GroovyDSP.cpp`, next to the `gdsp_debug_rng` definition:

```cpp
void gdsp_debug_rng_unit(uint32_t seed, int32_t stream, int32_t count, float *out) {
    gdsp::Rng r = gdsp::streamRng(seed, stream);
    for (int32_t i = 0; i < count; ++i) { out[i] = r.unit(); }
}
```

`DSPCore.h`, in `struct Rng` after `bipolar()`:

```cpp
    /// Uniform in [0, 1): bipolar() without the * 2 - 1 (B5 ruling 4).
    float unit() GDSP_NONBLOCKING {
        return float((next() >> 40) * (1.0 / double(1ull << 24)));
    }
```

`VoiceRng.swift`, after `bipolar()`:

```swift
    /// Uniform in [0, 1), the C++ `Rng::unit` mapping (B5 ruling 4).
    mutating func unit() -> Float {
        Float(Double(next() &>> 40) * (1.0 / Double(UInt64(1) << 24)))
    }
```

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter GroovyDSPFoundationTests`
Expected: PASS.

- [ ] **Step 5: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add Sources Tests
git commit -m "feat: GroovyDSP ids for B5 engines and unit draws"
```

---

### Task 2: VOSIM streams

**Files:**
- Create: `Sources/GroovyDSP/Vosim.h`, `Sources/GroovyDSP/Vosim.cpp`, `Tests/GroovyBoxTests/VosimStreamTests.swift`
- Modify: `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/VosimEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `Tests/GroovyBoxTests/ModTargetMenuModelTests.swift`, `Tests/GroovyBoxTests/SynthTargetTests.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 `GDSP_ENGINE_VOSIM`, `Rng`, `streamRng`. From B2-B4: `Smoother`, `DecayEnv`, `HighpassD`, `saturate`, `kSwiftPi`, `VoiceInit`, `highpassDouble`, `StreamedFidelity`, `StreamedSweep`, `StreamedSmoothing`.
- Produces: `gdsp::VosimVoice`, `kVosimSlots`, `VO_*` slot enum, `VosimEngine.streamKind`, `VosimEngine.render(sampleCount:sampleRate:params:seed:)`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/VosimStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("VOSIM stream")
struct VosimStreamTests {
    static let engine = VosimEngine()
    static let kind = Int32(GDSP_ENGINE_VOSIM)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "vo_tune")
        #expect(gdsp_slot_count(Self.kind) == 12)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(VosimEngine()).map(\.name))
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

    @Test("both formants, full noise, gap fill and 16 pulses match")
    func busyCase() {
        var p = Self.engine.defaultParams
        p["vo_f2_level"] = 1; p["vo_noise"] = 0.5; p["vo_density"] = 0.3
        p["vo_pulses"] = 16; p["vo_formant2"] = 300; p["vo_brightness"] = 1
        StreamedFidelity.check(Self.engine, "busy", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("tonal setup: one calibration per note")
    func tonalSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "bass")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count > 1)
    }

    /// Review Focus 1: full-depth Tune LFO at the lowest and highest notes.
    @Test("a full-depth Tune LFO keeps every period sounding", arguments: [Float(32.70), Float(246.94)])
    func tuneExtremes(hz: Float) {
        for offset in [-1.0, 1.0] {
            let x = StreamedFidelity.modulatedHit(Self.engine, params: Self.engine.defaultParams,
                                                  slot: 0, offset: offset, hz: hz)
            #expect(x.allSatisfy { $0.isFinite })
            // Every 0.1 s window in the first 0.5 s has signal.
            for w in 0..<5 {
                let win = x[(w * 4410)..<((w + 1) * 4410)]
                #expect(win.map { abs($0) }.max()! > 1e-4, "offset \(offset) window \(w)")
            }
        }
    }

    /// Review Focus 4: a noise LFO crossing 0.001 mid-hit.
    @Test("a noise LFO from mid-hit keeps the samples before it exact")
    func noiseCrossing() {
        var p = Self.engine.defaultParams
        p["vo_noise"] = 0
        let s = Self.slot("vo_noise")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0.5, fromBlock: 8)
        #expect(Array(plain[0..<(8 * 512)]) == Array(mod[0..<(8 * 512)]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
    }

    /// Review Focus 5: a binding saved while VOSIM did not stream resolves now.
    @Test("a vo_formant1 binding resolves to its slot")
    func savedBindingResolves() {
        let engine = SequencerEngine()
        let name = Const.tracks[5]
        engine.patternView.setEngine(track: name, engine: VosimEngine())
        var target = LFOTarget(trackIndex: 5, kind: .synth, param: "vo_formant1")
        target.synthSlot = -1
        engine.lfos[0].bindings = [LFOBinding(target: target, amount: 0.5)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthSlot == Self.slot("vo_formant1"))
        #expect(engine.lfos[0].bindings[0].target.synthEngine == Self.kind)
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.engine.defaultParams)
            #expect(d.before == 0, "\(Self.key(slot))")
            #expect(d.after > 0, "\(Self.key(slot))")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 7).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: Array(0..<12))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let p = Self.engine.defaultParams
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
```

`StreamedFidelity.modulatedHit` may not take `hz:` yet. If it does not, add a defaulted `hz: Float = 0` parameter that it passes to its calibrate and render calls the way `streamed(_:_:hz:)` does, and keep its other callers unchanged. Note it in the report.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter VosimStreamTests`
Expected: failures (`gdsp_slot_count(11) == 0`).

- [ ] **Step 3: The Swift reference**

In `VosimEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_VOSIM) }`.
- Rename the body of `render(sampleCount:sampleRate:params:)` into `func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float]`, and make the old signature forward:

```swift
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }
```

- At the top of the seeded render, after the param reads: `var noiseRng = [VoiceRng.stream(seed, 0), VoiceRng.stream(seed, 1)]` (ruling 3: one stream per formant pass).
- Replace `noiseBuf[s] = Float.random(in: -1...1)` with `noiseBuf[s] = noiseRng[formantPass].bipolar()`.
- Replace the two output-chain lines `var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)` / `hp.processInPlace(&sig, count: n)` with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)` (ruling 5).
- Change nothing else.

Registry entry in `StreamedEngines.registry`:
`Entry(name: "VOSIM", kind: Int32(GDSP_ENGINE_VOSIM), discreteKeys: []),`

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/Vosim.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum VOSlot : int {
    VO_TUNE = 0, VO_FORMANT1, VO_FORMANT2, VO_F2_LEVEL, VO_PULSES, VO_PULSE_DECAY,
    VO_BRIGHTNESS, VO_BODY_DECAY, VO_NOISE, VO_DRIVE, VO_HP, VO_DENSITY, VO_SLOT_COUNT
};

/// Must match VosimEngine.paramRanges and ParamCurve.knobCurve(for:).
/// vo_tune is the Tune slot; voices read it as Hz (Tune ruling R2).
inline constexpr SlotInfo kVosimSlots[VO_SLOT_COUNT] = {
    {"vo_tune", -12, 12, 1}, {"vo_formant1", 200, 5000, 1}, {"vo_formant2", 150, 8000, 1},
    {"vo_f2_level", 0, 1, 1}, {"vo_pulses", 1, 16, 1}, {"vo_pulse_decay", 0.1f, 1, 2},
    {"vo_brightness", 0, 1, 1}, {"vo_body_decay", 0.05f, 1, 2}, {"vo_noise", 0, 0.5f, 1},
    {"vo_drive", 0.5f, 11, 1}, {"vo_hp", 20, 400, 1}, {"vo_density", 0, 1, 1},
};

/// Streamed port of VosimEngine.render (Swift), per sample. The burst
/// layout is latched at each period start (B5 ruling 1); pulse samples are
/// closed-form (ruling 2). Formant k's noise draws from stream k (ruling 3).
struct VosimVoice {
    int i = 0, hitLength = 44100;
    int q = 0, period = 1;           // sample within the period, period length
    int ps[2] = {1, 1}, pulses = 4, burstLen = 0;
    float formant1 = 800;
    float sr = 44100, gain = 1;
    Rng noise[2];
    DecayEnv bodyEnv;
    HighpassD hp;
    float lastHp = -1;
    Smoother sm;

    void latchPeriod(const float *c) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/Vosim.cpp`:

```cpp
#include "Vosim.h"

namespace gdsp {

void VosimVoice::latchPeriod(const float *c) GDSP_NONBLOCKING {
    // Swift: pitchPeriod = Int(sr / max(pitch, 20)); the voice keeps >= 1.
    int p = int(sr / std::fmax(c[VO_TUNE], 20.0f));
    period = p < 1 ? 1 : p;
    int np = int(c[VO_PULSES]);
    pulses = np < 1 ? 1 : (np > 16 ? 16 : np);
    int perPulse = period / pulses;
    if (perPulse < 1) { perPulse = 1; }
    for (int k = 0; k < 2; ++k) {
        float formant = k == 0 ? c[VO_FORMANT1] : c[VO_FORMANT2];
        int base = int(sr / formant);
        if (base < 1) { base = 1; }
        ps[k] = base < perPulse ? base : perPulse;
    }
    formant1 = c[VO_FORMANT1];
    int f1Samples = int(sr / formant1);
    int bps = f1Samples < perPulse ? f1Samples : perPulse;
    burstLen = bps * pulses;
}

void VosimVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0; q = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    noise[0] = streamRng(in.seed, 0);
    noise[1] = streamRng(in.seed, 1);
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[VO_BODY_DECAY], sr);
    hp.reset(); lastHp = -1;
}

float VosimVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, VO_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[VO_BODY_DECAY], sr);
            if (c[VO_HP] != lastHp) { hp.set(c[VO_HP], sr); lastHp = c[VO_HP]; }
        }
        if (q == 0) { latchPeriod(c); }
        float env = bodyEnv.next();
        float bright = c[VO_BRIGHTNESS];
        float sharp = bright > 0.01f ? (1.0f + bright * 3.0f) : 0.0f;
        float noiseMix = c[VO_NOISE];
        float sig = 0;
        for (int k = 0; k < 2; ++k) {
            float level = k == 0 ? 1.0f : c[VO_F2_LEVEL];
            if (level < 0.001f) { continue; }
            int p = q / ps[k];
            if (p >= pulses || (p + 1) * ps[k] > period) { continue; }
            int s = q - p * ps[k];
            float pulseAmp = std::pow(c[VO_PULSE_DECAY], float(p) * 2.0f) * level;
            float v = std::sin((kSwiftPi / float(ps[k])) * float(s));
            float pb = v * v;
            if (bright > 0.01f) { pb = std::pow(pb, sharp); }
            pb = (pb * pulseAmp) * env;
            if (noiseMix > 0.001f) {
                float nb = (noise[k].bipolar() * (noiseMix * pulseAmp)) * env;
                pb = pb + nb;
            }
            sig = sig + pb;
        }
        float density = c[VO_DENSITY];
        if (density < 0.99f && q >= burstLen) {
            float t = float(q - burstLen) / sr;
            float g = std::sin(((2 * kSwiftPi) * formant1) * t);
            g = (g * ((1 - density) * 0.3f)) * env;
            sig = sig + g;
        }
        if (++q >= period) { q = 0; }

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[VO_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes (keep them true when editing):
- **Pulses that fit.** Swift's pulse loop breaks at the first pulse with `pulseOffset + pulseSamples > maxBurst`, so pulse `p` sounds only when `p < numPulses` and `(p + 1) * ps <= period`.
- **Pulse value.** Swift computes the pulse as `pulseBuf = sin^2`, then `pow(pulseBuf, sharpness)`, then `* pulseAmp` (vsmul), then `* env` (vmul).
  - The noise is `(r * (noiseMix * pulseAmp)) * env`.
  - The pulse and noise are added (vadd), then the sum goes into `sig` (vadd).
  - Per sample, the sum order is formant 1, then formant 2, then the gap fill.
- **Gap fill.** It uses `bps = min(Int(sr / formant1), max(1, period / numPulses))`; that first term has no `max(1, ...)` in Swift. The fill level is `(1 - density) * 0.3`, and the sine is `sin(2 * Float.pi * formant1 * t)` with `t = Float(g) / sr`.
- **Per-period values.** Swift reads `density` and `fillLevel` once per period; the voice reads them per sample (ruling 1). They are equal unmodulated.
- **End of hit.** Swift truncates pulses at `n`; the voice stops at `hitLength`, which equals `n` in calibration and the fidelity reference.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "Vosim.h"` and add `{GDSP_ENGINE_VOSIM, kVosimSlots, VO_SLOT_COUNT, true, VO_TUNE, -1},`.
- `Voices.h`: `#include "Vosim.h"` and add `VosimVoice vo;` to `VoiceSet`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_VOSIM: v.vo.trigger(in); break;` in `voiceTrigger`
  - `case GDSP_ENGINE_VOSIM: return v.vo.render(live, out, frames, false);` in `voiceRender`
  - `case GDSP_ENGINE_VOSIM: v.vo.render(live, out, frames, true); break;` in `voicePreSaturation`
  - `case GDSP_ENGINE_VOSIM: return true;   // no whole-buffer constants` in `voicePrepare`

Run `xcodegen generate`.

- [ ] **Step 6: Fidelity**

Run `swift test --filter VosimStreamTests`. Every fidelity, notes and busy case must pass.

Expected error sources:
- the body envelope (`vvexpf` against `DecayEnv`);
- the gain (Swift divides by the peak, C++ multiplies by `1 / peak`).

So the errors should sit far below -60 dB. If a case misses:
- Bisect by stage with a throwaway local edit that returns early from both the Swift render and the C++ voice. The stages are the pulses of formant 1, formant 2, the noise, the gap, and the high-pass.
- A large error means a layout or expression-order mismatch. Fix the port; do not loosen the bound.

Record the worst case per group in the report.

- [ ] **Step 7: Sweep table**

Measure `StreamedSweep.ratio` shipped and mutant for each of the 12 slots, with defaults and `cut` 2048.

Fill `sweepCases` by B2 ruling 6:
- If mutant / shipped >= 2: k = sqrt(shipped x mutant), and the case is provable.
- Otherwise: k = 2.5 x shipped, not provable.

Put the measured numbers in a doc comment above the table: slot, cut, shipped, mutant, m/s, provable, k.

The period-latched slots (`vo_tune`, `vo_formant1`, `vo_formant2`, `vo_pulses`) may not be provable (ruling 1). That is expected; say so in the comment. Run again: all PASS.

- [ ] **Step 8: Ruling 11 test moves**

`ModTargetMenuModelTests.soundSectionComingSoon`: replace `let engine = VosimEngine()` with `let engine = CachedTestEngine()`. Keep every expectation.

`SynthTargetTests`: rename `soundPresetNonStreamedDeactivatesBinding` to `soundPresetWithoutTheKeyDeactivatesBinding` and replace its VOSIM block with:

```swift
        // applySound looks the engine up by name in SynthEngines.all. Every
        // registered engine streams since B5, so the binding goes dead because
        // PhaseDist has no wg_hp key (B5 ruling 11).
        let other = PhaseDistEngine()
        #expect(StreamedEngines.slotKeys(for: other)?.contains("wg_hp") == false)
        let sound = SoundPreset(name: "pd", engineName: other.name, synthParams: other.defaultParams,
                                fx: TrackFXUIState())
```

Keep the rest of the test (the `applySound` call and every expectation after it) unchanged.

- [ ] **Step 9: Full suite and commit**

VOSIM now streams wherever it is used. A test that needed VOSIM as a cached sample is a cache-mechanics test: move it to `CachedTestEngine(tonal: true)` and name it in the report. Do not weaken any assertion.

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream VOSIM through the C++ voice pool"
```

---

### Task 3: Pulsar streams

**Files:**
- Create: `Sources/GroovyDSP/Pulsar.h`, `Sources/GroovyDSP/Pulsar.cpp`, `Tests/GroovyBoxTests/PulsarStreamTests.swift`
- Modify: `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/PulsarEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 `GDSP_ENGINE_PULSAR`. From B2-B4: `Smoother`, `DecayEnv`, `Biquad`, `HighpassD`, `saturate`, `clampDisc`, `kSwiftPi`, `VoiceInit`, `highpassDouble`, `StreamedFidelity` (including `checkHostileDiscrete` and `modulatedHit(..., hz:)` from Task 2), `StreamedSweep`, `StreamedSmoothing`.
- Produces: `gdsp::PulsarVoice`, `kPulsarSlots`, `PU_*` slot enum, `PulsarEngine.streamKind`, `PulsarEngine.render(sampleCount:sampleRate:params:seed:)`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/PulsarStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Pulsar stream")
struct PulsarStreamTests {
    static let engine = PulsarEngine()
    static let kind = Int32(GDSP_ENGINE_PULSAR)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    /// Params for one slot's smoothing and sweep checks: the masking rate
    /// acts only with masking on.
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key == "pu_mask_rate" { p["pu_masking"] = 0.5 }
        return p
    }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "pu_tune")
        #expect(gdsp_slot_count(Self.kind) == 12)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(PulsarEngine()).map(\.name))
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

    @Test("masking, full noise and every shape match", arguments: 0...3)
    func busyCase(shape: Int) {
        var p = Self.engine.defaultParams
        p["pu_shape"] = Double(shape); p["pu_masking"] = 1; p["pu_mask_rate"] = 7
        p["pu_noise"] = 0.5; p["pu_width"] = 2
        StreamedFidelity.check(Self.engine, "busy shape \(shape)", p)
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

    /// Review Focus 1.
    @Test("a full-depth Tune LFO keeps every period sounding", arguments: [Float(32.70), Float(246.94)])
    func tuneExtremes(hz: Float) {
        for offset in [-1.0, 1.0] {
            let x = StreamedFidelity.modulatedHit(Self.engine, params: Self.engine.defaultParams,
                                                  slot: 0, offset: offset, hz: hz)
            #expect(x.allSatisfy { $0.isFinite })
            for w in 0..<5 {
                let win = x[(w * 4410)..<((w + 1) * 4410)]
                #expect(win.map { abs($0) }.max()! > 1e-4, "offset \(offset) window \(w)")
            }
        }
    }

    /// Review Focus 4.
    @Test("a noise LFO from mid-hit keeps the samples before it exact")
    func noiseCrossing() {
        var p = Self.engine.defaultParams
        p["pu_noise"] = 0
        let s = Self.slot("pu_noise")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0.5, fromBlock: 8)
        #expect(Array(plain[0..<(8 * 512)]) == Array(mod[0..<(8 * 512)]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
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

Run: `swift test --filter PulsarStreamTests`
Expected: failures (`gdsp_slot_count(12) == 0`).

- [ ] **Step 3: The Swift reference**

In `PulsarEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_PULSAR) }`.
- Move the render body into `render(sampleCount:sampleRate:params:seed:)`; the old signature forwards with `seed: UInt32.random(in: .min ... .max)` (the same forwarder as VOSIM's).
- After the param reads: `var noiseRng = VoiceRng.stream(seed, 0)`.
- Replace `Float.random(in: -1...1)` in step 4 with `noiseRng.bipolar()`.
- Replace the output-chain `var hp = BiquadFilter.highpass(...)` / `hp.processInPlace(&sig, count: n)` with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)`.
- Change nothing else (the brightness low-pass stays the float `BiquadFilter`).

Registry entry: `Entry(name: "Pulsar", kind: Int32(GDSP_ENGINE_PULSAR), discreteKeys: ["pu_shape"]),`

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/Pulsar.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum PUSlot : int {
    PU_TUNE = 0, PU_DUTY, PU_FORMANT, PU_FORMANT_MIX, PU_MASKING, PU_MASK_RATE,
    PU_BODY_DECAY, PU_BRIGHTNESS, PU_NOISE, PU_DRIVE, PU_HP, PU_WIDTH, PU_SLOT_COUNT
};

/// Must match PulsarEngine.paramRanges and ParamCurve.knobCurve(for:).
/// pu_tune is the Tune slot; voices read it as Hz (Tune ruling R2).
inline constexpr SlotInfo kPulsarSlots[PU_SLOT_COUNT] = {
    {"pu_tune", -12, 12, 1}, {"pu_duty", 0.05f, 1, 1}, {"pu_formant", 200, 8000, 1},
    {"pu_formant_mix", 0, 1, 1}, {"pu_masking", 0, 1, 1}, {"pu_mask_rate", 0.5f, 20, 1},
    {"pu_body_decay", 0.05f, 1, 2}, {"pu_brightness", 0, 1, 1}, {"pu_noise", 0, 0.5f, 1},
    {"pu_drive", 0.5f, 11, 1}, {"pu_hp", 20, 400, 1}, {"pu_width", 0.5f, 2, 1},
};

/// Streamed port of PulsarEngine.render (Swift), per sample. disc: shape
/// (clamped 0-3 at trigger). The pulsaret layout is latched at each period
/// start (B5 ruling 1); window and oscillator are closed-form (ruling 2).
struct PulsarVoice {
    int i = 0, hitLength = 44100, shape = 0;
    int q = 0, period = 2, len = 1;
    float lenF = 1, oscStep = 0;
    float sr = 44100, gain = 1;
    Rng noise;
    DecayEnv bodyEnv;
    Biquad lp;
    HighpassD hp;
    float lastLp = -1, lastHp = -1;
    Smoother sm;

    void latchPeriod(const float *c) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/Pulsar.cpp`:

```cpp
#include "Pulsar.h"

namespace gdsp {

void PulsarVoice::latchPeriod(const float *c) GDSP_NONBLOCKING {
    float pitch = c[PU_TUNE];
    int p = int(sr / std::fmax(pitch, 20.0f));
    period = p < 2 ? 2 : p;
    float t = float(i) / sr;
    float masking = c[PU_MASKING];
    float maskMod = masking > 0.001f
        ? (1 - (masking * 0.5f) * (1 + std::sin(((2 * kSwiftPi) * c[PU_MASK_RATE]) * t)))
        : 1.0f;
    float duty = std::fmax(0.02f, std::fmin(1.0f, c[PU_DUTY] * maskMod));
    int pl = int((float(period) * duty) * c[PU_WIDTH]);
    if (pl < 1) { pl = 1; }
    int left = hitLength - i;
    len = pl < period ? pl : period;
    if (left < len) { len = left; }
    lenF = float(len);
    float mix = c[PU_FORMANT_MIX];
    float oscFreq = pitch * (1 - mix) + c[PU_FORMANT] * mix;
    oscStep = ((2 * kSwiftPi) * oscFreq) / sr;
}

void PulsarVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0; q = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    shape = clampDisc(in.disc[0], 0, 3);
    noise = streamRng(in.seed, 0);
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[PU_BODY_DECAY], sr);
    lp.reset(); hp.reset(); lastLp = -1; lastHp = -1;
}

float PulsarVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, PU_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[PU_BODY_DECAY], sr);
            float lc = 500 + (c[PU_BRIGHTNESS] * sr) * 0.4f;
            if (lc != lastLp) { lp.setLowpass(lc, sr); lastLp = lc; }
            if (c[PU_HP] != lastHp) { hp.set(c[PU_HP], sr); lastHp = c[PU_HP]; }
        }
        if (q == 0) { latchPeriod(c); }
        float env = bodyEnv.next();
        float sig = 0;
        if (q < len) {
            float w;
            switch (shape) {
            case 1: {   // Gaussian
                float ph = float(q) / lenF;
                float x = (ph - 0.5f) * 2;
                w = std::exp(((-x) * x) * 4);
                break;
            }
            case 2: {   // Triangle
                float ph = float(q) / lenF;
                w = ph < 0.5f ? ph * 2 : (1 - ph) * 2;
                break;
            }
            case 3: w = 1.0f; break;   // Square
            default: w = std::sin(float(q) * (kSwiftPi / lenF)); break;   // Hann (sine)
            }
            float m = std::sin(float(q) * oscStep) * w;
            float noiseMix = c[PU_NOISE];
            if (noiseMix > 0.001f) { m += (noise.bipolar() * noiseMix) * w; }
            sig = m * env;
        }
        if (++q >= period) { q = 0; }

        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[PU_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes:
- Swift latches at `sampleIdx` = the period start; `t = Float(sampleIdx) / sr` is the voice's `i` at `q == 0`.
- `actualLen = min(pulsaretLen, pitchPeriod, n - sampleIdx)`: the voice uses `hitLength`, which equals `n` (no look-ahead: the hit length is known at trigger).
- The Hann window in Swift is `vvsinf(Float(s) * (Float.pi / lenF))`; the oscillator is `vvsinf(Float(s) * twopiFreqOverSr)` with `twopiFreqOverSr = 2 * Float.pi * oscFreq / sr`. `vvsinf` and `sinf` may differ in the last bit; no feedback, so that stays far below the bound.
- Noise: `mixBuf[s] += Float.random(in: -1...1) * noiseMix * windowBuf[s]`, i.e. `(r * noiseMix) * w`, added after `osc * w`. Then `* env`, then into `sig` (which is 0, so `sig = m * env` is exact).
- The low-pass runs before the high-pass, as in Swift.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "Pulsar.h"`, add `{GDSP_ENGINE_PULSAR, kPulsarSlots, PU_SLOT_COUNT, true, PU_TUNE, -1},`.
- `Voices.h`: `#include "Pulsar.h"`, add `PulsarVoice pu;`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_PULSAR: v.pu.trigger(in); break;`
  - `case GDSP_ENGINE_PULSAR: return v.pu.render(live, out, frames, false);`
  - `case GDSP_ENGINE_PULSAR: v.pu.render(live, out, frames, true); break;`
  - `case GDSP_ENGINE_PULSAR: return true;   // no whole-buffer constants`

Run `xcodegen generate`.

- [ ] **Step 6: Fidelity**

Run `swift test --filter PulsarStreamTests`. All fidelity cases must pass.
- If the low-pass costs the bound at `pu_brightness` max (cutoff near 0.49 sr), apply ruling 5's `kSwiftPi` fallback and record the numbers.
- Otherwise bisect as in Task 2 (window, oscillator, noise, low-pass, high-pass).

Record the worst case per group in the report.

- [ ] **Step 7: Sweep table**

Measure and fill `sweepCases` as in Task 2 Step 7 (12 slots, `Self.params(for:)`, cut 2048, B2 ruling 6). The period-latched slots may not be provable (ruling 1): `pu_tune`, `pu_duty`, `pu_formant`, `pu_formant_mix`, `pu_masking`, `pu_mask_rate`, `pu_width`. Put the measurements in the doc comment. Run again: all PASS.

- [ ] **Step 8: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream Pulsar through the C++ voice pool"
```

---

### Task 4: Stochastic streams

**Files:**
- Create: `Sources/GroovyDSP/Stochastic.h`, `Sources/GroovyDSP/Stochastic.cpp`, `Tests/GroovyBoxTests/StochasticStreamTests.swift`
- Modify: `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/StochasticEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 `GDSP_ENGINE_STOCHASTIC`, `Rng::unit`, `VoiceRng.unit`. From B2-B4: `Smoother`, `DecayEnv`, `Biquad::setBandpass`, `HighpassD`, `waveFold`, `saturate`, `clampDisc`, `kSwiftPi`, `VoiceInit`, `highpassDouble`, `StreamedFidelity`, `StreamedSweep`, `StreamedSmoothing`.
- Produces: `gdsp::StochasticVoice`, `kStochasticSlots`, `ST_*` slot enum, `StochasticEngine.streamKind`, `StochasticEngine.render(sampleCount:sampleRate:params:seed:)`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/StochasticStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Stochastic stream")
struct StochasticStreamTests {
    static let engine = StochasticEngine()
    static let kind = Int32(GDSP_ENGINE_STOCHASTIC)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    /// Params for one slot's smoothing and sweep checks: the resonance
    /// frequency acts only with resonance on.
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key == "st_res_freq" { p["st_resonance"] = 0.5 }
        return p
    }

    @Test("slot table matches the Swift engine (percussion)")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(gdsp_slot_count(Self.kind) == 11)
        #expect(gdsp_engine_is_tonal(Self.kind) == 0)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(StochasticEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("every distribution with every interpolation matches", arguments: 0...23)
    func distInterp(combo: Int) {
        var p = Self.engine.defaultParams
        p["st_dist"] = Double(combo / 6); p["st_interp"] = Double(combo % 6)
        p["st_chaos"] = 0.8; p["st_walk"] = 0.5
        StreamedFidelity.check(Self.engine, "dist \(combo / 6) interp \(combo % 6)", p)
    }

    @Test("crush, resonance and fold together match")
    func postChain() {
        var p = Self.engine.defaultParams
        p["st_crush"] = 0.7; p["st_resonance"] = 0.8; p["st_res_freq"] = 2500; p["st_fold"] = 0.9
        StreamedFidelity.check(Self.engine, "post chain", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("out-of-range menu values render as the nearest valid one")
    func hostileDiscrete() { StreamedFidelity.checkHostileDiscrete(Self.engine, kind: Self.kind) }

    @Test("percussion setup: one calibration for every note slot")
    func percussionSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "perc")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count == 1)
    }

    /// Review Focus 2: a faster density past the trigger-time point count.
    @Test("a density LFO past the trigger point count keeps the hit moving to its end")
    func densityPastCap() {
        var p = Self.engine.defaultParams
        p["st_body_decay"] = 1   // keep the tail audible
        let s = Self.slot("st_density")
        let x = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 1, fromBlock: 2)
        #expect(x.allSatisfy { $0.isFinite })
        let tail = Array(x[(x.count - 2205)...])
        // Not held on one point: the tail keeps changing sample to sample.
        let moves = zip(tail.dropFirst(), tail).filter { $0 != $1 }.count
        #expect(moves > 1000)
        let slow = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: -1, fromBlock: 2)
        #expect(slow.allSatisfy { $0.isFinite })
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

`StreamedFidelity.modulatedHit` renders the engine's own hit length (0.5 s for percussion), so `x.count` is 22050 here. If it renders a fixed length instead, use the hit length from `StreamedFidelity.hitLength(Self.engine)` for the tail slice, and say so in the report.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter StochasticStreamTests`
Expected: failures (`gdsp_slot_count(13) == 0`).

- [ ] **Step 3: The Swift reference**

In `StochasticEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_STOCHASTIC) }`.
- Move the render body into `render(sampleCount:sampleRate:params:seed:)`; the old signature forwards with `seed: UInt32.random(in: .min ... .max)`.
- After the param reads: `var pointRng = VoiceRng.stream(seed, 0)` and `var wobbleRng = VoiceRng.stream(seed, 1)` (ruling 3).
- In the point loop: `let effectiveStep = step * (1 + (chaos > 0.001 ? chaos * pointRng.bipolar() : 0))` and `var raw = sampleDistribution(dist, step: effectiveStep, rng: &pointRng)`.
- In interpolation case 5: `let wobble = 0.15 * wobbleRng.bipolar()`.
- Replace `sampleDistribution` with:

```swift
    /// Generate a random value from the selected probability distribution
    /// (draws from `rng`, B5 ruling 4).
    private func sampleDistribution(_ dist: Int, step: Float, rng: inout VoiceRng) -> Float {
        switch dist {
        case 0:
            // Uniform
            return rng.bipolar() * step
        case 1:
            // Gaussian (Box-Muller)
            let u1 = max(0.0001, rng.unit())
            let u2 = rng.unit()
            return sqrt(-2 * log(u1)) * cos(2 * Float.pi * u2) * step * 0.4
        case 2:
            // Cauchy (heavy tails)
            let u = 0.05 + 0.9 * rng.unit()  // avoid extreme poles
            return tan(Float.pi * (u - 0.5)) * step * 0.2
        case 3:
            // Logistic
            let u = max(0.01, min(0.99, rng.unit()))
            return log(u / (1 - u)) * step * 0.15
        default:
            return rng.bipolar() * step
        }
    }
```

- Replace `var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)` / `hp.processInPlace(&sig, count: n)` with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)`.
- Change nothing else.

Registry entry: `Entry(name: "Stochastic", kind: Int32(GDSP_ENGINE_STOCHASTIC), discreteKeys: ["st_dist", "st_interp"]),`

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/Stochastic.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum STSlot : int {
    ST_DENSITY = 0, ST_WALK, ST_STEP, ST_RESONANCE, ST_RES_FREQ, ST_BODY_DECAY, ST_CHAOS,
    ST_CRUSH, ST_DRIVE, ST_HP, ST_FOLD, ST_SLOT_COUNT
};

/// Must match StochasticEngine.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kStochasticSlots[ST_SLOT_COUNT] = {
    {"st_density", 20, 12000, 1}, {"st_walk", 0, 1, 1}, {"st_step", 0.1f, 2, 1},
    {"st_resonance", 0, 1, 1}, {"st_res_freq", 100, 8000, 2}, {"st_body_decay", 0.02f, 1, 2},
    {"st_chaos", 0, 1, 1}, {"st_crush", 0, 1, 1}, {"st_drive", 0.5f, 11, 1},
    {"st_hp", 20, 800, 1}, {"st_fold", 0, 1, 1},
};

/// Streamed port of StochasticEngine.render (Swift), per sample. disc:
/// distribution (0-3), interpolation (0-5), clamped at trigger. Control
/// points are generated lazily, two ahead of playback, from stream 0; the
/// Drunk wobble draws from stream 1 (B5 rulings 3 and 6).
struct StochasticVoice {
    static constexpr int kNoCap = 0x3FFFFFFF;
    int i = 0, hitLength = 22050, dist = 1, interp = 1;
    int spp = 1, spp0 = 1, j = 0, idx0 = 0, gen = -1, cap = 1;
    float pts[4] = {};
    float prevValue = 0;
    float sr = 44100, gain = 1;
    Rng pointRng, wobbleRng;
    DecayEnv bodyEnv;
    Biquad bp;
    HighpassD hp;
    float lastBpF = -1, lastBpQ = -1, lastHp = -1;
    Smoother sm;

    /// Swift: samplesPerPoint = max(1, Int(sr / max(density, 20))).
    static int samplesPerPoint(float density, float sr) GDSP_NONBLOCKING;
    /// One control point (StochasticEngine's point loop body), from live c.
    float drawPoint(const float *c) GDSP_NONBLOCKING;
    /// Generate points up to index min(k, cap).
    void ensure(int k, const float *c) GDSP_NONBLOCKING;
    /// Point k clamped to [0, cap] (Swift's index clamps).
    float point(int k) const GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/Stochastic.cpp`:

```cpp
#include "Stochastic.h"

namespace gdsp {

int StochasticVoice::samplesPerPoint(float density, float sr) GDSP_NONBLOCKING {
    int s = int(sr / std::fmax(density, 20.0f));
    return s < 1 ? 1 : s;
}

float StochasticVoice::drawPoint(const float *c) GDSP_NONBLOCKING {
    float chaos = c[ST_CHAOS], walk = c[ST_WALK];
    float effStep = c[ST_STEP] * (1 + (chaos > 0.001f ? chaos * pointRng.bipolar() : 0.0f));
    float raw;
    switch (dist) {
    case 0: raw = pointRng.bipolar() * effStep; break;
    case 1: {
        float u1 = std::fmax(0.0001f, pointRng.unit());
        float u2 = pointRng.unit();
        raw = ((std::sqrt(-2 * std::log(u1)) * std::cos((2 * kSwiftPi) * u2)) * effStep) * 0.4f;
        break;
    }
    case 2: {
        float u = 0.05f + 0.9f * pointRng.unit();
        raw = (std::tan(kSwiftPi * (u - 0.5f)) * effStep) * 0.2f;
        break;
    }
    default: {
        float u = std::fmax(0.01f, std::fmin(0.99f, pointRng.unit()));
        raw = (std::log(u / (1 - u)) * effStep) * 0.15f;
        break;
    }
    }
    if (walk > 0.001f) {
        float target = prevValue + raw * (1 - walk);
        raw = raw * (1 - walk) + (target - raw) * walk;
        raw = std::fmax(-1.0f, std::fmin(1.0f, prevValue + raw * effStep));
    }
    float p = std::fmax(-1.0f, std::fmin(1.0f, raw));
    prevValue = p;
    return p;
}

void StochasticVoice::ensure(int k, const float *c) GDSP_NONBLOCKING {
    int upTo = k < cap ? k : cap;
    while (gen < upTo) { ++gen; pts[gen & 3] = drawPoint(c); }
}

float StochasticVoice::point(int k) const GDSP_NONBLOCKING {
    int idx = k < 0 ? 0 : (k > cap ? cap : k);
    return pts[idx & 3];
}

void StochasticVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    dist = clampDisc(in.disc[0], 0, 3);
    interp = clampDisc(in.disc[1], 0, 5);
    pointRng = streamRng(in.seed, 0);
    wobbleRng = streamRng(in.seed, 1);
    spp0 = spp = samplesPerPoint(in.cont[ST_DENSITY], sr);
    cap = hitLength / spp0 + 1;          // Swift numPoints - 1, numPoints = n / spp + 2
    j = 0; idx0 = 0; gen = -1; prevValue = 0;
    ensure(2, in.cont);
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[ST_BODY_DECAY], sr);
    bp.reset(); hp.reset(); lastBpF = -1; lastBpQ = -1; lastHp = -1;
}

float StochasticVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, ST_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[ST_BODY_DECAY], sr);
            float bq = 0.5f + c[ST_RESONANCE] * 10;
            if (c[ST_RES_FREQ] != lastBpF || bq != lastBpQ) {
                bp.setBandpass(c[ST_RES_FREQ], c[ST_RES_FREQ] / bq, sr);
                lastBpF = c[ST_RES_FREQ]; lastBpQ = bq;
            }
            if (c[ST_HP] != lastHp) { hp.set(c[ST_HP], sr); lastHp = c[ST_HP]; }
        }
        if (j >= spp) {
            j = 0; ++idx0;
            int s = samplesPerPoint(c[ST_DENSITY], sr);
            if (s != spp0) { cap = kNoCap; }   // ruling 6: lift the cap once modulated
            spp = s;
            ensure(idx0 + 2, c);
        }
        float frac = float(j) / float(spp);
        ++j;
        float p0 = point(idx0), p1 = point(idx0 + 1);
        float sig;
        switch (interp) {
        case 0: sig = p0; break;
        case 1: sig = p0 + (p1 - p0) * frac; break;
        case 2: {
            float pM1 = point(idx0 - 1), p2 = point(idx0 + 2);
            float t = frac, t2 = t * t, t3 = t2 * t;
            sig = 0.5f * ((((2 * p0) + (-pM1 + p1) * t)
                           + ((((2 * pM1) - (5 * p0)) + (4 * p1)) - p2) * t2)
                          + ((((-pM1) + (3 * p0)) - (3 * p1)) + p2) * t3);
            break;
        }
        case 3: {
            float t = (1 - std::cos(kSwiftPi * frac)) * 0.5f;
            sig = p0 + (p1 - p0) * t;
            break;
        }
        case 4: {
            float t = (frac * frac) * frac;
            sig = p0 + (p1 - p0) * t;
            break;
        }
        default: {   // 5: Drunk
            float target = p0 + (p1 - p0) * frac;
            float wobble = 0.15f * wobbleRng.bipolar();
            sig = target + wobble * (1 - frac);
            break;
        }
        }
        sig = sig * bodyEnv.next();

        float crush = c[ST_CRUSH];
        if (crush > 0.01f) {
            int levels = int(256 * (1 - crush * 0.97f));
            if (levels < 2) { levels = 2; }
            float lf = float(levels);
            sig = std::round(sig * lf) / lf;
        }
        float res = c[ST_RESONANCE];
        float rs = bp.process(sig);      // always run: continuous state (ruling 7)
        if (res > 0.01f) { sig = sig * (1 - res) + (rs * res) * 3; }
        float fold = c[ST_FOLD];
        if (fold > 0.01f) {
            float folded = waveFold(sig, 1 + fold * 4);
            sig = sig * (1 - fold) + folded * fold;
        }

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[ST_DRIVE]);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes:
- **Index equality.** Swift's `idx0 = Int(Float(i) / Float(spp))` equals `i / spp` for every `i < 2^24` and `spp >= 1`. `frac` uses the segment counter (ruling 6).
- **Clamps.** Swift clamps `idx1` and `idx2` to `numPoints - 1 = n / spp + 1`; `cap` is that value. At trigger, `ensure(2)` generates points 0, 1 and 2, or up to `cap`. Before each segment, `ensure(idx0 + 2)` generates exactly the points Swift's up-front loop made, in the same order.
- **Cubic.** Swift's expression is `0.5 * ((2 * p0) + (-pM1 + p1) * t + (2 * pM1 - 5 * p0 + 4 * p1 - p2) * t2 + (-pM1 + 3 * p0 - 3 * p1 + p2) * t3)`, grouped left to right as above.
- **Order of stages.** Interpolation, then `* bodyEnv`, then crush, then the band-pass mix, then fold. The fold mix uses the post-band-pass signal, as in Swift. Then the high-pass, gain and saturation. There is no final `* 0.5`.
- **Rounding.** Swift `.rounded()` is round-half-away-from-zero, which is `std::round`.
- **Band-pass.** Swift's `BiquadFilter.bandpass(center:bandwidth:sampleRate:)` must match `Biquad::setBandpass`. If the post-chain case misses only with resonance on, compare the coefficient formulas first and apply ruling 5's `kSwiftPi` fallback if they differ only in pi.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "Stochastic.h"`, add `{GDSP_ENGINE_STOCHASTIC, kStochasticSlots, ST_SLOT_COUNT, false, -1, -1},`.
- `Voices.h`: `#include "Stochastic.h"`, add `StochasticVoice st;`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_STOCHASTIC: v.st.trigger(in); break;`
  - `case GDSP_ENGINE_STOCHASTIC: return v.st.render(live, out, frames, false);`
  - `case GDSP_ENGINE_STOCHASTIC: v.st.render(live, out, frames, true); break;`
  - `case GDSP_ENGINE_STOCHASTIC: return true;   // no whole-buffer constants`

Run `xcodegen generate`.

- [ ] **Step 6: Fidelity**

Run `swift test --filter StochasticStreamTests`. Every fidelity, distribution/interpolation and post-chain case must pass.

Expected error sources:
- the envelope;
- the `frac` ulps (ruling 6);
- the gain.

Watch three things:
- **Crush.** `std::round` near a .5 boundary can flip a level when `frac` differs by an ulp. If a crush case misses by a few isolated samples, measure how many samples differ and how much it costs. Record a ruling with the value; do not loosen the bound silently.
- **`st_density` max.** This is 3 samples per point, so the `frac` ulps are densest here.
- **Interpolation 2 (cubic) at the end of the hit.** This is where the cap clamps.

Record the worst case per group.

- [ ] **Step 7: Sweep table**

Measure and fill `sweepCases` as in Task 2 Step 7 (11 slots, `Self.params(for:)`, cut 2048, B2 ruling 6). These slots may not be provable:
- `st_density`, `st_walk`, `st_step` and `st_chaos` act per point (ruling 6);
- `st_crush` steps (ruling 10).

Put the measurements in the doc comment. Run again: all PASS.

- [ ] **Step 8: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream Stochastic through the C++ voice pool"
```

---

### Task 5: Scanned streams

**Files:**
- Create: `Sources/GroovyDSP/Scanned.h`, `Sources/GroovyDSP/Scanned.cpp`, `Tests/GroovyBoxTests/ScannedStreamTests.swift`
- Modify: `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/ScannedEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 `GDSP_ENGINE_SCANNED`. From B2-B4: `SlotInfo` with `target` / `atTrigger`, `Smoother`, `DecayEnv`, `Biquad`, `HighpassD`, `saturate`, `clampDisc`, `kSwiftPi`, `VoiceInit`, `highpassDouble`, `StreamedFidelity`, `StreamedSweep`, `StreamedSmoothing`.
- Produces: `gdsp::ScannedVoice`, `kScannedSlots`, `SC_*` slot enum, `ScannedEngine.streamKind`, `ScannedEngine.render(sampleCount:sampleRate:params:seed:)`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/ScannedStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Scanned stream")
struct ScannedStreamTests {
    static let engine = ScannedEngine()
    static let kind = Int32(GDSP_ENGINE_SCANNED)
    /// sc_masses is structural; sc_strike and sc_strike_pos are trigger-time
    /// targets (ruling 9), so they have no in-hit smoothing.
    static let structural: Set<String> = ["sc_masses"]
    static let atTrigger: Set<String> = ["sc_strike", "sc_strike_pos"]

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    @Test("slot table matches the Swift engine; sc_masses is structural")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind, structural: Self.structural)
        #expect(Self.key(0) == "sc_tune")
        #expect(gdsp_slot_count(Self.kind) == 12)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(ScannedEngine()).map(\.name))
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

    @Test("every mass count step matches", arguments: [16, 33, 64, 127, 128])
    func masses(m: Int) {
        var p = Self.engine.defaultParams
        p["sc_masses"] = Double(m)
        StreamedFidelity.check(Self.engine, "masses \(m)", p)
    }

    /// Review Focus 3.
    @Test("the stiffest, fastest, most nonlinear chain stays finite and matches")
    func extremes() {
        var p = Self.engine.defaultParams
        p["sc_masses"] = 128; p["sc_sim_speed"] = 4; p["sc_nonlin"] = 0.5
        p["sc_stiffness"] = 1; p["sc_damping"] = 0.9999; p["sc_strike"] = 1
        for shape in 0...7 {
            p["sc_shape"] = Double(shape)
            #expect(StreamedFidelity.streamed(Self.engine, p).allSatisfy { $0.isFinite })
            StreamedFidelity.check(Self.engine, "extremes shape \(shape)", p)
        }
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

    @Test("strike and strike position take the LFO at trigger, not inside the hit",
          arguments: ["sc_strike", "sc_strike_pos"])
    func triggerTime(key: String) {
        var p = Self.engine.defaultParams
        p["sc_nonlin"] = 0.3     // strike only changes the sound through the nonlinearity
        let s = Self.slot(key)
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let late = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: -0.5, fromBlock: 4)
        #expect(plain == late, "\(key): an offset after the trigger must not change the hit")
        let early = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: -0.5)
        #expect(early != plain, "\(key): an offset at the trigger must change the hit")
    }

    @Test("smoothing is wired for every in-hit target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let k = Self.key(slot)
            if Self.structural.contains(k) || Self.atTrigger.contains(k) { continue }
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.engine.defaultParams)
            #expect(d.before == 0, "\(k)")
            #expect(d.after > 0, "\(k)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 7). Excludes
    /// sc_masses, sc_strike and sc_strike_pos.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every in-hit target sweeps without clicks", arguments: Array(0..<12))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        if Self.structural.contains(k) || Self.atTrigger.contains(k) { return }
        let c = Self.sweepCases[k]!
        let p = Self.engine.defaultParams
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

Run: `swift test --filter ScannedStreamTests`
Expected: failures (`gdsp_slot_count(14) == 0`).

- [ ] **Step 3: The Swift reference**

In `ScannedEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_SCANNED) }`.
- Move the render body into `render(sampleCount:sampleRate:params:seed:)`; the old signature forwards with `seed: UInt32.random(in: .min ... .max)`.
- `initializeShape` gains `rng: inout VoiceRng`; the Noise case becomes `pos[m] = strike * rng.bipolar()`. Call it with `var shapeRng = VoiceRng.stream(seed, 0)` and `rng: &shapeRng`.
- Replace the whole `if i % simInterval == 0 { ... }` block (the nested `withUnsafeMutableBufferPointer` vDSP code) with the scalar form (ruling 8):

```swift
            // Run physics simulation at reduced rate. Scalar loops in the
            // vDSP expression order (B5 ruling 8): forces from the old
            // positions first, then velocities, then positions.
            if i % simInterval == 0 {
                for m in 1..<(numMasses - 1) {
                    var f = pos[m - 1] + pos[m + 1]
                    f = f - pos[m] * 2
                    f = f * stiffness
                    if nonlin > 0.001 {
                        var t = pos[m] * pos[m]
                        t = t * pos[m]
                        t = t * (nonlin * (-4.0))
                        f = f + t
                    }
                    forces[m] = f
                }
                for m in 1..<(numMasses - 1) {
                    var v = forces[m] * dt + vel[m]
                    v = v * damping
                    vel[m] = v
                    let p = v * dt + pos[m]
                    pos[m] = min(max(p, -2), 2)
                }
            }
```

  `temp` and `innerCount` become unused; delete them. `vDSP_vclip` clips to `[lo, hi]` as `min(max(x, lo), hi)`.
- Replace the output-chain `var hp = BiquadFilter.highpass(...)` / `hp.processInPlace(&sig, count: n)` with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)`.
- Change nothing else.

Before the swap, record the old Swift render's relative RMS difference against the new one for defaults and for `sc_nonlin` 0.5 (a throwaway local comparison; do not commit it), and put the numbers in the report. This shows the scalar rewrite does not change the sound.

Registry entry: `Entry(name: "Scanned", kind: Int32(GDSP_ENGINE_SCANNED), discreteKeys: ["sc_shape"]),`

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/Scanned.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum SCSlot : int {
    SC_TUNE = 0, SC_MASSES, SC_STIFFNESS, SC_DAMPING, SC_STRIKE, SC_STRIKE_POS, SC_NONLIN,
    SC_BODY_DECAY, SC_BRIGHTNESS, SC_DRIVE, SC_HP, SC_SIM_SPEED, SC_SLOT_COUNT
};

/// Must match ScannedEngine.paramRanges and ParamCurve.knobCurve(for:).
/// sc_tune is the Tune slot (Hz in the voice). sc_masses is structural;
/// sc_strike and sc_strike_pos are trigger-time targets (B5 ruling 9).
inline constexpr SlotInfo kScannedSlots[SC_SLOT_COUNT] = {
    {"sc_tune", -12, 12, 1}, {"sc_masses", 16, 128, 1, false},
    {"sc_stiffness", 0.01f, 1, 1}, {"sc_damping", 0.99f, 0.9999f, 1},
    {"sc_strike", 0, 1, 1, true, true}, {"sc_strike_pos", 0.01f, 0.99f, 1, true, true},
    {"sc_nonlin", 0, 0.5f, 1}, {"sc_body_decay", 0.05f, 2, 2}, {"sc_brightness", 0, 1, 1},
    {"sc_drive", 0.5f, 11, 1}, {"sc_hp", 20, 400, 1}, {"sc_sim_speed", 0.5f, 4, 1},
};

/// Streamed port of ScannedEngine.render (Swift), per sample. disc: shape
/// (0-7, clamped at trigger). The chain is scalar on both sides (ruling 8).
struct ScannedVoice {
    static constexpr int kMaxMasses = 128;
    float pos[kMaxMasses], vel[kMaxMasses], force[kMaxMasses];
    int masses = 32, shape = 0, i = 0, hitLength = 44100, attackSamples = 132, simLeft = 1;
    float scanPhase = 0;
    float sr = 44100, gain = 1;
    DecayEnv bodyEnv;
    Biquad lp;
    HighpassD hp;
    float lastLp = -1, lastHp = -1;
    Smoother sm;

    /// ScannedEngine.initializeShape, verbatim; Noise draws from `rng`.
    void initShape(float strike, float strikePos, Rng &rng) GDSP_NONBLOCKING;
    /// One physics step from the live params.
    void step(const float *c) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/Scanned.cpp`:

```cpp
#include "Scanned.h"

namespace gdsp {

void ScannedVoice::initShape(float strike, float strikePos, Rng &rng) GDSP_NONBLOCKING {
    const int n = masses;
    int center = int(strikePos * float(n));
    if (center > n - 2) { center = n - 2; }
    if (center < 1) { center = 1; }
    switch (shape) {
    case 1: {   // Hammer
        int width = n / 8 < 1 ? 1 : n / 8;
        for (int m = 0; m < n; ++m) {
            float d = float(m - center) / float(width);
            pos[m] = strike * std::exp(((-d) * d) * 2);
        }
        break;
    }
    case 2:     // Noise
        for (int m = 1; m < n - 1; ++m) { pos[m] = strike * rng.bipolar(); }
        break;
    case 3:     // Sine
        for (int m = 0; m < n; ++m) { pos[m] = strike * std::sin((kSwiftPi * float(m)) / float(n - 1)); }
        break;
    case 4:     // Square
        for (int m = 0; m < n; ++m) { pos[m] = m < n / 2 ? strike : -strike; }
        break;
    case 5:     // Sawtooth
        for (int m = 0; m < n; ++m) { pos[m] = strike * ((2 * float(m)) / float(n - 1) - 1); }
        break;
    case 6: {   // Impulse train
        int spacing = n / 6 < 1 ? 1 : n / 6;
        for (int s = spacing; s < n - 1; s += spacing) { pos[s] = strike * (s % 2 == 0 ? 1.0f : -1.0f); }
        break;
    }
    case 7:     // Spiral
        for (int m = 0; m < n; ++m) {
            float t = float(m) / float(n - 1);
            pos[m] = (strike * t) * std::sin((kSwiftPi * 4) * t);
        }
        break;
    default:    // Pluck
        pos[center] = strike;
        break;
    }
    pos[0] = 0;
    pos[n - 1] = 0;
}

void ScannedVoice::step(const float *c) GDSP_NONBLOCKING {
    const float stiff = c[SC_STIFFNESS], damp = c[SC_DAMPING], nl = c[SC_NONLIN];
    const float dt = std::fmin(0.8f / std::sqrt(std::fmax(stiff, 0.01f)), 1.0f);
    const int n = masses;
    for (int m = 1; m < n - 1; ++m) {
        float f = pos[m - 1] + pos[m + 1];
        f = f - pos[m] * 2;
        f = f * stiff;
        if (nl > 0.001f) {
            float t = pos[m] * pos[m];
            t = t * pos[m];
            t = t * (nl * (-4.0f));
            f = f + t;
        }
        force[m] = f;
    }
    for (int m = 1; m < n - 1; ++m) {
        float v = force[m] * dt + vel[m];
        v = v * damp;
        vel[m] = v;
        float p = v * dt + pos[m];
        pos[m] = std::fmin(std::fmax(p, -2.0f), 2.0f);
    }
}

void ScannedVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    shape = clampDisc(in.disc[0], 0, 7);
    int m = int(in.cont[SC_MASSES]);
    masses = m < 16 ? 16 : (m > kMaxMasses ? kMaxMasses : m);
    for (int k = 0; k < kMaxMasses; ++k) { pos[k] = 0; vel[k] = 0; force[k] = 0; }
    Rng rng = streamRng(in.seed, 0);
    initShape(in.cont[SC_STRIKE], in.cont[SC_STRIKE_POS], rng);
    int a = int(sr * 0.003f);
    attackSamples = a < hitLength ? a : hitLength;
    simLeft = 1; scanPhase = 0;
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[SC_BODY_DECAY], sr);
    lp.reset(); hp.reset(); lastLp = -1; lastHp = -1;
}

float ScannedVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, SC_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[SC_BODY_DECAY], sr);
            float lc = 200 + (c[SC_BRIGHTNESS] * sr) * 0.4f;
            if (lc != lastLp) { lp.setLowpass(lc, sr); lastLp = lc; }
            if (c[SC_HP] != lastHp) { hp.set(c[SC_HP], sr); lastHp = c[SC_HP]; }
        }
        if (--simLeft <= 0) {
            step(c);
            int iv = int(8.0f / c[SC_SIM_SPEED]);
            simLeft = iv < 1 ? 1 : iv;
        }
        float tablePos = scanPhase * float(masses - 1);
        int idx0 = int(tablePos);
        if (idx0 > masses - 2) { idx0 = masses - 2; }
        if (idx0 < 0) { idx0 = 0; }
        float frac = tablePos - float(idx0);
        float sample = pos[idx0] * (1 - frac) + pos[idx0 + 1] * frac;
        float att = i < attackSamples ? float(i) / float(attackSamples) : 1.0f;
        float sig = (sample * bodyEnv.next()) * att;
        scanPhase += c[SC_TUNE] / sr;
        scanPhase -= float(int(scanPhase));

        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[SC_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes:
- **Sim timing.** Swift runs a step at `i % simInterval == 0`. The countdown starts at 1, so the voice steps at `i = 0, interval, 2 * interval, ...` while the speed is constant (ruling 9).
- **Scan step.** Swift computes `scanInc = pitch / sr` once; the voice computes `c[SC_TUNE] / sr` per sample, which is the same value unmodulated.
- **Clip.** The `vDSP_vclip` order is `min(max(x, lo), hi)`.
- **Phase wrap.** `scanPhase -= Float(Int(scanPhase))` matches Swift.
- **Hammer.** `exp(-dist * dist * 2)` groups as `((-d) * d) * 2`.
- **Spiral.** `strike * t * sin(Float.pi * 4 * t)` groups as `(strike * t) * sin((pi * 4) * t)`.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "Scanned.h"`, add `{GDSP_ENGINE_SCANNED, kScannedSlots, SC_SLOT_COUNT, true, SC_TUNE, -1},`.
- `Voices.h`: `#include "Scanned.h"`, add `ScannedVoice sc;`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_SCANNED: v.sc.trigger(in); break;`
  - `case GDSP_ENGINE_SCANNED: return v.sc.render(live, out, frames, false);`
  - `case GDSP_ENGINE_SCANNED: v.sc.render(live, out, frames, true); break;`
  - `case GDSP_ENGINE_SCANNED: return true;   // no whole-buffer constants`

Run `xcodegen generate`.

- [ ] **Step 6: Fidelity**

Run `swift test --filter ScannedStreamTests`. All fidelity, notes, masses and extremes cases must pass. The chain is bit-exact unmodulated (ruling 8), so the errors come from the envelope, the filters and the gain.

If a case misses:
1. Compare the raw scan output (before the envelope) of both sides with a throwaway local edit.
2. Any difference there is a port bug in the physics or the shapes.

If the nonlinear extremes still drift after the chain is proven bit-exact, measure the difference and record a per-engine bound ruling (spec "Risks").

Record the worst case per group.

- [ ] **Step 7: Sweep table**

Measure and fill `sweepCases` as in Task 2 Step 7 for the 9 in-hit targets (defaults, cut 2048, B2 ruling 6). Put the measurements in the doc comment. Run again: all PASS.

- [ ] **Step 8: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream Scanned through the C++ voice pool"
```

---

### Task 6: Integration, allocation, CPU, docs

**Files:**
- Modify: `Tests/GroovyBoxTests/StreamedKitTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, `README.md` (only if it lists streamed engines), `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`

**Interfaces:**
- Consumes: everything above. The registry-parameterised `PipelineTests` and `StreamedExportTests` cases pick up the four engines automatically; they must pass.
- Produces: the mixed B5 allocation test, a test that every registered engine streams, benchmark numbers, docs.

- [ ] **Step 1: Write the integration tests**

Add to `StreamedKitTests` (inside the suite struct), modelled on `noAllocationMixedB4`:

```swift
    @Test("Every registered engine streams after B5")
    func everyEngineStreams() {
        for e in SynthEngines.all {
            #expect(e.streamKind != Int32(GDSP_ENGINE_NONE), "\(e.name) does not stream")
            #expect(StreamedEngines.entry(kind: e.streamKind)?.name == e.name, "\(e.name) registry entry")
        }
    }

    @Test("Pulse, stochastic and mass-spring engines mixed on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixedB5() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var vo = VosimEngine().defaultParams
        vo["vo_noise"] = 0.5; vo["vo_density"] = 0.3; vo["vo_f2_level"] = 1
        var pu = PulsarEngine().defaultParams
        pu["pu_masking"] = 1; pu["pu_noise"] = 0.5
        var st = StochasticEngine().defaultParams
        st["st_interp"] = 5; st["st_resonance"] = 0.5; st["st_fold"] = 0.5; st["st_crush"] = 0.5
        var sc = ScannedEngine().defaultParams
        sc["sc_masses"] = 128; sc["sc_nonlin"] = 0.5; sc["sc_shape"] = 2
        let tracks: [(any SynthEngine, [String: Double])] = [
            (VosimEngine(), vo), (PulsarEngine(), pu), (StochasticEngine(), st),
            (ScannedEngine(), sc), (FM4OpEngine(), FM4OpEngine().defaultParams),
            (PitchSweepDrum(), PitchSweepDrum().defaultParams),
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
                let tonal = tracks[t].0.isTonal
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: tonal ? Int32((b / 3 % 3) * 10) : -1, velocity: 1, gain: 1, pan: 0,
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

The offsets move every slot of every track, so these all run under live params:
- the period latches;
- the Stochastic density segments and the lifted cap;
- the Scanned countdown;
- the noise thresholds.

- [ ] **Step 2: Run the integration suites**

Run: `swift test --filter StreamedKitTests`, `swift test --filter PipelineTests`, `swift test --filter StreamedExportTests`.
Expected: PASS, including the registry-parameterised cases for "VOSIM", "Pulsar", "Stochastic" and "Scanned". A failure here is an integration bug in Tasks 1-5: fix it at its source and name the task in the report.

- [ ] **Step 3: CPU benchmark**

In `StreamingBenchmarkTests.wholeCallbackCPU`, add `"VOSIM"`, `"VOSIM heavy"`, `"Pulsar"`, `"Stochastic"`, `"Scanned"` and `"Scanned heavy"` to the arguments. Add to the heavy-params `switch`:

```swift
            case "VOSIM":
                // Both formants, 16 pulses each, brightness powf on every
                // pulse sample, full noise and the gap fill, 1 s body.
                p["vo_f2_level"] = 1
                p["vo_pulses"] = 16
                p["vo_brightness"] = 1
                p["vo_noise"] = 0.5
                p["vo_density"] = 0.3
                p["vo_body_decay"] = 1
            case "Scanned":
                // 128 masses stepped every 2 samples with the cubic term on.
                p["sc_masses"] = 128
                p["sc_sim_speed"] = 4
                p["sc_nonlin"] = 0.5
                p["sc_body_decay"] = 2
```

Extend the comment above the switch with one line per new heavy case. Run:

```bash
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
```

Record, for every case (all cases in one run; the earlier batches' rows are re-measurements):
- mean, p99 and max (wall), and max (thread CPU), as percentages of the 11.61 ms budget;
- the minimum live voices.

Run the full benchmark three times and record the max of the three. Gate: max (thread CPU) < 25% for every case in all three runs.

If a case misses, profile the voice and optimise it, recording the numbers before and after. Candidates:
- Scanned: hoist `dt` and the `nl > 0.001f` branch out of the mass loop.
- VOSIM: skip the `powf` when `sharp == 1`.

Optimisations must keep fidelity unchanged: re-run the engine's stream tests.

- [ ] **Step 4: Release build and size check**

Run: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Release build 2>&1 | tail -2`, then `nm` on the built binary filtered for `alloc_counter`.
Expected: BUILD SUCCEEDED and no counter symbols.

Record `sizeof(GDSPHandle)`, `sizeof(VoiceSet)` and the four new voice sizes. Print them from a throwaway local test, or read them from a `static_assert` failure message; do not commit the probe.

- [ ] **Step 5: Docs**

- **`docs/engines/SYNTH_ENGINES.md`**, for each of VOSIM, Pulsar, Stochastic and Scanned, add:
  - "Streamed (C++, B5): every continuous param is an LFO target";
  - the Tune slot (tonal three);
  - the menu params held per hit;
  - the per-period latching (ruling 1, VOSIM and Pulsar);
  - Stochastic's point-rate density (ruling 6);
  - Scanned's structural `sc_masses` and trigger-time `sc_strike` / `sc_strike_pos` (ruling 9).
- **`TODO.md`:**
  - tick the B5 line (line ~98) and the fixture line (~94);
  - keep or add the "After B5" items (ruling 12: `SampleCache` pre-rendering and its audio-thread lock; the Swift engines' future), with file references;
  - add any follow-ups found.
- **`docs/testing.md`:** add `VosimStreamTests`, `PulsarStreamTests`, `StochasticStreamTests`, `ScannedStreamTests`, `StreamedKitTests.noAllocationMixedB5` and `everyEngineStreams`.
- **`CLAUDE.md` GroovyDSP section:** the engine list gains VOSIM, Pulsar, Stochastic and Scanned, and the sentence says every registered engine now streams.
- **`README.md`:** update only if it lists which engines stream.
- **Spec:** set `Status:` to "B2-B5 implemented" and name each batch's branch. Append a "B5 results" section with:
  - the planning rulings 1-12 above;
  - the implementation rulings (lettered after B4's last letter);
  - the fidelity table (worst RMS error per engine and its case);
  - the sweep tables;
  - the benchmark table;
  - the handle size;
  - known gaps.

- [ ] **Step 6: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Tests docs TODO.md CLAUDE.md README.md Sources
git commit -m "docs: B5 results, mixed B5 allocation test and benchmark"
```

## Manual checks for the user (after merge-ready)

Run `swift run`, with each engine on the bass and on one other track:
1. A/B VOSIM, Pulsar, Stochastic and Scanned against the previous build on low (C1-D2), middle and high notes. They should have the same character and level. Stochastic is percussion: check it on a drum track.
2. Put an LFO on Tune for VOSIM and Pulsar. Expect vibrato in small steps (ruling 1); C1 stays C1. Put an LFO on a formant, and on Pulsar's duty and width: these also move per period, so expect a slightly stepped sweep.
3. Put an LFO on the levels, decays, brightness, noise and drive of all four. These should sweep smoothly, with no clicks.
4. Stochastic: an LFO on density changes the point rate; on crush it steps; on resonance and its frequency it sweeps.
5. Scanned:
   - an LFO on stiffness, damping, nonlinearity and sim speed changes the tone inside a hit;
   - an LFO on strike and strike position changes each new hit only;
   - Masses is not offered as an LFO target.
6. Change the shape, distribution and interpolation menus while a pattern plays. Each new hit should take the new setting.
7. Export a WAV with stems. The stems should be present and match playback.
8. Open an older session that has LFO bindings on these engines. The bindings should now be live.
