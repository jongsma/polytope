# FXPanel Refactor Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Split the 1,513-line `Views/FXPanel.swift` into focused files under `Views/FX/`, replacing ~70 per-field `onChange` observers (~400 lines of boilerplate) with three struct-equality `onChange` handlers and a `MasterAnalogUIState` struct.

**Architecture:** `TrackFXUIState` (already `Equatable`) gains keypath-driven group-equality helpers so one `onChange(of: patternView.trackFX(track))` can route to the correct `push*State()` call. The 38 loose analog `@State` vars become one `MasterAnalogUIState` struct with a `toParams()` method. Repeated pill-button and labeled-menu idioms become `FXPillButton` and `LabeledMenu`. Sections then split mechanically into per-file `View` structs that only *edit state* — all engine pushes happen via the consolidated `onChange` handlers in the `FXPanel` shell.

**Tech Stack:** Swift 6, SwiftUI (`@Observable` / `@Bindable`, macOS 14+ two-parameter `onChange`), Swift Testing (`@Test`, `#expect`).

**Behavior-preservation notes (read before starting):**

- This is a behavior-preserving refactor. No audio-thread code is touched. The only intentional behavior delta: state mutations made by *other* views (e.g. `ChannelStrip` bypass toggles) now also trigger a push from `FXPanel` when it is visible. Pushes are idempotent param-sets, so this is harmless.
- The master TRACK/MASTER/BYPASS mode buttons and the `masterBypass` flag are *not* part of `TrackFXUIState`; their explicit `pushState()` / `onMasterFXChanged` calls must be kept.
- Accepted behavior delta (found in Task 2 review): because the On flags are now observed, a `ChannelStrip` filter/crush/stutter toggle on the currently selected track while the FX panel shows MASTER also routes a `pushState()` to `onMasterFXChanged`. Master mode has always displayed the selected track's filter/crush/stutter struct (pre-existing design quirk), so this push makes the engine match what the panel displays. Proper fix is a dedicated master filter/crush/stutter state struct (analogous to `MasterAnalogUIState`) -- out of scope for this refactor.
- `swift run` manual smoke checks are listed where UI behavior could regress. Run them; do not skip.
- Work on a feature branch (e.g. `refactor/fxpanel-split`); squash-merge to `main` at the end. Commit prefixes per CLAUDE.md (`refactor:`, `test:`, `docs:`), first line under 70 chars, no emojis.

**Key existing facts:**

- `FXPanel` is instantiated in exactly one place: `Sources/GroovyBox/Views/EditorPanel.swift:218`. No init-signature changes are needed until Task 3 (which only changes private internals), so EditorPanel is never edited.
- `PatternView.trackFX(_:)` returns a value copy; `setTrackFX(_:_:)` stores it (`Sources/GroovyBox/Sequencer/PatternView.swift:488-496`).
- `TrackFXUIState` has 58 stored fields: 9 filter/crush/stutter, 29 delay (incl. 3 sync Bools), 20 reverb.
- `TrackFXUIState.toFXState()`, `.delayParams(bpm:)`, `.reverbParams` already exist (`Sources/GroovyBox/Sequencer/TrackFXUIState.swift:93-186`).
- Tests run with `swift test`; suites use `@Suite`/`@Test`/`#expect` (see `Tests/GroovyBoxTests/PatternViewTrackFXTests.swift` for the house style).

---

## File Structure (end state)

| File | Contents | Status |
|---|---|---|
| `Sources/GroovyBox/Views/FX/FXPanel.swift` | Shell: mode buttons, scroll layout, consolidated `onChange` handlers, `push*State()` funcs | moved + shrunk |
| `Sources/GroovyBox/Views/FX/FXControls.swift` | `FXPillButton`, `LabeledMenu`, `PatternView.fxBinding`, `SequencerEngine.modulationLookup` | new |
| `Sources/GroovyBox/Views/FX/TrackFXSections.swift` | `FilterSection`, `CrushSection`, `StutterSection` | new |
| `Sources/GroovyBox/Views/FX/DelaySection.swift` | `DelaySection` (type chip, per-type knob banks, sync controls) | new |
| `Sources/GroovyBox/Views/FX/ReverbSection.swift` | `ReverbSection` (type chip, per-type knob banks) | new |
| `Sources/GroovyBox/Views/FX/AnalogSections.swift` | `TapeSection`, `XformSection`, `ValveSection`, `BusSection` | new |
| `Sources/GroovyBox/Views/FX/MasterAnalogUIState.swift` | `MasterAnalogUIState` struct + `toParams()` | new |
| `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` | + group keypath lists and group-equality helpers | modified |
| `Tests/GroovyBoxTests/TrackFXGroupEqualityTests.swift` | Group-equality + field-coverage tests | new |
| `Tests/GroovyBoxTests/MasterAnalogUIStateTests.swift` | Defaults + `toParams()` tests | new |

---

### Task 1: Group-equality helpers on TrackFXUIState

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (append a new extension)
- Test: `Tests/GroovyBoxTests/TrackFXGroupEqualityTests.swift` (create)

The three field groups map 1:1 onto the three push functions in FXPanel: `fxGroup` -> `pushState()`, `delayGroup` -> `pushDelayState()`, `reverbGroup` -> `pushReverbState()`. Keypath arrays (rather than hand-written `&&` chains) let the tests iterate every field, and a `Mirror` count test catches any future field that gets added to the struct but forgotten in a group.

- [x] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/TrackFXGroupEqualityTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("TrackFXUIState group equality")
struct TrackFXGroupEqualityTests {

    @Test("default states are equal in every group")
    func defaultsEqual() {
        let a = TrackFXUIState()
        let b = TrackFXUIState()
        #expect(a.fxGroupEquals(b))
        #expect(a.delayGroupEquals(b))
        #expect(a.reverbGroupEquals(b))
    }

    @Test("every Double field breaks exactly its own group")
    func doubleFieldsBreakOwnGroup() {
        let groups: [[WritableKeyPath<TrackFXUIState, Double>]] = [
            TrackFXUIState.fxGroupDoubles,
            TrackFXUIState.delayGroupDoubles,
            TrackFXUIState.reverbGroupDoubles,
        ]
        let base = TrackFXUIState()
        for (groupIndex, paths) in groups.enumerated() {
            for path in paths {
                var mutated = TrackFXUIState()
                mutated[keyPath: path] += 999
                #expect(mutated.fxGroupEquals(base) == (groupIndex != 0))
                #expect(mutated.delayGroupEquals(base) == (groupIndex != 1))
                #expect(mutated.reverbGroupEquals(base) == (groupIndex != 2))
            }
        }
    }

    @Test("every Bool field breaks exactly its own group")
    func boolFieldsBreakOwnGroup() {
        let groups: [[WritableKeyPath<TrackFXUIState, Bool>]] = [
            TrackFXUIState.fxGroupBools,
            TrackFXUIState.delayGroupBools,
        ]
        let base = TrackFXUIState()
        for (groupIndex, paths) in groups.enumerated() {
            for path in paths {
                var mutated = TrackFXUIState()
                mutated[keyPath: path].toggle()
                #expect(mutated.fxGroupEquals(base) == (groupIndex != 0))
                #expect(mutated.delayGroupEquals(base) == (groupIndex != 1))
                #expect(mutated.reverbGroupEquals(base))  // reverb has no Bools
            }
        }
    }

    @Test("group keypath lists cover every stored field")
    func groupsCoverAllFields() {
        let covered = TrackFXUIState.fxGroupDoubles.count
            + TrackFXUIState.fxGroupBools.count
            + TrackFXUIState.delayGroupDoubles.count
            + TrackFXUIState.delayGroupBools.count
            + TrackFXUIState.reverbGroupDoubles.count
        let stored = Mirror(reflecting: TrackFXUIState()).children.count
        #expect(covered == stored)
    }
}
```

- [x] **Step 2: Run tests to verify they fail**

Run: `swift test --filter TrackFXGroupEqualityTests`
Expected: COMPILE ERROR — `fxGroupDoubles`, `fxGroupEquals`, etc. do not exist yet. (A compile failure of the test target is the "failing test" state here.)

- [x] **Step 3: Implement the helpers**

Append to `Sources/GroovyBox/Sequencer/TrackFXUIState.swift`:

```swift
// MARK: - Push-group equality

/// FXPanel pushes three independent payloads to the engine
/// (filter/crush/stutter via `toFXState()`, delay via `delayParams`,
/// reverb via `reverbParams`). These groups let a single
/// `onChange(of:)` on the whole struct decide which pushes to fire.
/// Every stored field MUST appear in exactly one group --
/// `TrackFXGroupEqualityTests.groupsCoverAllFields` enforces this.
extension TrackFXUIState {
    static let fxGroupBools: [WritableKeyPath<TrackFXUIState, Bool>] = [
        \.filterOn, \.crushOn, \.stutterOn,
    ]
    static let fxGroupDoubles: [WritableKeyPath<TrackFXUIState, Double>] = [
        \.filterType, \.filterFreq, \.filterRes,
        \.crushRate, \.crushBits, \.stutterLen,
    ]
    static let delayGroupBools: [WritableKeyPath<TrackFXUIState, Bool>] = [
        \.dlSyncEuclid, \.dlSyncBBD, \.dlSyncPitch,
    ]
    static let delayGroupDoubles: [WritableKeyPath<TrackFXUIState, Double>] = [
        \.delayType, \.dlTime, \.dlFeedback, \.dlMix,
        \.dlSteps, \.dlTaps, \.dlDecay, \.dlFilter,
        \.dlDrive, \.dlTone, \.dlLfoRate, \.dlLfoDepth, \.dlChip,
        \.dlBands, \.dlBase, \.dlSpread, \.dlTilt,
        \.dlShift, \.dlGrain,
        \.dlFreq, \.dlPreset, \.dlLoss, \.dlImpedance,
        \.dlDivEuclid, \.dlDivBBD, \.dlDivPitch,
    ]
    static let reverbGroupDoubles: [WritableKeyPath<TrackFXUIState, Double>] = [
        \.reverbType, \.rvSize, \.rvPredelay, \.rvDecay, \.rvDamping,
        \.rvDiffusion, \.rvLowCut, \.rvHighCut, \.rvMix,
        \.rvTension, \.rvBounce, \.rvTone, \.rvDrive, \.rvMod,
        \.rvDensity, \.rvGrain, \.rvPitch, \.rvSpread,
        \.rvModes, \.rvInharm,
    ]

    func fxGroupEquals(_ other: Self) -> Bool {
        Self.fxGroupBools.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
            && Self.fxGroupDoubles.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
    }

    func delayGroupEquals(_ other: Self) -> Bool {
        Self.delayGroupBools.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
            && Self.delayGroupDoubles.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
    }

    func reverbGroupEquals(_ other: Self) -> Bool {
        Self.reverbGroupDoubles.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
    }
}
```

- [x] **Step 4: Run tests to verify they pass**

Run: `swift test --filter TrackFXGroupEqualityTests`
Expected: 4 tests PASS. The coverage test passes with 58 covered == 58 stored (3+6 fx, 3+26 delay, 20 reverb).

- [x] **Step 5: Run the full suite**

Run: `swift test`
Expected: all suites PASS (helpers are additive; nothing else changed).

- [x] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Sequencer/TrackFXUIState.swift Tests/GroovyBoxTests/TrackFXGroupEqualityTests.swift
git commit -m "test: TrackFXUIState push-group equality helpers"
```

---

### Task 2: Consolidate track FX observers into one onChange

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

Replaces the six `.onChange` lines plus `DelayObserverA/B/C` and `ReverbObserverA/B` (5 private structs, ~45 `onChange` calls) with one struct-equality `onChange` + one BPM `onChange`. Also removes the now-redundant manual push calls inside button/menu setters so each change pushes exactly once.

- [x] **Step 1: Replace the body's observer chain**

In `FXPanel.body` (currently lines 108-183), replace everything between `panelContent` and the four analog `.modifier(...)` lines (`TapeObserver`, `XformObserver`, `ValveObserver`, `BusObserver` — those stay until Task 3) with:

```swift
    var body: some View {
        panelContent
            // One equality-gated observer replaces the per-field
            // DelayObserverA/B/C + ReverbObserverA/B chain: any write to
            // the current track's TrackFXUIState (from this panel or from
            // ChannelStrip) pushes only the payload groups that changed.
            .onChange(of: patternView.trackFX(track)) { old, new in
                if !old.fxGroupEquals(new) { pushState() }
                if !old.delayGroupEquals(new) { pushDelayState() }
                if !old.reverbGroupEquals(new) { pushReverbState() }
            }
            // BPM changes re-derive ms values for sync-locked delays.
            .onChange(of: patternView.bpm) { pushDelayState() }
            .modifier(TapeObserver(
            // ... keep the four analog observers unchanged for now ...
```

- [x] **Step 2: Remove the now-redundant manual pushes**

The consolidated `onChange` fires on every `setTrackFX` write, so these explicit calls would double-push. Remove exactly these (and nothing else):

- `filterSection` pill button action: delete `pushState()` (keep the `setTrackFX` write).
- Filter TYPE `Picker` setter (inside `filterSection`): delete `pushState()`.
- `crushSection` pill button action: delete `pushState()`.
- `stutterSection` pill button action: delete `pushState()`.
- `toggleDelayBypass()`: delete `pushDelayState()`.
- `setDelayType(_:)`: delete `pushDelayState()`.
- `syncToggle(isOn:)` button action: delete `pushDelayState()`.
- `chipMenu`, `bandsMenu`, `shiftMenu`, `presetMenu` binding setters: delete `pushDelayState()`.
- `toggleReverbBypass()`: delete `pushReverbState()`.
- `setReverbType(_:)`: delete `pushReverbState()`.
- `modesMenu` binding setter: delete `pushReverbState()`.

**Keep** the `pushState()` in the master BYPASS button action (`modeAndBypassStack`) — `masterBypass` is view-local `@State`, not part of `TrackFXUIState`, so the consolidated observer cannot see it.

- [x] **Step 3: Delete the five track observer structs**

Delete `DelayObserverA`, `DelayObserverB`, `DelayObserverC`, `ReverbObserverA`, `ReverbObserverB` (the `// MARK: - Delay onChange helpers` and `// MARK: - Reverb onChange helpers` blocks, currently lines 1260-1402). Keep the four analog observers.

- [x] **Step 4: Build and run the full suite**

Run: `swift build && swift test`
Expected: clean build, all tests PASS.

- [x] **Step 5: Manual smoke check**

Run: `swift run`
- Press Space to start playback. Open the FX tab for a track.
- Toggle FILTER on; drag FREQ — audible sweep, no crackle.
- Enable DELAY, pick BBD, drag TIME — delay time follows; toggle SYNC — knob switches to divisions and audio follows.
- Enable REVERB (FDN), drag DECAY — tail length follows.
- Change BPM in the transport with a sync-locked delay active — delay time re-derives.
- Switch tracks back and forth — per-track FX settings are retained.

Expected: identical behavior to before; every knob still drives audio.

- [x] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "refactor: one equality-gated onChange replaces 45 track FX observers"
```

---

### Task 3: MasterAnalogUIState replaces 38 loose @State vars

**Files:**
- Create: `Sources/GroovyBox/Views/FX/MasterAnalogUIState.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Test: `Tests/GroovyBoxTests/MasterAnalogUIStateTests.swift` (create)

- [x] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/MasterAnalogUIStateTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("MasterAnalogUIState")
struct MasterAnalogUIStateTests {

    @Test("defaults match the historical FXPanel @State defaults")
    func defaults() {
        let s = MasterAnalogUIState()
        #expect(s.tapeBypass && s.xformBypass && s.valveBypass && s.busBypass)
        #expect(s.tapeDrive == 1.5)
        #expect(s.tapeSatK == 1.2)
        #expect(s.tapeMix == 0.85)
        #expect(s.xformDrive == 1.8)
        #expect(s.xformHP == 30)
        #expect(s.valveDrive == 2.0)
        #expect(s.valveSagRel == 250)
        #expect(s.busSlew == 0.97)
        #expect(s.busChannels == 32)
        #expect(s.busAirFreq == 14000)
        #expect(s.busMix == 1.0)
    }

    @Test("toParams emits one entry per stored field")
    func paramsComplete() {
        let s = MasterAnalogUIState()
        let fieldCount = Mirror(reflecting: s).children.count
        #expect(s.toParams().count == fieldCount)  // 38
    }

    @Test("toParams encodes bypass flags as 0/1 and copies values")
    func paramsValues() {
        var s = MasterAnalogUIState()
        s.tapeBypass = false
        s.valveEven = 0.42
        let p = s.toParams()
        #expect(p["tape_bypass"] == 0)
        #expect(p["xform_bypass"] == 1)
        #expect(p["valve_bypass"] == 1)
        #expect(p["bus_bypass"] == 1)
        #expect(p["valve_even"] == 0.42)
        #expect(p["tape_drive"] == 1.5)
        #expect(p["xform_flux_leak"] == 0.001)
        #expect(p["bus_air_gain"] == 1.5)
    }
}
```

- [x] **Step 2: Run tests to verify they fail**

Run: `swift test --filter MasterAnalogUIStateTests`
Expected: COMPILE ERROR — `MasterAnalogUIState` does not exist.

- [x] **Step 3: Implement the struct**

Create `Sources/GroovyBox/Views/FX/MasterAnalogUIState.swift` (this creates the `Views/FX/` directory):

```swift
import Foundation

/// UI state for the master-bus analog sections (tape, transformer,
/// valve, console bus). One field per control; defaults MUST match the
/// engine-side defaults that FXPanel's historical @State vars used, so
/// startup behaviour is unchanged.
struct MasterAnalogUIState: Equatable {
    // Tape
    var tapeBypass = true
    var tapeDrive: Double = 1.5
    var tapeSatA: Double = 0.5
    var tapeSatK: Double = 1.2
    var tapeHeadBump: Double = 3.0
    var tapeWow: Double = 0.003
    var tapeFlutter: Double = 0.001
    var tapeNoise: Double = 0.004
    var tapeMix: Double = 0.85
    var tapeSpeed: Double = 1

    // Transformer
    var xformBypass = true
    var xformDrive: Double = 1.8
    var xformSat: Double = 0.4
    var xformHP: Double = 30
    var xformResonance: Double = 0.05
    var xformHarmonic: Double = 0.3
    var xformFluxLeak: Double = 0.001
    var xformMix: Double = 0.7
    var xformCore: Double = 0

    // Valve
    var valveBypass = true
    var valveDrive: Double = 2.0
    var valveBias: Double = 0.5
    var valveSagAmt: Double = 0.3
    var valveSagAtk: Double = 10
    var valveSagRel: Double = 250
    var valveEven: Double = 0
    var valveOutGain: Double = 0.7
    var valveMix: Double = 0.6
    var valveTube: Double = 0

    // Console Bus
    var busBypass = true
    var busSlew: Double = 0.97
    var busChannels: Double = 32
    var busDrive: Double = 1.06
    var busAsym: Double = 0.08
    var busDensity: Double = 0.005
    var busAirFreq: Double = 14000
    var busAirGain: Double = 1.5
    var busMix: Double = 1.0

    /// Flat params dict consumed by `MasterBusChain` via `onAnalogChanged`.
    /// Key names are the engine-facing contract -- do not rename.
    func toParams() -> [String: Double] {
        [
            "tape_drive": tapeDrive, "tape_sat_a": tapeSatA, "tape_sat_k": tapeSatK,
            "tape_head_bump": tapeHeadBump, "tape_wow": tapeWow,
            "tape_flutter": tapeFlutter, "tape_noise": tapeNoise,
            "tape_mix": tapeMix, "tape_speed": tapeSpeed,
            "tape_bypass": tapeBypass ? 1 : 0,

            "xform_drive": xformDrive, "xform_sat": xformSat, "xform_hp": xformHP,
            "xform_resonance": xformResonance, "xform_harmonic": xformHarmonic,
            "xform_flux_leak": xformFluxLeak, "xform_mix": xformMix,
            "xform_core": xformCore,
            "xform_bypass": xformBypass ? 1 : 0,

            "valve_drive": valveDrive, "valve_bias": valveBias,
            "valve_sag_amt": valveSagAmt, "valve_sag_atk": valveSagAtk,
            "valve_sag_rel": valveSagRel, "valve_even": valveEven,
            "valve_out_gain": valveOutGain, "valve_mix": valveMix,
            "valve_tube": valveTube,
            "valve_bypass": valveBypass ? 1 : 0,

            "bus_slew": busSlew, "bus_channels": busChannels,
            "bus_drive": busDrive, "bus_asym": busAsym,
            "bus_density": busDensity,
            "bus_air_freq": busAirFreq, "bus_air_gain": busAirGain,
            "bus_mix": busMix,
            "bus_bypass": busBypass ? 1 : 0,
        ]
    }
}
```

- [x] **Step 4: Run tests to verify they pass**

Run: `swift test --filter MasterAnalogUIStateTests`
Expected: 3 tests PASS.

- [x] **Step 5: Swap FXPanel onto the struct**

In `Sources/GroovyBox/Views/FXPanel.swift`:

1. Delete the 38 `@State` vars under the `// Tape state`, `// Transformer state`, `// Valve state`, `// Console Bus state` comments. Replace with:

```swift
    // Master analog sections (tape / transformer / valve / console bus).
    @State private var analog = MasterAnalogUIState()
```

2. Replace `pushAnalogState()`'s 30-line dictionary body with:

```swift
    private func pushAnalogState() {
        onAnalogChanged(analog.toParams())
    }
```

3. In `body`, delete the four `.modifier(TapeObserver(...))` / `XformObserver` / `ValveObserver` / `BusObserver` calls and add after the BPM `onChange`:

```swift
            .onChange(of: analog) { pushAnalogState() }
```

4. Delete the `TapeObserver`, `XformObserver`, `ValveObserver`, `BusObserver` structs (the `// MARK: - Analog onChange helpers` block).

5. Mechanical rename inside `tapeSection`, `tapeSpeedMenu`, `xformSection`, `xformCoreMenu`, `valveSection`, `busSection`: every former state var becomes a field of `analog`. Bindings `$tapeDrive` -> `$analog.tapeDrive`, reads `tapeBypass` -> `analog.tapeBypass`, writes `tapeBypass.toggle()` -> `analog.tapeBypass.toggle()`, `$tapeSpeed` -> `$analog.tapeSpeed`, `$xformCore` -> `$analog.xformCore`, etc.

6. Delete the explicit `pushAnalogState()` call from each of the four bypass-pill button actions — `analog.xxxBypass.toggle()` now fires the `onChange(of: analog)` observer, so each button action becomes just the toggle.

- [x] **Step 6: Build and run the full suite**

Run: `swift build && swift test`
Expected: clean build, all tests PASS.

- [x] **Step 7: Manual smoke check**

Run: `swift run`
- Switch the FX panel to MASTER. Enable TAPE; drag DRIVE — audible saturation change.
- Enable VALVE and BUS; toggle each off again — bypass takes effect immediately.
- Verify SPEED and CORE menus still change the sound.

- [x] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Views/FX/MasterAnalogUIState.swift Tests/GroovyBoxTests/MasterAnalogUIStateTests.swift Sources/GroovyBox/Views/FXPanel.swift
git commit -m "refactor: MasterAnalogUIState replaces 38 loose analog @State vars"
```

---

### Task 4: FXControls.swift -- FXPillButton, LabeledMenu, fxBinding, modulationLookup

**Files:**
- Create: `Sources/GroovyBox/Views/FX/FXControls.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

UI components are verified by build + manual smoke, not unit tests (consistent with the existing suite, which tests knob *logic* but not view bodies).

- [x] **Step 1: Create the shared controls file**

Create `Sources/GroovyBox/Views/FX/FXControls.swift`:

```swift
import SwiftUI

/// Pill-style toggle used as the header of every FX section
/// (FILTER / CRUSH / DELAY / TAPE / ...). Shows `label` on `color`
/// when active, muted on `theme.crust` when inactive. Text is
/// hard-coded .black on the active fill -- see UI_GUIDELINES.md.
struct FXPillButton: View {
    let label: String
    let isOn: Bool
    let color: Color
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.mono(.callout, weight: .bold))
                .foregroundStyle(isOn ? .black : Color.secondary.opacity(0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(isOn ? color : theme.crust))
        }
        .buttonStyle(.plain)
    }
}

/// Menu picker with the FX panel's uppercase caption underneath.
/// `options` pairs display text with the Double tag stored in state.
/// Pure state editor: pushes happen via the owner's onChange.
struct LabeledMenu: View {
    let label: String
    @Binding var selection: Double
    let options: [(name: String, tag: Double)]

    var body: some View {
        VStack(spacing: 6) {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.tag) { option in
                    Text(option.name).tag(option.tag)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()

            Text(label)
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineLimit(1)
        }
    }
}

extension PatternView {
    /// Two-way binding into one field of a track's `TrackFXUIState`.
    /// Reads and writes re-resolve the track on every access, so a
    /// section view keeps working when the selected track changes.
    func fxBinding<T>(_ track: String, _ keyPath: WritableKeyPath<TrackFXUIState, T>) -> Binding<T> {
        Binding(
            get: { self.trackFX(track)[keyPath: keyPath] },
            set: { newValue in
                var state = self.trackFX(track)
                state[keyPath: keyPath] = newValue
                self.setTrackFX(track, state)
            }
        )
    }
}

extension SequencerEngine {
    /// `ModulationLookup` closure for KnobView halos: live per-block
    /// offset from `modMonitor` plus a bound flag (any LFO binding on
    /// the target, regardless of depth -- drives the static affordance).
    func modulationLookup(trackIndex: Int, kind: LFOParamKind) -> () -> ModulationLookup? {
        return {
            let target = LFOTarget(trackIndex: trackIndex, kind: kind)
            let bound = self.lfos.contains { lfo in
                lfo.bindings.contains { $0.target == target }
            }
            return ModulationLookup(
                offset: self.modMonitor.read(trackIndex: trackIndex, kind: kind),
                bound: bound
            )
        }
    }
}
```

- [x] **Step 2: Adopt FXPillButton across FXPanel**

Replace the 9 section-header `Button { ... } label: { Text(...).font(.mono(.callout...)).padding... }` blocks. Track sections keep their `.tooltip(...)` by appending it to the `FXPillButton`:

```swift
            FXPillButton(label: "FILTER", isOn: patternView.trackFX(track).filterOn, color: color) {
                var st = patternView.trackFX(track)
                st.filterOn.toggle()
                patternView.setTrackFX(track, st)
            }
            .tooltip("Filter -- click to enable/bypass")
```

Same shape for CRUSH, STUTTER, DELAY (`isOn: active`, action `toggleDelayBypass()`), REVERB (action `toggleReverbBypass()`). Analog sections pass `theme.accent` as `color` and keep their dynamic labels:

```swift
            FXPillButton(label: analog.tapeBypass ? "TAPE OFF" : "TAPE",
                         isOn: !analog.tapeBypass, color: theme.accent) {
                analog.tapeBypass.toggle()
            }
            .tooltip("Tape machine saturation -- click to enable/bypass")
```

(SAT/SAT OFF, VALVE/VALVE OFF, BUS/BUS OFF analogous.)

Do **not** convert the three TRACK/MASTER/BYPASS mode buttons — they use different metrics (subheadline, radius 8, `maxWidth: .infinity`); they stay as-is in `modeAndBypassStack`.

- [x] **Step 3: Adopt LabeledMenu for the eight caption menus**

Replace `chipMenu`, `bandsMenu`, `shiftMenu`, `presetMenu`, `modesMenu`, `tapeSpeedMenu`, `xformCoreMenu`, and the filter TYPE picker. The properties shrink to:

```swift
    private var chipMenu: some View {
        LabeledMenu(label: "CHIP", selection: trackBinding(\.dlChip), options: [
            ("MN3005", 0), ("MN3205", 1), ("SAD1024", 2), ("PT2399", 3),
        ])
    }

    private var bandsMenu: some View {
        LabeledMenu(label: "BANDS", selection: trackBinding(\.dlBands),
                    options: (2...4).map { ("\($0)", Double($0)) })
    }

    private var shiftMenu: some View {
        LabeledMenu(label: "SHIFT", selection: trackBinding(\.dlShift),
                    options: (-24...24).map { ("\($0 > 0 ? "+" : "")\($0) st", Double($0)) })
    }

    private var presetMenu: some View {
        LabeledMenu(label: "PRESET", selection: trackBinding(\.dlPreset), options: [
            ("Unison", 0), ("Fifth", 1), ("Metal", 2), ("Custom", 3),
        ])
    }

    private var modesMenu: some View {
        LabeledMenu(label: "MODES", selection: trackBinding(\.rvModes), options: [
            ("Bell", 0), ("Bar", 1), ("Plate", 2), ("Cymbal", 3), ("Custom", 4),
        ])
    }

    private var tapeSpeedMenu: some View {
        LabeledMenu(label: "SPEED", selection: $analog.tapeSpeed, options: [
            ("7.5", 0), ("15", 1), ("30", 2),
        ])
    }

    private var xformCoreMenu: some View {
        LabeledMenu(label: "CORE", selection: $analog.xformCore, options: [
            ("Neve", 0), ("API", 1), ("Vintage", 2), ("Custom", 3),
        ])
    }
```

Filter TYPE (inline in `filterSection`, replacing the `VStack { Picker ... Text("TYPE") }.frame(width:)`):

```swift
                LabeledMenu(label: "TYPE", selection: trackBinding(\.filterType), options: [
                    ("LP", 0), ("HP", 1), ("BP", 2),
                ])
                .frame(width: KnobView.slotWidth)
```

The `delayTypeChip` / `reverbTypeChip` pickers are *not* converted (no caption text, tooltip on the picker itself, custom last-type logic).

- [x] **Step 4: Switch modulationLookup call sites**

Delete `FXPanel.modulationLookup(for:)` and change its six call sites (FREQ/RES in `filterSection`, RATE/BITS in `crushSection`) to:

```swift
                         modulationLookup: engine.modulationLookup(trackIndex: trackIndex, kind: .filterFreq)
```

(matching `kind` per knob).

- [x] **Step 5: Build, test, smoke**

Run: `swift build && swift test`
Expected: clean build, all tests PASS.

Run: `swift run` — verify section pills toggle, all eight menus select and change audio, knob halos still appear on LFO-bound filter/crush knobs.

- [x] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/FX/FXControls.swift Sources/GroovyBox/Views/FXPanel.swift
git commit -m "refactor: shared FXPillButton + LabeledMenu, fxBinding helper"
```

---

### Task 5: Move FXPanel to Views/FX/ and extract TrackFXSections

**Files:**
- Move: `Sources/GroovyBox/Views/FXPanel.swift` -> `Sources/GroovyBox/Views/FX/FXPanel.swift`
- Create: `Sources/GroovyBox/Views/FX/TrackFXSections.swift`

- [x] **Step 1: Move the file**

```bash
git mv Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/FX/FXPanel.swift
swift build
git commit -m "refactor: move FXPanel into Views/FX/"
```

Expected: clean build (SwiftPM globs sources; no manifest change needed).

- [x] **Step 2: Create the section views**

Create `Sources/GroovyBox/Views/FX/TrackFXSections.swift` with three structs. Bodies move **verbatim** from `FXPanel.filterSection` / `crushSection` / `stutterSection` (plus the `stutterDivisionLabel` and `gcd` helpers), with exactly one mechanical substitution: `trackBinding(\.x)` -> `patternView.fxBinding(track, \.x)`. Shells:

```swift
import SwiftUI

/// Filter section: enable pill + FREQ/RES knobs + TYPE menu.
/// Pure state editor -- engine pushes happen via FXPanel's onChange.
struct FilterSection: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let color: Color
    @Environment(\.theme) private var theme

    var body: some View {
        // moved verbatim from FXPanel.filterSection
    }
}

/// Bit crusher section: enable pill + RATE/BITS knobs.
struct CrushSection: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let color: Color
    @Environment(\.theme) private var theme

    var body: some View {
        // moved verbatim from FXPanel.crushSection
    }
}

/// Stutter section: enable pill + musical-fraction LEN knob.
struct StutterSection: View {
    let track: String
    @Bindable var patternView: PatternView
    let color: Color
    @Environment(\.theme) private var theme

    var body: some View {
        // moved verbatim from FXPanel.stutterSection
    }

    // stutterDivisionLabel(_:) and gcd(_:_:) move here verbatim
}
```

- [x] **Step 3: Use them in FXPanel**

In `fxScrollContent`, replace the three property references:

```swift
        HStack(alignment: .top, spacing: 24) {
            FilterSection(track: track, trackIndex: trackIndex,
                          patternView: patternView, engine: engine, color: color)
            Divider()
            CrushSection(track: track, trackIndex: trackIndex,
                         patternView: patternView, engine: engine, color: color)
            Divider()
            StutterSection(track: track, patternView: patternView, color: color)
```

Delete `filterSection`, `crushSection`, `stutterSection`, `stutterDivisionLabel`, and `gcd` from FXPanel.

- [x] **Step 4: Build, test, smoke**

Run: `swift build && swift test`
Expected: clean build, all tests PASS.

Run: `swift run` — filter/crush/stutter pills and knobs work on both TRACK and MASTER modes; the consolidated `onChange` in the shell still fires because the sections write through `setTrackFX`.

- [x] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/FX/
git commit -m "refactor: extract Filter/Crush/Stutter sections from FXPanel"
```

---

### Task 6: Extract DelaySection

**Files:**
- Create: `Sources/GroovyBox/Views/FX/DelaySection.swift`
- Modify: `Sources/GroovyBox/Views/FX/FXPanel.swift`

- [x] **Step 1: Create DelaySection**

Create `Sources/GroovyBox/Views/FX/DelaySection.swift`. Move from FXPanel **verbatim** (same `trackBinding` -> `patternView.fxBinding(track, ...)` substitution): `delaySection` (becomes `body`), `delayTypeChip`, `toggleDelayBypass`, `setDelayType`, `delayKnobs`, `syncToggle`, `euclidTimeControl`, `bbdTimeControl`, `pitchTimeControl`, `chipMenu`, `bandsMenu`, `shiftMenu`, `presetMenu`. The `lastDelayType` `@State` dictionary moves here too (it is only read/written by delay code):

```swift
import SwiftUI

/// Delay section: enable pill + type chip + per-type knob bank.
/// Pure state editor -- FXPanel's onChange pushes delayParams.
struct DelaySection: View {
    let track: String
    @Bindable var patternView: PatternView
    let color: Color
    @Environment(\.theme) private var theme

    /// Last-active delay type per track, so toggling the pill off and
    /// back on restores the previous type. Transient session state.
    @State private var lastDelayType: [String: Double] = [:]

    var body: some View {
        // moved verbatim from FXPanel.delaySection (keep .fixedSize())
    }

    // delayTypeChip, toggleDelayBypass, setDelayType, delayKnobs,
    // syncToggle, euclidTimeControl, bbdTimeControl, pitchTimeControl,
    // chipMenu, bandsMenu, shiftMenu, presetMenu move here verbatim
}
```

- [x] **Step 2: Use it in FXPanel**

In `fxScrollContent`, replace `delaySection` with:

```swift
            if !showMaster {
                Divider()
                DelaySection(track: track, patternView: patternView, color: color)
            }
```

Delete the moved members from FXPanel (including `lastDelayType`).

- [x] **Step 3: Build, test, smoke**

Run: `swift build && swift test` — all PASS.
Run: `swift run` — enable delay, cycle all five types, verify each knob bank renders and drives audio; toggle pill off/on restores last type; SYNC toggles still switch the TIME knob.

- [x] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/FX/
git commit -m "refactor: extract DelaySection from FXPanel"
```

---

### Task 7: Extract ReverbSection

**Files:**
- Create: `Sources/GroovyBox/Views/FX/ReverbSection.swift`
- Modify: `Sources/GroovyBox/Views/FX/FXPanel.swift`

- [x] **Step 1: Create ReverbSection**

Same pattern as Task 6. Move verbatim: `reverbSection` (becomes `body`), `reverbTypeChip`, `toggleReverbBypass`, `setReverbType`, `reverbKnobs`, `modesMenu`, plus the `lastReverbType` `@State` dictionary.

```swift
import SwiftUI

/// Reverb section: enable pill + type chip + per-type knob bank.
/// Pure state editor -- FXPanel's onChange pushes reverbParams.
struct ReverbSection: View {
    let track: String
    @Bindable var patternView: PatternView
    let color: Color
    @Environment(\.theme) private var theme

    /// Last-active reverb type per track (same restore-on-retoggle
    /// behaviour as DelaySection). Transient session state.
    @State private var lastReverbType: [String: Double] = [:]

    var body: some View {
        // moved verbatim from FXPanel.reverbSection (keep .fixedSize())
    }

    // reverbTypeChip, toggleReverbBypass, setReverbType, reverbKnobs,
    // modesMenu move here verbatim
}
```

- [x] **Step 2: Use it in FXPanel**

```swift
            if !showMaster {
                Divider()
                ReverbSection(track: track, patternView: patternView, color: color)
            }
```

Delete the moved members from FXPanel.

- [x] **Step 3: Build, test, smoke**

Run: `swift build && swift test` — all PASS.
Run: `swift run` — cycle all six reverb types; MODES menu works on Modal; pill off/on restores last type.

- [x] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/FX/
git commit -m "refactor: extract ReverbSection from FXPanel"
```

---

### Task 8: Extract AnalogSections

**Files:**
- Create: `Sources/GroovyBox/Views/FX/AnalogSections.swift`
- Modify: `Sources/GroovyBox/Views/FX/FXPanel.swift`

- [x] **Step 1: Create the four analog section views**

Move `tapeSection`/`tapeSpeedMenu`, `xformSection`/`xformCoreMenu`, `valveSection`, `busSection` verbatim into four structs, each taking the shared state as a binding:

```swift
import SwiftUI

/// Tape machine section (master bus). Edits MasterAnalogUIState;
/// FXPanel's onChange(of: analog) pushes toParams() to the engine.
struct TapeSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme

    var body: some View {
        // moved verbatim from FXPanel.tapeSection (keep .fixedSize());
        // $analog.tapeDrive etc. already in place from Task 3
    }

    // tapeSpeedMenu moves here verbatim
}

/// Transformer saturation section (master bus).
struct XformSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme
    var body: some View { /* moved verbatim from FXPanel.xformSection */ }
    // xformCoreMenu moves here verbatim
}

/// Valve amplifier section (master bus).
struct ValveSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme
    var body: some View { /* moved verbatim from FXPanel.valveSection */ }
}

/// Console bus section (master bus).
struct BusSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme
    var body: some View { /* moved verbatim from FXPanel.busSection */ }
}
```

- [x] **Step 2: Use them in FXPanel**

In `fxScrollContent`'s `showMaster` branch:

```swift
            if showMaster {
                Divider()
                DynamicsPanel(
                    chain: masterBusChain,
                    defaultLimiterCeiling: Double(Preferences.shared.safetyClipCeiling),
                    onChanged: onDynamicsChanged)
                Divider()
                TapeSection(analog: $analog)
                Divider()
                XformSection(analog: $analog)
                Divider()
                ValveSection(analog: $analog)
                Divider()
                BusSection(analog: $analog)
            }
```

Delete the moved members from FXPanel. After this step FXPanel should contain only: properties/callbacks, `showMaster`/`masterBypass`/`analog` state, `trackBinding` (delete it if nothing in the shell still uses it), `body` with the three `onChange` handlers, `panelContent`, `modeAndBypassStack`, `fxScrollContent`, and `pushState`/`pushDelayState`/`pushReverbState`/`pushAnalogState`. Roughly 200 lines.

- [x] **Step 3: Build, test, smoke**

Run: `swift build && swift test` — all PASS.
Run: `swift run` — full pass over MASTER mode: dynamics, tape, sat, valve, bus all render and drive audio; BYPASS mode button still zeroes master FX and restores on untoggle.

- [x] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/FX/
git commit -m "refactor: extract analog master sections from FXPanel"
```

---

### Task 9: Docs sync and final verification

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `docs/plans/2026-06-10-fxpanel-refactor-plan.md` (check off tasks)

- [x] **Step 1: Document the new conventions**

In `docs/UI_GUIDELINES.md`, add to the control-patterns section (match the doc's existing heading style):

- `FXPillButton` — standard section-header enable/bypass pill for FX sections; active fill is the track color (track FX) or `theme.accent` (master FX); active text is hard-coded `.black`.
- `LabeledMenu` — menu picker with uppercase mono caption below; takes `[(name, tag)]` with `Double` tags; pure state editor, pushes via owner `onChange`.
- New layout convention: FX panel views live under `Views/FX/`; section views are pure state editors — engine pushes happen only in `FXPanel` via equality-gated `onChange` on `TrackFXUIState` / `MasterAnalogUIState`.

- [x] **Step 2: Final verification**

Run: `swift build && swift test`
Expected: clean build, full suite PASS.

Run: `wc -l Sources/GroovyBox/Views/FX/*.swift`
Expected: no file over ~600 lines; FXPanel.swift around 200.

- [x] **Step 3: Commit**

```bash
git add docs/UI_GUIDELINES.md docs/plans/2026-06-10-fxpanel-refactor-plan.md
git commit -m "docs: FX panel control conventions after Views/FX split"
```

- [ ] **Step 4: Finish the branch**

Use superpowers:finishing-a-development-branch — squash-merge to `main`, push to `origin` (never upstream).
