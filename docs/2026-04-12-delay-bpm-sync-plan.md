# Delay BPM Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add optional tempo-locked delay time to Euclidean, BBD, and Pitch-Shift delays with 17 divisions (simple + triplets + dotted).

**Architecture:** New `DelayDivision` utility holds the 17-entry division table and converts (index, bpm) -> ms. `KnobView` gets an optional `displayLabel` override. `FXPanel` adds per-type sync toggles and conditional time controls that use either the free-running ms knob or a division-stepping knob. BPM changes propagate via an `.onChange(of: patternView.bpm)` observer.

**Tech Stack:** Swift, SwiftUI

---

### Task 1: DelayDivision Utility

**Files:**
- Create: `Sources/GroovyBox/DSP/DelayDivisions.swift`
- Modify: `Tests/GroovyBoxTests/DelayTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `Tests/GroovyBoxTests/DelayTests.swift` inside the `DelayTests` struct:

```swift
    // -- DelayDivision --

    @Test("DelayDivision has 17 entries")
    func divisionCount() {
        #expect(DelayDivision.all.count == 17)
    }

    @Test("1/4 at 120 BPM is 500ms")
    func divisionQuarterAt120() {
        // Index 8 = "1/4"
        let ms = DelayDivision.msAt(index: 8, bpm: 120)
        #expect(abs(ms - 500) < 0.001)
    }

    @Test("1/8 at 120 BPM is 250ms")
    func divisionEighthAt120() {
        // Index 5 = "1/8"
        let ms = DelayDivision.msAt(index: 5, bpm: 120)
        #expect(abs(ms - 250) < 0.001)
    }

    @Test("1/8 at 60 BPM is 500ms")
    func divisionEighthAt60() {
        let ms = DelayDivision.msAt(index: 5, bpm: 60)
        #expect(abs(ms - 500) < 0.001)
    }

    @Test("1/8 triplet at 120 BPM is ~166.67ms")
    func divisionTripletEighthAt120() {
        // Index 4 = "1/8T", beats = 1/3
        let ms = DelayDivision.msAt(index: 4, bpm: 120)
        #expect(abs(ms - (500.0 / 3.0)) < 0.001)
    }

    @Test("1/8 dotted at 120 BPM is 375ms")
    func divisionDottedEighthAt120() {
        // Index 6 = "1/8D", beats = 0.75
        let ms = DelayDivision.msAt(index: 6, bpm: 120)
        #expect(abs(ms - 375) < 0.001)
    }

    @Test("Label format includes division name and ms")
    func divisionLabelFormat() {
        let label = DelayDivision.label(index: 5, bpm: 120)
        #expect(label == "1/8 (250 ms)")
    }

    @Test("Out-of-range index clamps to valid range")
    func divisionClamping() {
        let msNegative = DelayDivision.msAt(index: -5, bpm: 120)
        let msTooHigh = DelayDivision.msAt(index: 100, bpm: 120)
        // Should clamp to first (1/32) and last (8 bar) respectively
        #expect(msNegative > 0)
        #expect(msTooHigh > 0)
        #expect(msTooHigh > msNegative)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "Delay Tests"`
Expected: 8 new tests FAIL with "DelayDivision not defined"

- [ ] **Step 3: Create DelayDivisions.swift**

```swift
// Sources/GroovyBox/DSP/DelayDivisions.swift
import Foundation

struct DelayDivision {
    let name: String
    let beats: Double  // 1 beat = 1 quarter note

    static let all: [DelayDivision] = [
        DelayDivision(name: "1/32",  beats: 0.125),
        DelayDivision(name: "1/16T", beats: 1.0 / 6.0),
        DelayDivision(name: "1/16",  beats: 0.25),
        DelayDivision(name: "1/16D", beats: 0.375),
        DelayDivision(name: "1/8T",  beats: 1.0 / 3.0),
        DelayDivision(name: "1/8",   beats: 0.5),
        DelayDivision(name: "1/8D",  beats: 0.75),
        DelayDivision(name: "1/4T",  beats: 2.0 / 3.0),
        DelayDivision(name: "1/4",   beats: 1.0),
        DelayDivision(name: "1/4D",  beats: 1.5),
        DelayDivision(name: "1/2T",  beats: 4.0 / 3.0),
        DelayDivision(name: "1/2",   beats: 2.0),
        DelayDivision(name: "1/2D",  beats: 3.0),
        DelayDivision(name: "1 bar", beats: 4.0),
        DelayDivision(name: "2 bar", beats: 8.0),
        DelayDivision(name: "4 bar", beats: 16.0),
        DelayDivision(name: "8 bar", beats: 32.0),
    ]

    static func msAt(index: Int, bpm: Double) -> Double {
        let idx = max(0, min(all.count - 1, index))
        let beatMs = 60_000.0 / max(bpm, 1)
        return all[idx].beats * beatMs
    }

    static func label(index: Int, bpm: Double) -> String {
        let idx = max(0, min(all.count - 1, index))
        let ms = msAt(index: idx, bpm: bpm)
        return "\(all[idx].name) (\(Int(ms.rounded())) ms)"
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter "Delay Tests"`
Expected: 26 tests pass (18 existing delay tests + 8 new division tests)

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/DelayDivisions.swift Tests/GroovyBoxTests/DelayTests.swift
git commit -m "feat: add DelayDivision utility with 17 divisions and BPM conversion"
```

---

### Task 2: KnobView displayLabel Extension

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift`

- [ ] **Step 1: Add displayLabel property**

Read `Sources/GroovyBox/Views/KnobView.swift`. It currently has a `let label: String` property and renders `Text(label)` in the body.

Add an optional `displayLabel` property after `label`:

```swift
struct KnobView: View {
    let label: String
    var displayLabel: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color
    /// Curve exponent: 1.0 = linear, >1 = more resolution at low end
    var curve: Double = 1.0

    @State private var dragStartValue: Double?
    // ... existing body
```

Then in the body, find the line `Text(label)` and replace it with:

```swift
            Text(displayLabel ?? label)
```

All other code stays identical. Existing call sites don't need changes because `displayLabel` defaults to `nil`.

- [ ] **Step 2: Verify build**

Run: `swift build`
Expected: Build succeeds with no errors

- [ ] **Step 3: Run full test suite**

Run: `swift test`
Expected: All 204 tests pass (196 existing + 8 division)

- [ ] **Step 4: Commit**

```
git add Sources/GroovyBox/Views/KnobView.swift
git commit -m "feat: add optional displayLabel override to KnobView"
```

---

### Task 3: FXPanel Sync State + Helpers

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

- [ ] **Step 1: Add sync state properties**

Read `Sources/GroovyBox/Views/FXPanel.swift`. Find the existing delay `@State` vars (around line 29-55). After `@State private var dlImpedance: Double = 1.0`, add:

```swift
    // Delay BPM sync state
    @State private var dlSyncEuclid: Bool = false
    @State private var dlDivEuclid: Double = 5   // default 1/8
    @State private var dlSyncBBD: Bool = false
    @State private var dlDivBBD: Double = 5
    @State private var dlSyncPitch: Bool = false
    @State private var dlDivPitch: Double = 5
```

- [ ] **Step 2: Add syncToggle helper method**

Add this method near the existing `chipMenu`, `bandsMenu` etc. computed properties (inside the `FXPanel` struct):

```swift
    private func syncToggle(isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            pushDelayState()
        } label: {
            Text("SYNC")
                .font(GroovyTheme.mono(9, weight: .bold))
                .foregroundStyle(isOn.wrappedValue ? GroovyTheme.base : GroovyTheme.overlay1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3)
                    .fill(isOn.wrappedValue ? color : GroovyTheme.surface0))
        }
        .buttonStyle(.plain)
    }
```

- [ ] **Step 3: Add three time-control helper views**

Add these three computed properties inside `FXPanel`:

```swift
    private var euclidTimeControl: some View {
        HStack(spacing: 4) {
            if dlSyncEuclid {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(dlDivEuclid), bpm: patternView.bpm),
                    value: $dlDivEuclid,
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: $dlTime, range: 10...250, color: color)
            }
            syncToggle(isOn: $dlSyncEuclid)
        }
    }

    private var bbdTimeControl: some View {
        HStack(spacing: 4) {
            if dlSyncBBD {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(dlDivBBD), bpm: patternView.bpm),
                    value: $dlDivBBD,
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: $dlTime, range: 10...1365, color: color, curve: 2.0)
            }
            syncToggle(isOn: $dlSyncBBD)
        }
    }

    private var pitchTimeControl: some View {
        HStack(spacing: 4) {
            if dlSyncPitch {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(dlDivPitch), bpm: patternView.bpm),
                    value: $dlDivPitch,
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: $dlTime, range: 10...2000, color: color, curve: 2.0)
            }
            syncToggle(isOn: $dlSyncPitch)
        }
    }
```

- [ ] **Step 4: Verify build**

Run: `swift build`
Expected: Build succeeds (these are new helpers not yet used, so they compile in isolation)

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: add delay sync state and time control helpers to FXPanel"
```

---

### Task 4: Wire Sync Time Controls into delayKnobs

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

- [ ] **Step 1: Replace TIME knob in case 1 (Euclidean)**

In the `delayKnobs` @ViewBuilder, find case 1. It currently has:

```swift
        case 1: // Euclidean
            KnobView(label: "STEPS", value: $dlSteps, range: 4...32, color: color)
            KnobView(label: "TAPS", value: $dlTaps, range: 1...16, color: color)
            KnobView(label: "TIME", value: $dlTime, range: 10...250, color: color)
            KnobView(label: "FDBK", value: $dlFeedback, range: 0...0.9, color: color)
            KnobView(label: "DECAY", value: $dlDecay, range: 0.3...1, color: color)
            KnobView(label: "FILTER", value: $dlFilter, range: 500...18000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $dlMix, range: 0...1, color: color)
```

Replace the `KnobView(label: "TIME", ...)` line with:

```swift
            euclidTimeControl
```

- [ ] **Step 2: Replace TIME knob in case 2 (BBD)**

Find case 2. It has:

```swift
        case 2: // BBD
            KnobView(label: "TIME", value: $dlTime, range: 10...1365, color: color, curve: 2.0)
            KnobView(label: "FDBK", value: $dlFeedback, range: 0...0.9, color: color)
            // ... more knobs
```

Replace the `KnobView(label: "TIME", ...)` line with:

```swift
            bbdTimeControl
```

- [ ] **Step 3: Replace TIME knob in case 4 (Pitch-Shift)**

Find case 4. It has:

```swift
        case 4: // Pitch-Shift
            KnobView(label: "TIME", value: $dlTime, range: 10...2000, color: color, curve: 2.0)
            shiftMenu
            // ... more knobs
```

Replace the `KnobView(label: "TIME", ...)` line with:

```swift
            pitchTimeControl
```

- [ ] **Step 4: Verify build**

Run: `swift build`
Expected: Build succeeds

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: wire sync time controls into delayKnobs for Euclidean/BBD/Pitch-Shift"
```

---

### Task 5: Update pushDelayState for Synced Time

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

- [ ] **Step 1: Update case 1 (Euclidean) in pushDelayState**

Find `pushDelayState()`. Case 1 currently looks like:

```swift
        case 1:
            params["dl_steps"] = dlSteps; params["dl_taps"] = dlTaps
            params["dl_time"] = dlTime; params["dl_feedback"] = dlFeedback
            params["dl_decay"] = dlDecay; params["dl_filter"] = dlFilter
```

Replace with:

```swift
        case 1:
            params["dl_steps"] = dlSteps; params["dl_taps"] = dlTaps
            params["dl_time"] = dlSyncEuclid
                ? DelayDivision.msAt(index: Int(dlDivEuclid), bpm: patternView.bpm)
                : dlTime
            params["dl_feedback"] = dlFeedback
            params["dl_decay"] = dlDecay; params["dl_filter"] = dlFilter
```

- [ ] **Step 2: Update case 2 (BBD) in pushDelayState**

Case 2 currently has:

```swift
        case 2:
            params["dl_time"] = dlTime; params["dl_feedback"] = dlFeedback
            params["dl_drive"] = dlDrive; params["dl_tone"] = dlTone
            params["dl_lfo_rate"] = dlLfoRate; params["dl_lfo_depth"] = dlLfoDepth
            params["dl_chip"] = dlChip
```

Replace with:

```swift
        case 2:
            params["dl_time"] = dlSyncBBD
                ? DelayDivision.msAt(index: Int(dlDivBBD), bpm: patternView.bpm)
                : dlTime
            params["dl_feedback"] = dlFeedback
            params["dl_drive"] = dlDrive; params["dl_tone"] = dlTone
            params["dl_lfo_rate"] = dlLfoRate; params["dl_lfo_depth"] = dlLfoDepth
            params["dl_chip"] = dlChip
```

- [ ] **Step 3: Update case 4 (Pitch-Shift) in pushDelayState**

Case 4 currently has:

```swift
        case 4:
            params["dl_time"] = dlTime; params["dl_shift"] = dlShift
            params["dl_feedback"] = dlFeedback; params["dl_grain"] = dlGrain
            params["dl_filter"] = dlFilter
```

Replace with:

```swift
        case 4:
            params["dl_time"] = dlSyncPitch
                ? DelayDivision.msAt(index: Int(dlDivPitch), bpm: patternView.bpm)
                : dlTime
            params["dl_shift"] = dlShift
            params["dl_feedback"] = dlFeedback; params["dl_grain"] = dlGrain
            params["dl_filter"] = dlFilter
```

- [ ] **Step 4: Verify build**

Run: `swift build`
Expected: Build succeeds

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: compute synced dl_time from BPM in pushDelayState"
```

---

### Task 6: Wire onChange Observers for Sync State + BPM

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

- [ ] **Step 1: Create DelayObserverC for sync state**

Find the existing `DelayObserverA` and `DelayObserverB` ViewModifier structs at the bottom of the file. Add a new one after them:

```swift
private struct DelayObserverC: ViewModifier {
    @Binding var dlSyncEuclid: Bool
    @Binding var dlDivEuclid: Double
    @Binding var dlSyncBBD: Bool
    @Binding var dlDivBBD: Double
    @Binding var dlSyncPitch: Bool
    @Binding var dlDivPitch: Double
    let bpm: Double
    let pushDelayState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: dlSyncEuclid) { pushDelayState() }
            .onChange(of: dlDivEuclid) { pushDelayState() }
            .onChange(of: dlSyncBBD) { pushDelayState() }
            .onChange(of: dlDivBBD) { pushDelayState() }
            .onChange(of: dlSyncPitch) { pushDelayState() }
            .onChange(of: dlDivPitch) { pushDelayState() }
            .onChange(of: bpm) { pushDelayState() }
    }
}
```

- [ ] **Step 2: Apply DelayObserverC in the body**

Find where `DelayObserverA` and `DelayObserverB` are applied (via `.modifier(...)` calls in the body, around line 67-72). After the existing `DelayObserverB` modifier, add:

```swift
            .modifier(DelayObserverC(
                dlSyncEuclid: $dlSyncEuclid, dlDivEuclid: $dlDivEuclid,
                dlSyncBBD: $dlSyncBBD, dlDivBBD: $dlDivBBD,
                dlSyncPitch: $dlSyncPitch, dlDivPitch: $dlDivPitch,
                bpm: patternView.bpm,
                pushDelayState: pushDelayState
            ))
```

- [ ] **Step 3: Verify build**

Run: `swift build`
Expected: Build succeeds

- [ ] **Step 4: Run full test suite**

Run: `swift test`
Expected: All 204 tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: observe sync state and BPM changes to push delay params"
```

---

### Task 7: Update TODO and Manual Verification

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Mark BPM sync items as done**

Find and update these two lines in the v0.6 section:

```
- [ ] Delay time BPM sync -- optional tempo lock with division picker (1/4, 1/8, 1/16, 1/8T, dotted, etc.)
- [ ] Delay time display -- show ms value and current division label when BPM-locked
```

Replace with a single merged line:

```
- [x] Delay time BPM sync -- optional tempo lock for Euclidean/BBD/Pitch-Shift with 17 divisions (simple + triplets + dotted) and live ms/division display
```

- [ ] **Step 2: Commit**

```
git add TODO.md
git commit -m "docs: mark delay BPM sync as done in v0.6 TODO"
```

- [ ] **Step 3: Manual verification**

Run: `swift run`
Steps:
1. Click a track, open editor, FX tab, TRACK mode
2. Scroll right in FX panel to DELAY section
3. Set delay type to BBD
4. Click SYNC button next to TIME knob -- should toggle on
5. Drag TIME knob -- label should show "1/8 (250 ms)" format, cycling through divisions
6. Listen: repeats should now lock to tempo
7. Change BPM in the transport bar -- delay repeats should automatically retune
8. Click SYNC off -- TIME knob returns to free ms mode with default "TIME" label
9. Repeat for Euclidean and Pitch-Shift delay types
10. Verify Waveguide and Per-Band delays do NOT show a SYNC button (they're not synced types)
