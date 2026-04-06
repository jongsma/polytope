# Pattern Rotation Offset + Preset Save/Load -- Design Spec

**Goal:** Add a rotation offset to all rhythm generators and implement preset save/load via macOS file dialogs.

**Scope:** Pattern rotation, preset file format, save/open UI. Not in scope: MIDI export (v0.4), stem export (v0.4).

---

## Pattern Rotation Offset

### TrackState Change

Add `patternOffset: Int = 0` to `TrackState`. Range: 0 to stepCount-1.

### Generate Flow

After any generator produces its pattern in `PatternView.regenerateSteps`, rotate the result right by `patternOffset` steps before writing to `steps`. For multi-stem generators, rotate both `stemA` and `stemB` (and the combined result) by the same offset.

Manual mode is unaffected -- offset only applies to generated patterns.

### UI

One OFFSET knob appears in the editor panel for all non-manual modes. For Phase mode, the existing offset knob controls the phase shift between stems, so the rotation offset is a second knob labeled "ROTATE" to distinguish it.

Range: 0 to stepCount-1. Displayed in the algorithm controls area of the editor panel, added to each algorithm's control view.

---

## Preset Save/Load

### File Format

Extension: `.groovy` (JSON content, pretty-printed, human-readable).

```json
{
  "version": 1,
  "bpm": 120.0,
  "groove": "Swing 65%",
  "stepCount": 16,
  "bassNotes": ["C2", "C2", ...],
  "tracks": [
    {
      "name": "kick",
      "steps": [true, false, false, true, ...],
      "velocities": [1.0, 1.0, 0.8, ...],
      "gain": 1.0,
      "muted": false,
      "patternOffset": 0,
      "panSpread": 0.6,
      "timbreDrift": 0.15,
      "rhythmMode": {
        "type": "euclidean",
        "k": 3,
        "n": 8
      },
      "synthParams": {
        "decay": 0.5,
        "pitch": 60.0
      }
    }
  ]
}
```

### RhythmMode Encoding

Tagged union with a `type` discriminator:

| RhythmMode | type | Additional fields |
|---|---|---|
| manual | `"manual"` | none |
| euclidean | `"euclidean"` | k, n |
| aksak | `"aksak"` | groups: [Int] |
| polyrhythm | `"polyrhythm"` | k1, n1, k2, n2 |
| phase | `"phase"` | source: [Bool], offset: Int |
| golomb | `"golomb"` | order |
| drunk | `"drunk"` | density |
| fibonacci | `"fibonacci"` | none |
| cellular | `"cellular"` | rule |

### GroovyPreset Struct

```swift
struct GroovyPreset: Codable {
    var version: Int = 1
    var bpm: Double
    var groove: String
    var stepCount: Int
    var bassNotes: [String]
    var tracks: [TrackPreset]
}

struct TrackPreset: Codable {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var patternOffset: Int
    var panSpread: Float
    var timbreDrift: Float
    var rhythmMode: RhythmModeCodable
    var synthParams: [String: Double]
}
```

`RhythmModeCodable` is a separate Codable wrapper that encodes/decodes the tagged union. Conversion methods `toRhythmMode()` and `init(from: RhythmMode)` bridge between the two.

### Save/Open UI

Two buttons in the TransportBar, next to the existing controls:

- **SAVE** -- opens `NSSavePanel` with `.groovy` extension. Serializes current `PatternView.pending` + synth params to JSON.
- **OPEN** -- opens `NSOpenPanel` filtering for `.groovy` files. Decodes and applies to `PatternView.pending`. Triggers `needsSwap` and `SampleCache` re-render.

### UTType Declaration

Register `com.groovybox.preset` as a UTType conforming to `public.json` with `.groovy` file extension. Declared in the app's Info.plist or via `UTType` extension.

### Error Handling

- Invalid JSON: show alert with error message.
- Version mismatch: currently only version 1. Future versions can add migration logic.
- Missing tracks: fill missing tracks with defaults. Extra tracks in file are ignored.
- Missing fields in a track: use defaults (gain=1, muted=false, manual mode, etc.).

---

## Testing Strategy

**Pattern rotation:**
- Euclidean E(3,8) with offset 2 rotates pattern right by 2
- Offset 0 produces unrotated pattern
- Multi-stem rotation: both stems rotate by same amount

**Preset encoding:**
- Round-trip: encode GroovyPreset to JSON, decode back, compare
- Each RhythmMode case encodes and decodes correctly
- Missing fields decode to defaults

**File I/O:**
- Save and load a preset file, verify pattern matches
