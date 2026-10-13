# Real-time voices B2 (foundation + percussion) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make GroovyDSP host any engine, then stream PitchSweepDrum, DualOscNoise, MetallicPartials and LayeredTransient live so every continuous Sound knob of the four default-kit percussion engines can take an LFO inside a hit.

**Architecture:** B1's voice pool stops being Waveguide-only: an engine table describes each engine's slots and kind, every voice slot holds one voice struct per engine (`VoiceSet`) and dispatch is a `switch` on the engine id. Whole-buffer steps of the Swift engines (pink-noise normalisation, a band-pass run twice, a fade tied to the buffer end) are precomputed off the audio thread by a per-engine `prepare` into an `aux[16]` array carried in the track setup. Swift engines draw noise from `VoiceRng`, a bit-exact mirror of the C++ `Rng`, so each port is checked sample for sample against its Swift render.

**Tech Stack:** C++20 (GroovyDSP, `[[clang::nonblocking]]`), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md` (builds on `docs/plans/2026-10-12-realtime-voices-b1-design.md`).

## Global Constraints

- C++ flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects`, plus `-ffp-contract=off` from Task 1. Every audio-thread function is `GDSP_NONBLOCKING`, repeated on out-of-line definitions. Setup functions (create, destroy, publish, calibrate, prepare, render_hit, reset) are unmarked and never run on the audio thread.
- No allocation, locks, ObjC bridging, virtual calls or function pointers on the audio thread. All storage is allocated in `gdsp_create`.
- Normalise before saturation: the calibrated per-note gain is applied exactly where Swift calls `normalize`.
- Engine ids are append-only: `GDSP_ENGINE_WAVEGUIDE = 1`, `GDSP_ENGINE_PITCHSWEEP = 2`, `GDSP_ENGINE_DUALOSC = 3`, `GDSP_ENGINE_METALLIC = 4`, `GDSP_ENGINE_LAYERED = 5`.
- Every streamed trigger and every calibration uses seed `0x5EED`.
- Fidelity bound per engine: RMS error <= -60 dB and peak within 0.1 dB against the seeded Swift render. A per-engine looser bound only by a recorded ruling with the measured value.
- CPU gate: whole callback max < 25% of the 512-frame budget (11.61 ms), release, 6 tracks of one engine, 24 voices, FX on, 2 synth LFOs.
- `GroovyDSP` handle size < 4 MB (`static_assert`).
- New C++ files need `xcodegen generate` and the regenerated `GroovyBox.xcodeproj` committed.
- "Polytope" in UI text, "GroovyBox" in code. Never change the bundle id, session folder or `.groovy` extension.
- No emojis. Commit prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:` (first line < 70 chars), ending with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- Work on branch `feat/realtime-voices-b2`. Never push. Never touch the upstream remote.
- Test commands: `swift build`, `swift test --filter <Suite>`, full `swift test` before each commit. Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Debug build` (and `Release` in Task 8).

## Rulings made while planning (copied into the spec in Task 8)

1. **`VoiceSet` instead of a tagged union.** Each of the 32 voice slots holds one voice struct per engine, and the slot's `engine` field picks one. This avoids union active-member rules and placement new on the audio thread. Memory is 32 x the sum of the voice sizes (Waveguide dominates, about 34 KB), kept under 4 MB by a `static_assert`.
2. **Structural params.** A param whose only effect is the layout of the hit (LayeredTransient `body_layers`, `body_spread`, `air_start`) is read from the base params at trigger and is **not an LFO target** (`SlotInfo.target = false`). A param with a structural part and a live part (MetallicPartials `decay` sets the hit length n and the envelopes; DualOscNoise `body_decay` sets the body cut and its envelope; LayeredTransient `air_decay` sets the air length and its envelopes; PitchSweepDrum `body_freq` sets the membrane pitch and the body sweep) takes the structural part from the base params at trigger and modulates only the live part. This narrows the spec's "every continuous param reads its live value each block".
3. **Whole-buffer steps found in the B2 engines** (the spec's "no hidden look-ahead" rule):
   - The Swift `pinkNoise` normalises each pink buffer by its own peak.
   - LayeredTransient runs its tone band-pass twice over one buffer with the filter state carried from pass 1 into pass 2.
   - PitchSweepDrum fades the last 50 ms of the buffer.

   **Resolution.** A per-engine `prepare(cont, disc, seed, sr, aux)` runs off the audio thread for each published setup, with seed `0x5EED` and the base params. It writes up to 16 floats (pink peaks, the band-pass end state) into `GDSPTrackSetup.aux` / `auxDrifted`. Percussion hit length is fixed at `int(sr) / 2` (22050), which is the cache's render length. These changes bump the ABI to 2.
4. **Numeric mirroring.**
   - Where Swift accumulates in `Float`, C++ accumulates in `float` with the same expression order.
   - Where Swift uses an absolute-time formula with a modulatable frequency, C++ uses a `double` phase accumulator.
   - Where the frequency is a constant, C++ uses Swift's float formula verbatim.
   - Modulatable envelopes use a `double` recurrence (`DecayEnv`). Constant envelopes use Swift's float formula.
   - C++ uses Swift's `Float.pi` (`0x40490FDA`, rounded toward zero), not `float(M_PI)`.
   - C++ compiles with `-ffp-contract=off`, so `a * b + c` is not fused (Swift never fuses).
5. **`streamKind` stays a per-engine constant** (audio-thread safe, like B1's `fallbackNoteIndex`). A test pins every engine's constant to the registry. The spec's "derived from the registry" is satisfied by that test, not by a runtime lookup.
6. **Click-test mutant switch.** It is a per-handle debug switch, `gdsp_debug_set_smoothing(h, 0)`, which turns off the per-sample param ramp. Each sweep test measures shipped and mutant output in the same run, so it proves its own bound. Rule for k per slot:
   - If mutant / shipped >= 2: k = sqrt(shipped x mutant), and the test also asserts mutant >= k.
   - Otherwise: k = 2.5 x shipped, a sanity bound, and the slot is listed as not provable.
7. **Cache-mechanics tests move to a test-only cached engine** (Task 3) before the default kit streams, so cache-path coverage stays alive while kick, snare, hats and clap move to the stream.
8. **`LayeredTransient.renderForTesting(seed:)` keeps its signature** and routes to the `VoiceRng`-seeded render (spec B2 row). `SplitMix64` and `TimbreDrift` are unchanged (spec section 1).
9. **The unseeded production `render` of the four engines** draws a random `UInt32` seed through `VoiceRng`: statistically the same noise. After this batch they no longer feed playback.
10. **Parameter sanitising also happens in C++.** At trigger, on the per-block base refresh, and in `calibrate` / `render_hit`, each continuous param is clamped to its slot range, and NaN becomes the slot's lower bound. Before, only the Swift `gdspParams` did this; the spec's hostile-param rule now holds at the C boundary too.

## Review Focus

1. **Closed hat chokes a ringing open hat when both are streamed.** Today the default kit's hihat and openhat both run MetallicPartials. Expect the open hat to fade over 180 samples on the hihat trigger. Test in Task 6.
2. **Hostile preset values.** A preset with NaN, `1e30`, `tone_partials` 0 or 99, or `body_layers` 100 must give finite, clamped output with no trap. Tests in Task 1 (generic) and in each engine task.
3. **Engine switch while a voice rings.** If a track switches between two streamed engines (kick to DualOscNoise), the ringing voice finishes with its own engine and params, and new triggers use the new one. Test in Task 4.
4. **Old binding to a structural param.** A binding to `body_layers` resolves to slot -1 (inactive). It never crashes, and the knob is not assignable. Test in Task 7.
5. **Five busy streamed kit tracks.** They overflow 24 voices: steals fade, the output stays finite, and live voices never exceed 24. Test in Task 8.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyDSP/DSPCore.h` (modify) | Shared primitives: `SlotInfo` (moved, + `target`), `kSwiftPi`, `streamRng`, `Pink`, `pinkPeak`, `DecayEnv`, `expEnvAt`, `Smoother`, `VoiceInit`, `saturateAsym`, `waveFold`, `Biquad::setLowpass`. |
| `Sources/GroovyDSP/EngineTable.h` / `.cpp` (create) | `EngineInfo` per engine id, `engineInfo(id)`, `hitLength`, `sanitizeParams`. |
| `Sources/GroovyDSP/Voices.h` / `.cpp` (create) | `VoiceSet` and the trigger / render / pre-saturation / prepare dispatch switches. |
| `Sources/GroovyDSP/PitchSweepDrum.h/.cpp`, `DualOscNoise.h/.cpp`, `MetallicPartials.h/.cpp`, `LayeredTransient.h/.cpp` (create) | One streamed voice each. |
| `Sources/GroovyDSP/Engines.cpp` (modify) | Table-driven C API (slots, calibrate, prepare, render_hit). |
| `Sources/GroovyDSP/VoicePool.h/.cpp` (modify) | Generic over engines via `VoiceSet` and `EngineInfo`. |
| `Sources/GroovyDSP/include/GroovyDSP.h` (modify) | New ids, `GDSP_AUX_SLOTS`, setup `aux`, `gdsp_prepare`, `gdsp_slot_is_target`, debug hooks. ABI 2. |
| `Sources/GroovyBox/DSP/VoiceRng.swift` (create) | Swift mirror of `gdsp::Rng`. |
| `Sources/GroovyBox/DSP/DSPNoise.swift`, `DSPKarplus.swift` (modify) | `VoiceRng` overloads. |
| `Sources/GroovyBox/SynthEngines/SynthEngine.swift` (modify) | Seeded `render(...seed:)` requirement with a default. |
| `Sources/GroovyBox/SynthEngines/StreamedEngines.swift` (modify) | Registry, `targetKeys`, `isTarget`, aux and percussion calibration in `setup`. |
| `Sources/GroovyBox/Views/SoundEditor.swift`, `Views/Routing/LFODetailView.swift` (modify) | Structural knobs are not assignable or listed. |
| Four engine `.swift` files (modify) | Seeded render, `streamKind`. |
| `Tests/GroovyBoxTests/Support/StreamedFidelity.swift`, `Support/StreamedSweep.swift`, `Support/CachedTestEngine.swift` (create) | Shared harnesses. |
| `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`, `VoiceRngTests.swift`, `PitchSweepStreamTests.swift`, `DualOscStreamTests.swift`, `MetallicStreamTests.swift`, `LayeredStreamTests.swift`, `StreamedKitTests.swift` (create) | Tests. |

---

### Task 1: C++ foundation (engine table, VoiceSet, prepare/aux, sanitising)

Waveguide moves onto the generic machinery with no audible change. No new engine yet.

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/DSPCore.h`, `Sources/GroovyDSP/Waveguide.h`, `Sources/GroovyDSP/Engines.cpp`, `Sources/GroovyDSP/VoicePool.h`, `Sources/GroovyDSP/VoicePool.cpp`, `Sources/GroovyDSP/GroovyDSP.cpp`, `Package.swift`, `project.yml`, `GroovyBox.xcodeproj`
- Create: `Sources/GroovyDSP/EngineTable.h`, `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`
- Test: `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`

**Interfaces:**
- Consumes: B1's `gdsp::WaveguideVoice` (`trigger(cont, excite, pitch, gain, seed, sr)`, `renderBlock(live, pitchMod, detuneMod, out, frames)`, `renderPreSaturation(live, out, frames)`), `gdsp::Rng`, `gdsp::Biquad`, `gdsp::modulated`.
- Produces (C API):
  - `gdsp_abi_version() == 2`
  - `GDSP_AUX_SLOTS = 16`; `GDSPTrackSetup.aux[16]` and `auxDrifted[16]`
  - `int32_t gdsp_prepare(int32_t engine, const GDSPParams *p, uint32_t seed, int32_t sampleRate, float *aux)`, which returns 0 for an unknown engine
  - `int32_t gdsp_slot_is_target(int32_t engine, int32_t slot)`
  - `void gdsp_debug_set_smoothing(GDSPHandle *h, int32_t on)`
  - `void gdsp_debug_rng(uint32_t seed, int32_t stream, int32_t count, float *out)`
  - `float gdsp_debug_pink_peak(uint32_t seed, int32_t stream, int32_t count)`
  - ids 2...5 declared
- Produces (C++):
  - `gdsp::SlotInfo{key, lo, hi, curve, target}`, `gdsp::VoiceInit`, `gdsp::Smoother`, `gdsp::DecayEnv`, `gdsp::Pink`, `gdsp::pinkPeak`, `gdsp::streamRng`, `gdsp::expEnvAt`, `gdsp::saturateAsym`, `gdsp::waveFold`, `gdsp::kSwiftPi`, `Biquad::setLowpass`
  - `gdsp::EngineInfo`, `gdsp::engineInfo(int32_t)`, `gdsp::hitLength(const EngineInfo&, float sr)`, `gdsp::sanitizeParams`
  - `gdsp::VoiceSet` with `voiceTrigger`, `voiceRender`, `voicePreSaturation`, `voicePrepare`

- [ ] **Step 1: Write the failing foundation tests**

Create `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("GroovyDSP foundation")
struct GroovyDSPFoundationTests {

    @Test("ABI is 2 and the setup carries aux arrays")
    func abi() {
        #expect(gdsp_abi_version() == 2)
        #expect(Int(GDSP_AUX_SLOTS) == 16)
        var s = GDSPTrackSetup()
        #expect(MemoryLayout.size(ofValue: s.aux) == 16 * MemoryLayout<Float>.size)
        #expect(MemoryLayout.size(ofValue: s.auxDrifted) == 16 * MemoryLayout<Float>.size)
        s.engine = 0
    }

    @Test("unknown engines have no slots, no prepare, no hit")
    func unknownEngine() {
        for e: Int32 in [0, 99, -1] {
            #expect(gdsp_slot_count(e) == 0)
            #expect(gdsp_slot_is_target(e, 0) == 0)
            var p = GDSPParams()
            var aux = [Float](repeating: 0, count: 16)
            #expect(gdsp_prepare(e, &p, 0x5EED, 44100, &aux) == 0)
            var out = [Float](repeating: 0, count: 64)
            #expect(gdsp_render_hit(e, &p, 0, 1, 0x5EED, 44100, &out, 64) == 0)
        }
    }

    @Test("every Waveguide slot is an LFO target")
    func waveguideTargets() {
        let e = Int32(GDSP_ENGINE_WAVEGUIDE)
        for s in 0..<gdsp_slot_count(e) { #expect(gdsp_slot_is_target(e, s) == 1) }
        #expect(gdsp_slot_is_target(e, gdsp_slot_count(e)) == 0)
    }

    @Test("hostile Waveguide params render finite")
    func hostileWaveguide() {
        let e = Int32(GDSP_ENGINE_WAVEGUIDE)
        for bad: Float in [.nan, .infinity, -.infinity, 1e30, -1e30] {
            for slot in 0..<Int(gdsp_slot_count(e)) {
                var p = StreamedEngines.gdspParams(engine: WaveguideEngine(),
                                                   params: WaveguideEngine().defaultParams)
                withUnsafeMutableBytes(of: &p.cont) { $0.bindMemory(to: Float.self)[slot] = bad }
                let g = gdsp_calibrate(e, &p, 110, 44100)
                #expect(g.isFinite)
                var out = [Float](repeating: 0, count: 4096)
                _ = gdsp_render_hit(e, &p, 110, g, 0x5EED, 44100, &out, 4096)
                #expect(out.allSatisfy { $0.isFinite }, "slot \(slot) value \(bad)")
            }
        }
    }

    @Test("debug RNG stream 0 equals the plain seed; other streams differ")
    func rngStreams() {
        var a = [Float](repeating: 0, count: 8), b = a
        gdsp_debug_rng(7, 0, 8, &a)
        gdsp_debug_rng(7, 1, 8, &b)
        #expect(a != b)
        #expect(a.allSatisfy { $0 >= -1 && $0 <= 1 })
        #expect(gdsp_debug_pink_peak(7, 0, 1000) > 0)
    }

    @Test("smoothing switch is per handle")
    func smoothingSwitch() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        gdsp_debug_set_smoothing(h, 0)
        gdsp_debug_set_smoothing(h, 1)
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `swift build --build-tests 2>&1 | tail -5`
Expected: compile errors (`GDSP_AUX_SLOTS`, `gdsp_prepare`, `gdsp_slot_is_target`, `gdsp_debug_*` unknown).

- [ ] **Step 3: Extend the C header**

In `Sources/GroovyDSP/include/GroovyDSP.h`:

```c
enum { GDSP_SYNTH_SLOTS = 32, GDSP_AUX_SLOTS = 16 };
enum { GDSP_ENGINE_NONE = 0, GDSP_ENGINE_WAVEGUIDE = 1, GDSP_ENGINE_PITCHSWEEP = 2,
       GDSP_ENGINE_DUALOSC = 3, GDSP_ENGINE_METALLIC = 4, GDSP_ENGINE_LAYERED = 5 };
```

Replace the `GDSPTrackSetup` struct with:

```c
typedef struct {
    int32_t engine;                 /* GDSP_ENGINE_*; NONE ignores triggers */
    GDSPParams base;                /* single / stem A */
    GDSPParams drifted;             /* stem B (== base when no drift) */
    float noteHz[21];
    float gain[21];                 /* calibration per note; percussion: all equal */
    float gainDrifted[21];
    float aux[16];                  /* gdsp_prepare(base) */
    float auxDrifted[16];           /* gdsp_prepare(drifted) */
} GDSPTrackSetup;
```

Add after `gdsp_engine_is_tonal`:

```c
/* 1 when the slot may take an LFO; 0 for structural slots (read at trigger
   from the base params only) and for out-of-range engine / slot. */
int32_t gdsp_slot_is_target(int32_t engine, int32_t slot);

/* Off the audio thread. Fills aux[GDSP_AUX_SLOTS] with the engine's
   whole-buffer constants for these base params and seed (pink peaks,
   filter end states). Returns 1, or 0 for an unknown engine. */
int32_t gdsp_prepare(int32_t engine, const GDSPParams *params, uint32_t seed, int32_t sampleRate,
                     float *aux);
```

Add after the existing debug probes:

```c
/* Test-only. 0 turns off the per-sample param ramp of voices triggered
   afterwards (the click-test mutant); 1 restores it. Per handle. */
void gdsp_debug_set_smoothing(GDSPHandle *h, int32_t on);
/* Test-only. `count` bipolar draws of noise stream `stream` of `seed`. */
void gdsp_debug_rng(uint32_t seed, int32_t stream, int32_t count, float *out);
/* Test-only. The normalise divisor of `count` pink samples of a stream. */
float gdsp_debug_pink_peak(uint32_t seed, int32_t stream, int32_t count);
```

In `GroovyDSP.cpp`: `extern "C" int32_t gdsp_abi_version(void) { return 2; }`.

- [ ] **Step 4: Add the shared primitives to `DSPCore.h`**

Add `#include "GroovyDSP.h"` and `#include <bit>` at the top. Move `SlotInfo` here from `Waveguide.h` (delete it there) and add the rest inside `namespace gdsp` after `Rng`:

```cpp
/// Range, knob curve and LFO-target flag of one continuous slot. A slot
/// with target = false is structural: read from the base params at
/// trigger only, never modulated (plan ruling 2).
struct SlotInfo { const char *key; float lo; float hi; float curve; bool target = true; };

/// Swift's Float.pi, which is rounded toward zero (0x40490FDA). Ports use
/// it wherever the Swift engine writes Float.pi (plan ruling 4).
inline constexpr float kSwiftPi = std::bit_cast<float>(0x40490FDAu);

/// Independent noise stream k of a voice seed. Stream 0 equals Rng(seed).
inline Rng streamRng(uint32_t seed, int k) GDSP_NONBLOCKING {
    return Rng(uint64_t(seed) ^ (uint64_t(k) * 0x9E3779B97F4A7C15ull));
}

/// Paul Kellet pink filter with the Swift pinkNoise coefficients and
/// summation order. Unnormalised: callers divide by pinkPeak.
struct Pink {
    float b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0;
    float next(float white) GDSP_NONBLOCKING {
        b0 = 0.99886f * b0 + white * 0.0555179f;
        b1 = 0.99332f * b1 + white * 0.0750759f;
        b2 = 0.96900f * b2 + white * 0.1538520f;
        b3 = 0.86650f * b3 + white * 0.3104856f;
        b4 = 0.55000f * b4 + white * 0.5329522f;
        b5 = -0.7616f * b5 - white * 0.0168980f;
        float out = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362f;
        b6 = white * 0.115926f;
        return out;
    }
};

/// The divisor Swift's normalize() applies to `count` pink samples of
/// stream k: the peak magnitude, or 1 when it is <= 0.0001.
inline float pinkPeak(uint32_t seed, int k, int count) GDSP_NONBLOCKING {
    Rng r = streamRng(seed, k);
    Pink p;
    float peak = 0;
    for (int i = 0; i < count; ++i) { peak = std::fmax(peak, std::fabs(p.next(r.bipolar()))); }
    return peak > 0.0001f ? peak : 1.0f;
}

/// exp(-t / decay) as a double recurrence. Unmodulated it matches Swift's
/// expDecayEnvelope within float rounding; set() between samples changes
/// the rate without a jump in level.
struct DecayEnv {
    double value = 1, mul = 1;
    void set(float decay, float sr) GDSP_NONBLOCKING {
        float rate = -1.0f / (sr * std::fmax(decay, 0.0001f));
        mul = std::exp(double(rate));
    }
    float next() GDSP_NONBLOCKING { float v = float(value); value *= mul; return v; }
};

/// Swift's expDecayEnvelope value at sample i, verbatim (constant decays).
inline float expEnvAt(int i, float decay, float sr) GDSP_NONBLOCKING {
    float rate = -1.0f / (sr * std::fmax(decay, 0.0001f));
    return std::exp(float(i) * rate);
}

/// Per-sample linear ramp of every slot from last block's live value to
/// this block's (B1's ramp; tick() first, then read cur). Unmodulated, step
/// is exactly 0, so cur stays bit-equal to the base value.
struct Smoother {
    float prev[GDSP_SYNTH_SLOTS] = {};
    float step[GDSP_SYNTH_SLOTS] = {};
    float cur[GDSP_SYNTH_SLOTS] = {};
    int count = 0;
    bool has = false;
    bool enabled = true;
    void begin(const float *live, int n, int frames) GDSP_NONBLOCKING {
        count = n;
        if (!has || !enabled) { for (int s = 0; s < n; ++s) { prev[s] = live[s]; } has = true; }
        float inv = frames > 0 ? 1.0f / float(frames) : 0.0f;
        for (int s = 0; s < n; ++s) { step[s] = (live[s] - prev[s]) * inv; cur[s] = prev[s]; }
    }
    void tick() GDSP_NONBLOCKING { for (int s = 0; s < count; ++s) { cur[s] += step[s]; } }
    void end(const float *live) GDSP_NONBLOCKING { for (int s = 0; s < count; ++s) { prev[s] = live[s]; } }
};

/// Everything a voice needs at trigger.
struct VoiceInit {
    const float *cont = nullptr;     // sanitised base params, slot order
    const int32_t *disc = nullptr;   // discrete params
    const float *aux = nullptr;      // GDSP_AUX_SLOTS from prepare
    float noteHz = 0, gain = 1, sr = 44100;
    uint32_t seed = 0x5EED;
    int32_t hitLength = 22050;       // samples: sr/2 percussion, sr tonal
    bool smooth = true;              // false only for the click-test mutant
};

/// Per-sample port of Swift asymmetricSaturation(drive:, asymmetry:).
inline float saturateAsym(float s, float drive, float asym) GDSP_NONBLOCKING {
    float d = std::fmax(drive, 0.01f);
    float hardness = std::fmin(std::fmax((d - 1.5f) / 3.0f, 0.0f), 0.7f);
    float x = s >= 0 ? s * d * (1 + asym) : s * d * (1 - asym);
    float soft = std::tanh(x);
    float hard = std::fmax(-1.0f, std::fmin(1.0f, x));
    float y = soft * (1.0f - hardness) + hard * hardness;
    float denom = std::tanh(d) * (1.0f - hardness) + std::fmin(d, 1.0f) * hardness + 0.0001f;
    return y / denom;
}

/// Per-sample port of Swift waveFold(_:drive:).
inline float waveFold(float s, float drive) GDSP_NONBLOCKING {
    float v = s * drive;
    v = v < -2.0f ? -2.0f : (v > 2.0f ? 2.0f : v);
    if (std::fabs(v) > 1.0f) { v = v > 0 ? 2.0f - v : -2.0f - v; }
    return v;
}
```

In `Biquad`, replace `float(M_PI)` with `kSwiftPi` in both setters (move `kSwiftPi` above `Biquad`), and add:

```cpp
    void setLowpass(float cutoff, float sr, float q = 0.707f) GDSP_NONBLOCKING {
        float w0 = 2.0f * kSwiftPi * std::fmin(cutoff, sr * 0.49f) / sr;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f - cosw0) / 2.0f) / a0;
        b1 = (1.0f - cosw0) / a0;
        b2 = ((1.0f - cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }
```

- [ ] **Step 5: Engine table**

`Sources/GroovyDSP/EngineTable.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

/// One streamed engine (spec section 1, "Engine table").
struct EngineInfo {
    int32_t id;
    const SlotInfo *slots;
    int32_t slotCount;
    bool tonal;            // calibrate 21 notes; hit length sr
    int32_t pitchSlot;     // slot replaced by the note pitch, or -1
    int32_t detuneSlot;    // slot that also latches the fractional length, or -1
};

/// The table entry for `engine`, or nullptr (NONE / unknown / not ported).
const EngineInfo *engineInfo(int32_t engine) GDSP_NONBLOCKING;

/// Samples in one hit: the cache's render length.
inline int32_t hitLength(const EngineInfo &e, float sr) GDSP_NONBLOCKING {
    return e.tonal ? int32_t(sr) : int32_t(sr) / 2;
}

/// Clamp every slot to its range; NaN becomes the lower bound (ruling 10).
inline void sanitizeParams(const EngineInfo &e, const float *in, float *out) GDSP_NONBLOCKING {
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
        if (s >= e.slotCount) { out[s] = 0; continue; }
        float v = in[s], lo = e.slots[s].lo, hi = e.slots[s].hi;
        out[s] = v != v ? lo : (v < lo ? lo : (v > hi ? hi : v));
    }
}

} // namespace gdsp
```

`Sources/GroovyDSP/EngineTable.cpp`:

```cpp
#include "EngineTable.h"
#include "Waveguide.h"

namespace gdsp {

namespace {
constexpr EngineInfo kEngines[] = {
    {GDSP_ENGINE_WAVEGUIDE, kWaveguideSlots, WG_SLOT_COUNT, true, WG_PITCH, WG_DETUNE},
};
}

const EngineInfo *engineInfo(int32_t engine) GDSP_NONBLOCKING {
    for (const auto &e : kEngines) { if (e.id == engine) { return &e; } }
    return nullptr;
}

} // namespace gdsp
```

- [ ] **Step 6: VoiceSet and dispatch**

`Sources/GroovyDSP/Voices.h`:

```cpp
#pragma once
#include "EngineTable.h"
#include "Waveguide.h"

namespace gdsp {

/// One voice slot's storage: a voice of every engine; the pool's
/// VoiceSlot::engine says which one is live (plan ruling 1).
struct VoiceSet {
    WaveguideVoice wg;
};

void voiceTrigger(VoiceSet &v, int32_t engine, const VoiceInit &in) GDSP_NONBLOCKING;
/// Renders `frames` output samples; returns the block peak.
float voiceRender(VoiceSet &v, int32_t engine, const float *live, bool fractional,
                  float *out, int frames) GDSP_NONBLOCKING;
/// Calibration: the pre-saturation signal of the unmodulated hit.
void voicePreSaturation(VoiceSet &v, int32_t engine, const float *live, float *out,
                        int frames) GDSP_NONBLOCKING;
/// Off the audio thread. Returns false for an unknown engine.
bool voicePrepare(int32_t engine, const float *cont, const int32_t *disc, uint32_t seed,
                  float sr, float *aux);

} // namespace gdsp
```

`Sources/GroovyDSP/Voices.cpp`:

```cpp
#include "Voices.h"

namespace gdsp {

void voiceTrigger(VoiceSet &v, int32_t engine, const VoiceInit &in) GDSP_NONBLOCKING {
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE:
        v.wg.trigger(in.cont, in.disc[0], in.noteHz, in.gain, in.seed, in.sr);
        break;
    default: break;
    }
}

float voiceRender(VoiceSet &v, int32_t engine, const float *live, bool fractional,
                  float *out, int frames) GDSP_NONBLOCKING {
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE: return v.wg.renderBlock(live, fractional, fractional, out, frames);
    default:
        for (int i = 0; i < frames; ++i) { out[i] = 0; }
        return 0;
    }
}

void voicePreSaturation(VoiceSet &v, int32_t engine, const float *live, float *out,
                        int frames) GDSP_NONBLOCKING {
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE: v.wg.renderPreSaturation(live, out, frames); break;
    default: for (int i = 0; i < frames; ++i) { out[i] = 0; } break;
    }
}

bool voicePrepare(int32_t engine, const float *, const int32_t *, uint32_t, float, float *aux) {
    for (int k = 0; k < GDSP_AUX_SLOTS; ++k) { aux[k] = 1.0f; }
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE: return true;   // no whole-buffer constants
    default: return false;
    }
}

} // namespace gdsp
```

(Each engine task adds its member to `VoiceSet` and one `case` to each switch. Engine `prepare` functions write only their own aux slots; the rest stay 1.)

- [ ] **Step 7: Table-driven `Engines.cpp`**

Replace the file body:

```cpp
#include "GroovyDSP.h"
#include "Voices.h"
#include <memory>

namespace {
const gdsp::SlotInfo *slot(int32_t e, int32_t s) {
    auto info = gdsp::engineInfo(e);
    return info && s >= 0 && s < info->slotCount ? &info->slots[s] : nullptr;
}

/// Sanitised copy of the params plus prepared aux; false for unknown engines.
bool prepared(int32_t e, const GDSPParams *p, uint32_t seed, float sr, float *cont, float *aux) {
    auto info = gdsp::engineInfo(e);
    if (!info || !p) { return false; }
    gdsp::sanitizeParams(*info, p->cont, cont);
    return gdsp::voicePrepare(e, cont, p->disc, seed, sr, aux);
}
}

extern "C" int32_t gdsp_slot_count(int32_t e) { auto i = gdsp::engineInfo(e); return i ? i->slotCount : 0; }
extern "C" const char *gdsp_slot_key(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->key : ""; }
extern "C" float gdsp_slot_lower(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->lo : 0; }
extern "C" float gdsp_slot_upper(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->hi : 0; }
extern "C" float gdsp_slot_curve(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->curve : 1; }
extern "C" int32_t gdsp_slot_is_target(int32_t e, int32_t s) { auto p = slot(e, s); return p && p->target ? 1 : 0; }
extern "C" int32_t gdsp_engine_is_tonal(int32_t e) { auto i = gdsp::engineInfo(e); return i && i->tonal ? 1 : 0; }

extern "C" int32_t gdsp_prepare(int32_t e, const GDSPParams *p, uint32_t seed, int32_t sr, float *aux) {
    if (!aux) { return 0; }
    float cont[GDSP_SYNTH_SLOTS];
    return prepared(e, p, seed, float(sr), cont, aux) ? 1 : 0;
}

namespace {
/// Live params of an unmodulated hit: the base, with the note pitch.
void baseLive(const gdsp::EngineInfo &info, const float *cont, float noteHz, float *live) {
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { live[s] = cont[s]; }
    if (info.pitchSlot >= 0) { live[info.pitchSlot] = noteHz; }
}
}

extern "C" float gdsp_calibrate_seeded(int32_t e, const GDSPParams *p, float noteHz, int32_t sr,
                                       uint32_t seed) {
    float cont[GDSP_SYNTH_SLOTS], aux[GDSP_AUX_SLOTS], live[GDSP_SYNTH_SLOTS];
    if (!prepared(e, p, seed, float(sr), cont, aux)) { return 1; }
    auto info = gdsp::engineInfo(e);
    auto v = std::make_unique<gdsp::VoiceSet>();
    gdsp::VoiceInit in;
    in.cont = cont; in.disc = p->disc; in.aux = aux; in.noteHz = noteHz; in.gain = 1.0f;
    in.sr = float(sr); in.seed = seed; in.hitLength = gdsp::hitLength(*info, float(sr));
    gdsp::voiceTrigger(*v, e, in);
    int frames = in.hitLength;
    auto buf = std::make_unique<float[]>(size_t(frames));
    baseLive(*info, cont, noteHz, live);
    gdsp::voicePreSaturation(*v, e, live, buf.get(), frames);
    float peak = 0;
    for (int i = 0; i < frames; ++i) { peak = std::fmax(peak, std::fabs(buf[i])); }
    return peak > 0.0001f ? 1.0f / peak : 1.0f;
}

extern "C" float gdsp_calibrate(int32_t e, const GDSPParams *p, float noteHz, int32_t sr) {
    return gdsp_calibrate_seeded(e, p, noteHz, sr, 0x5EED);
}

extern "C" int32_t gdsp_render_hit(int32_t e, const GDSPParams *p, float noteHz, float gain,
                                   uint32_t seed, int32_t sr, float *out, int32_t frames) {
    float cont[GDSP_SYNTH_SLOTS], aux[GDSP_AUX_SLOTS], live[GDSP_SYNTH_SLOTS];
    if (!out || !prepared(e, p, seed, float(sr), cont, aux)) { return 0; }
    auto info = gdsp::engineInfo(e);
    auto v = std::make_unique<gdsp::VoiceSet>();
    gdsp::VoiceInit in;
    in.cont = cont; in.disc = p->disc; in.aux = aux; in.noteHz = noteHz; in.gain = gain;
    in.sr = float(sr); in.seed = seed; in.hitLength = gdsp::hitLength(*info, float(sr));
    gdsp::voiceTrigger(*v, e, in);
    baseLive(*info, cont, noteHz, live);
    int done = 0;
    while (done < frames) {
        int n = frames - done < 512 ? frames - done : 512;
        gdsp::voiceRender(*v, e, live, false, out + done, n);
        done += n;
    }
    return 1;
}

extern "C" void gdsp_debug_rng(uint32_t seed, int32_t stream, int32_t count, float *out) {
    if (!out) { return; }
    gdsp::Rng r = gdsp::streamRng(seed, stream);
    for (int i = 0; i < count; ++i) { out[i] = r.bipolar(); }
}

extern "C" float gdsp_debug_pink_peak(uint32_t seed, int32_t stream, int32_t count) {
    return gdsp::pinkPeak(seed, stream, count);
}
```

The B1 calibration rendered tonal 1 s and percussion 0.5 s; `hitLength` keeps exactly that.

- [ ] **Step 8: Make the pool generic**

In `VoicePool.h`, include `Voices.h` instead of `Waveguide.h`. In `VoiceSlot`:
- replace `float params[WG_SLOT_COUNT] = {};` with `float params[GDSP_SYNTH_SLOTS] = {};`
- add `float notePitch = 0;           // the voice's unmodulated note pitch`

In `GDSPHandle`, replace `gdsp::WaveguideVoice voices[GDSP_VOICE_SLOTS];` with `gdsp::VoiceSet voices[GDSP_VOICE_SLOTS];` and add `bool smoothing = true;`. After the struct add:

```cpp
static_assert(sizeof(GDSPHandle) < 4 * 1024 * 1024, "voice storage must stay under 4 MB (spec)");
```

In `VoicePool.cpp`:
- delete `kMaxLengthTonal`, `kMaxLengthPercussion`, `isTonal` and `kTriggerSeed`'s comment. Keep `kTriggerSeed = 0x5EED`.
- replace `handleTrigger` with:

```cpp
void handleTrigger(GDSPHandle *h, const GDSPEvent &e, int32_t frames) GDSP_NONBLOCKING {
    const GDSPTrackSetup &cur = h->tracks[e.track].cur;
    const gdsp::EngineInfo *info = gdsp::engineInfo(cur.engine);
    if (!info) { return; }                     // NONE / unknown ignores triggers
    const GDSPParams &params = e.stemB ? cur.drifted : cur.base;
    int ni = e.noteIndex < 0 ? 0 : (e.noteIndex >= GDSP_NOTE_COUNT ? GDSP_NOTE_COUNT - 1 : e.noteIndex);
    float cont[GDSP_SYNTH_SLOTS];
    gdsp::sanitizeParams(*info, params.cont, cont);
    float noteHz = e.noteIndex >= 0 ? cur.noteHz[ni]
                                    : (info->pitchSlot >= 0 ? cont[info->pitchSlot] : 0.0f);
    float gain = e.stemB ? cur.gainDrifted[ni] : cur.gain[ni];

    int i = pickSlot(h);
    auto &v = h->slots[i];
    gdsp::VoiceInit in;
    in.cont = cont; in.disc = params.disc; in.aux = e.stemB ? cur.auxDrifted : cur.aux;
    in.noteHz = noteHz; in.gain = gain; in.sr = h->sampleRate; in.seed = kTriggerSeed;
    in.hitLength = gdsp::hitLength(*info, h->sampleRate); in.smooth = h->smoothing;
    gdsp::voiceTrigger(h->voices[i], cur.engine, in);
    v.active = true;
    v.fading = false;
    v.fadeLen = v.fadeLeft = 0;
    v.stemB = e.stemB != 0;
    v.track = e.track;
    v.engine = cur.engine;
    v.age = ++h->ageCounter;
    v.silentRun = 0;
    v.samplesPlayed = 0;
    v.fractionalLength = false;
    v.maxLength = in.hitLength;
    v.startOffset = e.offset < 0 ? 0 : (e.offset >= frames ? frames - 1 : e.offset);
    v.panRole = e.panRole < 0 ? -1 : (e.panRole > 0 ? 1 : 0);
    v.pan = e.pan;
    v.velocity = e.velocity;
    v.trackGain = e.gain;
    v.notePitch = noteHz;
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { v.params[s] = cont[s]; }
}
```

- replace the head of `renderVoice` (up to and including the `bool detuneModulated` line) with:

```cpp
void renderVoice(GDSPHandle *h, int i, const double *row, const GDSPMixRamp *ramp,
                 int32_t frames) GDSP_NONBLOCKING {
    auto &v = h->slots[i];
    const GDSPTrackSetup &cur = h->tracks[v.track].cur;
    const gdsp::EngineInfo *info = gdsp::engineInfo(v.engine);
    if (!info) { v.active = false; return; }
    if (cur.engine == v.engine) {
        gdsp::sanitizeParams(*info, v.stemB ? cur.drifted.cont : cur.base.cont, v.params);
    }

    float live[GDSP_SYNTH_SLOTS];
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
        if (s >= info->slotCount) { live[s] = 0; continue; }
        const auto &si = info->slots[s];
        double off = row && si.target ? row[s] : 0.0;
        live[s] = gdsp::modulated(v.params[s], off, si.lo, si.hi, si.curve);
    }
    if (info->pitchSlot >= 0) {
        const auto &pi = info->slots[info->pitchSlot];
        live[info->pitchSlot] = gdsp::modulated(v.notePitch, row ? row[info->pitchSlot] : 0.0,
                                                pi.lo, pi.hi, pi.curve);
        // Latched per voice: once pitch or detune has been modulated, the
        // voice keeps the fractional length until it ends (B1).
        bool detune = info->detuneSlot >= 0 && row && row[info->detuneSlot] != 0;
        if (row && (row[info->pitchSlot] != 0 || detune)) { v.fractionalLength = true; }
    }
```

- replace the render call `float peak = n > 0 ? w.renderBlock(live, pitchModulated, detuneModulated, tmp + start, n) : 0;` with `float peak = n > 0 ? gdsp::voiceRender(h->voices[i], v.engine, live, v.fractionalLength, tmp + start, n) : 0;`, and delete the now-unused `auto &w`, `pitchModulated` and `detuneModulated` locals.
- `gdsp_debug_voice_length` returns `h->voices[voiceSlot].wg.length`.
- add:

```cpp
extern "C" void gdsp_debug_set_smoothing(GDSPHandle *h, int32_t on) {
    if (h) { h->smoothing = on != 0; }
}
```

- [ ] **Step 9: Waveguide smoothing switch**

`WaveguideVoice` has its own ramp (`prev` / `hasPrev`). It must honour the switch too, so that a B1 sweep could use the mutant. Add `bool smooth = true;` to `WaveguideVoice`, and leave `trigger`'s signature unchanged. In `voiceTrigger`'s Waveguide case, after `v.wg.trigger(...)`, set `v.wg.smooth = in.smooth;`. In `WaveguideVoice::renderBlock`, change the first line to:

```cpp
    if (!hasPrev || !smooth) { for (int s = 0; s < WG_SLOT_COUNT; ++s) prev[s] = live[s]; hasPrev = true; }
```

- [ ] **Step 10: Build flags and Xcode**

`Package.swift`: in GroovyDSP's `unsafeFlags`, add `"-ffp-contract=off"`. `project.yml`: set `OTHER_CPLUSPLUSFLAGS: "$(inherited) -Wfunction-effects -Werror=function-effects -ffp-contract=off"`. Run `xcodegen generate`.

- [ ] **Step 11: Run the tests**

Run: `swift test --filter "GroovyDSP foundation"`. Then run the B1 suites: `swift test --filter "Waveguide stream fidelity"`, `swift test --filter "Streaming voice pool"`, `swift test --filter StreamingIntegration`, `swift test --filter StreamedExport` and `swift test --filter Pipeline`.
Expected: all pass. B1's Waveguide fidelity must still reach <= -60 dB on the sine burst with `kSwiftPi` and `-ffp-contract=off`; record the before and after RMS error in the report. If it got worse, keep `-ffp-contract=off`, revert `Biquad` to `float(M_PI)`, and record that.

- [ ] **Step 12: Full suite, Xcode build, commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Debug build 2>&1 | tail -2
git add -A Sources/GroovyDSP Package.swift project.yml GroovyBox.xcodeproj Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift
git commit -m "refactor: engine table, VoiceSet and prepare/aux in GroovyDSP"
```

---

### Task 2: Swift foundation (VoiceRng, seeded helpers, registry, targets, harnesses)

**Files:**
- Create: `Sources/GroovyBox/DSP/VoiceRng.swift`, `Tests/GroovyBoxTests/VoiceRngTests.swift`, `Tests/GroovyBoxTests/Support/StreamedFidelity.swift`, `Tests/GroovyBoxTests/Support/StreamedSweep.swift`
- Modify: `Sources/GroovyBox/DSP/DSPNoise.swift`, `Sources/GroovyBox/DSP/DSPKarplus.swift`, `Sources/GroovyBox/SynthEngines/SynthEngine.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `Sources/GroovyBox/SynthEngines/WaveguideEngine.swift`, `Sources/GroovyBox/Views/SoundEditor.swift`, `Sources/GroovyBox/Views/Routing/LFODetailView.swift`, `Tests/GroovyBoxTests/StreamingIntegrationTests.swift`

**Interfaces:**
- Consumes (Task 1): `gdsp_debug_rng`, `gdsp_debug_pink_peak`, `gdsp_prepare`, `gdsp_slot_is_target`, `gdsp_debug_set_smoothing`, `GDSPTrackSetup.aux/auxDrifted`.
- Produces:
  - `struct VoiceRng { init(seed: UInt64); static func stream(_ seed: UInt32, _ k: Int) -> VoiceRng; mutating func next() -> UInt64; mutating func bipolar() -> Float }`
  - `whiteNoise(into:count:rng:)`, `whiteNoise(sampleCount:rng:)`, `pinkNoise(into:count:rng:)`, `pinkNoise(sampleCount:rng:)`
  - `karplusStrong(frequency:sampleCount:sampleRate:feedback:brightness:loopDrive:rng:)`
  - `SynthEngine.render(sampleCount:sampleRate:params:seed:)`, a protocol requirement with a default that ignores the seed
  - `StreamedEngines.Entry { name, kind, discreteKeys }`, `StreamedEngines.registry`, `StreamedEngines.entry(kind:)`, `StreamedEngines.targetKeys(for:)`, and `StreamedEngines.isTarget(_ key:, engine:)`
  - `setup` fills `aux` / `auxDrifted` and calibrates percussion once
  - Test support: `StreamedFidelity` and `StreamedSweep` (below)

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/VoiceRngTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("VoiceRng mirrors gdsp::Rng")
struct VoiceRngTests {

    @Test("first 10,000 bipolar draws equal the C++ stream", arguments: [UInt32(1), 0x5EED, 0xFFFF_FFFF])
    func matchesCpp(seed: UInt32) {
        for k in [0, 1, 19] {
            var c = [Float](repeating: 0, count: 10_000)
            gdsp_debug_rng(seed, Int32(k), 10_000, &c)
            var r = VoiceRng.stream(seed, k)
            for i in 0..<10_000 { #expect(r.bipolar() == c[i], "seed \(seed) stream \(k) draw \(i)") }
        }
    }

    @Test("seeded pink normalises by the same peak as C++")
    func pinkPeak() {
        for (k, n) in [(0, 970), (1, 22050), (17, 2646)] {
            var r = VoiceRng.stream(0x5EED, k)
            var raw = [Float](repeating: 0, count: n)
            // Unnormalised Kellet filter, as pinkNoise runs it before normalize.
            var b = [Float](repeating: 0, count: 7)
            for i in 0..<n {
                let w = r.bipolar()
                b[0] = 0.99886 * b[0] + w * 0.0555179; b[1] = 0.99332 * b[1] + w * 0.0750759
                b[2] = 0.96900 * b[2] + w * 0.1538520; b[3] = 0.86650 * b[3] + w * 0.3104856
                b[4] = 0.55000 * b[4] + w * 0.5329522; b[5] = -0.7616 * b[5] - w * 0.0168980
                raw[i] = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * 0.5362
                b[6] = w * 0.115926
            }
            let peak = raw.map { abs($0) }.max()!
            #expect(gdsp_debug_pink_peak(0x5EED, Int32(k), Int32(n)) == peak)
            var r2 = VoiceRng.stream(0x5EED, k)
            let norm = pinkNoise(sampleCount: n, rng: &r2)
            #expect(norm.map { abs($0) }.max()! == 1)
        }
    }

    @Test("Float.pi is the rounded-toward-zero value C++ mirrors")
    func swiftPi() { #expect(Float.pi.bitPattern == 0x40490FDA) }
}
```

Append to `Tests/GroovyBoxTests/StreamingIntegrationTests.swift`, and delete the old `"Waveguide is streamed, other engines are not"` test (it assumed only Waveguide streams):

```swift
    @Test("every engine's streamKind matches the registry")
    func streamKindMatchesRegistry() {
        for e in SynthEngines.all {
            let expected = StreamedEngines.registry.first { $0.name == e.name }?.kind ?? 0
            #expect(e.streamKind == expected, "\(e.name)")
        }
        let kinds = StreamedEngines.registry.map(\.kind)
        #expect(Set(kinds).count == kinds.count)
        for entry in StreamedEngines.registry {
            #expect(gdsp_slot_count(entry.kind) > 0, "\(entry.name) has a C++ table entry")
        }
    }

    @Test("targetKeys drops structural slots; isTarget agrees")
    func targetKeys() {
        let wg = WaveguideEngine()
        #expect(StreamedEngines.targetKeys(for: wg) == StreamedEngines.slotKeys(for: wg))
        #expect(StreamedEngines.isTarget("wg_pitch", engine: wg))
        #expect(!StreamedEngines.isTarget("wg_excite", engine: wg))
        #expect(StreamedEngines.targetKeys(for: FM2OpEngine()) == nil)
    }

    @Test("setup fills aux for base and drifted params")
    func setupAux() {
        let s = StreamedEngines.setup(engine: WaveguideEngine(),
                                      params: WaveguideEngine().defaultParams,
                                      drift: 0, trackName: "bass")
        let aux = withUnsafeBytes(of: s.aux) { Array($0.bindMemory(to: Float.self)) }
        let auxD = withUnsafeBytes(of: s.auxDrifted) { Array($0.bindMemory(to: Float.self)) }
        #expect(aux == [Float](repeating: 1, count: 16))   // Waveguide has no aux constants
        #expect(aux == auxD)
    }
```

`Tests/GroovyBoxTests/Support/StreamedFidelity.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Shared fidelity harness for streamed ports (B2-B5 spec, section 4):
/// streamed C++ hit vs the seeded Swift render, same params and seed.
enum StreamedFidelity {
    static let sr = 44100
    static let seed: UInt32 = 0x5EED

    static func hitLength(_ e: any SynthEngine) -> Int { e.isTonal ? sr : sr / 2 }

    static func streamed(_ e: any SynthEngine, _ p: [String: Double], hz: Float = 0) -> [Float] {
        var gp = StreamedEngines.gdspParams(engine: e, params: p)
        let gain = gdsp_calibrate_seeded(e.streamKind, &gp, hz, Int32(sr), seed)
        let n = hitLength(e)
        var out = [Float](repeating: 0, count: n)
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(e.streamKind, &gp, hz, gain, seed, Int32(sr), b.baseAddress!, Int32(n))
        }
        return out
    }

    static func reference(_ e: any SynthEngine, _ p: [String: Double], hz: Double? = nil) -> [Float] {
        var q = p
        if let hz { q["note_hz"] = hz }
        return e.render(sampleCount: hitLength(e), sampleRate: sr, params: q, seed: seed)
    }

    static func peak(_ x: [Float]) -> Float { x.map { abs($0) }.max() ?? 0 }

    static func relRMSdB(_ ref: [Float], _ got: [Float]) -> Float {
        var e: Double = 0, r: Double = 0
        for i in 0..<min(ref.count, got.count) {
            let d = Double(ref[i] - got[i]); e += d * d; r += Double(ref[i]) * Double(ref[i])
        }
        return Float(10 * log10(max(e, 1e-30) / max(r, 1e-30)))
    }

    /// Continuous keys: the engine's ranges minus its discrete params.
    static func continuousKeys(_ e: any SynthEngine) -> [String] {
        e.paramRanges.keys.filter { e.discreteParams[$0] == nil }.sorted()
    }

    /// Spec cases: defaults; each continuous key at min then max; two fixed
    /// random points; every value of each discrete param.
    static func cases(_ e: any SynthEngine) -> [(name: String, params: [String: Double])] {
        var out: [(String, [String: Double])] = [("defaults", e.defaultParams)]
        for k in continuousKeys(e) {
            let r = e.paramRanges[k]!
            var lo = e.defaultParams; lo[k] = r.lowerBound; out.append(("\(k) min", lo))
            var hi = e.defaultParams; hi[k] = r.upperBound; out.append(("\(k) max", hi))
        }
        for s in [UInt64(1), 2] {
            var rng = SplitMix64(seed: s)
            var p = e.defaultParams
            for k in continuousKeys(e) {
                let r = e.paramRanges[k]!
                p[k] = r.lowerBound + Double.random(in: 0...1, using: &rng) * (r.upperBound - r.lowerBound)
            }
            out.append(("random \(s)", p))
        }
        for (k, _) in e.discreteParams.sorted(by: { $0.key < $1.key }) {
            let r = e.paramRanges[k]!
            for v in Int(r.lowerBound)...Int(r.upperBound) {
                var p = e.defaultParams; p[k] = Double(v); out.append(("\(k)=\(v)", p))
            }
        }
        return out
    }

    /// Asserts the spec bound for one case.
    static func check(_ e: any SynthEngine, _ name: String, _ p: [String: Double], hz: Double? = nil) {
        let ref = reference(e, p, hz: hz)
        let got = streamed(e, p, hz: Float(hz ?? 0))
        let err = relRMSdB(ref, got)
        #expect(err <= -60, "\(e.name) \(name): rms err \(err) dB")
        let pr = peak(ref), pg = peak(got)
        if pr > 1e-6 {
            #expect(abs(20 * log10(pg / pr)) <= 0.1, "\(e.name) \(name): peak \(pg) vs \(pr)")
        }
    }
}
```

`Tests/GroovyBoxTests/Support/StreamedSweep.swift`:

```swift
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Click harness (B1 method, plan ruling 6). One hit every 0.25 s, with a
/// 4 Hz full-depth sine on one slot's offsets, for 3 s of 512-frame blocks.
/// It returns the worst curvature-spike ratio after `cut` samples of each
/// trigger, with smoothing on (shipped) and off (mutant).
enum StreamedSweep {
    static func ratio(_ e: any SynthEngine, params: [String: Double]? = nil, slot: Int,
                      cut: Int, smooth: Bool, note: Int32 = -1) -> Float {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        gdsp_debug_set_smoothing(h, smooth ? 1 : 0)
        var s = StreamedEngines.setup(engine: e, params: params ?? e.defaultParams,
                                      drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        var out: [Float] = []
        var triggers: [Int] = []
        var next = 0
        for b in 0..<(3 * 44100 / 512) {
            let start = b * 512
            offsets[slot] = sin(2 * .pi * 4 * Double(start) / 44100)
            var ev: [GDSPEvent] = []
            if next < start + 512 {
                ev.append(GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: Int32(next - start),
                                    noteIndex: note, velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0))
                triggers.append(next)
                next += 11025
            }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), ob.baseAddress,
                                Int32(GDSP_SYNTH_SLOTS), nil, 512)
                }
            }
            out += Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        }
        precondition(out.allSatisfy { $0.isFinite })
        var worst: Float = 0
        let bounds = triggers + [out.count]
        for i in 0..<triggers.count where bounds[i] + cut < bounds[i + 1] {
            worst = max(worst, maxCurvatureSpikeRatio(Array(out[(bounds[i] + cut)..<bounds[i + 1]])))
        }
        return worst
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `swift build --build-tests 2>&1 | tail -5`
Expected: compile errors (`VoiceRng`, `pinkNoise(sampleCount:rng:)`, `render(...seed:)`, `registry`, `targetKeys`, `isTarget` unknown).

- [ ] **Step 3: VoiceRng**

`Sources/GroovyBox/DSP/VoiceRng.swift`:

```swift
/// Seedable noise source that mirrors GroovyDSP's `gdsp::Rng` bit for bit:
/// SplitMix64 seeded through its finaliser, and the same [-1, 1] mapping.
/// A Swift engine render and its streamed C++ port therefore draw
/// identical noise for the same seed and stream (spec "Seeded Swift engines").
struct VoiceRng {
    private var state: UInt64
    private static let golden: UInt64 = 0x9E3779B97F4A7C15

    init(seed: UInt64) { state = Self.mix(seed &+ Self.golden) }

    /// Independent stream `k` of a voice seed (`gdsp::streamRng`).
    static func stream(_ seed: UInt32, _ k: Int) -> VoiceRng {
        VoiceRng(seed: UInt64(seed) ^ (UInt64(k) &* golden))
    }

    private static func mix(_ z0: UInt64) -> UInt64 {
        var z = z0
        z = (z ^ (z &>> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z &>> 27)) &* 0x94D049BB133111EB
        return z ^ (z &>> 31)
    }

    mutating func next() -> UInt64 {
        state &+= Self.golden
        return Self.mix(state)
    }

    /// Uniform in [-1, 1], the C++ `Rng::bipolar` mapping.
    mutating func bipolar() -> Float {
        Float(Double(next() &>> 40) * (1.0 / Double(UInt64(1) << 24))) * 2 - 1
    }
}
```

- [ ] **Step 4: Seeded noise and Karplus helpers**

Append to `DSPNoise.swift`:

```swift
// MARK: - VoiceRng (streamed-engine fidelity)

func whiteNoise(into output: inout [Float], count: Int, rng: inout VoiceRng) {
    for i in 0..<count { output[i] = rng.bipolar() }
}

func whiteNoise(sampleCount: Int, rng: inout VoiceRng) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    whiteNoise(into: &output, count: sampleCount, rng: &rng)
    return output
}

func pinkNoise(into output: inout [Float], count: Int, rng: inout VoiceRng) {
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
    for i in 0..<count {
        let white = rng.bipolar()
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        output[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
    }
    normalize(&output)
}

func pinkNoise(sampleCount: Int, rng: inout VoiceRng) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    pinkNoise(into: &output, count: sampleCount, rng: &rng)
    return output
}
```

In `DSPKarplus.swift`:
- Rename the body of `karplusStrong` into a new overload that ends with the parameter `rng: inout VoiceRng`.
- In that overload, replace `Float.random(in: -1...1)` with `rng.bipolar()`, and pass `rng: &rng` to `additiveBass`. `additiveBass` gains `rng: inout VoiceRng` and uses `pinkNoise(sampleCount: sampleCount, rng: &rng)`.
- Keep the old signature as a wrapper:

```swift
func karplusStrong(
    frequency: Float, sampleCount: Int, sampleRate: Int,
    feedback: Float = 0.99, brightness: Float = 0.75, loopDrive: Float = 0
) -> [Float] {
    var rng = VoiceRng(seed: UInt64.random(in: 0...UInt64.max))
    return karplusStrong(frequency: frequency, sampleCount: sampleCount, sampleRate: sampleRate,
                         feedback: feedback, brightness: brightness, loopDrive: loopDrive, rng: &rng)
}
```

- [ ] **Step 5: Seeded render requirement**

In `SynthEngine.swift`'s protocol, add:

```swift
    /// Seeded render: the fidelity reference for streamed ports. Noise
    /// stream k of `seed` matches the C++ voice's stream k. Engines without
    /// noise, or not yet ported, ignore the seed.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float]
```

and in the protocol extension:

```swift
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params)
    }
```

- [ ] **Step 6: Registry, targets, aux and percussion calibration**

In `StreamedEngines.swift`:

```swift
    /// A streamed engine: Swift name, C++ id, discrete params in
    /// `GDSPParams.disc` order. `SynthEngine.streamKind` constants must
    /// match (pinned by a test; plan ruling 5).
    struct Entry: Sendable {
        let name: String
        let kind: Int32
        let discreteKeys: [String]
    }

    static let registry: [Entry] = [
        Entry(name: "Waveguide", kind: Int32(GDSP_ENGINE_WAVEGUIDE), discreteKeys: ["wg_excite"]),
    ]

    static func entry(kind: Int32) -> Entry? { registry.first { $0.kind == kind } }

    /// Slot keys that may take an LFO: `slotKeys` minus structural slots.
    static func targetKeys(for engine: any SynthEngine) -> [String]? {
        guard let keys = slotKeys(for: engine) else { return nil }
        let kind = engine.streamKind
        return keys.enumerated().filter { gdsp_slot_is_target(kind, Int32($0.offset)) != 0 }.map(\.element)
    }

    static func isTarget(_ key: String, engine: any SynthEngine) -> Bool {
        targetKeys(for: engine)?.contains(key) ?? false
    }
```

- `discreteKeys(for:)` becomes `entry(kind: kind)?.discreteKeys ?? []`.
- In `synthSlot(for:in:)`, add the guard condition `gdsp_slot_is_target(pattern.tracks[idx].engine.streamKind, Int32(slot)) != 0`.
- In `setup`, replace both calibration blocks with:

```swift
        let tonal = gdsp_engine_is_tonal(kind) != 0
        let sr = Int32(Const.sampleRate)
        /// Tonal: one calibration per note. Percussion: one calibration
        /// for every note slot (spec "Calibration by kind").
        func gains(_ p: GDSPParams) -> [Float] {
            var q = p
            if tonal { return hz.map { gdsp_calibrate(kind, &q, $0, sr) } }
            return [Float](repeating: gdsp_calibrate(kind, &q, 0, sr), count: hz.count)
        }
        func aux(_ p: GDSPParams) -> [Float] {
            var q = p
            var a = [Float](repeating: 1, count: Int(GDSP_AUX_SLOTS))
            _ = gdsp_prepare(kind, &q, 0x5EED, sr, &a)
            return a
        }
        let g = gains(s.base)
        let a = aux(s.base)
        let gd = drift > 0 ? gains(s.drifted) : g
        let ad = drift > 0 ? aux(s.drifted) : a
        func fill<T>(_ tuple: inout T, _ values: [Float]) {
            withUnsafeMutableBytes(of: &tuple) { raw in
                let f = raw.bindMemory(to: Float.self)
                for i in 0..<min(f.count, values.count) { f[i] = values[i] }
            }
        }
        fill(&s.gain, g)
        fill(&s.gainDrifted, gd)
        fill(&s.aux, a)
        fill(&s.auxDrifted, ad)
```

`hz` is the existing 21-note array. Delete the old `var base = s.base` and `drifted` calibration blocks.

- [ ] **Step 7: UI uses targets**

- `LFODetailView.soundMenu(for:)`: replace `StreamedEngines.slotKeys(for: synth)` with `StreamedEngines.targetKeys(for: synth)`.
- `SoundEditor.soundKnob(key:)`: compute `let target = isStreamed && StreamedEngines.isTarget(key, engine: pendingEngine)`. Here `pendingEngine` is the track's engine in `patternView.pending`; the `isStreamed` property's own lookup already finds that engine, so share it.
  - Use `target` instead of `isStreamed` for `modulationLookup` and for the `assignableTarget` branch.
  - A structural knob then behaves like a knob of a non-streamed engine: no ring and no halo.

- [ ] **Step 8: Run tests**

Run: `swift test --filter VoiceRng`, `swift test --filter StreamingIntegration` and `swift test --filter "GroovyDSP foundation"`.
Expected: PASS. If a `VoiceRng` draw differs, fix the Swift mapping; never change the C++ `Rng`, because Waveguide's B1 sound depends on it.

- [ ] **Step 9: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Sources/GroovyBox Tests/GroovyBoxTests
git commit -m "feat: VoiceRng, engine registry and LFO target keys"
```

---

### Task 3: Move cache-mechanics tests off the default kit

The kick, snare, hats and clap stop using the sample cache in Tasks 4-7. Tests that exercise **cache mechanics** (drift variants, invalidation, `VoicePool` playback) must keep a cached engine to test. This task changes no product code.

**Files:**
- Create: `Tests/GroovyBoxTests/Support/CachedTestEngine.swift`
- Modify: `Tests/GroovyBoxTests/SampleCacheDriftTests.swift`, `Tests/GroovyBoxTests/PipelineTests.swift`, `Tests/GroovyBoxTests/AudioExporterTests.swift`, `Tests/GroovyBoxTests/StreamingIntegrationTests.swift`, `Tests/GroovyBoxTests/StreamedExportTests.swift`, plus any other test the inventory in Step 1 finds.

**Interfaces:**
- Produces: `struct CachedTestEngine: SynthEngine` (test target only). It has `streamKind == 0`, both `isTonal` variants (`CachedTestEngine(tonal: Bool)`), a deterministic 0.1 s decaying sine at `note_hz` or 200 Hz, `paramRanges ["level": 0...1]`, and `defaultParams ["level": 0.8]`.

- [ ] **Step 1: Inventory**

Run:

```bash
grep -rn 'hitSample(for: "\(kick\|snare\|hihat\|openhat\|clap\)"\|tonalHitSample\|voicePool\|VoicePool' Tests/GroovyBoxTests | awk -F: '{print $1}' | sort | uniq -c
```

For each test it lists, decide and write into the report: **mechanics** (it needs a cached hit, whatever the sound) or **kit sound** (it asserts something about kick / snare / hat / clap audio). The 28 `hitSample(for:)` references in `SampleCacheDriftTests` (20), `PipelineTests` (2), `AudioExporterTests` (2), `StreamingIntegrationTests` (3) and `StreamedExportTests` (1) are mechanics unless the test name says otherwise.

- [ ] **Step 2: Add the engine**

```swift
import Foundation
@testable import GroovyBox

/// Deterministic engine that always stays on the sample-cache path
/// (`streamKind == 0`), so cache-mechanics tests outlive the B2-B5 ports.
struct CachedTestEngine: SynthEngine {
    var tonal = false
    var name: String { tonal ? "CachedTestTonal" : "CachedTest" }
    let subtitle = "Test"
    var isTonal: Bool { tonal }
    let defaultParams: [String: Double] = ["level": 0.8]
    let paramRanges: [String: ClosedRange<Double>] = ["level": 0...1]

    init(tonal: Bool = false) { self.tonal = tonal }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let hz = Float(params["note_hz"] ?? 200)
        let level = Float(params["level"] ?? 0.8)
        let sr = Float(sampleRate)
        return (0..<sampleCount).map { i in
            let t = Float(i) / sr
            return sin(2 * Float.pi * hz * t) * exp(-t / 0.1) * level
        }
    }
}
```

If `SynthEngine` has further requirements without defaults (`paramHelp`, `subtitle` and so on), satisfy them with empty values; the compiler lists them.

- [ ] **Step 3: Repoint the mechanics tests**

- In each mechanics test, assign `CachedTestEngine()` to the tracks it reads from the cache. Use `CachedTestEngine(tonal: true)` where the test needs per-note hits. Then it calls `hitSample` / `tonalHitSample` for that track as before.
- Drift tests that compare against `TimbreDrift` params render `CachedTestEngine` with the drifted params, so the expectation stays the same shape.
- Keep every assertion. Only the engine under test changes.
- Kit-sound tests stay as they are in this task; Tasks 4-7 move each one to the streamed path when its engine streams.

- [ ] **Step 4: Run the full suite**

Run: `swift test 2>&1 | grep -E "Test run with|failed"`.
Expected: same count as before, all pass. The same suite still passes after Tasks 4-7 flip the kit, because these tests no longer depend on the kit's engines.

- [ ] **Step 5: Commit**

```bash
git add -A Tests/GroovyBoxTests
git commit -m "test: cache-mechanics tests use a test-only cached engine"
```

---

### Task 4: PitchSweepDrum streams

**Files:**
- Create: `Sources/GroovyDSP/PitchSweepDrum.h`, `Sources/GroovyDSP/PitchSweepDrum.cpp`, `Tests/GroovyBoxTests/PitchSweepStreamTests.swift`
- Modify: `Sources/GroovyDSP/Voices.h`, `Sources/GroovyDSP/Voices.cpp`, `Sources/GroovyDSP/EngineTable.cpp`, `Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: Task 1 primitives and dispatch, Task 2 `VoiceRng`, `pinkNoise(into:count:rng:)`, `karplusStrong(...rng:)`, `StreamedFidelity` and `StreamedSweep`.
- Produces: `gdsp::PitchSweepVoice`, `kPitchSweepSlots`, `PitchSweepDrum.streamKind == GDSP_ENGINE_PITCHSWEEP`, `PitchSweepDrum.render(...seed:)`.

**Noise streams** (Swift and C++ must agree):
- Stream 0 is the click pink: 970 samples (`int(sr * 0.022)`), normalised.
- Stream 1 is the membrane: the KS burst in KS mode, or the additive-bass pink over `wgN = int(sr * 0.06)` = 2646, normalised.

**aux:**
- [0] is the click pink peak.
- [1] is the membrane pink peak (stream 1, over wgN; used only in additive mode).

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/PitchSweepStreamTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("PitchSweepDrum stream")
struct PitchSweepStreamTests {
    static let engine = PitchSweepDrum()

    @Test("slot table matches the Swift engine")
    func slotTable() {
        let e = Int32(GDSP_ENGINE_PITCHSWEEP)
        let keys = StreamedFidelity.continuousKeys(Self.engine)
        #expect(Int(gdsp_slot_count(e)) == keys.count)
        for s in 0..<Int(gdsp_slot_count(e)) {
            let k = String(cString: gdsp_slot_key(e, Int32(s)))
            let r = Self.engine.paramRanges[k]!
            #expect(Double(gdsp_slot_lower(e, Int32(s))) == Double(Float(r.lowerBound)), "\(k)")
            #expect(Double(gdsp_slot_upper(e, Int32(s))) == Double(Float(r.upperBound)), "\(k)")
            #expect(Double(gdsp_slot_curve(e, Int32(s))) == ParamCurve.knobCurve(for: k), "\(k)")
            #expect(gdsp_slot_is_target(e, Int32(s)) == 1, "\(k)")
        }
        #expect(gdsp_engine_is_tonal(e) == 0)
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(PitchSweepDrum()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("membrane in additive mode (body_freq * 1.7 < 80) matches too")
    func additiveMembrane() {
        var p = Self.engine.defaultParams
        p["body_freq"] = 40
        StreamedFidelity.check(Self.engine, "additive membrane", p)
    }

    /// Filled from measurements by the rule in plan ruling 6 (Step 6).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [:]

    @Test("every target sweeps without clicks", arguments: Array(0..<12))
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Int32(GDSP_ENGINE_PITCHSWEEP), Int32(slot)))
        let c = Self.sweepCases[key]!
        let shipped = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }

    @Test("hostile params render finite")
    func hostile() {
        let e = Int32(GDSP_ENGINE_PITCHSWEEP)
        for bad: Float in [.nan, .infinity, -1e30, 1e30] {
            for slot in 0..<Int(gdsp_slot_count(e)) {
                var p = StreamedEngines.gdspParams(engine: Self.engine, params: Self.engine.defaultParams)
                withUnsafeMutableBytes(of: &p.cont) { $0.bindMemory(to: Float.self)[slot] = bad }
                let g = gdsp_calibrate(e, &p, 0, 44100)
                var out = [Float](repeating: 0, count: 22050)
                _ = gdsp_render_hit(e, &p, 0, g, 0x5EED, 44100, &out, 22050)
                #expect(g.isFinite && out.allSatisfy { $0.isFinite }, "slot \(slot) \(bad)")
            }
        }
    }

    @Test("percussion setup: one calibration fills every note; drift has its own aux")
    func percussionSetup() {
        var p = Self.engine.defaultParams
        p["body_freq"] = 40   // additive membrane: aux[1] is used
        let s = StreamedEngines.setup(engine: Self.engine, params: p, drift: 0.5, trackName: "kick")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(Set(g).count == 1 && g[0].isFinite && g[0] > 0)
        let a = withUnsafeBytes(of: s.aux) { Array($0.bindMemory(to: Float.self)) }
        #expect(a[0] != 1 && a[1] != 1)
    }

    @Test("two engines on two tracks render independently in one block")
    func twoEngines() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var kick = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                         drift: 0, trackName: "kick")
        var wg = StreamedEngines.setup(engine: WaveguideEngine(), params: WaveguideEngine().defaultParams,
                                       drift: 0, trackName: "bass")
        gdsp_publish_track(h, 0, &kick)
        gdsp_publish_track(h, 1, &wg)
        let ev = [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                            velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0),
                  GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 1, offset: 0, noteIndex: 9,
                            velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)]
        ev.withUnsafeBufferPointer { gdsp_render(h, $0.baseAddress, 2, nil, 0, nil, 512) }
        let k = Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        // Solo render of the kick through render_hit (pan centre: L gain 1).
        let solo = StreamedFidelity.streamed(Self.engine, Self.engine.defaultParams)
        #expect(StreamedFidelity.relRMSdB(Array(solo[0..<512]), k) <= -60)
        #expect(gdsp_active_voices(h) == 2)
    }

    @Test("engine switch: the ringing voice finishes with its own engine")
    func engineSwitch() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var kick = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                         drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &kick)
        let trig = [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                              velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)]
        trig.withUnsafeBufferPointer { gdsp_render(h, $0.baseAddress, 1, nil, 0, nil, 512) }
        var wg = StreamedEngines.setup(engine: WaveguideEngine(), params: WaveguideEngine().defaultParams,
                                       drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &wg)
        gdsp_render(h, nil, 0, nil, 0, nil, 512)
        let second = Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        let solo = StreamedFidelity.streamed(Self.engine, Self.engine.defaultParams)
        #expect(StreamedFidelity.relRMSdB(Array(solo[512..<1024]), second) <= -60)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | tail -3`
Expected: `GDSP_ENGINE_PITCHSWEEP` exists (Task 1), but `render(...seed:)` is not implemented, so the tests fail at runtime: run `swift test --filter "PitchSweepDrum stream"` and expect failures (`gdsp_slot_count == 0`).

- [ ] **Step 3: Seed the Swift engine**

In `PitchSweepDrum.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_PITCHSWEEP) }`.
- Rename the existing `render(sampleCount:sampleRate:params:)` to `render(sampleCount:sampleRate:params:seed: UInt32)`.
- Add the production entry:

```swift
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }
```

Inside the seeded render:
- Replace the membrane call with:

```swift
        var memRng = VoiceRng.stream(seed, 1)
        var wg = karplusStrong(frequency: bodyFreq * 1.7, sampleCount: wgN,
                                sampleRate: sampleRate, feedback: 0.88, brightness: 0.7, rng: &memRng)
```

- Replace `pinkNoise(into: &pinkBuf, count: clN)` with `var clickRng = VoiceRng.stream(seed, 0)` followed by `pinkNoise(into: &pinkBuf, count: clN, rng: &clickRng)`.
- Change nothing else.

Add the registry entry `Entry(name: "PitchSweepDrum", kind: Int32(GDSP_ENGINE_PITCHSWEEP), discreteKeys: [])`.

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/PitchSweepDrum.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum PSSlot : int {
    PS_BODY_FREQ = 0, PS_PITCH_DROP, PS_PITCH_TIME, PS_BODY_DECAY, PS_CLICK_TONE, PS_CLICK_DECAY,
    PS_CLICK_LEVEL, PS_SUB_LEVEL, PS_DRIVE, PS_ASYM, PS_TONE_FOLD, PS_HP_FREQ, PS_SLOT_COUNT
};

/// Must match PitchSweepDrum.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kPitchSweepSlots[PS_SLOT_COUNT] = {
    {"body_freq", 30, 120, 2}, {"pitch_drop", 1, 5, 2}, {"pitch_time", 0.01f, 0.15f, 2},
    {"body_decay", 0.05f, 0.5f, 2}, {"click_tone", 800, 6000, 1}, {"click_decay", 0.002f, 0.02f, 2},
    {"click_level", 0, 1, 1}, {"sub_level", 0, 0.8f, 1}, {"drive", 0.5f, 11, 1},
    {"asym", 0, 1, 1}, {"tone_fold", 0, 1, 1}, {"hp_freq", 10, 80, 2},
};

/// Streamed port of PitchSweepDrum.render (Swift), per sample.
struct PitchSweepVoice {
    static constexpr int kKSCap = 600;   // >= 44100 / 80 + 1: KS mode needs freq >= 80
    float line[kKSCap];
    int ksDelay = 2, ksRead = 0, ksMaxRender = 0;
    float ksPrev = 0;
    Biquad ksLp;
    bool additive = false;
    float memFreq = 0, memPeak = 1;
    Rng memRng;
    Pink memPink;
    int wgN = 0, clickN = 0, hitLength = 22050, i = 0;
    float sr = 44100, gain = 1;
    float phase = 0, subPhase = 0;
    double clickPhase = 0;
    DecayEnv bodyEnv, subEnv, clickEnv;
    Rng clickRng;
    Pink clickPink;
    float clickPeak = 1;
    Biquad clickBp, hp;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/PitchSweepDrum.cpp`:

```cpp
#include "PitchSweepDrum.h"

namespace gdsp {

namespace {
int clickLength(int hitLength, float sr) GDSP_NONBLOCKING {
    int n = int(sr * 0.022f); return n < hitLength ? n : hitLength;
}
int membraneLength(int hitLength, float sr) GDSP_NONBLOCKING {
    int n = int(sr * 0.06f); return n < hitLength ? n : hitLength;
}
}

void PitchSweepVoice::prepare(const float *, const int32_t *, uint32_t seed, float sr, float *aux) {
    int hitLength = int(sr) / 2;
    aux[0] = pinkPeak(seed, 0, clickLength(hitLength, sr));
    aux[1] = pinkPeak(seed, 1, membraneLength(hitLength, sr));
}

void PitchSweepVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    phase = 0; subPhase = 0; clickPhase = 0;
    bodyEnv = DecayEnv{}; subEnv = DecayEnv{}; clickEnv = DecayEnv{};
    clickRng = streamRng(in.seed, 0); clickPink = Pink{}; clickPeak = in.aux[0];
    clickN = clickLength(hitLength, sr);
    clickBp.reset(); clickBp.setBandpass(3800, 6400, sr);
    hp.reset();

    // Membrane: frequency and mode fixed at trigger from the base body_freq
    // (plan ruling 2). Mirrors karplusStrong(frequency:sampleCount:...).
    wgN = membraneLength(hitLength, sr);
    memFreq = std::fmax(in.cont[PS_BODY_FREQ] * 1.7f, 10.0f);
    memRng = streamRng(in.seed, 1); memPink = Pink{}; memPeak = in.aux[1];
    additive = memFreq < 80;
    if (!additive) {
        ksDelay = int(sr / memFreq);
        ksDelay = ksDelay < 2 ? 2 : (ksDelay > kKSCap ? kKSCap : ksDelay);
        int maxRender = int(sr * 0.80f);
        ksMaxRender = wgN < maxRender ? wgN : maxRender;
        for (int k = 0; k < ksDelay; ++k) { line[k] = 0; }
        int burstLen = ksDelay < ksMaxRender ? ksDelay : ksMaxRender;
        burstLen = burstLen < 384 ? burstLen : 384;
        for (int k = 0; k < burstLen; ++k) {
            line[k % ksDelay] = memRng.bipolar() * std::exp(-float(k) / float(burstLen) * 3.0f);
        }
        ksRead = 0; ksPrev = 0;
        ksLp.reset(); ksLp.setLowpass(0.7f * sr * 0.45f, sr, 0.5f);
    }
}

float PitchSweepVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, PS_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    const float step = 1.0f / sr;
    const int fadeLen = int(sr * 0.05f) < hitLength ? int(sr * 0.05f) : hitLength;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[PS_BODY_DECAY], sr);
            subEnv.set(c[PS_BODY_DECAY] * 1.4f, sr);
            clickEnv.set(std::fmax(c[PS_CLICK_DECAY], 0.0001f), sr);
            hp.setHighpass(c[PS_HP_FREQ], sr);
        }
        float t = float(i) * step;

        // Body sweep: Swift builds freq[] with vDSP then accumulates in Float.
        float pitchTime = std::fmax(c[PS_PITCH_TIME], 0.0001f);
        float sweepAmp = c[PS_BODY_FREQ] * std::pow(2.0f, c[PS_PITCH_DROP]);
        float fq = std::exp(t * (-1.0f / pitchTime)) * sweepAmp + c[PS_BODY_FREQ];
        fq = fq < 10 ? 10 : (fq > 1200 ? 1200 : fq);
        phase += 2 * kSwiftPi * fq / sr;
        float body = (std::sin(phase) + 0.12f * std::sin(2 * phase + 0.3f)) * bodyEnv.next();
        subPhase += 2 * kSwiftPi * fq * 0.5f / sr;
        float sub = std::sin(subPhase) * c[PS_SUB_LEVEL] * subEnv.next();

        // Membrane (wgN samples), then x wgEnv x 0.16.
        float wg = 0;
        if (i < wgN) {
            if (additive) {
                float ph = 2 * kSwiftPi * memFreq * t;
                float x = std::sin(ph) + std::sin(2 * ph) * 0.35f + std::sin(3 * ph) * 0.18f
                          + std::sin(4 * ph) * 0.08f;
                x *= 0.88f;
                x += (memPink.next(memRng.bipolar()) / memPeak) * 0.04f;
                wg = x;
            } else if (i < ksMaxRender) {
                float current = line[ksRead];
                float averaged = 0.7f * current + (1 - 0.7f) * ksPrev;
                ksPrev = averaged;
                float fed = ksLp.process(averaged) * 0.88f;
                wg = current;
                line[ksRead] = fed;
                ksRead = (ksRead + 1) % ksDelay;
            }
            wg = wg * expEnvAt(i, 0.035f, sr) * 0.16f;
        }

        // Click (clickN samples): tone x exp, + pink x 0.35, band-pass, x level.
        float click = 0;
        if (i < clickN) {
            float x = float(std::sin(clickPhase)) * clickEnv.next();
            clickPhase += 2.0 * double(kSwiftPi) * double(c[PS_CLICK_TONE]) / double(sr);
            float pk = clickPink.next(clickRng.bipolar()) / clickPeak;
            x = pk * 0.35f + x;
            click = clickBp.process(x) * c[PS_CLICK_LEVEL];
        }

        float sig = body + sub;
        sig = sig + wg;
        sig = sig + click;

        float tf = c[PS_TONE_FOLD];
        if (tf > 0.01f) {
            float folded = waveFold(sig, 1 + tf * 2.5f);
            sig = folded * tf + sig * (1 - tf);
        }
        float asym = c[PS_ASYM];
        if (asym > 0.01f) { sig = sig >= 0 ? sig * (1 + asym * 1.5f) : sig * (1 - asym * 0.6f); }

        sig = hp.process(sig);
        int fadeStart = hitLength - fadeLen;
        if (i >= fadeStart) {
            float u = float(i - fadeStart) / float(fadeLen);
            sig *= 0.5f + 0.5f * std::cos(kSwiftPi * u);
        }

        float y = preSat ? sig : saturateAsym(sig * gain, c[PS_DRIVE], 0.0f);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

The click's Swift tone is `sin(t * 2 pi clickTone)`, an absolute formula with a modulatable frequency. The C++ uses the double accumulator (ruling 4), advanced after use so that sample 0 has phase 0.

- [ ] **Step 5: Register and dispatch**

- `EngineTable.cpp`: `#include "PitchSweepDrum.h"` and add `{GDSP_ENGINE_PITCHSWEEP, kPitchSweepSlots, PS_SLOT_COUNT, false, -1, -1},`.
- `Voices.h`: `#include "PitchSweepDrum.h"` and add `PitchSweepVoice ps;` to `VoiceSet`.
- `Voices.cpp`: add
  - `case GDSP_ENGINE_PITCHSWEEP: v.ps.trigger(in); break;` to `voiceTrigger`
  - `case GDSP_ENGINE_PITCHSWEEP: return v.ps.render(live, out, frames, false);` to `voiceRender`
  - `case GDSP_ENGINE_PITCHSWEEP: v.ps.render(live, out, frames, true); break;` to `voicePreSaturation`
  - `case GDSP_ENGINE_PITCHSWEEP: PitchSweepVoice::prepare(cont, disc, seed, sr, aux); return true;` to `voicePrepare` (give its parameters names)

Run `xcodegen generate`.

- [ ] **Step 6: Measure, set the sweep table, run**

1. Run `swift test --filter "PitchSweepDrum stream"`. Fidelity must pass for every case.
   - If a case misses -60 dB, find the stage by bisecting: return early from both Swift and C++ after a stage, in a throwaway local edit.
   - Fix the port; do not loosen the bound.
   - If a float-precision floor genuinely prevents -60 dB, record the measured value, ask for a ruling in the report, and use that engine-specific bound with a comment.
2. For the sweep table, measure `StreamedSweep.ratio` shipped and mutant for each of the 12 slots with `cut` 4096. Fill `sweepCases` by ruling 6. Put the measured numbers in a doc comment above the table, as B1 did.
3. Run again: all PASS.

- [ ] **Step 7: Move the kick's kit-sound tests**

Any test from Task 3's inventory marked **kit sound** for the kick now goes through the streamed path (`streaming.lastSetups[trackIndex].engine == GDSP_ENGINE_PITCHSWEEP`, audible through `sequencerRender`). Run the full suite.

- [ ] **Step 8: Commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream PitchSweepDrum through the C++ voice pool"
```

---

### Task 5: DualOscNoise streams

**Files:**
- Create: `Sources/GroovyDSP/DualOscNoise.h`, `Sources/GroovyDSP/DualOscNoise.cpp`, `Tests/GroovyBoxTests/DualOscStreamTests.swift`
- Modify: `Voices.h`, `Voices.cpp`, `EngineTable.cpp`, `Sources/GroovyBox/SynthEngines/DualOscNoise.swift`, `StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:** Same pattern as Task 4. Produces `gdsp::DualOscVoice`, `kDualOscSlots` and `DualOscNoise.streamKind == GDSP_ENGINE_DUALOSC`.

**Noise streams:** stream 0 is the wire pink, over the hit length (22050), normalised. **aux:** [0] is that pink peak.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/DualOscStreamTests.swift`: copy the `slotTable`, `fidelity`, `sweep` and `hostile` tests from Task 4's file. Replace `PitchSweepDrum()` with `DualOscNoise()`, `GDSP_ENGINE_PITCHSWEEP` with `GDSP_ENGINE_DUALOSC`, the suite name with `"DualOscNoise stream"`, and `Array(0..<12)` with `Array(0..<14)`. Add:

```swift
    @Test("body cut follows the base body_decay at trigger, not the LFO")
    func bodyCutIsStructural() {
        // A full-depth offset on body_decay changes the envelope, not where
        // the body stops: the tail after the base cut is body-free.
        let e = DualOscNoise()
        var p = e.defaultParams
        p["body_level"] = 1; p["head_wire"] = 0.1; p["wire_ring"] = 0
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var s = StreamedEngines.setup(engine: e, params: p, drift: 0, trackName: "snare")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let slot = Int(StreamedEngines.slotKeys(for: e)!.firstIndex(of: "body_decay")!)
        offsets[slot] = 1
        let ev = [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                            velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)]
        ev.withUnsafeBufferPointer { evp in
            offsets.withUnsafeMutableBufferPointer { gdsp_render(h, evp.baseAddress, 1, $0.baseAddress, Int32(GDSP_SYNTH_SLOTS), nil, 512) }
        }
        #expect(Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512)).allSatisfy { $0.isFinite })
    }
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter "DualOscNoise stream"`
Expected: FAIL (`gdsp_slot_count == 0`).

- [ ] **Step 3: Seed the Swift engine**

In `DualOscNoise.swift`:
- Add `import GroovyDSP` and `var streamKind: Int32 { Int32(GDSP_ENGINE_DUALOSC) }`.
- Rename the render to the seeded signature, and add the production wrapper with a random seed (as in Task 4).
- Replace `pinkNoise(into: &wireNoise, count: n)` with `var wireRng = VoiceRng.stream(seed, 0)` followed by `pinkNoise(into: &wireNoise, count: n, rng: &wireRng)`.

Registry: `Entry(name: "DualOscNoise", kind: Int32(GDSP_ENGINE_DUALOSC), discreteKeys: [])`.

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/DualOscNoise.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum DNSlot : int {
    DN_HEAD_FREQ = 0, DN_HEAD_FREQ2, DN_COUPLING, DN_HEAD_DECAY, DN_HEAD_RING, DN_WIRE_DECAY,
    DN_HEAD_WIRE, DN_WIRE_TONE, DN_WIRE_RING, DN_BODY_LEVEL, DN_BODY_FREQ, DN_BODY_DECAY,
    DN_DRIVE, DN_FOLD_AMT, DN_SLOT_COUNT
};

/// Must match DualOscNoise.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kDualOscSlots[DN_SLOT_COUNT] = {
    {"head_freq", 80, 400, 2}, {"head_freq2", 150, 600, 2}, {"coupling", 0, 0.8f, 1},
    {"head_decay", 0.01f, 0.2f, 2}, {"head_ring", 0, 1, 1}, {"wire_decay", 0.04f, 0.5f, 2},
    {"head_wire", 0.1f, 0.9f, 1}, {"wire_tone", 2000, 12000, 1}, {"wire_ring", 0, 1, 1},
    {"body_level", 0, 1, 1}, {"body_freq", 60, 250, 2}, {"body_decay", 0.01f, 0.12f, 2},
    {"drive", 0.5f, 5, 1}, {"fold_amt", 0, 0.8f, 1},
};

/// Streamed port of DualOscNoise.render (Swift), per sample.
struct DualOscVoice {
    int hitLength = 22050, i = 0, bodyN = 0;
    float sr = 44100, gain = 1, wirePeak = 1;
    double p1 = 0, p2 = 0, bp1 = 0, bp2 = 0, ringP = 0;
    DecayEnv headEnv, bodyEnv, wireEnv, ringEnv;
    Rng wireRng;
    Pink wirePink;
    Biquad wireBp, hp;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/DualOscNoise.cpp`:

```cpp
#include "DualOscNoise.h"

namespace gdsp {

namespace {
constexpr double kTwoPi = 2.0 * double(kSwiftPi);
inline void advance(double &p, float hz, float sr) GDSP_NONBLOCKING {
    p += kTwoPi * double(hz) / double(sr);
    if (p >= kTwoPi) { p -= kTwoPi; }
}
}

void DualOscVoice::prepare(const float *, const int32_t *, uint32_t seed, float sr, float *aux) {
    aux[0] = pinkPeak(seed, 0, int(sr) / 2);
}

void DualOscVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    p1 = p2 = bp1 = bp2 = ringP = 0;
    headEnv = DecayEnv{}; bodyEnv = DecayEnv{}; wireEnv = DecayEnv{}; ringEnv = DecayEnv{};
    wireRng = streamRng(in.seed, 0); wirePink = Pink{}; wirePeak = in.aux[0];
    wireBp.reset();
    hp.reset(); hp.setHighpass(55, sr);
    // Body cut from the base body_decay at trigger (plan ruling 2).
    float bd = std::fmax(in.cont[DN_BODY_DECAY], 0.005f);
    int n = int(sr * bd * 4);
    bodyN = n < hitLength ? n : hitLength;
}

float DualOscVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, DN_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            float effHead = 0.005f + (c[DN_HEAD_DECAY] - 0.005f) * c[DN_HEAD_RING];
            headEnv.set(effHead, sr);
            bodyEnv.set(std::fmax(c[DN_BODY_DECAY], 0.005f), sr);
            wireEnv.set(c[DN_WIRE_DECAY], sr);
            ringEnv.set(c[DN_WIRE_DECAY] * 0.4f, sr);
            wireBp.setBandpass(c[DN_WIRE_TONE], c[DN_WIRE_TONE] * 0.8f, sr);
        }
        float wireMix = c[DN_HEAD_WIRE];

        // Coupled head modes (absolute-time phases in Swift; ruling 4).
        float s1 = float(p1), s2 = float(p2);
        float mode1 = std::sin(s1 + c[DN_COUPLING] * std::sin(s2));
        float mode2 = std::sin(s2 + c[DN_COUPLING] * std::sin(s1)) * 0.65f;
        float head = (mode1 + mode2) * headEnv.next();
        head = head * std::cos(wireMix * kSwiftPi * 0.5f);
        advance(p1, c[DN_HEAD_FREQ], sr);
        advance(p2, c[DN_HEAD_FREQ2], sr);

        // Shell body, cut at bodyN.
        float body = 0;
        if (i < bodyN) {
            float fund = float(std::sin(bp1));
            float harm = float(std::sin(bp2)) * 0.4f;
            body = (fund + harm) * bodyEnv.next() * c[DN_BODY_LEVEL] * 2.0f;
            advance(bp1, c[DN_BODY_FREQ], sr);
            advance(bp2, c[DN_BODY_FREQ] * 1.58f, sr);
        }

        // Wire: normalised pink through the band-pass, plus the ring.
        float wn = wireBp.process(wirePink.next(wireRng.bipolar()) / wirePeak);
        float ring = float(std::sin(ringP)) * ringEnv.next() * c[DN_WIRE_RING];
        advance(ringP, c[DN_WIRE_TONE], sr);
        float wire = (wn + ring) * wireEnv.next();
        wire = wire * std::sin(wireMix * kSwiftPi * 0.5f);
        float fa = c[DN_FOLD_AMT];
        if (fa > 0.01f) { wire = wire * (1.0f - fa) + waveFold(wire, 1.5f + fa * 4.0f) * fa; }

        float sig = head + body;
        sig = sig + wire;
        sig = hp.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[DN_DRIVE], 0.2f) * 1.4f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

The body envelope, like Swift's `exp(-t / bodyDecayVal)`, advances only while i < bodyN. The `DecayEnv` advances once per body sample, so it matches.

- [ ] **Step 5: Register and dispatch**

Same four edits as Task 4 Step 5, with `GDSP_ENGINE_DUALOSC`, `kDualOscSlots`, `DN_SLOT_COUNT`, the `VoiceSet` member `DualOscVoice dn;` and `DualOscVoice::prepare`. Then run `xcodegen generate`.

- [ ] **Step 6: Measure, set the sweep table, run**

Same procedure as Task 4 Step 6 (14 slots, `cut` 4096).

- [ ] **Step 7: Move the snare's kit-sound tests**

Same as Task 4 Step 7, for the snare.

- [ ] **Step 8: Commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream DualOscNoise through the C++ voice pool"
```

---

### Task 6: MetallicPartials streams (and the hat choke)

**Files:**
- Create: `Sources/GroovyDSP/MetallicPartials.h`, `Sources/GroovyDSP/MetallicPartials.cpp`, `Tests/GroovyBoxTests/MetallicStreamTests.swift`
- Modify: `Voices.h`, `Voices.cpp`, `EngineTable.cpp`, `Sources/GroovyBox/SynthEngines/MetallicPartials.swift`, `StreamedEngines.swift`, `GroovyBox.xcodeproj`

**Interfaces:** Produces `gdsp::MetallicVoice`, `kMetallicSlots` and `MetallicPartials.streamKind == GDSP_ENGINE_METALLIC`. Registry discrete keys: `["tone_partials"]`.

**Noise streams:**
- Stream 0 is the white noise, unnormalised.
- Stream 1 is the pink, normalised over n.
- n = min(hit, int(sr * max(decay * 8, 0.035))), with decay = max(base decay, 0.001).

**aux:** [0] is the pink peak.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/MetallicStreamTests.swift`: copy Task 4's `slotTable`, `fidelity`, `sweep` and `hostile` tests for `MetallicPartials()` / `GDSP_ENGINE_METALLIC` (6 slots, suite `"MetallicPartials stream"`). The fidelity cases include `tone_partials=3...10` automatically. Add:

```swift
    @Test("hostile tone_partials clamps to 1...10")
    func hostilePartials() {
        let e = Int32(GDSP_ENGINE_METALLIC)
        for bad: Int32 in [-5, 0, 99, .max, .min] {
            var p = StreamedEngines.gdspParams(engine: MetallicPartials(), params: MetallicPartials().defaultParams)
            p.disc.0 = bad
            let g = gdsp_calibrate(e, &p, 0, 44100)
            var out = [Float](repeating: 0, count: 22050)
            _ = gdsp_render_hit(e, &p, 0, g, 0x5EED, 44100, &out, 22050)
            #expect(g.isFinite && out.allSatisfy { $0.isFinite }, "partials \(bad)")
        }
    }

    @Test("closed hat chokes a ringing streamed open hat through the callback")
    @MainActor
    func hatChoke() {
        // Default kit: hihat and openhat both run MetallicPartials, so both
        // stream. Trigger the open hat, then the closed hat one block later.
        // The open hat's output must fall to zero within 180 samples of the
        // closed hat's trigger (B1 choke fade), through sequencerRender.
    }
```

Fill `hatChoke` by copying B1's streamed-choke integration test in `StreamingIntegrationTests` or `PipelineTests`; search for `GDSP_EVENT_CHOKE` or "choke" next to `streaming`. Use the default kit's `openhat` / `hihat` tracks (no engine reassignment) and keep its assertion: the open hat track is silent from 180 samples after the closed-hat trigger. If B1 has no callback-level choke test, build it from B1's pool choke test (`StreamingVoicePoolTests`, "choke") with two published MetallicPartials setups and a `GDSP_EVENT_CHOKE` on the open hat's track.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter "MetallicPartials stream"`
Expected: FAIL.

- [ ] **Step 3: Seed the Swift engine**

`import GroovyDSP`, `streamKind`, the seeded render signature and the production wrapper, as in Task 4. Then:
- `whiteNoise(into: &white, count: n)` becomes `var whiteRng = VoiceRng.stream(seed, 0)` followed by `whiteNoise(into: &white, count: n, rng: &whiteRng)`.
- `pinkNoise(into: &pink, count: n)` becomes `var pinkRng = VoiceRng.stream(seed, 1)` followed by `pinkNoise(into: &pink, count: n, rng: &pinkRng)`.

Registry: `Entry(name: "MetallicPartials", kind: Int32(GDSP_ENGINE_METALLIC), discreteKeys: ["tone_partials"])`.

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/MetallicPartials.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum MPSlot : int { MP_DECAY = 0, MP_BASE_FREQ, MP_INHARM, MP_PLATE, MP_NOISE_COLOR, MP_DRIVE, MP_SLOT_COUNT };

/// Must match MetallicPartials.paramRanges (minus tone_partials, discrete)
/// and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kMetallicSlots[MP_SLOT_COUNT] = {
    {"decay", 0.008f, 1.2f, 2}, {"base_freq", 1500, 8000, 2}, {"inharmonicity", 0, 0.8f, 1},
    {"plate_shimmer", 0, 1, 1}, {"noise_color", 0, 1, 1}, {"drive", 0.5f, 4, 1},
};

/// Streamed port of MetallicPartials.render (Swift), per sample.
struct MetallicVoice {
    static constexpr int kMaxPartials = 10;
    int nPartials = 5, n = 0, hitLength = 22050, i = 0;
    float sr = 44100, gain = 1, pinkPeakV = 1;
    float phase[kMaxPartials] = {}, phaseInc[kMaxPartials] = {}, amp[kMaxPartials] = {};
    DecayEnv env[kMaxPartials];
    float fmPhase = 0, carrierPhase = 0, fmInc = 0, carrierInc = 0;
    DecayEnv plateEnv, tonalEnv, noiseEnv;
    Rng whiteRng, pinkRng;
    Pink pink;
    Biquad hpNoise, lpNoise, hpOut;
    Smoother sm;

    /// Hit length n from the base decay (plan ruling 2).
    static int length(float decay, int hitLength, float sr) GDSP_NONBLOCKING;
    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/MetallicPartials.cpp`:

```cpp
#include "MetallicPartials.h"

namespace gdsp {

namespace {
// Bessel zero-crossing ratios for circular plate modes (Swift `ratios`).
constexpr float kRatios[10] = {1.000f, 1.413f, 1.732f, 2.078f, 2.449f,
                               2.887f, 3.317f, 3.742f, 4.123f, 4.583f};
}

int MetallicVoice::length(float decay, int hitLength, float sr) GDSP_NONBLOCKING {
    float d = std::fmax(decay, 0.001f);
    float duration = std::fmax(d * 8, 0.035f);
    int n = int(sr * duration);
    return n < hitLength ? n : hitLength;
}

void MetallicVoice::prepare(const float *cont, const int32_t *, uint32_t seed, float sr, float *aux) {
    aux[0] = pinkPeak(seed, 1, length(cont[MP_DECAY], int(sr) / 2, sr));
}

void MetallicVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    int np = in.disc[0];
    nPartials = np < 1 ? 1 : (np > kMaxPartials ? kMaxPartials : np);
    n = length(in.cont[MP_DECAY], hitLength, sr);
    for (int p = 0; p < kMaxPartials; ++p) {
        phase[p] = 0;
        amp[p] = 0.45f / std::pow(float(p + 1), 0.4f);
        env[p] = DecayEnv{};
    }
    fmPhase = carrierPhase = 0;
    plateEnv = DecayEnv{}; tonalEnv = DecayEnv{}; noiseEnv = DecayEnv{};
    whiteRng = streamRng(in.seed, 0); pinkRng = streamRng(in.seed, 1); pink = Pink{};
    pinkPeakV = in.aux[0];
    hpNoise.reset(); lpNoise.reset(); hpOut.reset();
}

float MetallicVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, MP_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        float decay = std::fmax(c[MP_DECAY], 0.001f);
        float baseFreq = c[MP_BASE_FREQ];
        if ((f & 15) == 0) {
            for (int p = 0; p < nPartials; ++p) {
                float stretched = std::pow(kRatios[p], 1 + c[MP_INHARM] * 1.5f);
                float fq = std::fmin(std::fmax(baseFreq * stretched, 20.0f), sr * 0.48f);
                phaseInc[p] = 2 * kSwiftPi * fq / sr;
                env[p].set(decay * 0.35f / (1 + float(p) * 0.12f), sr);
            }
            fmInc = 2 * kSwiftPi * (baseFreq * 3.7f) / sr;
            carrierInc = 2 * kSwiftPi * baseFreq / sr;
            plateEnv.set(decay * 1.0f, sr);
            tonalEnv.set(decay * 0.28f, sr);
            noiseEnv.set(decay * 1.15f, sr);
            hpNoise.setHighpass(baseFreq * 0.3f, sr);
            lpNoise.setLowpass(std::fmin(sr * 0.46f, baseFreq * 3.5f), sr);
            hpOut.setHighpass(std::fmax(800.0f, baseFreq * 0.22f), sr);
        }

        float sig = 0;
        if (i < n) {
            float tonal = 0;
            for (int p = 0; p < nPartials; ++p) {
                float s = std::sin(phase[p]);
                tonal = tonal + (env[p].next() * s) * amp[p];
                phase[p] += phaseInc[p];
            }
            float pe = plateEnv.next();
            if (c[MP_PLATE] > 0.01f) {
                float fm = std::sin(fmPhase) * (c[MP_PLATE] * 3.0f);
                float sh = std::sin(carrierPhase + fm);
                tonal = tonal + (sh * pe) * 0.85f;
            }
            fmPhase += fmInc;
            carrierPhase += carrierInc;
            tonal = tonal * tonalEnv.next();

            float w = whiteRng.bipolar();
            float pk = pink.next(pinkRng.bipolar()) / pinkPeakV;
            float col = c[MP_NOISE_COLOR];
            float noise = w * (1 - col) + pk * col;
            noise = lpNoise.process(hpNoise.process(noise));
            noise = noise * noiseEnv.next() * 0.9f;
            sig = tonal + noise;
        }
        sig = hpOut.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[MP_DRIVE], 0.12f);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

- [ ] **Step 5: Register and dispatch**

As in Task 4 Step 5: `GDSP_ENGINE_METALLIC`, `kMetallicSlots`, `MP_SLOT_COUNT`, `MetallicVoice mp;` and `MetallicVoice::prepare`. Then run `xcodegen generate`.

- [ ] **Step 6: Measure, set the sweep table, run**

Same as Task 4 Step 6 (6 slots, `cut` 4096). Use `decay = 0.3` for the sweep params (pass `params:` to `StreamedSweep.ratio`). With the default 0.038 the hit is 0.3 s, but most of it is near silence.

- [ ] **Step 7: Move the hats' kit-sound tests**

Same as Task 4 Step 7, for hihat and openhat.

- [ ] **Step 8: Commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream MetallicPartials through the C++ voice pool"
```

---

### Task 7: LayeredTransient streams (structural params)

**Files:**
- Create: `Sources/GroovyDSP/LayeredTransient.h`, `Sources/GroovyDSP/LayeredTransient.cpp`, `Tests/GroovyBoxTests/LayeredStreamTests.swift`
- Modify: `Voices.h`, `Voices.cpp`, `EngineTable.cpp`, `Sources/GroovyBox/SynthEngines/LayeredTransient.swift`, `StreamedEngines.swift`, `Tests/GroovyBoxTests/ClapEngineTests.swift` (only if a seed-specific expectation changes), `GroovyBox.xcodeproj`

**Interfaces:** Produces `gdsp::LayeredVoice`, `kLayeredSlots` (structural: `body_layers`, `body_spread`, `air_start`) and `LayeredTransient.streamKind == GDSP_ENGINE_LAYERED`. `renderForTesting(sampleCount:sampleRate:params:seed: UInt64)` keeps its signature and calls `render(..., seed: UInt32(truncatingIfNeeded: seed))`.

**Noise streams:**
- Stream 0: smack white.
- Layer L (0...7): stream 1 + 2L is the pink (normalised over that layer's length), and stream 2 + 2L is the white.
- Stream 17: tone pink (normalised over toneN).
- Stream 18: air white.
- Stream 19: air pink (normalised over airN).

**aux:**
- [0...7] are the layer pink peaks.
- [8] is the tone pink peak.
- [9] is the air pink peak.
- [10...13] are the tone band-pass end state after pass 1 (x1, x2, y1, y2).

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/LayeredStreamTests.swift`: copy Task 4's `fidelity`, `sweep` and `hostile` tests for `LayeredTransient()` / `GDSP_ENGINE_LAYERED` (suite `"LayeredTransient stream"`). Run `sweep` only over target slots: `arguments: [0, 3, 4, 5, 6, 8, 9, 10, 11, 12]`. Replace `slotTable` with the version below and add:

```swift
    @Test("slot table matches; layout params are structural")
    func slotTable() {
        let e = Int32(GDSP_ENGINE_LAYERED)
        let structural: Set<String> = ["body_layers", "body_spread", "air_start"]
        #expect(Int(gdsp_slot_count(e)) == StreamedFidelity.continuousKeys(LayeredTransient()).count)
        for s in 0..<Int(gdsp_slot_count(e)) {
            let k = String(cString: gdsp_slot_key(e, Int32(s)))
            let r = LayeredTransient().paramRanges[k]!
            #expect(Double(gdsp_slot_lower(e, Int32(s))) == Double(Float(r.lowerBound)), "\(k)")
            #expect(Double(gdsp_slot_upper(e, Int32(s))) == Double(Float(r.upperBound)), "\(k)")
            #expect(Double(gdsp_slot_curve(e, Int32(s))) == ParamCurve.knobCurve(for: k), "\(k)")
            #expect((gdsp_slot_is_target(e, Int32(s)) == 0) == structural.contains(k), "\(k)")
        }
    }

    @Test("a binding to a structural param resolves inactive and the menu omits it")
    @MainActor
    func structuralBindingInactive() {
        var pattern = SequencerPattern()
        let clap = pattern.trackIndex(for: "clap")!
        pattern.tracks[clap].engine = LayeredTransient()
        let ti = Const.tracks.firstIndex(of: "clap")!
        let t = LFOTarget(trackIndex: ti, kind: .synth, param: "body_layers")
        #expect(StreamedEngines.synthSlot(for: t, in: pattern) == -1)
        #expect(!(StreamedEngines.targetKeys(for: LayeredTransient()) ?? []).contains("body_layers"))
        #expect(!StreamedEngines.isTarget("body_layers", engine: LayeredTransient()))
        #expect(StreamedEngines.isTarget("air_decay", engine: LayeredTransient()))
    }

    @Test("renderForTesting stays deterministic per seed")
    func renderForTestingSeeded() {
        let e = LayeredTransient()
        let a = e.renderForTesting(sampleCount: 22050, sampleRate: 44100, params: e.defaultParams, seed: 3)
        let b = e.renderForTesting(sampleCount: 22050, sampleRate: 44100, params: e.defaultParams, seed: 3)
        #expect(a == b)
    }
```

Check `LFOTarget`'s memberwise init and `SequencerPattern.trackIndex(for:)` against the B1 code (`SynthTargetTests.swift`) and match their shape.

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter "LayeredTransient stream"`
Expected: FAIL.

- [ ] **Step 3: Seed the Swift engine**

In `LayeredTransient.swift`:
- Add `import GroovyDSP` and `streamKind`.
- Replace `render`, `renderForTesting` and `renderInternal` with the seeded render (body = old `renderInternal`), the production wrapper (random `UInt32` seed) and `renderForTesting` routed as in the Interfaces block.
- In the body, replace every `using: &rng` draw:
  - Smack: `var smackRng = VoiceRng.stream(seed, 0)`, then `whiteNoise(sampleCount: smackN, rng: &smackRng)`.
  - Each layer: `var lp = VoiceRng.stream(seed, 1 + 2 * layer)` and `var lw = VoiceRng.stream(seed, 2 + 2 * layer)`, then `pinkNoise(into: &pinkBuf, count: layerN, rng: &lp)` and `whiteNoise(into: &whiteBuf, count: layerN, rng: &lw)`.
  - Tone: `var tr = VoiceRng.stream(seed, 17)` then `pinkNoise(into: &toneNoise, count: toneN, rng: &tr)`.
  - Air: `var aw = VoiceRng.stream(seed, 18)`, `var ap = VoiceRng.stream(seed, 19)`, then `whiteNoise(into: &whiteBuf, count: airN, rng: &aw)` and `pinkNoise(into: &pinkBuf, count: airN, rng: &ap)`.

Registry: `Entry(name: "LayeredTransient", kind: Int32(GDSP_ENGINE_LAYERED), discreteKeys: [])`. If `ClapEngineTests` pins exact sample values for a given seed, re-derive them from the new render and note it in the report. Its determinism and divergence tests must pass unchanged.

- [ ] **Step 4: The C++ voice**

`Sources/GroovyDSP/LayeredTransient.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum LTSlot : int {
    LT_SMACK_LEVEL = 0, LT_BODY_LAYERS, LT_BODY_SPREAD, LT_BODY_LEVEL, LT_TONE_FREQ, LT_TONE_DECAY,
    LT_TONE_LEVEL, LT_AIR_START, LT_AIR_DECAY, LT_AIR_COLOR, LT_AIR_LEVEL, LT_DRIVE, LT_FOLD_AMT,
    LT_SLOT_COUNT
};

/// Must match LayeredTransient.paramRanges and ParamCurve.knobCurve(for:).
/// body_layers, body_spread and air_start only set the layout: structural,
/// not LFO targets (plan ruling 2).
inline constexpr SlotInfo kLayeredSlots[LT_SLOT_COUNT] = {
    {"smack_level", 0, 1, 1}, {"body_layers", 3, 8, 1, false}, {"body_spread", 1, 80, 1, false},
    {"body_level", 0, 1, 1}, {"tone_freq", 800, 3000, 2}, {"tone_decay", 0.01f, 0.12f, 2},
    {"tone_level", 0, 1, 1}, {"air_start", 5, 80, 1, false}, {"air_decay", 0.03f, 0.35f, 2},
    {"air_color", 0, 1, 1}, {"air_level", 0, 1, 1}, {"drive", 0.5f, 6, 1}, {"fold_amt", 0, 0.8f, 1},
};

/// Sample layout of one clap, from the base params (Swift's stage loops).
struct LTLayout {
    int layers = 0;
    int start[8] = {}, len[8] = {};
    int smackN = 0, toneN = 0, airStart = 0, airN = 0;
    static LTLayout make(const float *cont, float sr, int n) GDSP_NONBLOCKING;
};

/// Streamed port of LayeredTransient.render (Swift), per sample.
struct LayeredVoice {
    LTLayout L;
    int hitLength = 22050, i = 0;
    float sr = 44100, gain = 1;
    float peaks[10] = {};
    Rng smackRng, layerPinkRng[8], layerWhiteRng[8], toneRng, airWhiteRng, airPinkRng;
    Pink layerPink[8], tonePink, airPink;
    Biquad smackBp, layerBp[8], toneBp1, toneBp2, airHp, hp;
    DecayEnv toneEnv, ringEnv, airEnv;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/LayeredTransient.cpp`:

```cpp
#include "LayeredTransient.h"

namespace gdsp {

namespace {
inline int imin(int a, int b) GDSP_NONBLOCKING { return a < b ? a : b; }
}

LTLayout LTLayout::make(const float *cont, float sr, int n) GDSP_NONBLOCKING {
    LTLayout o;
    o.smackN = imin(int(sr * 0.005f), n);
    int layers = int(cont[LT_BODY_LAYERS]);
    layers = layers < 1 ? 1 : (layers > 8 ? 8 : layers);
    int layerDuration = imin(int(sr * 0.05f), n);
    float spread = cont[LT_BODY_SPREAD];
    int denom = layers - 1 > 1 ? layers - 1 : 1;
    for (int l = 0; l < layers; ++l) {
        int offset = int(sr * spread * float(l) / float(denom) / 1000);
        int start = imin(int(sr * 0.004f) + offset, n);
        int len = imin(layerDuration, n - start);
        if (len <= 0) { break; }
        o.start[l] = start; o.len[l] = len; o.layers = l + 1;
    }
    o.toneN = imin(int(sr * 0.06f), n);
    o.airStart = imin(int(sr * cont[LT_AIR_START] / 1000), n);
    float airDecay = std::fmax(cont[LT_AIR_DECAY], 0.0001f);
    float airDuration = std::fmax(0.3f, airDecay * 5);
    o.airN = imin(int(sr * airDuration), n - o.airStart);
    return o;
}

void LayeredVoice::prepare(const float *cont, const int32_t *, uint32_t seed, float sr, float *aux) {
    int n = int(sr) / 2;
    LTLayout L = LTLayout::make(cont, sr, n);
    for (int l = 0; l < L.layers; ++l) { aux[l] = pinkPeak(seed, 1 + 2 * l, L.len[l]); }
    aux[8] = pinkPeak(seed, 17, L.toneN);
    aux[9] = L.airN > 0 ? pinkPeak(seed, 19, L.airN) : 1.0f;
    // Swift runs the tone band-pass twice over one buffer: pass 2 starts
    // from pass 1's end state (plan ruling 3).
    Rng r = streamRng(seed, 17);
    Pink p;
    Biquad bp;
    float tf = cont[LT_TONE_FREQ];
    bp.setBandpass(tf, tf * 1.2f, sr);
    for (int k = 0; k < L.toneN; ++k) { bp.process(p.next(r.bipolar()) / aux[8]); }
    aux[10] = bp.x1; aux[11] = bp.x2; aux[12] = bp.y1; aux[13] = bp.y2;
}

void LayeredVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    L = LTLayout::make(in.cont, sr, hitLength);
    for (int k = 0; k < 10; ++k) { peaks[k] = in.aux[k]; }
    smackRng = streamRng(in.seed, 0);
    smackBp.reset(); smackBp.setBandpass(2000, 3000, sr);
    for (int l = 0; l < 8; ++l) {
        layerPinkRng[l] = streamRng(in.seed, 1 + 2 * l);
        layerWhiteRng[l] = streamRng(in.seed, 2 + 2 * l);
        layerPink[l] = Pink{};
        layerBp[l].reset(); layerBp[l].setBandpass(600 + float(l) * 120, 2500, sr);
    }
    toneRng = streamRng(in.seed, 17); tonePink = Pink{};
    toneBp1.reset(); toneBp2.reset();
    toneBp2.x1 = in.aux[10]; toneBp2.x2 = in.aux[11]; toneBp2.y1 = in.aux[12]; toneBp2.y2 = in.aux[13];
    airWhiteRng = streamRng(in.seed, 18); airPinkRng = streamRng(in.seed, 19); airPink = Pink{};
    airHp.reset(); airHp.setHighpass(1200, sr);
    hp.reset(); hp.setHighpass(120, sr);
    toneEnv = DecayEnv{}; ringEnv = DecayEnv{}; airEnv = DecayEnv{};
}

float LayeredVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, LT_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    const int fadeIn = imin(int(sr * 0.003f), L.airN);
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            float tf = c[LT_TONE_FREQ];
            toneBp1.setBandpass(tf, tf * 1.2f, sr);
            toneBp2.setBandpass(tf, tf * 1.2f, sr);
            float airDecay = std::fmax(c[LT_AIR_DECAY], 0.0001f);
            toneEnv.set(std::fmax(c[LT_TONE_DECAY], 0.0001f), sr);
            ringEnv.set(airDecay * 0.7f, sr);
            airEnv.set(airDecay, sr);
        }
        float sig = 0;

        // Stage 1: smack.
        if (i < L.smackN) {
            float sm1 = smackBp.process(smackRng.bipolar());
            float t = float(i) / sr;
            float click = std::sin(2 * kSwiftPi * 1800 * t) * std::exp(-t / 0.001f) * 0.6f;
            float v = (sm1 + click) * expEnvAt(i, 0.003f, sr);
            if (c[LT_SMACK_LEVEL] > 0.001f) { sig = v * (c[LT_SMACK_LEVEL] * 1.8f) + sig; }
        }

        // Stage 2: staggered body layers.
        for (int l = 0; l < L.layers; ++l) {
            int j = i - L.start[l];
            if (j < 0 || j >= L.len[l]) { continue; }
            float pk = layerPink[l].next(layerPinkRng[l].bipolar()) / peaks[l];
            float w = layerWhiteRng[l].bipolar();
            float x = w * 0.3f + pk * 0.7f;
            float v = layerBp[l].process(x) * expEnvAt(j, 0.018f, sr);
            if (c[LT_BODY_LEVEL] > 0.001f) {
                sig = v * (c[LT_BODY_LEVEL] * (1.0f + float(l) * 0.12f) * 2.0f) + sig;
            }
        }

        // Stage 3: tone (band-pass twice; pass 2 continues pass 1's state).
        if (i < L.toneN) {
            float pk = tonePink.next(toneRng.bipolar()) / peaks[8];
            float v = toneBp2.process(toneBp1.process(pk)) * toneEnv.next();
            if (c[LT_TONE_LEVEL] > 0.001f) { sig = v * (c[LT_TONE_LEVEL] * 2.5f) + sig; }
        }

        // Stage 4: air.
        int j = i - L.airStart;
        if (L.airN > 0 && j >= 0 && j < L.airN) {
            float w = airWhiteRng.bipolar();
            float pk = airPink.next(airPinkRng.bipolar()) / peaks[9];
            float col = c[LT_AIR_COLOR];
            float an = airHp.process(pk * (1 - col) + w * col);
            float t = float(j) / sr;
            float ring = std::sin(2 * kSwiftPi * 3200.0f * t) * ringEnv.next() * 0.15f;
            float comb = (an + ring) * airEnv.next();
            float lvl = c[LT_AIR_LEVEL];
            if (lvl > 0.001f) {
                if (j < fadeIn) { sig = sig + comb * lvl * (float(j) / float(fadeIn)); }
                else { sig = comb * lvl + sig; }
            }
        }

        float fa = c[LT_FOLD_AMT];
        if (fa > 0.01f) { sig = waveFold(sig, 2.0f) * fa + sig * (1 - fa); }
        sig = hp.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[LT_DRIVE], 0.25f);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
```

Notes:
- Swift's tone `toneBP` is one filter object processed twice in place. Pass 1's coefficients and pass 2's are the same, and `toneBp2` mirrors pass 2.
- In Swift, pass 2 reads pass-1 outputs from the buffer, which equals the cascade at each sample.

- [ ] **Step 5: Register and dispatch**

As in Task 4 Step 5: `GDSP_ENGINE_LAYERED`, `kLayeredSlots`, `LT_SLOT_COUNT`, `LayeredVoice lt;` and `LayeredVoice::prepare`. Then run `xcodegen generate`.

- [ ] **Step 6: Measure, set the sweep table, run**

Same as Task 4 Step 6. Measure the 10 target slots with `cut` 2048; most clap energy sits in the first 80 ms.

- [ ] **Step 7: Move the clap's kit-sound tests**

Same as Task 4 Step 7, for the clap.

- [ ] **Step 8: Commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream LayeredTransient through the C++ voice pool"
```

---

### Task 8: Kit integration, allocation, CPU, docs

**Files:**
- Create: `Tests/GroovyBoxTests/StreamedKitTests.swift`
- Modify: `Tests/GroovyBoxTests/PipelineTests.swift`, `Tests/GroovyBoxTests/StreamedExportTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, `docs/engines/SYNTH_ENGINES.md`, `TODO.md`, `docs/testing.md`, `CLAUDE.md`, `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`

**Interfaces:**
- Consumes: everything above.
- Produces: per-engine pipeline and export coverage over the registry; the mixed-engine allocation test; benchmark numbers; docs.

- [ ] **Step 1: Write the integration tests**

`Tests/GroovyBoxTests/StreamedKitTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Streamed kit")
struct StreamedKitTests {

    static let percussion: [any SynthEngine] = [PitchSweepDrum(), DualOscNoise(), MetallicPartials(),
                                                LayeredTransient()]

    @Test("mixed engines on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixed() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        let engines: [any SynthEngine] = Self.percussion + [WaveguideEngine(), PitchSweepDrum()]
        for (t, e) in engines.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0.3,
                                          trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        var ev = [GDSPEvent](repeating: GDSPEvent(), count: 16)
        gdsp_alloc_counter_begin()
        for b in 0..<2_000 {
            var n = 0
            for t in 0..<6 where (b + t) % 3 == 0 {
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: t == 4 ? 9 : -1, velocity: 1, gain: 1, pan: 0,
                                  panRole: Int32(b % 3 - 1), stemB: Int32(b % 2))
                n += 1
            }
            if b % 7 == 0 {
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_CHOKE), track: 3, offset: 0, noteIndex: -1,
                                  velocity: 0, gain: 0, pan: 0, panRole: 0, stemB: 0)
                n += 1
            }
            for t in 0..<6 { for s in 0..<Int(GDSP_SYNTH_SLOTS) {
                offsets[t * Int(GDSP_SYNTH_SLOTS) + s] = sin(Double(b) * 0.3 + Double(s))
            } }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    gdsp_render(h, evp.baseAddress, Int32(n), ob.baseAddress, Int32(GDSP_SYNTH_SLOTS), nil, 512)
                }
            }
        }
        #expect(gdsp_alloc_counter_end() == 0)
        for t in 0..<6 {
            let out = UnsafeBufferPointer(start: gdsp_track_output(h, Int32(t), 0), count: 512)
            #expect(out.allSatisfy { $0.isFinite })
        }
    }

    @Test("five busy kit tracks never exceed 24 live voices")
    func voiceCap() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        for (t, e) in Self.percussion.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0, trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        for _ in 0..<200 {
            let ev = (0..<4).map { GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32($0), offset: 0,
                                             noteIndex: -1, velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0) }
            ev.withUnsafeBufferPointer { gdsp_render(h, $0.baseAddress, 4, nil, 0, nil, 128) }
            #expect(gdsp_active_voices(h) <= Int32(GDSP_VOICE_SLOTS))
            var live = 0
            for i in 0..<Int(GDSP_VOICE_SLOTS) where gdsp_debug_voice_track(h, Int32(i)) >= 0 { live += 1 }
            #expect(live <= Int(GDSP_VOICE_SLOTS))
        }
    }
}
```

Also check: does `gdsp_debug_voice_track` count fading voices? If the pool exposes no live / fading split, assert `gdsp_active_voices(h) <= 32`. Then add a pool probe, `int32_t gdsp_debug_live_voices(const GDSPHandle*)` (non-fading active voices), to `VoicePool.cpp` and the header, and assert `<= 24`.

In `PipelineTests` and `StreamedExportTests`, turn the B1 Waveguide cases into tests parameterised over `StreamedEngines.registry.map(\.name)`:
- **Pipeline:** "A Waveguide track is audible through the stream"; "a synth binding changes its output". For percussion, bind the engine's first target key.
- **Export:** "streamed track exports audio"; "synth LFO binding changes the exported streamed audio".
- Look up the engine by name in `SynthEngines.all`.

- [ ] **Step 2: Run them**

Run: `swift test --filter "Streamed kit"`, `swift test --filter Pipeline` and `swift test --filter StreamedExport`.
Expected: PASS. A failure here is a real integration bug in Tasks 1-7: fix it at its source and name the task in the report.

- [ ] **Step 3: CPU benchmark**

In `StreamingBenchmarkTests`, parameterise `wholeCallbackCPU` over the engine name: `["Waveguide", "PitchSweepDrum", "DualOscNoise", "MetallicPartials", "LayeredTransient"]`. Set every track to that engine. Bind 2 synth LFOs to the first two target keys (B1 binds them in the same function; follow its shape). Then run:

```bash
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
```

Record mean, p99 and max as a percentage of the 11.61 ms budget for each engine. Gate: max < 25% for every engine. If an engine misses, profile it with Instruments or a timer around `voiceRender`, optimise that engine (for example by hoisting `std::pow` out of the 16-sample update), and record the before and after.

- [ ] **Step 4: Release build check**

Run: `xcodebuild -project GroovyBox.xcodeproj -scheme Polytope -configuration Release build 2>&1 | tail -2`, then `nm` on the built binary filtered for `alloc_counter`.
Expected: BUILD SUCCEEDED, and no counter symbols (B1 rule).

- [ ] **Step 5: Docs**

- `docs/engines/SYNTH_ENGINES.md`: for each of the four engines, add "Streamed (C++, B2): every continuous param is an LFO target" plus its structural params (LayeredTransient). Add a short "Streamed engines" note on `prepare` / aux and noise streams.
- `TODO.md`: tick the B2 line. Add follow-ups found in this batch, with file references.
- `docs/testing.md`: add `GroovyDSPFoundationTests`, `VoiceRngTests`, the four `*StreamTests`, `StreamedKitTests`, and the `StreamedFidelity` / `StreamedSweep` / `CachedTestEngine` support files.
- `CLAUDE.md` GroovyDSP section:
  - Engines today: Waveguide, PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient.
  - Add the engine-table / `VoiceSet` / `prepare` description and `-ffp-contract=off`.
  - Add the layer rule from the spec: "new real-time DSP goes into C++; the Swift frontend-for-backend does setup, mapping and publishing only".
- Spec: set `Status:` to "B2 implemented (branch `feat/realtime-voices-b2`)". Append a "B2 results" section with the planning rulings 1-10 above, the fidelity numbers (worst RMS error per engine), the sweep k tables, the benchmark numbers, the handle size and any implementation rulings.

- [ ] **Step 6: Full suite and commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
git add -A Tests docs TODO.md CLAUDE.md Sources
git commit -m "docs: B2 results, streamed kit tests and benchmark"
```

## Manual checks for the user (after merge-ready)

`swift run`, default kit:
1. A/B kick, snare, hats and clap against the previous build: same character and level.
2. Bind an LFO to the kick's `body_freq`, the snare's `wire_tone`, the hats' `base_freq` and the clap's `tone_freq`: smooth sweeps, no clicks.
3. Closed hat cuts the open hat.
4. The clap's `body_layers`, `body_spread` and `air_start` knobs show no green ring in assign mode; the other clap knobs do.
5. Export a WAV with stems: all kit tracks present.
