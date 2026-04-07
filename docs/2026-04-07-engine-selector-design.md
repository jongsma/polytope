# Synth Engine Selector + Track Rename -- Design Spec

**Goal:** Allow switching synth engines per track from the editor UI, and renaming tracks.

**Scope:** Engine picker in SOUND tab, inline track rename, dynamic knob updates, preset engine persistence. Not in scope: custom track colors (backlog).

---

## Engine Selector

### UI

A picker at the top of the SOUND tab, above the parameter knobs. Shows all available engines from `SynthEngines.all`. Displays engine name and subtitle.

### Switching Flow

1. User picks a new engine in the SOUND tab picker
2. `PatternView.setEngine(track:engine:)` is called
3. `TrackState.engine` is updated to the new engine instance
4. `patternView.params[track]` replaced with new engine's `defaultParams`
5. `patternView.paramRanges[track]` replaced with new engine's `paramRanges`
6. `SampleCache.invalidate()` re-renders the track's sample
7. SoundEditor knobs update immediately via `@Observable`

### PatternView Changes

Add method:

```swift
func setEngine(track: String, engine: any SynthEngine) {
    guard let idx = pending.trackIndex(for: track) else { return }
    pending.tracks[idx].engine = engine
    params[track] = engine.defaultParams
    paramRanges[track] = engine.paramRanges
    needsSwap = true
}
```

The caller (ContentView/EditorPanel) is responsible for triggering `SampleCache` re-render after this call.

---

## Track Rename

### UI -- Two Edit Points

1. **EditorPanel track selector buttons:** Click on the currently selected track label to enter inline edit mode. A TextField replaces the Text. Press Return to confirm, Escape to cancel.

2. **SOUND tab:** An editable text field at the top of the SOUND tab, next to the engine picker. Always visible when SOUND tab is active.

### Data Model

Add `var displayName: String?` to `TrackState`. When set, it overrides the track label in all UI locations. The underlying `name` field (used for track lookups, choke groups, sample cache keys) stays unchanged.

```swift
struct TrackState {
    // ... existing fields
    var displayName: String?

    var label: String {
        displayName ?? Const.trackLabels[name] ?? name.uppercased()
    }
}
```

### PatternView Changes

```swift
func setDisplayName(track: String, name: String) {
    guard let idx = pending.trackIndex(for: track) else { return }
    let trimmed = name.trimmingCharacters(in: .whitespaces)
    pending.tracks[idx].displayName = trimmed.isEmpty ? nil : trimmed
}

func displayName(for track: String) -> String {
    guard let idx = pending.trackIndex(for: track) else { return track.uppercased() }
    return pending.tracks[idx].label
}
```

### Color

Color stays tied to lane position (track index), not the name. `GroovyTheme.trackColor` continues to use `Const.tracks[idx]` internally. Custom track colors are a future feature.

---

## Preset Compatibility

### TrackPreset Changes

Add `engineName: String` to `TrackPreset`:

```swift
struct TrackPreset: Codable {
    // ... existing fields
    var engineName: String
    var displayName: String?
}
```

### Saving

`GroovyPreset.from(patternView:)` stores `track.engine.name` as `engineName` and `track.displayName` as `displayName`.

### Loading

`PatternView.loadPreset()` looks up the engine by name from `SynthEngines.all` and assigns it. If not found, falls back to the default engine for that track.

```swift
if let engine = SynthEngines.all.first(where: { $0.name == trackPreset.engineName }) {
    pending.tracks[idx].engine = engine
}
pending.tracks[idx].displayName = trackPreset.displayName
```

### Backward Compatibility

Old presets without `engineName` or `displayName` fields: use Codable defaults. `engineName` defaults to the track's current engine name. `displayName` defaults to nil.

---

## UI Updates Required

### SoundEditor

Add engine picker and name field at the top, before the knob groups:

```
[TRACK NAME: ___________]  [ENGINE: PitchSweepDrum v]
[SMACK] [knob] [knob]  [BODY] [knob] [knob] ...
```

### EditorPanel Track Selector

Replace static Text labels with tappable labels that enter edit mode when the track is already selected and tapped again.

### TrackRow

Use `TrackState.label` instead of `Const.trackLabels[track]` for the track name display.

### SequencerEngine

Add a method to handle engine changes that triggers sample re-rendering:

```swift
func setEngine(track: String, engine: any SynthEngine) {
    patternView.setEngine(track: track, engine: engine)
    sampleCache?.invalidate(track: patternView.pending.tracks[idx], userParams: patternView.params[track] ?? [:])
}
```

---

## Files Changed

```
Sources/GroovyBox/
  Sequencer/
    SequencerPattern.swift     # Add displayName to TrackState
    PatternView.swift          # Add setEngine, setDisplayName, displayName
    SequencerEngine.swift      # Add setEngine method
  Models/
    GroovyPreset.swift         # Add engineName, displayName to TrackPreset
  Views/
    SoundEditor.swift          # Add engine picker + name field
    EditorPanel.swift          # Inline track rename on selected label
    TrackRow.swift             # Use TrackState.label
Tests/GroovyBoxTests/
    PresetTests.swift          # Update for new fields
```

---

## Testing

- Switch engine: verify params and paramRanges update
- Switch engine: verify sample cache re-renders
- Rename track: verify label updates in grid and editor
- Rename track to empty string: falls back to default label
- Preset round-trip with engine name and display name
- Old preset without engineName loads with default engine
