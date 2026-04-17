# Delay Effects -- Design Spec

Phase 2 of v0.6 (Effects). Adds 5 per-track delay effects: Euclidean, BBD/PT2399,
Per-Band, Pitch-Shifting, and Waveguide Network.

---

## DelayEffect Protocol + DelayProcessor

```swift
protocol DelayEffect: AnyObject {
    var name: String { get }
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
    func reset()
}
```

Class-only (stateful -- circular buffers and filter state persist between calls).
Stereo in-place, `Float`-based, matching the pipeline. `reset()` clears all
buffers and state when switching delay types.

`DelayProcessor` is the per-track orchestrator:

```swift
class DelayProcessor {
    var type: Int = 0  // 0=Off, 1=Euclidean, 2=BBD, 3=PerBand, 4=PitchShift, 5=Waveguide
    var params: [String: Double] = [:]
    private var effect: DelayEffect?

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else { return }
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate,
                      params: params)
    }
}
```

When `type` changes, the old effect is discarded and a new one is created with
fresh pre-allocated buffers. Type change happens on the main thread via param
update, not on the audio thread. Type 0 = off (passthrough).

---

## Shared DSP: Circular Buffer

All 5 delays use circular buffers. Extract a shared utility rather than
duplicating the pattern:

```swift
struct CircularBuffer {
    private var buffer: [Float]
    private(set) var writePos: Int = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        self.buffer = [Float](repeating: 0, count: capacity)
    }

    mutating func write(_ value: Float) {
        buffer[writePos] = value
        writePos = (writePos + 1) % capacity
    }

    func read(offset: Int) -> Float {
        let idx = (writePos - offset + capacity) % capacity
        return buffer[idx]
    }

    func readLinear(offset: Float) -> Float {
        let idx0 = Int(offset)
        let frac = offset - Float(idx0)
        let s0 = read(offset: idx0)
        let s1 = read(offset: idx0 + 1)
        return s0 + (s1 - s0) * frac
    }

    mutating func clear() {
        buffer.withUnsafeMutableBufferPointer { buf in
            vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(capacity))
        }
        writePos = 0
    }
}
```

Pre-allocated at init for maximum delay length. No audio-thread allocations.

---

## Effect 1: Euclidean Delay

Rhythmically distributed multi-tap delay. Tap positions computed via
the existing `bjorklund` function from the sequencer module.

**Signal chain:**
1. Compute Euclidean pattern: `bjorklund(k: taps, n: steps)`
2. Convert active tap positions to sample offsets: `slot * stepMs * sr / 1000`
3. Per sample: write input + feedback into circular buffer, read all taps,
   sum with per-tap decay, apply one-pole lowpass on feedback path

**Parameters (7):**

| Parameter | Key | Range | Default | UI Label |
|-----------|-----|-------|---------|----------|
| Grid steps | dl_steps | 4-32 | 16 | STEPS |
| Active taps | dl_taps | 1-16 | 5 | TAPS |
| Step duration | dl_time | 10-250 ms | 60 | TIME |
| Feedback | dl_feedback | 0-0.9 | 0.4 | FEEDBACK |
| Tap decay | dl_decay | 0.3-1.0 | 0.75 | DECAY |
| Feedback LP | dl_filter | 500-18000 Hz | 6000 | FILTER |
| Dry/wet | dl_mix | 0-1 | 0.5 | MIX |

Tap positions recomputed only when steps, taps, or time change.
Max buffer size: 32 * 250ms * 44100 = 352800 samples (~1.4 MB).

---

## Effect 2: BBD / PT2399 Emulation

Bucket Brigade Device emulation with chip character selection. Models
clock-dependent bandwidth compression, sample-and-hold between clock ticks,
soft saturation, and LFO clock modulation for chorus/vibrato.

**Chip behaviors:**

| Chip | Stages | Max delay | Saturation | Noise character |
|------|--------|-----------|------------|-----------------|
| MN3005 | 4096 | ~1365ms | Soft tanh | Thermal hiss |
| MN3205 | 2048 | ~683ms | Soft tanh | Moderate hiss |
| SAD1024 | 1024 | ~341ms | Soft tanh | Grittier |
| PT2399 | 1024 | ~340ms | Harder clip | Digital grit, aliasing at long times |

PT2399 differences from true BBD:
- DRAM shift register, not capacitor -- harsher clock bleed (square-ish)
- At long delay times, aliasing artifacts become musical (lo-fi breakup)
- Self-oscillation at high feedback is more aggressive and digital

**Signal chain:**
1. Input highpass at 20 Hz
2. Anti-aliasing lowpass tracking clock: `cutoff = f_clock / 3`
3. Soft saturation (tanh for BBD chips, harder clip for PT2399)
4. Circular buffer shift register, advanced on clock ticks
5. Sample-and-hold output between ticks
6. Output reconstruction lowpass (same cutoff as input)
7. Feedback path with optional tone control
8. LFO modulates clock frequency for chorus/vibrato
9. Dry/wet mix

Clock frequency derived from delay time: `f_clock = stages / (2 * delay_s)`.
Fractional clock accumulator handles non-integer tick spacing.

**Parameters (8):**

| Parameter | Key | Range | Default | UI Label |
|-----------|-----|-------|---------|----------|
| Delay time | dl_time | 10-1365 ms | 200 | TIME |
| Feedback | dl_feedback | 0-0.9 | 0.4 | FEEDBACK |
| Input drive | dl_drive | 0.5-3 | 1.2 | DRIVE |
| Output tone | dl_tone | 0-1 | 0.5 | TONE |
| LFO rate | dl_lfo_rate | 0-10 Hz | 0 | LFO RATE |
| LFO depth | dl_lfo_depth | 0-0.5 | 0 | LFO DEPTH |
| Chip select | dl_chip | 0-3 | 0 | CHIP |
| Dry/wet | dl_mix | 0-1 | 0.5 | MIX |

CHIP is a discrete parameter with labels: MN3005 / MN3205 / SAD1024 / PT2399.
Max buffer: 4096 samples (the shift register, not a time-based buffer).

---

## Effect 3: Per-Band Delay

Frequency-dispersive echo. Signal split into bands via Linkwitz-Riley crossovers,
each band delayed by a different amount. Low frequencies arrive later than highs,
creating an "unfolding" echo.

**Signal chain:**
1. Split into N bands via 4th-order Linkwitz-Riley crossovers
   (two cascaded Butterworth biquads per crossover)
2. Each band writes to its own circular buffer with its own delay time:
   `delay[i] = base + i * spread / (n_bands - 1)`
3. Per-band feedback with tilt: `feedback * tilt^i`
4. One-pole lowpass on each feedback path
5. Sum all delayed bands
6. Dry/wet mix

**Parameters (7):**

| Parameter | Key | Range | Default | UI Label |
|-----------|-----|-------|---------|----------|
| Band count | dl_bands | 2-4 | 3 | BANDS |
| Base delay | dl_base | 10-1000 ms | 80 | BASE |
| Delay spread | dl_spread | 0-500 ms | 120 | SPREAD |
| Feedback | dl_feedback | 0-0.85 | 0.45 | FEEDBACK |
| Feedback tilt | dl_tilt | 0.5-1.5 | 0.85 | TILT |
| Feedback LP | dl_filter | 500-18000 Hz | 5000 | FILTER |
| Dry/wet | dl_mix | 0-1 | 0.5 | MIX |

BANDS is a discrete parameter with labels: 2 / 3 / 4.
Delay mode fixed to linear (low bands shortest).
Crossover frequencies derived from band count:
- 2 bands: 1200 Hz
- 3 bands: 400 Hz, 3000 Hz
- 4 bands: 300 Hz, 1200 Hz, 5000 Hz

Max buffer per band: 1500ms * 44100 = 66150 samples. 4 bands = ~1 MB.

---

## Effect 4: Pitch-Shifting Delay

Each feedback iteration is pitch-shifted via two crossfading granular read heads
with Hann windows. Stacks intervals on each repeat: +7 semitones stacks fifths,
+12 gives shimmer reverb.

**Signal chain:**
1. Write input into circular delay buffer
2. Two granular read heads offset by grain_size/2, each advancing at
   `ratio = pow(2, shift / 12)` samples per sample
3. Crossfade via Hann window: `output = A * hann(A_phase) + B * hann(B_phase)`
4. Pitched output fed back with lowpass on feedback path
5. Dry/wet mix

At `shift = 0` this is a standard feedback delay (sanity check).

**Parameters (6):**

| Parameter | Key | Range | Default | UI Label |
|-----------|-----|-------|---------|----------|
| Delay time | dl_time | 10-2000 ms | 300 | TIME |
| Pitch shift | dl_shift | -24 to +24 st | 7 | SHIFT |
| Feedback | dl_feedback | 0-0.85 | 0.5 | FEEDBACK |
| Grain size | dl_grain | 20-120 ms | 60 | GRAIN |
| Feedback LP | dl_filter | 1000-20000 Hz | 12000 | FILTER |
| Dry/wet | dl_mix | 0-1 | 0.5 | MIX |

SHIFT is a discrete parameter with semitone labels.
Max buffer: 2000ms * 44100 = 88200 samples.

---

## Effect 5: Waveguide Network

4 coupled delay lines connected via scattering junctions. Resonant pitches
determined by line lengths. Ringing, metallic, deeply resonant character.

**Signal chain:**
1. Compute delay line lengths from preset and base frequency
2. Per sample: inject input at junction J1, scatter between waveguides,
   propagate through delay lines, apply loss filter at terminations,
   scatter at J2, tap output
3. Allpass interpolation for fractional delay (accurate pitch tuning)
4. Highpass to remove DC, drive, dry/wet mix

**Length presets:**
- 0 (Unison): all lines within a semitone of base_freq (dense beating)
- 1 (Fifth+Octave): f, 3f/2, 2f, 3f (clean harmonics)
- 2 (Metal): sqrt(1), sqrt(2), sqrt(3), sqrt(5) ratios (inharmonic)
- 3 (Custom): uses FREQ as single knob for all lengths scaled by preset 1 ratios

**Parameters (6):**

| Parameter | Key | Range | Default | UI Label |
|-----------|-----|-------|---------|----------|
| Base frequency | dl_freq | 40-2000 Hz | 220 | FREQ |
| Length preset | dl_preset | 0-3 | 1 | PRESET |
| Loss per trip | dl_loss | 0.8-0.9999 | 0.995 | LOSS |
| Impedance ratio | dl_impedance | 0.1-10 | 1.0 | IMPEDANCE |
| Output drive | dl_drive | 0.5-3 | 1.15 | DRIVE |
| Dry/wet | dl_mix | 0-1 | 0.5 | MIX |

PRESET is discrete with labels: Unison / Fifth / Metal / Custom.
Max buffer per line: sr / 40 Hz = 1102 samples. 4 lines = trivial memory.

---

## Pipeline Integration

**Signal chain order in SequencerCallback Pass 3:**
```
Per-track buffer -> FXProcessor (filter/crush/stutter) -> DelayProcessor -> sum to master
```

**SequencerEngine:**
```swift
private var trackDelays: [DelayProcessor] = (0..<Const.tracks.count).map { _ in DelayProcessor() }
```

Passed to `sequencerRender()` alongside existing `trackFX`. New method:
```swift
func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
    trackDelays[index].updateType(type, sampleRate: Const.sampleRate)
    trackDelays[index].params = params
}
```

**Parameter flow:** UI writes type + params on main thread, audio callback reads.
Atomic on arm64 for `Int` and `Double`.

---

## UI: DELAY Section in FXPanel

New section in the horizontal scroll after STUTTER (track mode only, not master):

- DELAY toggle button (same style as FILTER/CRUSH/STUTTER)
- Type picker menu: Off / Euclidean / BBD / Per-Band / Pitch-Shift / Waveguide
- Dynamic knobs that change based on selected type

Discrete params (CHIP, BANDS, PRESET, SHIFT) render as menus using the
existing `discreteParamMenu` pattern from SoundEditor.

**Callback:** `onDelayChanged: (Int, Int, [String: Double]) -> Void`
(trackIndex, delayType, params). Threaded: FXPanel -> EditorPanel ->
ContentView -> SequencerEngine.

---

## Files

| File | Purpose |
|------|---------|
| `Sources/GroovyBox/DSP/DelayEffect.swift` | Protocol + DelayProcessor |
| `Sources/GroovyBox/DSP/DSPCircularBuffer.swift` | Shared circular buffer struct |
| `Sources/GroovyBox/DSP/EuclideanDelay.swift` | Euclidean multi-tap |
| `Sources/GroovyBox/DSP/BBDDelay.swift` | BBD/PT2399 emulation |
| `Sources/GroovyBox/DSP/PerBandDelay.swift` | Frequency-dispersive |
| `Sources/GroovyBox/DSP/PitchShiftDelay.swift` | Granular interval stacking |
| `Sources/GroovyBox/DSP/WaveguideDelay.swift` | Coupled resonator network |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Add delay to Pass 3 |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Own trackDelays array |
| `Sources/GroovyBox/Views/FXPanel.swift` | Add DELAY section |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Thread callback |
| `Sources/GroovyBox/ContentView.swift` | Wire to engine |
| `Tests/GroovyBoxTests/DelayTests.swift` | Tests for all 5 types + processor |

---

## Test Plan

**DelayProcessor:**
- Type 0 (off) is passthrough
- Type change creates correct effect instance
- Reset clears state

**Per effect (all 5):**
- Output differs from input when active (non-passthrough)
- Feedback produces decaying repeats (energy at tail > 0)
- Mix=0 produces dry signal
- No NaN/Inf at extreme parameters
- Effect-specific behavior:
  - Euclidean: different tap counts produce different rhythm patterns
  - BBD: longer delay time produces darker output (bandwidth compression)
  - Per-Band: different band counts produce different dispersive character
  - Pitch-Shift: shift=0 matches standard delay, shift=12 produces octave cascade
  - Waveguide: different presets produce different resonant pitches

**Integration:**
- Delay runs after FXProcessor in pipeline
- Full test suite still passes after wiring
