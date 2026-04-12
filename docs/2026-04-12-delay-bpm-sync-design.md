# Delay BPM Sync -- Design Spec

Adds optional tempo-locked delay time for Euclidean, BBD, and Pitch-Shift
delays. Waveguide has no delay time (resonant frequency) and Per-Band has
two times (base and spread) with no single-value sync interpretation, so
both stay free-running.

---

## DelayDivision Utility

New file `Sources/GroovyBox/DSP/DelayDivisions.swift`. Pure utility, no state:

```swift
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

17 divisions total: simple + triplets + dotted. Independent of any delay
effect -- any synced delay type uses the same table.

---

## KnobView Extension

Add optional `displayLabel` that overrides the static `label` when set:

```swift
struct KnobView: View {
    let label: String
    var displayLabel: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color
    var curve: Double = 1.0
    // ... existing body

    // In body, replace `Text(label)` with:
    Text(displayLabel ?? label)
        .font(GroovyTheme.mono(11, weight: .semibold))
        .foregroundStyle(GroovyTheme.overlay1)
        .lineLimit(1)
}
```

Existing call sites unchanged. New call sites pass a live-updated label
like `"1/8 (250 ms)"` that recomputes on every SwiftUI render.

---

## FXPanel Integration

### New State

Three sync toggles and three division indices, one per synced delay type:

```swift
@State private var dlSyncEuclid: Bool = false
@State private var dlDivEuclid: Double = 5   // default 1/8
@State private var dlSyncBBD: Bool = false
@State private var dlDivBBD: Double = 5
@State private var dlSyncPitch: Bool = false
@State private var dlDivPitch: Double = 5
```

### BPM Source

`patternView.bpm` is already accessible on FXPanel (`@Bindable var patternView: PatternView`). Read inside `pushDelayState()` and when formatting knob labels.

### Sync Toggle Button

Compact button shown next to the TIME knob for synced delay types:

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

### Conditional Time Knob

When synced, the TIME knob becomes a division stepper with the live label:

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
            KnobView(label: "TIME", value: $dlTime, range: 10...250, color: color, curve: 2.0)
        }
        syncToggle(isOn: $dlSyncEuclid)
    }
}
```

Similar helpers for BBD (range 10-1365) and Pitch-Shift (range 10-2000).

The `delayKnobs` @ViewBuilder calls `euclidTimeControl` / `bbdTimeControl` / `pitchTimeControl` in place of the direct TIME KnobView for cases 1, 2, and 4.

### pushDelayState() Update

When synced, compute `dl_time` from the division table:

```swift
case 1: // Euclidean
    params["dl_steps"] = dlSteps; params["dl_taps"] = dlTaps
    params["dl_time"] = dlSyncEuclid
        ? DelayDivision.msAt(index: Int(dlDivEuclid), bpm: patternView.bpm)
        : dlTime
    params["dl_feedback"] = dlFeedback
    params["dl_decay"] = dlDecay; params["dl_filter"] = dlFilter

case 2: // BBD
    params["dl_time"] = dlSyncBBD
        ? DelayDivision.msAt(index: Int(dlDivBBD), bpm: patternView.bpm)
        : dlTime
    params["dl_feedback"] = dlFeedback
    params["dl_drive"] = dlDrive; params["dl_tone"] = dlTone
    params["dl_lfo_rate"] = dlLfoRate; params["dl_lfo_depth"] = dlLfoDepth
    params["dl_chip"] = dlChip

case 4: // Pitch-Shift
    params["dl_time"] = dlSyncPitch
        ? DelayDivision.msAt(index: Int(dlDivPitch), bpm: patternView.bpm)
        : dlTime
    params["dl_shift"] = dlShift
    params["dl_feedback"] = dlFeedback; params["dl_grain"] = dlGrain
    params["dl_filter"] = dlFilter
```

### BPM Change Handling

Add an `.onChange(of: patternView.bpm)` modifier on the FXPanel body that calls `pushDelayState()`. This recomputes `dl_time` with the new BPM for any currently-synced delay. The DSP doesn't care -- it sees the same `dl_time` parameter it always did.

### onChange Observers

Add `.onChange(of: dlSyncEuclid)`, `.onChange(of: dlDivEuclid)`, and the same pairs for BBD and Pitch-Shift, each calling `pushDelayState()`. These fold into the existing DelayObserverA/B modifier split to avoid type-checker timeouts.

---

## Files

| File | Purpose |
|------|---------|
| `Sources/GroovyBox/DSP/DelayDivisions.swift` | Division table + conversion helpers |
| `Sources/GroovyBox/Views/KnobView.swift` | Add `displayLabel: String?` |
| `Sources/GroovyBox/Views/FXPanel.swift` | Sync state, toggle button, conditional time knob, BPM observer |
| `Tests/GroovyBoxTests/DelayTests.swift` | Unit tests for DelayDivision |

---

## Test Plan

- `DelayDivision.msAt(index: 8, bpm: 120) == 500` (1/4 at 120 BPM)
- `DelayDivision.msAt(index: 5, bpm: 120) == 250` (1/8 at 120 BPM)
- `DelayDivision.msAt(index: 5, bpm: 60) == 500` (1/8 at 60 BPM)
- `DelayDivision.msAt(index: 4, bpm: 120)` ≈ `166.67` (1/8T at 120 BPM)
- `DelayDivision.label(index: 5, bpm: 120) == "1/8 (250 ms)"`
- `DelayDivision.msAt` clamps out-of-range indices
- All 18 existing delay tests still pass (no DSP changes)

Manual verification: start playback, enable SYNC on BBD delay, drag TIME knob through divisions, hear clear tempo-locked repeats. Change BPM, verify delay time updates automatically.
