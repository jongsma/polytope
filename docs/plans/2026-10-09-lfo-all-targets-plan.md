# LFO destinations: all track FX and mix -- implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every track FX knob, plus track gain, pan and pan spread, can be bound to any of the 4 LFOs. Modulation sounds continuous, every bindable knob shows the live halo and range band, and every target can be reached by clicking the knob in assign mode or from a grouped picker. While assigning, controls that cannot take an LFO are dimmed and blocked, and a knob the assigning LFO already drives shows an "LFO n" tag.

**Architecture:**
- A new `ModTarget` enum replaces `LFOParamKind` and carries per-target metadata: group, behaviour, and the knob range and curve per delay or reverb type.
- The render callback accumulates LFO offsets into a pre-allocated `ModOffsetTable`: one `Double` per track per target, in knob space. Each effect reads its offsets through a typed, allocation-free `applyModulation` hook before `process`.
- Mix targets are applied as a one-block linear ramp inside voice render.
- Delay-line length targets glide through a per-line slew limiter with fractional reads, so time and size sweeps bend pitch instead of clicking.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Accelerate. Tests use Swift Testing (`import Testing`, `@Test`, `#expect`).

**Spec:** `docs/plans/2026-10-09-lfo-all-targets-design.md`

## Global Constraints

- Pure Swift, no external dependencies, macOS 14+, Swift 6 strict concurrency (the package must build warning-clean, as it does today).
- **Audio thread:** inside the render callback, and in anything it calls (`FXProcessor.process`, `applyModulation`, `process`, `renderVoices`), nothing may:
  - allocate (no array or dictionary creation, no `append`, no `map`, no class instantiation, no string work);
  - lock;
  - bridge to Objective-C.
- When every offset an effect reads is 0 and its slews have settled, its output must be bit-identical to the pre-change code.
- Persisted raw values `filterFreq`, `filterRes`, `crushRate`, `crushBits` must not change. A saved binding whose target raw value is unknown drops only that binding, never the preset.
- Offsets are bipolar, in normalised knob space (0...1 of the control's travel through `ParamCurve`). Effective value = `denormalise(clamp(normalise(base) + offset))`.
- No emojis in code, comments, docs or commit messages. Commit prefixes are `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, and the first line stays under 70 characters.
- **Naming:** user-facing strings say "Polytope", code says "GroovyBox". Do not touch the bundle id, the session folder or the `.groovy` extension.
- **UI:**
  - Use `GroovyTheme.mono()` / `.font(.mono(...))` for fonts and theme tokens for colours.
  - Text on bright track-colour pills is `.black`.
  - Follow `docs/UI_GUIDELINES.md`.
- **New files:** `swift build` picks them up automatically. After adding files under `Sources/`, also run `xcodegen generate` and commit the regenerated `GroovyBox.xcodeproj`.
- **Tests:** run with `swift test` (full) or `swift test --filter <Suite>`. The full suite has 698 passing tests before this plan starts.
- **Every commit message ends with:**
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q
  ```

## Rulings on the spec (made while planning; recorded in the spec in Task 9)

1. **Ranges are per type, not the union.** `ModTarget.knob(delayType:reverbType:)` returns the range and curve of the knob that actually shows for that type. The union ranges in `clampedToUIRanges()` stay the decode clamp. The spec's "one source of truth" becomes: the FX knob views read their range and curve from `ModTarget` (Task 9), so the knob, halo and audio always agree.
2. **`dlFeedback` is not a Waveguide target.** Waveguide has no FDBK knob, and `dl_feedback` is unused there.
3. **Classification changes:**
   - Line length (it changes delay-line lengths): `dlSpread` (Per-Band), `rvTension` (Spring).
   - Continuous (neither moves a read position; Hann-windowed grains and grain-spawn ranges are click-free): `dlGrain` (Pitch-Shift), `rvSize` (Granular).
4. **Synced divisions land with `dlTime`** (Task 5), not with Per-Band/Waveguide. The same code path computes the effective time either way.
5. **Picker-only targets:** `dlShift` is a menu, not a knob, so it is reachable from the picker only, with no halo. The mixer window's fader, pan dial and spread indicator get the green assign ring but no halo. The halo stays a `KnobView` feature, and the editor's LEVEL knob does get one.
6. **LFO pass moves to the top of the callback**, before the step scan. The spec says the order is unchanged and assumed it already ran first, but today it runs after voice render. Mix targets need the offsets before voice render. The FX-only audio is unaffected.
7. **Slew limit:** a read position moves at most 0.5 samples per sample (`SlewedLength.maxStepPerSample = 0.5`), which bounds the pitch bend to between -1 octave and +7 semitones. This is the concrete form of the spec's "+/-1 octave per 100 ms".
8. **Export stays unmodulated.** `AudioExporter.renderWithFX` never ran LFOs, so it is unchanged here. This is noted in TODO.md (Task 9).

## Review Focus

These are the failure modes most likely to bite a user that the spec implies but no task's tests cover by default. Each has a test pinned in the owning task.

1. **A preset from a newer build** with an unknown target raw value loads, keeps the other bindings, and does not throw. Task 1: `unknownTargetDropsOnlyThatBinding`.
2. **Removing the last binding mid-sweep** does not click: the slew and the mix ramp glide back to base. Task 3: `mixRampReturnsToRest`. Task 5: `slewReturnsToBaseAfterModulationStops`.
3. **Delay type switched while a binding exists** for a parameter of the old type: no crash, the binding is kept, and the new effect ignores the offset it does not read. Task 5: `bindingSurvivesTypeSwitch`.
4. **Full-depth modulation stacked from 4 LFOs** (offset sum up to +/-4): values clamp to the knob range, and the output stays finite and bounded. Every effect task: a stress test at offset +/-4.
5. **Stutter length modulated on a track with stutter off** stays silent-path and allocation-free. When the auto-enable turns stutter on, the loop length follows the LFO. Task 2: `stutterLenModulation`.

---

### Task 1: `ModTarget` model, knob table, lossy binding decode

**Files:**
- Create: `Sources/GroovyBox/Models/ModTarget.swift`
- Modify: `Sources/GroovyBox/DSP/LFO.swift` (remove the `LFOParamKind` enum and its `rawIndex` extension, add a typealias, retype `LFOTarget.kind`)
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (lossy `LFOPersistedConfig.bindings` decode)
- Modify: `Sources/GroovyBox/Models/ModulationMonitorState.swift:53-63` (use `kind.index` instead of `kind.rawIndex`, still 4 slots per track for now; Task 2 grows it)
- Modify: `Tests/GroovyBoxTests/LFOTests.swift:92-96` (the "exactly 4 targets" test is replaced)
- Test: `Tests/GroovyBoxTests/ModTargetTests.swift`

**Interfaces:**
- Produces:
  - `enum ModTarget: String, CaseIterable, Codable, Sendable` with 46 cases.
  - `static let count = 46`.
  - `var index: Int` (0..<46; the first four are 0, 1, 2, 3).
  - `var displayName: String`, `var group: ModTarget.Group`, `var behaviour: ModTarget.Behaviour`.
  - `func knob(delayType: Int = 0, reverbType: Int = 0) -> ModKnob?`.
  - `func modulated(_ base: Double, by offset: Double, delayType: Int = 0, reverbType: Int = 0) -> Double`.
  - `func isActive(in fx: TrackFXUIState) -> Bool`.
  - `static let implemented: Set<ModTarget>` and `var isImplemented: Bool`.
  - `struct ModKnob { let range: ClosedRange<Double>; let curve: Double }`.
  - `enum Group: String, CaseIterable { filter, crush, stutter, delay, reverb, mix }` with `displayName`.
  - `enum Behaviour { continuous, lineLength, stepped }`.
  - `static let delayTypeNames: [String]` and `static let reverbTypeNames: [String]`.
  - `typealias LFOParamKind = ModTarget`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/ModTargetTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("ModTarget")
struct ModTargetTests {

    @Test("count literal matches allCases")
    func countMatches() {
        #expect(ModTarget.count == ModTarget.allCases.count)
    }

    @Test("index is the allCases position: contiguous and unique")
    func indexContiguous() {
        for (i, t) in ModTarget.allCases.enumerated() {
            #expect(t.index == i, "\(t) has index \(t.index), expected \(i)")
        }
    }

    @Test("legacy four keep raw values and indices 0...3")
    func legacyStable() {
        #expect(ModTarget.filterFreq.rawValue == "filterFreq" && ModTarget.filterFreq.index == 0)
        #expect(ModTarget.filterRes.rawValue == "filterRes" && ModTarget.filterRes.index == 1)
        #expect(ModTarget.crushRate.rawValue == "crushRate" && ModTarget.crushRate.index == 2)
        #expect(ModTarget.crushBits.rawValue == "crushBits" && ModTarget.crushBits.index == 3)
    }

    @Test("every target has a knob in at least one type")
    func everyTargetReachable() {
        for t in ModTarget.allCases {
            var found = false
            for d in 0...5 { if t.knob(delayType: d) != nil { found = true } }
            for r in 0...6 { if t.knob(reverbType: r) != nil { found = true } }
            #expect(found, "\(t) has no knob in any type")
        }
    }

    @Test("per-type ranges match the FX panel knobs")
    func perTypeRanges() {
        #expect(ModTarget.dlTime.knob(delayType: 1) == ModKnob(10...250))
        #expect(ModTarget.dlTime.knob(delayType: 2) == ModKnob(10...1365, curve: 2))
        #expect(ModTarget.dlTime.knob(delayType: 4) == ModKnob(10...2000, curve: 2))
        #expect(ModTarget.dlTime.knob(delayType: 3) == nil)
        #expect(ModTarget.dlFeedback.knob(delayType: 3) == ModKnob(0...0.85))
        #expect(ModTarget.dlFeedback.knob(delayType: 5) == nil)
        #expect(ModTarget.rvSize.knob(reverbType: 1) == ModKnob(0.1...3))
        #expect(ModTarget.rvSize.knob(reverbType: 6) == nil)
        #expect(ModTarget.rvTone.knob(reverbType: 2) == ModKnob(0...1))
        #expect(ModTarget.rvTone.knob(reverbType: 6) == ModKnob(20...4000, curve: 2))
        #expect(ModTarget.gain.knob() == ModKnob(0...1.5))
    }

    @Test("every per-type range lies inside the decode clamp range")
    func rangesInsideClamp() {
        // A knob range wider than clampedToUIRanges would let modulation
        // reach values a saved file can never hold.
        var maxed = TrackFXUIState()
        var mined = TrackFXUIState()
        for path in TrackFXUIState.delayGroupDoubles + TrackFXUIState.reverbGroupDoubles
            + TrackFXUIState.fxGroupDoubles {
            maxed[keyPath: path] = 1e9
            mined[keyPath: path] = -1e9
        }
        let hi = maxed.clampedToUIRanges(), lo = mined.clampedToUIRanges()
        let fields: [(ModTarget, WritableKeyPath<TrackFXUIState, Double>)] = [
            (.dlTime, \.dlTime), (.dlFeedback, \.dlFeedback), (.dlFilter, \.dlFilter),
            (.rvSize, \.rvSize), (.rvDecay, \.rvDecay), (.rvTone, \.rvTone),
        ]
        for (t, path) in fields {
            for d in 0...5 { if let k = t.knob(delayType: d) {
                #expect(k.range.lowerBound >= lo[keyPath: path] && k.range.upperBound <= hi[keyPath: path], "\(t) type \(d)")
            } }
            for r in 0...6 { if let k = t.knob(reverbType: r) {
                #expect(k.range.lowerBound >= lo[keyPath: path] && k.range.upperBound <= hi[keyPath: path], "\(t) rv \(r)")
            } }
        }
    }

    @Test("modulated: zero offset returns base unchanged, bit for bit")
    func zeroOffsetIdentity() {
        #expect(ModTarget.filterFreq.modulated(1234.5678, by: 0) == 1234.5678)
        #expect(ModTarget.dlTime.modulated(77.7, by: 0, delayType: 1) == 77.7)
    }

    @Test("modulated: offset moves in knob space and clamps")
    func offsetMovesAndClamps() {
        // filterRes 0.5...20 linear: base at 0.5 of travel = 10.25
        let mid = 0.5 + 0.5 * 19.5
        #expect(abs(ModTarget.filterRes.modulated(mid, by: 0.25) - (0.5 + 0.75 * 19.5)) < 1e-9)
        #expect(ModTarget.filterRes.modulated(mid, by: 4) == 20)
        #expect(ModTarget.filterRes.modulated(mid, by: -4) == 0.5)
    }

    @Test("modulated: stepped targets round")
    func steppedRounds() {
        let v = ModTarget.crushBits.modulated(8, by: 0.03)  // 8 + 0.45 -> 8
        #expect(v == v.rounded())
    }

    @Test("modulated: target without a knob for the type returns base")
    func inactiveTypeReturnsBase() {
        #expect(ModTarget.dlTime.modulated(100, by: 0.5, delayType: 3) == 100)
    }

    @Test("legacy FX modulation math is reproduced exactly")
    func legacyMathIdentical() {
        // Old FXProcessor filterFreq path, inlined:
        let base = 1000.0, off = 0.3
        let baseLinear = (base - 20) / (20000 - 20)
        let baseNorm = baseLinear > 0 ? pow(baseLinear, 0.5) : 0
        let modNorm = max(0, min(1, baseNorm + off))
        let old = 20 + pow(modNorm, 2.0) * (20000 - 20)
        #expect(ModTarget.filterFreq.modulated(base, by: off) == old)
    }

    @Test("isActive: delay time follows type and sync")
    func isActiveDelay() {
        var fx = TrackFXUIState()
        fx.delayType = 2
        #expect(ModTarget.dlTime.isActive(in: fx))
        #expect(!ModTarget.dlDivBBD.isActive(in: fx))
        fx.dlSyncBBD = true
        #expect(!ModTarget.dlTime.isActive(in: fx))
        #expect(ModTarget.dlDivBBD.isActive(in: fx))
        #expect(!ModTarget.dlDecay.isActive(in: fx))  // Euclidean only
        #expect(ModTarget.filterFreq.isActive(in: fx))  // filter always (auto-enable)
    }

    @Test("legacy binding JSON decodes")
    func legacyBindingDecodes() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":1,"kind":"crushBits"},"depth":0.4}"#
        let b = try JSONDecoder().decode(LFOBinding.self, from: Data(json.utf8))
        #expect(b.target.kind == .crushBits)
    }

    @Test("every target round-trips through LFOBinding Codable")
    func allTargetsRoundTrip() throws {
        for t in ModTarget.allCases {
            let b = LFOBinding(target: LFOTarget(trackIndex: 3, kind: t), depth: 0.7)
            let back = try JSONDecoder().decode(LFOBinding.self, from: JSONEncoder().encode(b))
            #expect(back.target == b.target)
        }
    }

    @Test("unknown target raw value drops only that binding")
    func unknownTargetDropsOnlyThatBinding() throws {
        let json = #"""
        {"enabled":true,"rateHz":1,"shape":"sine","bindings":[
          {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":0,"kind":"filterFreq"},"depth":0.5},
          {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":0,"kind":"fromTheFuture"},"depth":0.5},
          {"id":"8F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":2,"kind":"dlMix"},"depth":0.3}
        ]}
        """#
        let cfg = try JSONDecoder().decode(LFOPersistedConfig.self, from: Data(json.utf8))
        #expect(cfg.bindings.map(\.target.kind) == [.filterFreq, .dlMix])
    }
}
```

In `Tests/GroovyBoxTests/LFOTests.swift`, replace the `paramKindCoverage` test (lines 92-96) with:

```swift
    @Test("LFOParamKind is ModTarget and keeps the legacy four")
    func paramKindCoverage() {
        #expect(LFOParamKind.self == ModTarget.self)
        #expect(Set([LFOParamKind.filterFreq, .filterRes, .crushRate, .crushBits]).count == 4)
    }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `swift test --filter ModTargetTests`
Expected: compile failure, `cannot find 'ModTarget' in scope`.

- [ ] **Step 3: Implement `ModTarget`**

Create `Sources/GroovyBox/Models/ModTarget.swift`:

```swift
import Foundation

/// Knob range and curve of one modulatable control, as the FX panel
/// draws it. Offsets live in this knob's normalised space.
struct ModKnob: Equatable, Sendable {
    let range: ClosedRange<Double>
    let curve: Double

    init(_ range: ClosedRange<Double>, curve: Double = 1) {
        self.range = range
        self.curve = curve
    }
}

/// One LFO-modulatable parameter of a track: a track FX knob or a mix
/// control. Raw values are persisted in presets (`LFOBinding.target.kind`),
/// so never rename one. The first four cases predate this type (they were
/// `LFOParamKind`) and keep their raw values and indices 0...3.
///
/// Audio-thread safe: `index`, `knob(...)` and `modulated(...)` are pure
/// switches and arithmetic, with no allocation.
enum ModTarget: String, CaseIterable, Codable, Sendable {
    // Filter / crush (legacy; order and raw values fixed)
    case filterFreq, filterRes, crushRate, crushBits
    // Stutter
    case stutterLen
    // Delay
    case dlMix, dlFeedback, dlTime, dlDivEuclid, dlDivBBD, dlDivPitch
    case dlDecay, dlFilter, dlDrive, dlTone, dlLfoRate, dlLfoDepth
    case dlBase, dlSpread, dlTilt, dlShift, dlGrain
    case dlFreq, dlLoss, dlImpedance
    // Reverb
    case rvMix, rvDecay, rvSize, rvPredelay, rvDamping, rvDiffusion
    case rvLowCut, rvHighCut, rvMod, rvDensity, rvGrain, rvPitch, rvSpread
    case rvDrive, rvInharm, rvTone, rvTension, rvBounce
    // Mix
    case gain, pan, panSpread

    /// Literal so it is a compile-time constant (no lazy global init on
    /// the audio thread). `ModTargetTests.countMatches` pins it.
    static let count = 46

    enum Group: String, CaseIterable, Sendable {
        case filter, crush, stutter, delay, reverb, mix

        var displayName: String {
            switch self {
            case .filter:  return "Filter"
            case .crush:   return "Crush"
            case .stutter: return "Stutter"
            case .delay:   return "Delay"
            case .reverb:  return "Reverb"
            case .mix:     return "Mix"
            }
        }
    }

    /// How the audio path applies an offset. `lineLength` targets move a
    /// delay-line read position and must glide (slew + fractional read).
    enum Behaviour: Sendable {
        case continuous, lineLength, stepped
    }

    /// Display names of `TrackFXUIState.delayType` / `reverbType` values,
    /// index = type (0 = off). Used by the grouped picker.
    static let delayTypeNames = ["Off", "Euclidean", "BBD", "Per-Band", "Pitch-Shift", "Waveguide"]
    static let reverbTypeNames = ["Off", "FDN", "Spring", "Diffusion", "Granular", "Plate", "Modal"]

    /// Targets whose audio path is wired. The picker hides the rest.
    /// Each implementation slice adds its targets here.
    static let implemented: Set<ModTarget> = [
        .filterFreq, .filterRes, .crushRate, .crushBits, .stutterLen,
        .gain, .pan, .panSpread,
    ]

    var isImplemented: Bool { Self.implemented.contains(self) }

    /// Position in `allCases`; slot index into `ModOffsetTable`.
    var index: Int {
        switch self {
        case .filterFreq: return 0
        case .filterRes: return 1
        case .crushRate: return 2
        case .crushBits: return 3
        case .stutterLen: return 4
        case .dlMix: return 5
        case .dlFeedback: return 6
        case .dlTime: return 7
        case .dlDivEuclid: return 8
        case .dlDivBBD: return 9
        case .dlDivPitch: return 10
        case .dlDecay: return 11
        case .dlFilter: return 12
        case .dlDrive: return 13
        case .dlTone: return 14
        case .dlLfoRate: return 15
        case .dlLfoDepth: return 16
        case .dlBase: return 17
        case .dlSpread: return 18
        case .dlTilt: return 19
        case .dlShift: return 20
        case .dlGrain: return 21
        case .dlFreq: return 22
        case .dlLoss: return 23
        case .dlImpedance: return 24
        case .rvMix: return 25
        case .rvDecay: return 26
        case .rvSize: return 27
        case .rvPredelay: return 28
        case .rvDamping: return 29
        case .rvDiffusion: return 30
        case .rvLowCut: return 31
        case .rvHighCut: return 32
        case .rvMod: return 33
        case .rvDensity: return 34
        case .rvGrain: return 35
        case .rvPitch: return 36
        case .rvSpread: return 37
        case .rvDrive: return 38
        case .rvInharm: return 39
        case .rvTone: return 40
        case .rvTension: return 41
        case .rvBounce: return 42
        case .gain: return 43
        case .pan: return 44
        case .panSpread: return 45
        }
    }

    var group: Group {
        switch self {
        case .filterFreq, .filterRes: return .filter
        case .crushRate, .crushBits: return .crush
        case .stutterLen: return .stutter
        case .gain, .pan, .panSpread: return .mix
        case .dlMix, .dlFeedback, .dlTime, .dlDivEuclid, .dlDivBBD, .dlDivPitch,
             .dlDecay, .dlFilter, .dlDrive, .dlTone, .dlLfoRate, .dlLfoDepth,
             .dlBase, .dlSpread, .dlTilt, .dlShift, .dlGrain,
             .dlFreq, .dlLoss, .dlImpedance:
            return .delay
        default:
            return .reverb
        }
    }

    var behaviour: Behaviour {
        switch self {
        case .crushRate, .crushBits, .stutterLen,
             .dlDivEuclid, .dlDivBBD, .dlDivPitch, .dlShift, .rvPitch:
            return .stepped
        case .dlTime, .dlBase, .dlSpread, .dlFreq, .rvSize, .rvPredelay, .rvTension:
            // rvSize is line-length for Diffusion / FDN / Plate; Granular
            // treats it as a spawn range (continuous), see GranularReverb.
            return .lineLength
        default:
            return .continuous
        }
    }

    var displayName: String {
        switch self {
        case .filterFreq: return "Filter freq"
        case .filterRes: return "Filter Q"
        case .crushRate: return "Crush rate"
        case .crushBits: return "Crush bits"
        case .stutterLen: return "Stutter length"
        case .dlMix: return "Delay mix"
        case .dlFeedback: return "Delay feedback"
        case .dlTime: return "Delay time"
        case .dlDivEuclid, .dlDivBBD, .dlDivPitch: return "Delay time (sync)"
        case .dlDecay: return "Delay decay"
        case .dlFilter: return "Delay filter"
        case .dlDrive: return "Delay drive"
        case .dlTone: return "Delay tone"
        case .dlLfoRate: return "Delay LFO rate"
        case .dlLfoDepth: return "Delay LFO depth"
        case .dlBase: return "Delay base"
        case .dlSpread: return "Delay spread"
        case .dlTilt: return "Delay tilt"
        case .dlShift: return "Delay shift"
        case .dlGrain: return "Delay grain"
        case .dlFreq: return "Delay freq"
        case .dlLoss: return "Delay decay"
        case .dlImpedance: return "Delay impedance"
        case .rvMix: return "Reverb mix"
        case .rvDecay: return "Reverb decay"
        case .rvSize: return "Reverb size"
        case .rvPredelay: return "Reverb predelay"
        case .rvDamping: return "Reverb damping"
        case .rvDiffusion: return "Reverb diffusion"
        case .rvLowCut: return "Reverb low cut"
        case .rvHighCut: return "Reverb high cut"
        case .rvMod: return "Reverb mod"
        case .rvDensity: return "Reverb density"
        case .rvGrain: return "Reverb grain"
        case .rvPitch: return "Reverb pitch"
        case .rvSpread: return "Reverb spread"
        case .rvDrive: return "Reverb drive"
        case .rvInharm: return "Reverb inharmonicity"
        case .rvTone: return "Reverb tone"
        case .rvTension: return "Reverb tension"
        case .rvBounce: return "Reverb bounce"
        case .gain: return "Level"
        case .pan: return "Pan"
        case .panSpread: return "Pan spread"
        }
    }

    /// The knob this target offsets for the given delay / reverb type, or
    /// nil when that type has no such control. Filter, crush, stutter and
    /// mix targets ignore the types. Values copied from DelaySection,
    /// ReverbSection, TrackFXSections, SoundEditor (LEVEL) and the mixer.
    func knob(delayType: Int = 0, reverbType: Int = 0) -> ModKnob? {
        let divs = 0...Double(DelayDivision.all.count - 1)
        switch self {
        case .filterFreq: return ModKnob(20...20000, curve: 2)
        case .filterRes: return ModKnob(0.5...20)
        case .crushRate: return ModKnob(1...44)
        case .crushBits: return ModKnob(1...16)
        case .stutterLen: return ModKnob(1...16)
        case .gain: return ModKnob(0...1.5)
        case .pan: return ModKnob(-1...1)
        case .panSpread: return ModKnob(0...1)

        case .dlMix: return (1...5).contains(delayType) ? ModKnob(0...1) : nil
        case .dlFeedback:
            switch delayType {
            case 1, 2: return ModKnob(0...0.9)
            case 3, 4: return ModKnob(0...0.85)
            default: return nil
            }
        case .dlTime:
            switch delayType {
            case 1: return ModKnob(10...250)
            case 2: return ModKnob(10...1365, curve: 2)
            case 4: return ModKnob(10...2000, curve: 2)
            default: return nil
            }
        case .dlDivEuclid: return delayType == 1 ? ModKnob(divs) : nil
        case .dlDivBBD: return delayType == 2 ? ModKnob(divs) : nil
        case .dlDivPitch: return delayType == 4 ? ModKnob(divs) : nil
        case .dlDecay: return delayType == 1 ? ModKnob(0.3...1) : nil
        case .dlFilter:
            switch delayType {
            case 1, 3: return ModKnob(500...18000, curve: 2)
            case 4: return ModKnob(1000...20000, curve: 2)
            default: return nil
            }
        case .dlDrive: return (delayType == 2 || delayType == 5) ? ModKnob(0.5...3) : nil
        case .dlTone: return delayType == 2 ? ModKnob(0...1) : nil
        case .dlLfoRate: return delayType == 2 ? ModKnob(0...10) : nil
        case .dlLfoDepth: return delayType == 2 ? ModKnob(0...0.5) : nil
        case .dlBase: return delayType == 3 ? ModKnob(10...1000, curve: 2) : nil
        case .dlSpread: return delayType == 3 ? ModKnob(0...500) : nil
        case .dlTilt: return delayType == 3 ? ModKnob(0.5...1.5) : nil
        case .dlShift: return delayType == 4 ? ModKnob(-24...24) : nil
        case .dlGrain: return delayType == 4 ? ModKnob(20...120) : nil
        case .dlFreq: return delayType == 5 ? ModKnob(40...2000, curve: 2) : nil
        case .dlLoss: return delayType == 5 ? ModKnob(0.8...0.9999) : nil
        case .dlImpedance: return delayType == 5 ? ModKnob(1...4) : nil

        case .rvMix: return (1...6).contains(reverbType) ? ModKnob(0...1) : nil
        case .rvDecay:
            switch reverbType {
            case 1: return ModKnob(0.1...20, curve: 2)
            case 2: return ModKnob(0.5...8, curve: 2)
            case 3: return ModKnob(0.3...8, curve: 2)
            case 4: return ModKnob(0.5...10, curve: 2)
            case 5, 6: return ModKnob(0.3...10, curve: 2)
            default: return nil
            }
        case .rvSize:
            switch reverbType {
            case 1: return ModKnob(0.1...3)
            case 3: return ModKnob(0.2...2)
            case 4: return ModKnob(0.1...4)
            case 5: return ModKnob(0.3...2)
            default: return nil
            }
        case .rvPredelay: return reverbType == 1 ? ModKnob(0...100) : nil
        case .rvDamping:
            let has = reverbType == 1 || reverbType == 2 || reverbType == 3
                || reverbType == 5 || reverbType == 6
            return has ? ModKnob(0...1) : nil
        case .rvDiffusion:
            return (reverbType == 1 || reverbType == 3 || reverbType == 5) ? ModKnob(0...1) : nil
        case .rvLowCut:
            return (reverbType == 1 || reverbType == 3 || reverbType == 5)
                ? ModKnob(20...500, curve: 2) : nil
        case .rvHighCut: return (reverbType == 1 || reverbType == 3) ? ModKnob(1000...20000, curve: 2) : nil
        case .rvMod: return (reverbType == 3 || reverbType == 5) ? ModKnob(0...1) : nil
        case .rvDensity: return reverbType == 4 ? ModKnob(0...1) : nil
        case .rvGrain: return reverbType == 4 ? ModKnob(20...500) : nil
        case .rvPitch: return reverbType == 4 ? ModKnob(-12...12) : nil
        case .rvSpread: return reverbType == 4 ? ModKnob(0...1) : nil
        case .rvDrive: return (reverbType == 2 || reverbType == 6) ? ModKnob(0.5...3) : nil
        case .rvInharm: return reverbType == 6 ? ModKnob(0...1) : nil
        case .rvTone:
            switch reverbType {
            case 2: return ModKnob(0...1)
            case 6: return ModKnob(20...4000, curve: 2)
            default: return nil
            }
        case .rvTension: return reverbType == 2 ? ModKnob(0...1) : nil
        case .rvBounce: return reverbType == 2 ? ModKnob(0...1) : nil
        }
    }

    /// `base` moved by `offset` in this knob's normalised space, clamped
    /// to the knob range, rounded for stepped targets. Returns `base`
    /// unchanged (bit for bit) when `offset == 0` or the type has no knob.
    /// Audio-thread safe.
    @inline(__always)
    func modulated(_ base: Double, by offset: Double,
                   delayType: Int = 0, reverbType: Int = 0) -> Double {
        guard offset != 0, let k = knob(delayType: delayType, reverbType: reverbType) else {
            return base
        }
        let n = ParamCurve.normalise(base, range: k.range, curve: k.curve)
        let v = ParamCurve.denormalise(n + offset, range: k.range, curve: k.curve)
        return behaviour == .stepped ? v.rounded() : v
    }

    /// True when this target is audible for the track's current FX setup.
    /// Filter / crush / stutter count as active even when bypassed (binding
    /// auto-enables them); delay / reverb targets need the matching type,
    /// and the time knobs follow the type's SYNC toggle.
    func isActive(in fx: TrackFXUIState) -> Bool {
        switch group {
        case .filter, .crush, .stutter, .mix:
            return true
        case .reverb:
            return knob(reverbType: Int(fx.reverbType)) != nil
        case .delay:
            let dt = Int(fx.delayType)
            guard knob(delayType: dt) != nil else { return false }
            let synced: Bool
            switch dt {
            case 1: synced = fx.dlSyncEuclid
            case 2: synced = fx.dlSyncBBD
            case 4: synced = fx.dlSyncPitch
            default: synced = false
            }
            switch self {
            case .dlTime: return !synced
            case .dlDivEuclid, .dlDivBBD, .dlDivPitch: return synced
            default: return true
            }
        }
    }
}
```

`knob(...)` runs on the audio thread (via `modulated`), so it uses only comparisons and range checks, never array literals.

In `Sources/GroovyBox/DSP/LFO.swift`:
- Delete the `enum LFOParamKind` declaration (lines 60-74) and the `extension LFOParamKind { var rawIndex ... }` block at the end of the file.
- Replace the doc comment above `LFOTarget` and change `var kind: LFOParamKind` to `var kind: ModTarget`.
- Add this near the top of the file, after the imports:

```swift
/// Pre-2026-10 name of `ModTarget`. Kept for one release so older call
/// sites and tests compile; new code uses `ModTarget`.
typealias LFOParamKind = ModTarget
```

In `Sources/GroovyBox/Models/ModulationMonitorState.swift`, replace both `kind.rawIndex` uses with `kind.index`. Add `kind.index < Self.kindCount` to both guards: the table stays at 4 slots until Task 2, and the four legacy indices are 0...3, so any newer target must read 0 and write nothing.

In `Sources/GroovyBox/Models/GroovyPreset.swift`, add an `import os` at the top and this extension below `LFOPersistedConfig`:

```swift
extension LFOPersistedConfig {
    /// Forgiving decode: a binding whose target this build does not know
    /// (a file saved by a newer build) is dropped and logged; the rest of
    /// the LFO and the preset still load. Encoding stays synthesized.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        rateHz = try c.decode(Double.self, forKey: .rateHz)
        shape = try c.decode(LFOShape.self, forKey: .shape)
        let lossy = try c.decodeIfPresent([LossyBinding].self, forKey: .bindings) ?? []
        bindings = lossy.compactMap(\.value)
        let dropped = lossy.count - bindings.count
        if dropped > 0 {
            Self.log.notice("Dropped \(dropped) LFO binding(s) with unknown targets")
        }
        rateMode = try c.decodeIfPresent(LFORateMode.self, forKey: .rateMode)
        division = try c.decodeIfPresent(LFODivision.self, forKey: .division)
        phaseOffset = try c.decodeIfPresent(Double.self, forKey: .phaseOffset)
    }

    private static let log = Logger(subsystem: "com.tonefreak.groovybox", category: "Presets")

    /// Decodes one array element, swallowing its error so the unkeyed
    /// container still advances past a bad element.
    private struct LossyBinding: Decodable {
        let value: LFOBinding?
        init(from decoder: Decoder) throws {
            value = try? LFOBinding(from: decoder)
        }
    }
}
```

Copy the `Logger(subsystem:` string from `Sources/GroovyBox/Models/SoundLibrary.swift:9` if it differs from `"com.tonefreak.groovybox"`.

Before this change, `bindings` was a required key. Keeping `decodeIfPresent ?? []` makes decoding more lenient without breaking older files.

- [ ] **Step 4: Fix remaining compile errors**

Run: `swift build 2>&1 | grep error:`.

The remaining `LFOParamKind` references resolve through the typealias. Anything that switched exhaustively over the old four cases must now handle all 46. Known sites:
- `SequencerCallback.swift:283-288`: Task 2 rewrites this. For now, add `default: break`.
- `ModulationAssignState.enableTargetSection`: add `default: return`. Task 4 extends it.

Do not change behaviour anywhere else.

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `swift test --filter "ModTargetTests|LFOTests|PresetTests|ModulationMonitorState|SessionPersistence"`
Expected: PASS.

Then run `swift test`. Expected: all pass (698 plus the new tests).

- [ ] **Step 6: Commit**

```bash
xcodegen generate
git add Sources/GroovyBox/Models/ModTarget.swift Sources/GroovyBox/DSP/LFO.swift \
  Sources/GroovyBox/Models/GroovyPreset.swift Sources/GroovyBox/Models/ModulationMonitorState.swift \
  Sources/GroovyBox/Sequencer/SequencerCallback.swift Sources/GroovyBox/Models/ModulationAssignState.swift \
  Tests/GroovyBoxTests/ModTargetTests.swift Tests/GroovyBoxTests/LFOTests.swift GroovyBox.xcodeproj
git commit -m "feat: ModTarget model with per-type knob ranges"
```

---

### Task 2: Offset table, callback routing, monitor, stutter, effect hooks

**Files:**
- Create: `Sources/GroovyBox/Sequencer/ModOffsetTable.swift`
- Modify: `Sources/GroovyBox/Sequencer/FXState.swift`
  - Replace `struct FXModulation` (lines 70-90).
  - Rewrite the modulation part of `FXProcessor.process` (lines 176-232).
  - Add a `lenOverride` to `applyStutter`.
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (signature, move the LFO pass to the top, extract `accumulateLFOs`, per-track `applyModulation`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift:16-20, 209-211` (own a `ModOffsetTable` instead of `[FXModulation]`)
- Modify: `Sources/GroovyBox/Models/ModulationMonitorState.swift` (full table, `publish(from:)`)
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`, `Sources/GroovyBox/DSP/ReverbEffect.swift` (hook plus default no-op; processors forward)
- Modify: `Tests/GroovyBoxTests/PipelineTests.swift` (4 call sites at lines ~76, 144, 258, 326)
- Modify: `Tests/GroovyBoxTests/ModulationMonitorStateTests.swift` (`0..<6` loop over `ModTarget.allCases`)
- Test: `Tests/GroovyBoxTests/ModOffsetTableTests.swift`

**Interfaces:**
- Consumes (from Task 1): `ModTarget`, `ModTarget.count`, `.index`, `.modulated(_:by:delayType:reverbType:)`.
- Produces:
  - `final class ModOffsetTable(trackCount: Int)` with:
    - `zero()`
    - `add(_ v: Double, track: Int, target: ModTarget)`
    - `set(_ v: Double, track: Int, target: ModTarget)`
    - `offset(track: Int, target: ModTarget) -> Double`
    - `modulation(track: Int) -> FXModulation`
  - `struct FXModulation` with:
    - `subscript(_: ModTarget) -> Double`
    - `hasAnyOffset: Bool`
    - `static let zero`
    - `init(storage: UnsafePointer<Double>?)`
  - `func accumulateLFOs(lfos: [LFO], table: ModOffsetTable, frameCount: Int, bpm: Double)` (free function).
  - `sequencerRender(... modTable: ModOffsetTable, ...)` replacing `lfoModulation:`.
  - The `DelayEffect` and `ReverbEffect` protocols gain `func applyModulation(_ mod: FXModulation)`, which defaults to a no-op.
  - `DelayProcessor` and `ReverbProcessor` gain `applyModulation(_ mod: FXModulation)`.
  - `ModulationMonitorState.publish(from: ModOffsetTable)`, with `write` and `read` working for every `ModTarget`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/ModOffsetTableTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("ModOffsetTable")
struct ModOffsetTableTests {

    @Test("starts at zero, add accumulates, zero clears")
    func addAndZero() {
        let t = ModOffsetTable(trackCount: 6)
        #expect(t.offset(track: 2, target: .dlFeedback) == 0)
        t.add(0.25, track: 2, target: .dlFeedback)
        t.add(0.5, track: 2, target: .dlFeedback)
        #expect(t.offset(track: 2, target: .dlFeedback) == 0.75)
        #expect(t.offset(track: 1, target: .dlFeedback) == 0)
        t.zero()
        #expect(t.offset(track: 2, target: .dlFeedback) == 0)
    }

    @Test("out-of-range track is ignored")
    func outOfRange() {
        let t = ModOffsetTable(trackCount: 2)
        t.add(1, track: 5, target: .gain)
        t.add(1, track: -1, target: .gain)
        #expect(t.offset(track: 5, target: .gain) == 0)
        #expect(!t.modulation(track: 5).hasAnyOffset)
    }

    @Test("modulation view reads the track's row")
    func viewReadsRow() {
        let t = ModOffsetTable(trackCount: 3)
        t.set(-0.4, track: 1, target: .rvSize)
        let m = t.modulation(track: 1)
        #expect(m[.rvSize] == -0.4)
        #expect(m[.rvMix] == 0)
        #expect(m.hasAnyOffset)
        #expect(!t.modulation(track: 0).hasAnyOffset)
        #expect(FXModulation.zero[.rvSize] == 0)
    }

    @Test("accumulateLFOs routes a binding to its target")
    func accumulateRoutes() {
        let t = ModOffsetTable(trackCount: 6)
        // Square at phase 0 outputs -1 for the first half cycle.
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: 2, kind: .dlFeedback), depth: 0.5)]
        let off = LFO(enabled: false, rateHz: 1, shape: .square)
        off.bindings = [LFOBinding(target: LFOTarget(trackIndex: 2, kind: .dlFeedback), depth: 0.5)]
        accumulateLFOs(lfos: [lfo, off], table: t, frameCount: 512, bpm: 120)
        #expect(t.offset(track: 2, target: .dlFeedback) == -0.5)
        accumulateLFOs(lfos: [lfo, off], table: t, frameCount: 512, bpm: 120)
        #expect(t.offset(track: 2, target: .dlFeedback) == -0.5, "table is zeroed each call, not summed across blocks")
    }

    @Test("stutterLen modulation changes the loop length")
    func stutterLenModulation() {
        // stepSamples 100, LEN 4 -> 400-sample loop; offset +1 -> LEN 16 -> 1600.
        func run(offset: Double) -> [Float] {
            var st = FXState()
            st.stutterOn = true
            st.stutterLen = 4
            var l = (0..<1000).map { Float($0) }
            var r = l
            let table = ModOffsetTable(trackCount: 1)
            table.set(offset, track: 0, target: .stutterLen)
            let m = table.modulation(track: 0)
            FXProcessor.process(left: &l, right: &r, count: 1000, state: &st, stepSamples: 100,
                                modulation: m.hasAnyOffset ? m : nil)
            return l
        }
        #expect(run(offset: 0)[464] == 64)   // replaying the captured loop
        #expect(run(offset: 1)[464] == 464)  // still capturing the longer loop
    }

    @Test("stutterLen offset with stutter off leaves audio untouched")
    func stutterOffUntouched() {
        var st = FXState()
        var l = (0..<256).map { Float($0) }
        var r = l
        let table = ModOffsetTable(trackCount: 1)
        table.set(1, track: 0, target: .stutterLen)
        FXProcessor.process(left: &l, right: &r, count: 256, state: &st, stepSamples: 100,
                            modulation: table.modulation(track: 0))
        #expect(l == (0..<256).map { Float($0) })
    }
}
```

Add to `Tests/GroovyBoxTests/ModulationMonitorStateTests.swift`:

```swift
    @Test("Every target has its own slot; publish copies the table")
    @MainActor
    func fullTablePublish() {
        let mon = ModulationMonitorState()
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        table.set(0.3, track: 4, target: .dlFeedback)
        table.set(-0.2, track: 4, target: .panSpread)
        mon.publish(from: table)
        #expect(mon.read(trackIndex: 4, kind: .dlFeedback) == 0.3)
        #expect(mon.read(trackIndex: 4, kind: .panSpread) == -0.2)
        #expect(mon.read(trackIndex: 4, kind: .rvSize) == 0)
    }
```

In the same file, change `for kind in LFOParamKind.allCases` to `for kind in ModTarget.allCases`.

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `swift test --filter "ModOffsetTable|ModulationMonitorState"`
Expected: compile failure, `cannot find 'ModOffsetTable' in scope`.

- [ ] **Step 3: Implement the table and the view**

Create `Sources/GroovyBox/Sequencer/ModOffsetTable.swift`:

```swift
import Foundation
import Accelerate

/// Per-track LFO offsets, one `Double` per `ModTarget`, in normalised
/// knob space (bipolar). Allocated once by `SequencerEngine`; the render
/// callback zeroes it, accumulates every enabled binding into it, and
/// hands each track's row to the FX chain as an `FXModulation` view.
///
/// Audio-thread safe: fixed heap block, every method is pointer
/// arithmetic, no allocation, no locks. Single writer (the audio thread).
final class ModOffsetTable: @unchecked Sendable {
    let trackCount: Int
    private let slotCount: Int
    private let storage: UnsafeMutablePointer<Double>

    init(trackCount: Int) {
        self.trackCount = max(0, trackCount)
        slotCount = self.trackCount * ModTarget.count
        storage = UnsafeMutablePointer<Double>.allocate(capacity: max(1, slotCount))
        storage.initialize(repeating: 0, count: max(1, slotCount))
    }

    deinit {
        storage.deinitialize(count: max(1, slotCount))
        storage.deallocate()
    }

    func zero() {
        vDSP_vclrD(storage, 1, vDSP_Length(slotCount))
    }

    @inline(__always)
    func add(_ v: Double, track: Int, target: ModTarget) {
        guard track >= 0, track < trackCount else { return }
        storage[track * ModTarget.count + target.index] += v
    }

    @inline(__always)
    func set(_ v: Double, track: Int, target: ModTarget) {
        guard track >= 0, track < trackCount else { return }
        storage[track * ModTarget.count + target.index] = v
    }

    @inline(__always)
    func offset(track: Int, target: ModTarget) -> Double {
        offset(track: track, index: target.index)
    }

    @inline(__always)
    func offset(track: Int, index: Int) -> Double {
        guard track >= 0, track < trackCount, index >= 0, index < ModTarget.count else { return 0 }
        return storage[track * ModTarget.count + index]
    }

    /// Read-only view of one track's row; `.zero` for an invalid track.
    @inline(__always)
    func modulation(track: Int) -> FXModulation {
        guard track >= 0, track < trackCount else { return .zero }
        return FXModulation(storage: UnsafePointer(storage + track * ModTarget.count))
    }
}
```

In `Sources/GroovyBox/Sequencer/FXState.swift`, replace the whole `struct FXModulation` (doc comment included) with:

```swift
/// Read-only view of one track's LFO offsets (normalised knob space,
/// bipolar), one per `ModTarget`. Points into a `ModOffsetTable` row;
/// `.zero` reads 0 everywhere. Copying is free and never allocates.
/// Only valid while the owning table is alive -- read it within the
/// block it was handed out for.
struct FXModulation: @unchecked Sendable {
    private let storage: UnsafePointer<Double>?

    init(storage: UnsafePointer<Double>?) {
        self.storage = storage
    }

    static let zero = FXModulation(storage: nil)

    @inline(__always)
    subscript(_ target: ModTarget) -> Double {
        guard let storage else { return 0 }
        return storage[target.index]
    }

    /// True if any offset in the row is non-zero (cheap skip).
    var hasAnyOffset: Bool {
        guard let storage else { return false }
        for i in 0..<ModTarget.count where storage[i] != 0 { return true }
        return false
    }
}
```

Replace `FXProcessor.applyStutter`'s signature and its first lines:

```swift
    static func applyStutter(left: inout [Float], right: inout [Float], count: Int,
                              state: inout FXState, stepSamples: Int,
                              lenOverride: Int? = nil) {
        guard state.stutterOn else { return }
        let len = lenOverride ?? state.stutterLen
        let stutterSamples = min(stepSamples * len, state.stutterBufferL.count)
```

The rest of the function is unchanged. The existing "pos >= stutterSamples, re-capture" branch already handles a loop that shrinks mid-loop.

Replace the body of `FXProcessor.process` with:

```swift
    static func process(
        left: inout [Float], right: inout [Float], count: Int,
        state: inout FXState, stepSamples: Int,
        modulation: FXModulation? = nil
    ) {
        // Filter modulation: base + offset in knob space, then recalc the
        // biquad coefficients in place before processing.
        if let m = modulation, state.filterOn, (m[.filterFreq] != 0 || m[.filterRes] != 0) {
            let cutoffOverride: Float? = m[.filterFreq] != 0
                ? Float(ModTarget.filterFreq.modulated(Double(state.filterFreq), by: m[.filterFreq]))
                : nil
            let qOverride: Float? = m[.filterRes] != 0
                ? Float(ModTarget.filterRes.modulated(Double(state.filterRes), by: m[.filterRes]))
                : nil
            state.recalculateFilter(
                sampleRate: Float(Const.sampleRate),
                cutoffOverride: cutoffOverride,
                qOverride: qOverride
            )
        }
        applyFilter(left: &left, right: &right, count: count, state: &state)

        // Crusher modulation: integer params (stepped targets round).
        if let m = modulation, state.crushOn, (m[.crushRate] != 0 || m[.crushBits] != 0) {
            let rateOverride: Int? = m[.crushRate] != 0
                ? max(1, Int(ModTarget.crushRate.modulated(Double(state.crushRate), by: m[.crushRate])))
                : nil
            let bitsOverride: Int? = m[.crushBits] != 0
                ? max(1, Int(ModTarget.crushBits.modulated(Double(state.crushBits), by: m[.crushBits])))
                : nil
            applyCrush(left: &left, right: &right, count: count, state: &state,
                       rateOverride: rateOverride, bitsOverride: bitsOverride)
        } else {
            applyCrush(left: &left, right: &right, count: count, state: &state)
        }

        let lenOverride: Int? = (modulation.map { $0[.stutterLen] } ?? 0) != 0
            ? max(1, Int(ModTarget.stutterLen.modulated(Double(state.stutterLen),
                                                       by: modulation?[.stutterLen] ?? 0)))
            : nil
        applyStutter(left: &left, right: &right, count: count, state: &state,
                     stepSamples: stepSamples, lenOverride: lenOverride)
    }
```

- [ ] **Step 4: Add the effect hooks**

In `Sources/GroovyBox/DSP/DelayEffect.swift`, add this to the protocol:

```swift
    /// Audio thread, once per block before `process`. `mod` holds this
    /// track's LFO offsets (normalised knob space). The effect copies the
    /// offsets it reads into its own fields and derives effective values
    /// from its `updateParams` bases. Must not allocate, lock or rebuild
    /// topology. Effects not yet migrated use the no-op default.
    func applyModulation(_ mod: FXModulation)
```

Below the protocol, add:

```swift
extension DelayEffect {
    func applyModulation(_ mod: FXModulation) {}
}
```

In `DelayProcessor`, after `process`, add:

```swift
    /// Audio thread, before `process`.
    func applyModulation(_ mod: FXModulation) {
        guard type > 0, let effect else { return }
        effect.applyModulation(mod)
    }
```

Make the same three additions in `Sources/GroovyBox/DSP/ReverbEffect.swift`, for `ReverbEffect` and `ReverbProcessor`.

- [ ] **Step 5: Rewire the callback, engine and monitor**

In `SequencerCallback.swift`, add a free function above `sequencerRender`:

```swift
// MARK: - LFO pass

/// Tick every LFO (phase advances even when disabled so toggling on
/// doesn't snap) and accumulate each enabled binding's offset into
/// `table`, which is zeroed first. Allocation-free: iterating the
/// `bindings` array reads a CoW buffer the UI swaps atomically.
func accumulateLFOs(lfos: [LFO], table: ModOffsetTable, frameCount: Int, bpm: Double) {
    table.zero()
    let sr = Double(Const.sampleRate)
    for i in 0..<lfos.count {
        let output = Double(lfos[i].tick(frames: frameCount, sampleRate: sr, bpm: bpm))
        guard lfos[i].enabled else { continue }
        for binding in lfos[i].bindings {
            guard binding.depth != 0 else { continue }
            table.add(output * binding.depth, track: binding.target.trackIndex,
                      target: binding.target.kind)
        }
    }
}
```

Then make these changes in `sequencerRender`:
- **Parameter:** replace `lfoModulation: inout [FXModulation],` with `modTable: ModOffsetTable,`.
- **LFO pass moves first:**
  - Delete the whole "LFO tick + per-binding modulation accumulation" block and the "Publish per-(track, kind) offsets" block (lines ~265-303).
  - Insert at the very top of the function body, before `// -- Pass 1`:

    ```swift
    // -- LFO pass: offsets for this block (mix targets need them before
    //    voice render, FX targets before pass 3) --
    accumulateLFOs(lfos: lfos, table: modTable, frameCount: frameCount, bpm: pattern.bpm)
    modMonitor.publish(from: modTable)
    ```

- **Per-track loop:** replace the `let trackMod = lfoModulation[t]` / `FXProcessor.process(...)` / delay / reverb calls with:

  ```swift
          let trackMod = modTable.modulation(track: t)
          FXProcessor.process(
              left: &trackBufL[t], right: &trackBufR[t],
              count: frameCount, state: &trackFX[t],
              stepSamples: position.stepSamples,
              modulation: trackMod.hasAnyOffset ? trackMod : nil
          )

          if t < trackDelays.count {
              trackDelays[t].applyModulation(trackMod)
              trackDelays[t].process(left: &trackBufL[t], right: &trackBufR[t],
                                     frameCount: frameCount, sampleRate: Const.sampleRate)
          }

          if t < trackReverbs.count {
              trackReverbs[t].applyModulation(trackMod)
              trackReverbs[t].process(left: &trackBufL[t], right: &trackBufR[t],
                                      frameCount: frameCount, sampleRate: Const.sampleRate)
          }
  ```

In `SequencerEngine.swift`:
- Replace the `lfoModulation` property and its doc comment with:

  ```swift
      /// Pre-allocated per-track LFO offset table. The render callback
      /// zeroes it at the top of each block, then enabled LFO bindings add
      /// their offsets into it. See `ModOffsetTable`.
      private let modTable = ModOffsetTable(trackCount: Const.tracks.count)
  ```

- In the `sequencerRender(` call, replace `lfoModulation: &self.lfoModulation,` with `modTable: self.modTable,`.

Replace the storage section of `ModulationMonitorState` with this version, which grows the table to every `ModTarget`:

```swift
    /// tracks x ModTarget.count slots, indexed `t * ModTarget.count + kind.index`.
    static let trackCount = Const.tracks.count
    static let slotCount = trackCount * ModTarget.count

    private let storage: UnsafeMutablePointer<Double>

    init() {
        storage = UnsafeMutablePointer<Double>.allocate(capacity: Self.slotCount)
        storage.initialize(repeating: 0, count: Self.slotCount)
    }

    deinit {
        storage.deinitialize(count: Self.slotCount)
        storage.deallocate()
    }

    /// Audio-thread write. Single aligned `Double` store -- atomic, no alloc.
    @inline(__always)
    func write(trackIndex t: Int, kind: ModTarget, offset: Double) {
        guard t >= 0, t < Self.trackCount else { return }
        storage[t * ModTarget.count + kind.index] = offset
    }

    /// Audio-thread bulk publish of the whole offset table, once per block.
    func publish(from table: ModOffsetTable) {
        let tracks = min(Self.trackCount, table.trackCount)
        for t in 0..<tracks {
            for i in 0..<ModTarget.count {
                storage[t * ModTarget.count + i] = table.offset(track: t, index: i)
            }
        }
    }

    /// UI-thread read. May briefly see a stale value; fine for a halo.
    @inline(__always)
    func read(trackIndex t: Int, kind: ModTarget) -> Double {
        guard t >= 0, t < Self.trackCount else { return 0 }
        return storage[t * ModTarget.count + kind.index]
    }
```

Keep the class doc comment and update its "24 slots" wording.

In `Tests/GroovyBoxTests/PipelineTests.swift`:
- Replace each `var lfoModulation = (0..<N).map { _ in FXModulation() }` with `let modTable = ModOffsetTable(trackCount: N)`. Keep the same N (`Const.tracks.count` or `tc`).
- Replace `lfoModulation: &lfoModulation,` with `modTable: modTable,`.

Search the whole `Tests/` tree for other `lfoModulation:` call sites and update them the same way.

- [ ] **Step 6: Run the tests and confirm they pass**

Run: `swift test --filter "ModOffsetTable|ModulationMonitorState|Pipeline|FXTests|LFOTests"`
Expected: PASS.

Then run `swift test`. Expected: all pass.

- [ ] **Step 7: Commit**

```bash
xcodegen generate
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: per-target LFO offset table and effect modulation hook"
```

---

### Task 3: Mix targets (gain, pan, pan spread) in voice render

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift:139-170` (`Voice.panRole`, `activate(panRole:)`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (add `TrackMixRamp`, `computeMixRamps`, the ramped path in `renderVoices`, and the stem `panRole` in pass 1)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (own `mixRamps`, pass it)
- Modify: `Tests/GroovyBoxTests/PipelineTests.swift` (pass `mixRamps:`)
- Test: `Tests/GroovyBoxTests/MixModulationTests.swift`

**Interfaces:**
- Consumes: `ModOffsetTable.offset(track:target:)`, `ModTarget.gain/.pan/.panSpread.modulated(_:by:)`.
- Produces:
  - `struct TrackMixRamp { var active: Bool; var gain0, gain1, pan0, pan1, spread0, spread1: Float }`.
  - `func computeMixRamps(pattern: SequencerPattern, table: ModOffsetTable, ramps: inout [TrackMixRamp])`.
  - `renderVoices(..., mixRamps: [TrackMixRamp], ...)`.
  - `sequencerRender(..., mixRamps: inout [TrackMixRamp], ...)`.
  - `Voice.panRole: Float` (0 = single stem, -1 = stem A, +1 = stem B).

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/MixModulationTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Mix modulation")
struct MixModulationTests {

    /// One voice on track 0 playing a constant 1.0 sample, block of 256.
    private func render(ramps: [TrackMixRamp], pan: Float = 0, panRole: Float = 0,
                        gain: Float = 1) -> (l: [Float], r: [Float]) {
        let n = 256
        var pool = VoicePool()
        let sample = SampleRef(data: [Float](repeating: 1, count: 4096))
        _ = pool.activate(trackIndex: 0, sample: sample, velocity: 1, gain: gain,
                          pan: pan, panRole: panRole, triggerFrame: 0)
        var tl = [[Float]](repeating: [Float](repeating: 0, count: n), count: Const.tracks.count)
        var tr = tl
        var tmp = [Float](repeating: 0, count: n)
        var pl = tmp, pr = tmp
        renderVoices(voicePool: &pool, trackBufL: &tl, trackBufR: &tr, tempBuf: &tmp,
                     panBufL: &pl, panBufR: &pr, fadeRamp: [Float](repeating: 1, count: VoicePool.fadeSamples),
                     mixRamps: ramps, frameCount: n)
        return (tl[0], tr[0])
    }

    private var idle: [TrackMixRamp] { [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count) }

    @Test("inactive ramps render exactly like the old path")
    func inactiveIdentical() {
        let out = render(ramps: idle, pan: 0.3, gain: 0.8)
        // Old path: L = 0.8 * min(1, 1 - 0.3), R = 0.8 * min(1, 1 + 0.3)
        #expect(out.l.allSatisfy { $0 == 0.8 * (1 - Float(0.3)) })
        #expect(out.r.allSatisfy { $0 == 0.8 })
    }

    @Test("gain ramp goes linearly from gain0 to gain1 across the block")
    func gainRamp() {
        var ramps = idle
        ramps[0] = TrackMixRamp(active: true, gain0: 1, gain1: 0, pan0: 0, pan1: 0, spread0: 0, spread1: 0)
        let out = render(ramps: ramps)
        #expect(abs(out.l[0] - 1) < 1e-6)
        #expect(abs(out.l[128] - 0.5) < 1e-6)
        #expect(out.l[255] < 0.01)
        // Monotone, no jumps.
        for i in 1..<256 { #expect(out.l[i] <= out.l[i - 1]) }
    }

    @Test("pan delta moves single-stem voices; spread delta moves stems by role")
    func panAndSpread() {
        var ramps = idle
        ramps[0] = TrackMixRamp(active: true, gain0: 1, gain1: 1, pan0: -1, pan1: -1, spread0: 0, spread1: 0)
        let hardLeft = render(ramps: ramps)
        #expect(hardLeft.r.allSatisfy { $0 == 0 })
        // Stem B (role +1) at base pan +0.2, spread delta +0.8 -> pan +1 (hard right).
        ramps[0] = TrackMixRamp(active: true, gain0: 1, gain1: 1, pan0: -1, pan1: -1, spread0: 0.8, spread1: 0.8)
        let stemB = render(ramps: ramps, pan: 0.2, panRole: 1)
        #expect(stemB.l.allSatisfy { abs($0) < 1e-6 }, "stems ignore the pan delta and take the spread delta")
    }

    @Test("computeMixRamps: offset engages, ramps from rest, then returns to rest")
    func mixRampReturnsToRest() {
        var pattern = SequencerPattern()
        pattern.tracks[1].gain = 1.0
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        var ramps = idle

        table.set(-0.5, track: 1, target: .gain)  // 1.0 = 2/3 travel -> 1/6 travel = 0.25
        computeMixRamps(pattern: pattern, table: table, ramps: &ramps)
        #expect(ramps[1].active)
        #expect(ramps[1].gain0 == 1.0)                // starts at rest
        #expect(abs(ramps[1].gain1 - 0.25) < 1e-6)
        #expect(!ramps[0].active)

        table.zero()
        computeMixRamps(pattern: pattern, table: table, ramps: &ramps)
        #expect(ramps[1].active, "one more block to glide back")
        #expect(abs(ramps[1].gain0 - 0.25) < 1e-6)
        #expect(ramps[1].gain1 == 1.0)

        computeMixRamps(pattern: pattern, table: table, ramps: &ramps)
        #expect(!ramps[1].active, "settled: back on the bit-identical path")
    }
}
```

`SampleRef(data:)` is an assumption. Check how `SampleRef` is built in `Sources/GroovyBox/Sequencer/SampleCache.swift`, or how existing tests build one (`grep -rn "SampleRef(" Tests`), and use the same initializer.

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `swift test --filter MixModulation`
Expected: compile failure, `cannot find 'TrackMixRamp'`.

- [ ] **Step 3: Implement**

In `SequencerPattern.swift`:
- Add a stored property to `Voice`:

  ```swift
      /// Pan role for mix modulation: 0 single-stem (takes the pan delta),
      /// -1 stem A / +1 stem B (take +/- the pan-spread delta).
      var panRole: Float = 0
  ```

- Add `panRole: Float = 0` to `activate(...)`'s parameter list, after `pan`, and set `voices[idx].panRole = panRole` where the other fields are set.

In `SequencerCallback.swift`, add above `renderVoices`:

```swift
// MARK: - Mix modulation

/// One block of LFO-driven mix modulation for a track: values at the
/// block start (`*0`) and end (`*1`), ramped linearly per sample.
/// `gain` is the absolute effective gain; `pan` / `spread` are deltas
/// added to a voice's own pan (by `panRole`). Inactive = old path.
struct TrackMixRamp {
    var active = false
    var gain0: Float = 0, gain1: Float = 0
    var pan0: Float = 0, pan1: Float = 0
    var spread0: Float = 0, spread1: Float = 0
}

/// Build this block's mix ramps from the offset table. A track ramps
/// from where the previous block ended (or from rest when it was idle),
/// so starting, changing and stopping modulation never steps. After the
/// offsets go to zero the track takes one more block to glide back to
/// rest, then returns to the inactive (bit-identical) path.
func computeMixRamps(pattern: SequencerPattern, table: ModOffsetTable, ramps: inout [TrackMixRamp]) {
    for t in 0..<min(pattern.tracks.count, ramps.count) {
        let track = pattern.tracks[t]
        let gOff = table.offset(track: t, target: .gain)
        let pOff = table.offset(track: t, target: .pan)
        let sOff = table.offset(track: t, target: .panSpread)
        let gain = Float(ModTarget.gain.modulated(Double(track.gain), by: gOff))
        let panDelta = Float(ModTarget.pan.modulated(Double(track.pan), by: pOff)) - track.pan
        let spreadDelta = Float(ModTarget.panSpread.modulated(Double(track.panSpread), by: sOff)) - track.panSpread
        let prev = ramps[t]
        let modulated = gOff != 0 || pOff != 0 || sOff != 0
        let gliding = prev.active && (prev.gain1 != track.gain || prev.pan1 != 0 || prev.spread1 != 0)
        guard modulated || gliding else {
            ramps[t] = TrackMixRamp()
            continue
        }
        ramps[t] = TrackMixRamp(
            active: true,
            gain0: prev.active ? prev.gain1 : track.gain, gain1: gain,
            pan0: prev.active ? prev.pan1 : 0, pan1: panDelta,
            spread0: prev.active ? prev.spread1 : 0, spread1: spreadDelta
        )
    }
}
```

Change `renderVoices`:
- Add `mixRamps: [TrackMixRamp],` before `frameCount: Int`.
- In the voice loop, insert a ramped branch right after `guard let sampleRef = voicePool.voices[i].sample else { continue }`, before the `vDSP_vsmul` copy into `tempBuf`. Leave everything below it (the old vDSP path) untouched for inactive tracks:

```swift
        if trackIdx < mixRamps.count, mixRamps[trackIdx].active {
            // Ramped scalar path (LFO on gain / pan / spread): gain and pan
            // interpolate per sample across the block so modulation is
            // zipper-free. The live effective gain replaces the voice's
            // trigger-time gain.
            let ramp = mixRamps[trackIdx]
            let vel = voicePool.voices[i].velocity
            let basePan = voicePool.voices[i].pan
            let role = voicePool.voices[i].panRole
            let fading = voicePool.voices[i].isFadingOut
            let fadeOffset = VoicePool.fadeSamples - voicePool.voices[i].fadeRemaining
            let fadeAvail = fading ? max(0, min(count, voicePool.voices[i].fadeRemaining)) : count
            let invN = 1 / Float(frameCount)
            sampleRef.data.withUnsafeBufferPointer { src in
                trackBufL[trackIdx].withUnsafeMutableBufferPointer { dl in
                    trackBufR[trackIdx].withUnsafeMutableBufferPointer { dr in
                        for j in 0..<count {
                            let f = startFrame + j
                            let x = Float(f) * invN
                            let g = ramp.gain0 + (ramp.gain1 - ramp.gain0) * x
                            var fade: Float = 1
                            if fading { fade = j < fadeAvail ? fadeRamp[fadeOffset + j] : 0 }
                            let s = src[pos + j] * vel * g * fade
                            let delta = role == 0
                                ? ramp.pan0 + (ramp.pan1 - ramp.pan0) * x
                                : role * (ramp.spread0 + (ramp.spread1 - ramp.spread0) * x)
                            let p = max(-1, min(1, basePan + delta))
                            dl[f] += s * min(1, 1 - p)
                            dr[f] += s * min(1, 1 + p)
                        }
                    }
                }
            }
            if fading {
                voicePool.voices[i].fadeRemaining -= count
                if voicePool.voices[i].fadeRemaining <= 0 { voicePool.voices[i].isActive = false }
            }
            voicePool.voices[i].position += count
            voicePool.voices[i].triggerFrame = 0
            continue
        }
```

The existing code has `var scale = ...` and `let pan = ...` declared above this point. Move those two lines below the new branch, so they are only computed on the old path and the compiler does not warn about unused variables.

In `sequencerRender`:
- Add `mixRamps: inout [TrackMixRamp],` after `modTable: ModOffsetTable,`.
- In pass 1's stem activation:
  - stem A: add `panRole: -1` to the `voicePool.activate` call;
  - stem B: add `panRole: 1`;
  - the single-stem call keeps the default.
- Between pass 1 and `// -- Pass 2`, insert:

  ```swift
      // Mix modulation for this block (after any pattern swap in pass 1).
      computeMixRamps(pattern: pattern, table: modTable, ramps: &mixRamps)
  ```

- Pass `mixRamps: mixRamps` into the `renderVoices` call.

In `SequencerEngine.swift`:
- Add a property next to `modTable`:

  ```swift
      /// Per-track mix-modulation ramps, carried across blocks for continuity.
      private var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
  ```

- Pass `mixRamps: &self.mixRamps,` into `sequencerRender`.

In `PipelineTests.swift`, at each `sequencerRender(` call:
- add `var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: N)` next to `modTable`, with the same N;
- pass `mixRamps: &mixRamps` into the call.

Do the same for any direct `renderVoices(` call in `Tests/`, passing `mixRamps: [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)`.

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `swift test --filter "MixModulation|Pipeline|SequencerPattern"`
Expected: PASS.

Then run `swift test`. Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add -A Sources Tests
git commit -m "feat: LFO modulation of track gain, pan and pan spread"
```

---

### Task 4: Grouped target picker and assign-mode wiring for new targets

**Files:**
- Create: `Sources/GroovyBox/Views/Routing/ModTargetMenuModel.swift`
- Modify: `Sources/GroovyBox/Views/Routing/LFODetailView.swift:159-174` (replace the `Picker("Param", ...)`)
- Modify: `Sources/GroovyBox/Models/ModulationAssignState.swift` (`enableTargetSection` handles stutter and ignores delay, reverb and mix; update the doc comments)
- Test: `Tests/GroovyBoxTests/ModTargetMenuModelTests.swift`
- Modify: `Tests/GroovyBoxTests/ModulationAssignStateTests.swift` (new cases)

**Interfaces:**
- Consumes: `ModTarget.Group`, `.isImplemented`, `.isActive(in:)`, `.knob(delayType:reverbType:)`, `ModTarget.delayTypeNames`/`reverbTypeNames`.
- Produces:
  - `enum ModTargetMenuModel` with `struct Entry { target, title }`, `struct Submenu { title, entries }` and `struct Section { title, entries, submenus }`.
  - `static func sections(for fx: TrackFXUIState, implemented: Set<ModTarget> = ModTarget.implemented) -> [Section]`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/ModTargetMenuModelTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("ModTargetMenuModel")
struct ModTargetMenuModelTests {

    @Test("only implemented targets appear; empty groups are omitted")
    func hidesUnimplemented() {
        let s = ModTargetMenuModel.sections(for: TrackFXUIState(),
                                            implemented: [.filterFreq, .gain])
        #expect(s.map(\.title) == ["Filter", "Mix"])
        #expect(s[0].entries.map(\.target) == [.filterFreq])
    }

    @Test("delay targets are grouped by type with inactive types marked")
    func delayByType() {
        var fx = TrackFXUIState()
        fx.delayType = 2  // BBD
        let all = Set(ModTarget.allCases)
        let delay = ModTargetMenuModel.sections(for: fx, implemented: all).first { $0.title == "Delay" }
        #expect(delay != nil)
        #expect(delay?.submenus.map(\.title) == ["Euclidean", "BBD", "Per-Band", "Pitch-Shift", "Waveguide"])
        let bbd = delay?.submenus.first { $0.title == "BBD" }
        #expect(bbd?.entries.contains { $0.target == .dlDrive && $0.title == "Delay drive" } == true)
        // Synced division is inactive while SYNC is off.
        #expect(bbd?.entries.contains { $0.target == .dlDivBBD && $0.title.hasSuffix("(inactive)") } == true)
        let euclid = delay?.submenus.first { $0.title == "Euclidean" }
        #expect(euclid?.entries.allSatisfy { $0.title.hasSuffix("(inactive)") } == true)
    }

    @Test("reverb groups list every type that has the target")
    func reverbByType() {
        let all = Set(ModTarget.allCases)
        let reverb = ModTargetMenuModel.sections(for: TrackFXUIState(), implemented: all)
            .first { $0.title == "Reverb" }
        #expect(reverb?.submenus.count == 6)
        let modal = reverb?.submenus.first { $0.title == "Modal" }
        #expect(modal?.entries.map(\.target).contains(.rvInharm) == true)
        #expect(modal?.entries.map(\.target).contains(.rvSize) == false)
    }
}
```

Add to `Tests/GroovyBoxTests/ModulationAssignStateTests.swift`:

```swift
    @Test("binding a stutter target turns stutter on")
    @MainActor
    func commitEnablesStutter() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[1]
        #expect(!engine.patternView.trackFX(name).stutterOn)
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 1, kind: .stutterLen), on: engine)
        #expect(engine.patternView.trackFX(name).stutterOn)
    }

    @Test("binding a delay target never changes the delay type")
    @MainActor
    func commitKeepsDelayType() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[2]
        let before = engine.patternView.trackFX(name)
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 2, kind: .dlDrive), on: engine)
        #expect(engine.patternView.trackFX(name) == before)
        #expect(engine.lfos[0].bindings.first?.target.kind == .dlDrive)
    }

    @Test("binding a mix target leaves FX untouched")
    @MainActor
    func commitMixLeavesFX() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[0]
        let before = engine.patternView.trackFX(name)
        state.begin(forLFOIndex: 1)
        state.commit(target: LFOTarget(trackIndex: 0, kind: .pan), on: engine)
        #expect(engine.patternView.trackFX(name) == before)
    }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `swift test --filter "ModTargetMenuModel|ModulationAssignState"`
Expected: compile failure for `ModTargetMenuModel`. Once it compiles, `commitEnablesStutter` fails.

- [ ] **Step 3: Implement**

Create `Sources/GroovyBox/Views/Routing/ModTargetMenuModel.swift`:

```swift
import Foundation

/// Pure model behind the LFO binding row's grouped target menu: one
/// section per `ModTarget.Group`, delay / reverb split into one submenu
/// per type. Targets not playable on the binding's track right now are
/// listed with an "(inactive)" suffix so a binding can be prepared
/// before switching type. Unimplemented targets are hidden.
enum ModTargetMenuModel {
    struct Entry: Hashable {
        let target: ModTarget
        let title: String
    }

    struct Submenu {
        let title: String
        let entries: [Entry]
    }

    struct Section {
        let title: String
        let entries: [Entry]
        let submenus: [Submenu]
    }

    static func sections(for fx: TrackFXUIState,
                         implemented: Set<ModTarget> = ModTarget.implemented) -> [Section] {
        let currentDelay = Int(fx.delayType)
        let currentReverb = Int(fx.reverbType)
        var result: [Section] = []
        for group in ModTarget.Group.allCases {
            let targets = ModTarget.allCases.filter { $0.group == group && implemented.contains($0) }
            guard !targets.isEmpty else { continue }
            switch group {
            case .delay:
                let subs = (1..<ModTarget.delayTypeNames.count).compactMap { type -> Submenu? in
                    let entries = targets.filter { $0.knob(delayType: type) != nil }.map { t in
                        let live = type == currentDelay && t.isActive(in: fx)
                        return Entry(target: t, title: live ? t.displayName : t.displayName + " (inactive)")
                    }
                    return entries.isEmpty ? nil : Submenu(title: ModTarget.delayTypeNames[type], entries: entries)
                }
                if !subs.isEmpty { result.append(Section(title: group.displayName, entries: [], submenus: subs)) }
            case .reverb:
                let subs = (1..<ModTarget.reverbTypeNames.count).compactMap { type -> Submenu? in
                    let entries = targets.filter { $0.knob(reverbType: type) != nil }.map { t in
                        let live = type == currentReverb
                        return Entry(target: t, title: live ? t.displayName : t.displayName + " (inactive)")
                    }
                    return entries.isEmpty ? nil : Submenu(title: ModTarget.reverbTypeNames[type], entries: entries)
                }
                if !subs.isEmpty { result.append(Section(title: group.displayName, entries: [], submenus: subs)) }
            default:
                let entries = targets.map { Entry(target: $0, title: $0.displayName) }
                result.append(Section(title: group.displayName, entries: entries, submenus: []))
            }
        }
        return result
    }
}
```

In `LFODetailView.bindingRow`, replace the whole `Picker("Param", ...) { ... }` with its modifiers (`.pickerStyle(.menu)`, `.labelsHidden()`, `.frame(width: 120)`):

```swift
                let currentKind = index < lfo.bindings.count ? lfo.bindings[index].target.kind : .filterFreq
                let trackName = Const.tracks[max(0, min(Const.tracks.count - 1,
                    index < lfo.bindings.count ? lfo.bindings[index].target.trackIndex : 0))]
                Menu {
                    ForEach(ModTargetMenuModel.sections(for: engine.patternView.trackFX(trackName)),
                            id: \.title) { section in
                        if section.submenus.isEmpty {
                            Menu(section.title) {
                                ForEach(section.entries, id: \.self) { entry in
                                    Button(entry.title) { setKind(entry.target, at: index) }
                                }
                            }
                        } else {
                            Menu(section.title) {
                                ForEach(section.submenus, id: \.title) { sub in
                                    Menu(sub.title) {
                                        ForEach(sub.entries, id: \.self) { entry in
                                            Button(entry.title) { setKind(entry.target, at: index) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Text(currentKind.displayName)
                        .font(.mono(.footnote))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .frame(width: 150, alignment: .leading)
```

Add a private helper to `LFODetailView`. It follows the same stale-index guard as the existing bindings:

```swift
    private func setKind(_ kind: ModTarget, at index: Int) {
        guard index < lfo.bindings.count else { return }
        lfo.bindings[index].target.kind = kind
    }
```

In `ModulationAssignState.enableTargetSection`, replace the `switch target.kind { ... }` with:

```swift
        switch target.kind.group {
        case .filter:
            guard !fx.filterOn else { return }
            fx.filterOn = true
        case .crush:
            guard !fx.crushOn else { return }
            fx.crushOn = true
        case .stutter:
            guard !fx.stutterOn else { return }
            fx.stutterOn = true
        case .delay, .reverb, .mix:
            // Never switch a delay / reverb type: a binding to a parameter
            // of another type waits until that type is selected. Mix
            // controls have no bypass.
            return
        }
```

Update the doc comments in that file that say "FILTER / CRUSH" or "`filterOn` / `crushOn`" so they say "filter / crush / stutter".

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `swift test --filter "ModTargetMenuModel|ModulationAssignState"`
Expected: PASS.

Then build with `swift build` and run the full suite with `swift test`.

- [ ] **Step 5: Manual check**

Run `swift run`. Open the LFO window, add a binding, and open the target menu. It should show Filter, Crush, Stutter and Mix, each a submenu with its targets. Delay and Reverb are hidden until Task 5 and Task 7.

- [ ] **Step 6: Commit**

```bash
xcodegen generate
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: grouped LFO target menu; stutter auto-enables on bind"
```

---

### Task 5: Slew primitive, golden harness, and the Euclidean, BBD and Pitch-Shift delays

**Files:**
- Create: `Sources/GroovyBox/DSP/SlewedLength.swift`
- Modify: `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (`delayParams` adds the sync keys)
- Modify: `Sources/GroovyBox/DSP/DelayDivisions.swift` (`DelayDivision.modulatedMs`)
- Modify: `Sources/GroovyBox/DSP/EuclideanDelay.swift`, `BBDDelay.swift`, `PitchShiftDelay.swift`
- Modify: `Sources/GroovyBox/Models/ModTarget.swift` (`implemented` set)
- Modify: `Tests/GroovyBoxTests/DSPProbeHelpers.swift` (add `fingerprint`, `driveDelayModulated`, `driveReverbModulated`, `maxSampleJump`)
- Test: `Tests/GroovyBoxTests/ModulationGoldenTests.swift`, `Tests/GroovyBoxTests/DelayModulationTests.swift`

**Interfaces:**
- Consumes: `FXModulation`, `ModOffsetTable`, `ModTarget.modulated(...)`, `DelayEffect.applyModulation`.
- Produces:
  - `struct SlewedLength` with:
    - `init(_ v: Float)`
    - `current: Float`
    - `mutating reset(to:)`
    - `mutating next(toward:maxStep:) -> Float` (`maxStep` defaults to `maxStepPerSample`)
    - `isSettled(at:) -> Bool`
    - `static let maxStepPerSample: Float = 0.5`
  - `DelayDivision.modulatedMs(baseMs:sync:div:bpm:timeOffset:divOffset:delayType:divTarget:) -> Double`.
  - New `delayParams` keys for types 1, 2 and 4: `dl_sync` (0/1), `dl_div` (index), `dl_bpm`.
  - Test helpers:
    - `fingerprint(_: [Float]) -> UInt64`
    - `driveDelayModulated(_:signal:offsets:blockSize:) -> [Float]`, where `offsets: (Int) -> [(ModTarget, Double)]` maps a block index to its offsets
    - `driveReverbModulated(...)`
    - `maxSampleJump(_:) -> Float`

**The golden procedure (also used by Tasks 6-8).** The bit-identical rule needs a reference captured from the unchanged effect. For every effect migrated in a task:

1. Add its golden cases (below) with `expected: 0` **before touching the effect**.
2. Run `swift test --filter ModulationGolden`. Each case fails and prints its actual fingerprint.
3. Paste those values into the test as `expected` and re-run until it is green on the unchanged code.
4. Commit the test alone: `test: golden fingerprints for <effects>`.
5. Only then change the effects. The golden tests must stay green with the hook wired in and zero offsets.

- [ ] **Step 1: Add the probe helpers**

Append to `Tests/GroovyBoxTests/DSPProbeHelpers.swift`:

```swift
// MARK: - Modulation probe helpers

/// FNV-1a over the bit patterns: equal fingerprints mean bit-identical output.
func fingerprint(_ samples: [Float]) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for s in samples {
        var b = s.bitPattern
        for _ in 0..<4 {
            h ^= UInt64(b & 0xff)
            h = h &* 0x100000001b3
            b >>= 8
        }
    }
    return h
}

/// Largest absolute difference between consecutive samples.
func maxSampleJump(_ x: [Float]) -> Float {
    var m: Float = 0
    for i in 1..<x.count { m = max(m, abs(x[i] - x[i - 1])) }
    return m
}

/// Drive a delay block by block, calling `applyModulation` before every
/// `process` with the offsets `offsets(blockIndex)` returns (one track).
func driveDelayModulated(_ engine: DelayEffect, signal: [Float],
                         offsets: (Int) -> [(ModTarget, Double)],
                         blockSize: Int = 512, sampleRate: Int = 44100) -> [Float] {
    let table = ModOffsetTable(trackCount: 1)
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0, block = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        table.zero()
        for (t, v) in offsets(block) { table.set(v, track: 0, target: t) }
        engine.applyModulation(table.modulation(track: 0))
        var l = Array(signal[pos..<end]); var r = l
        engine.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: l)
        pos = end; block += 1
    }
    return out
}

/// Reverb twin of `driveDelayModulated`.
func driveReverbModulated(_ engine: ReverbEffect, signal: [Float],
                          offsets: (Int) -> [(ModTarget, Double)],
                          blockSize: Int = 512, sampleRate: Int = 44100) -> [Float] {
    let table = ModOffsetTable(trackCount: 1)
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0, block = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        table.zero()
        for (t, v) in offsets(block) { table.set(v, track: 0, target: t) }
        engine.applyModulation(table.modulation(track: 0))
        var l = Array(signal[pos..<end]); var r = l
        engine.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: l)
        pos = end; block += 1
    }
    return out
}

/// Deterministic impulse + low-level noise + sine probe, 2 s.
func goldenProbeSignal(sr: Int = 44100) -> [Float] {
    var rng = SplitMix64(seed: 0xC0FFEE)
    var x = renderSine(freq: 220, amp: 0.3, seconds: 2, sr: Float(sr))
    x[0] += 0.9
    for i in 0..<x.count {
        x[i] += Float(Double(rng.next() % 2001) / 1000.0 - 1.0) * 0.05
    }
    return x
}

/// Full-depth 4 Hz sine on one target, one value per 512-sample block.
func sineOffsets(_ target: ModTarget, depth: Double = 1, hz: Double = 4,
                 blockSize: Int = 512, sr: Double = 44100) -> (Int) -> [(ModTarget, Double)] {
    { block in [(target, depth * sin(2 * .pi * hz * Double(block * blockSize) / sr))] }
}
```

Check the `SplitMix64` API in `Sources/GroovyBox/DSP/SplitMix64.swift` and adapt the two RNG lines (the initializer label and `next()`) to match it.

- [ ] **Step 2: Golden cases for the three delays (on unchanged code)**

Create `Tests/GroovyBoxTests/ModulationGoldenTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

/// Bit-identical guard for the LFO-all-targets migration: each effect's
/// output with zero offsets (hook called every block) must match the
/// fingerprint captured from the pre-migration code. See the plan's
/// "golden procedure". Never edit an `expected` value to make a
/// failing case pass after the effect changed -- that hides a regression.
@Suite("Modulation golden")
struct ModulationGoldenTests {

    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let make: @Sendable () -> any DelayEffect
        let params: [String: Double]
        let expected: UInt64
        var testDescription: String { name }
    }

    static let delayCases: [Case] = [
        Case(name: "euclid-default", make: { EuclideanDelay(sampleRate: 44100) },
             params: ["dl_steps": 16, "dl_taps": 5, "dl_time": 60, "dl_feedback": 0.4,
                      "dl_decay": 0.75, "dl_filter": 6000, "dl_mix": 0.5], expected: 0),
        Case(name: "euclid-wide", make: { EuclideanDelay(sampleRate: 44100) },
             params: ["dl_steps": 8, "dl_taps": 3, "dl_time": 180, "dl_feedback": 0.8,
                      "dl_decay": 0.95, "dl_filter": 2000, "dl_mix": 1], expected: 0),
        Case(name: "bbd-default", make: { BBDDelay(sampleRate: 44100) },
             params: ["dl_time": 200, "dl_feedback": 0.5, "dl_drive": 1.2, "dl_tone": 0.5,
                      "dl_lfo_rate": 0, "dl_lfo_depth": 0, "dl_chip": 0, "dl_mix": 0.5], expected: 0),
        Case(name: "bbd-pt2399-lfo", make: { BBDDelay(sampleRate: 44100) },
             params: ["dl_time": 600, "dl_feedback": 0.85, "dl_drive": 2.5, "dl_tone": 0.2,
                      "dl_lfo_rate": 3, "dl_lfo_depth": 0.3, "dl_chip": 3, "dl_mix": 0.8], expected: 0),
        Case(name: "pitch-default", make: { PitchShiftDelay(sampleRate: 44100) },
             params: ["dl_time": 200, "dl_shift": 7, "dl_feedback": 0.5, "dl_grain": 60,
                      "dl_filter": 12000, "dl_mix": 0.5], expected: 0),
        Case(name: "pitch-down", make: { PitchShiftDelay(sampleRate: 44100) },
             params: ["dl_time": 900, "dl_shift": -12, "dl_feedback": 0.8, "dl_grain": 110,
                      "dl_filter": 3000, "dl_mix": 1], expected: 0),
    ]

    @Test("delay: zero offsets are bit-identical to pre-migration", arguments: delayCases)
    func delayGolden(_ c: Case) {
        let e = c.make()
        e.updateParams(c.params)
        let out = driveDelayModulated(e, signal: goldenProbeSignal(), offsets: { _ in [] })
        let fp = fingerprint(out)
        #expect(fp == c.expected, "\(c.name): actual fingerprint \(fp)")
    }
}
```

Run it, paste the six printed fingerprints into the `expected:` fields, re-run until green, then commit:

```bash
git add Tests/GroovyBoxTests/DSPProbeHelpers.swift Tests/GroovyBoxTests/ModulationGoldenTests.swift
git commit -m "test: golden fingerprints for Euclidean, BBD, Pitch-Shift"
```

- [ ] **Step 3: Write the failing modulation tests**

Create `Tests/GroovyBoxTests/DelayModulationTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Delay modulation")
struct DelayModulationTests {

    static let sine = renderSine(freq: 220, amp: 0.5, seconds: 3, sr: 44100)
    // Clean 220 Hz at 0.5 moves at most ~0.016 per sample; pitch-bent
    // echoes at the slew limit stay well under 0.1. A click jumps > 0.3.
    static let clickThreshold: Float = 0.1

    @Test("SlewedLength moves at most maxStepPerSample and settles exactly")
    func slewBasics() {
        var s = SlewedLength(100)
        #expect(s.next(toward: 200) == 100.5)
        for _ in 0..<1000 { _ = s.next(toward: 200) }
        #expect(s.current == 200)
        #expect(s.isSettled(at: 200))
    }

    @Test("time sweep has no clicks", arguments: [1, 2, 4])
    func timeSweepNoClicks(type: Int) {
        let e: DelayEffect = type == 1 ? EuclideanDelay(sampleRate: 44100)
            : type == 2 ? BBDDelay(sampleRate: 44100) : PitchShiftDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = Double(type)
        p.dlFeedback = 0
        p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let out = driveDelayModulated(e, signal: Self.sine, offsets: sineOffsets(.dlTime))
        #expect(out.allSatisfy(\.isFinite))
        #expect(maxSampleJump(Array(out.dropFirst(44100))) < Self.clickThreshold, "type \(type)")
    }

    @Test("synced division modulation steps the division and glides")
    func syncedDivision() {
        let e = BBDDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = 2; p.dlSyncBBD = true; p.dlDivBBD = 5; p.dlFeedback = 0; p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let still = driveDelayModulated(e, signal: Self.sine, offsets: { _ in [] })
        let e2 = BBDDelay(sampleRate: 44100)
        e2.updateParams(p.delayParams(bpm: 120))
        let moved = driveDelayModulated(e2, signal: Self.sine, offsets: sineOffsets(.dlDivBBD))
        #expect(still != moved)
        #expect(maxSampleJump(Array(moved.dropFirst(44100))) < Self.clickThreshold)
    }

    @Test("max stacked modulation on every target stays finite and bounded", arguments: [1, 2, 4])
    func stress(type: Int) {
        let e: DelayEffect = type == 1 ? EuclideanDelay(sampleRate: 44100)
            : type == 2 ? BBDDelay(sampleRate: 44100) : PitchShiftDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = Double(type)
        e.updateParams(p.delayParams(bpm: 120))
        let targets = ModTarget.allCases.filter { $0.knob(delayType: type) != nil }
        let noise = (0..<(10 * 44100)).map { _ in Float.random(in: -0.8...0.8) }
        // +/-4 square at 8 Hz on every target (4 LFOs at full depth).
        let out = driveDelayModulated(e, signal: noise, offsets: { b in
            let v: Double = (b / 11) % 2 == 0 ? 4 : -4
            return targets.map { ($0, v) }
        })
        #expect(out.allSatisfy(\.isFinite))
        #expect(out.map { abs($0) }.max()! < 4)
    }

    @Test("slew returns to base after modulation stops (no click)")
    func slewReturnsToBaseAfterModulationStops() {
        let e = PitchShiftDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = 4; p.dlFeedback = 0; p.dlMix = 1; p.dlShift = 0
        e.updateParams(p.delayParams(bpm: 120))
        // Full positive offset for 1 s, then nothing.
        let out = driveDelayModulated(e, signal: Self.sine, offsets: { b in
            b < 86 ? [(.dlTime, 1)] : []
        })
        #expect(maxSampleJump(Array(out.dropFirst(22050))) < Self.clickThreshold)
    }

    @Test("binding survives a delay type switch")
    func bindingSurvivesTypeSwitch() {
        let proc = DelayProcessor()
        proc.updateType(1, sampleRate: 44100)
        let table = ModOffsetTable(trackCount: 1)
        table.set(0.5, track: 0, target: .dlDecay)  // Euclidean-only target
        proc.applyModulation(table.modulation(track: 0))
        proc.updateType(2, sampleRate: 44100)        // BBD ignores dlDecay
        proc.applyModulation(table.modulation(track: 0))
        var l = [Float](repeating: 0.1, count: 512), r = l
        proc.process(left: &l, right: &r, frameCount: 512, sampleRate: 44100)
        #expect(l.allSatisfy(\.isFinite))
    }

    @Test("continuous targets change the output", arguments: [
        (1, ModTarget.dlFeedback), (1, .dlDecay), (1, .dlFilter), (1, .dlMix),
        (2, .dlDrive), (2, .dlTone), (2, .dlLfoRate), (2, .dlLfoDepth), (2, .dlFeedback),
        (4, .dlShift), (4, .dlGrain), (4, .dlFilter), (4, .dlFeedback),
    ])
    func targetIsAudible(type: Int, target: ModTarget) {
        func run(_ off: Double) -> [Float] {
            let e: DelayEffect = type == 1 ? EuclideanDelay(sampleRate: 44100)
                : type == 2 ? BBDDelay(sampleRate: 44100) : PitchShiftDelay(sampleRate: 44100)
            var p = TrackFXUIState()
            p.delayType = Double(type)
            p.dlLfoDepth = 0.2  // so LFO rate is audible on BBD
            e.updateParams(p.delayParams(bpm: 120))
            return driveDelayModulated(e, signal: goldenProbeSignal(), offsets: { _ in [(target, off)] })
        }
        #expect(run(0) != run(0.4), "\(target) on type \(type) is not audible")
    }
}
```

- [ ] **Step 4: Run the tests and confirm they fail**

Run: `swift test --filter DelayModulation`
Expected: compile failure, `cannot find 'SlewedLength'`. Once that exists, the click, sync and audibility tests fail.

- [ ] **Step 5: Implement the primitive and the sync keys**

Create `Sources/GroovyBox/DSP/SlewedLength.swift`:

```swift
import Foundation

/// Slew-limited delay-line length for tape-style modulation: the read
/// position glides toward its target instead of jumping, so a modulated
/// time / size bends echo pitch rather than clicking. Moving the read
/// offset by d samples per sample plays back at ratio (1 - d); the 0.5
/// limit bounds the bend to between -1 octave and +7 semitones.
/// Allocation-free value type; one per delay line, owned by the effect.
struct SlewedLength {
    static let maxStepPerSample: Float = 0.5

    private(set) var current: Float

    init(_ value: Float) { current = value }

    mutating func reset(to value: Float) { current = value }

    /// Advance one sample toward `target`; returns the new length.
    /// `maxStep` lets an effect tighten the limit when several reads scale
    /// with this length (Euclidean taps read at `slot * length`).
    @inline(__always)
    mutating func next(toward target: Float, maxStep: Float = SlewedLength.maxStepPerSample) -> Float {
        let d = target - current
        current += d > maxStep ? maxStep : (d < -maxStep ? -maxStep : d)
        return current
    }

    /// True once `current` has reached `target` exactly; the effect may
    /// then return to its unmodulated (bit-identical) read path.
    @inline(__always)
    func isSettled(at target: Float) -> Bool { current == target }
}
```

In `TrackFXUIState.delayParams(bpm:)`, add the sync state for types 1, 2 and 4, after each `params["dl_time"] = ...` line, using that type's own sync flag and division field:

```swift
            params["dl_sync"] = dlSyncEuclid ? 1 : 0          // case 1; dlSyncBBD / dlSyncPitch in 2 / 4
            params["dl_div"] = dlDivEuclid                     // dlDivBBD / dlDivPitch in 2 / 4
            params["dl_bpm"] = bpm
```

If any `DelayWiringTests` assertion compares a whole params dictionary, add the three keys to its expected value. Assertions on individual keys need no change.

In `Sources/GroovyBox/DSP/DelayDivisions.swift`, add to `DelayDivision`:

```swift
    /// Effective delay time in ms under LFO modulation. Unsynced: the
    /// `dlTime` offset moves `baseMs` along the type's TIME knob. Synced:
    /// the division offset steps the division index (the TIME offset is
    /// ignored, its knob is hidden). Zero offsets return `baseMs` exactly.
    /// Audio-thread safe.
    static func modulatedMs(baseMs: Double, sync: Bool, div: Double, bpm: Double,
                            timeOffset: Double, divOffset: Double,
                            delayType: Int, divTarget: ModTarget) -> Double {
        if sync {
            guard divOffset != 0 else { return baseMs }
            let idx = divTarget.modulated(div, by: divOffset, delayType: delayType)
            return msAt(index: Int(idx), bpm: bpm)
        }
        return ModTarget.dlTime.modulated(baseMs, by: timeOffset, delayType: delayType)
    }
```

- [ ] **Step 6: Migrate the three delays**

The same rules apply to every effect in Tasks 5-8.

- **Read params into base fields.** `updateParams` keeps writing the existing typed fields. Those are now the **bases**; do not rename them. Also read `dl_sync`, `dl_div` and `dl_bpm` into `syncOn: Bool`, `divBase: Double` and `bpm: Double`, defaulting to `false`, `5` and `120`.
- **Copy offsets in the hook.** `applyModulation(_ mod: FXModulation)` copies the offsets the effect reads into a private `Offsets` struct of `Double`s, one field per target, all defaulting to 0. It must not compute anything that allocates.
- **Derive effective values in `process`.** At the top of `process`, derive each effective value as `ModTarget.X.modulated(Double(base), by: off.x, delayType: <this type>)`, converted to the field's type. Everything below then uses the effective values instead of the bases. A zero offset returns the base exactly, so the arithmetic downstream is unchanged and the golden tests stay green.
- **Glide line lengths.** Line-length values glide: each delay line owns a `SlewedLength`.
  - **Unmodulated path:** when the target's offset is 0 **and** the slew `isSettled(at:)` the unmodulated length, run the existing read code exactly as before, and keep the slew `reset(to:)` the current length every block.
  - **Modulated path:** otherwise, per sample, `let len = slew.next(toward: targetLen)` and read with `readLinear(offset: len)`.
- **`reset()` snaps the slews** to the base lengths and zeroes the offsets.
- **Add the targets to the picker.** Add the migrated targets to `ModTarget.implemented`.

Per effect:

**EuclideanDelay** (type 1). Targets: `dlMix`, `dlFeedback`, `dlDecay`, `dlFilter`, `dlTime`, `dlDivEuclid`.
- **Mix, feedback, filter:** effective `mix`, `feedback` and `lpCutoff` come from `modulated`.
- **Decay:** it changes the per-tap gains. Add a private `retuneGains(decay: Float)` that rewrites `tapGains[i] = pow(decay, Float(i))` for `i in 0..<tapCount` and recomputes `tapGainSum = max(1, sum)`, with no allocation. Call it in `process` only when the effective decay differs from the last value it was called with. Keep a `lastGainDecay: Float`, initialised in `rebuildTaps` to `tapDecay`.
- **Time:**
  - In `rebuildTaps`, also store each tap's slot multiple in a preallocated `tapSlots: [Int]` of 16: `i` for regular taps, `steps` for the slot-0 full-grid tap. Write back the same way as `tapOffsets`.
  - In `process`, compute `effMs = DelayDivision.modulatedMs(baseMs: Double(stepMs), sync: syncOn, div: divBase, bpm: bpm, timeOffset: off.time, divOffset: off.div, delayType: 1, divTarget: .dlDivEuclid)`.
  - Then `targetSpp = min(Float(effMs) * sr / 1000, Float((bufferCapacity - 1) / steps))`.
  - One `sppSlew: SlewedLength` (initialised to the base spp).
  - **Modulated path:** per sample `spp = sppSlew.next(toward: targetSpp, maxStep: SlewedLength.maxStepPerSample / Float(steps))`, and each tap reads `buffer.readLinear(offset: Float(tapSlots[ti]) * spp)`. The farthest tap sits at slot `steps`, so dividing the step by `steps` keeps every tap's read position within the 0.5 samples/sample limit. Skip the prev-tap crossfade (set `crossfadeRemain = 0`), because the glide replaces it.
  - **Unmodulated path:** the existing integer read and crossfade.
  - The unmodulated spp equals `Float(samplesPerStep)` from the last `rebuildTaps`, so store it as `baseSpp: Float` there and settle-check against it.

**BBDDelay** (type 2). Targets: `dlMix`, `dlFeedback`, `dlDrive`, `dlTone`, `dlLfoRate`, `dlLfoDepth`, `dlTime`, `dlDivBBD`.
- **Continuous targets:** effective values feed the existing per-block math (`denom`, `lpCutoffTone`, `lfoPhaseInc` and so on). The existing `updateParams` clamps (feedback ≤ 0.98, depth ≤ 0.5) still apply after `modulated`, because the knob ranges sit inside them.
- **Time:** `effMs` comes from `DelayDivision.modulatedMs(..., delayType: 2, divTarget: .dlDivBBD)`. Slew the delay in samples: `delaySlew.next(toward: Float(effMs) * sr / 1000)`.
- **Modulated path:** per sample, `fClockBase = stagesF / (delaySamples / sr)`. Compute `lpCoeff` once per block from the block-end target, so there is no per-sample `exp`.
- **Unmodulated path:** when settled with zero offsets, the existing per-block `fClockBase`.

**PitchShiftDelay** (type 4). Targets: `dlMix`, `dlFeedback`, `dlFilter`, `dlGrain` (continuous; spec ruling 3), `dlShift` (stepped), `dlTime`, `dlDivPitch`.
- **`delaySamples`:** it becomes a per-channel `SlewedLength` (L and R share one target). Grain resets read the slewed value at the moment of reset.
- **Paths:** the effective `delayMs` comes from `modulatedMs(..., delayType: 4, divTarget: .dlDivPitch)`. The existing code passes `delaySamples` into `processChannel` as a constant. On the modulated path, pass the target and advance the slew per sample inside the loop. On the settled, zero-offset path, keep passing the constant.

Add `.dlMix, .dlFeedback, .dlTime, .dlDivEuclid, .dlDivBBD, .dlDivPitch, .dlDecay, .dlFilter, .dlDrive, .dlTone, .dlLfoRate, .dlLfoDepth, .dlShift, .dlGrain` to `ModTarget.implemented`.

- [ ] **Step 7: Run the tests and confirm they pass**

Run: `swift test --filter "ModulationGolden|DelayModulation|DelayStability|DelayTests|EuclideanDelay|BBDDelay|DelayWiring|TypedParamsStress"`
Expected: PASS. The golden tests are unchanged and green.

Then run `swift test`. Expected: all pass.

Self-review every changed `process` and `applyModulation` for allocation: no `[` array literals, `map`, `append`, `Array(`, `String(`, or class `init`.

- [ ] **Step 8: Commit**

```bash
xcodegen generate
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: LFO modulation for Euclidean, BBD and Pitch-Shift delays"
```

---

### Task 6: Per-Band and Waveguide delays

**Files:**
- Modify: `Sources/GroovyBox/DSP/PerBandDelay.swift`, `Sources/GroovyBox/DSP/WaveguideDelay.swift`
- Modify: `Sources/GroovyBox/Models/ModTarget.swift` (`implemented`)
- Modify: `Tests/GroovyBoxTests/ModulationGoldenTests.swift`, `Tests/GroovyBoxTests/DelayModulationTests.swift`

**Interfaces:**
- Consumes: `SlewedLength`, the probe helpers, `ModTarget.modulated`, and the migration rules from Task 5 Step 6.
- Produces: `applyModulation` on `PerBandDelay` and `WaveguideDelay`.

- [ ] **Step 1: Golden cases on the unchanged code**

Add to `delayCases` in `ModulationGoldenTests`:

```swift
        Case(name: "perband-default", make: { PerBandDelay(sampleRate: 44100) },
             params: ["dl_bands": 3, "dl_base": 80, "dl_spread": 120, "dl_feedback": 0.4,
                      "dl_tilt": 0.85, "dl_filter": 6000, "dl_mix": 0.5], expected: 0),
        Case(name: "perband-4", make: { PerBandDelay(sampleRate: 44100) },
             params: ["dl_bands": 4, "dl_base": 300, "dl_spread": 400, "dl_feedback": 0.8,
                      "dl_tilt": 1.3, "dl_filter": 1500, "dl_mix": 1], expected: 0),
        Case(name: "waveguide-default", make: { WaveguideDelay(sampleRate: 44100) },
             params: ["dl_freq": 440, "dl_preset": 1, "dl_loss": 0.93, "dl_impedance": 2,
                      "dl_drive": 1.2, "dl_mix": 0.5], expected: 0),
        Case(name: "waveguide-metal", make: { WaveguideDelay(sampleRate: 44100) },
             params: ["dl_freq": 90, "dl_preset": 2, "dl_loss": 0.995, "dl_impedance": 3.5,
                      "dl_drive": 2.8, "dl_mix": 1], expected: 0),
```

Capture the fingerprints using the golden procedure from Task 5, then commit: `test: golden fingerprints for Per-Band and Waveguide`.

- [ ] **Step 2: Extend the failing tests**

In `DelayModulationTests`:
- Add a helper that builds the effect for any type 1...5, and use it everywhere `type == 1 ? ... :` chains appear:

  ```swift
      static func make(_ type: Int) -> DelayEffect {
          switch type {
          case 1: return EuclideanDelay(sampleRate: 44100)
          case 2: return BBDDelay(sampleRate: 44100)
          case 3: return PerBandDelay(sampleRate: 44100)
          case 4: return PitchShiftDelay(sampleRate: 44100)
          default: return WaveguideDelay(sampleRate: 44100)
          }
      }
  ```

- Add these tests:

  ```swift
      @Test("line-length sweeps have no clicks", arguments: [
          (3, ModTarget.dlBase), (3, .dlSpread), (5, .dlFreq),
      ])
      func lineLengthNoClicks(type: Int, target: ModTarget) {
          let e = Self.make(type)
          var p = TrackFXUIState()
          p.delayType = Double(type); p.dlFeedback = 0; p.dlMix = 1
          e.updateParams(p.delayParams(bpm: 120))
          let out = driveDelayModulated(e, signal: Self.sine, offsets: sineOffsets(target))
          #expect(out.allSatisfy(\.isFinite))
          #expect(maxSampleJump(Array(out.dropFirst(44100))) < Self.clickThreshold, "\(target)")
      }
  ```

- Extend `stress`'s arguments to `[1, 2, 3, 4, 5]`.
- Add these cases to `targetIsAudible`'s arguments: `(3, .dlTilt), (3, .dlFilter), (3, .dlFeedback), (3, .dlMix), (5, .dlLoss), (5, .dlImpedance), (5, .dlDrive), (5, .dlMix)`.

The Waveguide `dlFreq` sweep can ring loudly. If the click test fails on Waveguide because of resonance and not a discontinuity, lower its input to `amp: 0.1` for that argument only. Do **not** raise the threshold.

- [ ] **Step 3: Run the tests and confirm they fail**

Run: `swift test --filter DelayModulation`
Expected: the new cases FAIL.

- [ ] **Step 4: Implement**

Follow the migration rules from Task 5 Step 6.

**PerBandDelay** (type 3). Targets: `dlMix`, `dlFeedback`, `dlTilt`, `dlFilter` (continuous), `dlBase`, `dlSpread` (line length).
- **Continuous targets:** the effective feedback and tilt feed the existing per-band gain loop, including the 0.78 clamp. The effective filter feeds `lpCoeff`.
- **Line-length targets:** keep four preallocated `SlewedLength` fields `bandSlew0...3`. Use a fixed tuple or four named fields, not an array created in `process`. The target for band i is `min(Float((effBase + spread_i) * sr / 1000), Float(maxSamples - 1))`.
  - **Modulated path:** read `bands[b].bufL.readLinear(offset: slew_b)`.
  - **Unmodulated path:** the existing integer `read(offset: delaySamples(b))`.
- **Pre-existing allocation:** `rebuild(bandCount:)` allocates through `map`, and is called from `process` when `n` changes. That is not introduced here and `dl_bands` is never a target, so leave it. Add one line to TODO.md (Task 9 does the docs): "PerBandDelay rebuilds band state on the audio thread when BANDS changes."

**WaveguideDelay** (type 5). Targets: `dlMix`, `dlDrive`, `dlImpedance`, `dlLoss` (continuous), `dlFreq` (line length).
- **Continuous targets:** effective values feed the existing per-block math. `lineGains` is already recomputed every block.
- **Line-length target:** the `readOffsets[i]` targets come from the effective freq through the existing formula. Add four `SlewedLength` fields, one per line.
  - **Modulated path:** per sample, `let o0 = slew0.next(toward: readOffsets[0])` (and so on), then `lines[0].readLinear(offset: o0)`.
  - **Unmodulated path:** the existing reads.
  - The `cachedFreq` recompute must use the effective freq, so the targets move with the LFO. On the unmodulated path the effective freq equals the base, so the cache behaves exactly as before.
- **Pre-existing allocation:** `hfState = [0, 0, 0, 0]` in the NaN flush allocates. Change it to `for i in 0..<4 { hfState[i] = 0 }`; that is behaviour-identical. Do the same in `reset()`.

Add `.dlBase, .dlSpread, .dlTilt, .dlFreq, .dlLoss, .dlImpedance` to `ModTarget.implemented`.

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `swift test --filter "ModulationGolden|DelayModulation|DelayStability|DelayTests|WaveguideDelay|TypedParamsStress"`
Expected: PASS.

Then run `swift test`. Do the allocation self-review as in Task 5.

- [ ] **Step 6: Commit**

```bash
git add -A Sources Tests
git commit -m "feat: LFO modulation for Per-Band and Waveguide delays"
```

---

### Task 7: Diffusion, FDN and Plate reverbs

**Files:**
- Modify: `Sources/GroovyBox/DSP/DiffusionReverb.swift`, `FDNReverb.swift`, `PlateReverb.swift`
- Modify: `Sources/GroovyBox/Models/ModTarget.swift` (`implemented`)
- Modify: `Tests/GroovyBoxTests/ModulationGoldenTests.swift`
- Test: `Tests/GroovyBoxTests/ReverbModulationTests.swift`

**Interfaces:**
- Consumes: `SlewedLength`, `driveReverbModulated`, `fingerprint`, `goldenProbeSignal`, `sineOffsets`, `maxSampleJump`, and the migration rules from Task 5 Step 6.
- Produces: `applyModulation` on the three reverbs, and `ReverbModulationTests.make(_ type: Int) -> ReverbEffect`, which Task 8 extends.

- [ ] **Step 1: Golden cases on the unchanged code**

Add a reverb case list and test to `ModulationGoldenTests`:

```swift
    struct RvCase: Sendable, CustomTestStringConvertible {
        let name: String
        let make: @Sendable () -> any ReverbEffect
        let params: [String: Double]
        let expected: UInt64
        var testDescription: String { name }
    }

    static let reverbCases: [RvCase] = [
        RvCase(name: "fdn-default", make: { FDNReverb(sampleRate: 44100) },
               params: ["rv_size": 1, "rv_predelay": 12, "rv_decay": 2.5, "rv_damping": 0.4,
                        "rv_diffusion": 0.65, "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.3], expected: 0),
        RvCase(name: "fdn-big", make: { FDNReverb(sampleRate: 44100) },
               params: ["rv_size": 2.7, "rv_predelay": 80, "rv_decay": 12, "rv_damping": 0.1,
                        "rv_diffusion": 0.9, "rv_low_cut": 300, "rv_high_cut": 3000, "rv_mix": 1], expected: 0),
        RvCase(name: "diffusion-default", make: { DiffusionReverb(sampleRate: 44100) },
               params: ["rv_size": 1, "rv_decay": 2.5, "rv_diffusion": 0.65, "rv_damping": 0.4,
                        "rv_mod": 0.2, "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.3], expected: 0),
        RvCase(name: "diffusion-mod", make: { DiffusionReverb(sampleRate: 44100) },
               params: ["rv_size": 1.8, "rv_decay": 6, "rv_diffusion": 1, "rv_damping": 0.8,
                        "rv_mod": 1, "rv_low_cut": 200, "rv_high_cut": 15000, "rv_mix": 1], expected: 0),
        RvCase(name: "plate-default", make: { PlateReverb(sampleRate: 44100) },
               params: ["rv_size": 1, "rv_decay": 2.5, "rv_damping": 0.4, "rv_diffusion": 0.65,
                        "rv_mod": 0.2, "rv_low_cut": 80, "rv_mix": 0.3], expected: 0),
        RvCase(name: "plate-small", make: { PlateReverb(sampleRate: 44100) },
               params: ["rv_size": 0.35, "rv_decay": 0.6, "rv_damping": 0.9, "rv_diffusion": 0.2,
                        "rv_mod": 0.9, "rv_low_cut": 450, "rv_mix": 1], expected: 0),
    ]

    @Test("reverb: zero offsets are bit-identical to pre-migration", arguments: reverbCases)
    func reverbGolden(_ c: RvCase) {
        let e = c.make()
        e.updateParams(c.params)
        let out = driveReverbModulated(e, signal: goldenProbeSignal(), offsets: { _ in [] })
        let fp = fingerprint(out)
        #expect(fp == c.expected, "\(c.name): actual fingerprint \(fp)")
    }
```

Capture the fingerprints, then commit: `test: golden fingerprints for FDN, Diffusion, Plate`.

- [ ] **Step 2: Write the failing tests**

Create `Tests/GroovyBoxTests/ReverbModulationTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Reverb modulation")
struct ReverbModulationTests {

    static let sine = renderSine(freq: 220, amp: 0.5, seconds: 3, sr: 44100)
    static let clickThreshold: Float = 0.1

    static func make(_ type: Int) -> ReverbEffect {
        switch type {
        case 1: return FDNReverb(sampleRate: 44100)
        case 2: return SpringReverb(sampleRate: 44100)
        case 3: return DiffusionReverb(sampleRate: 44100)
        case 4: return GranularReverb(sampleRate: 44100)
        case 5: return PlateReverb(sampleRate: 44100)
        default: return ModalReverb(sampleRate: 44100)
        }
    }

    static func configured(_ type: Int, mix: Double = 1) -> ReverbEffect {
        let e = make(type)
        var p = TrackFXUIState()
        p.reverbType = Double(type)
        p.rvMix = mix
        e.updateParams(p.reverbParams)
        return e
    }

    @Test("line-length sweeps have no clicks", arguments: [
        (1, ModTarget.rvSize), (1, .rvPredelay), (3, .rvSize), (5, .rvSize),
    ])
    func lineLengthNoClicks(type: Int, target: ModTarget) {
        let out = driveReverbModulated(Self.configured(type), signal: Self.sine,
                                       offsets: sineOffsets(target))
        #expect(out.allSatisfy(\.isFinite))
        #expect(maxSampleJump(Array(out.dropFirst(44100))) < Self.clickThreshold, "\(target) on \(type)")
    }

    @Test("max stacked modulation stays finite and bounded", arguments: [1, 3, 5])
    func stress(type: Int) {
        let e = Self.configured(type, mix: 0.5)
        let targets = ModTarget.allCases.filter { $0.knob(reverbType: type) != nil }
        let noise = (0..<(10 * 44100)).map { _ in Float.random(in: -0.8...0.8) }
        let out = driveReverbModulated(e, signal: noise, offsets: { b in
            let v: Double = (b / 11) % 2 == 0 ? 4 : -4
            return targets.map { ($0, v) }
        })
        #expect(out.allSatisfy(\.isFinite))
        #expect(out.map { abs($0) }.max()! < 4)
    }

    @Test("every target changes the output", arguments: [
        (1, ModTarget.rvMix), (1, .rvDecay), (1, .rvDamping), (1, .rvDiffusion),
        (1, .rvLowCut), (1, .rvHighCut), (1, .rvSize), (1, .rvPredelay),
        (3, .rvMod), (3, .rvSize), (3, .rvHighCut),
        (5, .rvMod), (5, .rvSize), (5, .rvDecay), (5, .rvLowCut),
    ])
    func targetIsAudible(type: Int, target: ModTarget) {
        func run(_ off: Double) -> [Float] {
            driveReverbModulated(Self.configured(type, mix: 0.5), signal: goldenProbeSignal(),
                                 offsets: { _ in [(target, off)] })
        }
        #expect(run(0) != run(0.4), "\(target) on \(type) is not audible")
    }
}
```

- [ ] **Step 3: Run the tests and confirm they fail**

Run: `swift test --filter ReverbModulation`
Expected: the cases FAIL. Note that `targetIsAudible` cases for the default no-op hook compare equal.

- [ ] **Step 4: Implement**

Follow the migration rules from Task 5 Step 6, using `reverbType:` in `modulated`.

**FDNReverb** (type 1). Targets: `rvMix`, `rvDecay`, `rvDamping`, `rvDiffusion`, `rvLowCut`, `rvHighCut` (continuous), `rvSize`, `rvPredelay` (line length).
- **Size and decay:** the effective size and decay go into the existing `size != cachedSize || decayS != cachedDecayS` recompute. That keeps the integer `lineLengths` and `lineGains` as the **targets**.
- **Slews:** add 8 `SlewedLength` (one per FDN line) plus one for predelay.
  - **Modulated path** (any size or predelay offset, or a slew not yet settled): read `lines[i].readLinear(offset: slew_i.next(toward: Float(lineLengths[i])))`, and likewise for predelay.
  - **Unmodulated path:** the existing integer reads.
- **Decay:** a decay offset changes only `lineGains`, which are per-line multipliers. That is continuous and needs no slew.

**DiffusionReverb** (type 3). Targets: `rvMix`, `rvDecay`, `rvDiffusion`, `rvDamping`, `rvMod`, `rvLowCut`, `rvHighCut` (continuous), `rvSize` (line length).
- **Slews:** 4 comb slews, 2 allpass slews and 1 decorrelator slew, against the recomputed `combLengths`, `allpassLengths` and `decorrLength`.
- **Mod path:** the existing MOD LFO already reads combs at a fractional offset. Add the slewed length to that read, so the modulated offset = slewed length + mod offset, through `readLinear`.
- **Pre-existing allocation:** if `process` reaches the `(0..<4).map` at line ~245 (the debug or diagnostic accessor), leave it if it is not called from `process`, and confirm with grep.

**PlateReverb** (type 5). Targets: `rvMix`, `rvDecay`, `rvDamping`, `rvDiffusion`, `rvMod`, `rvLowCut` (continuous), `rvSize` (line length).
- **Size:** the effective size drives the existing `size != cachedSize` block.
- **Slews:** 4 input-allpass slews, plus slews for `scaledTankLength`, `scaledTankApL` and `scaledTankApR`.
- **Tank feedback:** `tankFb` is derived from `loopPeriod`. Under modulation, compute it from the **targets** once per block, as the existing code does.

Add `.rvMix, .rvDecay, .rvSize, .rvPredelay, .rvDamping, .rvDiffusion, .rvLowCut, .rvHighCut, .rvMod` to `ModTarget.implemented`.

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `swift test --filter "ModulationGolden|ReverbModulation|ReverbTests|ReverbCalibration|TypedParamsStress"`
Expected: PASS.

Then run `swift test`. Do the allocation self-review.

- [ ] **Step 6: Commit**

```bash
git add -A Sources Tests
git commit -m "feat: LFO modulation for FDN, Diffusion and Plate reverbs"
```

---

### Task 8: Granular, Modal and Spring reverbs

**Files:**
- Modify: `Sources/GroovyBox/DSP/GranularReverb.swift`, `ModalReverb.swift`, `SpringReverb.swift`
- Modify: `Sources/GroovyBox/Models/ModTarget.swift` (`implemented`)
- Modify: `Tests/GroovyBoxTests/ModulationGoldenTests.swift`, `Tests/GroovyBoxTests/ReverbModulationTests.swift`

**Interfaces:**
- Consumes: everything Task 7 consumes, plus `ReverbModulationTests.make` and `.configured`.
- Produces: `applyModulation` on the three reverbs.

- [ ] **Step 1: Golden cases on the unchanged code**

Add to `reverbCases`:

```swift
        RvCase(name: "spring-default", make: { SpringReverb(sampleRate: 44100) },
               params: ["rv_tension": 0.5, "rv_decay": 2.5, "rv_bounce": 0.3, "rv_tone": 0.55,
                        "rv_damping": 0.4, "rv_drive": 1.2, "rv_mix": 0.3], expected: 0),
        RvCase(name: "spring-tight", make: { SpringReverb(sampleRate: 44100) },
               params: ["rv_tension": 0.95, "rv_decay": 6, "rv_bounce": 0.9, "rv_tone": 0.1,
                        "rv_damping": 0.1, "rv_drive": 2.7, "rv_mix": 1], expected: 0),
        RvCase(name: "granular-default", make: { GranularReverb(sampleRate: 44100) },
               params: ["rv_size": 1, "rv_density": 0.6, "rv_grain": 120, "rv_decay": 2.5,
                        "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 0.3], expected: 0),
        RvCase(name: "modal-default", make: { ModalReverb(sampleRate: 44100) },
               params: ["rv_decay": 2.5, "rv_damping": 0.4, "rv_tone": 0.55, "rv_modes": 0,
                        "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 0.3], expected: 0),
        RvCase(name: "modal-cymbal", make: { ModalReverb(sampleRate: 44100) },
               params: ["rv_decay": 7, "rv_damping": 0.1, "rv_tone": 900, "rv_modes": 3,
                        "rv_inharm": 0.9, "rv_drive": 2.5, "rv_mix": 1], expected: 0),
```

**Granular uses randomness.** Check `GranularReverb` for an RNG: `grep -n "random" Sources/GroovyBox/DSP/GranularReverb.swift`.
- If it uses `Float.random` or the system generator, the fingerprint is not reproducible. In that case:
  - add an internal seeded `SplitMix64` field that `reset()` re-seeds to a fixed constant;
  - make it a separate preparatory commit, `refactor: seeded RNG in GranularReverb`, before capturing its golden value.
- Run the existing `ModalGranularTests` after that refactor to confirm nothing else depended on the old RNG.
- Record in the commit body that this changes Granular's grain pattern, but not its statistics.

Capture the fingerprints, then commit: `test: golden fingerprints for Spring, Granular, Modal`.

- [ ] **Step 2: Extend the failing tests**

In `ReverbModulationTests`:
- Add `(2, .rvTension)` to `lineLengthNoClicks`'s arguments.
- Extend `stress`'s arguments to `[1, 2, 3, 4, 5, 6]`.
- Add to `targetIsAudible`'s arguments:

  ```swift
          (2, .rvTension), (2, .rvBounce), (2, .rvTone), (2, .rvDrive), (2, .rvDecay),
          (4, .rvSize), (4, .rvDensity), (4, .rvGrain), (4, .rvPitch), (4, .rvSpread),
          (6, .rvTone), (6, .rvInharm), (6, .rvDrive), (6, .rvDamping),
  ```

- [ ] **Step 3: Run the tests and confirm they fail**

Run: `swift test --filter ReverbModulation`
Expected: the new cases FAIL.

- [ ] **Step 4: Implement**

Follow the migration rules from Task 5 Step 6.

**GranularReverb** (type 4). All targets are continuous or stepped (spec ruling 3): `rvSize` (grain spawn range), `rvDensity`, `rvGrain`, `rvDecay`, `rvSpread`, `rvMix`, `rvPitch` (stepped). Effective values feed the existing per-block derivations. No slews are needed: grains already in flight keep their own state.

**ModalReverb** (type 6). Targets: `rvTone`, `rvInharm`, `rvDecay`, `rvDamping`, `rvDrive`, `rvMix`.
- **Bank rebuild:** the effective tone, inharm, decay and damping go into the existing cache check that triggers `rebuildBank`. That is state-preserving (`updateCoefficients(from:)`), so a sweep retunes the ringing modes without clearing them.
- **Verify `rebuildBank` does not allocate:** `ModalReverb.modeSets[preset]` reads a stored array (a retain, not an allocation). `enumerated()` does not allocate. If anything in it does allocate, hoist it into `init`.

**SpringReverb** (type 2). Targets: `rvTension` (line length), `rvDecay`, `rvBounce`, `rvTone`, `rvDamping`, `rvDrive`, `rvMix`.
- **Fix the pre-existing allocation first** (same commit): `process` computes `rawChainLength` with `ReverbPrimes.springAllpassLengths.map { ... }.reduce(...)` (lines ~81-83) every block. Compute it once in `init` into `private let rawChainLength: Float`, and use `rawChainLength * tensionScale * sr / 44100` in `process`. This is behaviour-identical, and the golden test proves it.
- **Tension:** the effective tension drives the existing `tension != cachedTension` recompute of `springLengths` (the targets). Keep 12 `SlewedLength` fields (3 springs x 4 stages) as a preallocated `[SlewedLength]` of 12, created in `init`, and index them `s * 4 + j`.
  - **Modulated path:** `springBuffers[s][j].readLinear(offset: slews[s * 4 + j].next(toward: Float(springLengths[s][j])))`.
  - **Unmodulated path:** the existing integer reads.

Add `.rvDensity, .rvGrain, .rvPitch, .rvSpread, .rvDrive, .rvInharm, .rvTone, .rvTension, .rvBounce` to `ModTarget.implemented`.

All 46 targets are now implemented. In `ModTarget.swift`, replace the `implemented` literal with:

```swift
    /// Targets whose audio path is wired. The picker hides the rest.
    static let implemented: Set<ModTarget> = Set(allCases)
```

Then add this test to `ModTargetTests`:

```swift
    @Test("every target is implemented")
    func allImplemented() {
        #expect(ModTarget.allCases.allSatisfy(\.isImplemented))
    }
```

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `swift test --filter "ModulationGolden|ReverbModulation|ReverbTests|ModalGranular|ReverbCalibration|TypedParamsStress|ModTarget"`
Expected: PASS.

Then run `swift test`. Do the allocation self-review.

- [ ] **Step 6: Commit**

```bash
git add -A Sources Tests
git commit -m "feat: LFO modulation for Spring, Granular and Modal reverbs"
```

---

### Task 9: Assign rings and halos on every knob, texts, docs

**Files:**
- Modify: `Sources/GroovyBox/Views/FX/FXControls.swift` (`modulationLookup(trackIndex:kind:)` takes `ModTarget`; add the `ModKnobView` convenience)
- Modify: `Sources/GroovyBox/Views/FX/DelaySection.swift`, `ReverbSection.swift`, `TrackFXSections.swift` (every bindable knob gets its range and curve from `ModTarget`, a halo and an assign ring)
- Modify: `Sources/GroovyBox/Views/FX/FXPanel.swift` (pass `engine`, `trackIndex` and `assigning` into the delay and reverb sections, the same way the filter and crush sections already get them)
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift` (optional `engine`; LEVEL knob with halo and ring) and `Sources/GroovyBox/Views/EditorPanel.swift:228` (pass the engine)
- Modify: `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift` (`ring: AssignRing` parameter: `.knob` or `.rect`)
- Modify: `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` (rect rings on the fader, pan and spread)
- Modify: `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift:14`, `LFODetailView.swift:94` (texts)
- Modify docs:
  - `docs/engines/DELAY_EFFECTS.md` and `docs/engines/REVERB_EFFECTS.md` (modulation tables)
  - `docs/UI_GUIDELINES.md` (assign ring convention)
  - `README.md` (feature list)
  - `TODO.md`
  - `docs/plans/2026-10-09-lfo-all-targets-design.md` (rulings, status)

**Interfaces:**
- Consumes: `ModTarget.knob(delayType:reverbType:)`, `SequencerEngine.modulationLookup`, `.assignableTarget`.
- Produces:
  - `enum AssignRing { case knob, rect }`.
  - `assignableTarget(_:engine:enabled:ring:)`.
  - `ModKnobView`, a `KnobView` wrapper that takes `ModTarget` plus a track and reads its range and curve from the table.

- [ ] **Step 1: Add `ModKnobView` and the ring shape**

In `FXControls.swift`:
- Change `modulationLookup(trackIndex: Int, kind: LFOParamKind)` to `kind: ModTarget`.
- Add this view:

```swift
/// KnobView for a modulatable track-FX control: range and curve come from
/// `ModTarget.knob(...)` (so the knob, its halo and the audio path share
/// one table), and it carries the live halo plus the assign-mode ring.
struct ModKnobView: View {
    let label: String
    var displayLabel: String? = nil
    let target: ModTarget
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    let engine: SequencerEngine
    let keyPath: WritableKeyPath<TrackFXUIState, Double> & Sendable
    let color: Color
    var unit: String? = nil
    var valueScale: Double = 1
    var help: String? = nil
    var assigning: Bool = true

    var body: some View {
        let fx = patternView.trackFX(track)
        let knob = target.knob(delayType: Int(fx.delayType), reverbType: Int(fx.reverbType))
            ?? ModKnob(0...1)
        KnobView(label: label, displayLabel: displayLabel,
                 value: patternView.fxBinding(track, keyPath),
                 range: knob.range, color: color, curve: knob.curve,
                 unit: unit, valueScale: valueScale, help: help,
                 modulationLookup: engine.modulationLookup(trackIndex: trackIndex, kind: target))
            .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: target),
                              engine: engine, enabled: assigning)
    }
}
```

Check the `KnobView` initializer's argument order and labels against `KnobView.swift`. Its properties are memberwise: `label`, `displayLabel`, `value`, `range`, `color`, `curve`, `unit`, `valueScale`, `help`, `modulationLookup`. Match that order.

In `AssignableTargetModifier.swift`:
- Add `enum AssignRing { case knob, rect }`.
- Add a `var ring: AssignRing = .knob` property and a `ring:` parameter, defaulting to `.knob`, on the `assignableTarget` extension.
- For `.rect`, draw `RoundedRectangle(cornerRadius: 6).stroke(Color.green, lineWidth: 2)` with the same shadow, sized to the content (`.padding(-3)`), instead of the 56 pt circle.

- [ ] **Step 2: Convert the knobs**

**`TrackFXSections.swift`:**
- Replace the four filter and crush `KnobView(...)` + `.assignableTarget(...)` pairs with `ModKnobView`, keeping each one's `label`, `unit`, `help` and `displayLabel` as they are today.
- Give the stutter LEN knob a `ModKnobView` with `target: .stutterLen` and `keyPath: \.stutterLen`, keeping its `displayLabel`.
- The stutter section needs `engine`, `trackIndex` and `assigning` parameters, wired the same way the filter section gets them.

**Reveal rule (spec UI section):** in assign mode, the Stutter section shows its LEN knob dimmed even when stutter is off, the same way Filter and Crush already do. Copy the filter section's existing `assigning`-reveal pattern.

**`DelaySection.swift` and `ReverbSection.swift`:**
- Add `engine: SequencerEngine`, `trackIndex: Int` and `assigning: Bool` properties.
- Replace every `KnobView(...)` for a field that has a `ModTarget` with `ModKnobView`. Keep each knob's label, unit, `valueScale`, `help` and `displayLabel` (Waveguide DECAY, the synced TIME knobs) unchanged. Map the `\.dl*` / `\.rv*` keypaths to the `ModTarget` case of the same name:

  | Keypath | Target |
  |---|---|
  | `\.dlTime` | `.dlTime` |
  | `\.dlDivEuclid` / `\.dlDivBBD` / `\.dlDivPitch` | the matching div target |
  | `\.dlLoss` | `.dlLoss` |
  | `\.rvLowCut` / `\.rvHighCut` | `.rvLowCut` / `.rvHighCut` |

- **Not targets:** STEPS and TAPS are structural. Keep them as plain `KnobView` with their current ranges.
- The `LabeledMenu`s (CHIP, BANDS, SHIFT, PRESET, MODES) stay as they are (spec ruling 5).

**`FXPanel.swift`:** pass the new arguments into `DelaySection` and `ReverbSection` with the same expressions it uses for the filter section. In MASTER view, `assigning` is `false`, which is the existing rule.

**`SoundEditor.swift`:**
- Add `var engine: SequencerEngine? = nil`.
- On the LEVEL knob:
  - pass `modulationLookup: engine?.modulationLookup(trackIndex: idx, kind: .gain)`, where `idx = Const.tracks.firstIndex(of: track) ?? 0`;
  - when `engine` is non-nil, wrap the knob in `.assignableTarget(LFOTarget(trackIndex: idx, kind: .gain), engine: engine)`. Use an `if let` view branch.

**`EditorPanel.swift:228`:** pass `engine: engine` into `SoundEditor(...)`. Use whatever the panel's engine property is named.

**`ChannelStrip.swift`:**
- Wrap `VerticalFader` in `.assignableTarget(LFOTarget(trackIndex: idx, kind: .gain), engine: engine, ring: .rect)`.
- Wrap `PanIndicator` in the same, with `.pan`.
- Wrap `PanSpreadIndicator` in the same, with `.panSpread`.
- If `ChannelStrip` has no `engine`, thread it in from `MixerWindow`, which has one: `grep -n "engine" Sources/GroovyBox/Views/Mixer/MixerWindow.swift`.

**Texts:**
- `AssignmentBanner.swift:14` becomes `"Assigning LFO \(i + 1) -- click a knob with a green ring to bind"`.
- `LFODetailView.swift:94` becomes `"Click a knob with a green ring in the main window or the mixer"`.

- [ ] **Step 3: Build and run the full suite**

Run `swift build`, then `swift test`. Expected: all pass. This task changes views only, so the tests guard against regressions.

- [ ] **Step 4: Manual verification**

Run `swift run`, then:

1. Enable LFO 1 at 2 Hz, sine.
2. Click "+ Add binding", then click the Euclidean delay TIME knob. Echoes bend in pitch, the halo moves, and there are no clicks.
3. Bind reverb SIZE on an FDN reverb. The tail smears smoothly.
4. Bind BBD DRIVE. The colour changes and the level stays steady.
5. Bind the LEVEL knob. You get tremolo, and the halo shows on LEVEL.
6. Open the mixer (Cmd+Shift+M), click "+ Add binding", then click a pan dial. You get auto-pan, and the fader, pan and spread show green rect rings.
7. In the binding row's menu, pick Delay > Waveguide > Delay freq "(inactive)" while the delay is Euclidean. The binding is kept. Switch the delay to Waveguide: the resonance sweeps.
8. Turn stutter off, then bind its LEN knob in assign mode. Stutter switches on and the loop length follows the LFO.
9. Save a preset, quit, relaunch, and load it. All the bindings come back.

Record in the commit body any step that does not behave as described, instead of silently skipping it.

- [ ] **Step 4b: Run the app-driving checks**

Use the `run` skill if it is available to screenshot the FX panel in assign mode and confirm the rings. If it is not available, the manual check above covers it.

- [ ] **Step 5: Docs**

**`docs/engines/DELAY_EFFECTS.md` and `REVERB_EFFECTS.md`:** add a "LFO modulation" subsection per effect, listing its targets and behaviour (continuous / line length / stepped) as `ModTarget.knob` and `.behaviour` define them. Mention the tape-style glide (0.5 samples/sample, -1 octave to +7 semitones).

**`docs/UI_GUIDELINES.md`:** under the modulation or assign-mode section, document:
- every modulatable knob uses `ModKnobView`, which reads its range and curve from `ModTarget` and is never hard-coded;
- non-knob controls get `.assignableTarget(..., ring: .rect)` and no halo;
- menus are not click-bind targets.

**`README.md`:** in the features list, the LFO line becomes "4 LFOs, each with up to 4 bindings to any track FX knob, track level, pan or pan spread".

**`TODO.md`:**
- tick the "LFO destinations: all engine params and FX" item for part A, and note that synth params within a hit are sub-project B;
- add "Offline export ignores LFO modulation (live only)";
- add "PerBandDelay rebuilds band state on the audio thread when BANDS changes".

**`docs/plans/2026-10-09-lfo-all-targets-design.md`:**
- set `Status: implemented 2026-10-xx (plan: docs/plans/2026-10-09-lfo-all-targets-plan.md)`, using the actual date;
- add a "Rulings during planning" section that copies rulings 1-8 from this plan;
- fix the classification table rows these rulings change: `dlSpread` line length, `rvTension` line length, `dlGrain` continuous, Granular `rvSize` continuous, and `dlFeedback` without Waveguide.

- [ ] **Step 6: Commit**

```bash
xcodegen generate
git add -A Sources docs README.md TODO.md GroovyBox.xcodeproj
git commit -m "feat: click-to-bind and halos on every FX knob, level and mixer"
```

---

### Task 10: Assign-mode focus (dim and block non-mappable controls, "LFO n" tag)

Added after spec review, at the user's request (2026-10-12): while assigning, it must be obvious what can and cannot take an LFO. The spec's "Assign-mode focus" section is the requirement.

**Files:**
- Create: `Sources/GroovyBox/Views/Routing/AssignFocus.swift` (environment key + `.notMappable()` modifier)
- Modify: `Sources/GroovyBox/Models/ModulationAssignState.swift` (`isBoundToAssigning(_:on:)`; `commit` ignores an already-bound target)
- Modify: `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift` ("LFO n" tag)
- Modify: `Sources/GroovyBox/ContentView.swift`, `Sources/GroovyBox/Views/Mixer/MixerWindow.swift` (set the environment flag)
- Modify (apply `.notMappable()`):
  - `Sources/GroovyBox/ContentView.swift` (sequencer grid)
  - `Sources/GroovyBox/Views/EditorPanel.swift` (PITCH / RHYTHM tabs, rhythm + engine + roll + sound-preset row, step rows, pitch editor, algorithm controls)
  - `Sources/GroovyBox/Views/SoundEditor.swift` (engine parameter grid, not LEVEL)
  - `Sources/GroovyBox/Views/FX/FXPanel.swift` (MASTER button)
  - `Sources/GroovyBox/Views/FX/TrackFXSections.swift` (filter TYPE menu)
  - `Sources/GroovyBox/Views/FX/DelaySection.swift` (STEPS, TAPS, SYNC toggles, CHIP / BANDS / SHIFT / PRESET menus)
  - `Sources/GroovyBox/Views/FX/ReverbSection.swift` (MODES menu)
  - `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` (FX badges, mute / solo)
  - `Sources/GroovyBox/Views/Mixer/MixerWindow.swift` (master strip)
- Modify: `Sources/GroovyBox/Views/FX/DelaySection.swift`, `ReverbSection.swift` ("Turn on to map" hint)
- Modify: `docs/UI_GUIDELINES.md`
- Test: `Tests/GroovyBoxTests/ModulationAssignStateTests.swift`

**Interfaces:**
- Consumes: `ModulationAssignState.assigningLFO`, `AssignableTargetModifier` (Task 9 version, with `ring:`), `LFOTarget`.
- Produces:
  - `EnvironmentValues.assignFocus: Bool`
  - `View.notMappable() -> some View`
  - `ModulationAssignState.isBoundToAssigning(_ target: LFOTarget, on engine: SequencerEngine) -> Bool`

**What stays live while assigning:** everything you need to navigate to a target or hear the result:
- the editor track selector, the SOUND / FX tabs and the editor close button;
- the FILTER / CRUSH / STUTTER / DELAY / REVERB pills and the delay / reverb type chips;
- the toolbar transport, so you can play while mapping (this deliberately revises the "transport dimmed" idea from the conversation).

**What becomes dimmed and inert:** everything else. Opacity 0.35 plus `.disabled(true)`, so clicks, drags and keyboard focus are all blocked.

- [ ] **Step 1: Write the failing tests**

Add to `Tests/GroovyBoxTests/ModulationAssignStateTests.swift`:

```swift
    @Test("isBoundToAssigning reflects only the assigning LFO's bindings")
    @MainActor
    func boundToAssigning() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 1, kind: .dlMix)
        engine.lfos[2].bindings = [LFOBinding(target: target, depth: 0.5)]
        #expect(!state.isBoundToAssigning(target, on: engine), "idle: never bound")
        state.begin(forLFOIndex: 2)
        #expect(state.isBoundToAssigning(target, on: engine))
        state.cancel()
        state.begin(forLFOIndex: 0)
        #expect(!state.isBoundToAssigning(target, on: engine), "bound to LFO 3, not LFO 1")
    }

    @Test("commit on an already-bound target adds no duplicate and exits")
    @MainActor
    func commitNoDuplicate() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.lfos[0].bindings = [LFOBinding(target: target, depth: 0.3)]
        state.begin(forLFOIndex: 0)
        state.commit(target: target, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].depth == 0.3, "existing depth untouched")
        #expect(state.assigningLFO == nil)
    }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `swift test --filter ModulationAssignState`
Expected: a compile failure (`isBoundToAssigning` is missing). Once it compiles, `commitNoDuplicate` fails with count 2.

- [ ] **Step 3: Implement the state helpers**

In `ModulationAssignState`, add:

```swift
    /// True when assign-mode is active and the assigning LFO already has
    /// a binding to `target`. Drives the "LFO n" tag on that knob.
    @MainActor func isBoundToAssigning(_ target: LFOTarget, on engine: SequencerEngine) -> Bool {
        guard let i = assigningLFO, i < engine.lfos.count else { return false }
        return engine.lfos[i].bindings.contains { $0.target == target }
    }
```

In `commit(target:on:)`, directly after the `guard let i = assigningLFO ...` line, add:

```swift
        // Clicking a knob this LFO already drives (it carries the "LFO n"
        // tag) must not stack a second binding on the same target.
        if engine.lfos[i].bindings.contains(where: { $0.target == target }) {
            assigningLFO = nil
            return
        }
```

- [ ] **Step 4: Add the focus modifier and set the flag**

Create `Sources/GroovyBox/Views/Routing/AssignFocus.swift`:

```swift
import SwiftUI

/// True while an LFO is in assign-mode. Set at the root of the main
/// window and the mixer window; read by `.notMappable()`.
private struct AssignFocusKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var assignFocus: Bool {
        get { self[AssignFocusKey.self] }
        set { self[AssignFocusKey.self] = newValue }
    }
}

/// Dims and disables a control or region that cannot take an LFO while
/// assign-mode is active, so the green-ringed targets stand out and a
/// stray click cannot change a setting mid-assign. Inert otherwise.
private struct NotMappableModifier: ViewModifier {
    @Environment(\.assignFocus) private var assignFocus

    func body(content: Content) -> some View {
        content
            .opacity(assignFocus ? 0.35 : 1)
            .disabled(assignFocus)
            .animation(.easeOut(duration: 0.15), value: assignFocus)
    }
}

extension View {
    /// Mark a control or region as not LFO-mappable (see `NotMappableModifier`).
    func notMappable() -> some View {
        modifier(NotMappableModifier())
    }
}
```

In `ContentView.body`, add `.environment(\.assignFocus, engine.modAssign.isAssigning)` on the outer `ZStack`, next to its other modifiers. Do the same on the root `HStack` in `MixerWindow.body`.

Respect Reduce Motion: if `accessibilityReduceMotion` is read anywhere in the modifier's context, use `.none` for the animation. Add `@Environment(\.accessibilityReduceMotion)` to `NotMappableModifier` and write `.animation(reduceMotion ? .none : .easeOut(duration: 0.15), value: assignFocus)`.

- [ ] **Step 5: Apply `.notMappable()`**

Add `.notMappable()` to each of these:
- **ContentView:** the `SequencerGrid(...)` view.
- **EditorPanel:**
  - the PITCH tab button and the RHYTHM tab button (not the `EditorTab` SOUND / FX buttons);
  - the whole "Rhythm + engine selection pulldowns" `HStack`;
  - `editorStepRows`;
  - the `PitchEditor(...)`;
  - `algorithmControlsView`.
- **SoundEditor:** the engine parameter area, meaning the view built from `patternView.params[track]` (the grouped knob rows and discrete menus) and the engine header. Do not apply it to the LEVEL knob or its divider. If the LEVEL knob is a sibling inside the same `HStack`, apply the modifier to the parameter-grid child only.
- **FXPanel:** the MASTER toggle button. FXPanel already forces TRACK view on entering assign-mode (lines ~70-75), so dimming MASTER keeps the user there.
- **TrackFXSections:** the filter `LabeledMenu(label: "TYPE", ...)`.
- **DelaySection:**
  - the STEPS and TAPS `KnobView`s;
  - each `syncToggle(...)` call site;
  - `chipMenu`, `bandsMenu`, `shiftMenu` and `presetMenu`.
  - Do not apply it to the DELAY pill or the type chip.
- **ReverbSection:** the MODES `LabeledMenu`. Do not apply it to the REVERB pill or the type picker.
- **ChannelStrip:** `fxBadges` and `muteSoloButtons`.
- **MixerWindow:** `MasterStrip(...)`.

**"Turn on to map" hint.** In `DelaySection.body`, directly under the `HStack` holding the DELAY pill, add:

```swift
            if !active && assigning {
                Text("Turn on to map")
                    .font(.mono(.caption))
                    .foregroundStyle(Color.green)
            }
```

`assigning` is the property Task 9 added to `DelaySection`. It is false in MASTER view, which hides this section anyway. Make the same addition in `ReverbSection` under the REVERB pill, where its active flag is `Int(reverbType) > 0`.

- [ ] **Step 6: Add the "LFO n" tag**

In `AssignableTargetModifier.body`, when `active && engine.modAssign.isBoundToAssigning(target, on: engine)`, overlay a tag at `.topTrailing` of the ring:

```swift
            .overlay(alignment: .topTrailing) {
                if active, let i = engine.modAssign.assigningLFO,
                   engine.modAssign.isBoundToAssigning(target, on: engine) {
                    Text("LFO \(i + 1)")
                        .font(.mono(.caption2, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.green))
                        .offset(x: 6, y: -6)
                        .allowsHitTesting(false)
                }
            }
```

The tag uses `.black` text on the bright green fill, the same rule as track-colour pills. The modifier's existing capture `Button` still covers the knob. Clicking a tagged knob now exits assign-mode without a duplicate (Step 3), which is the expected behaviour.

- [ ] **Step 7: Run the tests and build**

Run `swift test --filter ModulationAssignState` (expected: PASS), then `swift build`, then `swift test` (expected: all pass).

- [ ] **Step 8: Manual verification (`swift run`)**

1. Open the LFO window and click "+ Add binding". In the main window, check each of these:
   - the sequencer grid, the PITCH / RHYTHM tabs, the rhythm / engine / roll / sound-preset row and the MASTER button are dimmed and do not react to clicks;
   - the track selector, the SOUND / FX tabs, the FX pills and the type chips still work;
   - play / stop in the toolbar still works.
2. On the FX tab:
   - the STEPS / TAPS knobs, the SYNC toggles, the filter TYPE menu and the CHIP / BANDS / SHIFT / PRESET / MODES menus are dimmed;
   - every other knob is bright with a green ring.
3. With delay off, "Turn on to map" shows under DELAY. Click the DELAY pill: the delay turns on, and its knobs appear with rings.
4. Switch to the SOUND tab. The engine knobs are dimmed, and LEVEL is bright with a ring.
5. Open the mixer:
   - the faders and pan / spread controls have rect rings;
   - the FX badges, mute / solo and the master strip are dimmed.
6. Bind LFO 1 to filter FREQ, then click "+ Add binding" on LFO 1 again. FREQ shows a green "LFO 1" tag. Click it: no second binding appears, and assign-mode ends.
7. Press Esc. Everything returns to normal opacity and is clickable again.
8. Turn on Reduce Motion (System Settings > Accessibility > Display) and repeat step 1. The dimming applies instantly.

- [ ] **Step 9: Docs**

In `docs/UI_GUIDELINES.md`, under the assign-mode section, document the focus convention:
- every new control is either a modulation target (`ModKnobView` or `.assignableTarget`) or wrapped in `.notMappable()`;
- navigation controls stay live: track selection, tabs, section pills, type chips, transport;
- the "LFO n" tag marks targets the assigning LFO already drives.

- [ ] **Step 10: Commit**

```bash
xcodegen generate
git add -A Sources Tests docs/UI_GUIDELINES.md GroovyBox.xcodeproj
git commit -m "feat: assign-mode focus dims unmappable controls, LFO tag"
```
