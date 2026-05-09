# Modulation System -- LFO Slice C -- Design

**Date:** 2026-05-09
**Target version:** v0.8

## Goal

Add **BPM-sync rate mode** and **phase offset** to the modulation LFOs.

Each LFO gains a free-vs-sync mode toggle. In sync mode, the LFO's
effective rate is derived from the current BPM and a musical division
(1/4, 1/8, 1/16, etc.). Phase resets to 0 on transport start so synced
LFOs align with the bar grid.

A new `phaseOffset` field (0..1 cycle fraction) shifts where in the
cycle the downbeat lands without mutating the running phase, so phase
offset edits don't cause audible discontinuities.

Third slice of the v0.8 modulation roadmap. See the v0.8
modulation-system bullet in `TODO.md` for the slice plan.

## Non-goals (deferred)

- **Triplet / dotted divisions.** Slice C ships straight divisions
  only. Triplet and dotted timing is a v0.9+ app-wide musical-time
  pass that touches groove, swing, and step-edit semantics, not just
  LFO sync.
- **Per-LFO swing / phase jitter.** Out of scope.
- **Mid-pattern bar-boundary resync.** BPM is constant during a run,
  so a single phase reset on transport start is sufficient.
- **Cycle-position visualization** (LFO halo / position marker). That
  belongs to slice E (modulated-knob visualisation).
- **NavigationSplitView routing window** (slice D). The temporary
  popover is extended in place.
- **Bipolar depth** (still deferred from slice B).

## Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Sync semantics | Beat-locked: phase resets on `start()` | Synced LFOs must land on the grid for musical use; single reset is enough since BPM is fixed. |
| Divisions | Straight only (8 entries) | 95% of musical use; triplets are deferred to a coordinated musical-time pass. |
| Phase offset units | 0..1 cycle fraction | Consistent with the codebase's normalized convention (depth, knob values). UI can render as % later. |
| UI | Sync toggle inline; phase offset on its own line | Keeps the temporary popover compact. Slice D rebuilds anyway. |
| Free-mode behaviour | Unchanged from slice A/B | No regression; slice A invariant (phase advances even when disabled) preserved. |

## Data model

In `Sources/GroovyBox/DSP/LFO.swift`:

```swift
/// LFO rate source. Free-running uses `rateHz` directly. Sync derives
/// the effective Hz from the active BPM and `division` per audio block.
enum LFORateMode: String, Codable, Sendable {
    case free, sync
}

/// Musical divisions exposed in sync mode. Straight only -- triplet and
/// dotted variants are deferred to a v0.9+ musical-time pass.
/// `cyclesPerBeat` is the canonical conversion: `effectiveRateHz =
/// (bpm / 60) * division.cyclesPerBeat`.
enum LFODivision: String, CaseIterable, Codable, Sendable {
    case bars4, bars2, bars1
    case half, quarter, eighth, sixteenth, thirtySecond

    var displayName: String {
        switch self {
        case .bars4:        return "4 bars"
        case .bars2:        return "2 bars"
        case .bars1:        return "1 bar"
        case .half:         return "1/2"
        case .quarter:      return "1/4"
        case .eighth:       return "1/8"
        case .sixteenth:    return "1/16"
        case .thirtySecond: return "1/32"
        }
    }

    /// Number of LFO cycles per quarter note. Multiply by `bpm / 60`
    /// to get Hz. Assumes 4/4 time signature (current app-wide).
    var cyclesPerBeat: Double {
        switch self {
        case .bars4:        return 1.0 / 16.0
        case .bars2:        return 1.0 / 8.0
        case .bars1:        return 1.0 / 4.0
        case .half:         return 1.0 / 2.0
        case .quarter:      return 1.0
        case .eighth:       return 2.0
        case .sixteenth:    return 4.0
        case .thirtySecond: return 8.0
        }
    }
}
```

LFO additions:

```swift
@Observable
final class LFO: @unchecked Sendable {
    // existing: enabled, rateHz, shape, phase, sampleHoldValue, bindings
    var rateMode: LFORateMode = .free
    var division: LFODivision = .quarter
    var phaseOffset: Double = 0    // 0..1 cycle fraction
}
```

Threading: `rateMode` / `division` / `phaseOffset` are observed
user-facing fields, mutated only by the UI. Audio thread reads them
per block alongside the existing `enabled / rateHz / shape` reads.
Single-aligned-property reads/writes are atomic on Apple platforms;
no locks added.

## Audio-path resolution

`LFO.tick(...)` gains a `bpm: Double` parameter. The audio callback
passes `Double(activePattern.bpm)` per block.

```swift
func tick(frames: Int, sampleRate: Double, bpm: Double) -> Float {
    let effectiveRateHz: Double
    switch rateMode {
    case .free: effectiveRateHz = rateHz
    case .sync: effectiveRateHz = (bpm / 60.0) * division.cyclesPerBeat
    }
    let advance = effectiveRateHz * Double(frames) / sampleRate
    let prevPhase = phase
    phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)

    // Phase offset shifts the read position only; `phase` advances
    // continuously regardless of offset edits.
    let outputPhase = (phase + phaseOffset).truncatingRemainder(dividingBy: 1.0)

    if shape == .sampleHold && outputPhase < (prevPhase + phaseOffset)
        .truncatingRemainder(dividingBy: 1.0) {
        sampleHoldValue = Float.random(in: -1...1)
    }
    return shapeOutput(phase: outputPhase)
}
```

`shapeOutput` becomes a `private func shapeOutput(phase: Double) ->
Float` that takes the read-position phase explicitly (instead of
reading `self.phase`). The S&H wrap detection uses the offset-applied
phase so the random retrigger lines up with the audible cycle, not the
underlying `phase`.

In `SequencerCallback.swift`, the existing `lfos[i].tick(frames:,
sampleRate:)` call site passes `bpm:` derived from
`activePattern.bpm`. Per-block lookup is one Double read; no
allocation.

## Phase reset on transport start

In `SequencerEngine.start()`, after the existing
`activePattern = patternView.pending` line and before the source-node
spin-up, add:

```swift
// Beat-lock synced LFOs to the bar grid on transport start. Free
// LFOs are left alone so toggling enabled doesn't snap to a stale
// position.
for lfo in lfos where lfo.rateMode == .sync {
    lfo.phase = 0
}
```

Effect: a 1/4-synced sine with `phaseOffset = 0` peaks exactly on the
first downbeat. With `phaseOffset = 0.25`, it peaks one 16th-note
later. With sync off, this loop is a no-op.

No reset on stop, no per-bar re-sync. BPM is constant during a run, so
once is enough.

## UI -- ModPopover extension

Each LFO row gains:

1. **Sync toggle** inline, between Shape and Rate.
2. **Conditional rate field**: when `rateMode == .free`, the existing
   Hz `TextField`. When `rateMode == .sync`, a `Picker` over
   `LFODivision.allCases` showing `displayName`.
3. **Phase offset row** below the toggle/shape/rate HStack, indented
   to align with the bindings list:

```
LFO 1   [Toggle]   [Shape v]   [Sync ☐]   [1.00 Hz]
                                          (or [1/8 v] when synced)
        Phase offset  [───●───]  0.00
        (existing bindings list)
```

Sync toggle layout: `Toggle("Sync", isOn: $lfo.rateMode == .sync)` --
needs a `Binding` adapter mapping `Bool <-> LFORateMode`. Use the
custom `Binding(get: { lfo.rateMode == .sync },
set: { lfo.rateMode = $0 ? .sync : .free })` pattern.

Phase-offset row: `HStack { Text("Phase offset"); Slider(...);
Text(String(format: "%.2f", lfo.phaseOffset)) }` matching the depth-
slider style on binding rows. Slider width ~140pt; label width 36pt.

The popover frame stays at 560pt wide. Each LFO row's vertical extent
grows by ~24pt for the phase-offset line.

## Persistence

`LFOPersistedConfig` extension:

```swift
struct LFOPersistedConfig: Codable, Sendable {
    // existing
    var enabled: Bool
    var rateHz: Double
    var shape: LFOShape
    var bindings: [LFOBinding]
    // new -- optional for back-compat with pre-slice-C presets
    var rateMode: LFORateMode?
    var division: LFODivision?
    var phaseOffset: Double?
}
```

`applyLFOs(from:to:)` falls back to defaults when fields are missing:

```swift
engine.lfos[i].rateMode    = config.rateMode    ?? .free
engine.lfos[i].division    = config.division    ?? .quarter
engine.lfos[i].phaseOffset = config.phaseOffset ?? 0
```

`GroovyPreset.from(patternView:engine:)` writes the new fields
unconditionally (always 4 LFOs, always all fields populated). No
version bump on `GroovyPreset` -- the Optional + decodeIfPresent
semantics handle backward compatibility.

## Threading

Same convention as slice A/B:

- `rateMode / division / phaseOffset` are observed; UI mutations
  propagate through `@Bindable`.
- Audio thread reads them per block. Reads are single-aligned-property
  loads, atomic on Apple platforms.
- Phase reset on `start()` runs on the main thread before audio
  starts, so there's no race with the source node.
- `phaseOffset` mid-edit: a value-change between two audio blocks
  produces a single-block phase shift in the shape output, audible as
  a tiny click only on extreme jumps. Acceptable for this surface;
  slice D could smooth it if needed (out of scope).

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | Add `LFORateMode`, `LFODivision`. Add `rateMode / division / phaseOffset` on `LFO`. `tick(...)` gains `bpm:` parameter and reads `phaseOffset` for output phase. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Pass `bpm:` to `lfos[i].tick(...)`. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | In `start()`, reset phase on synced LFOs. |
| `Sources/GroovyBox/Views/ModPopover.swift` | Add inline sync toggle + conditional Hz/division control. Add phase-offset row. |
| `Sources/GroovyBox/Models/GroovyPreset.swift` | Extend `LFOPersistedConfig` with the three new optional fields. Update `from(patternView:engine:)` to write them. |
| `Sources/GroovyBox/Models/SessionPersistence.swift` | `applyLFOs` writes the three new fields with `??` defaults. |
| `Tests/GroovyBoxTests/LFOTests.swift` | Add division-Hz math test, free-mode-unchanged test, phase-offset-shift test, sample-hold-respects-offset test. |
| `Tests/GroovyBoxTests/SessionPersistenceTests.swift` | Round-trip a sync-mode LFO with non-zero offset. |

## Tests

Append to `LFOTests.swift`:

```swift
@Test("Division to Hz math at 120 BPM")
func divisionHzMath() {
    let bpm: Double = 120
    #expect(LFODivision.quarter.cyclesPerBeat * (bpm / 60) == 2.0)   // 2 Hz
    #expect(LFODivision.eighth.cyclesPerBeat * (bpm / 60) == 4.0)    // 4 Hz
    #expect(LFODivision.bars1.cyclesPerBeat * (bpm / 60) == 0.5)     // 0.5 Hz
}

@Test("Free mode tick output is unaffected by BPM")
func freeModeIgnoresBpm() {
    let lfo = LFO(rateHz: 5)
    lfo.rateMode = .free
    let a = lfo.tick(frames: 256, sampleRate: 44100, bpm: 60)
    lfo.phase = 0
    let b = lfo.tick(frames: 256, sampleRate: 44100, bpm: 240)
    #expect(abs(Double(a) - Double(b)) < 0.0001)
}

@Test("Sync mode tick output scales with BPM")
func syncModeScalesWithBpm() {
    let lfo = LFO()
    lfo.rateMode = .sync
    lfo.division = .quarter
    let _ = lfo.tick(frames: 4410, sampleRate: 44100, bpm: 60)
    let phaseAt60 = lfo.phase
    lfo.phase = 0
    let _ = lfo.tick(frames: 4410, sampleRate: 44100, bpm: 120)
    let phaseAt120 = lfo.phase
    #expect(phaseAt120 > phaseAt60 * 1.9 && phaseAt120 < phaseAt60 * 2.1)
}

@Test("phaseOffset shifts output without mutating phase")
func phaseOffsetShiftsOutput() {
    let lfo = LFO(rateHz: 1, shape: .sine)
    lfo.phaseOffset = 0
    _ = lfo.tick(frames: 256, sampleRate: 44100, bpm: 120)
    let phaseBefore = lfo.phase

    lfo.phaseOffset = 0.5
    let outAfter = lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)
    let phaseAfter = lfo.phase

    // phase advances by 0 (frames=0); the offset shifts only the read.
    #expect(phaseBefore == phaseAfter)
    // 0.5 offset on a sine inverts the polarity at any phase point.
    let expected = sin((phaseBefore + 0.5) * 2 * .pi)
    #expect(abs(Double(outAfter) - expected) < 0.0001)
}
```

(Math-edge tweaks may be needed during implementation; the intent is
what's asserted.)

Append to `SessionPersistenceTests.swift`:

```swift
@Test("Sync-mode LFO config round-trips through save/load")
func syncRoundTrip() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let engine = SequencerEngine()
    engine.lfos[1].rateMode = .sync
    engine.lfos[1].division = .eighth
    engine.lfos[1].phaseOffset = 0.25

    try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
    let loaded = try SessionPersistence.loadPreset(from: dir)

    #expect(loaded.lfos?[1].rateMode == .sync)
    #expect(loaded.lfos?[1].division == .eighth)
    #expect(loaded.lfos?[1].phaseOffset == 0.25)
}
```

No SwiftUI rendering tests -- audio + Codable behaviour are covered;
UI verified manually.

## Manual smoke test

After all tasks land:

1. Open MOD popover. Toggle LFO 1 enabled with a binding to `kick /
   filterFreq / depth 0.5`. Activate kick filter. Confirm slice-B
   behaviour still works.
2. Toggle Sync on for LFO 1. Hz field swaps to division picker
   defaulted at 1/4. Hit play. Confirm filter sweep is locked to
   beats (one full sine cycle per quarter note).
3. Change division to 1/8. Sweep speeds up to one cycle per eighth.
4. Stop, change BPM to 60, start. Sweep slows to half-tempo
   automatically.
5. Slide phase offset from 0 to 0.5. Sine cycle's peak shifts by half
   a cycle without audible click on the slide itself.
6. Stop, save preset. Quit. Relaunch. Sync mode + division + offset
   restored. Hit play; behaviour matches.
7. Toggle Sync off. Hz field returns; LFO continues at the manual Hz
   value.
8. Verify a pre-slice-C `last-session.groovy` still loads (rename a
   slice-B export, drop in `~/Library/Application Support/GroovyBox/`,
   relaunch -- LFOs come up in `.free` mode at their persisted Hz).

## Out of scope (recap)

- Triplet / dotted divisions.
- Per-LFO swing / phase jitter.
- Mid-run bar-boundary resync.
- Cycle-position UI halo.
- NavigationSplitView routing window.
- Bipolar depth.
