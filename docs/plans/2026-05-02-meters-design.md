# Meters -- Design

**Date:** 2026-05-02
**Target version:** v0.7

## Goal

Two new always-visible meters fill the most painful gaps in the current
metering surface:

1. **Limiter gain-reduction meter** in `DynamicsPanel`, alongside the
   existing compressor GR meter. The compressor side already shows GR via
   a 12-LED column; the limiter section currently has only a CEILING knob
   with no feedback on whether the limiter is actually engaging.
2. **Master output stereo meter** in `TransportBar`, adjacent to the
   master-volume slider. Today the master meter is mixer-window-only, so
   you have to open the mixer to see whether the master bus is clipping.

These are A + B from the gap survey. Per-track meters in the main grid
(C) and pre/post-FX meters in the FX panel (D) are out of scope for this
work and tracked separately as "maybe future" in TODO.md.

## Non-goals

- No per-track meters outside the mixer window.
- No pre/post-FX meters in the FX panel.
- No spectrum / FFT display.
- No numeric dB readout in the transport bar (the meter is a glance cue;
  the mixer window already has precise readouts).
- No separate clipping-LED widget (the existing red gradient at the top
  of `MeterView` is the clipping cue).
- No accessibility surface change beyond what `MeterView` and the master
  volume slider already provide.
- No `.groovy` preset format change. Meter state is runtime-only.

## Architecture

### Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Sequencer/MixerViewState.swift` -> `MeterUiState.swift` | **Rename + drop "Mixer" prefix.** Class renamed to `MeterUiState`, file renamed accordingly. Same `@Observable` type, same `MeterValues` struct, same 30 Hz timer + decay + peak-hold logic. No behaviour change. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Already owns the instance via `mixerViewState`. Rename the field to `meterUiState`. Move the `start()` / `stop()` / `resetAll()` lifecycle in from `MixerWindow`: `SequencerEngine.start()` (line ~80) calls `meterUiState.start()`; `SequencerEngine.stop()` (line ~183) calls `meterUiState.stop()` followed by `meterUiState.resetAll()`. |
| `Sources/GroovyBox/Views/Mixer/MixerWindow.swift` | Use `engine.meterUiState` (renamed from `engine.mixerViewState`). Delete the `.onAppear { ... start() }` / `.onDisappear { ... stop() }` modifiers — engine now manages lifecycle. |
| `Sources/GroovyBox/DSP/BusLimiter.swift` | Add `var gainReductionDb: Float = 0` and per-block peak GR tracking inside `process()`, mirroring `BusCompressor` (lines 74, 90-100). Sign convention: positive dB = magnitude of attenuation. |
| `Sources/GroovyBox/DSP/MasterBusChain.swift` | Add `var limiterGainReductionDb: Float` computed accessor mirroring the existing `gainReductionDb` (which keeps returning the compressor's value, no call-site churn). |
| `Sources/GroovyBox/Views/DynamicsPanel.swift` | Refactor the existing `grMeter` into a parameterised helper `grMeter(value:maxDb:)`. Add a second LED column next to the LIM section after the CEILING knob, polling `chain.limiterGainReductionDb` at the existing 30 Hz `meterTimer` cadence. |
| `Sources/GroovyBox/Views/TransportBar.swift` | New stereo `MeterView` rendered inside the same `liquidGlassBackground()` capsule as the volume slider, separated by an 8 pt spacer. Reads `MeterUiState.masterLeft` / `.masterRight`. Constructor gains a `MeterUiState` parameter. |
| `Tests/GroovyBoxTests/BusLimiterTests.swift` | **New.** Verify `gainReductionDb` reporting (zero when below ceiling, ~6 dB on a 0 dBFS input with -6 dB ceiling, etc.). |
| `Tests/GroovyBoxTests/MeterUiStateTests.swift` | Rename existing `MixerViewStateTests.swift` if present; otherwise new. Existing assertions stay. |
| `docs/UI_GUIDELINES.md` | One-paragraph entry: transport-bar master meter and DynamicsPanel COMP / LIM GR meters are the canonical "always visible" meter spots. Per-channel meters live in the mixer window. |
| `docs/engines/MASTER_BUS_EFFECTS.md` | If the limiter section exists at this level of detail, add: "Exposes peak per-block gain reduction in dB via `gainReductionDb`." Skip if the file doesn't go to per-effect introspection. |
| `TODO.md` | Add an entry to "Done (post-v0.6)" summarising both meters. Nothing to remove (no prior bullet existed for this work). |

### Lifecycle change

Today: `SequencerEngine` owns one `mixerViewState` instance. The mixer
window's `.onAppear` calls `engine.mixerViewState.start()` and
`.onDisappear` calls `engine.mixerViewState.stop()`. So the polling
timer only runs while the mixer window is open -- which is fine when
the meters are mixer-only, but stops working as soon as the transport
bar (always visible) needs to read the same state.

After: lifecycle moves to the audio engine itself. `SequencerEngine.start()`
calls `meterUiState.start()`; `SequencerEngine.stop()` calls
`meterUiState.stop()` followed by `meterUiState.resetAll()`. The mixer
window's `onAppear` / `onDisappear` modifiers are deleted -- the meters
poll whenever audio is playing, regardless of which windows are open.

Side benefit: peak-hold preference (`com.tonefreak.groovybox.preferences.peakHoldSeconds`)
now applies to the transport-bar meter automatically, no extra wiring.

### Naming

`MeterUiState` is symmetric with the existing audio-thread `MeterState`:

- `MeterState` -- audio-thread, raw, lock-free `Float[8]`, written each
  buffer.
- `MeterUiState` -- UI-thread, smoothed, `@Observable`, polled at 30 Hz.

Easy to grep, easy to reason about. The current `MixerViewState` name was
never accurate (the type holds no mixer-specific state).

## Limiter GR

### DSP

In `BusLimiter`:

```swift
var gainReductionDb: Float = 0

func process(left: inout [Float], right: inout [Float],
             frameCount: Int, sampleRate: Int) {
    // ... existing setup ...

    var peakGR: Float = 0
    for i in 0..<frameCount {
        let sidechain = max(abs(left[i]), abs(right[i]))
        let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
        envelope += (sidechain - envelope) * coeff

        let dbInput = 20 * log10(max(envelope, 1e-6))

        let gain: Float
        if dbInput < ceilingDb - kneeHalf {
            gain = 1.0
        } else if dbInput > ceilingDb + kneeHalf {
            gain = pow(10, (ceilingDb - dbInput) / 20)
        } else {
            let x = dbInput - (ceilingDb - kneeHalf)
            let dbReduction = (x * x) / (2 * kneeWidth)
            gain = pow(10, -dbReduction / 20)
        }

        if gain < 1.0 {
            let grDb = -20 * log10(gain)
            if grDb > peakGR { peakGR = grDb }
        }

        left[i] *= gain
        right[i] *= gain
    }
    gainReductionDb = peakGR
}
```

The `gain < 1.0` guard skips the (overwhelmingly common) clean path
where the limiter is asleep, so the `log10` only runs when actually
reducing. Sign convention identical to `BusCompressor.gainReductionDb`
(positive dB = magnitude of attenuation).

### `MasterBusChain` accessor

```swift
var limiterGainReductionDb: Float {
    (effects.first { $0 is BusLimiter } as? BusLimiter)?.gainReductionDb ?? 0
}
```

Existing `gainReductionDb` (compressor) keeps its current behaviour.

### `DynamicsPanel` -- shared LED helper

```swift
private func grMeter(value: Float, maxDb: Float) -> some View {
    VStack(spacing: 6) {
        VStack(spacing: 2) {
            ForEach(0..<ledCount, id: \.self) { i in
                let ledDb = maxDb * Float(i + 1) / Float(ledCount)
                let lit = value >= ledDb
                RoundedRectangle(cornerRadius: 1)
                    .fill(lit ? ledColor(ledDb, maxDb: maxDb) : theme.crust)
                    .frame(width: 14, height: 3)
            }
        }
        Text("GR")
            .font(.mono(11, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
    .frame(width: 20)
}

private func ledColor(_ db: Float, maxDb: Float) -> Color {
    if db > maxDb * 0.75 { return theme.destructive }
    if db > maxDb * 0.42 { return .orange }
    return theme.accent
}
```

Proportional thresholds (75% red, 42% orange) reproduce the existing
COMP behaviour to within rounding (24 dB scale: ~18 dB red, ~10 dB
orange) AND give the new LIM column sensible 12 dB-scale bands (~9 dB
red, ~5 dB orange).

### `DynamicsPanel` body change

LIM section gains a second `grMeter` after the `CEILING` knob:

```swift
KnobView(label: "CEILING", value: $ceiling, ...)

grMeter(value: limiterGrDb, maxDb: 12)
```

`@State private var limiterGrDb: Float = 0`. Existing `meterTimer`
updates both:

```swift
.onReceive(meterTimer) { _ in
    grDb = chain.gainReductionDb
    limiterGrDb = chain.limiterGainReductionDb
}
```

### Scale rationale

- **COMP: 24 dB max** (existing). Bus compressors routinely reduce 6-12 dB; 24 covers the heavy-handed end.
- **LIM: 12 dB max** (new). Limiter use is typically 1-6 dB. At 24 dB scale the working range only lights the bottom 4 LEDs; 12 dB lets ~6 dB reach orange and ~9 dB push red.

## Transport bar master meter

### Layout

The transport bar's volume cluster goes from:

```
[ 🔊 ────●──── ]
   speaker   slider
```

to:

```
[ 🔊 ────●──── ║║ ]
   speaker  slider  master stereo meter
```

The meter sits inside the same `liquidGlassBackground()` capsule as the
speaker + slider, separated by an 8 pt spacer.

### Component

Reuse `MeterView.stereo`:

```swift
MeterView(style: .stereo(
    leftCurrentDb: meters.masterLeft.currentDb,
    leftPeakHoldDb: meters.masterLeft.peakHoldDb,
    rightCurrentDb: meters.masterRight.currentDb,
    rightPeakHoldDb: meters.masterRight.peakHoldDb
))
.frame(width: 8, height: 28)
```

`width: 8` matches the meter's intrinsic stereo geometry (3 + 2 + 3 pt).
`height: 28` is the largest size that fits the existing transport-bar
capsule with its `padding(.vertical, 10)`.

### Wiring

`TransportBar` reads `engine.meterUiState` directly (`engine` is already
passed in or is in the closure capture for the existing transport-bar
construction site -- check `ContentView.swift` for the call site and
match the pattern used for the mixer button). `MeterUiState` is
`@Observable`, so the meter view re-renders on each 30 Hz tick
automatically.

### Behaviour when stopped

`SequencerEngine.stop()` calls `meterUiState.stop()` (cancels timer)
followed by `meterUiState.resetAll()` (zeroes the per-slot state). Both
the mixer window meters and the transport-bar meter drop to silence
within one UI tick. When audio resumes, `start()` restarts the timer and
decay continues from the new (zero) baseline.

## Tests

| Test | Coverage |
|---|---|
| `BusLimiterTests.gainReductionZeroBelowCeiling` | Render 1 second of -12 dBFS sine through a limiter with -3 dB ceiling, expect `gainReductionDb == 0`. |
| `BusLimiterTests.gainReductionMatchesAttenuation` | Render 1 second of 0 dBFS sine through a limiter with -6 dB ceiling. After processing, expect `gainReductionDb` between 5 and 7 dB (the limiter is reducing the input by ~6 dB to hit the ceiling). |
| `BusLimiterTests.gainReductionRecoversAfterTransient` | Render a buffer with a single peak followed by silence; expect `gainReductionDb` to return to 0 after a subsequent silent buffer. |
| `MeterUiStateTests.*` | Existing `MixerViewStateTests` (if any) ported under the new name; behaviour unchanged. |

No transport-bar test -- the meter is pure binding glue, the meter logic
is covered by `MeterUiStateTests` and `MeterView` is decorative.

## Migration / persistence

- **No `.groovy` change.** Meter state is runtime-only.
- **`MixerViewState` -> `MeterUiState` rename** is mechanical; type
  rename + field rename `engine.mixerViewState` -> `engine.meterUiState`.
  Grep + replace covers it; the instance ownership doesn't change
  (`SequencerEngine` already owns it; only the lifecycle hook moves
  from mixer window to engine).
- **`BusLimiter.process()` cost** adds one branch + at most one `log10`
  per sample, only when reducing. The compressor already does this; same
  cost shape. Negligible in cache renders and in the audio callback.

## Out of scope for this work

Recorded so they don't drift into scope:

- Per-track meters in TrackRow / main grid.
- Pre/post-FX meters on the FX panel.
- Spectrum / FFT display.
- Numeric dB readout in the transport bar.
- Clipping LED separate from the meter top.
- Auto-gain-staging hints (e.g. flashing if master is below -20 dB for a
  long time).
