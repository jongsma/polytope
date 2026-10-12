# Real-time voices B1 -- implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Waveguide renders in real time on a new C++ core, so LFOs can modulate every continuous Waveguide parameter (pitch included) inside a hit, live and in export.

**Architecture:**
- **C++ target.** A new C++20 target, `GroovyDSP`, exposes a plain C API.
- **Voice pool in C++.** It owns a streaming voice pool and a per-track mixer.
- **Swift sends events, C++ renders.** Once per audio block, Swift hands C++:
  - trigger and choke events from the step scan;
  - the synth-parameter LFO offsets;
  - the mix ramps.

  C++ then renders every streamed voice into per-track scratch buffers, which Swift adds into its track buffers.
- **Calibration replaces the cache render.** For streamed engines, `SampleCache` calibrates (one offline hit per note) and publishes a per-track setup, instead of rendering samples.

**Tech Stack:**
- Swift 6 (SwiftPM + xcodegen app target).
- C++20 subset: no exceptions, no RTTI, no heap or locks on the audio thread.
- clang `[[clang::nonblocking]]` with `-Wfunction-effects`.
- Swift Testing.

**Spec:** `docs/plans/2026-10-12-realtime-voices-b1-design.md`

## Global Constraints

**Build and toolchain**
- `GroovyDSP` C++ flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects`.
- The public API is one C header, `Sources/GroovyDSP/include/GroovyDSP.h`, wrapped in `extern "C"`.
- The Swift module does NOT enable C++ interop.
- Wire `GroovyDSP` into both `Package.swift` and `project.yml`. Run `xcodegen generate` and commit `GroovyBox.xcodeproj` whenever `project.yml` or the set of source files changes.
- The Xcode app build must keep working. Check it with `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build CODE_SIGNING_ALLOWED=NO`.

**Audio thread**
- Every function that runs on the audio thread is marked `GDSP_NONBLOCKING`. That covers `gdsp_render`, `gdsp_track_output`, `gdsp_active_voices` and everything they call.
- Setup functions are not marked and never run on the audio thread: create, destroy, publish, calibrate, render_hit, reset.
- No allocation, no locks and no ObjC bridging in the Swift render-callback code added by this plan.

**Sizes and limits**
- Voice pool: 24 live voices (32 slots, so stolen voices can fade).
- Steal fade: 88 samples (2 ms).
- Choke fade: 180 samples.
- Voice end: below -90 dBFS for 50 ms (2205 samples), or a maximum length of 22050 (percussion) / 44100 (tonal) samples.

**Waveguide**
- Continuous slot order: `wg_pitch, wg_excite_time, wg_brightness, wg_damping, wg_scatter, wg_nonlin, wg_detune, wg_position, wg_body, wg_drive, wg_hp, wg_mix`.
- Discrete slot 0: `wg_excite`.

**Calibration**
- `gain = peak > 0.0001 ? 1 / peak : 1`, where the peak is taken before saturation.
- Computed over 44100 samples for tonal engines, 22050 for percussion.
- Fixed calibration seed: `0x5EED`.

**Modulation**
- Offsets are in knob space: `denormalise(clamp(normalise(base) + offset))`, using `paramRanges` and `ParamCurve.knobCurve(for:)`. That is curve 2.0 for keys containing decay / time / pitch / freq, 1.0 otherwise.
- Pitch and detune glide the delay length at most `0.5` samples per sample.

**Project conventions**
- Naming: "Polytope" in user-facing strings, "GroovyBox" in code. Never change the bundle id, the session folder or the `.groovy` extension.
- No emojis. Commit prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:`, first line < 70 chars.
- Every commit message ends with:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q
  ```
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`). Run with `swift test` / `swift test --filter X`. The suite is at 770 passing tests on main before this plan starts (778 once `fix/preset-title-modal-tone` is merged).

## Rulings made while planning (copied into the spec in Task 8)

1. **Deterministic fidelity case.** Swift's `WaveguideEngine` draws its noise exciters from `Float.random` and cannot be seeded.
   - The deterministic fidelity case is therefore the **sine burst** (exciter 3).
   - The impulse, noise and filtered-noise exciters are compared by envelope and peak. This narrows the spec's "impulse with a fixed seed".
2. **Integer base length.** The unmodulated delay length keeps today's integer truncation, `Int(sr / pitch * (1 + detune / 2))`, so streamed and cached sound are identical.
   - When pitch or detune is modulated, the exact fractional length is used.
   - The switch between the two goes through the 0.5 samples/sample glide.
3. **Backward line is one sample.** In today's Waveguide, the backward line is effectively a one-sample delay: it reads the previous write. The port keeps that, so `detune` acts only through the forward length.
4. **Note index lookup.** On the audio thread, the note index for a tonal step comes from a static `[String: Int]` lookup (`StreamedEngines.noteIndex`). That is the same per-step string lookup the callback already does for `SampleCache.tonalHitSample`. Precomputing note indices is a later optimisation.
5. **The cache stops rendering streamed engines.** It calibrates and publishes setups instead. This is the spec's "single source of truth" for Waveguide.
6. **Choke and steal fades start at the block start**, matching today's `VoicePool.fadeOut` behaviour.
7. **Export keeps today's no-choke behaviour.** The existing export paths do not apply chokes either.
8. **Body and highpass coefficients** are recomputed every 16 samples from the interpolated frequency.

## Review Focus

1. **Knob drag while a note rings.** Turning a Waveguide knob while a long note rings must not click and must not change the ringing voice's level. Calibration is fixed per voice; params ramp. *Test:* Task 3 `baseParamChangeWhileRingingIsSmooth`.
2. **Engine switched away from Waveguide mid-pattern.** No crash. New hits come from the cache path. Ringing streamed voices finish. *Test:* Task 4 `engineSwitchMovesTrackOffStream`.
3. **Note on a step that is not in the note table** (a corrupt preset). It falls back to C2 and is never out of bounds. *Test:* Task 4 `unknownNoteFallsBackToC2`.
4. **More than 64 events in one block** (very short blocks with all 6 tracks multi-stem). The extras are dropped and nothing overflows. *Test:* Task 3 `eventOverflowIsDropped`.
5. **Synth binding to a key the new engine lacks after a sound preset loads.** The binding is kept but inactive, with no audio effect and no crash. *Test:* Task 5 `soundPresetEngineChangeDeactivatesBinding`.

---

### Task 1: GroovyDSP target scaffolding

**Files:**
- Create: `Sources/GroovyDSP/include/GroovyDSP.h`
- Create: `Sources/GroovyDSP/GroovyDSP.cpp`
- Create: `Sources/GroovyDSP/AllocCounter.cpp`
- Modify: `Package.swift`, `project.yml` (and regenerate `GroovyBox.xcodeproj`)
- Test: `Tests/GroovyBoxTests/GroovyDSPScaffoldTests.swift`

**Interfaces:**
- Produces:
  - the C header with the `GDSP_NONBLOCKING` macro;
  - `int32_t gdsp_abi_version(void)`, which returns `1`;
  - `void gdsp_alloc_counter_begin(void)` and `int64_t gdsp_alloc_counter_end(void)`. These are debug builds only; in release they return 0.
  - `import GroovyDSP` works from the Swift module.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import GroovyBox
import GroovyDSP

@Suite("GroovyDSP scaffold")
struct GroovyDSPScaffoldTests {
    @Test("C++ core links and answers")
    func links() {
        #expect(gdsp_abi_version() == 1)
    }

    @Test("allocation counter sees an allocation (positive control)")
    func allocCounterPositiveControl() {
        gdsp_alloc_counter_begin()
        let a = gdsp_debug_allocate_for_test(64)
        let n = gdsp_alloc_counter_end()
        #expect(a == 1)
        #expect(n >= 1)
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `swift test --filter GroovyDSPScaffold`
Expected: the build fails with `no such module 'GroovyDSP'`.

- [ ] **Step 3: Create the target**

`Sources/GroovyDSP/include/GroovyDSP.h`:

```c
// GroovyDSP: real-time C++ render core for Polytope (codebase GroovyBox).
// Plain C API so the Swift module does not need C++ interop.
#pragma once
#include <stdint.h>

#if defined(__cplusplus)
#define GDSP_NONBLOCKING [[clang::nonblocking]]
extern "C" {
#else
#define GDSP_NONBLOCKING
#endif

/// Bumped when the C API changes shape.
int32_t gdsp_abi_version(void);

/// Debug-only allocation counter (operator new / malloc on the calling
/// thread between begin and end). Release builds return 0.
void gdsp_alloc_counter_begin(void);
int64_t gdsp_alloc_counter_end(void);
/// Test positive control: allocates `bytes` with operator new, frees it,
/// returns 1.
int32_t gdsp_debug_allocate_for_test(int32_t bytes);

#if defined(__cplusplus)
}
#endif
```

`Sources/GroovyDSP/GroovyDSP.cpp`:

```cpp
#include "GroovyDSP.h"

extern "C" int32_t gdsp_abi_version(void) { return 1; }
```

`Sources/GroovyDSP/AllocCounter.cpp`:

```cpp
#include "GroovyDSP.h"
#include <atomic>
#include <cstdlib>
#include <new>

// Debug-only allocation counter. Counts operator new calls made on the
// thread that called gdsp_alloc_counter_begin, until gdsp_alloc_counter_end.
// The C++ render path must never allocate; tests assert a zero count.
#ifndef NDEBUG
namespace {
thread_local bool tCounting = false;
thread_local int64_t tCount = 0;
}

void *operator new(std::size_t n) {
    if (tCounting) { ++tCount; }
    if (void *p = std::malloc(n == 0 ? 1 : n)) { return p; }
    std::abort();
}
void *operator new[](std::size_t n) { return operator new(n); }
void operator delete(void *p) noexcept { std::free(p); }
void operator delete[](void *p) noexcept { std::free(p); }
void operator delete(void *p, std::size_t) noexcept { std::free(p); }
void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

extern "C" void gdsp_alloc_counter_begin(void) { tCount = 0; tCounting = true; }
extern "C" int64_t gdsp_alloc_counter_end(void) { tCounting = false; return tCount; }
#else
extern "C" void gdsp_alloc_counter_begin(void) {}
extern "C" int64_t gdsp_alloc_counter_end(void) { return 0; }
#endif

extern "C" int32_t gdsp_debug_allocate_for_test(int32_t bytes) {
    char *p = new char[bytes > 0 ? bytes : 1];
    p[0] = 1;
    int32_t r = p[0];
    delete[] p;
    return r;
}
```

In `Package.swift`, add the target and the dependency:

```swift
        .target(
            name: "GroovyDSP",
            path: "Sources/GroovyDSP",
            publicHeadersPath: "include",
            cxxSettings: [
                .unsafeFlags(["-fno-exceptions", "-fno-rtti",
                              "-Wfunction-effects", "-Werror=function-effects"]),
            ]
        ),
```

- Change the `GroovyBox` executable target to `dependencies: ["GroovyDSP"]`.
- Add `cxxLanguageStandard: .cxx20` to the `Package(...)` initializer.
- `unsafeFlags` is allowed in a root package.

In `project.yml`, add a static library target and make the app depend on it:

```yaml
  GroovyDSP:
    type: library.static
    platform: macOS
    deploymentTarget: "14.0"
    sources:
      - path: Sources/GroovyDSP
    settings:
      base:
        CLANG_CXX_LANGUAGE_STANDARD: c++20
        GCC_ENABLE_CPP_EXCEPTIONS: NO
        GCC_ENABLE_CPP_RTTI: NO
        OTHER_CPLUSPLUSFLAGS: "$(inherited) -Wfunction-effects -Werror=function-effects"
        HEADER_SEARCH_PATHS: "$(SRCROOT)/Sources/GroovyDSP/include"
        DEFINES_MODULE: YES
```

In the `GroovyBox` target, add:

```yaml
    dependencies:
      - target: GroovyDSP
```

and `SWIFT_INCLUDE_PATHS: "$(SRCROOT)/Sources/GroovyDSP/include"` to its `settings.base`. Also add `Sources/GroovyDSP/include/module.modulemap`:

```
module GroovyDSP {
    header "GroovyDSP.h"
    export *
}
```

SwiftPM also uses this modulemap when it is present in `include/`.

- [ ] **Step 4: Run the tests and confirm they pass; check the Xcode build and the nonblocking guard**

```bash
swift test --filter GroovyDSPScaffold
xcodegen generate
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build CODE_SIGNING_ALLOWED=NO 2>&1 | tail -3
```

Expected: the tests pass and the build ends with `** BUILD SUCCEEDED **`.

**Nonblocking guard, checked by hand.** Temporarily add this to `GroovyDSP.cpp`:

```cpp
#include <cstdlib>
extern "C" void gdsp_bad(void) GDSP_NONBLOCKING;
extern "C" void gdsp_bad(void) GDSP_NONBLOCKING { void *p = std::malloc(4); std::free(p); }
```

`swift build` must fail with "function with 'nonblocking' attribute must not call non-'nonblocking' function". Record the error line in the report, then remove the code.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyDSP Package.swift project.yml GroovyBox.xcodeproj Tests/GroovyBoxTests/GroovyDSPScaffoldTests.swift
git commit -m "feat: GroovyDSP C++ target with nonblocking checks"
```

---

### Task 2: Waveguide C++ core, offline render and fidelity

**Files:**
- Create: `Sources/GroovyDSP/DSPCore.h` (RNG, biquad, saturation and knob-space helpers; header-only)
- Create: `Sources/GroovyDSP/Waveguide.h`, `Sources/GroovyDSP/Waveguide.cpp`
- Create: `Sources/GroovyDSP/Engines.cpp` (engine registry, slot metadata, offline API)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`
- Test: `Tests/GroovyBoxTests/WaveguideStreamFidelityTests.swift`

**Interfaces:**
- Consumes: Task 1's header and macro.
- Produces (C API):
  - `GDSP_SYNTH_SLOTS = 32`
  - `GDSP_ENGINE_NONE = 0`, `GDSP_ENGINE_WAVEGUIDE = 1`
  - `typedef struct { float cont[32]; int32_t disc[4]; } GDSPParams;`
  - `int32_t gdsp_slot_count(int32_t engine)`
  - `const char *gdsp_slot_key(int32_t engine, int32_t slot)`
  - `float gdsp_slot_lower(...)`, `gdsp_slot_upper(...)`, `gdsp_slot_curve(int32_t engine, int32_t slot)`
  - `int32_t gdsp_engine_is_tonal(int32_t engine)`
  - `float gdsp_calibrate(int32_t engine, const GDSPParams *p, float noteHz, int32_t sampleRate)`
  - `int32_t gdsp_render_hit(int32_t engine, const GDSPParams *p, float noteHz, float gain, uint32_t seed, int32_t sampleRate, float *out, int32_t frames)`
- Produces (C++, used by Task 3):
  - `namespace gdsp { struct WaveguideVoice; }` with `trigger(...)` and `renderBlock(...)`, as defined below;
  - `gdsp::modulated(base, offset, lo, hi, curve)`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/WaveguideStreamFidelityTests.swift`:

```swift
import Testing
import Foundation
import Accelerate
@testable import GroovyBox
import GroovyDSP

@Suite("Waveguide stream fidelity")
struct WaveguideStreamFidelityTests {

    static let keys = ["wg_pitch", "wg_excite_time", "wg_brightness", "wg_damping",
                       "wg_scatter", "wg_nonlin", "wg_detune", "wg_position",
                       "wg_body", "wg_drive", "wg_hp", "wg_mix"]

    static func params(_ p: [String: Double]) -> GDSPParams {
        var out = GDSPParams()
        withUnsafeMutableBytes(of: &out.cont) { raw in
            let f = raw.bindMemory(to: Float.self)
            for (i, k) in keys.enumerated() { f[i] = Float(p[k] ?? 0) }
        }
        out.disc.0 = Int32(p["wg_excite"] ?? 0)
        return out
    }

    /// Streamed hit at `hz`, calibrated like the live path.
    static func streamed(_ p: [String: Double], hz: Float, frames: Int = 44100, seed: UInt32 = 7) -> [Float] {
        var gp = params(p)
        let gain = gdsp_calibrate(Int32(GDSP_ENGINE_WAVEGUIDE), &gp, hz, 44100)
        var out = [Float](repeating: 0, count: frames)
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(Int32(GDSP_ENGINE_WAVEGUIDE), &gp, hz, gain, seed, 44100,
                                b.baseAddress!, Int32(frames))
        }
        return out
    }

    static func reference(_ p: [String: Double], hz: Double, frames: Int = 44100) -> [Float] {
        var q = p
        q["note_hz"] = hz
        return WaveguideEngine().render(sampleCount: frames, sampleRate: 44100, params: q)
    }

    static func peak(_ x: [Float]) -> Float { x.map { abs($0) }.max() ?? 0 }

    static func relRMSdB(_ a: [Float], _ b: [Float]) -> Float {
        var e: Float = 0, r: Float = 0
        for i in 0..<min(a.count, b.count) { let d = a[i] - b[i]; e += d * d; r += a[i] * a[i] }
        return 10 * log10(max(e, 1e-30) / max(r, 1e-30))
    }

    static func envelopeDiffDB(_ a: [Float], _ b: [Float]) -> Float {
        let w = 441
        var total: Float = 0; var n: Float = 0
        var i = 0
        while i + w <= min(a.count, b.count) {
            var ea: Float = 0, eb: Float = 0
            for j in i..<(i + w) { ea += a[j] * a[j]; eb += b[j] * b[j] }
            if ea > 1e-8 || eb > 1e-8 {
                total += abs(10 * log10(max(ea, 1e-12) / max(eb, 1e-12))); n += 1
            }
            i += w
        }
        return n > 0 ? total / n : 0
    }

    static let base = WaveguideEngine().defaultParams

    @Test("slot table matches the Swift engine (keys, ranges, curves)")
    func slotTable() {
        let e = Int32(GDSP_ENGINE_WAVEGUIDE)
        #expect(gdsp_slot_count(e) == 12)
        for (i, k) in Self.keys.enumerated() {
            #expect(String(cString: gdsp_slot_key(e, Int32(i))) == k)
            let r = WaveguideEngine().paramRanges[k]!
            #expect(Double(gdsp_slot_lower(e, Int32(i))) == Double(Float(r.lowerBound)))
            #expect(Double(gdsp_slot_upper(e, Int32(i))) == Double(Float(r.upperBound)))
            #expect(Double(gdsp_slot_curve(e, Int32(i))) == ParamCurve.knobCurve(for: k))
        }
        #expect(gdsp_engine_is_tonal(e) == 1)
    }

    @Test("sine-burst exciter matches the cached render", arguments: [
        (220.0, 0.0, 1.5), (65.0, 0.6, 4.0), (440.0, 0.2, 8.0),
    ])
    func sineBurstMatches(hz: Double, nonlin: Double, drive: Double) {
        var p = Self.base
        p["wg_excite"] = 3; p["wg_nonlin"] = nonlin; p["wg_drive"] = drive
        let ref = Self.reference(p, hz: hz)
        let got = Self.streamed(p, hz: Float(hz))
        #expect(Self.relRMSdB(ref, got) <= -60, "rms err \(Self.relRMSdB(ref, got)) dB")
        #expect(abs(20 * log10(Self.peak(got) / Self.peak(ref))) <= 0.1)
    }

    @Test("noise exciters match envelope and peak", arguments: [0, 1, 2])
    func noiseExcitersMatch(excite: Int) {
        var p = Self.base
        p["wg_excite"] = Double(excite)
        let ref = Self.reference(p, hz: 110)
        let got = Self.streamed(p, hz: 110)
        #expect(Self.envelopeDiffDB(ref, got) <= 1.0, "env \(Self.envelopeDiffDB(ref, got))")
        #expect(abs(20 * log10(Self.peak(got) / Self.peak(ref))) <= 0.1)
    }

    @Test("same seed renders identically; different seeds differ for noise")
    func seeded() {
        let a = Self.streamed(Self.base, hz: 110, seed: 1)
        let b = Self.streamed(Self.base, hz: 110, seed: 1)
        let c = Self.streamed(Self.base, hz: 110, seed: 2)
        #expect(a == b)
        #expect(a != c)
    }
}
```

The noise-exciter peak check passes only because both sides normalise to the same pre-saturation peak (calibration). That is the point of the test.

- [ ] **Step 2: Run it and confirm it fails**

Run: `swift test --filter WaveguideStreamFidelity`
Expected: compile failure, `cannot find 'GDSPParams'`.

- [ ] **Step 3: Implement the DSP helpers (`Sources/GroovyDSP/DSPCore.h`)**

```cpp
#pragma once
#include <cmath>
#include <cstdint>
#include "GroovyDSP.h"

namespace gdsp {

/// SplitMix64, same algorithm as the Swift SplitMix64.
struct Rng {
    uint64_t state;
    explicit Rng(uint64_t seed = 0) : state(seed) {}
    uint64_t next() GDSP_NONBLOCKING {
        state += 0x9E3779B97F4A7C15ull;
        uint64_t z = state;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }
    /// Uniform in [-1, 1].
    float bipolar() GDSP_NONBLOCKING {
        return float((next() >> 40) * (1.0 / double(1ull << 24))) * 2.0f - 1.0f;
    }
};

/// Direct-form-I biquad with the coefficient formulas of the Swift
/// BiquadFilter. Coefficient updates keep state (no clicks on sweeps).
struct Biquad {
    float b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

    void reset() GDSP_NONBLOCKING { x1 = x2 = y1 = y2 = 0; }

    void setHighpass(float cutoff, float sr, float q = 0.707f) GDSP_NONBLOCKING {
        float w0 = 2.0f * float(M_PI) * std::fmin(cutoff, sr * 0.49f) / sr;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f + cosw0) / 2.0f) / a0;
        b1 = (-(1.0f + cosw0)) / a0;
        b2 = ((1.0f + cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    void setBandpass(float center, float bandwidth, float sr) GDSP_NONBLOCKING {
        float w0 = 2.0f * float(M_PI) * std::fmin(center, sr * 0.49f) / sr;
        float bw = std::fmax(bandwidth, 0.1f);
        float q = center / bw;
        float alpha = std::sin(w0) / (2.0f * std::fmax(q, 0.1f));
        float a0 = 1.0f + alpha;
        b0 = alpha / a0;
        b1 = 0;
        b2 = -alpha / a0;
        a1 = (-2.0f * std::cos(w0)) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    float process(float x0) GDSP_NONBLOCKING {
        float y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return y0;
    }
};

/// Per-sample port of the Swift asymmetricSaturation(drive:, asymmetry: 0).
inline float saturate(float s, float drive) GDSP_NONBLOCKING {
    float d = std::fmax(drive, 0.01f);
    float hardness = std::fmin(std::fmax((d - 1.5f) / 3.0f, 0.0f), 0.7f);
    float x = s * d;
    float soft = std::tanh(x);
    float hard = std::fmax(-1.0f, std::fmin(1.0f, x));
    float y = soft * (1.0f - hardness) + hard * hardness;
    float denom = std::tanh(d) * (1.0f - hardness) + std::fmin(d, 1.0f) * hardness + 0.0001f;
    return y / denom;
}

/// Knob-space modulation, same math as Swift ParamCurve + ModTarget.modulated.
inline float modulated(float base, double offset, float lo, float hi, float curve) GDSP_NONBLOCKING {
    if (offset == 0.0) { return base; }
    double span = double(hi) - double(lo);
    if (!(span > 0)) { return base; }
    double lin = (double(base) - lo) / span;
    lin = lin < 0 ? 0 : (lin > 1 ? 1 : lin);
    double n = curve == 1.0f ? lin : std::pow(lin, 1.0 / curve);
    n += offset;
    n = n < 0 ? 0 : (n > 1 ? 1 : n);
    double shaped = curve == 1.0f ? n : std::pow(n, double(curve));
    return float(lo + shaped * span);
}

} // namespace gdsp
```

- [ ] **Step 4: Implement the Waveguide voice (`Waveguide.h` / `Waveguide.cpp`)**

`Sources/GroovyDSP/Waveguide.h`:

```cpp
#pragma once
#include "DSPCore.h"

namespace gdsp {

enum WGSlot : int {
    WG_PITCH = 0, WG_EXCITE_TIME, WG_BRIGHTNESS, WG_DAMPING, WG_SCATTER, WG_NONLIN,
    WG_DETUNE, WG_POSITION, WG_BODY, WG_DRIVE, WG_HP, WG_MIX, WG_SLOT_COUNT
};

/// One streamed Waveguide voice. All storage is inline (no heap).
/// Port of WaveguideEngine.render, per sample (see plan rulings 2 and 3).
struct WaveguideVoice {
    static constexpr int kLineCap = 4096;            // >= 44100/20 * 1.05
    static constexpr int kExciterCap = 4416;         // >= 0.1 s at 44.1 kHz
    float line[kLineCap];
    float exciter[kExciterCap];
    int exciterN = 0;
    int32_t time = 0;          // samples since trigger (write index)
    float length = 2;          // current forward length (slewed)
    float lp = 0, tape = 0, prevReflected = 0;
    Biquad body, hp;
    float sr = 44100;
    float gain = 1;            // calibration 1/peak (fixed for the voice)
    float basePitch = 220;     // the voice's own unmodulated pitch
    // Previous block's live values for per-sample ramps.
    float prev[WG_SLOT_COUNT];
    bool hasPrev = false;

    /// Exact target length for a pitch / detune. `integer` reproduces the
    /// Swift engine's truncation (unmodulated path, ruling 2).
    static float targetLength(float sr, float pitch, float detune, bool integer) GDSP_NONBLOCKING;

    void trigger(const float *cont, int excite, float pitch, float gainIn, uint32_t seed, float sampleRate) GDSP_NONBLOCKING;

    /// Render `frames` mono samples into `out`. `live` holds this block's
    /// modulated slot values. `pitchModulated` / `detuneModulated` select
    /// the fractional length path. Returns the peak magnitude of the block
    /// output (used by the voice-end detector).
    float renderBlock(const float *live, bool pitchModulated, bool detuneModulated,
                      float *out, int frames) GDSP_NONBLOCKING;

    /// Calibration helper: same as renderBlock but writes the
    /// pre-saturation signal (after HP) instead of the final output.
    void renderPreSaturation(const float *live, float *out, int frames) GDSP_NONBLOCKING;

private:
    float processSample(float b, float damping, float scatter, float nonlin,
                        float bodyMix, float wet, float &preSat) GDSP_NONBLOCKING;
    void updateFilters(float pitch, float hpHz) GDSP_NONBLOCKING;
};

} // namespace gdsp
```

`Sources/GroovyDSP/Waveguide.cpp`:

```cpp
#include "Waveguide.h"
#include <cstring>

namespace gdsp {

float WaveguideVoice::targetLength(float sr, float pitch, float detune, bool integer) {
    float base = sr / std::fmax(pitch, 20.0f);
    float len = base * (1.0f + detune / 2.0f);
    if (integer) { len = float(int(len)); }
    return std::fmax(2.0f, std::fmin(len, float(kLineCap - 4)));
}

void WaveguideVoice::updateFilters(float pitch, float hpHz) {
    body.setBandpass(pitch, pitch * 0.5f, sr);
    hp.setHighpass(hpHz, sr);
}

void WaveguideVoice::trigger(const float *cont, int excite, float pitch, float gainIn,
                             uint32_t seed, float sampleRate) {
    sr = sampleRate;
    gain = gainIn;
    basePitch = pitch;
    std::memset(line, 0, sizeof(line));
    time = 0; lp = 0; tape = 0; prevReflected = 0;
    body.reset(); hp.reset();
    updateFilters(pitch, cont[WG_HP]);
    hasPrev = false;

    float detune = cont[WG_DETUNE];
    length = targetLength(sr, pitch, detune, true);
    int L = int(length);

    // Exciter (port of generateExciter).
    float attack = std::fmax(cont[WG_EXCITE_TIME], 0.0001f);
    exciterN = int(sr * attack);
    if (exciterN > kExciterCap) { exciterN = kExciterCap; }
    Rng rng(uint64_t(seed) * 0x9E3779B97F4A7C15ull + 1);
    for (int i = 0; i < exciterN; ++i) {
        float env = exciterN > 1 ? 1.0f - float(i) / float(exciterN - 1) : 1.0f;
        float v = 0;
        switch (excite) {
        case 0: v = rng.bipolar(); break;
        case 1: v = (i == 0) ? 1.0f : rng.bipolar(); break;
        case 3: v = std::sin(2.0f * float(M_PI) * pitch * float(i) / sr); break;
        default: break;
        }
        // Impulse: the spike itself is not enveloped (env[0] == 1 anyway).
        exciter[i] = v * env;
    }
    if (excite == 2) {
        // Filtered noise: pink noise, normalised, bandpassed, enveloped.
        float b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0, peak = 0;
        for (int i = 0; i < exciterN; ++i) {
            float white = rng.bipolar();
            b0 = 0.99886f * b0 + white * 0.0555179f;
            b1 = 0.99332f * b1 + white * 0.0750759f;
            b2 = 0.96900f * b2 + white * 0.1538520f;
            b3 = 0.86650f * b3 + white * 0.3104856f;
            b4 = 0.55000f * b4 + white * 0.5329522f;
            b5 = -0.7616f * b5 - white * 0.0168980f;
            float o = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362f;
            b6 = white * 0.115926f;
            exciter[i] = o;
            peak = std::fmax(peak, std::fabs(o));
        }
        Biquad bp; bp.setBandpass(pitch, pitch * 1.5f, sr);
        for (int i = 0; i < exciterN; ++i) {
            float env = exciterN > 1 ? 1.0f - float(i) / float(exciterN - 1) : 1.0f;
            float x = peak > 0.0001f ? exciter[i] / peak : exciter[i];
            exciter[i] = bp.process(x) * env;
        }
    }

    // Prefill: Swift's initial forward-line slot k is read at step k, so it
    // is stored as if written at time k - L (ruling 2: L is the integer length).
    float content[kLineCap];
    std::memset(content, 0, sizeof(float) * size_t(L));
    int inject = int(float(L) * cont[WG_POSITION]);
    inject = inject < 0 ? 0 : (inject > L - 1 ? L - 1 : inject);
    for (int i = 0; i < exciterN; ++i) { content[(inject + i) % L] += exciter[i]; }
    for (int k = 0; k < L; ++k) { line[(k - L) & (kLineCap - 1)] = content[k]; }
}

float WaveguideVoice::processSample(float b, float damping, float scatter, float nonlin,
                                    float bodyMix, float wet, float &preSat) {
    // Fractional forward read at time - length.
    float t = float(time) - length;
    int i0 = int(std::floor(t));
    float frac = t - float(i0);
    float s0 = line[i0 & (kLineCap - 1)];
    float s1 = line[(i0 + 1) & (kLineCap - 1)];
    float fwdOut = s0 + (s1 - s0) * frac;

    lp = b * fwdOut + (1.0f - b) * lp;
    float reflected = lp * damping;
    float bwdOut = prevReflected;          // ruling 3: one-sample backward line
    prevReflected = reflected;

    float scatterAmount = scatter * scatter * scatter * 0.3f;
    float fb = bwdOut * (1.0f - scatterAmount);
    if (nonlin > 0.001f) {
        float shaped = std::tanh(fb * 1.5f);
        float wetAmount = nonlin * 0.30f;
        fb = fb * (1.0f - wetAmount) + shaped * wetAmount;
        float tapeCutoff = 1.0f - nonlin * 0.6f;
        tape = tapeCutoff * fb + (1.0f - tapeCutoff) * tape;
        fb = tape;
    }
    fb = std::fmax(-0.95f, std::fmin(0.95f, fb));
    line[time & (kLineCap - 1)] = fb;

    float sig = fwdOut;
    float bp = body.process(sig);
    if (bodyMix > 0.001f) { sig = sig * (1.0f - bodyMix) + bp * bodyMix; }
    float dry = time < exciterN ? exciter[time] : 0.0f;
    float mixed = sig * wet + dry * (1.0f - wet);
    preSat = hp.process(mixed);
    ++time;
    return preSat;
}
```

`renderBlock` (in the same file) ramps every per-sample slot from `prev` to `live` across the block. Its rules:

- The ramped slots are brightness, damping, scatter, nonlin, body, drive, hp and mix (spec section 4).
- On the first block after a trigger, `prev = live`.
- Every 16 samples, the body/HP coefficients are recomputed from the interpolated pitch and hp (ruling 8).
- When `pitchModulated || detuneModulated`, the line length glides toward `targetLength(sr, livePitch, liveDetune, false)` at 0.5 samples per sample. Otherwise it glides toward the integer length, so it settles exactly there.
- `livePitch` is `live[WG_PITCH]`. The voice pool resolves it from the voice's `basePitch` (Task 3).

```cpp
float WaveguideVoice::renderBlock(const float *live, bool pitchModulated, bool detuneModulated,
                                  float *out, int frames) {
    if (!hasPrev) { for (int s = 0; s < WG_SLOT_COUNT; ++s) prev[s] = live[s]; hasPrev = true; }
    float target = targetLength(sr, live[WG_PITCH], live[WG_DETUNE], !(pitchModulated || detuneModulated));
    float peak = 0;
    float inv = frames > 0 ? 1.0f / float(frames) : 0;
    for (int i = 0; i < frames; ++i) {
        float x = float(i + 1) * inv;
        auto ramp = [&](int s) GDSP_NONBLOCKING { return prev[s] + (live[s] - prev[s]) * x; };
        if ((i & 15) == 0) {
            float pitchNow = prev[WG_PITCH] + (live[WG_PITCH] - prev[WG_PITCH]) * x;
            updateFilters(pitchNow, ramp(WG_HP));
        }
        float d = target - length;
        length += d > 0.5f ? 0.5f : (d < -0.5f ? -0.5f : d);
        float pre = 0;
        processSample(ramp(WG_BRIGHTNESS), ramp(WG_DAMPING), ramp(WG_SCATTER), ramp(WG_NONLIN),
                      ramp(WG_BODY), ramp(WG_MIX), pre);
        float y = saturate(pre * gain, ramp(WG_DRIVE)) * 0.5f;
        out[i] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    for (int s = 0; s < WG_SLOT_COUNT; ++s) prev[s] = live[s];
    return peak;
}

void WaveguideVoice::renderPreSaturation(const float *live, float *out, int frames) {
    for (int i = 0; i < frames; ++i) {
        if ((i & 15) == 0) { updateFilters(live[WG_PITCH], live[WG_HP]); }
        float pre = 0;
        processSample(live[WG_BRIGHTNESS], live[WG_DAMPING], live[WG_SCATTER], live[WG_NONLIN],
                      live[WG_BODY], live[WG_MIX], pre);
        out[i] = pre;
    }
}

} // namespace gdsp
```

**About the `ramp` lambda.** Lambdas carry no function-effect annotation, so they can trip `-Werror=function-effects`. If they do, the brief's lambda marking may not compile; in that case replace `ramp(s)` with an inline `float rampAt(int s, float x) const GDSP_NONBLOCKING` member.

**About the cached-render comparison.** `processSample` already sets the coefficients from the live pitch every 16 samples. The cached render sets body/HP coefficients once for the whole hit at the base pitch, which is the same for an unmodulated voice. The fidelity test pins this.

- [ ] **Step 5: Implement the registry, slot metadata and offline API (`Engines.cpp` + header)**

Add to `GroovyDSP.h` (inside `extern "C"`):

```c
enum { GDSP_SYNTH_SLOTS = 32 };
enum { GDSP_ENGINE_NONE = 0, GDSP_ENGINE_WAVEGUIDE = 1 };

typedef struct {
    float cont[32];      /* continuous params, engine slot order */
    int32_t disc[4];     /* discrete params (Waveguide: disc[0] = excite) */
} GDSPParams;

int32_t gdsp_slot_count(int32_t engine);
const char *gdsp_slot_key(int32_t engine, int32_t slot);
float gdsp_slot_lower(int32_t engine, int32_t slot);
float gdsp_slot_upper(int32_t engine, int32_t slot);
float gdsp_slot_curve(int32_t engine, int32_t slot);
int32_t gdsp_engine_is_tonal(int32_t engine);

/* Off the audio thread. Renders one whole hit with base params (no LFO,
   seed 0x5EED) and returns the calibration gain 1/peak (pre-saturation). */
float gdsp_calibrate(int32_t engine, const GDSPParams *params, float noteHz, int32_t sampleRate);

/* Off the audio thread. Renders one whole hit into out[frames] with a
   given gain and seed. Returns 1 on success, 0 for an unknown engine. */
int32_t gdsp_render_hit(int32_t engine, const GDSPParams *params, float noteHz, float gain,
                        uint32_t seed, int32_t sampleRate, float *out, int32_t frames);
```

`Sources/GroovyDSP/Engines.cpp`:

```cpp
#include "GroovyDSP.h"
#include "Waveguide.h"
#include <memory>

namespace {
struct Slot { const char *key; float lo; float hi; float curve; };
// Must match WaveguideEngine.paramRanges and ParamCurve.knobCurve(for:).
const Slot kWG[gdsp::WG_SLOT_COUNT] = {
    {"wg_pitch", 20, 4000, 2}, {"wg_excite_time", 0.0005f, 0.1f, 2},
    {"wg_brightness", 0.05f, 1, 1}, {"wg_damping", 0.8f, 0.9999f, 1},
    {"wg_scatter", 0, 1, 1}, {"wg_nonlin", 0, 1, 1}, {"wg_detune", 0, 0.1f, 1},
    {"wg_position", 0.01f, 0.99f, 1}, {"wg_body", 0, 1, 1}, {"wg_drive", 0.5f, 11, 1},
    {"wg_hp", 10, 800, 1}, {"wg_mix", 0, 1, 1},
};
const Slot *slot(int32_t e, int32_t s) {
    if (e == GDSP_ENGINE_WAVEGUIDE && s >= 0 && s < gdsp::WG_SLOT_COUNT) return &kWG[s];
    return nullptr;
}
}

extern "C" int32_t gdsp_slot_count(int32_t e) { return e == GDSP_ENGINE_WAVEGUIDE ? gdsp::WG_SLOT_COUNT : 0; }
extern "C" const char *gdsp_slot_key(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->key : ""; }
extern "C" float gdsp_slot_lower(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->lo : 0; }
extern "C" float gdsp_slot_upper(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->hi : 0; }
extern "C" float gdsp_slot_curve(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->curve : 1; }
extern "C" int32_t gdsp_engine_is_tonal(int32_t e) { return e == GDSP_ENGINE_WAVEGUIDE ? 1 : 0; }

extern "C" float gdsp_calibrate(int32_t e, const GDSPParams *p, float noteHz, int32_t sr) {
    if (e != GDSP_ENGINE_WAVEGUIDE || !p) return 1;
    auto v = std::make_unique<gdsp::WaveguideVoice>();
    v->trigger(p->cont, p->disc[0], noteHz, 1.0f, 0x5EED, float(sr));
    int frames = gdsp_engine_is_tonal(e) ? sr : sr / 2;
    auto buf = std::make_unique<float[]>(size_t(frames));
    float live[gdsp::WG_SLOT_COUNT];
    for (int s = 0; s < gdsp::WG_SLOT_COUNT; ++s) live[s] = p->cont[s];
    live[gdsp::WG_PITCH] = noteHz;
    v->renderPreSaturation(live, buf.get(), frames);
    float peak = 0;
    for (int i = 0; i < frames; ++i) peak = std::fmax(peak, std::fabs(buf[i]));
    return peak > 0.0001f ? 1.0f / peak : 1.0f;
}

extern "C" int32_t gdsp_render_hit(int32_t e, const GDSPParams *p, float noteHz, float gain,
                                   uint32_t seed, int32_t sr, float *out, int32_t frames) {
    if (e != GDSP_ENGINE_WAVEGUIDE || !p || !out) return 0;
    auto v = std::make_unique<gdsp::WaveguideVoice>();
    v->trigger(p->cont, p->disc[0], noteHz, gain, seed, float(sr));
    float live[gdsp::WG_SLOT_COUNT];
    for (int s = 0; s < gdsp::WG_SLOT_COUNT; ++s) live[s] = p->cont[s];
    live[gdsp::WG_PITCH] = noteHz;
    int done = 0;
    while (done < frames) {
        int n = frames - done < 512 ? frames - done : 512;
        v->renderBlock(live, false, false, out + done, n);
        done += n;
    }
    return 1;
}
```

**Calibration and render use the same seed.** The calibration renders with seed `0x5EED`, so for the noise exciters the streamed peak (any seed) only matches the cached peak statistically. The test's `<= 0.1 dB` peak tolerance holds because the HP output's peak over a whole hit is dominated by the resonance, not the noise grain. If the noise-exciter peak check fails by a small margin, report the measured spread. Do not change the tolerance without a recorded ruling.

- [ ] **Step 6: Run the tests and confirm they pass**

Run: `swift test --filter WaveguideStreamFidelity`, then `swift test`.
Expected: PASS, and the full suite is green.

- [ ] **Step 7: Commit**

```bash
xcodegen generate
git add Sources/GroovyDSP Tests/GroovyBoxTests/WaveguideStreamFidelityTests.swift GroovyBox.xcodeproj
git commit -m "feat: Waveguide streaming voice in C++ with calibration"
```

---

### Task 3: Streaming voice pool, track setups and block render

**Files:**
- Create: `Sources/GroovyDSP/VoicePool.h`, `Sources/GroovyDSP/VoicePool.cpp`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`
- Test: `Tests/GroovyBoxTests/StreamingVoicePoolTests.swift`

**Interfaces:**
- Consumes: Task 2's `WaveguideVoice`, `modulated`, the slot metadata, `GDSPParams`.
- Produces (C API):

```c
enum { GDSP_MAX_TRACKS = 6, GDSP_MAX_FRAMES = 4096, GDSP_NOTE_COUNT = 21,
       GDSP_MAX_EVENTS = 64, GDSP_LIVE_VOICES = 24, GDSP_VOICE_SLOTS = 32 };
enum { GDSP_EVENT_TRIGGER = 0, GDSP_EVENT_CHOKE = 1 };
enum { GDSP_PAN_SINGLE = 0, GDSP_PAN_STEM_A = -1, GDSP_PAN_STEM_B = 1 };

typedef struct {
    int32_t engine;                 /* GDSP_ENGINE_*; NONE ignores triggers */
    GDSPParams base;                /* single / stem A */
    GDSPParams drifted;             /* stem B (== base when no drift) */
    float noteHz[21];
    float gain[21];                 /* calibration per note; percussion uses [0] */
    float gainDrifted[21];
} GDSPTrackSetup;

typedef struct {
    int32_t type;      /* TRIGGER / CHOKE */
    int32_t track;
    int32_t offset;    /* sample offset in this block */
    int32_t noteIndex; /* 0..20, or -1 for percussion */
    float velocity;
    float gain;        /* track gain at trigger */
    float pan;         /* voice pan (stems: -+panSpread) */
    int32_t panRole;   /* GDSP_PAN_* */
    int32_t stemB;     /* 1 = use drifted params + gainDrifted */
} GDSPEvent;

typedef struct {
    int32_t active;
    float gain0, gain1, pan0, pan1, spread0, spread1;
} GDSPMixRamp;

typedef struct GDSPHandle GDSPHandle;

GDSPHandle *gdsp_create(int32_t sampleRate);
void gdsp_destroy(GDSPHandle *h);
/* Main thread. Seqlock publish: the audio thread picks it up next block. */
void gdsp_publish_track(GDSPHandle *h, int32_t track, const GDSPTrackSetup *setup);
/* Stop every voice (export / tests). Not on the audio thread. */
void gdsp_reset(GDSPHandle *h);

/* Audio thread. synthOffsets: per-track rows of GDSP_SYNTH_SLOTS doubles,
   track t at synthOffsets + t * offsetStride (may be NULL = no modulation).
   ramps: GDSP_MAX_TRACKS entries (may be NULL). */
void gdsp_render(GDSPHandle *h, const GDSPEvent *events, int32_t eventCount,
                 const double *synthOffsets, int32_t offsetStride,
                 const GDSPMixRamp *ramps, int32_t frames) GDSP_NONBLOCKING;
const float *gdsp_track_output(const GDSPHandle *h, int32_t track, int32_t channel) GDSP_NONBLOCKING;
int32_t gdsp_active_voices(const GDSPHandle *h) GDSP_NONBLOCKING;

/* Test-only probes. */
float gdsp_debug_voice_length(const GDSPHandle *h, int32_t voiceSlot);
int32_t gdsp_debug_voice_track(const GDSPHandle *h, int32_t voiceSlot);
```

**Pool rules** (in `VoicePool.cpp`):

- **Handle.** `GDSPHandle` holds `WaveguideVoice voices[32]` plus per-slot bookkeeping:
  - `active`, `track`, `fading`, `fadeLen`, `fadeLeft`, `age` (a trigger counter), `silentRun`, `samplesPlayed`, `maxLength`
  - `pan`, `panRole`, `velocity`, `trackGain`, `stemB`, `startOffset`
  - `out[6][2][4096]` scratch, and `tmp[4096]`
  - per track: `GDSPTrackSetup setup[2]` with a `std::atomic<uint32_t> seq` seqlock, the working copy `cur[6]` and `seed[6]`

  Everything is allocated in `gdsp_create` with `new`, never later.
- **Seqlock publish.**
  - The writer: `seq++` (odd, release), `memcpy` into `pending[track]`, then `seq++` (even, release).
  - The reader, at the start of a block per track: load `seq` (acquire). If it is even and differs from the last-seen value, `memcpy` `pending` into `cur`, then reload `seq`. If it changed, keep the previous `cur` and retry next block.
  - Never loop.
- **Events.** `eventCount` is clamped to 64. For each event, in order:
  - **CHOKE:** every active voice of that track starts a 180-sample linear fade from the block start (ruling 6).
  - **TRIGGER:**
    - If `cur[track].engine == NONE`, ignore it.
    - Otherwise pick a free slot. When `liveCount >= 24`, steal: start an 88-sample fade on the oldest non-fading voice, then take a free slot. If none is free, hard-reuse the oldest fading slot.
    - Trigger it with:
      - params `stemB ? drifted : base`;
      - `noteHz = noteIndex >= 0 ? noteHz[noteIndex] : params.cont[WG_PITCH]`;
      - `gain = stemB ? gainDrifted[ni] : gain[ni]`, where `ni = max(noteIndex, 0)`;
      - `seed = seed[track]++`;
      - `startOffset = event.offset`.
    - Set `maxLength`: 44100 for tonal engines, 22050 for percussion.
- **Live params, per voice per block.**
  - Start from `p = (stemB ? cur.drifted : cur.base).cont`.
  - For each slot `s`, take `off = synthOffsets ? row[s] : 0` and set `live[s] = modulated(p[s], off, lo, hi, curve)`.
  - Pitch is special: `live[WG_PITCH] = modulated(voice.basePitch, row[WG_PITCH], 20, 4000, 2)`.
  - `pitchModulated = row[WG_PITCH] != 0` and `detuneModulated = row[WG_DETUNE] != 0`.
- **Render.**
  - `renderBlock` writes into `tmp[startOffset ..< frames]`, then `startOffset = 0`.
  - The fade (choke or steal) multiplies by a linear ramp: `fadeLeft / fadeLen` per sample, decrementing. When it reaches zero the voice ends.
  - Mix into `out[track]` with the `renderVoices` gain and pan math:
    - **Ramp inactive:** `g = velocity * trackGain`, `p = pan`.
    - **Ramp active:** per sample `x = f / frames` with `f` the block frame, `g = velocity * (gain0 + (gain1 - gain0) * x)`.
    - Then `delta = panRole == 0 ? pan0 + (pan1 - pan0) * x : panRole * (spread0 + (spread1 - spread0) * x)` and `p = clamp(pan + delta, -1, 1)`.
    - `L += s * g * min(1, 1 - p)`, `R += s * g * min(1, 1 + p)`.
- **Voice end.**
  - Track `samplesPlayed`. When the block peak is below `0.0000316` (-90 dBFS), add the block's frames to `silentRun`; otherwise reset it to 0.
  - The voice ends when `silentRun >= 2205` or `samplesPlayed >= maxLength`.
- **Output buffers.** `gdsp_render` zeroes `out[t][c][0..<frames]` for all tracks first. `frames` is clamped to 4096.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/StreamingVoicePoolTests.swift`. A small Swift test helper builds a Waveguide setup through the Task 2 calibration:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Streaming voice pool")
struct StreamingVoicePoolTests {

    static func setup(_ p: [String: Double] = WaveguideEngine().defaultParams) -> GDSPTrackSetup {
        var s = GDSPTrackSetup()
        s.engine = Int32(GDSP_ENGINE_WAVEGUIDE)
        s.base = WaveguideStreamFidelityTests.params(p)
        s.drifted = s.base
        withUnsafeMutableBytes(of: &s.noteHz) { r in
            let f = r.bindMemory(to: Float.self)
            for (i, n) in Const.bassNoteNames.enumerated() { f[i] = Float(Const.bassNotes[n]!) }
        }
        let hz = withUnsafeBytes(of: s.noteHz) { $0.bindMemory(to: Float.self) }
        var base = s.base
        withUnsafeMutableBytes(of: &s.gain) { r in
            let g = r.bindMemory(to: Float.self)
            for i in 0..<21 { g[i] = gdsp_calibrate(Int32(GDSP_ENGINE_WAVEGUIDE), &base, hz[i], 44100) }
        }
        s.gainDrifted = s.gain
        return s
    }

    static func trigger(track: Int32 = 0, offset: Int32 = 0, note: Int32 = 9) -> GDSPEvent {
        GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: track, offset: offset, noteIndex: note,
                  velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)
    }

    final class Pool {
        let h: OpaquePointer
        init() { h = gdsp_create(44100) }
        deinit { gdsp_destroy(h) }
        func render(_ events: [GDSPEvent], frames: Int = 512,
                    offsets: [Double]? = nil) -> (l: [Float], r: [Float]) {
            events.withUnsafeBufferPointer { ev in
                if var o = offsets {
                    o.withUnsafeMutableBufferPointer { ob in
                        gdsp_render(h, ev.baseAddress, Int32(ev.count), ob.baseAddress,
                                    Int32(GDSP_SYNTH_SLOTS), nil, Int32(frames))
                    }
                } else {
                    gdsp_render(h, ev.baseAddress, Int32(ev.count), nil, 0, nil, Int32(frames))
                }
            }
            let l = Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: frames))
            let r = Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 1), count: frames))
            return (l, r)
        }
    }

    @Test("first sample lands at the trigger offset")
    func triggerOffset() {
        let pool = Pool()
        var s = Self.setup(); gdsp_publish_track(pool.h, 0, &s)
        var p = WaveguideEngine().defaultParams; p["wg_excite"] = 3
        var s3 = Self.setup(p); gdsp_publish_track(pool.h, 0, &s3)
        let out = pool.render([Self.trigger(offset: 100)])
        #expect(out.l[0..<100].allSatisfy { $0 == 0 })
        #expect(out.l[100..<200].contains { $0 != 0 })
    }

    @Test("streamed voice equals the offline hit (pool path == render_hit)")
    func poolMatchesOffline() { /* render 44100 frames in 512 blocks with no offsets,
        compare to gdsp_render_hit with the same seed (pool seed starts at 0 for the
        track): max abs difference < 1e-6 */ }

    @Test("choke fades a ringing voice over 180 samples")
    func choke() { /* trigger, render 2 blocks, then a CHOKE event: output block
        samples 0..179 shrink linearly toward 0 and samples >= 180 are 0 */ }

    @Test("25th voice steals the oldest with an 88-sample fade")
    func steal() { /* 25 triggers across blocks: gdsp_active_voices never exceeds 25
        (24 live + 1 fading) and returns to <= 24 after 88 samples */ }

    @Test("event overflow beyond 64 is dropped")
    func eventOverflowIsDropped() { /* 100 trigger events in one call: no crash,
        active voices <= 32 */ }

    @Test("render allocates nothing")
    func noAllocations() {
        let pool = Pool()
        var s = Self.setup(); gdsp_publish_track(pool.h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        gdsp_alloc_counter_begin()
        for b in 0..<2000 {
            for slot in 0..<12 { offsets[slot] = sin(Double(b) * 0.05) }
            var ev: [GDSPEvent] = []
            if b % 7 == 0 { ev.append(Self.trigger()) }
            if b % 31 == 0 { ev.append(GDSPEvent(type: Int32(GDSP_EVENT_CHOKE), track: 0, offset: 0,
                                                 noteIndex: -1, velocity: 0, gain: 0, pan: 0,
                                                 panRole: 0, stemB: 0)) }
            _ = pool.render(ev, frames: 128, offsets: offsets)
        }
        #expect(gdsp_alloc_counter_end() == 0)
    }

    @Test("every continuous target sweeps without clicks", arguments: Array(0..<12))
    func sweepNoClicks(slot: Int) { /* sine burst excite, one trigger every 0.25 s,
        4 Hz full-depth sine on `slot` (offsets row), 3 s of 512-frame blocks.
        Assert finite, and maxCurvatureSpikeRatio(tail) < k[slot], where each k is
        proven by a mutant that removes the per-sample ramp for that slot
        (renderBlock uses live[s] directly): report the shipped and mutant ratios. */ }

    @Test("pitch glide stays within 0.5 samples per sample and settles on the integer length")
    func pitchSlew() { /* 1-frame blocks, full-depth pitch sweep: per block
        |delta gdsp_debug_voice_length(slot 0)| <= 0.5 + 1e-4; then zero offsets for
        8000 frames: length == Float(Int(44100/noteHz)) exactly */ }

    @Test("base param change while ringing is smooth")
    func baseParamChangeWhileRingingIsSmooth() { /* trigger, render 4 blocks, publish
        a setup with brightness 0.2 (was 0.7) and drive 6: no sample-to-sample jump
        > 0.1 across the publish boundary, and the voice's calibration gain is
        unchanged (peak level of the next blocks within 3 dB of before) */ }
}
```

The `/* ... */` bodies above describe what each test asserts in full; the implementer writes them. Each one lists its exact numbers. Use the `Pool` helper and `maxCurvatureSpikeRatio` from `DSPProbeHelpers.swift`.

- [ ] **Step 2: Run them and confirm they fail**

Run: `swift test --filter StreamingVoicePool`
Expected: compile failure (`gdsp_create` missing).

- [ ] **Step 3: Implement `VoicePool.h/.cpp`** following the pool rules above.
  - Every function reached from `gdsp_render` is `GDSP_NONBLOCKING`.
  - `std::atomic` load/store and `memcpy` of trivially copyable structs are allowed under nonblocking. If clang flags `memcpy`, use a plain loop.
  - The `-Werror=function-effects` build is the check.

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `swift test --filter "StreamingVoicePool|WaveguideStreamFidelity"`, then `swift test`.

- [ ] **Step 5: Commit**

```bash
xcodegen generate
git add Sources/GroovyDSP Tests/GroovyBoxTests/StreamingVoicePoolTests.swift GroovyBox.xcodeproj
git commit -m "feat: streaming voice pool with choke, steal and mix ramps"
```

---

### Task 4: Swift integration (setups from the cache, callback wiring)

**Files:**
- Create: `Sources/GroovyBox/Sequencer/StreamingVoices.swift`
- Create: `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift` (`streamKind`), `WaveguideEngine.swift`
- Modify: `Sources/GroovyBox/Sequencer/SampleCache.swift` (calibrate and publish for streamed engines)
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (pass 1 events, `gdsp_render`, add outputs)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (own `StreamingVoices`, pass it, inject it into the cache, warm `StreamedEngines.noteIndex`)
- Modify: `Tests/GroovyBoxTests/PipelineTests.swift` (new `streaming:` argument; new wiring tests)
- Test: `Tests/GroovyBoxTests/StreamingIntegrationTests.swift`

**Interfaces:**
- Consumes: the Task 3 C API.
- Produces:
  - `protocol SynthEngine { var streamKind: Int32 { get } }`: the default is `0`, and `WaveguideEngine` returns `Int32(GDSP_ENGINE_WAVEGUIDE)`.
  - `enum StreamedEngines`:
    - `static let noteIndex: [String: Int]` (from `Const.bassNoteNames`);
    - `static func slotKeys(for engine: any SynthEngine) -> [String]?` (nil when not streamed);
    - `static func gdspParams(engine:params:) -> GDSPParams`;
    - `static func setup(engine:params:drift:trackName:) -> GDSPTrackSetup`, which calibrates 21 notes, plus drifted values when drift is non-zero (via `TimbreDrift.driftedParams`).
  - `final class StreamingVoices: @unchecked Sendable`:
    - `init(sampleRate: Int)`
    - `func publish(track: Int, setup: GDSPTrackSetup)`, which also stores a Swift copy in `lastSetups[track]`
    - `func clearTrack(_ track: Int)`, which publishes engine NONE
    - audio thread: `beginBlock()`, `addTrigger(track:offset:noteIndex:velocity:gain:pan:panRole:stemB:)`, `addChoke(track:)`
    - `render(frames: Int, synthOffsets: UnsafePointer<Double>?, offsetStride: Int, ramps: [TrackMixRamp])`
    - `output(track: Int, channel: Int) -> UnsafePointer<Float>`
  - `sequencerRender(..., streaming: StreamingVoices?, ...)`

**Behaviour:**

- **`SampleCache.invalidate` / `renderAll` / `invalidateDrift`, for a streamed engine** (`track.engine.streamKind != 0`):
  - On its queue (same generation checks), build `StreamedEngines.setup(...)` and call `streaming?.publish(...)`.
  - Do NOT render cached samples, and remove any cached hits for that track (ruling 5).
- **For a non-streamed engine:** unchanged. It also calls `streaming?.clearTrack(index)`, so a switch away from Waveguide stops new streamed triggers.
- **Callback, pass 1:** a track whose `engine.streamKind != 0` emits events instead of `voicePool.activate`.
  - `noteIndex = StreamedEngines.noteIndex[track.notes[step]] ?? StreamedEngines.noteIndex["C2"]!` for tonal engines, and `-1` for percussion.
  - Stems: stem A gets `pan: -panSpread, panRole: -1`; stem B gets `pan: panSpread, panRole: 1, stemB: 1`. A single-stem track gets `pan: track.pan, panRole: 0`.
  - **Choke:** if `chokeGroups[trackIdx]` names a track whose engine is streamed, also call `streaming.addChoke(track:)`. The cached `voicePool.fadeOut` call stays.
- **Callback, after `computeMixRamps` and `renderVoices`:** call `streaming.render(...)` with:
  - the synth offsets pointer (Task 5 fills it; until then pass nil);
  - the mix ramps.

  Then `vDSP_vadd` its outputs into `trackBufL[t]` / `trackBufR[t]` for each track.
- **Warm-up:** `SequencerEngine.initBridge` warms `StreamedEngines.noteIndex`. It also sets `cache.streaming = streaming` before `renderAll`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/StreamingIntegrationTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Streaming integration")
struct StreamingIntegrationTests {

    @Test("Waveguide is streamed, other engines are not")
    func streamKinds() {
        #expect(WaveguideEngine().streamKind == Int32(GDSP_ENGINE_WAVEGUIDE))
        #expect(PitchSweepDrum().streamKind == 0)
        #expect(StreamedEngines.slotKeys(for: WaveguideEngine())?.count == 12)
        #expect(StreamedEngines.slotKeys(for: FM2OpEngine()) == nil)
    }

    @Test("unknown note falls back to C2")
    func unknownNoteFallsBackToC2() {
        #expect(StreamedEngines.resolveNoteIndex("H9") == StreamedEngines.noteIndex["C2"])
    }

    @Test("cache publishes a calibrated setup instead of rendering samples")
    func cachePublishes() { /* SampleCache with a StreamingVoices; a Waveguide track;
        renderAll then waitUntilIdle: streaming.lastSetups[trackIndex].engine ==
        GDSP_ENGINE_WAVEGUIDE, every gain[i] > 0 and finite, and
        cache.tonalHitSample(for: track, note: "C2") == nil */ }

    @Test("engine switch moves the track off the stream")
    func engineSwitchMovesTrackOffStream() { /* Waveguide -> PitchSweepDrum via
        cache.invalidate: lastSetups[t].engine == GDSP_ENGINE_NONE and a cached hit
        exists after waitUntilIdle */ }
}
```

Add to `PipelineTests` (the same harness as the existing wiring tests):

- `waveguideTrackIsAudibleThroughStream`: a Waveguide track with step 0 on, a published setup, and `streaming:` passed. After one block the master is non-silent. Passing `streaming: nil` instead gives a silent master. This is the "removing `gdsp_render` fails" check.

- [ ] **Step 2: Run them and confirm they fail**

Run: `swift test --filter "StreamingIntegration|Pipeline"`
Expected: compile failures for the new names.

- [ ] **Step 3: Implement it as described in Behaviour.**
  - `StreamingVoices` owns the `OpaquePointer` handle and a preallocated `UnsafeMutablePointer<GDSPEvent>` (capacity 64) plus an `UnsafeMutablePointer<GDSPMixRamp>` (6).
  - `render` copies `ramps` field by field into the C ramps, then calls `gdsp_render`.
  - `beginBlock` resets `eventCount`.
  - `addTrigger` / `addChoke` drop events when 64 are already queued.

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `swift test --filter "StreamingIntegration|Pipeline|SampleCache"`, then `swift test`.

**Manual check:** `swift run`. Pick a Waveguide track (the default bass track if it uses Waveguide, otherwise switch one track to Waveguide) and play. It must sound like before. Record any audible difference in the report.

- [ ] **Step 5: Commit**

```bash
xcodegen generate
git add Sources Tests GroovyBox.xcodeproj
git commit -m "feat: stream Waveguide tracks through the C++ voice pool"
```

---

### Task 5: Synth-parameter LFO targets (model, routing, persistence)

**Files:**
- Modify: `Sources/GroovyBox/Models/ModTarget.swift`:
  - add `case synth` (index 46);
  - `count = 47`;
  - group `.sound` ("Sound"), behaviour `.continuous`;
  - `knob(...)` returns nil;
  - `isActive` returns true for `.synth`, since the slot decides.
- Modify: `Sources/GroovyBox/DSP/LFO.swift` (`LFOTarget.param`, the transient `synthSlot`, custom Codable/Equatable/Hashable)
- Modify: `Sources/GroovyBox/Sequencer/ModOffsetTable.swift` (stride = `ModTarget.count + 32`, the synth region, `addSynth`, `synthOffsets(track:)`, `synthBase`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (`accumulateLFOs` synth path; pass the synth offsets to `streaming.render`)
- Modify: `Sources/GroovyBox/Models/ModulationMonitorState.swift` (synth slots: `read(trackIndex:synthSlot:)`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`resolveSynthSlots()`, called after binding commit, preset or session load, `setEngine`, `applySound` and `updateSynthParams`)
- Modify: `Sources/GroovyBox/Models/ModulationAssignState.swift` (commit resolves the slot; the synth group enables nothing)
- Test: `Tests/GroovyBoxTests/SynthTargetTests.swift`

**Interfaces:**
- Produces:
  - `struct LFOTarget { var trackIndex: Int; var kind: ModTarget; var param: String?; var synthSlot: Int = -1 }`
    - `Codable` encodes `trackIndex`, `kind` and `param`, where `param` is encoded only when non-nil.
    - `Equatable`/`Hashable` use `trackIndex`, `kind` and `param`, not `synthSlot`.
    - `init(trackIndex:kind:param: String? = nil)`
  - `ModOffsetTable`:
    - `static let synthSlotCount = 32`
    - `addSynth(_ v: Double, track: Int, slot: Int)`
    - `synthOffset(track:slot:) -> Double`
    - `synthBase() -> UnsafePointer<Double>`
    - `var stride: Int`
  - `ModulationMonitorState.read(trackIndex:synthSlot:) -> Double`
  - `SequencerEngine.resolveSynthSlots()`
  - `SequencerEngine.modulationLookup(trackIndex: Int, synthParam: String) -> () -> ModulationLookup?`

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/SynthTargetTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Synth LFO targets")
struct SynthTargetTests {

    @Test("synth binding round-trips; old-format targets encode unchanged")
    func codable() throws {
        let t = LFOTarget(trackIndex: 3, kind: .synth, param: "wg_brightness")
        let back = try JSONDecoder().decode(LFOTarget.self, from: JSONEncoder().encode(t))
        #expect(back == t)
        #expect(back.synthSlot == -1, "slot is transient, resolved after load")
        let legacy = LFOTarget(trackIndex: 1, kind: .filterFreq)
        let json = String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self)
        #expect(!json.contains("param"))
        #expect(!json.contains("synthSlot"))
    }

    @Test("ModTarget indices stay contiguous with synth at 46")
    func indices() {
        #expect(ModTarget.count == 47)
        #expect(ModTarget.synth.index == 46)
        #expect(ModTarget.allCases.count == 47)
    }

    @Test("synth offsets accumulate into the synth region only")
    func table() {
        let t = ModOffsetTable(trackCount: 6)
        t.addSynth(0.25, track: 2, slot: 3)
        #expect(t.synthOffset(track: 2, slot: 3) == 0.25)
        #expect(!t.modulation(track: 2).hasAnyOffset, "FX view does not see synth slots")
    }

    @Test("accumulateLFOs routes a synth binding by its resolved slot")
    @MainActor
    func routing() {
        let t = ModOffsetTable(trackCount: 6)
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        var target = LFOTarget(trackIndex: 1, kind: .synth, param: "wg_damping")
        target.synthSlot = 3
        lfo.bindings = [LFOBinding(target: target, depth: 0.5)]
        accumulateLFOs(lfos: [lfo], table: t, frameCount: 512, bpm: 120)
        #expect(t.synthOffset(track: 1, slot: 3) == -0.5)
    }

    @Test("resolveSynthSlots maps keys to the engine's slot order")
    @MainActor
    func resolve() {
        let engine = SequencerEngine()
        let name = Const.tracks[1]
        engine.patternView.setEngine(track: name, engine: WaveguideEngine())
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 1, kind: .synth, param: "wg_hp"), depth: 0.5)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthSlot == 10)
    }

    @Test("sound preset engine change deactivates a binding to a missing key")
    @MainActor
    func soundPresetEngineChangeDeactivatesBinding() {
        let engine = SequencerEngine()
        let name = Const.tracks[1]
        engine.patternView.setEngine(track: name, engine: WaveguideEngine())
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 1, kind: .synth, param: "wg_hp"), depth: 0.5)]
        engine.resolveSynthSlots()
        let sound = SoundPreset(name: "kick", engineName: PitchSweepDrum().name,
                                synthParams: PitchSweepDrum().defaultParams, fx: TrackFXUIState())
        #expect(engine.applySound(sound, to: name))
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].target.synthSlot == -1)
    }
}
```

Check the `SoundPreset` initializer against `Sources/GroovyBox/Models/SoundPreset.swift` and adapt the call.

- [ ] **Step 2: Run them and confirm they fail.** Run `swift test --filter SynthTarget`.

- [ ] **Step 3: Implement it.**
  - **`ModTarget`:** add `.synth` in every `switch`; the compiler finds them.
  - **`ModOffsetTable`:**
    - Rows become `stride = ModTarget.count + synthSlotCount` long. Update `offset(track:index:)`, `modulation(track:)`, `set` and `add` to use `stride` as the row length.
    - `FXModulation` keeps indexing the first `ModTarget.count` values of its row.
    - `synthBase()` returns `storage + ModTarget.count`. Task 4's `streaming.render` passes it with `offsetStride: stride`.
  - **`ModulationMonitorState`:** grow it the same way, and `publish` copies the synth region too.
  - **`accumulateLFOs`:** `if binding.target.kind == .synth { if binding.target.synthSlot >= 0 { table.addSynth(...) } } else { table.add(...) }`.
  - **`resolveSynthSlots()`:** for each LFO, rebuild its `bindings` array once on the main thread (one CoW swap per LFO), setting `synthSlot = StreamedEngines.slotKeys(for: track.engine)?.firstIndex(of: param) ?? -1`.
  - **Calls:** call it from:
    - `ModulationAssignState.commit` (after the append);
    - `SessionPersistence.applyLFOs`;
    - `setEngine`;
    - `applySound`;
    - `updateSynthParams`, only if the engine changed, which it does not, so this call is not needed;
    - `LFODetailView.setKind` (kind changes).
  - **Monitor lookup:** `modulationLookup(trackIndex:synthParam:)` matches bindings by `kind == .synth && param == key`. It reads the offset from the monitor slot resolved from the track's current engine.

- [ ] **Step 4: Run the tests and confirm they pass.** Run `swift test --filter "SynthTarget|ModTarget|ModOffsetTable|ModulationMonitor|LFOTests|Preset"`, then `swift test`.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: synth-parameter LFO targets with resolved slots"
```

---

### Task 6: UI (Sound knobs, menu, labels, assign focus)

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`
- Modify: `Sources/GroovyBox/Views/Routing/ModTargetMenuModel.swift` and `LFODetailView.swift`
- Modify: `Sources/GroovyBox/Models/ModTarget.swift` (the synth row label in `bindingRowLabel`)
- Modify: `docs/UI_GUIDELINES.md`
- Test: `Tests/GroovyBoxTests/ModTargetMenuModelTests.swift`, `Tests/GroovyBoxTests/ModTargetTests.swift`

**Interfaces:**
- Consumes:
  - `StreamedEngines.slotKeys(for:)`
  - `LFOTarget(trackIndex:kind:param:)`
  - `SequencerEngine.modulationLookup(trackIndex:synthParam:)`
- Produces:
  - `ModTargetMenuModel.sections(for fx: TrackFXUIState, sound: SoundMenu, implemented:)`, where `struct SoundMenu { let engineName: String; let params: [(key: String, title: String)]?; }`. `params == nil` means the engine is not streamed.
  - `Entry` gains `let param: String?`.
  - `LFOTarget.rowLabel(fx:paramTitle:) -> String`.

**Behaviour:**

- **`SoundEditor`.**
  - When `engine != nil` and the track's engine is streamed: each continuous knob gets `modulationLookup: engine.modulationLookup(trackIndex: idx, synthParam: key)` and `.assignableTarget(LFOTarget(trackIndex: idx, kind: .synth, param: key), engine: engine)`.
  - Discrete menus are wrapped in `.notMappable()`.
  - The `.notMappable()` currently on the whole parameter `HStack` applies only when the engine is not streamed.
- **Menu: "Sound" section.**
  - It lists `params` by display title. The display title is `SoundEditor.displayLabel` logic: the key suffix in upper case. Move that into `StreamedEngines.displayTitle(for:)` and use it in both places.
  - When `params == nil`, it shows one disabled entry: "Sound modulation for <engine> coming soon".
  - Choosing an entry sets `kind = .synth` and `param = key`, then calls `engine.resolveSynthSlots()`.
- **Row label:** `"<title> (Sound)"`, with `" (inactive)"` appended when `synthSlot < 0`.
- **UI_GUIDELINES:** add one paragraph saying that the Sound tab knobs of streamed engines are LFO targets like FX knobs, and that the knobs of non-streamed engines stay `.notMappable()`.

- [ ] **Step 1: Write the failing tests.** In `ModTargetMenuModelTests`:
  - `soundSectionListsStreamedParams`: with a Waveguide `SoundMenu`, the "Sound" section exists and has 12 entries with `param` set.
  - `soundSectionComingSoon`: with `params: nil`, there is one entry titled "Sound modulation for FM 2-Op coming soon", where the engine name is the real `FM2OpEngine().name`.

  In `ModTargetTests`, add `synthRowLabel`: `"BRIGHTNESS (Sound)"`, and `"... (inactive)"` when the slot is -1.

- [ ] **Step 2: Run them and confirm they fail.**

- [ ] **Step 3: Implement it as described in Behaviour.**

- [ ] **Step 4: Run the tests and confirm they pass**, then `swift test` and `swift build`.

**Manual check (`swift run`):**
1. In assign mode on a Waveguide track's Sound tab, the knobs show green rings and the excite menu is dimmed.
2. On an FM2Op track, all knobs are dimmed.
3. Bind brightness and play: the halo moves and the sound sweeps inside the notes.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests docs/UI_GUIDELINES.md
git commit -m "feat: Sound-tab knobs as LFO targets for streamed engines"
```

---

### Task 7: Export through the stream

**Files:**
- Create: `Sources/GroovyBox/Export/StreamedExport.swift`
- Modify: `Sources/GroovyBox/Export/AudioExporter.swift`. Both `render(...)` and `renderWithFX(...)` skip `mixStep` for streamed tracks and add `StreamedExport` output instead.
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`offlineRenderWithFX` passes the setups and LFO configs) and `Sources/GroovyBox/Export/ExportView.swift` (the `render(` call site)
- Test: `Tests/GroovyBoxTests/StreamedExportTests.swift`

**Interfaces:**
- Produces: `enum StreamedExport` with `static func renderTracks(pattern:setups:lfoConfigs:trackIndices:steps:repetitions:sampleRate:) -> [Int: (l: [Float], r: [Float])]`.
  - `setups: [GDSPTrackSetup]` is `StreamingVoices.lastSetups`.
  - `lfoConfigs: [LFOPersistedConfig]` is built like `GroovyPreset.from` does.

**Behaviour:**
- Create an offline `StreamingVoices` and publish `setups`.
- Build fresh `LFO` instances from `lfoConfigs` with `phase = 0`, plus a `ModOffsetTable`.
- Build the event list from the same step and groove math `renderWithFX` uses: absolute sample = `stepOffset + grooveOffset`.
  - **Stems:** stem A and stem B, as in `mixStep`.
  - **Notes:** note indices as in Task 4.
  - **No chokes** (ruling 7).
- Render in 512-frame blocks:
  - `accumulateLFOs(lfos:table:frameCount:512, bpm: pattern.bpm)`;
  - pass the events whose absolute sample falls in the block, with `offset = abs - blockStart`;
  - `render` with the synth offsets and inactive mix ramps;
  - copy the outputs into each track's buffer.
- Render a tail of up to 1 s after the last step, then truncate to the same `totalSamples` the existing path uses, so lengths match.

- [ ] **Step 1: Write the failing tests**
  - `streamedTrackExportsAudio`: a Waveguide track exports non-silent output through `renderWithFX`.
  - `synthBindingChangesExport`: the same pattern with and without a full-depth `wg_brightness` binding gives different buffers.
  - `nonStreamedTracksUnchanged`: a PitchSweepDrum-only pattern exports bit-identically to the pre-change path. Compute the expected buffer by calling the same function with no streamed tracks before and after; the fingerprint must be equal.

- [ ] **Step 2: Run them and confirm they fail.**

- [ ] **Step 3: Implement it as described in Behaviour.**

- [ ] **Step 4: Run the tests and confirm they pass**, then `swift test`.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: export streamed tracks with synth modulation"
```

---

### Task 8: CPU benchmark, docs, spec results

**Files:**
- Create: `Tests/GroovyBoxTests/StreamingBenchmarkTests.swift` (disabled unless `GROOVY_BENCH=1`)
- Modify:
  - `docs/plans/2026-10-12-realtime-voices-b1-design.md` (status, measured CPU numbers, rulings 1-8 from this plan)
  - `docs/engines/SYNTH_ENGINES.md` (Waveguide streamed; trigger-time targets; seeded exciters)
  - `README.md` (feature line)
  - `TODO.md`: tick B1, and add B2+ batches as open items with the engine lists from the spec. Also add:
    - "Precompute tonal note indices for streamed tracks (ruling 4)"
    - "Chokes in export (ruling 7)"
  - `CLAUDE.md` (architecture: the GroovyDSP target and the C++ rules)
  - `CONTRIBUTING.md` (prerequisites: C++20 toolchain; adding a streamed engine)

**Benchmark:**
- Run the whole `sequencerRender` with 6 Waveguide tracks, 24 streamed voices kept alive by re-triggering, typical FX (filter plus FDN reverb on 2 tracks), synth LFOs on 2 tracks, and 512-frame blocks.
- Use 2,000 warm-up blocks, then 20,000 timed blocks.
- Report the mean, p99 and max per block as a percentage of the 512-frame budget (11.61 ms).
- Run it in release:

```bash
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
```

If `GroovyBoxTests` does not build in `-c release` (the spike's known issue with `#if DEBUG` helpers), put the benchmark in its own test target `GroovyBoxBench` that depends only on `GroovyBox` and `GroovyDSP`, and add it to `Package.swift`. Record the numbers in the spec.

- [ ] **Step 1:** write the benchmark test (skipped without the env var: `guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }`).
- [ ] **Step 2:** run it in release and record the numbers.
- [ ] **Step 3:** update the docs as listed.
- [ ] **Step 4:** run `swift test` and confirm the xcodebuild Debug build succeeds.
- [ ] **Step 5:** commit: `docs: B1 benchmark results and streamed-engine docs`.

**Manual checklist for the user** (put it in the report and in the final summary):
1. A/B streamed vs cached Waveguide. Switch the track to Waveguide and play, then compare by ear to an export made before this branch, if one is available.
2. Bind each Waveguide knob in turn at a 2 Hz LFO and listen for clicks and zipper noise.
3. Pitch sweep: it should bend smoothly.
4. Modulate damping and body and judge the level change.
5. Export a pattern with a synth binding and listen.
6. Use the Xcode Archive dry run: Product > Build For > Running, in Release.
