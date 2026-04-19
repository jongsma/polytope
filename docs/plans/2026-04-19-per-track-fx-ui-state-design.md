# Per-Track FX UI State -- Design Spec

Fix a state-scoping bug where per-track UI selections (delay type,
reverb type, filter/crusher/stutter settings, and all their knob values)
bleed from one track to another when the user switches track selection in
the FX panel.

## Root cause

`Sources/GroovyBox/Views/FXPanel.swift` holds per-track UI state in
`@State private var` declarations (lines 19-140 and 106-140). SwiftUI
preserves `@State` across property updates of the same view -- when
`selectedTrack` changes in `EditorPanel`, the `FXPanel` struct's
`track` and `trackIndex` properties update, but the `@State` fields
persist. Result:

1. User enables FDN reverb on Snare. `reverbType = 1`. UI pushes
   `onReverbChanged(snareIndex, 1, params)` → engine stores FDN for
   Snare.
2. User switches to Kick. `track` becomes "kick", `trackIndex` becomes
   0. But `reverbType` still holds `1` from the previous track.
3. UI shows FDN active on Kick (visually), but engine's Kick reverb is
   still 0 (Off) because the user never actually pushed anything to
   Kick.
4. If the user then touches any reverb knob on Kick while FDN is
   visible, the stale `reverbType = 1` gets pushed via
   `onReverbChanged(kickIndex, 1, params)` → Kick audibly gets FDN
   reverb it did not ask for.

Engine-side state *is* correctly per-track (`SequencerEngine.trackDelays[i]`
and `.trackReverbs[i]` are distinct processors). The bug is entirely in
the UI layer not scoping its state per track.

Same bug affects all per-track FX: filter / crusher / stutter,
delay (type + ~15 knob values), reverb (type + ~15 knob values).

Master-bus state (dynamics, tape, transformer, valve, console bus,
master reverb) is genuinely global and should stay as @State. This fix
does not touch master-bus state.

## Goal

- Per-track UI state persists correctly per track across track switches.
- Switching tracks shows each track's actual current selection.
- No engine behaviour change. Audio path is unaffected.

## Architecture

### New type: `TrackFXUIState`

A value-type struct holding everything currently in FXPanel's
per-track `@State` declarations. Lives in a new file
`Sources/GroovyBox/Sequencer/TrackFXUIState.swift`:

```swift
struct TrackFXUIState: Equatable {
    // Per-track FX (filter / crusher / stutter)
    var filterOn: Bool = false
    var filterType: Double = 0
    var filterFreq: Double = 1000
    var filterRes: Double = 2.0
    var crushOn: Bool = false
    var crushRate: Double = 1
    var crushBits: Double = 16
    var stutterOn: Bool = false
    var stutterLen: Double = 4

    // Delay (type + knobs for all 5 delay kinds)
    var delayType: Double = 0
    var dlTime: Double = 60
    var dlFeedback: Double = 0.4
    var dlMix: Double = 0.5
    var dlSteps: Double = 16
    var dlTaps: Double = 5
    var dlDecay: Double = 0.75
    var dlFilter: Double = 6000
    var dlDrive: Double = 1.2
    var dlTone: Double = 0.5
    var dlLfoRate: Double = 0
    var dlLfoDepth: Double = 0
    var dlChip: Double = 0
    var dlBands: Double = 3
    var dlBase: Double = 80
    var dlSpread: Double = 120
    var dlTilt: Double = 0.85
    var dlShift: Double = 7
    var dlGrain: Double = 60
    var dlFreq: Double = 440
    var dlPreset: Double = 1
    var dlLoss: Double = 0.93
    var dlImpedance: Double = 2.0

    // Reverb (type + knobs for all 6 reverb kinds)
    var reverbType: Double = 0
    var rvSize: Double = 1.0
    var rvPredelay: Double = 12
    var rvDecay: Double = 2.5
    var rvDamping: Double = 0.4
    var rvDiffusion: Double = 0.65
    var rvLowCut: Double = 80
    var rvHighCut: Double = 8000
    var rvMix: Double = 0.3
    var rvTension: Double = 0.5
    var rvBounce: Double = 0.3
    var rvTone: Double = 0.55
    var rvDrive: Double = 1.2
    var rvMod: Double = 0.2
    var rvDensity: Double = 0.6
    var rvGrain: Double = 120
    var rvPitch: Double = 0
    var rvSpread: Double = 0.7
    var rvModes: Double = 0
    var rvInharm: Double = 0.3
}
```

The default values match the existing `@State` initialisers in
`FXPanel.swift`, so the visible behaviour at app startup is identical
to before the change.

### PatternView gets a per-track dict

Add to `Sources/GroovyBox/Sequencer/PatternView.swift`:

```swift
// Per-track UI state for the FX panel. Keyed by track name to match
// the existing `params` / `paramRanges` conventions.
var trackFXUIState: [String: TrackFXUIState] = [:]
```

Populated lazily. If a track has no entry yet, the accessor returns a
default-initialised `TrackFXUIState`. Writes always persist the full
struct back to the dict.

Two accessors:

```swift
func trackFX(_ track: String) -> TrackFXUIState {
    trackFXUIState[track] ?? TrackFXUIState()
}

func setTrackFX(_ track: String, _ state: TrackFXUIState) {
    trackFXUIState[track] = state
}
```

### FXPanel: per-track `@State` becomes per-track bindings

All ~60 `@State` declarations for track FX / delay / reverb fields go
away. In their place, a single helper produces a per-track binding
keyed by property:

```swift
private func trackBinding<T>(_ keyPath: WritableKeyPath<TrackFXUIState, T>) -> Binding<T> {
    Binding(
        get: { patternView.trackFX(track)[keyPath: keyPath] },
        set: { newValue in
            var state = patternView.trackFX(track)
            state[keyPath: keyPath] = newValue
            patternView.setTrackFX(track, state)
        }
    )
}
```

Every `$reverbType` usage becomes `trackBinding(\.reverbType)`. Every
read of `reverbType` becomes `patternView.trackFX(track).reverbType`.

The helper reads from `patternView` which is `@Bindable`, so SwiftUI's
observation system picks up mutations and refreshes the UI correctly
without needing any extra plumbing.

Master-bus `@State` (tape, transformer, valve, console bus, master
reverb, dynamics) stays exactly as it is. Only per-track state moves
to PatternView.

### `pushDelayState` / `pushReverbState` / `pushFXState` get updated

These currently read each `@State` field directly. They now read from
`patternView.trackFX(track)` and build the params dict to push through
the existing `onDelayChanged` / `onReverbChanged` / `onFXChanged`
callbacks. Callback signatures are unchanged; the push pipeline into
the engine stays the same.

### TapeObserver / DelayObserver / ReverbObserver modifiers

Those ViewModifiers currently take `@Binding` for each of the
per-section fields and attach `.onChange(of: ...) { push...() }`. For
the per-track sections (Delay and Reverb observers), the bindings now
come from `trackBinding(\.xxx)` instead of `$xxx`. Signatures change
from `@Binding var delayType: Double` style to the same shape but with
a different creator.

Alternative: collapse the observers into direct `.onChange` attachments
on the body's HStack since the bindings now route through patternView
which is already observable. Simpler.

## Non-goals

- No change to preset file format. Currently `.groovy` presets do not
  save per-track delay/reverb UI state. That remains a separate gap
  to address later (users reload a preset → per-track delays/reverbs
  still return to defaults because engine state isn't restored from the
  preset). Scope creep to fix here.
- No change to engine-side processor state (`trackDelays[i]`,
  `trackReverbs[i]`, `trackFX[i]` inside `SequencerEngine`). Already
  correctly per-track.
- No change to master-bus state. Still @State.
- No change to audio thread.

## Testing

1. **Unit test on PatternView.** Add
   `Tests/GroovyBoxTests/PatternViewTests.swift` (new file or extend
   existing) with a test:
   - `patternView.setTrackFX("snare", state_with_reverbType_1)`
   - `patternView.trackFX("kick").reverbType == 0` (default, not leaked)
   - `patternView.trackFX("snare").reverbType == 1`

   This proves per-track scoping at the data layer. UI-level state
   bleed can't be unit-tested easily in SwiftUI, but if the data layer
   is correct, the UI binding pattern follows directly.

2. **No other automated tests needed.** The existing engine-side
   tests continue to pass because engine state doesn't change.

3. **Manual audio check** (the bug surfaced there to begin with):
   - Enable FDN reverb on Snare with specific decay / mix settings.
   - Switch to Kick. Reverb selector should show "Off" (Kick's actual
     state), not "FDN".
   - Touch a reverb knob on Kick: should not affect Snare, should not
     accidentally activate FDN on Kick.
   - Switch back to Snare: FDN + the exact decay / mix settings
     preserved from step 1.

## Risks

- **Knob UI responsiveness:** reads go through `patternView.trackFX(track)`
  which returns a copy of the struct each time. SwiftUI views call the
  binding's `get` when rendering; for ~60 knobs per track section this
  is ~60 dictionary lookups + struct copies per view update. Struct is
  small (60 doubles ≈ 480 bytes), dict lookup is O(1). No meaningful
  perf risk.
- **Observation propagation:** writing via `setTrackFX(track, state)`
  mutates the dict, which is a property of an `@Observable` class.
  All views that read from the dict should invalidate and redraw.
  Verified behaviour of Swift `@Observable`.
- **Preset load path:** `PatternView.loadPreset(_:)` currently does NOT
  populate `trackFXUIState` because the preset format doesn't carry it.
  After this refactor, loading a preset leaves track FX UI state at
  defaults (same observable behaviour as before the refactor: engine
  doesn't restore per-track FX either). Calling out explicitly -- not
  a new regression.

## Out-of-scope follow-ups

- Extend `GroovyPreset` / `TrackPreset` to persist per-track FX UI
  state (delay type + knobs, reverb type + knobs, filter / crusher /
  stutter UI state). Requires matching preset format version bump and
  restoring through the engine. Moderate effort.
- Consider scoping observer modifiers more elegantly -- e.g., replace
  `TapeObserver` / `DelayObserver` / `ReverbObserver` with a single
  `.onChange(of: patternView.trackFX(track))` that diffs old/new and
  pushes only the relevant params. Nice-to-have cleanup; not needed
  for correctness.
