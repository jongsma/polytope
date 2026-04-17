# Typed Effect Parameters -- Design Spec

Fix a latent race condition that caused a user-visible crash
(NSInvalidArgumentException in `BusCompressor.process`) by eliminating
cross-thread access to `[String: Double]` dictionaries on every audio
effect.

## Root cause recap

Today every `MasterBusEffect`, `DelayEffect`, and `ReverbEffect` receives
its parameters as a `[String: Double]` argument to `process(...)`. The
container classes (`MasterBusChain`, `DelayProcessor`, `ReverbProcessor`)
hold this dict as a stored `var params: [String: Double]` on a class
shared between the UI thread (writes) and the audio thread (reads).

Swift Dictionary is a value type over copy-on-write heap storage.
Concurrent mutation while the audio thread subscripts the same dict
causes torn reads: the `_Variant` enum discriminator gets corrupted and
the audio thread can end up dispatching `-[NSDictionary objectForKey:]`
on a freed pointer. The crash report showed address `0x8000000000000000`
(tagged-pointer high bit set) and `__NSCFNumber` as the runtime's
misidentification of the freed slot. The stack trace landed in
`BusCompressor.process` at offset 400 -- the very first
`params["comp_threshold"]` subscript.

`CONTRIBUTING.md` already specifies the audio callback must be
lock-free, allocation-free, and must not bridge to Objective-C. The
dict-subscript pattern violates all three.

## Goal

Replace `[String: Double]` as the cross-thread parameter channel with
**typed stored properties on each effect** (`Float` / `Int` / `Bool`).
Aligned `Float` / `Bool` / `Int32` writes are atomic on ARM64 at the
hardware level, so the audio thread reads a coherent value even during
a concurrent UI-thread write.

No locks, no allocations, no bridging. Also no missing parameters on
any effect.

## Scope

All 17 effects that currently read params via `[String: Double]`:

- Master bus (6): `BusCompressor`, `BusLimiter`, `TapeMachine`,
  `TransformerSaturation`, `ValveAmplifier`, `ConsoleBusAccumulation`.
- Reverbs (6): `FDNReverb`, `SpringReverb`, `DiffusionReverb`,
  `GranularReverb`, `PlateReverb`, `ModalReverb`.
- Delays (5): `EuclideanDelay`, `BBDDelay`, `PerBandDelay`,
  `PitchShiftDelay`, `WaveguideDelay`.

Plus the three container classes (`MasterBusChain`, `DelayProcessor`,
`ReverbProcessor`) and the UI-side callers in `SequencerEngine` and
`SequencerCallback`.

## Non-goals

- **Synth engines** (`SynthEngine` protocol): they also take
  `[String: Double]`, but `render(...)` runs on a background queue
  during sample pre-rendering, not on the audio callback. No race.
  Out of scope.
- **ModalReverb's on-audio-thread filter-bank rebuild**: this is a
  pre-existing allocation-on-audio-thread bug in the condition check
  at `ModalReverb.swift:57`. Not the dict-race bug. Flag as a
  follow-up, don't fix here.
- **Preset format change**: `.groovy` preset files store effect params
  as JSON dicts. Keep the format. UI-side code still reads/writes those
  dicts; at the boundary, it unpacks them into typed effect setters.
- **UI knob bindings**: FXPanel / SoundEditor still produce
  `[String: Double]` dicts when knobs move. That conversion stays. Only
  the *storage across the audio-thread boundary* becomes typed.

## Design

### Protocol change

Before:

```swift
protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
}
```

After:

```swift
protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    /// UI-thread entry point. Unpacks a knob-driven dict into typed
    /// stored properties on the effect. Called from the UI thread
    /// only. Writes are individual Float/Bool/Int stores, which are
    /// atomic at the ARM64 hardware level, so the audio thread sees
    /// coherent values.
    func updateParams(_ params: [String: Double])

    /// Audio-thread entry point. Reads typed stored properties
    /// directly -- no dict, no bridging.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)
}
```

`ReverbEffect` and `DelayEffect` get the same treatment:
`updateParams(_:)` plus a `process(...)` with no `params:` argument.

`defaultParams` stays so UI code can seed knob defaults without knowing
each effect's internal field names.

### Per-effect shape

Each effect converts from dict lookups inside `process` to:

1. Stored typed properties for every parameter it reads.
2. An `updateParams(_ dict: [String: Double])` method that does the
   dict-to-typed unpack exactly once on the UI thread.

Example (`BusCompressor`):

```swift
class BusCompressor: MasterBusEffect {
    let name = "Compressor"
    var bypass = false
    let defaultParams: [String: Double] = [
        "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
        "comp_release": 0, "comp_makeup": 0, "comp_mix": 1.0
    ]

    // Typed params -- aligned Float writes are atomic on ARM64.
    private var threshold: Float = -12
    private var ratio: Float = 4
    private var attackMs: Float = 3
    private var releaseMs: Float = 0
    private var makeupDb: Float = 0
    private var mix: Float = 1.0

    // Internal state (unchanged from current impl).
    private var envelope: Float = 0
    private var slowEnvelope: Float = 0
    var gainReductionDb: Float = 0

    func updateParams(_ params: [String: Double]) {
        threshold = Float(params["comp_threshold"] ?? -12)
        ratio     = max(Float(params["comp_ratio"] ?? 4), 1)
        attackMs  = max(Float(params["comp_attack"] ?? 3), 0.1)
        releaseMs = Float(params["comp_release"] ?? 0)
        makeupDb  = Float(params["comp_makeup"] ?? 0)
        mix       = Float(params["comp_mix"] ?? 1.0)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let threshold = self.threshold
        let ratio     = self.ratio
        // ...rest of current logic, unchanged, reading locals instead
        // of dict lookups.
    }
}
```

Reading each field into a local `let` at the top of `process` gives a
single consistent snapshot across the buffer (even if the UI thread
writes between snapshot and buffer end, the audio thread uses its
snapshot). Individual writes inside `updateParams` may be observed
one-at-a-time by the audio thread, but since each effect reads each
field exactly once into a local, the worst case is a mixed-generation
snapshot within a single buffer -- audible only as a brief parameter
lerp, never as a crash.

### Container-class change

`MasterBusChain` drops the shared dict and simply iterates effects:

```swift
class MasterBusChain {
    var effects: [MasterBusEffect] = []

    // Removed: var params: [String: Double]

    var gainReductionDb: Float { /* unchanged */ }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        for effect in effects where !effect.bypass {
            effect.process(left: &left, right: &right,
                           frameCount: frameCount,
                           sampleRate: sampleRate)
        }
    }
}
```

`DelayProcessor` and `ReverbProcessor` undergo the same change:
`var params: [String: Double]` removed; add `updateParams(_:)` that
forwards to the inner typed effect; `process(...)` signature loses its
params arg.

### UI-side bridge change

The current code does:

```swift
// SequencerEngine.setDynamicsParams, UI thread:
for (key, value) in params {
    masterBusChain.params[key] = value    // <-- THE RACE
}
```

Becomes:

```swift
// SequencerEngine.setDynamicsParams, UI thread:
for effect in masterBusChain.effects {
    effect.updateParams(params)
}
// Each effect picks out its own keys and writes its own typed fields.
```

Same for `setAnalogParams` and the per-track calls:

```swift
// Current: UI thread
trackDelays[index].params = params
trackReverbs[index].params = params

// After:
trackDelays[index].updateParams(params)
trackReverbs[index].updateParams(params)
```

Each effect ignores keys it doesn't own. This is a natural fit since
analog/dynamics params flow to all master effects today anyway.

### Memory model note

Why is this actually safe?

- ARM64 guarantees aligned loads/stores of 32-bit or 64-bit values are
  atomic. `Float`, `Int32`, `Bool`, and `UnsafeMutableRawPointer` are
  all sized appropriately. Swift stored properties on a class are
  aligned.
- There is no struct-level atomicity. Two UI-thread writes to two
  different fields can be observed in either order by the audio
  thread. That is acceptable because each DSP pass reads a snapshot
  (`let threshold = self.threshold`, etc.) at the top of the buffer
  and uses it consistently within the buffer.
- Over a 128-sample buffer at 44100 Hz that is under 3 ms of potential
  parameter mis-alignment between two fields. DSP already lerps over
  this scale for zipper-noise avoidance.

No field requires a multi-field atomic update for correctness. The
only case that comes close is `ModalReverb`'s `cachedPreset + cachedTone
+ cachedInharm + cachedDecay` tuple used to gate a filter-bank rebuild
-- but that rebuild happens on the audio thread reading its own `self`
cache, not UI-thread writes. Untouched by this refactor.

## Testing

1. **Stress test.** Add
   `Tests/GroovyBoxTests/MasterBusTests.swift:masterBusConcurrentStress`
   (and parallel tests for delay/reverb):
   - Spawn one `DispatchQueue.global().async` loop calling
     `effect.updateParams(...)` 10k times per second with randomised
     dict values.
   - Main thread runs `effect.process(...)` 1000 times on fresh
     buffers.
   - Assert no crash, no NaN/Inf in output, and peak remains bounded.
   - Run for 5 seconds wall time.
   - Pre-refactor: would crash (same class as the live bug).
   - Post-refactor: runs clean.

   This is a best-effort race test. Race conditions aren't guaranteed
   to reproduce, but the test is extremely likely to trip the current
   bug within 5 s given how tight both loops are. If the test ever
   regresses the refactor, it will trip again.

2. **Existing test suite passes.** All 246 tests remain green. The new
   `updateParams` path must still leave effect outputs identical to the
   current dict-based path.

3. **Behavioural equivalence per effect.** For each of the 17 effects,
   a single test that calls `updateParams(effect.defaultParams)` and
   then a short `process(...)` burst, comparing peak / RMS against a
   baseline captured from the current code. Within 0.1 dB tolerance
   (to absorb any FP-ordering differences between dict lookups and
   local-var reads).

## Risks

- **Some UI caller forgets to call `updateParams` before the first
  `process`.** Each effect's stored fields are initialised to their
  default param values (same as `defaultParams` dict), so first-buffer
  output is well-defined even without an update call. The existing
  `SequencerEngine` path calls update before start anyway.

- **Preset loads that include keys no effect consumes.** Harmless --
  the `updateParams(_:)` implementation simply ignores unknown keys.

- **A future developer adds a new param** and forgets to thread it
  through `updateParams`. Defence: no longer possible to silently
  dict-subscript in `process(...)` since there's no dict argument.
  Missing param surfaces immediately as compile error or stored
  property with no setter.

- **Binary cost.** 119 dict-subscript call sites across 17 files
  become 119 typed-field reads. No meaningful code-size delta.

## Out-of-scope follow-ups

- `ModalReverb` rebuild-on-audio-thread allocation (condition check at
  `ModalReverb.swift:57`). Separate pre-existing bug.
- Synth engine params dict on background thread -- no race, but could
  be unified with this typed-params pattern for consistency. Defer.
- Move `effect.bypass` updates to a similar lock-free pattern (already
  atomic at the Bool level, but worth auditing that nothing relies on
  paired bypass+param updates being atomic together).

## Sequencing

This is a large but mechanical refactor (17 effects, 3 container
classes, 5 UI-caller sites). The implementation plan will break it
into ~4 task groups so each group is independently testable:

1. Protocol + MasterBusChain + 6 master effects.
2. ReverbProcessor + 6 reverb effects.
3. DelayProcessor + 5 delay effects.
4. Stress tests + behavioural parity tests + TODO update.

Each group ends with a green `swift test` and a working app.
