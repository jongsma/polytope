# vDSP Block-Based Audio Pipeline

**Date:** 2026-04-11
**Status:** Design
**Scope:** Restructure `sequencerRender()` from per-frame scalar loop to multi-pass block pipeline using Accelerate/vDSP

## Problem

The audio callback processes every sample individually: voice mixing, FX, and soft clipping all run in a per-frame loop. This prevents vectorization and leaves performance on the table. The v0.6 effects (delay, reverb) will add significant per-sample work, making this the right time to restructure.

## Design

### Pipeline passes

The callback becomes four sequential passes over the frame block (typically 1024 frames):

**Pass 1 -- Step boundaries and voice triggering (scalar)**

Walk `sampleInStep` forward by `frameCount`. For each step boundary that falls within the block:
- Record the frame offset where it occurs
- Trigger new voices with a `triggerFrame` field indicating where in the block they start
- Handle choke groups (fade out choked voices)
- Handle pattern swap and groove offsets
- Publish `currentStep` for UI

Most blocks contain 0 or 1 step boundaries (at 120 BPM a step is ~5512 samples vs 1024-frame blocks). The rare 2-boundary case at high BPM / low buffer sizes works naturally since we just record each boundary's frame offset.

**Pass 2 -- Voice rendering into per-track buffers (vDSP)**

Clear all track buffers with `vDSP.clear()`. For each active voice:

```
startFrame = max(0, voice.triggerFrame)
samplesAvailable = voice.sample.count - voice.position
count = min(frameCount - startFrame, samplesAvailable)

// Copy sample slice, scaled by velocity * gain
vDSP.multiply(voice.sample[pos..<pos+count], scalar: velocity * gain, result: &tempBuf)

// Fade-out envelope for choked voices (linear ramp)
if voice.isFadingOut:
    vDSP.multiply(tempBuf[0..<count], fadeRamp[offset..<offset+count], result: &tempBuf)

// Pan and accumulate
vDSP.multiply(tempBuf, scalar: min(1, 1 - pan), result: &panBufL)
vDSP.multiply(tempBuf, scalar: min(1, 1 + pan), result: &panBufR)
vDSP.add(panBufL, trackBufL[track][startFrame...], result: &trackBufL[track][startFrame...])
vDSP.add(panBufR, trackBufR[track][startFrame...], result: &trackBufR[track][startFrame...])
```

Voice position advances by `count`. Voices that exhaust their sample or complete their fade are deactivated.

**Pass 3 -- Per-track FX (block processing)**

For each track, apply the FX chain to the full `trackBufL[t]` / `trackBufR[t]` buffers:

- **Filter:** Replace per-sample `processSample()` with `vDSP_biquad()`. This processes an entire float buffer through a biquad IIR in one call. Each track gets separate L/R biquad delay elements (upgrade from current mono-linked to true stereo).
- **Bit crusher:** Process buffer in-place. Rate reduction via stride copy, bit reduction via `vDSP.multiply` + `vDSP_vfixr32` (round) + `vDSP.divide`.
- **Stutter:** Buffer capture/playback is memcpy of regions -- already block-friendly.

After FX, sum each track buffer into master L/R accumulators using `vDSP.add`.

**Pass 4 -- Master FX and soft clip (vDSP)**

- Apply master FX chain (same block-based filter/crush/stutter as pass 3)
- Soft clip: `vForce.tanh(masterL)` then `vDSP.multiply(scalar: 0.98)`
- Copy results to the `AudioBufferList` output pointers

### Pre-allocated buffers

All scratch buffers allocated once in `SequencerEngine.start()`, never on the audio thread:

| Buffer | Size | Purpose |
|--------|------|---------|
| `tempBuf` | 1024 | Single-voice scratch for scaling |
| `panBufL`, `panBufR` | 1024 | Pan-split scratch |
| `masterL`, `masterR` | 1024 | Master accumulator |
| `fadeRamp` | 180 | Pre-computed linear fade ramp (1.0 -> 0.0) |

Existing `trackBufL` / `trackBufR` arrays remain (already 1024 per track).

### Voice struct changes

Add `triggerFrame: Int` field to `Voice`. Set when a voice is activated during pass 1. Defaults to 0 (voice starts at beginning of block). Reset to 0 after the first render pass processes it.

### FXState changes

- Replace `BiquadFilter` with `vDSP_biquad` setup data (`vDSP_biquad_Setup` opaque pointer + delay arrays)
- Add separate L/R delay element arrays for true stereo filtering
- `FXProcessor` methods change from `(Float, Float) -> (Float, Float)` to `(inout [Float], inout [Float], Int) -> Void` (process buffers in-place with frame count)

### BiquadFilter changes

Keep the existing `BiquadFilter` struct for off-thread use (synth engine rendering in `SampleCache`). Add a new `VDSPBiquad` wrapper for audio-thread block processing:

```swift
final class VDSPBiquad {
    private var setup: OpaquePointer
    private var delayL: [Double]  // vDSP_biquad needs Double delays
    private var delayR: [Double]

    init(coefficients: [Double])     // b0, b1, b2, a1, a2
    func process(_ input: UnsafePointer<Float>, _ output: UnsafeMutablePointer<Float>, count: Int)
    func updateCoefficients(...)     // smooth param changes without crackle
}
```

Note: `vDSP_biquad` uses `Double` for delay elements and coefficients but processes `Float` signal data. The existing `BiquadFilter` coefficient math can be reused by promoting to `Double`.

### DSPSaturation changes

Replace scalar loops with vDSP:

- `softClip()`: `vForce.tanh()` + `vDSP.multiply(scalar: ceiling)`
- `asymmetricSaturation()`: split positive/negative samples, apply vDSP tanh to each, recombine
- `waveFold()`: `vDSP.clip()` + conditional fold via vDSP

### What does NOT change

- `SampleCache` -- already buffer-based, runs off audio thread
- `SequencerPattern`, `TrackState` -- data model unchanged
- `SequencerEngine` public API -- only internal buffer allocation changes
- Synth engine `render()` calls -- vDSP in engines is a separate TODO item
- `chokeGroups` dict -- same logic, just triggered at different point in pipeline

## Testing strategy

1. **Unit tests for VDSPBiquad** -- compare output against existing `BiquadFilter.process()` for same input signal. Must match within float epsilon.
2. **Unit tests for vDSP saturation** -- compare `softClip`, `asymmetricSaturation`, `waveFold` output against current scalar implementations.
3. **FX block processing tests** -- adapt existing `FXTests` to block-based API. Same test cases, different calling convention.
4. **Integration: silent render** -- render N blocks through the full pipeline with a known pattern, verify output is non-silent and bounded [-1, 1].
5. **Integration: voice timing** -- verify that a voice triggered at `triggerFrame=500` in a 1024-frame block produces silence for frames 0-499 and signal for frames 500+.
6. **Regression: A/B comparison** -- render the same pattern through old (scalar) and new (vDSP) pipelines, compare RMS difference is below threshold (allowing for float precision differences in tanh/filter).

## Files changed

| File | Change |
|------|--------|
| `SequencerCallback.swift` | Rewrite: per-frame loop becomes 4-pass pipeline |
| `SequencerPattern.swift` | Add `triggerFrame` to `Voice` |
| `SequencerEngine.swift` | Allocate scratch buffers, update `start()` |
| `FXState.swift` | Block-based `FXProcessor`, `VDSPBiquad` for filter |
| `DSPSaturation.swift` | Replace scalar loops with vDSP calls |
| `DSPFilters.swift` | Add `VDSPBiquad` class alongside existing `BiquadFilter` |
| `FXTests.swift` | Adapt to block-based API |
| `DSPTests.swift` | Add vDSP comparison tests |

## Risks

- **vDSP_biquad coefficient format** -- vDSP uses a specific 5-element coefficient array `[b0, b1, b2, a1, a2]` with different sign convention than our manual implementation (vDSP negates a1/a2 internally). Must verify coefficient mapping carefully.
- **Float precision** -- vDSP operations may produce slightly different results than scalar Swift due to SIMD reduction order. Tests should use epsilon comparison, not exact equality.
- **Stutter buffer capture** -- current stutter captures sample-by-sample. Block-based version captures in chunks. Need to handle the case where capture completes mid-block.
