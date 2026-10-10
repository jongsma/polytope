# Realtime voice rendering spike (2026-10-09)

Throwaway spike. The code is not meant to be merged; this document is what we keep.

## Question

Can synth engine voices be rendered block by block on the audio thread, instead of
being played back from `SampleCache`? That would let LFOs sweep synth parameters
*within* a hit. Is it safe within the CPU budget, and is Swift fast enough, or does
the render core need C/C++?

Context: `TODO.md` notes that in the macOS 27 SDK the realtime-safe AVAudio render
entry points (`initWithRealtimeSafeRenderBlock:` and friends) are marked
`__SWIFT_UNAVAILABLE`. The app also wants to keep older iPads viable, which is why
FM2Op ships alongside FM4Op.

## Short answer

- **Yes on CPU.** Streaming 24 voices (6 tracks x 4 overlapping) costs about 2% of the
  128-frame budget on an M2 Ultra performance core (measured). The heaviest engines,
  extrapolated, cost about 7% (estimated).
- **Swift is fast enough.** Tuned Swift is about 1.25x the C time. That is a 10 us
  per block difference at 24 voices (measured). Naive Swift is 2.4x slower, and almost
  all of that comes from dynamic exclusivity checks on class stored properties
  (measured). The checks are easy to avoid.
- **But write the streaming core in C/C++ anyway.** The reason is not speed. It is
  verification and the platform's direction:
  - clang's `[[clang::nonblocking]]` + `-Wfunction-effects` verified the C kernel at
    compile time, libm calls included (measured).
  - Swift's equivalent (`@_noLocks`, underscored and unsupported) rejects every
    libm/Accelerate call and every call into another module (measured).
  - Apple's realtime-safe render API has no Swift door. Writing the 14 engines twice
    (Swift streaming now, C++ for the AU port later) is the expensive mistake to avoid.
- **Recommendation: go, with a C/C++ render core.** Details and risks are at the end.

## Today's architecture (verified in code)

- `SynthEngine.render(sampleCount:sampleRate:params:) -> [Float]`
  (`Sources/GroovyBox/SynthEngines/SynthEngine.swift`) takes a `[String: Double]` dict
  and renders a whole hit into a fresh array.
- `SampleCache.renderHit` / `renderNote` (`Sources/GroovyBox/Sequencer/SampleCache.swift`)
  render off-thread on a serial queue:
  - percussion: 0.5 s (`Const.sampleRate / 2`)
  - tonal: 1 s per bass note
  - the result is silence-trimmed and wrapped in a ref-counted `SampleRef`.
- The audio callback's Pass 2 (`renderVoices` in `Sequencer/SequencerCallback.swift`)
  only plays back cached data:
  - `vDSP_vsmul` for velocity x gain, an optional choke fade, pan, then `vDSP_vadd`
    into per-track accumulators.
  - `VoicePool.maxVoices = 24`.
- **All 15 engine files call `normalize()` on the whole hit before the final
  saturation stage.** That is the 14 registered engines plus `QuindarTone`.
  `normalize` (DSP/DSPUtils.swift) divides by the whole-buffer peak (`vDSP_maxmgv`).
  This is inherently non-causal, so a streaming voice cannot do it.

## Method

### Machine and toolchain

| Item | Value |
|---|---|
| CPU | `sysctl -n machdep.cpu.brand_string` = **Apple M2 Ultra** |
| OS / SDK | Darwin 27.0.0, MacOSX27.0.sdk |
| Compiler | Apple Swift 6.4 (swiftlang-6.4.0.34.1, clang-2100.3.34.1), target arm64-apple-macosx27.0.0 |
| Swift config | `-c release` (`-O`, whole-module), plus `-enable-testing` so the test target can `@testable import GroovyBox` in release |
| C config | `-O3`, no `-ffast-math` |

### Spike layout (worktree only, local branch, never pushed)

- `Package.swift`:
  - adds the C target `VoiceSpikeC` (`Spike/VoiceSpikeC`)
  - adds the test target `VoiceSpikeTests` (`Spike/VoiceSpikeTests`)
  - removes `GroovyBoxTests` from the package in this spike, because it does not
    compile in `-c release`. It uses `#if DEBUG` helpers such as
    `Preferences.makeForTesting`; this is a side finding.
- `Spike/VoiceSpikeTests/StreamingVoices.swift`: the streaming voices.
- `Spike/VoiceSpikeTests/VoiceSpikeBench.swift`: fidelity, benchmark and allocation tests.
- `Spike/VoiceSpikeTests/EngineCost.swift`: offline cost of all 14 engines.
- `Spike/VoiceSpikeC/VoiceSpikeC.c`: the C Waveguide kernel and the malloc counter.

### Commands

```bash
swift test -c release -Xswiftc -enable-testing --filter VoiceSpikeTests        # fidelity + bench (P and E core) + allocations
SPIKE_PCORE_ONLY=1 swift test -c release -Xswiftc -enable-testing -Xswiftc -Ounchecked --filter VoiceSpikeTests/benchmark
SPIKE_PCORE_ONLY=1 swift test -c release -Xswiftc -enable-testing -Xswiftc -enforce-exclusivity=unchecked --filter VoiceSpikeTests/benchmark
swift test -c release -Xswiftc -enable-testing --filter VoiceSpikeEngineCost
xcrun clang -std=c23 -O3 -Wfunction-effects -c nb.c   # C kernel with [[clang::nonblocking]] added
```

### Streaming voice shape

Each streaming voice is a `final class` with three parts:

- **`init(params:sampleRate:length:)`** is the `prepare` step. Allocation is allowed
  here; it runs off the audio thread.
- **`trigger()`** resets state. It does not allocate.
- **`renderBlock(into: UnsafeMutablePointer<Float>, frames:, lfo:)`** does not
  allocate and takes no locks. At the top of every block, `lfo` (-1...1) is resolved
  into a plain per-engine parameter struct (`PSDParams` / `WGParamsC`). That stands
  in for "base params + modulation overrides". No dictionaries are touched on the
  render path.

LFO targets in the benchmark, so filter and gain coefficients really are recomputed
every block:

| Engine | Modulated params |
|---|---|
| PitchSweepDrum | `body_freq`, `pitch_drop`, `body_decay`, `drive`, `hp_freq`, `tone_fold` |
| Waveguide | `brightness`, `damping`, `scatter`, `body`, `drive`, `hp` |

### Variants

| Variant | What it is |
|---|---|
| `PSDVoice` | Per-sample PitchSweepDrum in tuned Swift. Exponential envelopes and the pitch sweep become one-multiply recursions. The 60 ms KS membrane burst and the 22 ms pink-noise table are rendered in prepare: they are static short layers that only depend on `body_freq`. |
| `PSDVoiceVec` | Same DSP, but per block: a scalar pass builds phase and envelope arrays, then `vvsinf` / `vvtanhf` (Accelerate) do the transcendental work in bulk. |
| `WGVoiceNaive` | A straight port of `WaveguideEngine`: `[Float]` delay lines as class properties, `%` wrap-around, the module's `BiquadFilter`, state read and written through `self` every sample. |
| `WGVoiceFast` | Tuned Swift: `UnsafeMutablePointer` storage, state hoisted into locals per block, compare-and-wrap instead of `%`. |
| `WGVoiceC` | The same loop in C (`wg_c_render_block`). Swift owns the buffers and the setup. |

### Benchmark harness

- Each block, every voice renders 128 frames, then is panned and summed into its
  track's stereo accumulator with `vDSP_vsma`. That is the same work Pass 2 does
  today.
- A finished voice is re-triggered inside the timed region, so `trigger()` cost
  (zeroing the delay lines, injecting the exciter) is included.
- Voices are desynchronised at start.
- 30,000 timed blocks (~87 s of audio) after 2,000 warm-up blocks. Timing uses
  `clock_gettime_nsec_np(CLOCK_UPTIME_RAW)` per block.
- **Baseline:** the real `renderVoices` + `VoicePool` mixing real cached
  PitchSweepDrum / Waveguide renders, with re-activation inside the timed region.
- **Cores:** a dedicated thread at `.userInteractive` QoS (P-core) and at
  `.background` QoS. Background QoS forces E-cores at low clock and is a pessimistic
  stand-in for slower hardware. Its max and p99.9 values include OS preemption of a
  background thread, which a real-time audio thread would not suffer.

### Allocation check

- libmalloc's exported `malloc_logger` hook counts every allocation event on the
  render thread (filtered by `pthread_self`).
- Positive control: allocating `[Float](repeating:count: 1000)` inside the window
  must count as 1.

## Results

Budget per block: 128 / 44100 = **2.902 ms**. Every number in the next three tables
is **measured** on the M2 Ultra.

### Streaming vs today's playback (P-core, `-c release`)

Mean and p99 time per block. Percentages are of the 2.902 ms budget.

| Path | 1 voice mean / p99 | 24 voices mean | 24 voices p99 | 24 voices p99 % budget |
|---|---|---|---|---|
| Playback from cache (today, real `renderVoices`) | 0.2 / 0.2 us | 1.4 us | 3.8 us | 0.13% |
| PitchSweepDrum stream, scalar Swift | 2.5 / 8.0 us | 58.2 us | 79.6 us | 2.74% |
| PitchSweepDrum stream, Swift + vvsinf/vvtanhf | 1.1 / 2.2 us | 25.4 us | 41.2 us | 1.42% |
| Waveguide stream, naive Swift | 5.3 / 13.6 us | 123.5 us | 172.2 us | 5.93% |
| Waveguide stream, tuned Swift | 2.3 / 7.1 us | 50.7 us | 73.8 us | 2.54% |
| Waveguide stream, C kernel | 1.8 / 5.7 us | 41.1 us | 60.1 us | 2.07% |
| Mixed 12 PSD + 12 WG (tuned Swift) | -- | 54.9 us | 74.0 us | 2.55% |

Worst single block (max) at 24 voices was 147-356 us (5-12%). This is likely
scheduling noise on a non-realtime test thread.

Streaming costs about 20-90x more than playback in relative terms. In absolute terms
it is still about 2% of the budget for 24 simultaneous voices on this machine.

### E-core at background QoS (pessimistic slow-hardware proxy)

| Path, 24 voices | Mean | p99 |
|---|---|---|
| Playback (today) | 6.1 us (0.21%) | 28.4 us (0.98%) |
| PSD scalar Swift | 348.9 us (12.0%) | 733.4 us (25.3%) |
| PSD vec Swift | 164.7 us (5.7%) | 346.2 us (11.9%) |
| WG naive Swift | 654.2 us (22.5%) | 1198.4 us (41.3%) |
| WG tuned Swift | 251.7 us (8.7%) | 547.8 us (18.9%) |
| WG C | 204.3 us (7.0%) | 469.5 us (16.2%) |

### Swift hidden costs: before and after (P-core, Waveguide, 24 voices, mean)

| Build | Naive Swift | Tuned Swift | C |
|---|---|---|---|
| `-O` (default release) | 123.5 us | 50.7 us | 41.1 us |
| `-O -enforce-exclusivity=unchecked` | 58.6 us | 58.2 us | 42.8 us |
| `-Ounchecked` | 57.3 us | 64.1 us | 42.1 us |

Run-to-run noise is about +/-10%.

How to read this:

- The whole naive-to-tuned gap (2.4x) disappears when exclusivity enforcement is off.
  The cause is dynamic exclusivity checks (`swift_beginAccess`) on class stored
  properties accessed every sample. `%` and bounds checks barely matter: `-Ounchecked`
  gives the same result.
- The fix is to hoist state into locals per block, or to use `UnsafeMutablePointer`
  storage. That is what "tuned" does.
- Tuned Swift is still about 1.2-1.4x the C time. This was not chased further.
  Likely causes are Swift's NaN-aware `min`/`max` and struct copy-back.
- Existential dispatch (`any SpikeVoice`) is once per voice per block and is included
  in every number above. It was not visible as a cost.

### Fidelity vs the cached render (identical params, LFO off, measured)

- `relRMSerr` is the RMS of (orig - stream) relative to the RMS of orig.
- The second figure is the mean absolute difference of 10 ms RMS windows, in dB.
- Several engines inject `Float.random` noise, which cannot be seeded. So each case
  also reports **orig vs orig** as the noise floor of the metric.

| Case | orig vs orig | orig vs stream |
|---|---|---|
| PSD defaults | -28.3 dB / 0.25 dB | -29.8 dB / 0.07 dB (vec: -30.1 / 0.11) |
| PSD, click off | -35.6 dB / 0.01 dB | -37.1 dB / 0.00 dB |
| PSD, fold 0.6, asym 0.5, drive 6, body 40 Hz | -30.2 dB / 0.00 dB | -31.0 dB / 0.01 dB (vec: -30.0 / 0.01) |
| WG sine-burst exciter, 220 Hz (deterministic) | -223 dB | **-73.7 dB** (naive -73.7, C -73.9) / 0.00 dB |
| WG sine burst, 65 Hz, nonlin 0.6, drive 4 | -232 dB | **-71.0 dB** (C -70.4) / 0.00 dB |
| WG default noise exciter | +2.5 dB / 1.56 dB | +1.8 dB / 0.67 dB (noise-dominated) |

- In every case the peak level matches the cached render exactly: 1.000 for PSD,
  0.500 for WG.
- PitchSweepDrum's streaming error is indistinguishable from the original's own
  render-to-render noise.
- On the deterministic Waveguide case the streaming error is about -70 dB. That is
  float rounding from recursive envelopes and `sin` vs `vvsinf`.
- LFO-modulated output was benchmarked but **not listened to**.

### Allocation-freedom (measured, malloc_logger hook)

- Positive control `[Float](1000)`: 1 allocation counted.
- `PSDVoice`, `PSDVoiceVec`, `WGVoiceFast`, `WGVoiceNaive`, `WGVoiceC`: **0
  allocations** in 2,000 blocks each. That window includes re-triggers and per-block
  coefficient recomputation.
- This shows no malloc-zone allocation on that thread. It does not prove the absence
  of locks, of Objective-C messaging, or of runtime metadata instantiation on a cold
  first call. The benchmark warm-up covers the cold-call case.

### Compile-time realtime verification (measured)

**C (clang):**
- With `[[clang::nonblocking]]` on `wg_c_render_block` and `-Wfunction-effects`, the
  kernel compiles with **zero warnings**. libm `tanhf`/`sinf`/`cosf` are accepted.
- Positive control: adding `malloc(4)` produces "function with 'nonblocking'
  attribute must not call non-'nonblocking' function 'malloc'".

**Swift (`@_noLocks`, underscored, unsupported)** on the tuned `renderBlock`s, with
the optimizer checking:
1. "called function is not available in this module and can have unpredictable
   performance" on every `tanh` / `sin` (libm via the Darwin overlay) and on any call
   into `GroovyBox` (`BiquadFilter`) from another module.
2. "this code performs reference counting operations which can cause locking" on
   `s.modulated(lfo)`. Calling a method on a struct that holds a `[Float]` retains the
   array every block. This is hidden ARC that the benchmark did not reveal. It went
   away when the method was made a `static func` on the plain-old-data params.

So a verified Swift render path would have to:
- avoid libm and Accelerate entirely (hand-written polynomial `sin`/`tanh`), and
- keep every callee in one module.

C gets verification essentially for free.

## Engine-wide cost estimate

The streaming numbers above track the offline render cost closely:

| Engine | Offline us/block/voice | Streaming us/block/voice |
|---|---|---|
| Waveguide | 1.66 | 2.0-2.3 |
| PitchSweepDrum | 2.51 | 2.4 (scalar) / 1.0 (vec) |

So offline `render()` time is a usable proxy for streaming cost. The figures below are
offline renders, **measured** on the P-core; the 24-voice projection is
**estimated** = offline x 24.

| Engine | us/block/voice | 24 voices (% budget) |
|---|---|---|
| Waveguide | 1.66 | 40 us (1.4%) |
| Stochastic | 1.88 | 45 us (1.6%) |
| FM2Op | 2.04 | 49 us (1.7%) |
| Modal | 2.18 | 52 us (1.8%) |
| PitchSweepDrum | 2.51 | 60 us (2.1%) |
| Scanned | 2.81 | 67 us (2.3%) |
| Pulsar | 3.22 | 77 us (2.7%) |
| KarplusStrong | 3.72 | 89 us (3.1%) |
| MetallicPartials | 5.00 | 120 us (4.1%) |
| PhaseDist | 5.09 | 122 us (4.2%) |
| VOSIM | 6.10 | 147 us (5.1%) |
| LayeredTransient | 8.16 | 196 us (6.8%) |
| DualOscNoise | 8.64 | 207 us (7.2%) |
| FM4Op | 8.82 | 212 us (7.3%) |

**Older iPads (estimated, not measured).**
- Assumption: A10/A12-class iPads are roughly 2.5-4x slower single-thread than an M2
  P-core.
- The worst realistic case is 24 voices all on FM4Op / DualOscNoise. That projects to
  about 18-30% of the block budget, before FX and master bus.
- A typical kit (kick + snare + hats + clap + bass) is at most about 3-10%.
- That is viable, but FM2Op-style cheaper variants and a per-device voice cap remain
  sensible.
- The E-core proxy above, about 9% mean and 19% p99 for 24 Waveguide voices, is in
  the same range.
- The rest of the callback (per-track FX, reverbs, master bus) was **not measured** in
  this spike. It must be added to these numbers before setting a voice cap.

## The normalise-before-saturation problem

Every engine ends with `normalize(&sig)` then saturation, so drive changes character,
not loudness. A streaming voice does not know the hit's peak until the hit is over.

**What the spike did (measured to work): calibrated gain at prepare time.**
- `prepare` runs the streaming voice itself once, offline, over the whole hit with the
  base params (LFO = 0).
- It records the pre-saturation peak and freezes `invPeak = 1 / peak` for every
  streamed hit.
- The cost equals today's cache render. It runs at the same moments (param change,
  per note for tonal engines), off the audio thread.
- Result: peaks identical to the cached render, and RMS error at the noise floor.

**Behaviour under modulation:**
- The gain stays fixed at the base-params calibration.
- Drive modulation still changes character, not volume, because
  `asymmetricSaturation` divides by its own drive-dependent denominator.
- Modulating a param that changes the pre-saturation level pushes the saturator
  harder or softer. Examples: `sub_level`, `wg_damping`, `click_level`. That is
  analog-like and bounded by tanh / hard clip, but it can audibly change loudness.
  A possible mitigation is a slow (about 50 ms) RMS-compensation smoother, applied
  only to modulated targets. It was not prototyped.
- Tonal engines need a calibration per note (peak depends on pitch). That is cheap: it
  is the same work `SampleCache` does today for every bass note.

**Alternatives considered and rejected:**
- Running AGC or peak follower: smears transients, the thing a drum machine sells.
- Look-ahead normalise: adds latency and still cannot see the full hit.
- Analytic per-engine peak models: fragile, and they drift silently when engine DSP
  changes.

**Single source of truth.** Once an engine has a streaming core, `SampleCache` should
fill its cache by running that same core offline (exactly what calibration does).
There is then one implementation per engine, and the cached and streamed sounds cannot
diverge.

## Effort to migrate all 14 engines (estimated)

**Infrastructure: about 1.5-2.5 weeks.**
- A per-engine POD param struct replaces the dict on the render path.
- Streaming voice pool on the audio thread, with sub-block trigger offsets (the spike
  renders whole blocks only) and voice stealing.
- prepare/calibration pipeline, per note for tonal engines, on the existing cache
  queues.
- LFO routing to synth params, with per-sample smoothing for gain-like targets.
  128-frame steps (2.9 ms) can zipper.
- A hybrid policy: only tracks with an in-hit synth-param modulation stream; all
  others keep zero-cost cached playback.
- Tests: golden comparison against today's render at the orig-vs-orig noise floor,
  and allocation-counter tests like the ones in this spike.

**Per engine: about 0.5-1.5 days each, about 2-3.5 weeks total.**
- No engine uses FFT, oversampling or reversal (grep).
- Whole-buffer `vDSP` stages become per-sample or per-block recursions.
- Random noise layers become noise tables or a seeded per-voice RNG.
- Static short layers (exciters, bursts) are rendered in prepare.
- Easiest (similar to the spiked two): Waveguide, PitchSweepDrum, KarplusStrong,
  Modal, FM2Op, Stochastic.
- Most work: FM4Op, LayeredTransient, DualOscNoise, MetallicPartials, VOSIM, Pulsar,
  Scanned, PhaseDist. These are multi-layer or depend on the hit length; the cost is
  in porting plus A/B listening against Waveguide-level quality.
- Pitch modulation (`note_hz` / `wg_pitch` inside a hit) on delay-line engines needs
  fractional-delay reads and delay lines allocated at maximum length. Neither is in
  the spike; add about 1 day per delay-line engine (Waveguide, KarplusStrong).

**C/C++ core: add about 30-50% to the infrastructure line, about 10-20% per engine.**
That covers the C++ target in both `Package.swift` and `project.yml`/xcodegen, the
Swift-C boundary, and tests driven from Swift.

**Total: about 4-6 weeks (Swift) or about 5-7 weeks (C/C++ core).** The C/C++ cost is
paid once. The Swift path would be paid again at the AU port.

## Recommendation: go, with a C/C++ render core

**Go.** CPU is not the obstacle. Streaming 24 voices costs about 2% of the block on
the M2 (measured) and an estimated 7% for the heaviest engine. Even pessimistic
slow-core projections leave room.

**Swift vs C on raw speed:**
- Tuned Swift (pointer storage, locals hoisted, no class-property access in the loop)
  is within about 1.25x of C (measured). That would be acceptable on its own.
- Naive Swift is 2.4x slower, purely because of exclusivity checks. That is an easy
  trap to fall into, but an easy one to avoid.

**Why C/C++ anyway:**
1. Apple's realtime-safe render API (macOS 27 SDK) is Swift-unavailable, and the AU
   port needs it.
2. clang verifies `nonblocking` at compile time, libm included (measured). Swift's
   only equivalent, `@_noLocks`, is underscored and rejects libm, Accelerate and
   cross-module calls (measured).
3. The spike found hidden ARC in "tuned" Swift (a struct-with-array method call
   retains every block). Only the checker caught it; the benchmark did not show it.
   In a 14-engine codebase maintained by humans, compile-time verification is worth
   more than the 25%.
4. Migrating the engines once into the language the AU port requires avoids rewriting
   14 engines twice.

**Shape:**
- Swift stays above the line: UI, presets, `prepare`, parameter resolution into POD
  structs, calibration scheduling.
- A small C (or C++ without exceptions, RTTI or allocation) library holds the
  per-engine `trigger` / `render_block` and the voice mixer.
- `SampleCache` renders through the same C core offline, so there is one DSP
  implementation per engine.

**Phasing:**
1. Port the voice mixer and one engine (Waveguide, the quality benchmark) to C,
   behind the hybrid policy.
2. Wire LFO -> synth param for that engine only.
3. Listen and A/B.
4. Then migrate the remaining engines one at a time, each gated by the golden-render
   test.

**Risks:**
- **Loudness under modulation.** Fixed calibrated gain means level-changing targets
  change saturation depth. This needs listening, and possibly a compensation smoother.
- **Zipper noise.** Per-block parameter steps on gain and filter targets need
  per-sample smoothing. Filter sweeps should keep state across coefficient changes
  (the spike does; `VDSPBiquad`-style).
- **Unmeasured headroom.** Only voice render + mix was measured. Per-track FX, reverbs
  and the master bus share the same budget, and older-iPad numbers are extrapolated.
  Profile the full callback on the oldest supported device before fixing a voice cap.
- **Determinism changes.** Engines that today draw fresh random noise on every cache
  render need explicit noise tables or a seeded RNG. Either can subtly change the
  sound; A/B each one.
- **Build complexity.** A C/C++ target must be added to both SwiftPM and the
  xcodegen project. Swift 6 strict concurrency at the pointer boundary needs
  `@unchecked Sendable` wrappers.
- **Hit-length semantics.** Engines whose DSP depends on the hit length must treat
  the voice length as a fixed parameter. Examples: PitchSweepDrum's 50 ms end fade,
  KarplusStrong's `maxRender` tail. Today the cache trims silence afterwards; a
  streaming voice should end on an envelope threshold instead.
- **Test infrastructure.** `GroovyBoxTests` does not build in `-c release`
  (`#if DEBUG` helpers). Release-mode perf tests will need their own target, as in
  this spike, or `#if DEBUG` guards fixed.
