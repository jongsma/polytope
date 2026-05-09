# Modulation LFO Slice C Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add BPM-sync rate mode and phase offset to the modulation LFOs. Each LFO gains `rateMode`, `division`, and `phaseOffset` fields. In sync mode, effective Hz is derived from BPM and the chosen musical division. Phase resets to 0 on transport start so synced LFOs align with the bar grid. `phaseOffset` shifts the read position without mutating phase.

**Architecture:** New `LFORateMode` and `LFODivision` enums alongside `LFO`. The `tick(...)` signature gains `bpm: Double` and reads `phaseOffset` for shape output. `SequencerEngine.start()` calls a new `resetSyncedLFOPhases()` helper before the source node spins up. `ModPopover` extends each row with a sync toggle, conditional Hz/division control, and a phase-offset slider line. `LFOPersistedConfig` gains three optional fields with `decodeIfPresent` back-compat; `applyLFOs` falls back to slice-A defaults when keys are absent.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Foundation. No new dependencies.

**Spec:** `docs/plans/2026-05-09-modulation-lfo-slice-c-design.md`

---

## File Structure

### New types

| Type | File | Responsibility |
|---|---|---|
| `LFORateMode` enum | `Sources/GroovyBox/DSP/LFO.swift` | `.free` (Hz from `rateHz`) / `.sync` (Hz from BPM x division). Codable + Sendable. |
| `LFODivision` enum | same file | 8 straight divisions (4 bars ... 1/32). Carries `displayName` and `cyclesPerBeat`. Codable + CaseIterable + Sendable. |

### Modified files

| File | Change |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | Add `LFORateMode` + `LFODivision`. Add `rateMode / division / phaseOffset` fields on `LFO`. `tick(...)` gains `bpm: Double`; body uses `outputPhase = (phase + phaseOffset) mod 1` for shape eval and S&H wrap. Refactor `shapeOutput()` to take `phase:` param. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Pass `bpm: Double(pattern.bpm)` to `lfos[i].tick(...)`. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Add private `resetSyncedLFOPhases()` helper. Call it from `start()` before the source-node setup. |
| `Sources/GroovyBox/Views/ModPopover.swift` | Add sync toggle inline; rate field is conditional Hz `TextField` or division `Picker`; phase-offset row below the toggle/shape/rate HStack. |
| `Sources/GroovyBox/Models/GroovyPreset.swift` | Extend `LFOPersistedConfig` with `rateMode: LFORateMode?`, `division: LFODivision?`, `phaseOffset: Double?`. `from(patternView:engine:)` writes them. |
| `Sources/GroovyBox/Models/SessionPersistence.swift` | `applyLFOs` reads the new fields with `??` fallbacks. |
| `Tests/GroovyBoxTests/LFOTests.swift` | Update 6 existing `tick(frames:sampleRate:)` callsites to add `bpm: 120`. Add 4 new tests for sync math + phase offset. |
| `Tests/GroovyBoxTests/SessionPersistenceTests.swift` | Add a sync-mode round-trip + a back-compat decode-of-pre-slice-C-JSON test. |
| `TODO.md` | Mark slice C shipped. |

---

## Task 1: LFO data model + tick refactor + audio-path callsite

**Files:**
- Modify: `Sources/GroovyBox/DSP/LFO.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`
- Modify: `Tests/GroovyBoxTests/LFOTests.swift`

This task changes the `tick` signature, so the audio-path callsite update has to land in the same commit -- otherwise the build is broken between Task 1 and Task 2.

- [ ] **Step 1: Update existing test callsites to use the new signature**

In `Tests/GroovyBoxTests/LFOTests.swift`, update every call to `lfo.tick(frames:, sampleRate:)` to add `bpm: 120`. There are 6 callsites:

```swift
@Test("Sine LFO outputs zero at phase 0 and one at phase 0.25")
func sineShape() {
    var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sine, phase: 0, sampleHoldValue: 0)
    #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)) < 0.001)
    lfo.phase = 0.25
    #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - 1.0) < 0.001)
}

@Test("Saw LFO outputs -1 at phase 0 and 0 at phase 0.5")
func sawShape() {
    var lfo = LFO(enabled: true, rateHz: 1.0, shape: .saw, phase: 0, sampleHoldValue: 0)
    #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - (-1.0)) < 0.001)
    lfo.phase = 0.5
    #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)) < 0.001)
}

@Test("Square LFO is -1 below phase 0.5 and +1 above")
func squareShape() {
    var lfo = LFO(enabled: true, rateHz: 1.0, shape: .square, phase: 0.25, sampleHoldValue: 0)
    #expect(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) == -1.0)
    lfo.phase = 0.75
    #expect(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) == 1.0)
}

@Test("Triangle LFO peaks at +1 at phase 0 and reaches -1 at phase 0.5")
func triangleShape() {
    var lfo = LFO(enabled: true, rateHz: 1.0, shape: .triangle, phase: 0, sampleHoldValue: 0)
    #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - 1.0) < 0.001)
    lfo.phase = 0.5
    #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - (-1.0)) < 0.001)
}

@Test("Phase advances by rateHz * frames / sampleRate")
func phaseAdvance() {
    var lfo = LFO(enabled: true, rateHz: 2.0, shape: .saw, phase: 0, sampleHoldValue: 0)
    _ = lfo.tick(frames: 22050, sampleRate: 44100, bpm: 120)
    #expect(abs(lfo.phase) < 0.001)
}

@Test("Sample & hold holds value within one cycle")
func sampleHoldStability() {
    var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sampleHold, phase: 0.4, sampleHoldValue: 0.3)
    let v1 = lfo.tick(frames: 2205, sampleRate: 44100, bpm: 120)
    #expect(v1 == 0.3)
}
```

(All other tests in the file -- the `LFOBinding` Codable round-trip, accumulation, depth-zero, default empty, paramKindCoverage -- don't call `tick` and stay unchanged.)

- [ ] **Step 2: Append the new behaviour tests**

Append inside the `struct LFOTests` body:

```swift
@Test("Division to Hz math at 120 BPM")
func divisionHzMath() {
    let bpm: Double = 120
    #expect(abs(LFODivision.quarter.cyclesPerBeat * (bpm / 60) - 2.0) < 0.0001)
    #expect(abs(LFODivision.eighth.cyclesPerBeat * (bpm / 60) - 4.0) < 0.0001)
    #expect(abs(LFODivision.bars1.cyclesPerBeat * (bpm / 60) - 0.5) < 0.0001)
    #expect(abs(LFODivision.thirtySecond.cyclesPerBeat * (bpm / 60) - 16.0) < 0.0001)
}

@Test("Free mode tick output is unaffected by BPM")
func freeModeIgnoresBpm() {
    let lfo = LFO(enabled: true, rateHz: 5.0, shape: .saw, phase: 0, sampleHoldValue: 0)
    lfo.rateMode = .free
    let a = lfo.tick(frames: 256, sampleRate: 44100, bpm: 60)
    lfo.phase = 0
    let b = lfo.tick(frames: 256, sampleRate: 44100, bpm: 240)
    #expect(abs(Double(a) - Double(b)) < 0.0001)
}

@Test("Sync mode advances phase proportional to BPM")
func syncModeScalesWithBpm() {
    let lfo = LFO()
    lfo.rateMode = .sync
    lfo.division = .quarter

    lfo.phase = 0
    _ = lfo.tick(frames: 4410, sampleRate: 44100, bpm: 60)   // 0.1 sec, 1 Hz -> 0.1 cycles
    let phaseAt60 = lfo.phase

    lfo.phase = 0
    _ = lfo.tick(frames: 4410, sampleRate: 44100, bpm: 120)  // 0.1 sec, 2 Hz -> 0.2 cycles
    let phaseAt120 = lfo.phase

    #expect(phaseAt120 > phaseAt60 * 1.9 && phaseAt120 < phaseAt60 * 2.1)
}

@Test("phaseOffset shifts output without mutating phase")
func phaseOffsetShiftsOutput() {
    let lfo = LFO(enabled: true, rateHz: 1.0, shape: .sine, phase: 0, sampleHoldValue: 0)
    lfo.phaseOffset = 0
    _ = lfo.tick(frames: 256, sampleRate: 44100, bpm: 120)
    let phaseBefore = lfo.phase

    lfo.phaseOffset = 0.5
    let outAfter = lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)
    let phaseAfter = lfo.phase

    // phase advances by 0 when frames == 0; offset shifts only the read.
    #expect(phaseBefore == phaseAfter)
    let expected = sin((phaseBefore + 0.5) * 2 * .pi)
    #expect(abs(Double(outAfter) - expected) < 0.0001)
}
```

- [ ] **Step 3: Run, verify failure**

Run: `swift test --filter LFOTests`
Expected: FAIL -- `LFORateMode`, `LFODivision`, `rateMode`, `division`, `phaseOffset` are not defined; existing tests that pass `bpm:` will fail because the parameter doesn't exist on `tick(...)`.

- [ ] **Step 4: Add the new enums and fields in `LFO.swift`**

Open `Sources/GroovyBox/DSP/LFO.swift`. After the existing `LFOShape` enum and BEFORE the `enum LFOParamKind` declaration (which is before the `LFO` class), add:

```swift
/// LFO rate source. Free-running uses `rateHz` directly. Sync derives
/// effective Hz from the active BPM and `division` per audio block.
enum LFORateMode: String, Codable, Sendable {
    case free, sync
}

/// Musical divisions exposed in sync mode. Straight only -- triplet
/// and dotted variants are deferred to a v0.9+ musical-time pass.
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

- [ ] **Step 5: Add the three new fields on `LFO`**

Inside the `@Observable final class LFO` body, after `var bindings: [LFOBinding] = []`, add:

```swift
    /// Rate source. `.free` uses `rateHz`; `.sync` derives Hz from
    /// BPM x `division` per audio block.
    var rateMode: LFORateMode = .free

    /// Active division when `rateMode == .sync`.
    var division: LFODivision = .quarter

    /// Cycle-fraction offset (0..1). Shifts the shape's read position
    /// without mutating the running `phase`, so edits don't snap the
    /// underlying counter.
    var phaseOffset: Double = 0
```

- [ ] **Step 6: Replace `tick(...)` and refactor `shapeOutput()`**

Find the existing `tick(frames:sampleRate:)` method:

```swift
func tick(frames: Int, sampleRate: Double) -> Float {
    let advance = rateHz * Double(frames) / sampleRate
    let prevPhase = phase
    phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)
    if shape == .sampleHold && phase < prevPhase {
        sampleHoldValue = Float.random(in: -1...1)
    }
    return shapeOutput()
}

private func shapeOutput() -> Float {
    switch shape {
    case .sine:       return Float(sin(phase * 2 * .pi))
    case .triangle:   return Float(4 * abs(phase - 0.5) - 1)
    case .saw:        return Float(2 * phase - 1)
    case .square:     return phase < 0.5 ? -1 : 1
    case .sampleHold: return sampleHoldValue
    }
}
```

Replace with:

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

    // phaseOffset shifts the read position only; `phase` keeps
    // advancing continuously regardless of offset edits.
    let outputPhase = (phase + phaseOffset).truncatingRemainder(dividingBy: 1.0)
    let prevOutputPhase = (prevPhase + phaseOffset).truncatingRemainder(dividingBy: 1.0)
    if shape == .sampleHold && outputPhase < prevOutputPhase {
        sampleHoldValue = Float.random(in: -1...1)
    }
    return shapeOutput(phase: outputPhase)
}

private func shapeOutput(phase: Double) -> Float {
    switch shape {
    case .sine:       return Float(sin(phase * 2 * .pi))
    case .triangle:   return Float(4 * abs(phase - 0.5) - 1)
    case .saw:        return Float(2 * phase - 1)
    case .square:     return phase < 0.5 ? -1 : 1
    case .sampleHold: return sampleHoldValue
    }
}
```

- [ ] **Step 7: Update the audio-path callsite**

Open `Sources/GroovyBox/Sequencer/SequencerCallback.swift`. Find the line that ticks LFOs (around line 270):

```swift
let output = Double(lfos[i].tick(frames: frameCount, sampleRate: sr))
```

Replace with:

```swift
let output = Double(lfos[i].tick(frames: frameCount, sampleRate: sr, bpm: pattern.bpm))
```

(`pattern` is the `inout SequencerPattern` parameter to `sequencerRender`; `pattern.bpm` is `Double`.)

- [ ] **Step 8: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 9: Run filtered tests**

Run: `swift test --filter LFOTests`
Expected: All LFO tests pass (existing 11 + new 4 = 15).

- [ ] **Step 10: Run full suite**

Run: `swift test`
Expected: 381 tests pass (377 baseline + 4 new).

- [ ] **Step 11: Commit**

```bash
git add Sources/GroovyBox/DSP/LFO.swift Sources/GroovyBox/Sequencer/SequencerCallback.swift Tests/GroovyBoxTests/LFOTests.swift
git commit -m "feat: LFO sync rate mode + phase offset"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: Phase reset on transport start

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Tests/GroovyBoxTests/LFOTests.swift`

Extract the reset into a testable helper so we can verify it without spinning up the full audio engine.

- [ ] **Step 1: Write the failing test**

Append to `Tests/GroovyBoxTests/LFOTests.swift` inside the `struct LFOTests` body:

```swift
@Test("resetSyncedLFOPhases zeros phase on synced LFOs only")
@MainActor
func resetSyncedLFOPhases() {
    let engine = SequencerEngine()
    engine.lfos[0].rateMode = .free
    engine.lfos[0].phase = 0.7
    engine.lfos[1].rateMode = .sync
    engine.lfos[1].phase = 0.4
    engine.lfos[2].rateMode = .sync
    engine.lfos[2].phase = 0.9
    engine.lfos[3].rateMode = .free
    engine.lfos[3].phase = 0.2

    engine.resetSyncedLFOPhases()

    #expect(engine.lfos[0].phase == 0.7)   // free, untouched
    #expect(engine.lfos[1].phase == 0)     // synced, reset
    #expect(engine.lfos[2].phase == 0)     // synced, reset
    #expect(engine.lfos[3].phase == 0.2)   // free, untouched
}
```

- [ ] **Step 2: Run, verify failure**

Run: `swift test --filter "LFOTests/resetSyncedLFOPhases"`
Expected: FAIL -- `engine.resetSyncedLFOPhases()` doesn't exist.

- [ ] **Step 3: Add the helper to `SequencerEngine`**

Open `Sources/GroovyBox/Sequencer/SequencerEngine.swift`. Find the `start()` method (around line 92). Add a new `internal func` somewhere logical -- e.g., right above `start()`:

```swift
    /// Beat-lock synced LFOs to the bar grid. Called from `start()`
    /// before audio kicks off; free LFOs are left alone so toggling
    /// `enabled` doesn't snap to a stale phase.
    func resetSyncedLFOPhases() {
        for lfo in lfos where lfo.rateMode == .sync {
            lfo.phase = 0
        }
    }
```

(`internal` access -- the test is `@testable import GroovyBox`, so internal is reachable.)

- [ ] **Step 4: Call it from `start()`**

In `start()`, find the existing block:

```swift
func start() {
    guard isReady, !isPlaying else { return }

    // Copy pending into active
    activePattern = patternView.pending
    position.reset(bpm: activePattern.bpm)
```

After `position.reset(bpm: activePattern.bpm)`, add a new line:

```swift
    resetSyncedLFOPhases()
```

- [ ] **Step 5: Run filtered test**

Run: `swift test --filter "LFOTests/resetSyncedLFOPhases"`
Expected: PASS.

- [ ] **Step 6: Run full suite**

Run: `swift test`
Expected: 382 tests pass (381 + 1 new).

- [ ] **Step 7: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests/LFOTests.swift
git commit -m "feat: reset synced LFO phases on transport start"
```

---

## Task 3: ModPopover sync toggle + phase offset row

**Files:**
- Modify: `Sources/GroovyBox/Views/ModPopover.swift`

This is UI plumbing only. No tests; manual smoke verifies.

- [ ] **Step 1: Replace `ModPopover.swift` with the slice-C layout**

Open `Sources/GroovyBox/Views/ModPopover.swift`. Find the `lfoRow(index:lfo:)` ViewBuilder. In the existing top HStack (the one with `Toggle / Picker(Shape) / TextField(rate)`), add a Sync toggle and make the rate field conditional. Then add a new phase-offset HStack below the existing top HStack.

Replace the entire body of `lfoRow(index:lfo:)` (everything between `private func lfoRow(index: Int, lfo: LFO) -> some View {` and its closing `}`) with:

```swift
        @Bindable var lfo = lfo
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("LFO \(index + 1)")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .leading)

                Toggle("", isOn: $lfo.enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)

                Picker("Shape", selection: $lfo.shape) {
                    ForEach(LFOShape.allCases, id: \.self) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 110)

                Toggle("Sync", isOn: Binding(
                    get: { lfo.rateMode == .sync },
                    set: { lfo.rateMode = $0 ? .sync : .free }
                ))
                .toggleStyle(.checkbox)
                .font(.mono(.footnote))

                if lfo.rateMode == .sync {
                    Picker("Division", selection: $lfo.division) {
                        ForEach(LFODivision.allCases, id: \.self) { div in
                            Text(div.displayName).tag(div)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 80)
                } else {
                    HStack(spacing: 4) {
                        TextField("", value: Binding(
                            get: { lfo.rateHz },
                            set: { lfo.rateHz = min(20, max(0.05, $0)) }
                        ), format: .number.precision(.fractionLength(2)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                        Text("Hz")
                            .font(.mono(.callout))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Phase offset row, indented under the LFO row controls.
            HStack(spacing: 8) {
                Text("Phase offset")
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                Slider(value: $lfo.phaseOffset, in: 0...1)
                    .frame(width: 140)
                Text(String(format: "%.2f", lfo.phaseOffset))
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }
            .padding(.leading, 72)

            // Bindings list, indented under the LFO row.
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lfo.bindings.enumerated()), id: \.element.id) { offset, _ in
                    bindingRow(lfo: lfo, index: offset)
                }
                if lfo.bindings.count < 4 {
                    Button {
                        lfo.bindings.append(LFOBinding(
                            target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                            depth: 0.5
                        ))
                    } label: {
                        Text("+ Add binding")
                            .font(.mono(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.leading, 72)
        }
```

(The `bindingRow` helper from slice B is unchanged -- leave it as is.)

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean. The popover body now has the new sync toggle and conditional rate control, plus the phase-offset row above the bindings list.

- [ ] **Step 3: Run full suite**

Run: `swift test`
Expected: still 382 tests, all green. UI plumbing only.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/ModPopover.swift
git commit -m "feat: sync toggle + phase offset row in ModPopover"
```

---

## Task 4: Persistence -- extend LFOPersistedConfig

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift`
- Modify: `Sources/GroovyBox/Models/SessionPersistence.swift`
- Modify: `Tests/GroovyBoxTests/SessionPersistenceTests.swift`

- [ ] **Step 1: Write the failing tests**

Append inside the `struct SessionPersistenceTests` body in `Tests/GroovyBoxTests/SessionPersistenceTests.swift`:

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

@Test("Pre-slice-C preset JSON decodes with default sync fields")
func backwardCompatDecode() throws {
    // Hand-rolled JSON missing rateMode / division / phaseOffset.
    let json = """
    {
        "version": 1,
        "bpm": 120,
        "groove": "straight",
        "stepCount": 16,
        "tracks": [],
        "lfos": [
            {
                "enabled": true,
                "rateHz": 3.0,
                "shape": "sine",
                "bindings": []
            }
        ]
    }
    """
    let data = json.data(using: .utf8)!
    let preset = try GroovyPreset.decode(from: data)

    #expect(preset.lfos?.count == 1)
    #expect(preset.lfos?[0].rateMode == nil)       // raw field absent in JSON
    #expect(preset.lfos?[0].division == nil)
    #expect(preset.lfos?[0].phaseOffset == nil)

    // applyLFOs falls back to defaults.
    let engine = SequencerEngine()
    SessionPersistence.applyLFOs(from: preset, to: engine)
    #expect(engine.lfos[0].rateMode == .free)
    #expect(engine.lfos[0].division == .quarter)
    #expect(engine.lfos[0].phaseOffset == 0)
}
```

- [ ] **Step 2: Run, verify failure**

Run: `swift test --filter SessionPersistenceTests`
Expected: FAIL -- `LFOPersistedConfig` doesn't have `rateMode / division / phaseOffset` fields; `engine.lfos[0].rateMode` is fine but `applyLFOs` doesn't set it from the preset (because the field isn't there).

- [ ] **Step 3: Extend `LFOPersistedConfig`**

Open `Sources/GroovyBox/Models/GroovyPreset.swift`. Find the existing `struct LFOPersistedConfig` (it sits above `struct GroovyPreset`):

```swift
struct LFOPersistedConfig: Codable, Sendable {
    var enabled: Bool
    var rateHz: Double
    var shape: LFOShape
    var bindings: [LFOBinding]
}
```

Replace with:

```swift
struct LFOPersistedConfig: Codable, Sendable {
    var enabled: Bool
    var rateHz: Double
    var shape: LFOShape
    var bindings: [LFOBinding]
    /// Slice-C additions. Optional + decodeIfPresent keeps pre-slice-C
    /// presets loadable; `applyLFOs` falls back to slice-A defaults
    /// (`.free`, `.quarter`, `0`) when these are absent.
    var rateMode: LFORateMode?
    var division: LFODivision?
    var phaseOffset: Double?
}
```

Synthesised Codable handles the Optional fields automatically: missing JSON keys decode as nil, present keys decode normally.

- [ ] **Step 4: Update `from(patternView:engine:)` to write the new fields**

In the same file, find the `static func from(patternView:engine:)` body's `lfos:` argument (around the bottom of the function). Currently:

```swift
lfos: engine.lfos.map { lfo in
    LFOPersistedConfig(
        enabled: lfo.enabled,
        rateHz: lfo.rateHz,
        shape: lfo.shape,
        bindings: lfo.bindings
    )
}
```

Replace with:

```swift
lfos: engine.lfos.map { lfo in
    LFOPersistedConfig(
        enabled: lfo.enabled,
        rateHz: lfo.rateHz,
        shape: lfo.shape,
        bindings: lfo.bindings,
        rateMode: lfo.rateMode,
        division: lfo.division,
        phaseOffset: lfo.phaseOffset
    )
}
```

- [ ] **Step 5: Update `applyLFOs` to read the new fields**

Open `Sources/GroovyBox/Models/SessionPersistence.swift`. Find the existing `applyLFOs(from:to:)` helper:

```swift
@MainActor
static func applyLFOs(from preset: GroovyPreset, to engine: SequencerEngine) {
    guard let configs = preset.lfos else { return }
    for (i, config) in configs.enumerated() where i < engine.lfos.count {
        engine.lfos[i].enabled = config.enabled
        engine.lfos[i].rateHz = config.rateHz
        engine.lfos[i].shape = config.shape
        engine.lfos[i].bindings = config.bindings
    }
}
```

Replace with:

```swift
@MainActor
static func applyLFOs(from preset: GroovyPreset, to engine: SequencerEngine) {
    guard let configs = preset.lfos else { return }
    for (i, config) in configs.enumerated() where i < engine.lfos.count {
        engine.lfos[i].enabled = config.enabled
        engine.lfos[i].rateHz = config.rateHz
        engine.lfos[i].shape = config.shape
        engine.lfos[i].bindings = config.bindings
        // Slice-C fields fall back to slice-A defaults when absent
        // (pre-slice-C presets).
        engine.lfos[i].rateMode = config.rateMode ?? .free
        engine.lfos[i].division = config.division ?? .quarter
        engine.lfos[i].phaseOffset = config.phaseOffset ?? 0
    }
}
```

- [ ] **Step 6: Run, verify passing**

Run: `swift test --filter SessionPersistenceTests`
Expected: previous SessionPersistence tests still pass + the 2 new tests pass.

Run: `swift test`
Expected: 384 tests pass (382 + 2 new).

- [ ] **Step 7: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Models/GroovyPreset.swift Sources/GroovyBox/Models/SessionPersistence.swift Tests/GroovyBoxTests/SessionPersistenceTests.swift
git commit -m "feat: persist LFO sync mode + division + phase offset"
```

---

## Task 5: TODO close-out

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Update the slice roadmap entry**

In `TODO.md`, find the v0.8 modulation-system bullet's slice list. The current slice C entry is:

```markdown
    - **Slice C.** BPM-sync rate mode + phase offset.
```

Replace with:

```markdown
    - [x] **Slice C (shipped).** BPM-sync rate mode (8 straight divisions, 4 bars to 1/32) + phase offset (0..1 cycle fraction). Phase resets on transport start to align synced LFOs with the bar grid. Inline sync toggle + division picker + phase-offset slider in the temporary popover. Persistence with `decodeIfPresent` back-compat. See `docs/plans/2026-05-09-modulation-lfo-slice-c-design.md`.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO modulation slice C shipped"
```

---

## Self-review notes

1. **`tick(...)` signature change is breaking.** Every existing caller -- 6 in `LFOTests.swift` and 1 in `SequencerCallback.swift` -- is updated in Task 1's commit. Build is green at every commit boundary.

2. **`var lfo = LFO(...)` with class semantics.** Tests use `var` from slice-A days when LFO was a struct. `LFO` is now `final class` -- the `var` is harmless (it's a reference reassignment slot, never reassigned). Don't refactor to `let` in this slice; out of scope.

3. **`pattern.bpm` is `Double`.** `SequencerPattern` declares `bpm: Double`. The `tick(... bpm:)` callsite passes `pattern.bpm` directly without a cast.

4. **`applyLFOs` hard-resets slice-C fields even when preset is missing them.** The `?? .free / ?? .quarter / ?? 0` fallbacks mean loading a pre-slice-C preset overwrites whatever was previously in the engine. This is intentional and matches slice-B semantics (applyLFOs is authoritative).

5. **Synthesised Codable with Optional fields.** Adding `var rateMode: LFORateMode?` to `LFOPersistedConfig` doesn't break old JSON: missing keys decode to nil. New JSON includes all fields explicitly.

6. **Phase offset doesn't trigger S&H re-roll on its own.** The wrap detection compares `outputPhase` against `prevOutputPhase`. If the user slides phase offset, both get the new offset on the next tick -- the comparison is consistent within a block. Slider edits don't cause spurious S&H retriggers.

7. **`Toggle("Sync", ...)` style.** `.toggleStyle(.checkbox)` matches the macOS aesthetic for inline boolean labels in compact rows; `.toggleStyle(.switch)` (used for `enabled`) is reserved for the primary on/off switch on the LFO. Two visual styles distinguish primary vs secondary toggles.

8. **Stale SourceKit diagnostics.** Expect "cannot find type 'LFORateMode'" / "cannot find 'LFODivision'" while incremental analysis catches up. `swift build` is the source of truth.
