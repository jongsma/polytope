# Real-time voices B3 (KarplusStrong, Modal) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stream KarplusStrong (the default bass) and Modal live through the GroovyDSP voice pool, so every continuous Sound knob of both tonal engines can take an LFO inside a hit.

**Architecture:** Both engines join the B2 engine table as tonal engines (21-note calibration, 1 s hit). Each gets a C++ voice that reproduces its Swift render sample by sample, and its Swift render is seeded with `VoiceRng` so a fidelity test compares the two exactly. KarplusStrong reuses B1's delay-line rules: integer length until pitch is modulated, then a fractional length that is latched and slewed. Modal's mode bank is a fixed array of 8 phase accumulators and envelopes. A small shared step first moves the double-state high-pass to `DSPCore.h` and lets `gdsp_calibrate` / `gdsp_render_hit` fall back to the voice's own pitch knob.

**Tech Stack:** C++20 (GroovyDSP, `[[clang::nonblocking]]`), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` (B3 row; the B2 results and rulings A-J still hold). Builds on `docs/plans/2026-10-12-realtime-voices-b1-design.md`.

## Global Constraints

- C++ flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off`. Every audio-thread function is `GDSP_NONBLOCKING`, repeated on out-of-line definitions. Setup functions (create, destroy, publish, calibrate, prepare, render_hit, reset) are unmarked and never run on the audio thread.
- No allocation, locks, ObjC bridging, virtual calls or function pointers on the audio thread. All storage is allocated in `gdsp_create`.
- Normalise before saturation: the calibrated per-note gain is applied exactly where Swift calls `normalize`.
- Engine ids are append-only. Existing: `GDSP_ENGINE_WAVEGUIDE = 1`, `PITCHSWEEP = 2`, `DUALOSC = 3`, `METALLIC = 4`, `LAYERED = 5`. New: `GDSP_ENGINE_KARPLUS = 6`, `GDSP_ENGINE_MODAL = 7`.
- Every streamed trigger and every calibration uses seed `0x5EED`.
- Fidelity bound per engine: RMS error <= -60 dB and peak within 0.1 dB against the seeded Swift render. A looser per-engine bound only by a recorded ruling with the measured value.
- CPU gate: whole callback max (thread CPU) < 25% of the 512-frame budget (11.61 ms), release, 6 tracks of one engine, 24 voices, FX on, 2 synth LFOs.
- `GroovyDSP` handle size < 4 MB (`static_assert` in `VoicePool.h`).
- New C++ files need `xcodegen generate` and the regenerated `GroovyBox.xcodeproj` committed.
- "Polytope" in UI text, "GroovyBox" in code. Never change the bundle id, session folder or `.groovy` extension.
- No emojis. Commit prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:` (first line < 70 chars), ending with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- Work on branch `feat/realtime-voices-b3`, cut from `main`. Never push. Never touch the upstream remote.
- Test commands: `swift build`, `swift test --filter <Suite>`, full `swift test` before each commit (look for `Test run with N tests in M suites passed`; the second, 1-test line is the bench target). Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Debug build` (and `Release` in Task 4).

## Rulings made while planning (copied into the spec in Task 4)

1. **Pitch slots.** KarplusStrong `note_hz` (slot 0) and Modal `body_freq` (slot 0) are the engines' `EngineInfo.pitchSlot`, as `wg_pitch` is for Waveguide. On the bass track the note's pitch replaces the slot; on any other track the knob value is the pitch. Neither engine has a detune slot (`detuneSlot = -1`).
   Correction (final review): the sequencer sends the step's note for every tonal engine on every track, so the note replaces the slot on every track; the knob value is the pitch only when no note is sent (tests, `noteHz <= 0`, `noteIndex < 0`).
2. **`noteHz <= 0` means "the voice's own pitch knob"** in `gdsp_calibrate`, `gdsp_calibrate_seeded` and `gdsp_render_hit`, for engines with a pitch slot. The pool already does this for percussion-track triggers (`noteIndex < 0`). This lets the shared fidelity harness pass no note for the knob-pitch cases. No struct changes; the ABI stays 3.
3. **KarplusStrong picks its algorithm at trigger.** The Swift `karplusStrong` renders a KS delay loop for pitches >= 80 Hz and an additive bass below. The C++ voice decides once, from the trigger pitch, and keeps that algorithm for the hit: the structural part of `note_hz` (B2 ruling 2). A `note_hz` LFO then moves the delay length (KS mode: B1 rules, integer length until modulated, then a latched fractional length slewed by at most 0.5 samples per sample) or the additive sine frequency (a `double` phase accumulator, B2 ruling 4). The bass notes C1-D2 (32.7-73.4 Hz) play additive; E2-B3 (82.4-246.9 Hz) play KS.
4. **Shared double-state high-pass.** Both engines end in a low-cutoff high-pass (KarplusStrong a fixed 22 Hz, Modal `hp_freq` down to 20 Hz). B2 rulings C and D showed that a float recursion this close to z = 1 cannot be matched to -60 dB, so both sides use the double-state form: `HighpassD` moves from `PitchSweepDrum.h` to `DSPCore.h`, and Swift's `highpassDouble` moves from `PitchSweepDrum` to `DSPFilters.swift`. PitchSweepDrum output is unchanged bit for bit. The Swift KarplusStrong and Modal references switch to it (seeded test renders only; after this batch neither feeds playback).
5. **KarplusStrong's pitch curve is scalar in Swift** (B2 ruling B): `freq[i] = clip(exp(Float(i) * (1 / sr) * (-1 / bendTime)) * bendBase + noteHz, 20, 800)` replaces the `vDSP_vramp` / `vvexpf` chain, because the Float phase accumulators of the harmonics and sub integrate any ulp difference. C++ computes the same expression per sample from the live (smoothed) values, as PitchSweepDrum does.
6. **Modal `body_modes` is structural.** It is a slot with `target = false`, read at trigger (`Int` truncation, clamped 2...8), like LayeredTransient `body_layers`. `body_decay` has a structural part (the body length `min(Int(sr * body_decay * 5), n)`) and a live part (the mode envelopes); the cut gets a `CutFade` latched once `body_decay` is modulated (B2 ruling F). The fixed 30 ms strike cut gets a `CutFade` latched once `strike_decay` is modulated (B2 ruling G).
7. **Modal strike gate.** Swift skips the strike when `strike_level <= 0.001`. The C++ voice always runs the strike stage (its noise stream and band-pass state advance every strike sample) and adds it only while the live level is above 0.001. Unmodulated output is identical; an LFO can raise a strike from a base of 0.
8. **Modal mode sines are bit-exact.** Swift computes `sin(Float(i) * w)` with a float `w`. The C++ voice accumulates `w` in a `double` (no wrap) and takes `sinf(float(acc))`. While `w` is constant, `acc` is exactly `i * w` (a 24-bit mantissa times `i < 2^16` fits in 53 bits), and `float(acc)` equals Swift's correctly rounded float product. Under modulation the accumulator keeps the phase continuous (B2 ruling 4).
9. **Noise streams and aux.** KarplusStrong: stream 0 is the KS burst (KS mode) or the additive pink (additive mode); `aux[0]` is the pink peak of stream 0 over the whole 1 s hit. Modal: stream 0 is the strike's white noise; no aux.
10. **Biquad pi.** The C++ `Biquad` uses `float(M_PI)` and Swift `BiquadFilter` uses `Float.pi` (B2 note in `DSPCore.h`). This is expected to stay below the bound. If a fidelity case misses because of it (bisect first), add a last parameter `float pi = float(M_PI)` to `Biquad::setLowpass` and `setBandpass`, pass `kSwiftPi` from the B3 voice that needs it, and record the ruling with before and after numbers.
11. **Known gap: Modal bass notes below 40 Hz.** `body_freq`'s range starts at 40 Hz, but the bass notes C1 (32.7 Hz) and D1 (36.7 Hz) are lower. Unmodulated they play at the note pitch. Once a `body_freq` LFO is non-zero, `modulated()` clamps the base into the range first, so those two notes jump up to at least 40 Hz. Recorded in TODO.md; not fixed in this batch (it would change the knob range).

## Review Focus

1. **Bass LFO on `note_hz` crossing 80 Hz.** A hit triggered at 75 Hz (additive) and swept up past 80 Hz must stay additive, and a hit triggered at 100 Hz (KS) and swept below 80 Hz must stay KS: no algorithm switch and no click mid-hit. Test in Task 2.
2. **Default kit end to end.** The default bass is KarplusStrong, so after this batch all six default tracks stream. Per-step bass notes on both algorithms must be audible through `sequencerRender` with no cached bass sample. Test in Task 4.
3. **Extreme KarplusStrong loop.** `ks_feedback` 1.01 with `ks_loop_drive` 0 at the highest note (500 Hz) grows inside the hit. Calibration and output must stay finite, and the streamed hit must still match Swift. Test in Task 2.
4. **Modal strike brought in by an LFO.** With `strike_level` 0 and a `+1` offset on it, the streamed hit must contain a strike (differs from the unmodulated hit in the first 30 ms). Test in Task 3.
5. **Modal bass note below the `body_freq` range.** A Modal bass hit on C1 (32.7 Hz) must match the Swift render at 32.7 Hz when unmodulated. Test in Task 3.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyDSP/DSPCore.h` (modify) | Gains `HighpassD` (moved from `PitchSweepDrum.h`). |
| `Sources/GroovyDSP/PitchSweepDrum.h` (modify) | Loses `HighpassD` (now included through `DSPCore.h`). |
| `Sources/GroovyDSP/Engines.cpp` (modify) | `noteHz <= 0` falls back to the pitch slot (ruling 2). |
| `Sources/GroovyDSP/include/GroovyDSP.h` (modify) | `GDSP_ENGINE_KARPLUS = 6`, `GDSP_ENGINE_MODAL = 7`; doc comments. |
| `Sources/GroovyDSP/KarplusStrong.h/.cpp` (create) | `KarplusVoice` and `kKarplusSlots`. |
| `Sources/GroovyDSP/Modal.h/.cpp` (create) | `ModalVoice` and `kModalSlots`. |
| `Sources/GroovyDSP/EngineTable.cpp`, `Voices.h`, `Voices.cpp` (modify) | Register and dispatch both engines. |
| `Sources/GroovyDSP/VoicePool.cpp` (modify) | `gdsp_debug_voice_length` reports the KarplusStrong length too. |
| `Sources/GroovyBox/DSP/DSPFilters.swift` (modify) | Gains `highpassDouble` (moved from `PitchSweepDrum`). |
| `Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift` (modify) | Calls the shared `highpassDouble`. |
| `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift`, `ModalEngine.swift` (modify) | Seeded render, scalar pitch curve (KS), double high-pass, `streamKind`. |
| `Sources/GroovyBox/SynthEngines/StreamedEngines.swift` (modify) | Two registry entries. |
| `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift` (modify) | Ruling 2 test. |
| `Tests/GroovyBoxTests/KarplusStreamTests.swift`, `ModalStreamTests.swift` (create) | Per-engine tests. |
| `Tests/GroovyBoxTests/StreamedKitTests.swift`, `PipelineTests.swift` (modify) | Mixed tonal allocation test, default bass end to end. |
| `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (modify) | KarplusStrong, Modal and Modal heavy cases. |
| Docs (Task 4) | `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, the spec. |

Voice sizes: `KarplusVoice` holds a 4096-float delay line (16 KB). `ModalVoice` is under 1 KB. With 32 slots the handle grows by about 0.55 MB, from 1.45 MB to about 2 MB; the `static_assert` keeps it under 4 MB. Task 4 records the measured `sizeof` values.

---

### Task 1: Shared groundwork (HighpassD, highpassDouble, pitch fallback)

**Files:**
- Modify: `Sources/GroovyDSP/DSPCore.h`, `Sources/GroovyDSP/PitchSweepDrum.h`, `Sources/GroovyDSP/Engines.cpp`, `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyBox/DSP/DSPFilters.swift`, `Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift`
- Test: `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`

**Interfaces:**
- Consumes: nothing new.
- Produces: `gdsp::HighpassD` (in `DSPCore.h`, unchanged API: `reset()`, `set(float cutoff, float sr)`, `float process(float)`); Swift `func highpassDouble(_ x: inout [Float], count: Int, cutoff: Float, sampleRate sr: Float)` (internal, module scope); ruling 2 behaviour of `gdsp_calibrate_seeded` / `gdsp_render_hit`.

- [ ] **Step 1: Write the failing test**

Add to `GroovyDSPFoundationTests` (inside the existing suite struct):

```swift
    @Test("noteHz 0 renders at the voice's own pitch knob (B3 ruling 2)")
    func noteHzZeroUsesPitchKnob() {
        let e = WaveguideEngine()
        let kind = Int32(GDSP_ENGINE_WAVEGUIDE)
        var p = StreamedEngines.gdspParams(engine: e, params: e.defaultParams)
        let pitch = Float(e.defaultParams["wg_pitch"]!)
        let g0 = gdsp_calibrate(kind, &p, 0, 44100)
        let gp = gdsp_calibrate(kind, &p, pitch, 44100)
        #expect(g0 == gp)
        var a = [Float](repeating: 0, count: 44100)
        var b = [Float](repeating: 0, count: 44100)
        _ = gdsp_render_hit(kind, &p, 0, gp, 0x5EED, 44100, &a, 44100)
        _ = gdsp_render_hit(kind, &p, pitch, gp, 0x5EED, 44100, &b, 44100)
        #expect(a == b)
    }
```

- [ ] **Step 2: Run to verify it fails**

Run: `swift test --filter GroovyDSPFoundation`
Expected: FAIL in `noteHzZeroUsesPitchKnob` (with noteHz 0 the Waveguide renders at the 20 Hz floor, so the gains differ).

- [ ] **Step 3: Implement the fallback**

In `Sources/GroovyDSP/Engines.cpp`, in both `gdsp_calibrate_seeded` and `gdsp_render_hit`, directly after `auto info = gdsp::engineInfo(e);` add:

```cpp
    // B3 ruling 2: no note means the voice's own pitch knob, as for a
    // percussion-track trigger in the pool.
    if (!(noteHz > 0) && info->pitchSlot >= 0) { noteHz = cont[info->pitchSlot]; }
```

In `include/GroovyDSP.h`, add one sentence to the `gdsp_calibrate` and `gdsp_render_hit` comments: `noteHz <= 0 (or NaN) uses the engine's pitch knob from params, for engines that have one.`

- [ ] **Step 4: Move HighpassD**

Cut the whole `HighpassD` struct, with its doc comment, from `Sources/GroovyDSP/PitchSweepDrum.h` and paste it into `Sources/GroovyDSP/DSPCore.h` directly after the `Biquad` struct. In the moved comment, replace "The Swift engine runs the same double-state form (PitchSweepDrum.highpassDouble)." with "Swift references use the same double-state form (`highpassDouble` in DSPFilters.swift)." Nothing else changes; `PitchSweepDrum.h` already includes `DSPCore.h`.

- [ ] **Step 5: Move highpassDouble**

Cut the `private func highpassDouble(...)` method, with its doc comment, out of `PitchSweepDrum` in `Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift`. Paste it at the end of `Sources/GroovyBox/DSP/DSPFilters.swift` as a module-level function (drop `private`), and change "Both sides use this form (C++ HighpassD in PitchSweepDrum.h)." to "Both sides use this form (C++ `HighpassD` in DSPCore.h)." The call in `PitchSweepDrum.render` (`highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)`) stays as it is and now resolves to the free function.

- [ ] **Step 6: Run the tests**

Run: `swift test --filter GroovyDSPFoundation`, then `swift test --filter "PitchSweepDrum stream"`.
Expected: both PASS. PitchSweepDrum fidelity must be unchanged (worst case still about -106 dB).

- [ ] **Step 7: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Sources Tests
git commit -m "refactor: share the double-state high-pass; noteHz 0 uses pitch knob"
```

---

### Task 2: KarplusStrong streams

**Files:**
- Create: `Sources/GroovyDSP/KarplusStrong.h`, `Sources/GroovyDSP/KarplusStrong.cpp`, `Tests/GroovyBoxTests/KarplusStreamTests.swift`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyDSP/VoicePool.cpp`, `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 `HighpassD`, `highpassDouble`, ruling 2. From B2: `Smoother`, `DecayEnv`, `Biquad`, `Pink`, `pinkPeak`, `streamRng`, `saturateAsym`, `kSwiftPi`, `VoiceInit`; Swift `VoiceRng.stream(_:_:)`, `karplusStrong(frequency:sampleCount:sampleRate:feedback:brightness:loopDrive:rng:)`, `StreamedFidelity`, `StreamedSweep`, `StreamedSmoothing`, `gdspRowTags`.
- Produces: `GDSP_ENGINE_KARPLUS = 6`, `gdsp::KarplusVoice`, `kKarplusSlots`, `KS_*` slot enum, `KarplusStrongEngine.streamKind`, `KarplusStrongEngine.render(...seed:)`, `gdsp_debug_voice_length` for KarplusStrong voices (KS length, 0 in additive mode).

**Noise streams:** stream 0 only: the KS burst (`burstLen` draws) in KS mode, or the pink noise (one draw per sample) in additive mode.

**aux:** `[0]` is `pinkPeak(seed, 0, int(sr))`, used only in additive mode.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/KarplusStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("KarplusStrong stream")
struct KarplusStreamTests {
    static let engine = KarplusStrongEngine()
    static let kind = Int32(GDSP_ENGINE_KARPLUS)

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(String(cString: gdsp_slot_key(Self.kind, 0)) == "note_hz")
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(KarplusStrongEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    /// Spec: tonal engines at notes 0, 10 and 20. Note 0 (C1) is additive,
    /// notes 10 (F2) and 20 (B3) run the KS loop.
    @Test("bass notes match the seeded Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        let hz = Const.bassNotes[name]!
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams, hz: hz)
    }

    @Test("KS loop at full feedback, no loop drive, highest pitch matches and stays finite")
    func extremeLoop() {
        var p = Self.engine.defaultParams
        p["ks_feedback"] = 1.01
        p["ks_loop_drive"] = 0
        p["note_hz"] = 500
        StreamedFidelity.check(Self.engine, "feedback 1.01 at 500 Hz", p)
        #expect(StreamedFidelity.streamed(Self.engine, p).allSatisfy { $0.isFinite })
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
        let a = withUnsafeBytes(of: s.aux) { Array($0.bindMemory(to: Float.self)) }
        #expect(a[0] != 1)
    }

    /// Length of the first live voice through `gdsp_render` in 512-frame
    /// blocks with `offset` on note_hz from block 1, after `blocks` blocks.
    static func lengths(noteHz: Double, offset: Double, blocks: Int) -> [Float] {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var p = engine.defaultParams
        p["note_hz"] = noteHz
        var s = StreamedEngines.setup(engine: engine, params: p, drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = gdspRowTags(kind)
        var out: [Float] = []
        for b in 0..<blocks {
            offsets[0] = b >= 1 ? offset : 0
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                                         velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer {
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), $0.baseAddress,
                                Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
                }
            }
            out.append(gdsp_debug_voice_length(h, 0))
        }
        return out
    }

    @Test("unmodulated KS length is the integer Swift delay")
    func integerLength() {
        let l = Self.lengths(noteHz: 110, offset: 0, blocks: 4)
        #expect(l.allSatisfy { $0 == Float(Int(Float(44100) / Float(110))) })
    }

    @Test("a note_hz LFO slews to a fractional length and keeps the KS loop below 80 Hz")
    func fractionalLength() {
        // Trigger at 100 Hz (KS), then pull the pitch down to the 20 Hz floor.
        let l = Self.lengths(noteHz: 100, offset: -1, blocks: 40)
        #expect(l[0] == 441)
        #expect(l.last! > 441 && l.last! <= 44100 / 20)
        #expect(l.contains { $0 != $0.rounded() })
        for i in 1..<l.count { #expect(abs(l[i] - l[i - 1]) <= 0.5 * 512 + 1e-3) }
    }

    @Test("a hit triggered below 80 Hz stays additive under a note_hz LFO")
    func additiveStays() {
        let l = Self.lengths(noteHz: 75, offset: 1, blocks: 20)
        #expect(l.allSatisfy { $0 == 0 })
    }

    /// Note index 10 (F2, 87.3 Hz) runs the KS loop. The default note_hz
    /// (65.41 Hz) is additive, where ks_brightness and ks_loop_drive do
    /// nothing, so the smoothing and sweep tests trigger note 10.
    static let ksNote: Int32 = 10

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, note: Self.ksNote)
            let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
            #expect(d.before == 0, "\(key)")
            #expect(d.after > 0, "\(key)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 7).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: Array(0..<13))
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
        let c = Self.sweepCases[key]!
        let shipped = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: true, note: Self.ksNote)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: false, note: Self.ksNote)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
```

Note on `fractionalLength`: the step bound `0.5 * 512` is the B1 slew limit of 0.5 samples per sample over one block.

Note on `smoothingWired`: if a slot still cannot differ by construction at note 10, give that slot its own params in the test so its stage runs, and say why in a comment. Do not change the helper's behaviour.

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | tail -3`
Expected: compile error, `GDSP_ENGINE_KARPLUS` not found.

- [ ] **Step 3: Engine id**

In `include/GroovyDSP.h`, extend the engine enum (append only):

```c
enum { GDSP_ENGINE_NONE = 0, GDSP_ENGINE_WAVEGUIDE = 1, GDSP_ENGINE_PITCHSWEEP = 2,
       GDSP_ENGINE_DUALOSC = 3, GDSP_ENGINE_METALLIC = 4, GDSP_ENGINE_LAYERED = 5,
       GDSP_ENGINE_KARPLUS = 6, GDSP_ENGINE_MODAL = 7 };
```

Update the `gdsp_debug_voice_length` comment: `Delay length of a Waveguide or KarplusStrong voice (0 for a KarplusStrong voice in additive mode and for other engines).`

- [ ] **Step 4: Seed the Swift engine**

In `KarplusStrongEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_KARPLUS) }`.
- Rename the existing `render(sampleCount:sampleRate:params:)` to `render(sampleCount:sampleRate:params:seed: UInt32)`, and add the production entry (B2 ruling 9):

```swift
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }
```

- Replace the whole pitch-bend block (from `var freq = [Float](...)` through the `vDSP_vclip` call) with the scalar form (ruling 5):

```swift
        // Pitch bend curve, scalar (B2 ruling B): the Float phase
        // accumulators below integrate any ulp difference in freq, and the
        // C++ voice computes this expression per sample.
        var freq = [Float](repeating: 0, count: n)
        let negInvBendTime = -1.0 / bendTime
        let bendBase = noteHz * pow(2.0, pitchBend / 12.0)
        let step = 1.0 / sr
        for i in 0..<n {
            let t = Float(i) * step
            freq[i] = min(max(exp(t * negInvBendTime) * bendBase + noteHz, 20), 800)
        }
```

- Seed the string: replace the `karplusStrong(frequency: noteHz, ...)` call with

```swift
        var ksRng = VoiceRng.stream(seed, 0)
        var ks = karplusStrong(frequency: noteHz, sampleCount: n, sampleRate: sampleRate,
                               feedback: ksFeedback, brightness: ksBrightness,
                               loopDrive: ksLoopDrive, rng: &ksRng)
```

- Replace `var hp = BiquadFilter.highpass(cutoff: 22, sampleRate: sr)` and its `processInPlace` line with `highpassDouble(&sig, count: n, cutoff: 22, sampleRate: sr)` (ruling 4).
- Change nothing else.

Add the registry entry in `StreamedEngines.registry`:
`Entry(name: "KarplusStrong", kind: Int32(GDSP_ENGINE_KARPLUS), discreteKeys: []),`

- [ ] **Step 5: The C++ voice**

`Sources/GroovyDSP/KarplusStrong.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum KSSlot : int {
    KS_NOTE = 0, KS_BEND, KS_BEND_TIME, KS_FEEDBACK, KS_BRIGHTNESS, KS_LOOP_DRIVE, KS_SUB_LEVEL,
    KS_SUB_DECAY, KS_BODY_DECAY, KS_HARMONICS, KS_DRIVE, KS_ASYM, KS_LP_CUTOFF, KS_SLOT_COUNT
};

/// Must match KarplusStrongEngine.paramRanges and ParamCurve.knobCurve(for:).
/// note_hz is the pitch slot (B3 ruling 1).
inline constexpr SlotInfo kKarplusSlots[KS_SLOT_COUNT] = {
    {"note_hz", 20, 500, 1}, {"pitch_bend", 1, 4, 2}, {"bend_time", 0.01f, 0.1f, 2},
    {"ks_feedback", 0.95f, 1.01f, 1}, {"ks_brightness", 0.3f, 1, 1}, {"ks_loop_drive", 0, 1, 1},
    {"sub_level", 0, 0.8f, 1}, {"sub_decay", 0.1f, 1, 2}, {"body_decay", 0.1f, 0.8f, 2},
    {"harmonics", 0, 0.5f, 1}, {"drive", 0.5f, 6, 1}, {"asym", 0, 0.8f, 1},
    {"lp_cutoff", 200, 8000, 1},
};

/// Streamed port of KarplusStrongEngine.render (Swift), per sample.
/// The algorithm (KS loop or additive bass) is fixed at trigger from the
/// trigger pitch (B3 ruling 3).
struct KarplusVoice {
    // >= 44100 / 20 (note_hz lower bound) + 4, a power of two for masking.
    static constexpr int kLineCap = 4096;
    float line[kLineCap];
    int32_t time = 0, hitLength = 44100, maxRender = 35280;
    float length = 2;             // current read length (slewed); 0 in additive mode
    float ksPrev = 0, tailStart = 0;
    bool additive = false;
    double addPhase = 0;
    float pinkPeakV = 1;
    Rng rng;
    Pink pink;
    Biquad loopLp, lp;
    HighpassD hp;
    float harmPhase = 0, subPhase = 0;
    DecayEnv bodyEnv, harmEnv, subEnv;
    float sr = 44100, gain = 1;
    float lastBright = -1, lastLp = -1;
    Smoother sm;

    /// Delay length for a pitch. `integer` reproduces Swift's
    /// `max(2, Int(sr / freq))` (unmodulated path).
    static float targetLength(float sr, float pitch, bool integer) GDSP_NONBLOCKING;
    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples. `fractional`: the pool's latched
    /// pitch-modulated flag (B1). preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, bool fractional, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/KarplusStrong.cpp`:

```cpp
#include "KarplusStrong.h"
#include <cstring>

namespace gdsp {

namespace { constexpr int kMask = KarplusVoice::kLineCap - 1; }

float KarplusVoice::targetLength(float sr, float pitch, bool integer) GDSP_NONBLOCKING {
    float len = sr / std::fmax(pitch, 10.0f);
    if (integer) { len = float(int(len)); }
    return std::fmax(2.0f, std::fmin(len, float(kLineCap - 4)));
}

void KarplusVoice::prepare(const float *, const int32_t *, uint32_t seed, float sr, float *aux) {
    // Additive bass: Swift normalises pinkNoise over the whole tonal hit.
    aux[0] = pinkPeak(seed, 0, int32_t(sr));
}

void KarplusVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; time = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    rng = streamRng(in.seed, 0); pink = Pink{}; pinkPeakV = in.aux[0];
    addPhase = 0; harmPhase = 0; subPhase = 0;
    bodyEnv = DecayEnv{}; harmEnv = DecayEnv{}; subEnv = DecayEnv{};
    loopLp.reset(); lp.reset(); hp.reset(); hp.set(22.0f, sr);
    lastBright = -1; lastLp = -1;
    ksPrev = 0; tailStart = 0;
    std::memset(line, 0, sizeof(line));

    // Swift: noteHz = max(note_hz, 20); karplusStrong: freq = max(frequency, 10).
    float freq = std::fmax(std::fmax(in.noteHz, 20.0f), 10.0f);
    additive = freq < 80;
    length = 0;
    if (additive) { return; }

    length = targetLength(sr, freq, true);
    int delay = int(length);
    int mr = int(sr * 0.80f);
    maxRender = hitLength < mr ? hitLength : mr;
    int burstLen = delay < maxRender ? delay : maxRender;
    burstLen = burstLen < 384 ? burstLen : 384;
    // Swift's delayLine[k] is read at step k, so it is stored as if written
    // at time k - delay (the Waveguide prefill, B1).
    for (int k = 0; k < burstLen; ++k) {
        line[(k - delay) & kMask] = rng.bipolar() * std::exp(-float(k) / float(burstLen) * 3.0f);
    }
}

float KarplusVoice::render(const float *live, bool fractional, float *out, int frames,
                           bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, KS_SLOT_COUNT, frames);
    const float *c = sm.cur;
    const float target = additive ? 0.0f : targetLength(sr, live[KS_NOTE], !fractional);
    const float step = 1.0f / sr;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++time) {
        sm.tick();
        if (time >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[KS_BODY_DECAY], sr);
            harmEnv.set(c[KS_BODY_DECAY] * 0.65f, sr);
            subEnv.set(c[KS_SUB_DECAY], sr);
            if (c[KS_BRIGHTNESS] != lastBright) {
                loopLp.setLowpass(c[KS_BRIGHTNESS] * sr * 0.45f, sr, 0.5f);
                lastBright = c[KS_BRIGHTNESS];
            }
            if (c[KS_LP_CUTOFF] != lastLp) { lp.setLowpass(c[KS_LP_CUTOFF], sr); lastLp = c[KS_LP_CUTOFF]; }
        }

        // Pitch bend curve (ruling 5): the Swift scalar expression, live.
        float noteHz = std::fmax(c[KS_NOTE], 20.0f);
        float bendTime = std::fmax(c[KS_BEND_TIME], 0.0001f);
        float bendBase = noteHz * std::pow(2.0f, c[KS_BEND] / 12.0f);
        float t = float(time) * step;
        float fq = std::exp(t * (-1.0f / bendTime)) * bendBase + noteHz;
        fq = std::fmin(std::fmax(fq, 20.0f), 800.0f);

        // String body (Swift karplusStrong / additiveBass).
        float ks;
        if (additive) {
            float ph = float(addPhase);
            float x = std::sin(ph) + std::sin(2 * ph) * 0.35f + std::sin(3 * ph) * 0.18f
                      + std::sin(4 * ph) * 0.08f;
            addPhase += 2.0 * double(kSwiftPi) * double(noteHz) / double(sr);
            x = x * c[KS_FEEDBACK];
            ks = x + (pink.next(rng.bipolar()) / pinkPeakV) * 0.04f;
        } else if (time < maxRender) {
            float d = target - length;
            length += d > 0.5f ? 0.5f : (d < -0.5f ? -0.5f : d);
            float tr = float(time) - length;
            int i0 = int(std::floor(tr));
            float frac = tr - float(i0);
            float s0 = line[i0 & kMask];
            float s1 = line[(i0 + 1) & kMask];
            float current = s0 + (s1 - s0) * frac;
            float b = c[KS_BRIGHTNESS];
            float averaged = b * current + (1 - b) * ksPrev;
            ksPrev = averaged;
            float fed = loopLp.process(averaged) * c[KS_FEEDBACK];
            float ld = c[KS_LOOP_DRIVE];
            if (ld > 0) {
                float bias = 0.25f * ld;
                fed = std::tanh((fed + bias) * (1 + 4 * ld)) - std::tanh(bias);
            }
            line[time & kMask] = fed;
            ks = current;
            if (time == maxRender - 1) { tailStart = current; }
        } else {
            int k = time - maxRender;
            int tailLen = hitLength - maxRender;
            ks = tailStart * std::exp(-float(k) / float(tailLen) * 5.0f);
        }
        ks = ks * bodyEnv.next();

        harmPhase += 2 * kSwiftPi * fq / sr;
        float harm = std::sin(2 * harmPhase) * 0.5f + std::sin(3 * harmPhase) * 0.25f;
        harm = (harm * harmEnv.next()) * c[KS_HARMONICS];
        subPhase += 2 * kSwiftPi * fq * 0.5f / sr;
        float sub = (std::sin(subPhase) * subEnv.next()) * c[KS_SUB_LEVEL];

        float sig = ks + harm;
        sig = sig + sub;
        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[KS_DRIVE], c[KS_ASYM]);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes for the implementer (keep them true when editing):
- Swift `karplusStrong` reads `current`, writes `fed` to the same slot, so a value written at step i is read at step i + delay. The ring buffer writes at `time` and reads at `time - length`; with an integer length the interpolation weight is exactly 0, so the unmodulated read is bit-exact.
- The tail (`time >= maxRender`) is Swift's `lastSample * exp(-Float(i) / Float(tailLen) * 5)`, with `lastSample = output[maxRender - 1]`.
- Expression order follows Swift exactly: `(h * env) * level`, `(ks + harm) + sub`, `((2 * pi) * f) / sr`, `(((2 * pi) * f) * 0.5) / sr`.
- The additive branch uses a `double` phase accumulator (ruling 3), not Swift's `2 * pi * f * (i / sr)`. Expect an error of roughly -70 dB on the additive cases; it must still meet -60 dB.

- [ ] **Step 6: Register and dispatch**

- `EngineTable.cpp`: `#include "KarplusStrong.h"` and add `{GDSP_ENGINE_KARPLUS, kKarplusSlots, KS_SLOT_COUNT, true, KS_NOTE, -1},`.
- `Voices.h`: `#include "KarplusStrong.h"` and add `KarplusVoice ks;` to `VoiceSet`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_KARPLUS: v.ks.trigger(in); break;` in `voiceTrigger`
  - `case GDSP_ENGINE_KARPLUS: return v.ks.render(live, fractional, out, frames, false);` in `voiceRender`
  - `case GDSP_ENGINE_KARPLUS: v.ks.render(live, false, out, frames, true); break;` in `voicePreSaturation`
  - `case GDSP_ENGINE_KARPLUS: KarplusVoice::prepare(cont, disc, seed, sr, aux); return true;` in `voicePrepare`
- `VoicePool.cpp`, `gdsp_debug_voice_length`: return `h->voices[voiceSlot].ks.length` when `h->slots[voiceSlot].engine == GDSP_ENGINE_KARPLUS`, `h->voices[voiceSlot].wg.length` for Waveguide, else 0. Keep the existing range check. (Check the existing Waveguide tests that call this probe still pass; they only use Waveguide voices.)

Run `xcodegen generate`.

- [ ] **Step 7: Measure, set the sweep table, run**

1. Run `swift test --filter "KarplusStrong stream"`. Every fidelity case must pass.
   - If a case misses -60 dB, bisect by stage: return early from both the Swift render and the C++ voice after one stage (pitch curve, string body, harmonics, sub, lp, hp) in a throwaway local edit.
   - Fix the port; do not loosen the bound. For a filter-coefficient cause, apply ruling 10.
   - If a float-precision floor genuinely prevents -60 dB, record the measured value, propose a ruling in the report, and use that engine-specific bound with a comment.
2. Sweep table: measure `StreamedSweep.ratio` shipped and mutant (note `ksNote`) for each of the 13 slots with `cut` 4096 (the burst and bend settle well before). Fill `sweepCases` by B2 ruling 6: if mutant / shipped >= 2, k = sqrt(shipped x mutant) and provable; otherwise k = 2.5 x shipped, not provable. Put the measured numbers in a doc comment above the table (slot, cut, shipped, mutant, m/s, provable, k).
3. Run again: all PASS.

- [ ] **Step 8: Full suite and commit**

The default bass now streams. Run the full suite. A test that needed the bass to be a cached sample is a cache-mechanics test: move it to `CachedTestEngine(tonal: true)` (as B2 Task 3 did) and name it in the report. Do not weaken any assertion.

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream KarplusStrong through the C++ voice pool"
```

---

### Task 3: Modal streams

**Files:**
- Create: `Sources/GroovyDSP/Modal.h`, `Sources/GroovyDSP/Modal.cpp`, `Tests/GroovyBoxTests/ModalStreamTests.swift`
- Modify: `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/ModalEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 `HighpassD`, `highpassDouble`, ruling 2; Task 2's `GDSP_ENGINE_MODAL = 7` enum value (already declared). From B2: `Smoother`, `DecayEnv`, `Biquad`, `CutFade`, `streamRng`, `saturate`, `kSwiftPi`, `VoiceInit`; Swift `VoiceRng.stream`, `whiteNoise(sampleCount:rng:)`, the test helpers.
- Produces: `gdsp::ModalVoice`, `kModalSlots`, `MD_*` slot enum, `ModalEngine.streamKind`, `ModalEngine.render(...seed:)`.

**Noise streams:** stream 0 only: the strike's white noise, one draw per strike sample (`strikeN = min(Int(sr * 0.03), n)` = 1322 at 44.1 kHz).

**aux:** none (the dispatch returns true without calling a prepare).

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/ModalStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Modal stream")
struct ModalStreamTests {
    static let engine = ModalEngine()
    static let kind = Int32(GDSP_ENGINE_MODAL)

    @Test("slot table matches the Swift engine; body_modes is structural")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind, structural: ["body_modes"])
        #expect(String(cString: gdsp_slot_key(Self.kind, 0)) == "body_freq")
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(ModalEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("every mode count matches", arguments: Array(2...8))
    func modeCounts(modes: Int) {
        var p = Self.engine.defaultParams
        p["body_modes"] = Double(modes)
        p["body_decay"] = 0.6
        StreamedFidelity.check(Self.engine, "body_modes=\(modes)", p)
    }

    /// Spec: tonal engines at notes 0, 10 and 20. Note 0 (C1, 32.7 Hz) is
    /// below body_freq's range (ruling 11) and must still match.
    @Test("bass notes match the seeded Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        let hz = Const.bassNotes[name]!
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams, hz: hz)
    }

    @Test("strike off at base: no strike, and an LFO can bring one in (ruling 7)")
    func strikeGate() {
        var p = Self.engine.defaultParams
        p["strike_level"] = 0
        StreamedFidelity.check(Self.engine, "strike_level 0", p)
        let slot = 3   // MD_STRIKE_LEVEL
        #expect(String(cString: gdsp_slot_key(Self.kind, Int32(slot))) == "strike_level")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0)
        let struck = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 1)
        let n = 1322
        let diff = zip(plain[0..<n], struck[0..<n]).map { abs($0 - $1) }.max() ?? 0
        #expect(diff > 0.01, "strike audible under the LFO, max diff \(diff)")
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

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) where gdsp_slot_is_target(Self.kind, Int32(slot)) != 0 {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot)
            let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
            #expect(d.before == 0, "\(key)")
            #expect(d.after > 0, "\(key)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 6).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: [0, 1, 2, 3, 4, 6, 7, 8, 9])
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
        let c = Self.sweepCases[key]!
        let shipped = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
```

Slot 5 (`body_modes`) is left out of the sweep: it is structural.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter "Modal stream"`
Expected: failures (`gdsp_slot_count(7) == 0`).

- [ ] **Step 3: Seed the Swift engine**

In `ModalEngine.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_MODAL) }`.
- Rename `render(sampleCount:sampleRate:params:)` to `render(sampleCount:sampleRate:params:seed: UInt32)` and add the production entry:

```swift
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }
```

- Inside `if strikeLevel > 0.001 {`, replace `var strike = whiteNoise(sampleCount: strikeN)` with

```swift
            var strikeRng = VoiceRng.stream(seed, 0)
            var strike = whiteNoise(sampleCount: strikeN, rng: &strikeRng)
```

- Replace `var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)` and its `processInPlace` line with `highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)` (ruling 4).
- Change nothing else.

Add the registry entry: `Entry(name: "Modal", kind: Int32(GDSP_ENGINE_MODAL), discreteKeys: []),`.

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/Modal.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum MDSlot : int {
    MD_BODY_FREQ = 0, MD_STRIKE_FREQ, MD_STRIKE_DECAY, MD_STRIKE_LEVEL, MD_BODY_DECAY,
    MD_BODY_MODES, MD_BODY_SPREAD, MD_BODY_INHARM, MD_DRIVE, MD_HP_FREQ, MD_SLOT_COUNT
};

/// Must match ModalEngine.paramRanges and ParamCurve.knobCurve(for:).
/// body_freq is the pitch slot (B3 ruling 1); body_modes is structural
/// (ruling 6).
inline constexpr SlotInfo kModalSlots[MD_SLOT_COUNT] = {
    {"body_freq", 40, 2000, 2}, {"strike_freq", 100, 12000, 2}, {"strike_decay", 0.001f, 0.2f, 2},
    {"strike_level", 0, 1, 1}, {"body_decay", 0.03f, 1.0f, 2}, {"body_modes", 2, 8, 1, false},
    {"body_spread", 1, 3, 1}, {"body_inharm", 0, 0.1f, 1}, {"drive", 0.5f, 11, 1},
    {"hp_freq", 20, 800, 2},
};

/// Streamed port of ModalEngine.render (Swift), per sample.
struct ModalVoice {
    static constexpr int kMaxModes = 8;
    int nModes = 4, strikeN = 1322, bodyN = 0, hitLength = 44100, i = 0;
    float sr = 44100, gain = 1;
    /// Rulings F and G: trigger-time decays, and cut fades latched once
    /// the live value leaves them. Unlatched, output is bit-identical.
    float strikeDecay0 = 0, bodyDecay0 = 0;
    CutFade strikeFade, bodyFade;
    double modePhase[kMaxModes] = {};   // exact i * w while w is constant (ruling 8)
    float modeInc[kMaxModes] = {};
    DecayEnv modeEnv[kMaxModes];
    DecayEnv strikeEnv;
    Rng strikeRng;
    Biquad strikeBp;
    HighpassD hp;
    /// Inputs of the last 16-sample coefficient update (cleared at trigger).
    bool coefValid = false;
    float lastFreq = 0, lastSpread = 0, lastInharm = 0, lastDecay = 0, lastStrikeFreq = 0, lastHp = 0;
    Smoother sm;

    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/Modal.cpp`:

```cpp
#include "Modal.h"

namespace gdsp {

void ModalVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    int m = int(in.cont[MD_BODY_MODES]);
    nModes = m < 2 ? 2 : (m > kMaxModes ? kMaxModes : m);
    int sN = int(sr * 0.03f);
    strikeN = sN < hitLength ? sN : hitLength;
    // Structural part of body_decay (ruling 6): Swift's bodyEnvLength.
    float bd = std::fmax(in.cont[MD_BODY_DECAY], 0.0001f);
    int bN = int(sr * bd * 5);
    bodyN = bN < hitLength ? bN : hitLength;
    strikeDecay0 = in.cont[MD_STRIKE_DECAY];
    bodyDecay0 = in.cont[MD_BODY_DECAY];
    strikeFade = CutFade{}; bodyFade = CutFade{};
    for (int k = 0; k < kMaxModes; ++k) { modePhase[k] = 0; modeInc[k] = 0; modeEnv[k] = DecayEnv{}; }
    strikeEnv = DecayEnv{};
    strikeRng = streamRng(in.seed, 0);
    strikeBp.reset(); hp.reset();
    coefValid = false;
}

float ModalVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    if (!strikeFade.on && live[MD_STRIKE_DECAY] != strikeDecay0) { strikeFade.latch(i, strikeN); }
    if (!bodyFade.on && live[MD_BODY_DECAY] != bodyDecay0) { bodyFade.latch(i, bodyN); }
    sm.begin(live, MD_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            // Recompute only what changed: same inputs give the same
            // coefficients, so skipping is bit-exact (MetallicPartials).
            float bf = c[MD_BODY_FREQ], sp = c[MD_BODY_SPREAD], ih = c[MD_BODY_INHARM];
            if (!coefValid || bf != lastFreq || sp != lastSpread || ih != lastInharm) {
                for (int k = 0; k < nModes; ++k) {
                    float mF = float(k + 1);
                    float fq = bf * std::pow(mF, sp) + ih * mF * mF * bf;
                    float cl = std::fmin(fq, sr * 0.45f);
                    modeInc[k] = 2 * kSwiftPi * cl / sr;
                }
            }
            float bd = std::fmax(c[MD_BODY_DECAY], 0.0001f);
            if (!coefValid || bd != lastDecay) {
                for (int k = 0; k < nModes; ++k) {
                    modeEnv[k].set(bd / (1 + (float(k + 1) - 1) * 0.3f), sr);
                }
            }
            float sf = c[MD_STRIKE_FREQ];
            if (!coefValid || sf != lastStrikeFreq) { strikeBp.setBandpass(sf, sf * 0.8f, sr); }
            strikeEnv.set(std::fmax(c[MD_STRIKE_DECAY], 0.0001f), sr);
            float hz = c[MD_HP_FREQ];
            if (!coefValid || hz != lastHp) { hp.set(hz, sr); }
            coefValid = true;
            lastFreq = bf; lastSpread = sp; lastInharm = ih; lastDecay = bd;
            lastStrikeFreq = sf; lastHp = hz;
        }

        // Strike (ruling 7): the stage always runs; it is added only while
        // the live level is above Swift's 0.001 gate.
        float sig = 0;
        if (i < strikeN) {
            float s = strikeBp.process(strikeRng.bipolar());
            float lvl = c[MD_STRIKE_LEVEL];
            s = (s * strikeEnv.next()) * lvl;
            if (lvl > 0.001f) { sig = strikeFade.apply(s, i, strikeN); }
        }
        // Modes, summed in mode order onto the strike, as Swift does.
        if (i < bodyN) {
            for (int k = 0; k < nModes; ++k) {
                float s = std::sin(float(modePhase[k]));
                float term = (s * modeEnv[k].next()) * (1.0f / float(k + 1));
                sig = sig + bodyFade.apply(term, i, bodyN);
                modePhase[k] += double(modeInc[k]);
            }
        }
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[MD_DRIVE]);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes (keep them true when editing):
- Swift: `freq = bodyFreq * pow(modeF, bodySpread) + bodyInharm * modeF * modeF * bodyFreq`, clamped with `min(freq, sr * 0.45)`; `twoPiFreqOverSr = 2 * Float.pi * clampedFreq / sr`; mode term `(sin * env) * (1 / modeF)`; `sig += term` mode by mode after the strike.
- `strikeN` is `Int(sr * 0.03)` in float arithmetic, 1322 at 44.1 kHz (0.03f is just below 0.03). C++ computes the same expression.
- The strike env and the mode envs advance only inside their windows, so env index i matches Swift's array index i.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "Modal.h"` and add `{GDSP_ENGINE_MODAL, kModalSlots, MD_SLOT_COUNT, true, MD_BODY_FREQ, -1},`.
- `Voices.h`: `#include "Modal.h"` and add `ModalVoice md;` to `VoiceSet`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_MODAL: v.md.trigger(in); break;` in `voiceTrigger`
  - `case GDSP_ENGINE_MODAL: return v.md.render(live, out, frames, false);` in `voiceRender`
  - `case GDSP_ENGINE_MODAL: v.md.render(live, out, frames, true); break;` in `voicePreSaturation`
  - `case GDSP_ENGINE_MODAL: return true;   // no whole-buffer constants` in `voicePrepare`

Run `xcodegen generate`.

- [ ] **Step 6: Measure, set the sweep table, run**

1. Run `swift test --filter "Modal stream"`. Every fidelity case must pass, by the same bisect-and-fix procedure as Task 2 Step 7 (stages: strike, modes, hp). Expect the unmodulated mode sines to be bit-exact (ruling 8); a large error in the body points at the accumulator, not at float noise.
2. Sweep table: measure the 9 target slots with `cut` 2048 (after the 30 ms strike). If a slot shows nothing (for example `strike_*` after the strike window), give it its own params and cut in the table, as B2's LayeredTransient table did, and say so in the doc comment. Fill `sweepCases` by B2 ruling 6, measured numbers in the doc comment.
3. Run again: all PASS.

- [ ] **Step 7: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream Modal through the C++ voice pool"
```

---

### Task 4: Integration, allocation, CPU, docs

**Files:**
- Modify: `Tests/GroovyBoxTests/StreamedKitTests.swift`, `Tests/GroovyBoxTests/PipelineTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`

**Interfaces:**
- Consumes: everything above. The registry-parameterised `PipelineTests` and `StreamedExportTests` cases pick up both engines automatically; they must pass.
- Produces: the mixed tonal allocation test, the default-kit test, benchmark numbers, docs.

- [ ] **Step 1: Write the integration tests**

Add to `StreamedKitTests` (inside the suite struct):

```swift
    @Test("tonal and percussion engines mixed on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixedTonal() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        let engines: [any SynthEngine] = [PitchSweepDrum(), DualOscNoise(), MetallicPartials(),
                                          KarplusStrongEngine(), ModalEngine(), WaveguideEngine()]
        for (t, e) in engines.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0.3,
                                          trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = engines.map(\.streamKind)
        var ev = [GDSPEvent](repeating: GDSPEvent(), count: 16)
        gdsp_alloc_counter_begin()
        for b in 0..<2_000 {
            var n = 0
            for t in 0..<6 where (b + t) % 3 == 0 {
                // Tonal tracks cycle notes 0 / 10 / 20: both KarplusStrong paths.
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: t >= 3 ? Int32((b / 3 % 3) * 10) : -1, velocity: 1, gain: 1, pan: 0,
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

    @Test("every default kit engine streams")
    func defaultKitStreams() {
        for (track, e) in SynthEngines.defaultEngines {
            #expect(e.streamKind != Int32(GDSP_ENGINE_NONE), "\(track): \(e.name)")
        }
    }
```

The existing `noAllocationMixed` passes `nil` as offset tags (no modulation reaches the voices); the new test passes the per-track engine tags so the modulated paths (fractional KS length, cut fades) run.

Add to `PipelineTests` (inside the suite struct, next to the other streamed tests):

```swift
    @Test("Default bass streams per-step notes on both KarplusStrong paths")
    func defaultBassStreamsNotes() throws {
        var pattern = SequencerPattern()
        let b = try #require(pattern.trackIndex(for: "bass"))
        #expect(pattern.tracks[b].engine.name == "KarplusStrong")
        pattern.tracks[b].gain = 1.0
        for (step, note) in [(0, "C1"), (8, "A3")] {      // additive, then KS loop
            pattern.tracks[b].steps[step] = true
            pattern.tracks[b].velocities[step] = 1.0
            pattern.tracks[b].notes[step] = note
        }
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()
        #expect(streaming.lastSetups[b].engine == Int32(GDSP_ENGINE_KARPLUS))
        #expect(cache.tonalHitSample(for: "bass", note: "C1") == nil)

        // 120 BPM: a step is 5512.5 samples; step 8 starts at 44100.
        let out = Self.renderMaster(pattern: pattern, cache: cache, streaming: streaming, blocks: 64)
        let first = Array(out[0..<20_000]), second = Array(out[44_100..<64_100])
        #expect(Self.energy(first) > 0.01, "C1 (additive) audible")
        #expect(Self.energy(second) > 0.01, "A3 (KS loop) audible")
    }
```

If `energy` or `renderMaster` is `private` and the new test sits in the same struct, it can call them as they are. If the default `SequencerPattern()` has other tracks with steps on, clear them first (`for t in pattern.tracks.indices where t != b { pattern.tracks[t].steps = pattern.tracks[t].steps.map { _ in false } }`) so the windows measure the bass only.

- [ ] **Step 2: Run them**

Run: `swift test --filter "Streamed kit"`, `swift test --filter Pipeline`, `swift test --filter StreamedExport`.
Expected: PASS, including the registry-parameterised cases for "KarplusStrong" and "Modal". A failure here is an integration bug in Tasks 1-3: fix it at its source and name the task in the report.

- [ ] **Step 3: CPU benchmark**

In `StreamingBenchmarkTests.wholeCallbackCPU`, add `"KarplusStrong"`, `"Modal"` and `"Modal heavy"` to the arguments. Model "Modal heavy" on "MetallicPartials heavy": engine Modal with `body_modes` 8, `body_decay` 1.0, `strike_decay` 0.2, at 200 BPM, so every hit rings its full 1 s and the pool stays full. The two synth LFOs bind the first two target keys (for both engines that is the pitch slot plus one more, which exercises the modulated pitch path). Run:

```bash
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
```

Record mean, p99, max (wall) and max (thread CPU) as a percentage of the 11.61 ms budget, and the minimum live voices, for every case. Gate: max (thread CPU) < 25% for every case. If a case misses, profile the voice and optimise it (for example: Modal recomputes `std::pow` per mode only when its inputs change; KarplusStrong could cache `std::pow(2, bend / 12)` and `std::tanh(bias)` when their inputs repeat), and record before and after. Optimisations must keep fidelity unchanged.

- [ ] **Step 4: Release build and size check**

Run: `xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Release build 2>&1 | tail -2`, then `nm` on the built binary filtered for `alloc_counter`.
Expected: BUILD SUCCEEDED and no counter symbols. Record `sizeof(GDSPHandle)` and `sizeof(VoiceSet)` (print them from a throwaway local test, or read them from a `static_assert` failure message; do not commit the probe).

- [ ] **Step 5: Docs**

- `docs/engines/SYNTH_ENGINES.md`: for KarplusStrong and Modal, add "Streamed (C++, B3): every continuous param is an LFO target", the pitch slot, KarplusStrong's trigger-time algorithm choice (ruling 3), and Modal's structural `body_modes`.
- `TODO.md`: tick the B3 line. Add ruling 11 (Modal bass notes below 40 Hz jump under a `body_freq` LFO, `Sources/GroovyDSP/VoicePool.cpp` `renderVoice` pitch slot) and any follow-ups found, with file references.
- `docs/testing.md`: add `KarplusStreamTests`, `ModalStreamTests` and the new `StreamedKitTests` / `PipelineTests` cases.
- `CLAUDE.md` GroovyDSP section: the engine list becomes "Waveguide, PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient, KarplusStrong and Modal"; mention that `HighpassD` lives in `DSPCore.h` with the other shared primitives.
- Spec: set `Status:` to "B2 implemented; B3 implemented (branch `feat/realtime-voices-b3`)". Append a "B3 results" section: the planning rulings 1-11 above, implementation rulings (lettered from K on), the fidelity table (worst RMS error per engine and its case), the sweep tables, the benchmark table, the handle size, and known gaps.

- [ ] **Step 6: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Tests docs TODO.md CLAUDE.md Sources
git commit -m "docs: B3 results, tonal kit tests and benchmark"
```

## Manual checks for the user (after merge-ready)

`swift run`, default kit:
1. A/B the bass against the previous build on low notes (C1-D2, additive) and higher notes (E2-B3, KS loop): same character and level.
2. Bind an LFO to the bass `note_hz`, `ks_brightness` and `lp_cutoff`: smooth sweeps, no clicks. A slow `note_hz` LFO across E2 / D2 must not change the sound's type mid-note.
3. Put Modal on the bass and on another track; bind `body_freq`, `body_decay` and `strike_freq`: smooth sweeps. `body_modes` shows no green ring in assign mode.
4. Modal with `strike_level` 0 and a unipolar LFO on it: the strike fades in and out.
5. Export a WAV with stems: the bass stem is present and matches playback.
