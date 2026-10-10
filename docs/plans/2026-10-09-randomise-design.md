# Randomise and mutate -- design

Date: 2026-10-09
Status: implemented 2026-10-09 (plan: docs/plans/2026-10-09-randomise-plan.md)
Source: beta feedback 2026-10-09 (tester A): "Random functie sound/pattern".

## Goal

Give the selected track one-click exploration of its sound and its pattern: a gentle **Mutate** that keeps the character and explores around it, a full **Randomise** for a fresh start, and a **Back** that steps through recent rolls so nothing liked is lost.

Success looks like: on a snare, click Mutate a few times and hear related variations; click the dice and get a usable new snare; click Back twice and be exactly where you were two rolls ago. Other tracks never move.

## Decisions (made in brainstorming)

| Question | Decision |
|---|---|
| Strength | Two actions: Mutate (small nudge) and Randomise (full roll). No amount knob. |
| Meaning of "pattern" | Keep the track's rhythm mode; randomise that generator's settings. Manual tracks get random steps. |
| Scope and placement | Per section (SOUND, RHYTHM), selected track only, buttons in the editor's pulldown row. No whole-kit roll. |
| Getting back | Per-track, per-section step-back history (16 entries). |
| Sound coverage | Synth engine params only. Engine choice, track FX, level and pan are never touched. |
| Pattern length | Never changed by a roll: `n` / `totalSteps` stay equal to the pattern's step count. |
| History lifetime | In memory only. Sound history clears when the track's engine changes; both clear on pattern-preset or sound-preset load. |

## UI

In `EditorPanel`'s pulldown row (`HStack { rhythmMenu; engineMenu; SoundPresetMenu; Spacer() }` once sound presets land):

```
RHYTHM v  [mutate][dice][back]   ENGINE v  [mutate][dice][back]   SOUND v
```

- Buttons: icon-only, `.bordered`, `.controlSize(.small)`, SF Symbols `wand.and.stars` (Mutate), `dice` (Randomise), `arrow.uturn.backward` (Back). Each has a `.tooltip(...)` and an `accessibilityLabel`:
  - "Mutate pattern" / "Randomise pattern" / "Back to previous pattern (undoes later edits too)"
  - "Mutate sound" / "Randomise sound" / "Back to previous sound (undoes later edits too)"
- Back is `.disabled` when that history is empty.
- Grouping: each cluster sits directly after the pulldown it acts on, spacing 4 inside the cluster; the row's existing spacing 8 separates clusters.
- `docs/UI_GUIDELINES.md` gets one paragraph for the "action cluster after a pulldown" pattern.

## Sound randomiser

New pure type `SoundRandomiser` (`Sources/GroovyBox/Models/SoundRandomiser.swift`):

```swift
enum SoundRandomiser {
    static func randomise<R: RandomNumberGenerator>(
        params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double]
    static func mutate<R: RandomNumberGenerator>(
        params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double]
}
```

Rules:

- **Knob space.** All maths happens in normalised knob position 0...1 using the same mapping as `KnobView` (`normalized = pow(linear, 1/curve)`, `value = lower + pow(norm, curve) * span`). The per-key curve is today's `SoundEditor.curveForParam` (2.0 for keys containing `decay`, `time`, `pitch`, `freq`; else 1.0). Move that function to a shared home (`static func knobCurve(for key: String) -> Double` on `SoundRandomiser` or a small `ParamCurve` enum) and have `SoundEditor` call it, so the knobs and the randomiser cannot drift apart.
- **Skipped keys:** `note_hz` (owned by the pitch lane). Any key with no entry in `ranges` is copied through unchanged.
- **Randomise:** continuous key -> uniform knob position in 0...1. Discrete key (present in `discrete`) -> uniform integer index in `0..<labels.count`, value `lower + index` (matching `SoundEditor.discreteParamMenu`).
- **Mutate:** continuous key -> knob position + uniform offset in -0.10...+0.10, clamped to 0...1. Discrete key -> with probability 0.15 move to a uniformly chosen *different* index; otherwise unchanged.
- Output keeps exactly the input's key set.

Applying: `SequencerEngine.randomiseSound(track:mode:)` (mode: `.mutate` / `.randomise`) reads `patternView.params[track]`, `paramRanges[track]`, `discreteParams(for:)`, pushes the old params onto the track's sound history, then calls the existing `updateSynthParams(track:params:)` (which re-renders the sample). Uses `SystemRandomNumberGenerator` in production.

## Pattern randomiser

New pure type `PatternRandomiser` (`Sources/GroovyBox/Models/PatternRandomiser.swift`):

```swift
enum PatternRandomiser {
    struct Result: Equatable { var mode: RhythmMode; var offset: Int; var manualSteps: [Bool]? }
    static func randomise<R: RandomNumberGenerator>(
        mode: RhythmMode, offset: Int, steps: [Bool], stepCount: Int, using rng: inout R) -> Result
    static func mutate<R: RandomNumberGenerator>(
        mode: RhythmMode, offset: Int, steps: [Bool], stepCount: Int, using rng: inout R) -> Result
}
```

`stepCount` is the pattern's step count (S). Randomise sets the generator's length to S; Mutate keeps the generator's current length (Euclidean N and Polyrhythm N1/N2 are user-chosen and may differ from S). `offset` (the ROTATE knob, `patternOffset`) is in `0..<S`.

| Mode | Randomise | Mutate |
|---|---|---|
| Euclidean (k, n) | n = S; k uniform in `1...S-1` (never empty, never full); offset uniform | k +/-1 clamped to `1...S-1`; offset +/-1 wrapped mod S (one of the two, 50/50) |
| Aksak (groups, totalSteps) | totalSteps = S; groups = random sequence of 2s and 3s summing to S (S >= 2 always has one; S = 1 -> `[1]`); offset uniform | swap two adjacent groups that differ (no-op if all equal -> offset +/-1 instead) |
| Polyrhythm (k1, n1, k2, n2) | n1 = S; n2 uniform in `3...S` excluding S when S > 3; k1 uniform in `1...n1-1`, k2 uniform in `1...n2-1`; offset uniform | one of k1 / k2 (50/50) +/-1 clamped to `1...n-1` |
| Phase (source, offset) | source = S steps, each on with probability uniform in 0.25...0.50 (drawn once per roll), at least one hit; generator offset uniform in `0..<S`; ROTATE uniform | flip one random source step (keep at least one hit); generator offset +/-1 wrapped |
| Golomb (order, totalSteps) | totalSteps = S; order uniform in `4...8`; offset uniform | order +/-1 clamped to `4...8` |
| Drunk (density, totalSteps) | totalSteps = S; density uniform in `0.2...0.7`; offset uniform | density +/-0.1 clamped to `0.05...0.95` |
| Fibonacci (begin, end, wrap, totalSteps) | totalSteps = S; pick two distinct indices into the Fibonacci sequence F0...F12 (0...144), begin = smaller value, end = larger; wrap = random Bool; offset uniform | shift both begin and end one Fibonacci index up or down (50/50), staying within F0...F12 and keeping begin < end |
| Cellular (rule, totalSteps) | totalSteps = S; rule uniform from the curated list `[18, 22, 30, 45, 54, 60, 73, 90, 105, 110, 126, 150, 182]`; offset uniform | rule -> the next or previous entry in the curated list (wrapping); a rule not in the list jumps to the nearest list entry |
| Manual | steps = S steps, each on with probability uniform in 0.20...0.45 (drawn once per roll), at least one hit; `manualSteps` set to the result | flip 1...3 distinct random steps (keep at least one hit) |

Notes:
- Cellular and Fibonacci Mutate first snap an off-list rule / value to the nearest curated entry, so the first mutate from a hand-set value can be a larger step.
- Field names above are the generators' stored properties (`EuclideanGenerator.k/n`, `AksakGenerator.groups/totalSteps`, ...). If a generator's initialiser normalises or validates its inputs, go through the initialiser.
- Every generator mode has a ROTATE knob (`patternOffset`, range `0...S-1`, verified in each `AlgorithmControls/*Controls.swift`). Randomise sets `offset` uniform in `0..<S` for every generator mode, including the rows above that do not repeat it. Mutate leaves `offset` alone except where the table says otherwise. Manual has no ROTATE (its SHIFT moves steps directly), so Manual keeps `offset = 0`.
- Phase has two offsets: its generator `offset` (the OFFSET knob, phase shift between stems) and the track ROTATE. The table's Phase row refers to the generator offset; ROTATE follows the rule above.

Applying: `SequencerEngine.randomisePattern(track:mode:)` pushes a snapshot onto the track's pattern history, then writes the result through existing PatternView paths: `setRhythmMode(track:mode:)` for generator modes followed by `setPatternOffset(track:offset:)`; for Manual, write `pending.tracks[idx].steps` and `manualSteps` the same way the Manual panel's FILL presets do (reuse that PatternView entry point, not a new one) and set `needsSwap`.

## History

New `RollHistory` (`Sources/GroovyBox/Models/RollHistory.swift`), owned by `SequencerEngine` (UI-thread only, `@Observable` so Back's disabled state updates):

```swift
struct PatternSnapshot: Equatable { var mode: RhythmMode; var offset: Int; var steps: [Bool]; var manualSteps: [Bool] }

@Observable final class RollHistory {
    static let capacity = 16
    func pushSound(_ params: [String: Double], track: String)
    func popSound(track: String) -> [String: Double]?
    func canPopSound(track: String) -> Bool
    func pushPattern(_ snapshot: PatternSnapshot, track: String)
    func popPattern(track: String) -> PatternSnapshot?
    func canPopPattern(track: String) -> Bool
    func clearSound(track: String)
    func clearAll()
}
```

- Each push beyond 16 drops the oldest entry.
- Back (`SequencerEngine.stepBackSound(track:)` / `stepBackPattern(track:)`) pops and restores through the same paths as a roll (`updateSynthParams`; `setRhythmMode` + `setPatternOffset`, or the Manual steps path). Restoring does not push.
- Clearing: `SequencerEngine.setEngine(track:engine:)` calls `clearSound(track:)`. Pattern-preset load (`ContentView.openPreset`, `SessionPersistence.restoreOrSeed`) and sound-preset load (`SequencerEngine.applySound`) call `clearAll()` / `clearSound(track:)` respectively. `applySound` replaces the engine, so it clears that track's sound history.
- Not persisted. Not part of `GroovyPreset`.

## Edge cases

- A track whose params are empty (engine with no params): sound buttons disabled.
- Step count 1: Euclidean k range `1...0` is empty -> leave k = 1, n = 1; Aksak `[1]`; Polyrhythm n2 = 1, k2 = 1. The randomiser must never trap on an empty range -- every `Int.random(in:)` call is guarded.
- Rolling while playing: writes go through the existing pending-pattern / sample-cache paths, which already handle live edits.

## Testing

Swift Testing, seeded with `SplitMix64(seed:)`.

- `SoundRandomiser`
  - randomise: every output in its range; key set unchanged; `note_hz` unchanged; discrete values are integers within `lower...lower+count-1`; two different seeds give different results.
  - mutate: each continuous key moves at most 0.10 in knob space (compare via the shared curve function); clamped at range ends; over 1000 seeded rolls a discrete key changes in roughly 15% (assert 10...20%).
  - the shared curve function returns 2.0 for `body_decay`, `pitch_start`, `wire_freq`, `dl_time`-style keys and 1.0 for `coupling`.
- `PatternRandomiser`, for every mode, 200 seeded rolls each of randomise and mutate:
  - the generated pattern length equals S;
  - Euclidean: `1 <= k <= S-1`; Aksak: groups sum to S and contain only 2 and 3 (S >= 2); Cellular rule in the curated list after randomise; Golomb order in 4...8; Drunk density within bounds; Fibonacci begin < end within F0...F12;
  - Manual and Phase: at least one hit; Manual mutate changes 1...3 steps.
  - S = 1 and S = 2 never trap.
- `RollHistory`: push/pop order; cap at 16 drops oldest; `canPop` flags; `clearSound` leaves pattern history; `clearAll`.
- `SequencerEngine`: randomiseSound then stepBackSound restores the exact params; randomisePattern then stepBackPattern restores mode, offset and steps; setEngine clears sound history; other tracks' params and steps unchanged after a roll.
- Manual (`swift run`): ~20 Randomise and ~20 Mutate rolls per engine family; note any engine that frequently produces near-silent results (see Risk).

## Risk

Full Randomise can land on near-silent or clicky sounds (e.g. a decay knob near 0). Decide during the manual check: if it happens often for an engine, restrict Randomise to knob positions 0.1...0.9 for keys containing `decay` or `level` (Mutate unchanged). Record the outcome in this doc.

## Out of scope

- Whole-kit randomise.
- Randomising FX, engine choice, mix.
- Global Cmd+Z undo (TODO.md v0.10 "Undo (Cmd+Z) for pattern edits").
- Persisting roll history.

## Dependency

Builds on the sound-presets branch (`SoundPresetMenu` placement in the row, `SequencerEngine.applySound` for history clearing). Implement after `feat/sound-presets` is merged.
