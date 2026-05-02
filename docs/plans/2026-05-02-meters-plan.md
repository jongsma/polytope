# Meters Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a limiter gain-reduction LED column to `DynamicsPanel` (mirroring the existing compressor GR meter) and a stereo master output meter to the transport bar (always-visible clipping cue without opening the mixer).

**Architecture:** `BusLimiter` gains a peak-tracked `gainReductionDb` field mirroring `BusCompressor`. `MasterBusChain` exposes it via a new `limiterGainReductionDb` accessor. `DynamicsPanel`'s existing `grMeter` is parameterised so the LIM section can render a second 12 dB-scale column. The existing `MixerViewState` is renamed `MeterUiState` and its 30 Hz polling lifecycle moves from `MixerWindow.onAppear/onDisappear` into `SequencerEngine.start/stop` so the new transport-bar meter (always visible) stays in sync without depending on the mixer window being open.

**Tech Stack:** Swift 6, Accelerate (existing patterns reused), Swift Testing, SwiftUI `@Observable`.

**Spec:** `docs/plans/2026-05-02-meters-design.md`

---

## File Structure

| File | Role |
|---|---|
| `Sources/GroovyBox/Sequencer/MixerViewState.swift` → `Sources/GroovyBox/Sequencer/MeterUiState.swift` | Rename file, rename `MixerViewState` class to `MeterUiState`. Same `@Observable` content. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Rename `mixerViewState` field → `meterUiState`. Add `meterUiState.start()` to `SequencerEngine.start()`, add `meterUiState.stop()` + `meterUiState.resetAll()` to `SequencerEngine.stop()`. |
| `Sources/GroovyBox/Views/Mixer/MixerWindow.swift` | Update field reference. Delete the `.onAppear { start() }` / `.onDisappear { stop() }` modifiers — engine now owns lifecycle. |
| `Sources/GroovyBox/DSP/BusLimiter.swift` | Add `var gainReductionDb: Float = 0`; track per-block peak GR inside `process()` mirroring `BusCompressor`. |
| `Sources/GroovyBox/DSP/MasterBusChain.swift` | Add `var limiterGainReductionDb: Float` computed accessor. |
| `Sources/GroovyBox/Views/DynamicsPanel.swift` | Refactor `grMeter` into `grMeter(value:maxDb:)` parameterised helper; refactor `ledColor` to be proportional to `maxDb`. Add `@State private var limiterGrDb: Float = 0` and a second column rendered after the CEILING knob in the LIM section. |
| `Sources/GroovyBox/Views/TransportBar.swift` | Add `engine: SequencerEngine` constructor parameter. Add a stereo `MeterView` inside the existing volume-cluster `liquidGlassBackground()` capsule. |
| `Sources/GroovyBox/ContentView.swift` | Pass `engine` to `TransportBar`. |
| `Tests/GroovyBoxTests/MixerViewStateTests.swift` → `Tests/GroovyBoxTests/MeterUiStateTests.swift` | Rename file. Adjust class references. |
| `Tests/GroovyBoxTests/MasterBusTests.swift` | Add 3 new tests for `BusLimiter.gainReductionDb`. |
| `docs/UI_GUIDELINES.md` | Add a one-paragraph entry on canonical "always-visible" meter spots. |
| `TODO.md` | Add Done-section entry. |

---

## Task 1: Rename `MixerViewState` → `MeterUiState`

Pure rename. No behaviour change.

**Files:**
- Rename: `Sources/GroovyBox/Sequencer/MixerViewState.swift` → `Sources/GroovyBox/Sequencer/MeterUiState.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (field rename only)
- Modify: `Sources/GroovyBox/Views/Mixer/MixerWindow.swift` (call-site rename only)
- Modify (test): `Tests/GroovyBoxTests/MixerViewStateTests.swift` → `Tests/GroovyBoxTests/MeterUiStateTests.swift`

- [ ] **Step 1: Rename the file and class**

```bash
git mv Sources/GroovyBox/Sequencer/MixerViewState.swift Sources/GroovyBox/Sequencer/MeterUiState.swift
git mv Tests/GroovyBoxTests/MixerViewStateTests.swift Tests/GroovyBoxTests/MeterUiStateTests.swift
```

In `Sources/GroovyBox/Sequencer/MeterUiState.swift`, replace every occurrence of `MixerViewState` with `MeterUiState` (3 occurrences: the class declaration, the test-only comment "from `@AppStorage`" — leave that comment text alone since it doesn't reference the class name, and the test-only initialiser comment — also leave). Concretely just the class declaration changes:

```swift
@Observable
final class MeterUiState: @unchecked Sendable {
```

- [ ] **Step 2: Rename test-suite references**

In `Tests/GroovyBoxTests/MeterUiStateTests.swift`, replace `MixerViewState` with `MeterUiState` everywhere (suite declaration, `@Suite` name string if present, `let viewState = MixerViewState(...)` constructions, etc.).

- [ ] **Step 3: Rename the field on `SequencerEngine`**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, find the field declaration. It's most likely:

```swift
let mixerViewState = MixerViewState(meterState: meterState)
```

or similar. Replace `mixerViewState` with `meterUiState` and `MixerViewState` with `MeterUiState`. Make sure the new line reads (or equivalent for whatever the existing initialisation pattern is):

```swift
let meterUiState = MeterUiState(meterState: meterState)
```

- [ ] **Step 4: Rename call sites in `MixerWindow.swift`**

In `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`, replace every `engine.mixerViewState` with `engine.meterUiState` (4 occurrences: per-track meters access, master left, master right, the `.onAppear`/`.onDisappear` calls).

Concretely:
- `meterValues: engine.mixerViewState.trackMeters[idx]` → `meterValues: engine.meterUiState.trackMeters[idx]`
- `leftMeter: engine.mixerViewState.masterLeft` → `leftMeter: engine.meterUiState.masterLeft`
- `rightMeter: engine.mixerViewState.masterRight` → `rightMeter: engine.meterUiState.masterRight`
- `.onAppear { engine.mixerViewState.start() }` → `.onAppear { engine.meterUiState.start() }`
- `.onDisappear { engine.mixerViewState.stop() }` → `.onDisappear { engine.meterUiState.stop() }`

(Task 2 will delete the onAppear/onDisappear lines entirely. Don't delete them yet — that's a separate semantic change.)

- [ ] **Step 5: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

If a grep turns up any remaining `mixerViewState` or `MixerViewState` references outside `Tests/`, those need to be renamed too — search to be sure:

```bash
grep -rn "MixerViewState\|mixerViewState" Sources/ Tests/
```

Expected: zero hits.

- [ ] **Step 6: Commit**

```bash
git commit -am "$(cat <<'EOF'
refactor: rename MixerViewState to MeterUiState

The type holds no mixer-specific state -- it's a smoothed, polled UI
mirror of the lock-free MeterState. The new name makes the symmetry
obvious (MeterState raw / MeterUiState smoothed) and stops misleading
readers who expect mixer-specific behaviour.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Move meter lifecycle from `MixerWindow` into `SequencerEngine`

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`

- [ ] **Step 1: Add `meterUiState.start()` to `SequencerEngine.start()`**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, find `func start()` (around line 80). Inside the function, after the existing setup but before any return, add:

```swift
meterUiState.start()
```

The placement should be inside the `guard isReady, !isPlaying else { return }` happy path and adjacent to wherever `isPlaying = true` is set (around line 177 according to earlier grep). Match the visual grouping the existing code uses; one line addition.

- [ ] **Step 2: Add `meterUiState.stop()` + `resetAll()` to `SequencerEngine.stop()`**

In the same file, find `func stop()` (around line 183). After `isPlaying = false`, add:

```swift
meterUiState.stop()
meterUiState.resetAll()
```

`resetAll()` zeroes the per-slot peaks so the meters drop to silence within one UI tick instead of decaying over seconds.

- [ ] **Step 3: Delete `onAppear` / `onDisappear` from `MixerWindow.swift`**

In `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`, find and delete these two lines (added in the recent past, around the closing `.themePanelBackground(theme:)` modifier):

```swift
.onAppear { engine.meterUiState.start() }
.onDisappear { engine.meterUiState.stop() }
```

The mixer window no longer manages meter lifecycle — the audio engine does.

- [ ] **Step 4: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 5: Smoke-test in the app**

Run: `swift run`

Open the app, press Play, open the Mixer window (Cmd+Shift+M). Confirm meters move. Close the mixer, re-open it. Confirm meters still move. Press Stop. Confirm meters drop to silence within one UI tick.

(If the mixer does not show movement at all, the lifecycle is wired wrong — back-out and re-check Step 1/Step 2 placements.)

Quit the app.

- [ ] **Step 6: Commit**

```bash
git commit -am "$(cat <<'EOF'
refactor: move meter polling lifecycle from MixerWindow to SequencerEngine

The 30 Hz MeterUiState poller now starts/stops with audio rather than
with the mixer window's visibility. Same behaviour for the mixer
(meters animate while playing); fixes the upcoming transport-bar
meter, which is always visible regardless of mixer state.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Add `gainReductionDb` peak tracking to `BusLimiter`

TDD: failing test → see fail → implement → see pass.

**Files:**
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`
- Modify: `Sources/GroovyBox/DSP/BusLimiter.swift`

- [ ] **Step 1: Write the first failing test**

Append to the body of `struct MasterBusTests` in `Tests/GroovyBoxTests/MasterBusTests.swift` (just before the closing `}`):

```swift
@Test("Limiter gainReductionDb is zero when below ceiling")
func limiterGainReductionZeroBelowCeiling() {
    let lim = BusLimiter()
    var left: [Float] = Array(repeating: 0.3, count: 1024)
    var right: [Float] = Array(repeating: 0.3, count: 1024)
    lim.updateParams(["lim_ceiling": -3.0])
    lim.process(left: &left, right: &right, frameCount: 1024, sampleRate: 44100)
    #expect(lim.gainReductionDb == 0,
            "Below-ceiling input should produce zero gain reduction, got \(lim.gainReductionDb)")
}
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `swift test --filter "MasterBusTests.limiterGainReductionZeroBelowCeiling"`
Expected: FAIL with `Cannot find 'gainReductionDb'` (compile error — the field doesn't exist yet).

- [ ] **Step 3: Write the second failing test**

Append to `MasterBusTests` after the previous test:

```swift
@Test("Limiter gainReductionDb is positive when reducing")
func limiterGainReductionPositiveAboveCeiling() {
    let lim = BusLimiter()
    var left: [Float] = Array(repeating: 0.95, count: 8192)
    var right: [Float] = Array(repeating: 0.95, count: 8192)
    // Ceiling at -6 dB (linear ~0.501). Input 0.95 is well above.
    lim.updateParams(["lim_ceiling": -6.0])
    lim.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)
    // 0.95 input is roughly -0.45 dBFS; reduction should be ~5 to 6 dB.
    #expect(lim.gainReductionDb > 4,
            "Expected ~5-6 dB GR, got \(lim.gainReductionDb)")
    #expect(lim.gainReductionDb < 8,
            "Expected ~5-6 dB GR, got \(lim.gainReductionDb)")
}
```

- [ ] **Step 4: Write the third failing test**

Append to `MasterBusTests` after the previous test:

```swift
@Test("Limiter gainReductionDb decays after transient")
func limiterGainReductionRecoversAfterSilence() {
    let lim = BusLimiter()
    // First buffer: hot signal, reduction should occur
    var left: [Float] = Array(repeating: 0.95, count: 4096)
    var right: [Float] = Array(repeating: 0.95, count: 4096)
    lim.updateParams(["lim_ceiling": -6.0])
    lim.process(left: &left, right: &right, frameCount: 4096, sampleRate: 44100)
    let firstGR = lim.gainReductionDb
    #expect(firstGR > 0)

    // Second buffer: silence, GR should drop to zero
    var quietL: [Float] = Array(repeating: 0, count: 4096)
    var quietR: [Float] = Array(repeating: 0, count: 4096)
    lim.process(left: &quietL, right: &quietR, frameCount: 4096, sampleRate: 44100)
    #expect(lim.gainReductionDb == 0,
            "GR should drop to 0 after a silent buffer, got \(lim.gainReductionDb)")
}
```

- [ ] **Step 5: Run all three tests and verify they fail with the same compile error**

Run: `swift test --filter "MasterBusTests" 2>&1 | grep -E "Cannot find|error" | head -3`
Expected: 3 occurrences of `Cannot find 'gainReductionDb'` or compile failure on `lim.gainReductionDb`.

- [ ] **Step 6: Add the field and tracking to `BusLimiter`**

Edit `Sources/GroovyBox/DSP/BusLimiter.swift`. Add a new public field below `private var envelope: Float = 0` (around line 13):

```swift
var gainReductionDb: Float = 0
```

Then modify `process(left:right:frameCount:sampleRate:)` (lines 19-50). Replace the body with:

```swift
func process(left: inout [Float], right: inout [Float],
             frameCount: Int, sampleRate: Int) {
    let ceilingDb = self.ceilingDb
    let sr = Float(sampleRate)
    let attackCoeff: Float = 1 - exp(-1 / (sr * 0.0001))
    let releaseCoeff: Float = 1 - exp(-1 / (sr * 0.050))
    let kneeWidth: Float = 3.0
    let kneeHalf = kneeWidth / 2

    var peakGR: Float = 0
    for i in 0..<frameCount {
        let sidechain = max(abs(left[i]), abs(right[i]))

        let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
        envelope += (sidechain - envelope) * coeff

        let dbInput = 20 * log10(max(envelope, 1e-6))

        let gain: Float
        if dbInput < ceilingDb - kneeHalf {
            gain = 1.0
        } else if dbInput > ceilingDb + kneeHalf {
            gain = pow(10, (ceilingDb - dbInput) / 20)
        } else {
            let x = dbInput - (ceilingDb - kneeHalf)
            let dbReduction = (x * x) / (2 * kneeWidth)
            gain = pow(10, -dbReduction / 20)
        }

        if gain < 1.0 {
            let grDb = -20 * log10(gain)
            if grDb > peakGR { peakGR = grDb }
        }

        left[i] *= gain
        right[i] *= gain
    }
    gainReductionDb = peakGR
}
```

The only changes from the existing implementation are: declare `peakGR` before the loop, conditionally compute the GR for samples where the limiter is reducing, store the per-block peak after the loop. The clean-path branch (gain == 1.0) still skips the `log10`.

- [ ] **Step 7: Run the three tests and verify they pass**

Run: `swift test --filter "MasterBusTests"`
Expected: all existing limiter tests still pass, plus the three new ones pass.

- [ ] **Step 8: Run the full test suite as a regression check**

Run: `swift test`
Expected: clean.

- [ ] **Step 9: Commit**

```bash
git commit -am "$(cat <<'EOF'
feat: track per-block peak gain reduction in BusLimiter

Mirror BusCompressor.gainReductionDb so the upcoming DynamicsPanel
limiter LED column has data to draw. The clean-signal path (gain == 1)
still skips the log10, so the cost is negligible when the limiter
isn't engaged.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Expose `limiterGainReductionDb` on `MasterBusChain`

**Files:**
- Modify: `Sources/GroovyBox/DSP/MasterBusChain.swift`

- [ ] **Step 1: Add the accessor**

Open `Sources/GroovyBox/DSP/MasterBusChain.swift`. Find the existing accessor (around line 7):

```swift
var gainReductionDb: Float {
    (effects.first { $0 is BusCompressor } as? BusCompressor)?.gainReductionDb ?? 0
}
```

Add immediately after it:

```swift
/// Peak per-block gain reduction in dB applied by the limiter (positive
/// = magnitude of attenuation). Returns 0 if no limiter is in the chain.
var limiterGainReductionDb: Float {
    (effects.first { $0 is BusLimiter } as? BusLimiter)?.gainReductionDb ?? 0
}
```

- [ ] **Step 2: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: clean.

- [ ] **Step 3: Commit**

```bash
git commit -am "$(cat <<'EOF'
feat: expose limiterGainReductionDb on MasterBusChain

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Limiter GR LED column in `DynamicsPanel`

**Files:**
- Modify: `Sources/GroovyBox/Views/DynamicsPanel.swift`

- [ ] **Step 1: Add limiter GR state**

Open `Sources/GroovyBox/Views/DynamicsPanel.swift`. Find the existing state declaration (around line 11):

```swift
@State private var grDb: Float = 0
```

Add immediately after:

```swift
@State private var limiterGrDb: Float = 0
```

- [ ] **Step 2: Update the meter polling closure**

Find the `.onReceive(meterTimer)` block (around line 78-80):

```swift
.onReceive(meterTimer) { _ in
    grDb = chain.gainReductionDb
}
```

Replace with:

```swift
.onReceive(meterTimer) { _ in
    grDb = chain.gainReductionDb
    limiterGrDb = chain.limiterGainReductionDb
}
```

- [ ] **Step 3: Refactor `grMeter` into a parameterised helper**

Find the existing private `grMeter` computed property (around line 91-107):

```swift
private var grMeter: some View {
    VStack(spacing: 6) {
        VStack(spacing: 2) {
            ForEach(0..<ledCount, id: \.self) { i in
                let ledDb = maxGR * Float(i + 1) / Float(ledCount)
                let lit = grDb >= ledDb
                RoundedRectangle(cornerRadius: 1)
                    .fill(lit ? ledColor(ledDb) : theme.crust)
                    .frame(width: 14, height: 3)
            }
        }
        Text("GR")
            .font(.mono(11, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
    .frame(width: 20)
}
```

Replace with a function-shaped helper that takes the value and the scale:

```swift
private func grMeter(value: Float, maxDb: Float) -> some View {
    VStack(spacing: 6) {
        VStack(spacing: 2) {
            ForEach(0..<ledCount, id: \.self) { i in
                let ledDb = maxDb * Float(i + 1) / Float(ledCount)
                let lit = value >= ledDb
                RoundedRectangle(cornerRadius: 1)
                    .fill(lit ? ledColor(ledDb, maxDb: maxDb) : theme.crust)
                    .frame(width: 14, height: 3)
            }
        }
        Text("GR")
            .font(.mono(11, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
    .frame(width: 20)
}
```

- [ ] **Step 4: Make `ledColor` proportional to `maxDb`**

Find the existing `ledColor` (around line 109-113):

```swift
private func ledColor(_ db: Float) -> Color {
    if db > 18 { return theme.destructive }
    if db > 10 { return .orange }
    return theme.accent
}
```

Replace with:

```swift
private func ledColor(_ db: Float, maxDb: Float) -> Color {
    if db > maxDb * 0.75 { return theme.destructive }
    if db > maxDb * 0.42 { return .orange }
    return theme.accent
}
```

(On the existing 24 dB COMP scale, 0.75 × 24 = 18 dB and 0.42 × 24 ≈ 10 dB, reproducing the previous thresholds within rounding. On the new 12 dB LIM scale, 0.75 × 12 = 9 dB and 0.42 × 12 ≈ 5 dB.)

- [ ] **Step 5: Update the existing COMP `grMeter` call site**

Find where the COMP section calls `grMeter` (it's the standalone `grMeter` reference, around line 61):

```swift
grMeter
```

Replace with:

```swift
grMeter(value: grDb, maxDb: maxGR)
```

- [ ] **Step 6: Add a second `grMeter` to the LIM section**

Find the LIM section's `KnobView(label: "CEILING", ...)` call (around line 72-73). Add a `grMeter(value: limiterGrDb, maxDb: 12)` call directly after it, inside the same `HStack`:

```swift
KnobView(label: "CEILING", value: $ceiling,
         range: -3...0, color: theme.accent, unit: "dB")

grMeter(value: limiterGrDb, maxDb: 12)
```

- [ ] **Step 7: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: clean.

- [ ] **Step 8: Smoke-test in the app**

Run: `swift run`

Open the app, press Play. Push a hot pattern through the master bus (any hard-hitting kick + snare combo). Open the editor, switch to the FX tab, scroll to DYNAMICS. Both COMP and LIM sections should show LED columns labelled "GR". Push the limiter ceiling toward -3 dB while playing — the LIM column should light up. Push the comp threshold low to engage the compressor — the COMP column should light up.

Quit the app.

- [ ] **Step 9: Commit**

```bash
git commit -am "$(cat <<'EOF'
feat: limiter gain-reduction LED column in DynamicsPanel

LIM section gains a 12 dB-scale GR column matching the existing comp
24 dB column. Shared grMeter(value:maxDb:) helper plus a proportional
ledColor make the same code work for both scales without per-section
threshold tuning.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 6: Stereo master meter in the transport bar

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Add `engine` parameter to `TransportBar`**

In `Sources/GroovyBox/Views/TransportBar.swift`, find the struct's stored properties (lines 4-12). Add an `engine` field near the top, alongside `patternView`:

```swift
struct TransportBar: View {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
```

- [ ] **Step 2: Add the meter to the volume cluster**

Find the volume HStack (around lines 119-134):

```swift
// Volume
HStack(spacing: 8) {
    Image(systemName: "speaker.fill")
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    Slider(value: $masterVolume, in: 0...1)
        .frame(width: 80)
        .tint(.secondary)
        .accessibilityLabel("Master volume")
        .accessibilityValue("\(Int(masterVolume * 100))%")
}
.padding(.horizontal, 14)
.padding(.vertical, 10)
.liquidGlassBackground()
.clipShape(RoundedRectangle(cornerRadius: 8))
```

Replace with the same block plus the meter:

```swift
// Volume + master meter
HStack(spacing: 8) {
    Image(systemName: "speaker.fill")
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    Slider(value: $masterVolume, in: 0...1)
        .frame(width: 80)
        .tint(.secondary)
        .accessibilityLabel("Master volume")
        .accessibilityValue("\(Int(masterVolume * 100))%")

    MeterView(style: .stereo(
        leftCurrentDb: engine.meterUiState.masterLeft.currentDb,
        leftPeakHoldDb: engine.meterUiState.masterLeft.peakHoldDb,
        rightCurrentDb: engine.meterUiState.masterRight.currentDb,
        rightPeakHoldDb: engine.meterUiState.masterRight.peakHoldDb
    ))
    .frame(width: 8, height: 28)
}
.padding(.horizontal, 14)
.padding(.vertical, 10)
.liquidGlassBackground()
.clipShape(RoundedRectangle(cornerRadius: 8))
```

The single 8 pt `HStack(spacing: 8)` already in place provides the gap between the slider and the new meter; no new spacer needed.

- [ ] **Step 3: Pass `engine` from `ContentView`**

In `Sources/GroovyBox/ContentView.swift`, find the existing `TransportBar(...)` call (around line 21). It currently looks like:

```swift
TransportBar(
    patternView: engine.patternView,
    isPlaying: engine.isPlaying,
    onPlayToggle: { engine.togglePlayback() },
    masterVolume: Binding(
        get: { engine.masterVolume },
        set: { engine.masterVolume = $0 }
    ),
    ...
)
```

Add `engine: engine` as the second argument (matching the new property order in `TransportBar`):

```swift
TransportBar(
    patternView: engine.patternView,
    engine: engine,
    isPlaying: engine.isPlaying,
    onPlayToggle: { engine.togglePlayback() },
    masterVolume: Binding(
        get: { engine.masterVolume },
        set: { engine.masterVolume = $0 }
    ),
    ...
)
```

- [ ] **Step 4: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: clean.

- [ ] **Step 5: Smoke-test in the app**

Run: `swift run`

Open the app. Without pressing Play first, confirm the meter is visible (silent: both bars empty) inside the volume capsule next to the slider. Press Play with any active pattern — both bars should light up green/yellow. Push master volume up until you see red (clipping zone). Press Stop — both bars should fall to silence within ~1 second (decay) and the peak-hold marker should drop after the configured peak-hold timeout.

Quit the app.

- [ ] **Step 6: Commit**

```bash
git commit -am "$(cat <<'EOF'
feat: stereo master meter in the transport bar

Always-visible clipping cue without opening the mixer window. Reuses
MeterView.stereo + MeterUiState (now lifecycle-managed by the audio
engine, so the meter works whether or not the mixer is open).

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 7: Documentation updates

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Update `docs/UI_GUIDELINES.md`**

Open `docs/UI_GUIDELINES.md`. Find a section that discusses meters or per-track-vs-master state (search for "meter" or "Mixer" near the top — the file is ~500 lines, organised by topic). Add a paragraph describing the canonical "always-visible" meter spots:

```markdown
### Always-visible meters

Three meters live outside the standalone Mixer window so users can keep
glance-state without opening it:

- **Transport bar master meter.** Stereo `MeterView` inside the volume
  capsule, reading `engine.meterUiState.masterLeft` / `.masterRight`.
  The clipping cue (red gradient at the top of the meter) doubles as
  the "I'm too loud" warning.
- **DynamicsPanel COMP gain-reduction column.** 12-LED column at the
  end of the COMP knob row, reading `chain.gainReductionDb`. 24 dB
  scale. Lights yellow at ~10 dB GR, red at ~18 dB.
- **DynamicsPanel LIM gain-reduction column.** 12-LED column at the
  end of the LIM knob row, reading `chain.limiterGainReductionDb`.
  12 dB scale. Lights yellow at ~5 dB GR, red at ~9 dB.

Per-channel meters live in the standalone Mixer window. Pre/post-FX
meters and per-track meters in the main grid are not currently shipped.
```

If `UI_GUIDELINES.md` doesn't have an obvious meter section, add the new "Always-visible meters" subsection at the end of the file (above any "Examples" appendix) so it's easy to find.

- [ ] **Step 2: Update `TODO.md`**

Open `TODO.md`. Find the "## Done (post-v0.6)" section and add a new entry at the top (immediately after the section heading, before the most recent existing entry):

```markdown
- [x] **Limiter GR meter + master output meter** -- `BusLimiter` exposes peak per-block `gainReductionDb` mirroring `BusCompressor`. `DynamicsPanel` LIM section gains a 12 dB-scale LED column matching the existing 24 dB COMP column; shared `grMeter(value:maxDb:)` helper with proportional `ledColor` thresholds works for both scales. Transport bar gains a stereo master meter inside the volume capsule (reads `engine.meterUiState.masterLeft/Right`). Lifecycle of `MeterUiState` (renamed from `MixerViewState`) moved from `MixerWindow.onAppear/onDisappear` to `SequencerEngine.start/stop` so the transport-bar meter works regardless of mixer visibility. Spec: `docs/plans/2026-05-02-meters-design.md`. (2026-05-02)
```

- [ ] **Step 3: Verify the docs render**

Open the modified `UI_GUIDELINES.md` and `TODO.md` in any markdown viewer or just read the raw output of:

```bash
head -40 TODO.md
grep -A 12 "Always-visible meters" docs/UI_GUIDELINES.md
```

Expected: the new TODO bullet sits at the top of the Done section; the UI_GUIDELINES section reads cleanly.

- [ ] **Step 4: Run the test suite as a final regression check**

Run: `swift test`
Expected: clean.

- [ ] **Step 5: Commit**

```bash
git commit -am "$(cat <<'EOF'
docs: document the new meters in UI_GUIDELINES and TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done

After Task 7 you'll have:

- `BusLimiter.gainReductionDb` peak-tracked per block (3 unit tests).
- `MasterBusChain.limiterGainReductionDb` accessor.
- `DynamicsPanel` LIM section with a 12 dB-scale GR LED column matching the existing 24 dB COMP column, sharing the `grMeter(value:maxDb:)` helper.
- `MixerViewState` renamed to `MeterUiState` everywhere; lifecycle moved from the mixer window to the audio engine.
- Stereo master meter in the transport bar's volume capsule.
- Docs in sync (`UI_GUIDELINES.md` + `TODO.md`).
- Full test suite passes.
