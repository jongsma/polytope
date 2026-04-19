# Per-Track FX UI State Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stop FXPanel's per-track UI state (delay/reverb type and all their knobs, filter/crusher/stutter) from bleeding across tracks when the user switches track selection.

**Architecture:** Move all per-track UI state out of `FXPanel`'s `@State` declarations into a new per-track struct `TrackFXUIState` stored in a dict on `PatternView` keyed by track name. Bindings in FXPanel route through a `trackBinding(\.field)` helper so every read/write is scoped to the current track. Master-bus state stays as `@State` (it's genuinely global).

**Tech Stack:** SwiftUI, `@Observable` class (PatternView), Binding with keyPath helper.

**Spec:** `docs/plans/2026-04-19-per-track-fx-ui-state-design.md`

---

## Pre-flight

Five tasks. All on `main`. Test-first for the data layer (Task 2), then migration (Task 3), then manual verification (Task 4), then TODO update (Task 5).

Total field count being migrated: ~52 per-track fields (9 track FX + 23 delay + 20 reverb). Task 3 is the largest; it's mechanical but touches ~200 lines.

---

### Task 1: Create `TrackFXUIState` and add to `PatternView`

**Files:**
- Create: `Sources/GroovyBox/Sequencer/TrackFXUIState.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`

- [ ] **Step 1: Create TrackFXUIState**

Create `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` with:

```swift
import Foundation

/// Per-track UI state for the FX panel. Each field mirrors exactly one
/// `@State` variable previously declared on `FXPanel`. Default values
/// MUST match FXPanel's historical defaults so existing behaviour at
/// startup is unchanged.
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

    // Delay -- core
    var delayType: Double = 0
    var dlTime: Double = 60
    var dlFeedback: Double = 0.4
    var dlMix: Double = 0.5

    // Delay -- Euclidean
    var dlSteps: Double = 16
    var dlTaps: Double = 5
    var dlDecay: Double = 0.75
    var dlFilter: Double = 6000

    // Delay -- BBD
    var dlDrive: Double = 1.2
    var dlTone: Double = 0.5
    var dlLfoRate: Double = 0
    var dlLfoDepth: Double = 0
    var dlChip: Double = 0

    // Delay -- Per-Band
    var dlBands: Double = 3
    var dlBase: Double = 80
    var dlSpread: Double = 120
    var dlTilt: Double = 0.85

    // Delay -- Pitch-Shift
    var dlShift: Double = 7
    var dlGrain: Double = 60

    // Delay -- Waveguide
    var dlFreq: Double = 440
    var dlPreset: Double = 1
    var dlLoss: Double = 0.93
    var dlImpedance: Double = 2.0

    // Delay -- BPM sync
    var dlSyncEuclid: Bool = false
    var dlDivEuclid: Double = 5
    var dlSyncBBD: Bool = false
    var dlDivBBD: Double = 5
    var dlSyncPitch: Bool = false
    var dlDivPitch: Double = 5

    // Reverb -- core
    var reverbType: Double = 0
    var rvSize: Double = 1.0
    var rvPredelay: Double = 12
    var rvDecay: Double = 2.5
    var rvDamping: Double = 0.4
    var rvDiffusion: Double = 0.65
    var rvLowCut: Double = 80
    var rvHighCut: Double = 8000
    var rvMix: Double = 0.3

    // Reverb -- Spring / FDN extras
    var rvTension: Double = 0.5
    var rvBounce: Double = 0.3
    var rvTone: Double = 0.55
    var rvDrive: Double = 1.2
    var rvMod: Double = 0.2

    // Reverb -- Granular extras
    var rvDensity: Double = 0.6
    var rvGrain: Double = 120
    var rvPitch: Double = 0
    var rvSpread: Double = 0.7

    // Reverb -- Modal extras
    var rvModes: Double = 0
    var rvInharm: Double = 0.3
}
```

- [ ] **Step 2: Add per-track dict + accessors to PatternView**

Open `Sources/GroovyBox/Sequencer/PatternView.swift`. Find the existing per-track property declarations near the top of the class body (lines 16-18, around `var params`, `var paramRanges`). Immediately after them, add:

```swift
    /// Per-track FX panel UI state (filter/crusher/stutter, delay +
    /// knobs, reverb + knobs). Keyed by track name to match the
    /// existing `params` / `paramRanges` conventions. Populated lazily
    /// via `trackFX(_:)`.
    var trackFXUIState: [String: TrackFXUIState] = [:]
```

Then, at the bottom of the class body (just before the closing `}` of `PatternView`), add two accessors:

```swift
    // MARK: - Track FX UI state accessors

    /// Returns the current UI state for the given track. If no entry
    /// exists yet, returns a default-initialised `TrackFXUIState` so
    /// callers always get a valid struct.
    func trackFX(_ track: String) -> TrackFXUIState {
        trackFXUIState[track] ?? TrackFXUIState()
    }

    /// Persists the given UI state for the track. Used by FXPanel
    /// bindings.
    func setTrackFX(_ track: String, _ state: TrackFXUIState) {
        trackFXUIState[track] = state
    }
```

- [ ] **Step 3: Build**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: `Build complete!`. The new struct and PatternView additions are purely additive -- no existing call site references `trackFXUIState` yet so nothing else changes.

- [ ] **Step 4: Run existing tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: all 255 tests pass (the pre-existing `ClapEngineTests.bodyLayersDensity` RNG flake may trip; re-run once if so).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/TrackFXUIState.swift \
        Sources/GroovyBox/Sequencer/PatternView.swift
git commit -m "$(cat <<'EOF'
refactor: add TrackFXUIState and per-track dict on PatternView

Prep step for fixing FXPanel's per-track state bleed. New
TrackFXUIState struct mirrors every per-track @State in FXPanel.
PatternView gets a [String: TrackFXUIState] dict plus trackFX(_:)
and setTrackFX(_:_:) accessors. Purely additive -- no existing
caller touches the new types yet.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Unit test per-track scoping on PatternView

**Files:**
- Create: `Tests/GroovyBoxTests/PatternViewTrackFXTests.swift`

- [ ] **Step 1: Write the test**

Create `Tests/GroovyBoxTests/PatternViewTrackFXTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("PatternView Track FX UI State")
struct PatternViewTrackFXTests {

    @Test("trackFX returns default state for unknown tracks")
    func defaultsForUnknown() {
        let pv = PatternView()
        let state = pv.trackFX("unknown_track")
        #expect(state.reverbType == 0)
        #expect(state.delayType == 0)
        #expect(state.filterOn == false)
    }

    @Test("setTrackFX persists state for the given track only")
    func setIsolatesPerTrack() {
        let pv = PatternView()

        var snareState = pv.trackFX("snare")
        snareState.reverbType = 1  // FDN
        snareState.rvDecay = 4.2
        pv.setTrackFX("snare", snareState)

        // Snare sees its update
        #expect(pv.trackFX("snare").reverbType == 1)
        #expect(pv.trackFX("snare").rvDecay == 4.2)

        // Kick is unaffected
        #expect(pv.trackFX("kick").reverbType == 0)
        #expect(pv.trackFX("kick").rvDecay == 2.5)  // default
    }

    @Test("setTrackFX on one track does not leak to another")
    func noLeakAcrossTracks() {
        let pv = PatternView()

        // Kick: enable filter
        var kickState = pv.trackFX("kick")
        kickState.filterOn = true
        kickState.filterType = 2
        pv.setTrackFX("kick", kickState)

        // Snare: delay type 3 (Per-Band)
        var snareState = pv.trackFX("snare")
        snareState.delayType = 3
        snareState.dlBands = 4
        pv.setTrackFX("snare", snareState)

        // Verify independence
        #expect(pv.trackFX("kick").filterOn == true)
        #expect(pv.trackFX("kick").delayType == 0)
        #expect(pv.trackFX("snare").filterOn == false)
        #expect(pv.trackFX("snare").delayType == 3)
        #expect(pv.trackFX("snare").dlBands == 4)
    }
}
```

- [ ] **Step 2: Run the new tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter PatternViewTrackFXTests 2>&1 | tail -10`

Expected: all 3 tests PASS. The data layer from Task 1 already works correctly; this test locks in that behaviour as a regression guard.

- [ ] **Step 3: Run full suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 258 tests pass (255 existing + 3 new).

- [ ] **Step 4: Commit**

```bash
git add Tests/GroovyBoxTests/PatternViewTrackFXTests.swift
git commit -m "$(cat <<'EOF'
test: per-track FX UI state isolation on PatternView

Three tests lock in that trackFX(_:) / setTrackFX(_:_:) correctly
scope state per track: defaults for unknown tracks, per-track
persistence, and independence across tracks.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: Migrate FXPanel to use PatternView-backed per-track bindings

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

This is the big task. It removes ~52 per-track `@State` declarations from `FXPanel`, adds a `trackBinding(_:)` helper, and replaces every per-track read/write through the helper or through `patternView.trackFX(track)`. Master-bus `@State` (tape, xform, valve, bus, master reverb, showMaster, masterBypass, dynamics) stays exactly as is.

- [ ] **Step 1: Add the `trackBinding` helper to FXPanel**

Open `Sources/GroovyBox/Views/FXPanel.swift`. Immediately after the `private var color: Color { GroovyTheme.trackColor(track) }` line (around line 135), add:

```swift
    /// Produces a two-way SwiftUI Binding to a specific field of the
    /// current track's `TrackFXUIState`, backed by PatternView. Reads
    /// and writes are automatically scoped to whichever track is
    /// currently selected -- switching tracks re-points every binding.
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

- [ ] **Step 2: Remove all per-track `@State` declarations**

Delete these lines from `FXPanel` (at the top of the struct, around lines 18-133). Keep the section comments as orientation markers for future readers, but replace each `@State private var` with nothing (comments remain, declarations go).

Delete:

```swift
    // Track FX state (local copy, pushed via callback)
    @State private var filterOn = false
    @State private var filterType: Double = 0
    @State private var filterFreq: Double = 1000
    @State private var filterRes: Double = 2.0
    @State private var crushOn = false
    @State private var crushRate: Double = 1
    @State private var crushBits: Double = 16
    @State private var stutterOn = false
    @State private var stutterLen: Double = 4

    // Delay state
    @State private var delayType: Double = 0
    @State private var dlTime: Double = 60
    @State private var dlFeedback: Double = 0.4
    @State private var dlMix: Double = 0.5
    // Euclidean
    @State private var dlSteps: Double = 16
    @State private var dlTaps: Double = 5
    @State private var dlDecay: Double = 0.75
    @State private var dlFilter: Double = 6000
    // BBD
    @State private var dlDrive: Double = 1.2
    @State private var dlTone: Double = 0.5
    @State private var dlLfoRate: Double = 0
    @State private var dlLfoDepth: Double = 0
    @State private var dlChip: Double = 0
    // Per-Band
    @State private var dlBands: Double = 3
    @State private var dlBase: Double = 80
    @State private var dlSpread: Double = 120
    @State private var dlTilt: Double = 0.85
    // Pitch-Shift
    @State private var dlShift: Double = 7
    @State private var dlGrain: Double = 60
    // Waveguide
    @State private var dlFreq: Double = 440
    @State private var dlPreset: Double = 1
    @State private var dlLoss: Double = 0.93  // ~1 sec decay
    @State private var dlImpedance: Double = 2.0
```

Also delete the Reverb state block (lines 105-125) and the Delay BPM sync block (lines 127-133). Do NOT delete the Tape state, Transformer state, Valve state, Console Bus state, showMaster, or masterBypass declarations -- those are master-bus and stay as `@State`.

- [ ] **Step 3: Build to get the exhaustive error list**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | grep -E "error:" | head -30`

Expected: dozens of compile errors because the deleted `@State` vars are referenced throughout the body and the observer modifiers. This is expected -- use the errors to drive the next step.

- [ ] **Step 4: Replace every usage site with the appropriate `trackBinding(_:)` or `patternView.trackFX(track)` reference**

Mechanical substitution across FXPanel's body and helper methods. The rules are:

- `$reverbType` (and any `$xxx` where `xxx` is in the list of deleted fields) -> `trackBinding(\.reverbType)` (etc., keyPath matching the field).
- `reverbType` (read) -> `patternView.trackFX(track).reverbType` (etc.).
- `reverbType = 0` (write) inside Button / action closures -> replace with:
  ```swift
  var st = patternView.trackFX(track)
  st.reverbType = 0
  patternView.setTrackFX(track, st)
  ```

The push functions (`pushDelayState`, `pushReverbState`, `pushState`) read lots of fields. Reduce the noise by snapshotting at the top of each function:

```swift
private func pushReverbState() {
    let st = patternView.trackFX(track)
    let rt = Int(st.reverbType)
    var params: [String: Double] = ["rv_mix": st.rvMix]
    switch rt {
    case 1:
        params["rv_decay"] = st.rvDecay
        // ...etc, replace every `rvXxx` with `st.rvXxx` ...
    // ...
    }
    onReverbChanged(trackIndex, rt, params)
}
```

Do the same for `pushDelayState` and the track-FX `pushState`.

For Button-click handlers that switch types (lines ~407-423 for delay, ~703-722 for reverb), replace:

```swift
Button { reverbType = 0; pushReverbState() } label: { ... }
```

with:

```swift
Button {
    var st = patternView.trackFX(track)
    st.reverbType = 0
    patternView.setTrackFX(track, st)
    pushReverbState()
} label: { ... }
```

Repeat for every button in that Menu. Same pattern for `delayType` buttons in the delay section and `tapeSpeed` already uses this pattern via `tapeSpeedMenu` (tape is master-bus, not per-track, so it keeps `@State`).

For the observer modifiers (DelayObserverA, DelayObserverB, DelayObserverC, ReverbObserverA, ReverbObserverB), the call sites pass each field via `$delayType` etc. Replace every `$xxx` with `trackBinding(\.xxx)`:

Find (around lines 145-175):

```swift
            .modifier(DelayObserverA(
                delayType: $delayType, dlTime: $dlTime, dlFeedback: $dlFeedback,
                dlMix: $dlMix, dlSteps: $dlSteps, dlTaps: $dlTaps,
                dlDecay: $dlDecay, dlFilter: $dlFilter,
                pushDelayState: pushDelayState))
            .modifier(DelayObserverB(
                dlDrive: $dlDrive, dlTone: $dlTone,
                dlLfoRate: $dlLfoRate, dlLfoDepth: $dlLfoDepth,
                dlChip: $dlChip, dlBands: $dlBands,
                dlBase: $dlBase, dlSpread: $dlSpread, dlTilt: $dlTilt,
                dlShift: $dlShift, dlGrain: $dlGrain, dlFreq: $dlFreq,
                dlPreset: $dlPreset, dlLoss: $dlLoss, dlImpedance: $dlImpedance,
                pushDelayState: pushDelayState))
            .modifier(DelayObserverC(
                dlSyncEuclid: $dlSyncEuclid, dlDivEuclid: $dlDivEuclid,
                dlSyncBBD: $dlSyncBBD, dlDivBBD: $dlDivBBD,
                dlSyncPitch: $dlSyncPitch, dlDivPitch: $dlDivPitch,
                bpm: patternView.bpm,
                pushDelayState: pushDelayState))
            .modifier(ReverbObserverA(
                reverbType: $reverbType, rvSize: $rvSize, rvPredelay: $rvPredelay,
                rvDecay: $rvDecay, rvDamping: $rvDamping, rvDiffusion: $rvDiffusion,
                rvLowCut: $rvLowCut, rvHighCut: $rvHighCut, rvMix: $rvMix,
                pushReverbState: pushReverbState))
            .modifier(ReverbObserverB(
                rvTension: $rvTension, rvBounce: $rvBounce, rvTone: $rvTone,
                rvDrive: $rvDrive, rvMod: $rvMod,
                rvDensity: $rvDensity, rvGrain: $rvGrain, rvPitch: $rvPitch,
                rvSpread: $rvSpread, rvModes: $rvModes, rvInharm: $rvInharm,
                pushReverbState: pushReverbState))
```

Replace with:

```swift
            .modifier(DelayObserverA(
                delayType: trackBinding(\.delayType), dlTime: trackBinding(\.dlTime),
                dlFeedback: trackBinding(\.dlFeedback), dlMix: trackBinding(\.dlMix),
                dlSteps: trackBinding(\.dlSteps), dlTaps: trackBinding(\.dlTaps),
                dlDecay: trackBinding(\.dlDecay), dlFilter: trackBinding(\.dlFilter),
                pushDelayState: pushDelayState))
            .modifier(DelayObserverB(
                dlDrive: trackBinding(\.dlDrive), dlTone: trackBinding(\.dlTone),
                dlLfoRate: trackBinding(\.dlLfoRate), dlLfoDepth: trackBinding(\.dlLfoDepth),
                dlChip: trackBinding(\.dlChip), dlBands: trackBinding(\.dlBands),
                dlBase: trackBinding(\.dlBase), dlSpread: trackBinding(\.dlSpread),
                dlTilt: trackBinding(\.dlTilt), dlShift: trackBinding(\.dlShift),
                dlGrain: trackBinding(\.dlGrain), dlFreq: trackBinding(\.dlFreq),
                dlPreset: trackBinding(\.dlPreset), dlLoss: trackBinding(\.dlLoss),
                dlImpedance: trackBinding(\.dlImpedance),
                pushDelayState: pushDelayState))
            .modifier(DelayObserverC(
                dlSyncEuclid: trackBinding(\.dlSyncEuclid), dlDivEuclid: trackBinding(\.dlDivEuclid),
                dlSyncBBD: trackBinding(\.dlSyncBBD), dlDivBBD: trackBinding(\.dlDivBBD),
                dlSyncPitch: trackBinding(\.dlSyncPitch), dlDivPitch: trackBinding(\.dlDivPitch),
                bpm: patternView.bpm,
                pushDelayState: pushDelayState))
            .modifier(ReverbObserverA(
                reverbType: trackBinding(\.reverbType), rvSize: trackBinding(\.rvSize),
                rvPredelay: trackBinding(\.rvPredelay), rvDecay: trackBinding(\.rvDecay),
                rvDamping: trackBinding(\.rvDamping), rvDiffusion: trackBinding(\.rvDiffusion),
                rvLowCut: trackBinding(\.rvLowCut), rvHighCut: trackBinding(\.rvHighCut),
                rvMix: trackBinding(\.rvMix),
                pushReverbState: pushReverbState))
            .modifier(ReverbObserverB(
                rvTension: trackBinding(\.rvTension), rvBounce: trackBinding(\.rvBounce),
                rvTone: trackBinding(\.rvTone), rvDrive: trackBinding(\.rvDrive),
                rvMod: trackBinding(\.rvMod), rvDensity: trackBinding(\.rvDensity),
                rvGrain: trackBinding(\.rvGrain), rvPitch: trackBinding(\.rvPitch),
                rvSpread: trackBinding(\.rvSpread), rvModes: trackBinding(\.rvModes),
                rvInharm: trackBinding(\.rvInharm),
                pushReverbState: pushReverbState))
```

The per-track FX observers (if any at the top of the body, e.g., the `.onChange(of: filterFreq) { pushState() }` lines around lines 139-144) need the same treatment. Replace each `filterFreq` / `filterRes` / `filterType` / `crushRate` / `crushBits` / `stutterLen` with `patternView.trackFX(track).xxx`:

```swift
            .onChange(of: patternView.trackFX(track).filterFreq) { pushState() }
            .onChange(of: patternView.trackFX(track).filterRes) { pushState() }
            .onChange(of: patternView.trackFX(track).filterType) { pushState() }
            .onChange(of: patternView.trackFX(track).crushRate) { pushState() }
            .onChange(of: patternView.trackFX(track).crushBits) { pushState() }
            .onChange(of: patternView.trackFX(track).stutterLen) { pushState() }
```

Repeat the `$xxx` -> `trackBinding(\.xxx)` substitution for every `KnobView` and `Toggle` binding in the panel body that used to bind to a per-track `@State`. For example:

Old: `Toggle("", isOn: $filterOn)` -> New: `Toggle("", isOn: trackBinding(\.filterOn))`.
Old: `KnobView(label: "FREQ", value: $filterFreq, ...)` -> New: `KnobView(label: "FREQ", value: trackBinding(\.filterFreq), ...)`.

Use the build errors as a checklist; keep iterating until the file compiles cleanly.

- [ ] **Step 5: Verify build and tests**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: `Build complete!`.

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 258 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "$(cat <<'EOF'
fix: FXPanel per-track state now scoped to current track

Replace ~52 per-track @State vars with bindings into PatternView's
trackFXUIState dict. Switching tracks now shows each track's own
delay/reverb/filter selections, and touching a knob on the new
track no longer leaks the previous track's type selection. Master-
bus state stays as @State since it is genuinely global.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 4: Manual audio + UI verification (USER)

**Files:** none.

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Reproduce the original symptom against the fixed code**

1. Open FX panel, select Snare track.
2. Enable FDN reverb. Tweak decay and mix knobs.
3. Select Kick track. Confirm the reverb section shows "Off" (not "FDN").
4. On Kick, touch reverb knobs: they should not affect Snare.
5. Select Snare again: FDN and the exact decay / mix settings preserved.

- [ ] **Step 3: Repeat for delay and per-track FX (filter / crusher / stutter)**

1. Set Per-Band delay on Kick with a specific base / spread.
2. Switch to Clap → delay shows "Off".
3. Switch back to Kick → Per-Band with same base / spread preserved.
4. Toggle filter + set a specific freq on Snare.
5. Switch to Hihat → filter off.
6. Switch back to Snare → filter on with the saved freq.

- [ ] **Step 4: If anything is wrong, report**

Do not auto-revert. Report what happened and which track/section is misbehaving.

No commit.

---

### Task 5: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Add entry under Done (post-v0.5)**

Append to the `## Done (post-v0.5)` section (below the valve bullet):

```markdown
- [x] Per-track FX UI state -- fix state bleed in FXPanel by moving per-track delay/reverb/filter/crusher/stutter UI state from @State into a per-track dict on PatternView; master-bus state stays as @State
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log per-track FX UI state fix in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] Tasks 1-3 and 5 committed on main.
- [ ] Task 2's 3 new PatternView tests green.
- [ ] Full `swift test` suite green (258 tests, 25 suites).
- [ ] Manual audio (Task 4): per-track delay / reverb / filter settings persist per track and do not leak across track switches.
- [ ] TODO.md updated.
- [ ] No push until user explicitly says push.
