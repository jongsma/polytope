# Preferences Expansion -- Batch 1 Design

**Date:** 2026-05-04
**Target version:** v0.7
**Batch:** 1 of 2 (defaults + seeding)

## Goal

Wire the deferred Preferences expansion bullet's first batch:

- **General** -- startup behaviour (last pattern / blank pattern / default
  preset), accent-colour override.
- **Session defaults** -- BPM, groove style, step count, master volume.
- **Per-track defaults** -- engine override per lane, plus global gain,
  pan spread, and timbre drift.
- **Audio** -- read-only sample rate display, safety-clip ceiling.

Plus the seed-at-launch wiring that maps `Preferences` onto
`SequencerEngine` + `PatternView` when the app constructs a fresh
pattern.

## Non-goals (Batch 2 + already deferred)

- **Export defaults** (format, mode, bypass FX state, folder) -- Batch 2.
- **Accessibility extras** (knob drag sensitivity, double-click reset) --
  Batch 2.
- **In-app font-scale slider** -- already deferred by the Dynamic Type
  design (`docs/plans/2026-05-04-dynamic-type-design.md`).
- **Audio output device picker** -- TODO bullet itself notes "future".
- **Step counts 32 / 64** -- v0.8 work; the data model supports them but
  the editor UI does not. The default-step-count picker only offers
  `[16]` until v0.8 lands.
- **Re-applying prefs at runtime when the user edits Preferences** --
  preferences seed at launch only; the section blurbs say "Used when
  creating a new pattern."

## Factory startup behaviour

Default for a fresh install: **last pattern**.

- Persist current pattern to
  `~/Library/Application Support/GroovyBox/last-session.groovy` on app
  quit (`NSApplicationWillTerminate`).
- Load on launch.
- On first-ever launch (no file) or "New pattern" command, fall through
  to Session / Per-track defaults.
- Load failure (corrupt file, schema drift) -> log + fall through, same
  as no file.

When `startupMode == .defaultPreset`, the Preferences-picked `.groovy`
file replaces the last-session step. When `startupMode == .blankPattern`,
neither last-session nor default-preset apply.

## New Preferences fields

All under the existing `com.tonefreak.groovybox.preferences.*`
UserDefaults namespace, following the established
`var X { didSet { UserDefaults.standard.set(...) } }` write-through
pattern.

### General

| Field | Type | Default | Notes |
|---|---|---|---|
| `startupMode` | `StartupMode` enum | `.lastPattern` | `lastPattern \| blankPattern \| defaultPreset` |
| `defaultPresetURL` | `URL?` | `nil` | Persisted as security-scoped bookmark data. UI: file picker, only enabled when `startupMode == .defaultPreset`. |
| `accentOverride` | `AccentOverride` enum | `.theme` | `theme \| palette(AccentPalette)` |

`AccentPalette` is a curated 8-colour list. Reuse the same hex constants
the per-track palette uses where they make sense; this is a small, fixed
set, not a free colour well. When `.palette(x)` is set, `theme.accent`
is replaced by `x`; chrome (window backgrounds, materials) stays
semantic, mirroring the Catppuccin variant rule.

### Session

| Field | Type | Default | Notes |
|---|---|---|---|
| `defaultBPM` | `Double` | `120` | Clamped to existing valid BPM range. |
| `defaultGrooveStyle` | `GrooveStyle` | match current hard-coded value | Reuse existing groove enum. Lock the precise default in the plan after inspecting current code. |
| `defaultStepCount` | `Int` | `16` | Picker offers `[16]` only until v0.8. |
| `defaultMasterVolume` | `Float` | `0.8` | `0...1`; matches current `SequencerEngine.masterVolume` default. |

### Per-track

| Field | Type | Default | Notes |
|---|---|---|---|
| `defaultEngineByTrack` | `[String: String]` | `[:]` | Keyed by track name (matches `Const.tracks`). Empty entry per track means "use `SynthEngines.defaultEngines`." |
| `defaultTrackGain` | `Float` | match current `TrackState` gain default | Global, applied to every track on a fresh pattern. |
| `defaultPanSpread` | `Float` | `0.0` | Global. Spread tracks symmetrically L<->R from centre on a fresh pattern. |
| `defaultTimbreDrift` | `Float` | `0.0` | Global. Applied to every track on a fresh pattern. |

The per-track engine UI is an 8-row table -- one row per track, each row
has a track-color pill on the left and an engine `Picker` on the right.
The picker's first entry is always `Default`. Selecting `Default`
removes the entry from `defaultEngineByTrack` rather than writing the
static default; this keeps the dict minimal and lets future changes to
`SynthEngines.defaultEngines` flow through.

### Audio

| Field | Type | Default | Notes |
|---|---|---|---|
| `safetyClipCeiling` | `Float` | match current master soft-clip ceiling | dBFS. Range `-3 ... 0`. Lock the exact default after inspecting `MasterBusChain` in the plan. |

Sample rate is **read-only** -- sourced live from
`engine.audioEngine.outputNode.outputFormat(forBus: 0).sampleRate`. Not
persisted.

## UI structure

`PreferencesView` gains two tabs and grows General.

```
TabView
  General         (gearshape)
  Session         (metronome)         <- new
  Tracks          (slider.horizontal) <- renamed from Editor
  Audio           (waveform)          <- new
  Accessibility   (accessibility)     <- untouched in Batch 1
```

The current Editor tab (hide-mini-step-lane toggle) merges into the new
**Tracks** tab; lane visibility is editor-shaped and the standalone tab
is thin enough that consolidation reads cleaner than splitting.

**General** layout:

- Theme picker (existing)
- Theme blurb (existing)
- Startup behaviour picker (`Last pattern` / `Blank pattern` / `Default preset`)
- Default-preset file slot (greyed out unless `startupMode == .defaultPreset`)
- Accent override section: palette grid (8 swatches) + "Use theme default" reset

**Session** layout: four rows (BPM stepper, groove picker, step-count
picker, master-volume slider), one section per row with a one-line
blurb.

**Tracks** layout: hide-mini-step-lane toggle (existing) at the top,
then a `Section { ... }` containing the 8-row per-track engine table,
then global default sliders (gain, pan spread, drift) in a third
section.

**Audio** layout: read-only sample-rate row, safety-clip ceiling
slider.

**Window size** grows to `560 x 420` to fit the per-track engine table
comfortably.

## Seed-at-launch architecture

**Approach: explicit `applyPreferences(_:)` step in
`GroovyBoxApp.init()`** after constructing engine + pattern.

```swift
init() {
    let prefs = Preferences.shared
    engine.applyPreferences(prefs)
    engine.patternView.applyDefaults(prefs)
    SessionPersistence.restoreOrSeed(into: engine, preferences: prefs)
    // ... existing NSApp activation / signal handling ...
}
```

Three reasons over constructor injection:

1. Tests still construct `SequencerEngine()` and `PatternView()` with
   no args -- no test churn.
2. Seeding is a one-shot at launch, not a runtime contract -- keeping
   it out of the inits avoids a permanent `Preferences` dependency.
3. `SessionPersistence` is a tiny new helper that owns the last-session
   file (load on launch, save on terminate). Single responsibility.

**`applyPreferences` / `applyDefaults` semantics.** Idempotent. Mutates
the receiver only. Called exactly once at launch. Not re-applied when
the user edits Preferences mid-session.

**`SessionPersistence`.**

- Path: `~/Library/Application Support/GroovyBox/last-session.groovy`
- Format: existing `GroovyPreset` Codable JSON
- Save trigger: `NSApplicationWillTerminate` observer
- `restoreOrSeed(into:preferences:)`:
  - `startupMode == .lastPattern` -> try to load file; if success, hand
    it to `engine.patternView.load(preset:)`; if file missing or
    decode fails, treat as blank-pattern path.
  - `startupMode == .blankPattern` -> no-op (defaults already applied).
  - `startupMode == .defaultPreset` -> resolve `defaultPresetURL`
    bookmark; if success, load; if missing or fails, treat as
    blank-pattern path.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Models/Preferences.swift` | Add the new fields + UserDefaults keys + init defaults. |
| `Sources/GroovyBox/Models/StartupMode.swift` | New file. `StartupMode`, `AccentOverride`, `AccentPalette` enums + Codable conformance. |
| `Sources/GroovyBox/Models/PreferenceSeeding.swift` | New file. `extension SequencerEngine { func applyPreferences(...) }` + `extension PatternView { func applyDefaults(...) }`. |
| `Sources/GroovyBox/Models/SessionPersistence.swift` | New file. `restoreOrSeed(into:preferences:)`, `saveOnTerminate(...)` + the terminate observer. |
| `Sources/GroovyBox/Views/PreferencesView.swift` | New Session / Tracks / Audio tabs. Expanded General tab. Window grows to 560x420. |
| `Sources/GroovyBox/GroovyBoxApp.swift` | Call `applyPreferences`, `applyDefaults`, `SessionPersistence.restoreOrSeed` from `init()`. Install terminate observer. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Expose `safetyClipCeiling` setter routed to the master bus. |
| `Sources/GroovyBox/MasterBus/MasterBusChain.swift` (or wherever the master soft-clip lives) | Make ceiling settable. Lock down the exact location during the plan. |
| `TODO.md` | Mark Batch 1 sections done. Leave Batch 2 (Export, Accessibility extras) bullet open. |

## Tests

Under `Tests/GroovyBoxTests/`:

- **`PreferencesTests`** (existing) -- extend with round-trip tests for
  every new field, including the security-scoped bookmark path for
  `defaultPresetURL`.
- **`PreferenceSeedingTests`** (new) -- synthesize a `Preferences`
  instance, call `applyPreferences` + `applyDefaults`, assert that the
  engine and pattern carry the seeded values. Cover "no per-track
  override -> falls through to `SynthEngines.defaultEngines`" and "with
  override -> picks up the right engine."
- **`SessionPersistenceTests`** (new) -- save a known pattern, load it
  back, assert structural equality. Test the corrupt-file fallback by
  writing deliberately broken JSON and asserting `restoreOrSeed`
  returns cleanly.

No DSP work, no new effects, no Sequencer-callback changes. Pure
data-flow + UI work.

## Open questions to lock in the plan

These are answerable from current code; the plan resolves them rather
than punting back to design:

- Exact current default for `GrooveStyle` (whatever the app constructs
  today) -- becomes `defaultGrooveStyle`'s default.
- Exact current `TrackState` gain default -- becomes `defaultTrackGain`.
- Exact current master soft-clip ceiling and its file location --
  becomes `safetyClipCeiling`'s default and tells us which file owns
  the setter.
- Final `AccentPalette` colour list -- 8 swatches; reuse the per-track
  palette hex constants where they make sense, pick complementary ones
  for the rest.

## Out of scope (recap)

- Export defaults (Batch 2).
- Accessibility extras (Batch 2).
- In-app font-scale multiplier (deferred to v0.8 by the Dynamic Type
  design).
- Output device picker (deferred).
- Step counts 32 / 64 (v0.8).
- Re-applying preferences mid-session.
- Migrating any existing per-track / per-engine state into the new
  defaults dict on first launch -- the dict starts empty.
