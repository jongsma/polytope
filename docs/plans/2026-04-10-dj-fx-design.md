# DJ/Drum FX -- Design Spec

**Goal:** Real-time filter sweep, bit crusher, and stutter effects running in the audio callback, available per-track and on the master bus.

**Scope:** FX processing in audio callback, FX state management, FX UI tab in editor. Not in scope: delay-based effects (v0.5), reverb (v0.5).

---

## Architecture

FX run in the audio callback after voice mixing, before soft clip. Each track has an optional FX chain. The master bus has a separate FX chain. FX state persists across render calls.

```
Per voice: mix sample into per-track L/R accumulators
Per track: apply track FX chain (filter -> crush -> stutter)
Sum all tracks into master L/R
Apply master FX chain (filter -> crush -> stutter)
Soft clip output
```

## FX Types

### Filter Sweep

Resonant biquad filter with sweepable cutoff. Three types: lowpass, highpass, bandpass. The resonance (Q) creates the classic DJ filter sweep character.

**Parameters:**

| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| filter_type | 0-2 | 0 | 0=lowpass, 1=highpass, 2=bandpass |
| filter_freq | 20-20000 | 1000 | Cutoff/center frequency |
| filter_res | 0.5-20 | 2.0 | Resonance (Q factor) |
| filter_on | 0-1 | 0 | Active toggle |

### Bit Crusher

Sample rate reduction (sample-and-hold at lower rate) and bit depth reduction (quantize amplitude). From subtle lo-fi to extreme 1-bit destruction.

**Parameters:**

| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| crush_rate | 1-44 | 1 | Sample rate divisor (1=off, 44=~1kHz) |
| crush_bits | 1-16 | 16 | Bit depth (16=clean, 1=extreme) |
| crush_on | 0-1 | 0 | Active toggle |

### Stutter

Captures a short buffer of audio and loops it. Length in steps syncs to the sequencer tempo. Creates rhythmic glitch/repeat effects.

**Parameters:**

| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| stutter_len | 1-16 | 4 | Stutter length in steps |
| stutter_on | 0-1 | 0 | Active toggle |

## FX State

```swift
struct FXState {
    // Filter
    var filterOn: Bool = false
    var filterType: Int = 0
    var filterFreq: Float = 1000
    var filterRes: Float = 2.0
    var filterState: BiquadFilter = BiquadFilter.lowpass(cutoff: 1000, sampleRate: 44100, q: 2.0)

    // Bit crusher
    var crushOn: Bool = false
    var crushRate: Int = 1
    var crushBits: Int = 16
    var crushHoldL: Float = 0
    var crushHoldR: Float = 0
    var crushCounter: Int = 0

    // Stutter
    var stutterOn: Bool = false
    var stutterLen: Int = 4
    var stutterBuffer: ([Float], [Float]) = ([], [])
    var stutterPos: Int = 0
    var stutterCaptured: Bool = false
}
```

One `FXState` per track (6 total) + one for the master bus. Stored on `SequencerEngine`.

## Activation Modes

Each FX on/off toggle can work in two modes:
- **Toggle** -- click to turn on, click again to turn off (stays active)
- **Momentary** -- hold mouse button to activate, release to bypass

The mode is controlled by a modifier: regular click = toggle, option-click = momentary. This keeps the UI simple with one button per FX.

## Audio Callback Changes

The current callback mixes all voices into a single `left`/`right` pair. For per-track FX, we need per-track accumulators:

1. Instead of mixing all voices into one pair, accumulate per-track L/R buffers
2. After all voices for a frame: apply each track's FX chain to its accumulator
3. Sum all track accumulators into master L/R
4. Apply master FX chain
5. Soft clip

This requires changing `sequencerRender` to work with per-track buffers.

## UI

A new "FX" tab in EditorPanel (replacing the "coming soon" placeholder). Shows:
- Track-level FX when a track is selected
- Master FX when toggled to master view

Each FX section has:
- On/off toggle button
- Parameter knobs
- Filter type picker (for filter)

## Files

```
Sources/GroovyBox/
  Sequencer/
    FXState.swift                    # Create: FX state struct
    SequencerCallback.swift          # Modify: per-track FX processing
  Views/
    FXPanel.swift                    # Create: FX controls UI
    EditorPanel.swift                # Modify: wire FX tab
```

## Testing

- Filter processes signal (output differs from input)
- Bit crusher at rate=1, bits=16 passes signal unchanged
- Bit crusher at rate=44 reduces unique sample values
- Stutter captures and repeats buffer
- Per-track FX only affects its track
- Master FX affects final output
