# Post-B5 cleanup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the pre-rendered sample playback path now that every engine streams. Port the last unstreamed engine, QuindarTone (the CAPCOM easter egg), to C++ first so nothing goes silent.

**Architecture:**
- **QuindarTone** becomes streamed engine 15 (percussion, 0.5 s hit) with a C++ voice and a seeded Swift reference. It stays out of `SynthEngines.all`; only the CAPCOM rename reaches it.
- **Tests first.** Tests that used the cache only as a sound source move onto streamed engines.
- **Playback removal.** Then the cached playback path goes: the callback branch, the Swift `VoicePool` / `Voice` / `SampleRef`, `renderVoices`, export's `mixStep`, and the sample dictionaries, drift renders and audio-thread lookups in `SampleCache`.
- **Rename.** What is left of `SampleCache` only publishes streamed setups, so it becomes `StreamedSetupPublisher`. The dead "coming soon" Sound-menu path goes with it.

**Tech Stack:** C++20 (GroovyDSP, `[[clang::nonblocking]]`), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`, section "After B5" (approved). The B2-B5 results and rulings still hold. User rulings of 2026-10-16:
- do the cleanup;
- port QuindarTone to C++ so CAPCOM keeps working;
- keep the Swift engines as seeded fidelity oracles (the spec's recommendation).

## Global Constraints

- **C++ flags:** `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off`.
  - Every audio-thread function is `GDSP_NONBLOCKING`, repeated on out-of-line definitions.
  - Setup functions (create, destroy, publish, calibrate, prepare, render_hit, reset) are unmarked and never run on the audio thread.
- **Audio thread:** no allocation, locks, ObjC bridging, virtual calls or function pointers. All storage is allocated in `gdsp_create`. After this plan the Swift render callback takes no lock either. (Note 2026-10-20: this claim holds only since `docs/plans/2026-10-20-audio-thread-safety-design.md`; the callback also allocated and locked until then.)
- **Normalise before saturation:** the calibrated per-voice gain is applied exactly where Swift calls `normalize`.
- **Engine ids are append-only.** Existing: `GDSP_ENGINE_WAVEGUIDE = 1` ... `GDSP_ENGINE_SCANNED = 14`. New: `GDSP_ENGINE_QUINDAR = 15`.
- **Seeds and noise:** every streamed trigger and calibration uses seed `0x5EED`. Each independent random source has its own stream `streamRng(seed, k)` / `VoiceRng.stream(seed, k)`; within a stream, draws follow sample order.
- **Fidelity bound:** RMS error <= -60 dB and peak within 0.1 dB against the seeded Swift render. A looser bound only by a recorded ruling with the measured value.
- **CPU gate:** whole callback max (thread CPU) < 25% of the 512-frame budget (11.61 ms), release.
- **Xcode project:** new C++ files need `xcodegen generate`, with the regenerated `GroovyBox.xcodeproj` committed.
- **Float arithmetic:** C++ `std::pow` with an `int` exponent promotes to `double`. Swift evaluates arithmetic left to right; C++ ports keep the same grouping, written out with parentheses.
- **Naming:** "Polytope" in UI text, "GroovyBox" in code. Never change the bundle id, session folder or `.groovy` extension.
- **Commits:** no emojis. Prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:` (first line < 70 chars). Every message ends with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- **Branch:** work on `chore/post-b5-cleanup`, cut from `main`. Never push. Never touch the upstream remote.
- **Test commands:**
  - `swift build`;
  - `swift test --filter <TypeName>` (the filter matches type names, not `@Suite` display names);
  - full `swift test` before each commit: look for `Test run with N tests in M suites passed` (the second, 1-test line is the bench target);
  - Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build` (and `Release` in Task 5).
- **Assertions:** never weaken an assertion to make a migrated test pass. If one cannot hold on the streamed path, stop and report it.

## Rulings made while planning (copied into the spec in Task 5)

1. **QuindarTone streams as engine 15, unregistered.**
   - Percussion: one calibration, 0.5 s hit (`Const.sampleRate / 2`, as `SampleCache.renderHit` rendered it).
   - It gets a `StreamedEngines.registry` entry but stays out of `SynthEngines.all`, so the engine picker still does not offer it. `PatternView.setDisplayName` ("CAPCOM") is still the only way in.
   - Tests that map registry names to engines resolve it through a test helper, `TestEngines.named(_:)`.
2. **`tone_duration` is structural** (`target = false`, read at trigger). It sets the tone length `toneN` and the pink-noise normalisation peak. That peak is a whole-buffer constant of the Swift render, precomputed by `prepare` into `aux[0]` from the base params, as DualOscNoise does.
3. **Noise streams:** white noise is stream 0 and pink noise is stream 1. Swift draws the whole white buffer, then the whole pink buffer, so they are independent sources.
   - The voice draws both on every tone sample, whatever `noise_level` is. It adds them only while the live `noise_level > 0.001`.
   - Unmodulated, the output is identical to Swift, which skips the draws below the threshold. No other source shares those streams, and the skipped values are never added.
   - Under an LFO, the noise stays continuous, and the pink filter state is never stale.
4. **Phase accumulators.** The tone and the hum run on double phase accumulators, as DualOscNoise does (B2 ruling 4), so a `tone_freq` or `hum_freq` LFO bends pitch without phase jumps. Swift computes `sin(2 * Float.pi * f * t)` from absolute time. The float rounding of that argument (up to about 4000 rad at 0.25 s) should put the error around -70 dB, inside the bound.
   - If a case misses: replace the accumulators with the Swift absolute-time expression, `std::sin(((2 * kSwiftPi) * f) * t)` with `t = float(i) / sr`, and record the before and after numbers.
5. **Filters stay float `Biquad`.** `bw_lf_cut` >= 100 Hz and `bw_hf_cut` >= 1500 Hz, so the double-state high-pass (B3 ruling 4) is not needed. The filters re-tune every 16 samples when the live cutoff changes.
6. **Swift engines stay as oracles.** After this plan, production never calls a Swift `render`; calibration and playback are C++. The engines keep their seeded renders, which the fidelity tests compare against. The unseeded `render(sampleCount:sampleRate:params:)` stays, because the `SynthEngine` protocol requires it.
7. **`SampleCache` becomes `StreamedSetupPublisher`** (`Sources/GroovyBox/Sequencer/StreamedSetupPublisher.swift`).
   - **What stays:** the generation counters, the serial queue and `waitUntilIdle`.
   - **The lock:** `OSAllocatedUnfairLock` stays, because it orders UI-thread publishes against queued jobs. No audio-thread code reaches it any more.
   - **Renames:** `renderAll` becomes `publishAll`. `invalidate(track:userParams:resetDrift:)` becomes `invalidate(track:userParams:)`. `invalidateDrift` is removed, and its callers call `invalidate`: one setup holds the base and drifted params, so both changes do the same work.
8. **Engines that do not stream are silent.** After Task 1 every engine the app can select streams. An engine with `streamKind == 0` can only be a test fixture now. The publisher clears its track, as it did for the cached path's setup-side bookkeeping, and the callback skips it.
   - `CachedTestEngine` becomes `UnstreamedTestEngine`. It is kept only for tests that check that behaviour.
9. **The "coming soon" Sound section is removed.** With no params (`SoundMenu.params == nil`), the menu has no Sound section at all.
10. **Tests of removed mechanics are deleted, not rewritten.** The cache's sample and drift bookkeeping (`SampleCacheDriftTests`), the Swift voice pool, and cached-only export goes away. Each deleted test is named in the report. Where a streamed test covers the same behaviour, the report names it.
11. **Dead helpers go.** `Const.silenceThreshold`, `Const.trimFadeLength` and the callback's `tempBuf` / `panBufL` / `panBufR` / `fadeRamp` parameters are removed if nothing else uses them; grep before deleting.

## Review Focus

1. **Renaming a playing track CAPCOM.** The track switches to QuindarTone, a streamed setup is published, and the next hit sounds. The tests are in Task 1, and in Task 1's widening of the parameterised "streamed track is audible" test.
2. **A track whose engine does not stream** (an unknown engine, a test fixture). The callback stays silent for that track, other tracks still play, and nothing crashes or allocates. The test is in Task 3.
3. **Export after the cached path is gone.** Mix, stems and FX exports of a full default kit keep their lengths and are non-silent and finite. Multi-stem tracks with drift still differ between the stems. The tests are migrated in Task 2 and re-run in Task 3.
4. **Knob drags and engine switches racing a publish.** The generation ordering of `publishAll` / `invalidate` against queued jobs still holds after the rename. The existing `StreamingIntegrationTests` ordering tests are kept, with `UnstreamedTestEngine` (Tasks 3 and 4).
5. **Stem B of a drifted multi-stem track.** Through the callback, stem B still plays the drifted params, and stem A the plain ones. The test is migrated to the streamed path in Task 2.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyDSP/include/GroovyDSP.h` (modify) | `GDSP_ENGINE_QUINDAR = 15`. |
| `Sources/GroovyDSP/Quindar.h/.cpp` (create) | `QuindarVoice`, `kQuindarSlots`. |
| `Sources/GroovyDSP/EngineTable.cpp`, `Voices.h`, `Voices.cpp` (modify) | Register and dispatch Quindar. |
| `Sources/GroovyBox/SynthEngines/QuindarTone.swift` (modify) | `streamKind`, seeded render. |
| `Sources/GroovyBox/SynthEngines/StreamedEngines.swift` (modify) | Registry entry. |
| `Tests/GroovyBoxTests/Support/TestEngines.swift` (create) | Registry name -> engine, including QuindarTone. |
| `Tests/GroovyBoxTests/QuindarStreamTests.swift` (create) | Per-engine tests. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (modify) | Remove the cached branch and `renderVoices`. |
| `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (modify) | Remove `Voice`, `VoicePool`. |
| `Sources/GroovyBox/Sequencer/SampleCache.swift` -> `StreamedSetupPublisher.swift` (modify, rename) | Setup publishing only. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `PatternView.swift`, `ContentView.swift` (modify) | Wiring, renamed property `setupPublisher`. |
| `Sources/GroovyBox/Export/AudioExporter.swift`, `ExportView.swift` (modify) | Streamed-only export. |
| `Sources/GroovyBox/Views/Routing/ModTargetMenuModel.swift` (modify) | Ruling 9. |
| `Tests/GroovyBoxTests/Support/CachedTestEngine.swift` -> `UnstreamedTestEngine.swift` (rename) | Ruling 8 fixture. |
| Tests (Tasks 2-4) | `PipelineTests`, `AudioExporterTests`, `StreamingIntegrationTests`, `StreamedExportTests`, `SyncedLFOGridTests`, `MixModulationTests`, `MetallicStreamTests`, `SynthTargetTests`, `ModTargetMenuModelTests`, `SampleCacheDriftTests` (deleted), `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`. |
| Docs (Task 5) | `CLAUDE.md`, `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `README.md` if it mentions the sample cache, the spec. |

---

### Task 1: QuindarTone streams

**Files:**
- Create: `Sources/GroovyDSP/Quindar.h`, `Sources/GroovyDSP/Quindar.cpp`, `Tests/GroovyBoxTests/QuindarStreamTests.swift`, `Tests/GroovyBoxTests/Support/TestEngines.swift`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyBox/SynthEngines/QuindarTone.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, tests that map registry names to engines (Step 6), `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `Rng`, `streamRng`, `Pink`, `pinkPeak`, `Biquad`, `Smoother`, `VoiceInit`, `SlotInfo`, `kSwiftPi` (DSPCore.h); `VoiceRng`, `whiteNoise(into:count:rng:)`, `pinkNoise(into:count:rng:)`; test helpers `StreamedFidelity`, `StreamedSweep`, `StreamedSmoothing`.
- Produces: `GDSP_ENGINE_QUINDAR = 15`, `gdsp::QuindarVoice`, `kQuindarSlots`, `QT_*` slot enum, `QuindarTone.streamKind`, `QuindarTone.render(sampleCount:sampleRate:params:seed:)`, `TestEngines.all`, `TestEngines.named(_:)`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/Support/TestEngines.swift`:

```swift
@testable import GroovyBox

/// Every engine with a streamed registry entry: the registered engines plus
/// the CAPCOM easter-egg engine, which is not in `SynthEngines.all`
/// (post-B5 cleanup ruling 1).
enum TestEngines {
    static let all: [any SynthEngine] = SynthEngines.all + [QuindarTone()]

    static func named(_ name: String) -> (any SynthEngine)? {
        all.first { $0.name == name }
    }
}
```

`Tests/GroovyBoxTests/QuindarStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Quindar stream")
struct QuindarStreamTests {
    static let engine = QuindarTone()
    static let kind = Int32(GDSP_ENGINE_QUINDAR)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }
    /// Target slots: every slot but the structural tone_duration (ruling 2).
    static let targetSlots = (0..<10).filter { $0 != 1 }

    @Test("engine 15 is appended after Scanned")
    func id() { #expect(GDSP_ENGINE_QUINDAR == 15) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind, structural: ["tone_duration"])
        #expect(Self.key(0) == "tone_freq")
        #expect(Self.key(1) == "tone_duration")
        #expect(gdsp_slot_count(Self.kind) == 10)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(QuindarTone()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("full noise, white or pink, distortion and hum match", arguments: [0.0, 1.0])
    func busyCase(color: Double) {
        var p = Self.engine.defaultParams
        p["noise_level"] = 0.6; p["noise_color"] = color; p["distort"] = 1
        p["hum_level"] = 0.3; p["hum_freq"] = 50; p["tone_duration"] = 0.5
        StreamedFidelity.check(Self.engine, "busy color \(color)", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("percussion setup: one finite calibration")
    func percussionSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "kick")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g[0].isFinite && g[0] > 0)
        #expect(s.engine == Self.kind)
    }

    /// Ruling 3: a noise LFO from mid-hit leaves the samples before it exact.
    @Test("a noise LFO from mid-hit keeps the samples before it exact")
    func noiseCrossing() {
        var p = Self.engine.defaultParams
        p["noise_level"] = 0
        let s = Self.slot("noise_level")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0.5, fromBlock: 4)
        #expect(Array(plain[0..<(4 * 512)]) == Array(mod[0..<(4 * 512)]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
    }

    /// Review Focus 1: renaming a track CAPCOM switches it to the streamed tone.
    @Test("renaming a track CAPCOM streams the Quindar tone")
    func capcomStreams() {
        let engine = SequencerEngine()
        let name = Const.tracks[2]
        engine.patternView.setDisplayName(track: name, name: "CAPCOM")
        let i = engine.patternView.pending.trackIndex(for: name)!
        let e = engine.patternView.pending.tracks[i].engine
        #expect(e.name == "QuindarTone")
        #expect(e.streamKind == Self.kind)
        #expect(StreamedEngines.slotKeys(for: e) != nil)
        let s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0, trackName: name)
        #expect(s.engine == Self.kind)
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in Self.targetSlots {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.engine.defaultParams)
            #expect(d.before == 0, "\(Self.key(slot))")
            #expect(d.after > 0, "\(Self.key(slot))")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 7).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: QuindarStreamTests.targetSlots)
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

Before writing these, check the real signatures of `StreamedFidelity.checkSlotTable`, `modulatedHit` (`fromBlock:`), `StreamedSmoothing.difference` and `StreamedSweep.ratio` in `Tests/GroovyBoxTests/Support/`, and `GDSPTrackSetup.engine` / `.gain`. Adapt the calls to them without changing what is asserted, and note any adaptation in the report.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter QuindarStreamTests`
Expected: build failure (`GDSP_ENGINE_QUINDAR` undefined).

- [ ] **Step 3: The Swift reference**

In `QuindarTone.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_QUINDAR) }`.
- Move the body of `render(sampleCount:sampleRate:params:)` into `func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float]`, and make the old signature forward:

```swift
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }
```

- Add a doc comment on the seeded render: "Seeded reference for the streamed port: white noise draws from VoiceRng stream 0, pink noise from stream 1 (post-B5 cleanup ruling 3)."
- In the noise block, replace `whiteNoise(into: &white, count: toneN)` with `var whiteRng = VoiceRng.stream(seed, 0)` and `whiteNoise(into: &white, count: toneN, rng: &whiteRng)`. Replace `pinkNoise(into: &pink, count: toneN)` with `var pinkRng = VoiceRng.stream(seed, 1)` and `pinkNoise(into: &pink, count: toneN, rng: &pinkRng)`.
- Change nothing else.

Registry entry, appended to `StreamedEngines.registry`:
`Entry(name: "QuindarTone", kind: Int32(GDSP_ENGINE_QUINDAR), discreteKeys: []),`

- [ ] **Step 4: The C++ voice**

`GroovyDSP.h`: append `GDSP_ENGINE_QUINDAR = 15` to the engine enum after `GDSP_ENGINE_SCANNED = 14`.

`Sources/GroovyDSP/Quindar.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum QTSlot : int {
    QT_TONE_FREQ = 0, QT_TONE_DURATION, QT_TONE_LEVEL, QT_NOISE_LEVEL, QT_NOISE_COLOR,
    QT_BW_LF_CUT, QT_BW_HF_CUT, QT_DISTORT, QT_HUM_LEVEL, QT_HUM_FREQ, QT_SLOT_COUNT
};

/// Must match QuindarTone.paramRanges and ParamCurve.knobCurve(for:).
/// tone_duration is structural (post-B5 cleanup ruling 2).
inline constexpr SlotInfo kQuindarSlots[QT_SLOT_COUNT] = {
    {"tone_freq", 2475, 2525, 2}, {"tone_duration", 0.05f, 0.5f, 1, false},
    {"tone_level", 0, 1, 1}, {"noise_level", 0, 0.6f, 1}, {"noise_color", 0, 1, 1},
    {"bw_lf_cut", 100, 1000, 1}, {"bw_hf_cut", 1500, 8000, 1}, {"distort", 0, 1, 1},
    {"hum_level", 0, 0.3f, 1}, {"hum_freq", 50, 60, 2},
};

/// Streamed port of QuindarTone.render (Swift), per sample. White noise is
/// stream 0, pink stream 1, both drawn on every tone sample (ruling 3); the
/// tone and hum run on double phase accumulators (ruling 4).
struct QuindarVoice {
    int i = 0, hitLength = 22050, toneN = 0;
    float sr = 44100, gain = 1, duration = 0.25f, pinkDiv = 1;
    double toneP = 0, humP = 0;
    Rng white, pinkRng;
    Pink pink;
    Biquad hpf, lpf;
    float lastLf = -1, lastHf = -1;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/Quindar.cpp`:

```cpp
#include "Quindar.h"

namespace gdsp {

namespace {
constexpr double kTwoPi = 2.0 * double(kSwiftPi);
constexpr float kAttack = 0.002f;
inline void advance(double &p, float hz, float sr) GDSP_NONBLOCKING {
    p += kTwoPi * double(hz) / double(sr);
    if (p >= kTwoPi) { p -= kTwoPi; }
}
/// Swift: toneN = min(Int(sr * duration), n).
inline int toneLength(float sr, float duration, int n) GDSP_NONBLOCKING {
    int t = int(sr * duration);
    return t < n ? t : n;
}
}

void QuindarVoice::prepare(const float *cont, const int32_t *, uint32_t seed, float sr, float *aux) {
    // Swift normalises the toneN pink samples by their own peak (ruling 2).
    aux[0] = pinkPeak(seed, 1, toneLength(sr, cont[QT_TONE_DURATION], int(sr) / 2));
}

void QuindarVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    duration = in.cont[QT_TONE_DURATION];
    toneN = toneLength(sr, duration, hitLength);
    toneP = humP = 0;
    white = streamRng(in.seed, 0);
    pinkRng = streamRng(in.seed, 1);
    pink = Pink{}; pinkDiv = in.aux[0];
    hpf.reset(); lpf.reset(); lastLf = -1; lastHf = -1;
}

float QuindarVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, QT_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            if (c[QT_BW_LF_CUT] != lastLf) { hpf.setHighpass(c[QT_BW_LF_CUT], sr); lastLf = c[QT_BW_LF_CUT]; }
            if (c[QT_BW_HF_CUT] != lastHf) { lpf.setLowpass(c[QT_BW_HF_CUT], sr); lastHf = c[QT_BW_HF_CUT]; }
        }
        float sig = 0;
        if (i < toneN) {
            float t = float(i) / sr;
            float attackEnv = std::fmin(t / kAttack, 1.0f);
            float releaseStart = duration - kAttack;
            float releaseEnv = t > releaseStart ? std::fmax(1.0f - (t - releaseStart) / kAttack, 0.0f) : 1.0f;
            sig = ((float(std::sin(toneP)) * attackEnv) * releaseEnv) * c[QT_TONE_LEVEL];
            advance(toneP, c[QT_TONE_FREQ], sr);

            float w = white.bipolar();
            float pk = pink.next(pinkRng.bipolar()) / pinkDiv;
            float nl = c[QT_NOISE_LEVEL];
            if (nl > 0.001f) {
                float col = c[QT_NOISE_COLOR];
                float noise = w * col + pk * (1 - col);
                sig = sig + (noise * attackEnv) * nl;
            }
            float hl = c[QT_HUM_LEVEL];
            if (hl > 0.001f) { sig = sig + float(std::sin(humP)) * hl; }
            advance(humP, c[QT_HUM_FREQ], sr);
        }
        float d = c[QT_DISTORT];
        if (d > 0.01f) {
            float drive = 1.0f + d * 4.0f;
            sig = std::tanh(sig * drive) / std::tanh(drive);
        }
        sig = hpf.process(sig);
        sig = lpf.process(sig);
        float y = preSat ? sig : sig * gain;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Mirroring notes (keep them true when editing):
- **Swift order per sample:** tone, then `+= noise * env * noiseLevel` with `noise = white * color + pink * (1 - color)` and `env = min(t / attack, 1)`, then `+= sin(2 pi humFreq t) * humLevel`. Distortion follows, over the whole buffer. Then the high-pass, then the low-pass, then `normalize`.
- **Thresholds:** Swift checks `noiseLevel > 0.001`, `humLevel > 0.001` and `distort > 0.01` once per render; the voice checks the live values per sample. They are equal unmodulated.
- **After the tone:** for `i >= toneN` the signal is 0 before distortion. `tanh(0) = 0`, and the filters ring on, as in Swift.
- **No saturation stage:** the calibrated gain multiplies the filtered signal, which is where Swift calls `normalize`.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "Quindar.h"` and add `{GDSP_ENGINE_QUINDAR, kQuindarSlots, QT_SLOT_COUNT, false, -1, -1},`.
- `Voices.h`: `#include "Quindar.h"` and add `QuindarVoice qt;` to `VoiceSet`.
- `Voices.cpp`:
  - `case GDSP_ENGINE_QUINDAR: v.qt.trigger(in); break;` in `voiceTrigger`;
  - `case GDSP_ENGINE_QUINDAR: return v.qt.render(live, out, frames, false);` in `voiceRender`;
  - `case GDSP_ENGINE_QUINDAR: v.qt.render(live, out, frames, true); break;` in `voicePreSaturation`;
  - `case GDSP_ENGINE_QUINDAR: QuindarVoice::prepare(cont, disc, seed, sr, aux); return true;` in `voicePrepare`.
- Follow the exact shape of the existing cases (for example `GDSP_ENGINE_DUALOSC`). If the engine table needs other per-engine data (hit length, tonal flag), copy what the percussion engine `GDSP_ENGINE_STOCHASTIC` does.

Run `xcodegen generate`.

- [ ] **Step 6: Registry-name lookups in tests**

QuindarTone is in the registry but not in `SynthEngines.all`. Find every test that maps a registry name to an engine through `SynthEngines.all`:

```bash
grep -rn "registry" Tests | grep -v "^Tests/GroovyBoxTests/QuindarStreamTests.swift"
grep -rn "SynthEngines.all.first" Tests
```

Known places:
- `PipelineTests.engine(named:)`;
- `StreamedExportTests` (its `streamedNames` users);
- `ModTargetMenuModelTests.soundMenuTitlesUnique`;
- `StreamedKitTests` (the test parameterised on `StreamedEngines.registry.map(\.name)`);
- `GroovyDSPFoundationTests` (the registry loop).

In each, resolve the name with `TestEngines.named(name)` instead of `SynthEngines.all`. Keep every expectation.

`StreamingIntegrationTests.streamKindMatchesRegistry` and `StreamedKitTests.everyEngineStreams` loop over `SynthEngines.all`. Change both loops to `TestEngines.all`, so QuindarTone is checked too.

- [ ] **Step 7: Fidelity and sweep table**

Run `swift test --filter QuindarStreamTests`. Every fidelity and busy case must pass.

Expected error sources:
- the phase accumulators (ruling 4, about -70 dB);
- the gain (Swift divides by the peak, C++ multiplies by `1 / peak`).

If a case misses -60 dB, apply ruling 4's fallback, record both numbers, and run again. A large error means an expression-order or stream mismatch: fix the port, do not loosen the bound.

Measure `StreamedSweep.ratio` shipped and mutant for each of the 9 target slots, with defaults and `cut` 2048. Fill `sweepCases` by B2 ruling 6:
- if mutant / shipped >= 2: k = sqrt(shipped x mutant), provable;
- otherwise: k = 2.5 x shipped, not provable.

Put the measured numbers in a doc comment above the table: slot, cut, shipped, mutant, m/s, provable, k. If the default `noise_level` 0.15 makes the curvature floor hide every slot (the CLAUDE.md gotcha "Click sweeps hide smoothing under noise"), sweep with `noise_level` 0 for every key except `noise_level` itself, as `VosimStreamTests.params(for:)` does, and say so in the comment. Run again: all PASS.

- [ ] **Step 8: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream the Quindar tone through the C++ voice pool"
```

---

### Task 2: Move sound-source tests onto streamed engines

The cached path still exists in this task; only tests change. Afterwards, no test depends on cached playback except the tests of cache mechanics themselves, which Task 3 deletes.

**Files:**
- Modify: `Tests/GroovyBoxTests/PipelineTests.swift`, `Tests/GroovyBoxTests/AudioExporterTests.swift`, `Tests/GroovyBoxTests/SyncedLFOGridTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, and any other test the Step 1 grep lists

**Interfaces:**
- Consumes: `StreamingVoices(sampleRate:)`, `SampleCache.streaming`, `SampleCache.renderAll(tracks:userParams:)`, `SampleCache.waitUntilIdle()`, `StreamingVoices.lastSetups`, `AudioExporter.render/renderWithFX/renderStems(... setups:lfoConfigs:)`, `PitchSweepDrum`.
- Produces: none for production. Test helpers for later tasks:
  - `PipelineTests.streamedKick(_:)` keeps its signature;
  - `kickPattern()` uses `PitchSweepDrum()`;
  - `kickCache` is replaced by a streamed `kickStream(_ pattern:) -> (SampleCache, StreamingVoices)`.

- [ ] **Step 1: List the tests that use the cache as a sound source**

```bash
grep -rn "CachedTestEngine\|VoicePool\|SampleRef\|hitSample\|tonalHitSample" Tests | cut -c1-140
```

Classify every hit into one of three groups and write the table into the report:
- **A. Sound source.** The test needs some hit through the callback or the exporter, and its subject is not the cache. Examples: pipeline non-silent output; the dynamics chain; the LFO wiring tests through `renderTrackZero`; the mix-binding tests (gain, unipolar gain, dlMix, rvMix); the `AudioExporterTests` render, repetitions, stems, `renderWithFX` and pan tests; the `SyncedLFOGridTests` callback harness; the benchmark; the PipelineTests "Stem B of a drifted multi-stem track triggers the drifted sample" test.
- **B. Cache or voice-pool mechanics.** Task 3 deletes these. Examples: `SampleCacheDriftTests`; "Voices with groove offset beyond block boundary are not stuck"; "Voice pool does not exhaust over many blocks with groove"; the `MixModulationTests` `renderVoices` tests; "non-streamed tracks export exactly as before"; "A grooved streamed trigger lands where the cached one would"; the `SampleCache` sample-dictionary asserts in `StreamingIntegrationTests`.
- **C. Unstreamed-engine behaviour.** The test needs an engine that does not stream: the publisher's engine-switch ordering tests, `SynthTargetTests` setEngine with a non-streamed engine, and `soundSectionComingSoon`. These keep `CachedTestEngine`, which Task 4 renames.

- [ ] **Step 2: Migrate group A**

The rules:
- **Source engine.** A test that used `CachedTestEngine()` as a percussion source uses `PitchSweepDrum()` with streaming. A tonal source (`CachedTestEngine(tonal: true)`) uses `KarplusStrong()`.
- **Callback tests.** Wire a `StreamingVoices`: set `cache.streaming = streaming` before `renderAll`, call `cache.waitUntilIdle()`, and pass `streaming:` to `sequencerRender` / `renderMaster`, as `streamedKick` does. In `PipelineTests`, `kickPattern()` switches to `PitchSweepDrum()`. `kickCache` becomes:

```swift
    /// One streamed kick shared by a test's runs, so a bound and an unbound
    /// run start from the same published setup.
    private static func kickStream(_ pattern: SequencerPattern) -> (SampleCache, StreamingVoices) {
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()
        return (cache, streaming)
    }
```

  `renderTrackZero` takes the streaming handle and passes it on. Streamed voices are seeded, so a bound and an unbound run differ only by the binding. Call `streaming.reset()` between two runs that share one handle, so no voice rings over.
- **Exporter tests.** Pass `setups: streaming.lastSetups` (after `renderAll` and `waitUntilIdle`) to `AudioExporter.render` / `renderWithFX` / `renderStems`, as `StreamedExportTests` does.
- **Assertions.** Every expectation keeps its meaning. A test that checked "drift 0: stems mirror each other, drift > 0: they diverge" checks the same on the streamed path. A test that checked exact equality with a cached sample's values instead compares against the same render with the same seed, or against `gdsp_render_hit`. If an assertion cannot hold on the streamed path, stop and report it with the measured values; do not weaken it.
- **Overlap.** If a group A test duplicates an existing streamed test exactly, delete it and name the existing test in the report.

Each migrated test must fail if its subject breaks. Check at least two by a throwaway edit, for example by dropping the gain ramp in `computeMixRamps` and by skipping `streaming.render` in the callback; both must fail. Revert the edits and record them in the report.

- [ ] **Step 3: Run the migrated suites**

```bash
swift test --filter "PipelineTests|AudioExporterTests|SyncedLFOGridTests|StreamedExportTests"
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark 2>&1 | tail -5
```

Expected: PASS. The benchmark must still be under the 25% gate. It now measures only streamed voices, which it already did for every engine.

- [ ] **Step 4: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Tests
git commit -m "test: drive pipeline and export tests through streamed voices"
```

---

### Task 3: Remove cached playback

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, `Sources/GroovyBox/Sequencer/SampleCache.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `Sources/GroovyBox/Export/AudioExporter.swift`, `Sources/GroovyBox/Export/ExportView.swift`, `Sources/GroovyBox/Models/Constants.swift`, and the tests that call changed signatures
- Delete: `Tests/GroovyBoxTests/SampleCacheDriftTests.swift`, plus the group B tests from Task 2's table

**Interfaces:**
- Consumes: Task 2's migrated tests.
- Produces:
  - `sequencerRender(...)` without the `voicePool:`, `sampleCache:` and `fadeRamp:` parameters (and without `tempBuf:` / `panBufL:` / `panBufR:` if they become unused, ruling 11);
  - `AudioExporter.render(pattern:trackIndices:steps:repetitions:setups:lfoConfigs:)`, `renderWithFX(pattern:trackIndices:steps:repetitions:setups:lfoConfigs:trackFX:trackDelays:trackReverbs:masterFX:masterBusChain:sampleRate:)` and `renderStems(pattern:trackIndices:steps:repetitions:setups:lfoConfigs:)`, all without `sampleCache:`;
  - `SampleCache` with `streaming`, `renderAll(tracks:userParams:)`, `invalidate(track:userParams:resetDrift:)`, `invalidateDrift(track:userParams:)` and `waitUntilIdle()` only. Task 4 renames them.

- [ ] **Step 1: Write the failing test (Review Focus 2)**

Add to `PipelineTests`:

```swift
    @Test("A track whose engine does not stream is silent and leaves the others playing")
    func unstreamedTrackIsSilent() {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = CachedTestEngine()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[1].engine = PitchSweepDrum()
        pattern.tracks[1].steps[0] = true
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()
        #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_NONE))

        var only0 = pattern
        only0.tracks[1].steps[0] = false
        let silent = Self.renderMaster(pattern: only0, cache: cache, streaming: streaming, blocks: 2)
        #expect(silent.allSatisfy { $0 == 0 }, "an unstreamed engine plays nothing")

        streaming.reset()
        let both = Self.renderMaster(pattern: pattern, cache: cache, streaming: streaming, blocks: 2)
        #expect(both.map { abs($0) }.max()! > 0.001, "the streamed track still plays")
    }
```

Run `swift test --filter PipelineTests.unstreamedTrackIsSilent`. Expected: FAIL, because track 0 still plays its cached sample. The first `#expect` may already pass; the silence check fails.

- [ ] **Step 2: Remove the playback path**

- **`SequencerCallback.swift`.**
  - In pass 1, a track with `streamKind == 0` is skipped (`continue`) after the audibility and step checks. Everything from `let sample: SampleRef` to the end of the cached activation block goes. The streamed branch becomes the only one.
  - `chokeTrack` keeps only the streamed choke (`streaming.addChoke`).
  - Remove `renderVoices` and its call, and remove the `voicePool`, `sampleCache` and `fadeRamp` parameters.
  - Remove `tempBuf`, `panBufL` and `panBufR` if nothing else in the callback reads them (grep).
  - Keep `computeMixRamps`; the streamed render uses its ramps.
- **`SequencerPattern.swift`.** Remove `Voice` and `VoicePool`.
- **`SampleCache.swift`.**
  - Remove `SampleRef`; `hits`, `tonalHits`, `driftedHits` and `driftedTonalHits`; `hitSample` and `tonalHitSample`; `driftQueue` and `driftGeneration`; and `scheduleDrift`, `dropCachedSamples`, `renderHit`, `renderNote`, `orderedNotesForTrack` and `trimSilence`.
  - In `renderAll`, a track with `streamKind == 0` keeps only the generation bump and the `streaming?.clearTrack(index)` under the lock (ruling 8).
  - In `invalidate`, the non-streamed path becomes the same synchronous clear: bump the generation, and `clearTrack` under the lock. `invalidateDrift` forwards to `invalidate`.
  - `isReady` stays if anything reads it; grep, and remove it otherwise.
  - Update the type's doc comments to describe what it now does: it publishes calibrated setups, and the lock orders UI-thread publishes against queued jobs and is never taken on the audio thread.
- **`SequencerEngine.swift`.** Remove `voicePool`, `fadeRamp` (and the scratch buffers ruling 11 removes) and their arguments to `sequencerRender`. `start()` no longer resets a voice pool.
- **`AudioExporter.swift`.**
  - Remove `sampleCache:` from `render`, `renderWithFX` and `renderStems`, and remove the cached step loops and `mixStep`.
  - `render` and `renderWithFX` take every track's audio from `StreamedExport.renderTracks`. A track with no setup leaves its buffer at zero, so `renderWithFX` initialises zero buffers for every index, as it does now.
  - Update the doc comments.
- **`ExportView.swift`.** It keeps its cache reference only for `waitUntilIdle()` before rendering. Remove the `sampleCache:` arguments to `AudioExporter`.
- **`Constants.swift`.** Remove `silenceThreshold` and `trimFadeLength` if nothing else uses them (grep).

- [ ] **Step 3: Tests**

- Delete `SampleCacheDriftTests.swift` and every group B test from Task 2's table. Name each one in the report, with the streamed test that covers the same behaviour where one exists:
  - the streamed drift is covered by `StreamingIntegrationTests` "setup calibrates 21 notes, drifted values only with drift" and "setup fills aux for base and drifted params", and by Task 2's migrated stem B test;
  - a grooved trigger by "a grooved trigger beyond the block lands on the right absolute sample";
  - event overflow by "event queue drops extras instead of overflowing".
- In `StreamingIntegrationTests`, remove the expectations on `hitSample` / `tonalHitSample`, and keep the rest of each test.
- In `MixModulationTests`, keep the `computeMixRamps` test.
- Fix every call to the changed signatures (`sequencerRender`, `AudioExporter.*`, `renderMaster`, `MetallicStreamTests`, `SyncedLFOGridTests`, the benchmark).

- [ ] **Step 4: No lock on the audio thread**

```bash
grep -n "withLock\|OSAllocatedUnfairLock\|SampleCache\|sampleCache" Sources/GroovyBox/Sequencer/SequencerCallback.swift Sources/GroovyBox/Sequencer/StreamingVoices.swift
```

Expected: no output. Record the command and its empty output in the report.

- [ ] **Step 5: Run**

```bash
swift test --filter "PipelineTests|AudioExporterTests|StreamingIntegrationTests|StreamedExportTests|MixModulationTests|SyncedLFOGridTests|MetallicStreamTests|StreamedKitTests"
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark 2>&1 | tail -5
```

Expected: PASS, with `unstreamedTrackIsSilent` passing now. Record the benchmark max per case, compared with Task 2's run.

- [ ] **Step 6: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "refactor: remove cached sample playback; every engine streams"
```

---

### Task 4: Rename to StreamedSetupPublisher, drop "coming soon"

**Files:**
- Rename: `Sources/GroovyBox/Sequencer/SampleCache.swift` -> `StreamedSetupPublisher.swift`; `Tests/GroovyBoxTests/Support/CachedTestEngine.swift` -> `UnstreamedTestEngine.swift`
- Modify: every reference (`grep -rln "SampleCache\|sampleCache\|CachedTestEngine\|renderAll\|invalidateDrift" Sources Tests`), `Sources/GroovyBox/Views/Routing/ModTargetMenuModel.swift`, `Tests/GroovyBoxTests/ModTargetMenuModelTests.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Produces:
  - `final class StreamedSetupPublisher` with `var streaming: StreamingVoices?`, `func publishAll(tracks: [TrackState], userParams: [String: [String: Double]])`, `func invalidate(track: TrackState, userParams: [String: Double])` and `func waitUntilIdle()`;
  - `SequencerEngine.setupPublisher: StreamedSetupPublisher?`;
  - `ExportView(setupPublisher:)` in place of `sampleCache:`;
  - test fixture `UnstreamedTestEngine(tonal:)`, with names "UnstreamedTest" / "UnstreamedTestTonal".

- [ ] **Step 1: Write the failing test**

In `ModTargetMenuModelTests`, replace `soundSectionComingSoon` with:

```swift
    @Test("an engine without Sound params has no Sound section (ruling 9)")
    func noSoundSectionWithoutParams() {
        let engine = UnstreamedTestEngine()
        let menu = ModTargetMenuModel.SoundMenu(engineName: engine.name, params: nil)
        let sections = ModTargetMenuModel.sections(for: TrackFXUIState(), sound: menu)
        #expect(sections.first { $0.title == "Sound" } == nil)
        #expect(!sections.isEmpty, "the other groups are still offered")
    }
```

Run: `swift test --filter ModTargetMenuModelTests`. Expected: build failure (`UnstreamedTestEngine` undefined).

- [ ] **Step 2: Implement**

- `git mv` the two files, then rename the types:
  - `SampleCache` becomes `StreamedSetupPublisher`;
  - `CachedTestEngine` becomes `UnstreamedTestEngine`, with names "UnstreamedTest" / "UnstreamedTestTonal" and a doc comment saying it is the fixture for engines that do not stream (ruling 8).
- Rename the API:
  - `renderAll` becomes `publishAll`;
  - `invalidate(track:userParams:resetDrift:)` becomes `invalidate(track:userParams:)`;
  - remove `invalidateDrift`, and point its callers (`SequencerEngine`, the `PatternView` hook and its doc comment) at `invalidate`.
- Rename properties and parameters:
  - `sampleCache` becomes `setupPublisher`, in `SequencerEngine`, `ExportView`, `ContentView` and the tests;
  - local `cache` variables in tests become `publisher` where they name this type.
- `ModTargetMenuModel.sections`: in `case .sound`, if `sound.params` is nil, append no section; otherwise build the entries as now. Remove the "coming soon" string.
- Run `xcodegen generate`.

```bash
grep -rn "SampleCache\|sampleCache\|CachedTestEngine\|coming soon\|renderAll\|invalidateDrift\|resetDrift" Sources Tests docs/testing.md CLAUDE.md
```

Expected after this task: no hits in `Sources` or `Tests`. The docs are Task 5's.

- [ ] **Step 3: Run**

Run: `swift test --filter "ModTargetMenuModelTests|StreamingIntegrationTests|PipelineTests|SynthTargetTests"`
Expected: PASS.

- [ ] **Step 4: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "refactor: SampleCache becomes StreamedSetupPublisher"
```

---

### Task 5: Benchmark, docs, results

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, `CLAUDE.md`, `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `README.md` (only if it mentions the sample cache or the streamed engine list), `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`

- [ ] **Step 1: Benchmark**

- Add a QuindarTone case (6 tracks, 24 voices, FX on, 2 synth LFOs) to the benchmark's case list, the same way the other engines are listed.
- Run the benchmark three times in release:

```bash
for r in 1 2 3; do GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark 2>&1 | grep -E "max|%" ; done
```

- Record the max per case across the three runs. Quindar must be under 25%.
- FM4Op heavy was at the gate before this plan (24.5-26.8% on quiet runs, pre-existing, see TODO). Report its numbers; do not change FM4Op.

- [ ] **Step 2: Docs**

- **`CLAUDE.md`, "Audio pipeline":** replace the sentence about `SampleCache.renderAll` pre-rendering and `SampleRef` playback. The replacement: `StreamedSetupPublisher` calibrates and publishes each track's setup off-thread (`publishAll` at init, `invalidate` on knob and engine changes), and the callback triggers C++ voices only. Pass 2 becomes "streamed voice render (`gdsp_render`) into per-track accumulators".
- **`CLAUDE.md`, GroovyDSP section:** add QuindarTone to the streamed engine list, noting that it is unregistered and reached only by the CAPCOM easter egg.
- **`docs/engines/SYNTH_ENGINES.md`:** QuindarTone streams (engine 15), with its structural `tone_duration`, the noise streams and the fidelity worst case.
- **`TODO.md`:**
  - mark the two "After B5" items done (date 2026-10-16, branch `chore/post-b5-cleanup`), noting that the Swift engines stay as oracles;
  - remove or reword any other item that names `SampleCache`, `SampleRef` or the cached path (grep).
- **`docs/testing.md`:** drop `SampleCacheDriftTests`; add `QuindarStreamTests`; note `UnstreamedTestEngine` and `TestEngines`.
- **The spec:** a "Post-B5 cleanup results" section after the B5 results. It holds:
  - rulings 1-11 of this plan;
  - any rulings made during implementation;
  - the Quindar fidelity worst case, and its sweep table summary;
  - the benchmark numbers;
  - the deleted tests with their covering tests.

- [ ] **Step 3: Release build and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Release build 2>&1 | tail -2
git add -A
git commit -m "docs: post-B5 cleanup results, Quindar benchmark"
```

---

## Manual checks for the user (after merge-ready)

1. **Play the default kit and a busy session.** They should sound as before (all engines were already live).
2. **Rename a track to CAPCOM.** You should hear the Apollo beep on its steps. Its knobs (tone, noise, hum, filters) should take LFOs, but Duration should not.
3. **Turn knobs and switch engines while playing:** no dropouts, and new hits pick up the change.
4. **Multi-stem tracks (Phase / Polyrhythm) with timbre drift:** stem B still sounds different from stem A.
5. **Export a WAV:** mix, stems, and with FX. It should match playback.
6. **The LFO window's target menu** for every engine shows the Sound section, and no "coming soon" entry appears anywhere.
