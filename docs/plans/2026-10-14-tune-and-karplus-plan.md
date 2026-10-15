# Tune knob and KarplusStrong pitch section Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:**
- Replace the dead Hz pitch knob of every tonal engine with a semitone Tune knob around the step's note.
- Make every KarplusStrong knob audible on every note: Bend on the whole sound, Ring, Sub Octave, and Brightness and Loop Drive on the additive bass voice.

**Architecture:**
- **Tune slot.** In the C++ core, each tonal engine's pitch slot becomes a Tune slot holding semitones. Before any voice sees the live params, the voice pool and the offline calibration and render paths convert it to Hz (`note * 2^(tune/12)`) at that same slot index. The voices' pitch code is therefore unchanged.
- **Swift references** compute the same expression.
- **KarplusStrong** gets a reworked voice and Swift reference: the string loop follows the bent pitch through its existing fractional read, and the loop gain comes from Ring.
- **Old presets and bindings** convert on load through one pure function.

**Tech Stack:** C++20 (GroovyDSP, `[[clang::nonblocking]]`), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-10-14-tune-and-karplus-design.md` (approved 2026-10-14). Background: `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` (B3 and B4 results and rulings).

## Global Constraints

- Branch `feat/tune-and-karplus`, cut from `main` (spec commit fcfdf06). Never push. Never touch the upstream remote.
- **C++ build flags:** `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off`.
- **Audio-thread functions:** every one is `GDSP_NONBLOCKING`, repeated on out-of-line definitions. No allocation, locks, virtual calls or function pointers on the audio thread.
- **Normalise before saturation:** calibrated per-note gain is applied where Swift calls `normalize`.
- **Fidelity bound per streamed engine:** RMS error <= -60 dB and peak within 0.1 dB against the Swift reference. A looser bound only by a recorded ruling with the measured value.
- **FM bit-exactness:** the FM2Op and FM4Op full-feedback tests stay as they are (B4 ruling 2) at constant Tune.
- **CPU gate:** whole callback max thread CPU < 25% of the 512-frame budget (11.61 ms), release, as in the existing `StreamingBenchmark`.
- **Tune** (spec decisions 1 and 2):
  - range -12...12 semitones, default 0, linear knob curve;
  - label TUNE, help text "Tune in semitones around the step's note";
  - pitch `noteHz * 2^(tune / 12)`.
- **Expression order:** C++ `noteHz * std::pow(2.0f, tune / 12.0f)`, Swift `noteHz * pow(Float(2), tune / 12)`, both in `Float`.
- **New keys:**

  | Engine | Old key | New key |
  |---|---|---|
  | Waveguide | `wg_pitch` | `wg_tune` |
  | Modal | `body_freq` | `body_tune` |
  | FM2Op and FM4Op | `fm_pitch` | `fm_tune` |
  | PhaseDist | `pd_pitch` | `pd_tune` |
  | Vosim | `vo_pitch` | `vo_tune` |
  | Pulsar | `pu_pitch` | `pu_tune` |
  | Scanned | `sc_pitch` | `sc_tune` |
  | KarplusStrong | `note_hz` | `ks_tune` (ruling R1) |
  | KarplusStrong | `pitch_bend` | `ks_bend`: 0...24 semitones, default 13 |
  | KarplusStrong | `ks_feedback` | `ks_ring`: 0.05...8 s, default 4.0 |
  | KarplusStrong | (new) | `sub_octave`: discrete 0...1, labels "-1 OCT" and "NOTE", default 0 |

- **Fallback note:** with no note, the fallback note is C2, 65.41 Hz. This matches `StreamedEngines.fallbackNoteIndex` 7.
- **Naming:** "Polytope" in UI text, "GroovyBox" in code. Never change the bundle id, session folder or `.groovy` extension.
- **Commits:** prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:`, with a first line under 70 characters, ending with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`
- **Test commands:**
  - `swift build`;
  - `swift test --filter <TypeName>`;
  - the full `swift test` before each commit: look for `Test run with N tests in M suites passed`;
  - the Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build`;
  - the release benchmark in Task 5: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`.

## Rulings made while planning

- **R1. KarplusStrong's `note_hz` knob becomes `ks_tune`.**
  - The spec says KarplusStrong has no pitch knob, but its `note_hz` param is shown in the Sound editor (labelled HZ) and is overridden by the note, exactly like the other pitch knobs.
  - Spec decision 1 covers "all tonal engines that have one", so KarplusStrong gets Tune too, nine engines in all.
  - `note_hz` stays the injected per-note key that `SampleCache` and the fidelity harness set. It is no longer a knob or a slot.
- **R2. Voices keep reading Hz at the Tune slot index.** The pool converts `live[tuneSlot]` from semitones to Hz before the voice renders, and `in.noteHz` is the tuned pitch at trigger. The offline paths (`gdsp_calibrate*`, `gdsp_render_hit`) convert the same way. No voice reads semitones.
  - Exception: `prepare` and `trigger`, wherever they read the pitch slot from `cont` or `trig`, must switch to `in.noteHz`, because `cont[tuneSlot]` now holds semitones. Task 2 greps for every such read.
- **R3. The no-note path uses the fallback note C2.**
  - A trigger with `noteIndex < 0` uses note index 7 (C2) for both its pitch and its calibrated gain. This also removes the "latent gain mismatch" TODO, where `noteIndex < 0` took the C1 gain.
  - `gdsp_calibrate*` and `gdsp_render_hit` with `noteHz <= 0` (or NaN) use 65.41 Hz.
  - Swift references read `params["note_hz"] ?? 65.41`.
- **R4. TimbreDrift skips the Tune keys.** Stem B's drift must not detune. The old pitch knobs drifted, but that drift was never heard.
- **R5. The randomiser rolls Tune within -7...+7** (the spec's planning default). Mutate keeps its span, clamped to that range.
- **R6. The KarplusStrong string is always fractional.** With Bend now acting on the string, the loop reads at the slewed fractional length `sr / pitch(t)` on every hit, Bend 0 included; the integer-length path goes. The Swift reference ports the C++ read loop exactly.
- **R7. The Ring loop gain is computed per sample** from the current pitch on both sides: `g = std::pow(10.0f, -3.0f / (ring * pitch))`.
- **R8. Brightness on the additive voice is not renormalised.** Per-note calibration normalises the hit, so the spec's "renormalised" step is redundant; partial k is simply multiplied by `brightness^(k-1)`.
- **R10. The Tune knob reads signed semitones** (user request 2026-10-14). The Sound editor shows every `*_tune` knob's value as a signed number with one decimal and the unit "st": "+7.0 st", "0.0 st", "-12.0 st", "+0.5 st". VoiceOver reads the same text. The label stays TUNE.
- **R9. Loading fills new keys.** `sanitisedParams` drops unknown keys but does not add missing ones. Without this, an old preset would have no Tune key, and the Sound editor would not show the knob. `ParamMigration.migrate` therefore adds the new keys at their defaults.

## Review Focus

1. **An old preset opens with a Tune knob on every tonal track,** at 0 and sounding as before. Not missing, not +12, not clamped. Tests in Task 1.
2. **An LFO binding saved against an old pitch knob still works** on the Tune knob after load. Tests in Task 1, wiring checked in Task 2.
3. **C1 under a Tune LFO plays C1 times the LFO ratio,** not 40 Hz or more, on Modal and FM. Test in Task 2.
4. **A stopped or percussion-track trigger with no note plays C2** with C2's calibrated gain, not a stale knob Hz. Test in Task 2.
5. **KarplusStrong at Bend 24 on the lowest and highest notes stays stable:** finite, no runaway at Ring 8 s with Loop Drive 1. Test in Task 4.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/Models/ParamMigration.swift` (create) | Pure conversion of old synth params and binding param keys. |
| `Sources/GroovyBox/Sequencer/PatternView.swift`, `Sequencer/SequencerEngine.swift`, `DSP/LFO.swift` (modify) | Call the migration on preset, session and sound load; rename binding params on decode. |
| `Sources/GroovyDSP/EngineTable.h/.cpp`, `VoicePool.cpp`, `Engines.cpp`, `include/GroovyDSP.h` (modify) | `tuneSlot`, semitone-to-Hz conversion, fallback note. |
| `Sources/GroovyDSP/Waveguide.h`, `Modal.h`, `FM.h`, `PhaseDist.h`, `KarplusStrong.h` (modify) | Slot tables: Tune key and range. |
| `Sources/GroovyBox/SynthEngines/*Engine.swift` (modify, nine engines) | Tune param and reference pitch; KarplusStrong rework. |
| `Sources/GroovyDSP/KarplusStrong.cpp` (modify) | Bend on the string, Ring, Sub Octave, additive Brightness and Loop Drive. |
| `Sources/GroovyBox/Models/SoundRandomiser.swift`, `DSP/TimbreDrift.swift` (modify) | R4 and R5. |
| `Tests/GroovyBoxTests/Support/PitchMeasure.swift` (create) | Autocorrelation pitch estimate for tests. |
| `Tests/GroovyBoxTests/ParamMigrationTests.swift`, `TuneTests.swift`, `KarplusRedesignTests.swift` (create); existing `*StreamTests.swift` (modify) | Tests. |
| Docs (Task 5) | `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, the B2-B5 spec, this spec's Results. |

---

### Task 1: Converting old presets and bindings

**Files:**
- Create: `Sources/GroovyBox/Models/ParamMigration.swift`, `Tests/GroovyBoxTests/ParamMigrationTests.swift`
- Modify:
  - `Sources/GroovyBox/Sequencer/PatternView.swift`: the "Restore engine" block, around lines 545-555;
  - `Sources/GroovyBox/Sequencer/SequencerEngine.swift`: `applySound`, around line 613;
  - `Sources/GroovyBox/DSP/LFO.swift`: `LFOTarget.init(from:)`, around line 112.

**Interfaces:**
- Produces:
  - `enum ParamMigration`, containing:
    - `static func migrate(engineName: String, params: [String: Double]) -> [String: Double]`
    - `static func bindingKey(_ key: String) -> String`
    - `static let renamedPitchKeys: [String: String]`
    - `static func bendSemitones(fromOld b: Double) -> Double`
    - `static func ringSeconds(fromFeedback g: Double) -> Double`
  - Later tasks rely on the new key names in the Global Constraints table.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/ParamMigrationTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Param migration (Tune and KarplusStrong)")
struct ParamMigrationTests {

    @Test("old pitch knobs are dropped and Tune is added at 0, per engine")
    func pitchToTune() {
        let cases: [(String, String, String)] = [
            ("Waveguide", "wg_pitch", "wg_tune"), ("Modal", "body_freq", "body_tune"),
            ("FM2Op", "fm_pitch", "fm_tune"), ("FM4Op", "fm_pitch", "fm_tune"),
            ("PhaseDist", "pd_pitch", "pd_tune"), ("Vosim", "vo_pitch", "vo_tune"),
            ("Pulsar", "pu_pitch", "pu_tune"), ("Scanned", "sc_pitch", "sc_tune"),
            ("KarplusStrong", "note_hz", "ks_tune"),
        ]
        for (engine, old, new) in cases {
            let out = ParamMigration.migrate(engineName: engine, params: [old: 220, "other": 0.5])
            #expect(out[old] == nil, "\(engine)")
            #expect(out[new] == 0, "\(engine)")
            #expect(out["other"] == 0.5, "\(engine)")
        }
    }

    @Test("an existing Tune value is kept")
    func keepsTune() {
        let out = ParamMigration.migrate(engineName: "Modal", params: ["body_tune": -5, "body_freq": 300])
        #expect(out["body_tune"] == -5)
        #expect(out["body_freq"] == nil)
    }

    @Test("Bend: old 1...4 scale converts to the swoop's starting interval in semitones")
    func bend() {
        // Old start = note + note * 2^(b/12) = note * (1 + 2^(b/12)).
        #expect(abs(ParamMigration.bendSemitones(fromOld: 1.8) - 12 * log2(1 + pow(2, 1.8 / 12))) < 1e-12)
        #expect(abs(ParamMigration.bendSemitones(fromOld: 1.8) - 12.92) < 0.01)
        #expect(ParamMigration.bendSemitones(fromOld: 1) > 12.5 && ParamMigration.bendSemitones(fromOld: 4) < 14.1)
        let out = ParamMigration.migrate(engineName: "KarplusStrong", params: ["pitch_bend": 1.8])
        #expect(out["pitch_bend"] == nil)
        #expect(abs(out["ks_bend"]! - 12.92) < 0.01)
    }

    @Test("Ring: old feedback converts at A2; >= 1 gives the maximum; clamped")
    func ring() {
        // T60 = -3 / (110 * log10(g)).
        #expect(abs(ParamMigration.ringSeconds(fromFeedback: 0.985) - (-3 / (110 * log10(0.985)))) < 1e-9)
        #expect(abs(ParamMigration.ringSeconds(fromFeedback: 0.985) - 4.15) < 0.02)
        #expect(ParamMigration.ringSeconds(fromFeedback: 1.0) == 8)
        #expect(ParamMigration.ringSeconds(fromFeedback: 1.01) == 8)
        #expect(abs(ParamMigration.ringSeconds(fromFeedback: 0.5) - 0.0906) < 0.001)
        #expect(ParamMigration.ringSeconds(fromFeedback: 0.01) == 0.05)   // clamped at the minimum
        #expect(ParamMigration.ringSeconds(fromFeedback: .nan) == 4.0)
        let out = ParamMigration.migrate(engineName: "KarplusStrong", params: ["ks_feedback": 0.985])
        #expect(out["ks_feedback"] == nil)
        #expect(abs(out["ks_ring"]! - 4.15) < 0.02)
    }

    @Test("KarplusStrong gets sub_octave 0 and defaults for missing new keys")
    func ksDefaults() {
        let out = ParamMigration.migrate(engineName: "KarplusStrong", params: [:])
        #expect(out["sub_octave"] == 0)
        #expect(out["ks_tune"] == 0)
        #expect(out["ks_bend"] == 13)
        #expect(out["ks_ring"] == 4.0)
    }

    @Test("idempotent, and other engines are untouched")
    func idempotent() {
        let old: [String: Double] = ["note_hz": 65.41, "pitch_bend": 2.5, "ks_feedback": 0.99, "drive": 1.9]
        let once = ParamMigration.migrate(engineName: "KarplusStrong", params: old)
        #expect(ParamMigration.migrate(engineName: "KarplusStrong", params: once) == once)
        let kick: [String: Double] = ["ps_decay": 0.4]
        #expect(ParamMigration.migrate(engineName: "PitchSweepDrum", params: kick) == kick)
    }

    @Test("binding param keys are renamed; others pass through")
    func bindingKeys() {
        #expect(ParamMigration.bindingKey("fm_pitch") == "fm_tune")
        #expect(ParamMigration.bindingKey("body_freq") == "body_tune")
        #expect(ParamMigration.bindingKey("note_hz") == "ks_tune")
        #expect(ParamMigration.bindingKey("pitch_bend") == "ks_bend")
        #expect(ParamMigration.bindingKey("ks_feedback") == "ks_ring")
        #expect(ParamMigration.bindingKey("fm_drive") == "fm_drive")
    }

    @Test("a decoded LFO target with an old param key comes back renamed")
    func decodeBinding() throws {
        let json = #"{"trackIndex":2,"kind":"synth","param":"fm_pitch"}"#
        let t = try JSONDecoder().decode(LFOTarget.self, from: Data(json.utf8))
        #expect(t.param == "fm_tune")
    }
}
```

Check the raw value of `ModTarget.synth` in `Sources/GroovyBox/DSP/` (`grep -n "case synth" -r Sources/GroovyBox`) and use it in the JSON of `decodeBinding`.

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | grep error | head -3`
Expected: `cannot find 'ParamMigration' in scope`.

- [ ] **Step 3: Implement**

Create `Sources/GroovyBox/Models/ParamMigration.swift`:

```swift
import Foundation

/// Converts synth params and LFO binding param keys saved before the Tune
/// knob and the KarplusStrong pitch-section rework (spec
/// docs/plans/2026-10-14-tune-and-karplus-design.md, Part 3). Pure and
/// idempotent; files are not rewritten on load.
enum ParamMigration {
    /// Old pitch knob -> Tune key. The old Hz value was never heard (the
    /// step's note always overrode it), so it is dropped, not converted.
    static let renamedPitchKeys: [String: String] = [
        "wg_pitch": "wg_tune", "body_freq": "body_tune", "fm_pitch": "fm_tune",
        "pd_pitch": "pd_tune", "vo_pitch": "vo_tune", "pu_pitch": "pu_tune",
        "sc_pitch": "sc_tune", "note_hz": "ks_tune",
    ]

    /// Tune key per engine name.
    private static let tuneKey: [String: String] = [
        "Waveguide": "wg_tune", "Modal": "body_tune", "FM2Op": "fm_tune", "FM4Op": "fm_tune",
        "PhaseDist": "pd_tune", "Vosim": "vo_tune", "Pulsar": "pu_tune", "Scanned": "sc_tune",
        "KarplusStrong": "ks_tune",
    ]

    /// The old swoop started at note * (1 + 2^(b/12)); its interval in
    /// semitones, clamped to the new 0...24 range.
    static func bendSemitones(fromOld b: Double) -> Double {
        guard b.isFinite else { return 13 }
        return min(24, max(0, 12 * log2(1 + pow(2, b / 12))))
    }

    /// Old loop feedback as a 60 dB ring time at A2 (110 Hz), clamped to
    /// 0.05...8 s; feedback >= 1 never decayed, so it maps to the maximum.
    static func ringSeconds(fromFeedback g: Double) -> Double {
        guard g.isFinite, g > 0 else { return 4.0 }
        if g >= 1 { return 8 }
        return min(8, max(0.05, -3 / (110 * log10(g))))
    }

    static func migrate(engineName: String, params: [String: Double]) -> [String: Double] {
        guard let tune = tuneKey[engineName] else { return params }
        var out = params
        for (old, new) in renamedPitchKeys where new == tune { out.removeValue(forKey: old) }
        if out[tune] == nil { out[tune] = 0 }
        if engineName == "KarplusStrong" {
            if let b = out.removeValue(forKey: "pitch_bend"), out["ks_bend"] == nil {
                out["ks_bend"] = bendSemitones(fromOld: b)
            }
            if let g = out.removeValue(forKey: "ks_feedback"), out["ks_ring"] == nil {
                out["ks_ring"] = ringSeconds(fromFeedback: g)
            }
            if out["ks_bend"] == nil { out["ks_bend"] = 13 }
            if out["ks_ring"] == nil { out["ks_ring"] = 4.0 }
            if out["sub_octave"] == nil { out["sub_octave"] = 0 }
        }
        return out
    }

    /// LFO binding param key after the rename (unchanged if not renamed).
    static func bindingKey(_ key: String) -> String {
        if let k = renamedPitchKeys[key] { return k }
        switch key {
        case "pitch_bend": return "ks_bend"
        case "ks_feedback": return "ks_ring"
        default: return key
        }
    }
}
```

Note that `note_hz` maps to `ks_tune` only when the engine is KarplusStrong. The loop above removes an old key only when its new key is this engine's Tune key, so for the other engines `note_hz` passes through untouched. For KarplusStrong, `note_hz` is removed; the cache re-injects it per note at render time.

**Wire it in:**
- **`PatternView` "Restore engine":** apply `ParamMigration.migrate(engineName: engine.name, params: trackPreset.synthParams)` before `sanitisedParams`. The empty-params branch keeps `engine.defaultParams`. This covers both `.groovy` presets and the last session, because `SessionPersistence` restores through the same path. Confirm that with `grep -n "func apply\|restore" Sources/GroovyBox/Models/SessionPersistence.swift`; if the session uses a separate path, wire it there too.
- **`SequencerEngine.applySound`:** migrate `sound.synthParams` with `sound.engineName` before the `known` filter.
- **`LFOTarget.init(from:)`:** `param = try c.decodeIfPresent(String.self, forKey: .param).map(ParamMigration.bindingKey)`.

- [ ] **Step 4: Run, full suite, commit**

Run `swift test --filter ParamMigrationTests`, and expect it to pass. Run the full `swift test`; the engines have not changed yet, so nothing else should change. Run `xcodegen generate`, then commit:

```bash
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: convert old pitch, bend and feedback params on load"
```

---

### Task 2: Tune in the C++ core and the five streamed tonal engines

**Files:**
- Modify (C++):
  - `Sources/GroovyDSP/EngineTable.h` (`pitchSlot` becomes `tuneSlot`) and `EngineTable.cpp`;
  - `Sources/GroovyDSP/VoicePool.cpp` (`handleTrigger` and `renderVoice` around lines 65-148);
  - `Sources/GroovyDSP/Engines.cpp` (`baseLive`, `gdsp_calibrate_seeded`, `gdsp_render_hit`);
  - `Sources/GroovyDSP/include/GroovyDSP.h` (comments at lines 60 and 67);
  - slot tables in `Waveguide.h`, `Modal.h`, `FM.h` (both engines), `PhaseDist.h`, `KarplusStrong.h` (`KS_NOTE` becomes `KS_TUNE` only; the rest of KarplusStrong is Task 4).
- Modify (Swift references): `WaveguideEngine.swift`, `ModalEngine.swift`, `FM2OpEngine.swift`, `FM4OpEngine.swift`, `PhaseDistEngine.swift`, plus KarplusStrong's `note_hz` knob, which becomes `ks_tune` with its pitch line.
- Create: `Tests/GroovyBoxTests/Support/PitchMeasure.swift`, `Tests/GroovyBoxTests/TuneTests.swift`
- Modify (tests): the existing `*StreamTests.swift` for these engines, wherever they reference the old pitch key, the pitch slot, or the C1/D1 known gaps.

**Interfaces:**
- Consumes: Task 1's key names. `ParamMigration` is not called here.
- Produces:
  - `EngineInfo.tuneSlot` (int, -1 for percussion);
  - slot enum names `WG_TUNE`, `MD_TUNE`, `F2_TUNE`, `F4_TUNE`, `PD_TUNE`, `KS_TUNE`, at the indices of the old pitch slots;
  - `constexpr float gdsp::kFallbackNoteHz = 65.41f` and `constexpr int gdsp::kFallbackNoteIndex = 7` in `EngineTable.h`;
  - `PitchMeasure.fundamental(_:sampleRate:from:count:minHz:maxHz:) -> Double`.

- [ ] **Step 1: The pitch helper and the failing tests**

Create `Tests/GroovyBoxTests/Support/PitchMeasure.swift`:

```swift
import Foundation

/// Fundamental estimate by normalised autocorrelation with parabolic
/// peak interpolation. Test-only; good to well under 1% on tonal hits.
enum PitchMeasure {
    static func fundamental(_ x: [Float], sampleRate sr: Int, from start: Int, count n: Int,
                            minHz: Double = 20, maxHz: Double = 2000) -> Double {
        let end = min(x.count, start + n)
        let seg = Array(x[start..<end]).map(Double.init)
        let minLag = max(2, Int(Double(sr) / maxHz))
        let maxLag = min(seg.count / 2, Int(Double(sr) / minHz))
        guard maxLag > minLag + 2 else { return 0 }
        func r(_ lag: Int) -> Double {
            var num = 0.0, e0 = 0.0, e1 = 0.0
            for i in 0..<(seg.count - lag) {
                num += seg[i] * seg[i + lag]; e0 += seg[i] * seg[i]; e1 += seg[i + lag] * seg[i + lag]
            }
            return e0 > 0 && e1 > 0 ? num / sqrt(e0 * e1) : 0
        }
        let vals = (minLag...maxLag).map { r($0) }
        // First peak above 0.9 of the global maximum: avoids octave errors.
        let top = vals.max() ?? 0
        var best = vals.firstIndex { $0 >= 0.9 * top } ?? 0
        while best + 1 < vals.count && vals[best + 1] > vals[best] { best += 1 }
        var lag = Double(best + minLag)
        if best > 0 && best + 1 < vals.count {
            let a = vals[best - 1], b = vals[best], c = vals[best + 1]
            let d = a - 2 * b + c
            if d != 0 { lag += 0.5 * (a - c) / d }
        }
        return Double(sr) / lag
    }
}
```

Create `Tests/GroovyBoxTests/TuneTests.swift`:

```swift
import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

@Suite("Tune knob (streamed tonal engines)")
struct TuneTests {
    static let streamed: [(any SynthEngine, String)] = [
        (WaveguideEngine(), "wg_tune"), (ModalEngine(), "body_tune"), (FM2OpEngine(), "fm_tune"),
        (FM4OpEngine(), "fm_tune"), (PhaseDistEngine(), "pd_tune"), (KarplusStrongEngine(), "ks_tune"),
    ]

    @Test("every tonal engine has its Tune knob: -12...12, default 0, no old pitch key")
    func params() {
        for (e, key) in Self.streamed {
            #expect(e.paramRanges[key] == -12...12, "\(e.name)")
            #expect(e.defaultParams[key] == 0, "\(e.name)")
            for old in ParamMigration.renamedPitchKeys.keys {
                #expect(e.paramRanges[old] == nil, "\(e.name) still has \(old)")
            }
        }
    }

    @Test("Tune +12 doubles and -12 halves the measured pitch (Swift reference, A2)")
    func referencePitch() {
        for (e, key) in Self.streamed {
            func hz(_ t: Double) -> Double {
                var p = e.defaultParams; p[key] = t; p["note_hz"] = 110
                let x = e.render(sampleCount: 44100, sampleRate: 44100, params: p, seed: 0x5EED)
                return PitchMeasure.fundamental(x, sampleRate: 44100, from: 4410, count: 8820, minHz: 40, maxHz: 600)
            }
            let h0 = hz(0), hu = hz(12), hd = hz(-12)
            #expect(abs(hu / h0 - 2) < 0.02, "\(e.name) +12: \(h0) -> \(hu)")
            #expect(abs(hd / h0 - 0.5) < 0.01, "\(e.name) -12: \(h0) -> \(hd)")
        }
    }

    @Test("streamed matches the Swift reference at Tune -12, 0 and +12")
    func fidelity() {
        for (e, key) in Self.streamed {
            for t in [-12.0, 0, 12] {
                var p = e.defaultParams; p[key] = t
                for note in [0, 10, 20] {
                    StreamedFidelity.check(e, "\(key)=\(t) note \(note)", p,
                                           hz: StreamedEngines.noteHz(index: note))
                }
            }
        }
    }

    @Test("C1 under a Tune LFO plays C1 times the LFO ratio, not 40 Hz (Review Focus 3)")
    func lowNoteUnderLFO() {
        for (e, key) in [(ModalEngine() as any SynthEngine, "body_tune"), (FM2OpEngine(), "fm_tune")] {
            let slot = StreamedEngines.slotKeys(for: e)!.firstIndex(of: key)!
            // A normalised offset of +0.25 on a linear -12...12 knob is +6 semitones.
            let x = StreamedFidelity.modulatedHit(e, params: e.defaultParams, slot: slot, offset: 0.25)
            let hz = PitchMeasure.fundamental(x, sampleRate: 44100, from: 4410, count: 17640,
                                             minHz: 20, maxHz: 400)
            let expected = 65.41 * pow(2, 6.0 / 12)   // no note: fallback C2 (ruling R3)
            #expect(abs(hz / expected - 1) < 0.02, "\(e.name): \(hz) vs \(expected)")
        }
    }

    @Test("a trigger with no note plays C2 (Review Focus 4)")
    func noNoteIsC2() {
        for (e, _) in Self.streamed {
            let x = StreamedFidelity.streamed(e, e.defaultParams)   // hz 0 = no note
            let ref = StreamedFidelity.reference(e, e.defaultParams, hz: 65.41)
            #expect(StreamedFidelity.relRMSdB(ref, x) <= -60, "\(e.name)")
        }
    }
}
```

Adapt the test to the real helper names before running it:
- Check whether `StreamedEngines` has a note-index-to-Hz helper (`grep -n "noteHz" Sources/GroovyBox/SynthEngines/StreamedEngines.swift`). Use it in `fidelity`, or index `Const.bassNotes` in the order `StreamedEngines.noteIndex` uses.
- `StreamedFidelity.reference(_:_:hz:)` and `streamed(_:_:hz:)` exist in `Tests/GroovyBoxTests/Support/StreamedFidelity.swift`; read them.
- For `lowNoteUnderLFO`, check how `modulatedHit` treats a constant offset: it is normalised knob space, like every LFO offset. Its trigger has `noteIndex: -1`, so the note is the fallback C2.
- The test is named for C1 because that is what users hit; the no-note trigger exercises the same pool path at C2. Add a second case that publishes and triggers note index 0 (C1) directly through `gdsp_render`, with `noteIndex: 0`, and measures 32.70 Hz x 2^(6/12). Copy `modulatedHit` into a local helper that takes the note index.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter TuneTests 2>&1 | tail -5`
Expected: failures, because no `*_tune` keys exist yet.

- [ ] **Step 3: C++ core**

In `EngineTable.h`, rename the field and add the constants:

```cpp
struct EngineInfo {
    int32_t id;
    const SlotInfo *slots;
    int32_t slotCount;
    bool tonal;            // calibrate 21 notes; hit length sr
    int32_t tuneSlot;      // semitone Tune slot (-12...12), converted to Hz before voices see it; -1
    int32_t detuneSlot;    // slot that also latches the fractional length, or -1
};

/// No-note pitch (ruling R3): C2, StreamedEngines.fallbackNoteIndex.
inline constexpr float kFallbackNoteHz = 65.41f;
inline constexpr int kFallbackNoteIndex = 7;

/// Hz the voices see at the Tune slot: the note shifted by `semis`.
inline float tunedHz(float noteHz, float semis) GDSP_NONBLOCKING {
    return noteHz * std::pow(2.0f, semis / 12.0f);
}
```

Include `<cmath>` if needed. In `EngineTable.cpp`, the table rows keep their order; the sixth field now names the Tune slots: `WG_TUNE`, `KS_TUNE`, `MD_TUNE`, `F2_TUNE`, `F4_TUNE`, `PD_TUNE`.

In `VoicePool.cpp` `handleTrigger`, replace the `ni` and `noteHz` lines:

```cpp
    int ni = e.noteIndex < 0 ? gdsp::kFallbackNoteIndex
                             : (e.noteIndex >= GDSP_NOTE_COUNT ? GDSP_NOTE_COUNT - 1 : e.noteIndex);
    ...
    float noteHz = info->tonal ? cur.noteHz[ni] : 0.0f;
```

Check that `cur.noteHz` is filled for every note index on tonal tracks (`grep -n "noteHz\[" Sources/GroovyDSP/*.cpp Sources/GroovyBox/SynthEngines/StreamedEngines.swift`). After the `trig[]` loop, set the voice's trigger pitch:

```cpp
    float trigHz = info->tuneSlot >= 0 ? gdsp::tunedHz(noteHz, trig[info->tuneSlot]) : noteHz;
```

Pass `in.noteHz = trigHz`. Store `v.notePitch = noteHz`, the untuned note.

In `renderVoice`, replace the `if (info->pitchSlot >= 0) { ... }` block:

```cpp
    if (info->tuneSlot >= 0) {
        // live[tuneSlot] holds the modulated Tune in semitones; voices read
        // Hz at that index (ruling R2).
        live[info->tuneSlot] = gdsp::tunedHz(v.notePitch, live[info->tuneSlot]);
        // Latched per voice (B1): once Tune or Detune is modulated, keep the
        // fractional length until the voice ends.
        bool detune = info->detuneSlot >= 0 && row && row[info->detuneSlot] != 0;
        if (row && (row[info->tuneSlot] != 0 || detune)) { v.fractionalLength = true; }
    }
```

The generic loop above it already modulates `live[tuneSlot]` in semitones with the slot's range and curve, so there is no clamp into an old Hz range any more.

In `Engines.cpp`:

```cpp
void baseLive(const gdsp::EngineInfo &info, const float *cont, float noteHz, float *live) {
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { live[s] = cont[s]; }
    if (info.tuneSlot >= 0) { live[info.tuneSlot] = gdsp::tunedHz(noteHz, cont[info.tuneSlot]); }
}
```

In `gdsp_calibrate_seeded` and `gdsp_render_hit`:
- replace `if (!(noteHz > 0) && info->pitchSlot >= 0) { noteHz = cont[info->pitchSlot]; }` with `if (info->tonal && !(noteHz > 0)) { noteHz = gdsp::kFallbackNoteHz; }`;
- set `in.noteHz = info->tuneSlot >= 0 ? gdsp::tunedHz(noteHz, cont[info->tuneSlot]) : noteHz;`;
- still pass the untuned `noteHz` to `baseLive`.

Update the two comments in `include/GroovyDSP.h`: "noteHz <= 0 (or NaN) uses the fallback note C2 (65.41 Hz) on tonal engines".

Search for every other read of the old pitch slot from `cont`, `trig` or `in.cont` in `prepare` and `trigger` code:
```bash
grep -n "_PITCH\]\|MD_BODY_FREQ\]\|KS_NOTE\]" Sources/GroovyDSP/*.cpp Sources/GroovyDSP/*.h
```
Reads of `live[...]` or of the smoothed `c[...]` inside `render` stay; they now receive Hz. Any read of `cont`, `trig` or `in.cont` at that index must use `in.noteHz` instead, which is already tuned (ruling R2). Also check that each voice's smoother starts its pitch at the first block's live Hz, not at `cont[tuneSlot]`. If a voice seeds its smoother from `in.cont`, seed the Tune index from `in.noteHz`.

**Slot tables.** Each old pitch entry becomes Tune, keeping its index:
- Waveguide: `WG_PITCH` becomes `WG_TUNE`, `{"wg_tune", -12, 12, 1}`.
- Modal: `MD_BODY_FREQ` becomes `MD_TUNE`, `{"body_tune", -12, 12, 1}`.
- FM2Op: `F2_PITCH` becomes `F2_TUNE`, `{"fm_tune", -12, 12, 1}`.
- FM4Op: `F4_PITCH` becomes `F4_TUNE`, `{"fm_tune", -12, 12, 1}`.
- PhaseDist: `PD_PITCH` becomes `PD_TUNE`, `{"pd_tune", -12, 12, 1}`.
- KarplusStrong: `KS_NOTE` becomes `KS_TUNE`, `{"ks_tune", -12, 12, 1}`. In `KarplusStrong.cpp`, rename the `KS_NOTE` reads to `KS_TUNE`; they read live Hz.

If a `SlotInfo` has an `atTrigger` flag, keep it false for Tune.

- [ ] **Step 4: Swift references**

In each of `WaveguideEngine.swift`, `ModalEngine.swift`, `FM2OpEngine.swift`, `FM4OpEngine.swift` and `PhaseDistEngine.swift`:
- **`defaultParams`:** remove the old pitch key; add the Tune key at 0.
- **`paramHelp`:** the Tune key gets "Tune in semitones around the step's note".
- **`paramRanges`:** the Tune key gets `-12...12`.
- **`render`:** replace the pitch line `let pitch = Float(params["note_hz"] ?? params["<old>"] ?? <default>)`, keeping any existing `max(...)` clamp on the result, with:

```swift
        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["<tune key>"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
```

For KarplusStrong's Tune in this task, only these change in `KarplusStrongEngine.swift`:
- `note_hz` leaves `defaultParams`, `paramHelp` and `paramRanges`, and `ks_tune` is added there (-12...12, default 0).
- In `render`, `noteHz` becomes `Float(max(params["note_hz"] ?? 65.41, 20))` tuned by `ks_tune`, with the same expression and the same `max(..., 20)` after tuning (`max(noteHz * pow(Float(2), tune / 12), 20)`), mirroring the C++ `std::fmax(c[KS_TUNE], 20.0f)`.

Bend, Ring and the rest of KarplusStrong are Task 4.

Also check `ParamCurve.knobCurve(for:)`: it returns 2.0 for keys containing "pitch" or "freq". None of the new Tune keys contains them, so they are linear, matching the C++ curve 1. Confirm `checkSlotTable` passes for all six engines.

- [ ] **Step 5: Existing tests**

Update the existing stream tests:
- every use of an old pitch key becomes the Tune key;
- any pitch-slot special case in the sweep and smoothing helpers (`StreamedSweep.swift`, `StreamedKitTests.swift`) refers to `tuneSlot` semantics: the slot is a normal semitone knob now;
- the B3 and B4 known-gap tests and comments about C1/D1 jumping to 40 Hz are deleted. `TuneTests.lowNoteUnderLFO` replaces them.

The FM full-feedback bit-exact tests must pass unchanged at Tune 0: the pitch reaching the operator loop is `noteHz * pow(2, 0)`, exactly `noteHz`, on both sides.

- [ ] **Step 6: Run, full suite, Xcode, commit**

Run `swift test --filter TuneTests`, then each engine's stream tests (`WaveguideStreamTests`, `ModalStreamTests`, `FM2StreamTests`, `FM4StreamTests`, `PhaseDistStreamTests`, `KarplusStreamTests`; check the exact type names with `ls Tests/GroovyBoxTests | grep Stream`), then the full `swift test` and the Xcode Debug build.

If a fidelity case misses the bound, report the measured numbers; do not loosen the bound yourself.

```bash
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: Tune knob replaces the pitch knob on streamed tonal engines"
```

---

### Task 3: Tune on the Swift-only engines; randomiser and drift

**Files:**
- Modify:
  - `Sources/GroovyBox/SynthEngines/VosimEngine.swift`, `PulsarEngine.swift`, `ScannedEngine.swift`;
  - `Sources/GroovyBox/Models/SoundRandomiser.swift`;
  - `Sources/GroovyBox/DSP/TimbreDrift.swift`;
  - `Sources/GroovyBox/Views/SoundEditor.swift` (`soundKnob(key:)`, around line 101).
- Test: `Tests/GroovyBoxTests/TuneTests.swift` (add a suite); the randomiser and drift tests (find them with `ls Tests/GroovyBoxTests | grep -i "random\|drift"`).

**Interfaces:**
- Consumes: Task 1's keys; Task 2's `PitchMeasure`.
- Produces:
  - `SoundRandomiser.tuneRollRange: ClosedRange<Double> = -7...7`;
  - `enum TuneFormat { static func label(_ semitones: Double) -> String; static func isTuneKey(_ key: String) -> Bool }` (ruling R10).

- [ ] **Step 1: Failing tests**

Append to `TuneTests.swift`:

```swift
@Suite("Tune knob (Swift-only engines)")
struct SwiftTuneTests {
    static let engines: [(any SynthEngine, String)] = [
        (VosimEngine(), "vo_tune"), (PulsarEngine(), "pu_tune"), (ScannedEngine(), "sc_tune"),
    ]

    @Test("Tune knob present; +12 doubles and -12 halves the measured pitch")
    func pitch() {
        for (e, key) in Self.engines {
            #expect(e.paramRanges[key] == -12...12 && e.defaultParams[key] == 0, "\(e.name)")
            func hz(_ t: Double) -> Double {
                var p = e.defaultParams; p[key] = t; p["note_hz"] = 110
                let x = e.render(sampleCount: 44100, sampleRate: 44100, params: p)
                return PitchMeasure.fundamental(x, sampleRate: 44100, from: 2205, count: 8820, minHz: 40, maxHz: 600)
            }
            let h0 = hz(0)
            #expect(abs(hz(12) / h0 - 2) < 0.02, "\(e.name)")
            #expect(abs(hz(-12) / h0 - 0.5) < 0.01, "\(e.name)")
        }
    }

    @Test("randomise keeps Tune within -7...+7; drift never touches Tune")
    func randomiseAndDrift() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let out = SoundRandomiser.roll(.randomise, params: ["fm_tune": 0], ranges: ["fm_tune": -12...12],
                                           discrete: [:], using: &rng)
            #expect(SoundRandomiser.tuneRollRange.contains(out["fm_tune"]!))
        }
    }

    @Test("Tune knob reads signed semitones (ruling R10)")
    func tuneLabel() {
        #expect(TuneFormat.label(7) == "+7.0 st")
        #expect(TuneFormat.label(0) == "0.0 st")
        #expect(TuneFormat.label(-12) == "-12.0 st")
        #expect(TuneFormat.label(0.5) == "+0.5 st")
        #expect(TuneFormat.label(-0.04) == "0.0 st")   // no "-0.0"
        #expect(TuneFormat.label(3.46) == "+3.5 st")
        #expect(TuneFormat.isTuneKey("fm_tune") && TuneFormat.isTuneKey("ks_tune"))
        #expect(!TuneFormat.isTuneKey("fm_drive"))
    }
}
```

Pulsar, Vosim and Scanned shapes can make autocorrelation pick a harmonic. If `h0` is not near 110 Hz, measure from a later window, or widen `maxHz`. Keep the ratio checks.

For drift, read `TimbreDrift.swift` and add a test in its existing test file asserting that a drifted params dictionary keeps every `*_tune` key equal to the input.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter SwiftTuneTests`. Expected: FAIL.

- [ ] **Step 3: Implement**
- **The three engines:** apply the same params and pitch-line change as Task 2 Step 4. The fallback is `params["note_hz"] ?? 65.41`, with `pitch = noteHz * pow(Float(2), tune / 12)`, keeping each engine's existing clamps after tuning.
- **`SoundRandomiser`:** add `static let tuneRollRange: ClosedRange<Double> = -7...7`. In both the `randomise` and `mutate` paths, for keys with suffix `_tune`, roll in that range linearly. For mutate, clamp the result to it.
- **`TimbreDrift`:** skip keys with suffix `_tune`, next to the existing `note_hz` skip.
- **Tune label** (ruling R10). Add to `Sources/GroovyBox/Views/SoundEditor.swift`, or a small file beside it:

```swift
/// Value text for a Tune knob: signed semitones, one decimal (ruling R10).
enum TuneFormat {
    static func isTuneKey(_ key: String) -> Bool { key.hasSuffix("_tune") }
    static func label(_ semitones: Double) -> String {
        let r = (semitones * 10).rounded() / 10
        if r == 0 { return "0.0 st" }
        return String(format: "%+.1f st", r)
    }
}
```

In `soundKnob(key:)`, for Tune keys pass `displayLabel: TuneFormat.label(value)` (read the bound value as the getter does) and `accessibilityUsesDisplayLabel: true`. Keep KnobView's memberwise argument order; check the property order in `Sources/GroovyBox/Views/KnobView.swift`. Other knobs pass nothing new.

- [ ] **Step 4: Run, full suite, commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Sources Tests
git commit -m "feat: Tune on Vosim, Pulsar and Scanned; randomise and drift rules"
```

---

### Task 4: KarplusStrong rework (Bend, Ring, Sub Octave, additive Brightness and Loop Drive)

**Files:**
- Modify: `Sources/GroovyDSP/KarplusStrong.h`, `Sources/GroovyDSP/KarplusStrong.cpp`, `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift` (registry `discreteKeys`).
- Create: `Tests/GroovyBoxTests/KarplusRedesignTests.swift`
- Modify (tests): `Tests/GroovyBoxTests/KarplusStreamTests.swift`

**Interfaces:**
- Consumes: Task 2's `KS_TUNE` (live Hz at that index) and `kFallbackNoteHz`.
- Produces:
  - KarplusStrong slot order `KS_TUNE, KS_BEND, KS_BEND_TIME, KS_RING, KS_BRIGHTNESS, KS_LOOP_DRIVE, KS_SUB_LEVEL, KS_SUB_DECAY, KS_BODY_DECAY, KS_HARMONICS, KS_DRIVE, KS_ASYM, KS_LP_CUTOFF`;
  - `disc[0] = sub_octave`.

**The algorithm.** One definition, implemented identically in C++ (`KarplusVoice`) and in the Swift reference, in `Float`, with the same expression order. The C++ voice is the template; the Swift reference ports it sample by sample (ruling R6).

- **Pitch:** `note = max(liveHz at KS_TUNE, 20)`, then `t = Float(time) * (1 / sr)`. The pitch at time t is `p(t) = note * pow(2, (bend / 12) * exp(-t / max(bendTime, 0.0001)))`, clamped to `[20, 4000]` (the old `[20, 800]` clamp would cut a 24-semitone drop from a high note).
- **Voice choice at trigger** (B3 ruling 3, unchanged): additive when the trigger's `note < 80`, string loop otherwise.
- **String loop** (ruling R6):
  - The target length each sample is `targetLength(sr, p(t), false)`; the fractional, slewed read is unchanged.
  - The burst prefill uses `length = targetLength(sr, p(0), false)`.
  - The loop gain is `g = pow(10, -3 / (ring * p(t)))`, replacing `c[KS_FEEDBACK]`: `fed = loopLp(averaged) * g`, then the existing in-loop drive.
- **Additive voice:**
  - The phase advances by `2 * pi * p(t) / sr` in `Double`, as the existing `addPhase`.
  - Partial k = 1...4 with base levels (1, 0.35, 0.18, 0.08) is `sin(k * ph) * base_k * pow(brightness, k - 1) * exp(-(t * 6.91) / (ring / sqrt(k)))` (rulings R7 and R8, spec Part 2).
  - The sum is driven when `loopDrive > 0`: `x = tanh((x + 0.25 * ld) * (1 + 4 * ld)) - tanh(0.25 * ld)`.
  - Then the existing pink noise is added, as today, and the body envelope applies as today.
- **Harmonics and sub:** they use `p(t)` in place of today's `fq`. The sub phase advances by `2 * pi * p(t) * (subOctave == 0 ? 0.5 : 1) / sr`; `subOctave = clampDisc(disc[0], 0, 1)`, latched at trigger.
- **Unchanged:** body, harmonics and sub envelopes, the output low-pass and high-pass, normalise via the calibrated gain, then `saturateAsym`.

**Swift reference** (`KarplusStrongEngine.render`):
- It no longer calls `karplusStrong(...)` from `DSP/DSPKarplus.swift`. It renders the string or the additive voice inline, per sample, mirroring the C++.
- Keep `DSPKarplus.swift` for any other users (`grep -rn "karplusStrong(" Sources`); if KarplusStrong was the only user, delete the file.
- **Noise streams:** the burst noise and the additive pink noise use the same `VoiceRng.stream(seed, 0)` order as today.
- **Envelopes:** use the scalar envelope helpers where the C++ uses `DecayEnv` the same way the B3 reference does today; check the current reference.
- **Params:**
  - `defaultParams`: `ks_tune: 0, ks_bend: 13, bend_time: 0.038, ks_ring: 4.0, sub_octave: 0`, plus the unchanged rest.
  - `paramRanges`: `ks_bend: 0...24, ks_ring: 0.05...8, sub_octave: 0...1`.
  - `paramHelp`: `ks_bend` "Pitch drop at the attack, semitones above the note (0-24)"; `ks_ring` "How long the string rings, 60 dB decay time (s)"; `sub_octave` "Sub oscillator an octave down or at the note".
  - `discreteParams`: `["sub_octave": ["-1 OCT", "NOTE"]]`.
- **Registry:** in `StreamedEngines.swift`, the KarplusStrong entry gets `discreteKeys: ["sub_octave"]`.

**C++ slot table:**

```cpp
enum KSSlot : int {
    KS_TUNE = 0, KS_BEND, KS_BEND_TIME, KS_RING, KS_BRIGHTNESS, KS_LOOP_DRIVE, KS_SUB_LEVEL,
    KS_SUB_DECAY, KS_BODY_DECAY, KS_HARMONICS, KS_DRIVE, KS_ASYM, KS_LP_CUTOFF, KS_SLOT_COUNT
};
inline constexpr SlotInfo kKarplusSlots[KS_SLOT_COUNT] = {
    {"ks_tune", -12, 12, 1}, {"ks_bend", 0, 24, 1}, {"bend_time", 0.01f, 0.1f, 2},
    {"ks_ring", 0.05f, 8, 2}, {"ks_brightness", 0.3f, 1, 1}, {"ks_loop_drive", 0, 1, 1},
    {"sub_level", 0, 0.8f, 1}, {"sub_decay", 0.1f, 1, 2}, {"body_decay", 0.1f, 0.8f, 2},
    {"harmonics", 0, 0.5f, 1}, {"drive", 0.5f, 6, 1}, {"asym", 0, 0.8f, 1},
    {"lp_cutoff", 200, 8000, 1},
};
```

`ks_ring` uses curve 2, matching `ParamCurve.knobCurve`. Check that `knobCurve` gives 2 for "ks_ring": it does not contain "decay" or "time", so add `|| key == "ks_ring"` to `ParamCurve.knobCurve` and to any matching C++ comment. The voice gets `int subOctave` and `float bendNote` (the trigger note) as members; the line capacity stays 4096. At 4000 Hz the length is 11 samples, and the minimum is 2, so it is safe.

- [ ] **Step 1: Failing tests**

Create `Tests/GroovyBoxTests/KarplusRedesignTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("KarplusStrong rework")
struct KarplusRedesignTests {
    let e = KarplusStrongEngine()

    func render(_ over: [String: Double], hz: Double) -> [Float] {
        var p = e.defaultParams
        for (k, v) in over { p[k] = v }
        p["note_hz"] = hz
        return e.render(sampleCount: 44100, sampleRate: 44100, params: p, seed: 0x5EED)
    }
    func pitch(_ x: [Float], at ms: Double, len: Int = 1323) -> Double {
        PitchMeasure.fundamental(x, sampleRate: 44100, from: Int(ms * 44.1), count: len, minHz: 20, maxHz: 2000)
    }

    @Test("Bend 24 starts two octaves up and lands on the note, on both voices")
    func bend() {
        for hz in [55.0, 110.0] {   // additive voice, string loop
            // bend_time 0.1 s: over the first 10 ms the pitch is still about
            // 2^(2 * 0.95) = 3.7x the note; after 7 bend times it is within 0.2%.
            let x = render(["ks_bend": 24, "bend_time": 0.1, "harmonics": 0, "sub_level": 0,
                            "body_decay": 0.8], hz: hz)
            let start = pitch(x, at: 0.5, len: 441)
            let end = pitch(x, at: 700, len: 4410)
            #expect(start / hz > 3.2, "\(hz): start \(start)")
            #expect(abs(end / hz - 1) < 0.01, "\(hz): end \(end)")
        }
    }

    @Test("Bend 0: no drop")
    func noBend() {
        let x = render(["ks_bend": 0, "harmonics": 0, "sub_level": 0], hz: 110)
        #expect(abs(pitch(x, at: 2, len: 2205) / 110 - 1) < 0.01)
    }

    @Test("Ring changes the decay on both voices (body decay at max so it does not mask)")
    func ring() {
        for hz in [55.0, 110.0] {
            func tailRMS(_ ring: Double) -> Double {
                let x = render(["ks_ring": ring, "body_decay": 0.8, "ks_bend": 0, "harmonics": 0, "sub_level": 0], hz: hz)
                let seg = x[22050..<26460]
                return sqrt(seg.map { Double($0 * $0) }.reduce(0, +) / Double(seg.count))
            }
            #expect(tailRMS(4) > tailRMS(0.2) * 3, "\(hz)")
        }
    }

    @Test("Sub Octave: the sub sits an octave down at 0 and at the note at 1")
    func subOctave() {
        for (oct, ratio) in [(0.0, 0.5), (1.0, 1.0)] {
            let x = render(["sub_octave": oct, "sub_level": 0.8, "harmonics": 0, "ks_bend": 0,
                            "lp_cutoff": 200], hz: 220)
            // lp 200 Hz leaves the sub (110 or 220) dominant.
            let f = pitch(x, at: 50, len: 8820)
            #expect(abs(f / (220 * ratio) - 1) < 0.03, "oct \(oct): \(f)")
        }
    }

    @Test("Brightness and Loop Drive change the additive voice")
    func additiveKnobs() {
        let base = render(["ks_bend": 0], hz: 55)
        #expect(render(["ks_bend": 0, "ks_brightness": 0.3], hz: 55) != base)
        #expect(render(["ks_bend": 0, "ks_loop_drive": 1], hz: 55) != base)
    }

    @Test("extremes stay finite and bounded (Review Focus 5)")
    func extremes() {
        for hz in [32.70, 65.41, 246.94] {   // C1, C2, B3 (lowest, fallback, highest note)
            let x = render(["ks_bend": 24, "ks_ring": 8, "ks_loop_drive": 1, "ks_tune": 12], hz: hz)
            #expect(x.allSatisfy { $0.isFinite && abs($0) <= 2 }, "\(hz)")
        }
    }

    @Test("streamed matches the reference: defaults, bend and ring extremes, sub at the note")
    func fidelity() {
        let cases: [(String, [String: Double])] = [
            ("defaults", [:]), ("bend 24", ["ks_bend": 24]), ("bend 0", ["ks_bend": 0]),
            ("ring min", ["ks_ring": 0.05]), ("ring max", ["ks_ring": 8]),
            ("dark driven low", ["ks_brightness": 0.3, "ks_loop_drive": 1]),
            ("sub at note", ["sub_octave": 1]), ("tune +12", ["ks_tune": 12]),
        ]
        for (name, over) in cases {
            var p = e.defaultParams
            for (k, v) in over { p[k] = v }
            for note in [0, 7, 10, 20] {
                StreamedFidelity.check(e, "\(name) note \(note)", p, hz: StreamedEngines.noteHz(index: note))
            }
        }
    }

    @Test("hostile sub_octave clamps")
    func hostile() {
        StreamedFidelity.checkHostileDiscrete(e, kind: Int32(GDSP_ENGINE_KARPLUS))
    }
}
```

Use the same note-to-Hz helper as Task 2. Check the highest bass note name and its Hz in `Const.bassNotes`, and use the real highest value in `extremes`. Add `import GroovyDSP` if `GDSP_ENGINE_KARPLUS` needs it.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter KarplusRedesignTests 2>&1 | tail -5`
Expected: compile errors or failures.

- [ ] **Step 3: Implement the C++ voice**
- **Slot table:** apply the one above.
- **`trigger`:** compute `note = std::fmax(in.noteHz, 20.0f)`, which is already tuned (ruling R2). Store `bendNote = note`, choose `additive = note < 80`, and set `subOctave = clampDisc(in.disc[0], 0, 1)`. Compute the start length from `p(0)` using `in.cont[KS_BEND]` and `in.cont[KS_BEND_TIME]`; `in.cont` holds trigger values.
- **`render`:**
  - compute `note` from the smoothed `c[KS_TUNE]` (live Hz), then `p(t)`;
  - the string target is `targetLength(sr, p, false)` per sample, which replaces the per-block target;
  - the loop gain is `std::pow(10.0f, -3.0f / (c[KS_RING] * p))`;
  - the additive voice and the sub follow the algorithm above.
- **Drop the block-level `target`** and the `fractional` integer path. `render` keeps its signature; `fractional` is now unused, so name the parameter as unused.
- **Cost:** the per-sample `std::pow` and `std::exp` are a known CPU cost; Task 5 benchmarks it.

- [ ] **Step 4: Implement the Swift reference** exactly as above, mirroring each C++ expression in `Float`. Run `swift test --filter KarplusRedesignTests` and `swift test --filter KarplusStreamTests`, and update the existing KarplusStrong stream tests:
  - remove `pitch_bend` and `ks_feedback` cases;
  - drop the old integer-length expectations;
  - keep the smoothing and sweep tests, with the new slot names.

  If a fidelity case misses -60 dB, look for an expression-order mismatch first (`-ffp-contract=off` holds, and `std::pow(x, float)` versus Swift `pow(Float, Float)`), and report the numbers. Do not loosen the bound yourself.

- [ ] **Step 5: Full suite, Xcode, commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | grep -E "BUILD (SUCCEEDED|FAILED)"
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: KarplusStrong bend on the string, ring, sub octave"
```

---

### Task 5: Real-time checks, benchmark, docs

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, wherever it names old keys (for example the KarplusStrong or FM heavy params).
- Docs: `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`, `docs/plans/2026-10-14-tune-and-karplus-design.md`.

- [ ] **Step 1: Allocation and integration.** Run `swift test --filter StreamedKitTests`, `swift test --filter PipelineTests` and `swift test --filter StreamedExportTests`, and fix any old-key references they contain. The no-allocation tests must pass: the new per-sample work allocates nothing.

- [ ] **Step 2: Benchmark.** Update any old keys in the benchmark params, then run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`. Record mean, p99 and max (thread CPU) as a percentage of the budget for every case.
  - KarplusStrong must stay under the 25% gate.
  - If it does not, look first at the per-sample `pow` in the loop gain. Recompute it only when the ring or the pitch changes by more than a tiny amount; the Swift reference must make the same choice. Report the numbers either way.

- [ ] **Step 3: Docs.**
  - **`SYNTH_ENGINES.md`:**
    - Tune on the nine tonal engines: what it does, its range, and LFO vibrato.
    - The KarplusStrong section: Bend on the whole sound, Ring, Sub Octave, and Brightness and Loop Drive on low notes.
  - **`TODO.md`:**
    - remove the C1/D1 gap items (B3 ruling 11, B4 ruling 10) and the "latent gain mismatch" item, which ruling R3 fixed;
    - remove the "Click sweeps prove ... KarplusStrong" note if the sweep set changed;
    - add the round as done, with its benchmark numbers.
  - **`docs/testing.md`:** `ParamMigrationTests`, `TuneTests`, `SwiftTuneTests`, `KarplusRedesignTests`, `PitchMeasure`.
  - **`CLAUDE.md`, GroovyDSP section:** the engine table's pitch slot is now the Tune slot, converted to Hz before voices see it.
  - **B2-B5 spec:** a dated note that `pitchSlot` was replaced by `tuneSlot` (this spec).
  - **This spec:** set Status to "implemented (branch feat/tune-and-karplus)" and add a "Results" section: rulings R1-R9, implementation rulings, the fidelity numbers per engine, and the benchmark table.

- [ ] **Step 4: Full suite, Release build, commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Release build 2>&1 | grep -E "BUILD (SUCCEEDED|FAILED)"
git add -A Tests docs TODO.md CLAUDE.md
git commit -m "docs: Tune and KarplusStrong results, benchmark"
```

---

## Manual checks for the user (before merge)

1. Open an old session. Every tonal track shows a TUNE knob at 0 and sounds as before. KarplusStrong now drops its whole sound on each hit.
2. Turn Tune on Modal, FM2Op, FM4Op, PhaseDist, Waveguide, Vosim, Pulsar, Scanned and KarplusStrong: the pitch follows, and the knob reads signed semitones ("+7.0 st", "-12.0 st"). Double-click returns to "0.0 st".
3. An LFO on Tune gives vibrato at small amounts and sweeps at large ones. C1 notes stay at C1 plus the LFO.
4. KarplusStrong:
   - Bend 0 versus 24 is clearly audible, on the default bass (C2) and on higher notes;
   - Ring short versus long works on the default bass;
   - Sub Octave set to NOTE is audible on your monitors;
   - Brightness and Loop Drive work on the low notes.
5. An LFO binding saved on an old pitch knob now moves Tune.
