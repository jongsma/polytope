# Reverb Effects -- Design Spec

Phase 3 of v0.6 (Effects). Adds 6 per-track reverb effects: FDN, Spring,
Diffusion (Schroeder), Granular, Plate, and Modal. Near-exact parallel to
the delay architecture built in phase 2.

---

## ReverbEffect Protocol + ReverbProcessor

```swift
protocol ReverbEffect: AnyObject {
    var name: String { get }
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
    func reset()
}
```

Same shape as `DelayEffect`: class-only (stateful), stereo in-place,
`Float`-based, `reset()` clears buffers when switching types.

```swift
class ReverbProcessor {
    private(set) var type: Int = 0  // 0=Off, 1=FDN, 2=Spring, 3=Diffusion, 4=Granular, 5=Plate, 6=Modal
    var params: [String: Double] = [:]
    private var effect: ReverbEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = FDNReverb(sampleRate: sampleRate)
        case 2: effect = SpringReverb(sampleRate: sampleRate)
        case 3: effect = DiffusionReverb(sampleRate: sampleRate)
        case 4: effect = GranularReverb(sampleRate: sampleRate)
        case 5: effect = PlateReverb(sampleRate: sampleRate)
        case 6: effect = ModalReverb(sampleRate: sampleRate)
        default: effect = nil
        }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else { return }
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate,
                      params: params)
    }
}
```

Type 0 = off (passthrough). Type change happens on main thread via param
update. New effect instance gets fresh pre-allocated buffers.

---

## ReverbPrimes Utility

Centralized prime tables to prevent comb filtering. Each reverb type that
uses delay lines picks its own mutually coprime set.

```swift
// Sources/GroovyBox/DSP/ReverbPrimes.swift
struct ReverbPrimes {
    // FDN base delay line lengths at 44100 Hz (8 mutually coprime primes)
    // Scale by (sampleRate / 44100) * roomSize for other rates/sizes
    static let fdnBaseLengths: [Int] = [1559, 1481, 1367, 1249, 1171, 1049, 983, 877]

    // Schroeder diffusion comb filters (4 coprime)
    static let diffusionCombLengths: [Int] = [1687, 1601, 2053, 2251]

    // Schroeder diffusion allpass filters (2 coprime, shorter)
    static let diffusionAllpassLengths: [Int] = [389, 307]

    // Spring reverb allpass chain lengths per spring (3 springs, 4 stages each)
    static let springAllpassLengths: [[Int]] = [
        [97, 139, 173, 211],
        [113, 163, 197, 241],
        [127, 181, 223, 269]
    ]

    // Plate reverb 2D grid allpass lengths
    static let plateAllpassLengths: [Int] = [142, 107, 379, 277, 672, 908, 1800, 2656]
}
```

All arrays are `static let` -- compile-time constants, zero runtime cost.
Scaled at runtime to match actual sample rate and room size parameters.

---

## Effect 1: FDN Reverb (Feedback Delay Network)

The mathematical core of modern algorithmic reverb. 8 delay lines
connected via a Hadamard butterfly mixing matrix, with per-line loss
filters. Default algorithm for big halls and rooms.

**Signal chain:**
1. Pre-delay (configurable, single circular buffer)
2. Input diffusion: two allpass stages smear transients
3. FDN loop per sample:
   - Read tail of each delay line
   - Per-line loss filter (one-pole LP, coefficient from RT60 formula)
   - Hadamard butterfly mix (3 stages for 8 lines)
   - Inject input (equal to all lines)
   - Write mixed signal to line heads
4. Output tap: two outputs from different lines (stereo decorrelation)
5. DC highpass + output tone lowpass
6. Dry/wet mix

**Loss filter coefficient:** `g = exp(-6.908 * delayLengthSeconds / decayTime)` (RT60 formula, attenuates each round trip to target the decay time).

**Parameters (8):**

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| rv_size | 0.1-3.0 | 1.0 | SIZE |
| rv_predelay | 0-100 ms | 12 | PREDELAY |
| rv_decay | 0.1-20 s | 2.5 | DECAY |
| rv_damping | 0-1 | 0.4 | DAMPING |
| rv_diffusion | 0-1 | 0.65 | DIFFUSION |
| rv_low_cut | 20-500 Hz | 80 | LOW CUT |
| rv_high_cut | 1000-20000 Hz | 8000 | HIGH CUT |
| rv_mix | 0-1 | 0.3 | MIX |

Fixed (not exposed): 8 delay lines, modulation depth 0.15, mod rate 0.5 Hz, stereo width 0.8.

---

## Effect 2: Spring Reverb

Physical model of a coiled spring. Chain of allpass filters creates the
characteristic dispersive "boing" with chirp decay. Mono or two-spring
stereo (3 springs modeled, mixed down).

**Signal chain:**
1. Input highpass (spring drivers have no bass response)
2. Soft saturation (driver coil nonlinearity)
3. Three parallel allpass chains (3 springs), each with 4 allpass stages at coprime lengths
4. Cross-feedback between springs (mechanical coupling)
5. Per-spring lowpass for damping
6. Output mix
7. Bright EQ tilt (spring treble emphasis)
8. Dry/wet mix

**Allpass chain:** creates frequency-dependent delay (dispersion) -- low frequencies travel slower than highs, producing the classic chirp.

**Parameters (7):**

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| rv_tension | 0-1 | 0.5 | TENSION |
| rv_decay | 0.5-8 s | 2.0 | DECAY |
| rv_bounce | 0-1 | 0.3 | BOUNCE |
| rv_tone | 0-1 | 0.55 | TONE |
| rv_damping | 0-1 | 0.3 | DAMPING |
| rv_drive | 0.5-3 | 1.2 | DRIVE |
| rv_mix | 0-1 | 0.35 | MIX |

`tension` scales all allpass lengths. `bounce` is the cross-feedback
amount (higher = more boing). Fixed: 3 springs, 4 allpass stages per spring.

---

## Effect 3: Diffusion Reverb (Schroeder)

Classic Schroeder reverb: parallel comb filters in series with allpass
filters. The original algorithmic reverb from 1962, still musically
useful for smaller spaces. Simpler and cheaper than FDN.

**Signal chain:**
1. Pre-delay (short)
2. 4 parallel comb filters (mutually coprime lengths), summed
3. 2 series allpass filters (smoothing)
4. Modulation: LFO adds slight delay line length variation
5. Low/high cut filters
6. Dry/wet mix

**Comb filter:** delay line with feedback coefficient controlling decay
time. Produces discrete echoes.
**Allpass filter:** delay + feedforward/feedback that preserves magnitude
but smears phase, increasing echo density.

**Parameters (8):**

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| rv_size | 0.2-2.0 | 1.0 | SIZE |
| rv_decay | 0.3-8 s | 1.5 | DECAY |
| rv_diffusion | 0-1 | 0.7 | DIFFUSION |
| rv_damping | 0-1 | 0.4 | DAMPING |
| rv_mod | 0-1 | 0.2 | MOD |
| rv_low_cut | 20-500 Hz | 80 | LOW CUT |
| rv_high_cut | 1000-20000 Hz | 10000 | HIGH CUT |
| rv_mix | 0-1 | 0.3 | MIX |

---

## Effect 4: Granular Reverb

Time-scattered grain cloud. Input is chopped into overlapping grains,
each played back at a random offset with a pitch offset. Creates
ambient, smeared, textural reverbs.

**Signal chain:**
1. Input written to circular buffer
2. Grain scheduler: every `N` samples, spawn a new grain
3. Each grain: Hann-windowed read at random offset within [0, decay*sr]
4. Grains mixed to output
5. Optional pitch offset per grain
6. Stereo spread via L/R offset randomization
7. Dry/wet mix

**Implementation:** 8-16 concurrent grain voices in a pool. New grain
triggers overwrite the oldest (voice stealing).

**Parameters (7):**

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| rv_size | 0.1-4 s | 1.5 | SIZE |
| rv_density | 0-1 | 0.6 | DENSITY |
| rv_grain | 20-500 ms | 120 | GRAIN |
| rv_decay | 0.5-10 s | 3.0 | DECAY |
| rv_pitch | -12 to 12 st | 0 | PITCH |
| rv_spread | 0-1 | 0.7 | SPREAD |
| rv_mix | 0-1 | 0.4 | MIX |

---

## Effect 5: Plate Reverb

Models a 2D wave propagating on a metal plate. Short pre-echoes followed
by dense diffuse tail. Classic EMT 140 character: metallic sheen,
brighter than halls, common for vocals/snares.

**Signal chain (Dattorro-inspired):**
1. Pre-delay
2. Input diffusion: 4 allpass filters in series (using `plateAllpassLengths`)
3. Tank: two coupled delay lines with cross-feedback, each with its own allpass modulator
4. Modulation: slow LFO for shimmer
5. Lowpass on feedback path (damping)
6. Multi-tap output: 3 taps per side at different positions
7. Dry/wet mix

**Parameters (7):**

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| rv_size | 0.3-2.0 | 1.0 | SIZE |
| rv_decay | 0.3-10 s | 2.0 | DECAY |
| rv_damping | 0-1 | 0.35 | DAMPING |
| rv_diffusion | 0-1 | 0.75 | DIFFUSION |
| rv_mod | 0-1 | 0.25 | MOD |
| rv_low_cut | 20-500 Hz | 100 | LOW CUT |
| rv_mix | 0-1 | 0.3 | MIX |

---

## Effect 6: Modal Reverb

Bank of tuned resonators (biquad bandpass filters). No delay lines.
Each "mode" rings at a specific frequency with a decay time. Produces
pitched, body-like resonance -- useful for tonal reverbs, singing bowls,
bells, room modes.

**Signal chain:**
1. Input drives N parallel biquad bandpass resonators
2. Each resonator tuned to a mode frequency (mode table per preset)
3. Mode decay time sets biquad Q
4. Summed output
5. Drive saturation
6. Damping: global highpass/lowpass on output
7. Dry/wet mix

**Presets (discrete MODES param):**
- 0: **Bell** -- inharmonic [1, 2.76, 5.40, 8.93, 13.34, 18.64] (tubular bell ratios)
- 1: **Bar** -- [1, 2.758, 5.404, 8.933, 13.345, 18.64] * 0.5 (wood bar)
- 2: **Plate** -- [1, 1.41, 1.73, 2.08, 2.45, 2.88] (Bessel/sqrt ratios)
- 3: **Cymbal** -- dense random inharmonic set (12 modes)
- 4: **Custom** -- 6 harmonic modes (1, 2, 3, 4, 5, 6)

**Parameters (7):**

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| rv_decay | 0.3-10 s | 2.0 | DECAY |
| rv_damping | 0-1 | 0.3 | DAMPING |
| rv_tone | 20-4000 Hz | 200 | TONE |
| rv_modes | 0-4 | 0 | MODES (discrete) |
| rv_inharm | 0-1 | 0.3 | INHARM |
| rv_drive | 0.5-3 | 1.2 | DRIVE |
| rv_mix | 0-1 | 0.3 | MIX |

`tone` is the base frequency. `inharm` stretches mode ratios toward
inharmonicity. `modes` is a discrete preset picker (uses the existing
`discreteParamMenu` pattern).

---

## Pipeline Integration

**SequencerEngine:**
```swift
private var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }

func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
    guard index >= 0 && index < trackReverbs.count else { return }
    trackReverbs[index].updateType(type, sampleRate: Const.sampleRate)
    trackReverbs[index].params = params
}
```

**SequencerCallback Pass 3** (the per-track loop) gets a new line:

```swift
FXProcessor.process(left: &trackBufL[t], ...)
trackDelays[t].process(...)
trackReverbs[t].process(left: &trackBufL[t], right: &trackBufR[t],
                        frameCount: frameCount, sampleRate: Const.sampleRate)
// then vDSP_vadd to master
```

**Signal chain order:**
```
Per-track buffer
  -> FXProcessor (filter/crush/stutter)
  -> DelayProcessor
  -> ReverbProcessor  [NEW]
  -> sum to master
```

`sequencerRender()` gets a new `trackReverbs: inout [ReverbProcessor]` parameter.

---

## UI: REVERB Section in FXPanel

New section in the horizontal scroll after DELAY, only visible in track
mode. Same structure as the DELAY section:

- REVERB toggle menu with 7 options: Off, FDN, Spring, Diffusion, Granular, Plate, Modal
- Dynamic knobs that change based on selected type
- Type changes call `onReverbChanged(trackIndex, type, params)`

**Callback chain:** `onReverbChanged: (Int, Int, [String: Double]) -> Void` threaded through FXPanel -> EditorPanel -> ContentView -> `SequencerEngine.setTrackReverb()`.

**Param keys all prefixed `rv_`** to avoid collision with `dl_` delay keys and other effect params.

**Discrete parameters:**
- Modal's `rv_modes` renders as a menu: "Bell / Bar / Plate / Cymbal / Custom"

---

## Files

| File | Purpose |
|------|---------|
| `Sources/GroovyBox/DSP/ReverbEffect.swift` | Protocol + ReverbProcessor |
| `Sources/GroovyBox/DSP/ReverbPrimes.swift` | Shared prime tables |
| `Sources/GroovyBox/DSP/FDNReverb.swift` | Feedback delay network |
| `Sources/GroovyBox/DSP/SpringReverb.swift` | Allpass chain spring model |
| `Sources/GroovyBox/DSP/DiffusionReverb.swift` | Schroeder comb/allpass |
| `Sources/GroovyBox/DSP/GranularReverb.swift` | Time-scattered grains |
| `Sources/GroovyBox/DSP/PlateReverb.swift` | Dattorro-style plate model |
| `Sources/GroovyBox/DSP/ModalReverb.swift` | Biquad resonator bank |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Add reverb to Pass 3 |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Own trackReverbs array |
| `Sources/GroovyBox/Views/FXPanel.swift` | Add REVERB section |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Thread callback |
| `Sources/GroovyBox/ContentView.swift` | Wire to engine |
| `Tests/GroovyBoxTests/ReverbTests.swift` | Tests for all 6 types |

---

## Test Plan

**ReverbProcessor:**
- Type 0 (off) is passthrough
- Type change creates correct effect instance
- Reset clears state

**Per effect (all 6):**
- Impulse input produces decaying tail (energy beyond input burst)
- mix=0 produces dry signal
- mix=1 with bypass-equivalent settings produces wet only
- No NaN/Inf at extreme parameters
- Effect-specific behavior:
  - FDN: different room sizes produce different tail lengths
  - Spring: chirp response (frequency sweep visible in output)
  - Diffusion: echo density increases over time
  - Granular: output has grain-sized envelope modulation
  - Plate: dense diffuse tail (no discrete echoes)
  - Modal: spectral peaks at expected mode frequencies

**Integration:**
- Reverb runs after delay in pipeline
- Full test suite still passes after wiring
- Reverb on a track doesn't affect other tracks
