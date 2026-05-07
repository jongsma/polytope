# Bordered Buttons + Native Pickers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate stateless action buttons in TapTempoButton / algorithm-controls preset rows / ExportView Cancel from custom `RoundedRectangle`-shaped Buttons to `.bordered`, and migrate the 7 `Menu`-disguised-as-pill pulldowns in FXPanel to native `Picker(.menu)`.

**Architecture:** Per-call-site swap. Action-button sites collapse `Button { ... } label: { Text + padding + background } .buttonStyle(.plain)` to `Button(name) { ... } .buttonStyle(.bordered) .controlSize(.small)`. Pulldown sites collapse `Menu { Button("LP") { ... } ... } label: { pulldownPill(...) } .menuStyle(.button) .buttonStyle(.plain)` to `Picker(value:) { Text("LP").tag(Double(0)) ... } .pickerStyle(.menu) .labelsHidden() .fixedSize()`. After all 7 FXPanel pulldowns migrate, the `pulldownPill(_:compact:)` helper is deleted.

**Tech Stack:** Swift 6, SwiftUI (`Button`, `Picker(.menu)`, `.controlSize(.small)`).

**Spec:** `docs/plans/2026-05-07-bordered-buttons-design.md`

---

## File Structure

No new files. Modified:

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/TapTempoButton.swift` | TAP button → `.bordered`. Drop `liquidGlassBackground` + `clipShape`. |
| `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift` | Preset row → `.bordered .controlSize(.small)`. |
| `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift` | Preset row → `.bordered .controlSize(.small)`. |
| `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift` | Preset row + `+2` + `+3` buttons → `.bordered .controlSize(.small)`. Group cells stay custom. |
| `Sources/GroovyBox/Export/ExportView.swift` | Cancel → `.bordered`. |
| `Sources/GroovyBox/Views/FXPanel.swift` | All 7 `Menu` pulldowns → `Picker(.menu)`. Delete `pulldownPill` helper. |
| `TODO.md` | Close out the `.controlGroup` / `.bordered` sub-bullet. |

---

## Task 1: TapTempoButton → `.bordered`

**Files:**
- Modify: `Sources/GroovyBox/Views/TapTempoButton.swift`

- [ ] **Step 1: Replace the body**

The current body:
```swift
var body: some View {
    Button {
        registerTap()
    } label: {
        Text("TAP")
            .font(.mono(.body, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .liquidGlassBackground()
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .tooltip("Tap tempo (T) -- click on each beat to set BPM from your tapping")
    .accessibilityLabel("Tap tempo")
    .keyboardShortcut("t", modifiers: [])
}
```

becomes:
```swift
var body: some View {
    Button("TAP") {
        registerTap()
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .tooltip("Tap tempo (T) -- click on each beat to set BPM from your tapping")
    .accessibilityLabel("Tap tempo")
    .keyboardShortcut("t", modifiers: [])
}
```

The `@Environment(\.theme) private var theme` declaration at the top of the struct is no longer used after this migration (the previous `liquidGlassBackground()` and `theme` references are gone). Remove that line too.

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full suite**

Run: `swift test`
Expected: full suite green.

- [ ] **Step 4: Manual smoke test**

Run: `swift run`. The TAP button in the transport bar now renders with the macOS bordered style. Click repeatedly to set BPM; press the `T` key to verify the keyboard shortcut still works; hover for the tooltip.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/TapTempoButton.swift
git commit -m "feat: TAP TEMPO button to bordered style"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: Algorithm-controls preset buttons → `.bordered`

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`

Each algorithm-controls panel ends with an `HStack(spacing: 6)` of preset buttons. The same custom-pill pattern repeats across all three. Aksak additionally has `+2` and `+3` group-add buttons in a separate row.

- [ ] **Step 1: Migrate `EuclideanControls.swift` preset row**

Find the preset-button block (around lines 28-44):
```swift
HStack(spacing: 6) {
    ForEach(EuclideanGenerator.presets, id: \.0) { name, preset in
        Button {
            k = preset.k
            n = preset.n
            applyGenerator()
        } label: {
            Text(name)
                .font(.mono(.footnote, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(theme.crust))
        }
        .buttonStyle(.plain)
    }
}
```

Replace with:
```swift
HStack(spacing: 6) {
    ForEach(EuclideanGenerator.presets, id: \.0) { name, preset in
        Button(name) {
            k = preset.k
            n = preset.n
            applyGenerator()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
```

After this migration the `@Environment(\.theme) private var theme` declaration may still be in use elsewhere in the file -- verify with `grep -n "theme\." Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`. If the count is zero, remove the declaration; if non-zero, leave it.

- [ ] **Step 2: Migrate `CellularControls.swift` preset row**

Find the preset-button block (around lines 21-37):
```swift
HStack(spacing: 6) {
    ForEach(CellularGenerator.presets, id: \.1) { name, ruleNum in
        Button {
            rule = ruleNum
            applyGenerator()
        } label: {
            Text(name)
                .font(.mono(.footnote, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(theme.crust))
        }
        .buttonStyle(.plain)
    }
}
```

Replace with:
```swift
HStack(spacing: 6) {
    ForEach(CellularGenerator.presets, id: \.1) { name, ruleNum in
        Button(name) {
            rule = ruleNum
            applyGenerator()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
```

Verify `theme` usage as in Step 1.

- [ ] **Step 3: Migrate `AksakControls.swift` `+2` button**

Find the `+2` button block (around lines 36-50):
```swift
Button {
    groups.append(2)
    applyGenerator()
} label: {
    Text("+2")
        .font(.mono(.subheadline, weight: .bold))
        .foregroundStyle(Color.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.08))
        )
}
.buttonStyle(.plain)
```

Replace with:
```swift
Button("+2") {
    groups.append(2)
    applyGenerator()
}
.buttonStyle(.bordered)
.controlSize(.small)
```

- [ ] **Step 4: Migrate `AksakControls.swift` `+3` button**

Find the `+3` button block (around lines 52-66) and apply the same pattern as Step 3:
```swift
Button("+3") {
    groups.append(3)
    applyGenerator()
}
.buttonStyle(.bordered)
.controlSize(.small)
```

- [ ] **Step 5: Migrate `AksakControls.swift` preset row**

Find the preset-button block (around lines 69-84):
```swift
HStack(spacing: 6) {
    ForEach(AksakGenerator.presets, id: \.0) { name, preset in
        Button {
            groups = preset.groups
            applyGenerator()
        } label: {
            Text(name)
                .font(.mono(.footnote, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(theme.crust))
        }
        .buttonStyle(.plain)
    }
}
```

Replace with:
```swift
HStack(spacing: 6) {
    ForEach(AksakGenerator.presets, id: \.0) { name, preset in
        Button(name) {
            groups = preset.groups
            applyGenerator()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
```

DO NOT touch the group-cells row above (the `ForEach(Array(groups.enumerated()), id: \.offset)` block that renders the `3` / `2` / `2` colored rectangles). Those are selection-state UI and stay custom. Same for the formula `Text` at the top of the panel.

Verify `theme` usage in AksakControls as in Step 1.

- [ ] **Step 6: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 7: Run full suite**

Run: `swift test`
Expected: full suite green.

- [ ] **Step 8: Manual smoke test**

Run: `swift run`. Open Euclidean / Cellular / Aksak modes on any track. For each:
- Click each preset button -- pattern updates.
- For Aksak: click `+2` and `+3` -- group is added; click a group cell to remove it (custom UI still works); click a preset (Bulgarian / Greek / etc.) -- group structure replaces.
- Confirm the bordered buttons feel "macOS native".

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift
git commit -m "feat: bordered preset buttons in algorithm controls"
```

---

## Task 3: ExportView Cancel → `.bordered`

**Files:**
- Modify: `Sources/GroovyBox/Export/ExportView.swift`

The Export sheet has `Cancel` (`.buttonStyle(.plain)`) and `Export` (`.borderedProminent`) side by side. Just bring Cancel up to native style; leave Export alone.

- [ ] **Step 1: Replace the Cancel button**

Find the Cancel button (around lines 151-155):
```swift
Button("Cancel") {
    isPresented = false
}
.buttonStyle(.plain)
.foregroundStyle(Color.secondary.opacity(0.6))
```

Replace with:
```swift
Button("Cancel") {
    isPresented = false
}
.buttonStyle(.bordered)
```

Drop the explicit `.foregroundStyle(...)` -- `.bordered` provides system colors.

DO NOT touch the Export button below it -- it's already `.borderedProminent`. DO NOT touch the "ALL/NONE" text button or any track-selection pill above the Cancel/Export row.

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full suite**

Run: `swift test`
Expected: full suite green.

- [ ] **Step 4: Manual smoke test**

Run: `swift run`. Open the export sheet (the export button in the toolbar / wherever it lives). Confirm Cancel is bordered, Export is `.borderedProminent`, and clicking Cancel dismisses the sheet.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Export/ExportView.swift
git commit -m "feat: ExportView Cancel button to bordered style"
```

---

## Task 4: FXPanel pulldowns → `Picker(.menu)`

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

7 `Menu`-disguised-as-pill pulldowns become `Picker(.menu)`. After all 7 migrate, the `pulldownPill(_:compact:)` helper has no callers and is deleted.

The state types are all `Double` (e.g. `trackFX.filterType: Double`, `trackFX.delayType: Double`). Picker tags must be `Double(N)` to match. Each migrated Picker uses a custom `Binding<Double>` with a `set` closure that mirrors the existing button-action setter chain (writes through `setTrackFX(track, st)` and calls `pushState()` or `pushDelayState()` as appropriate).

For all 7 sites: preserve the surrounding `.fixedSize()` modifier and any existing `.tooltip(...)` modifiers. Preserve the `Text("TYPE")` / `Text("CHIP")` / etc. label and outer `VStack` chrome unchanged.

- [ ] **Step 1: Migrate the filter type pulldown (lines ~371-411)**

Find:
```swift
Menu {
    Button {
        var st = patternView.trackFX(track)
        st.filterType = 0
        patternView.setTrackFX(track, st)
        pushState()
    } label: {
        HStack {
            Text("Lowpass")
            if Int(patternView.trackFX(track).filterType) == 0 { Image(systemName: "checkmark") }
        }
    }
    Button {
        var st = patternView.trackFX(track)
        st.filterType = 1
        patternView.setTrackFX(track, st)
        pushState()
    } label: {
        HStack {
            Text("Highpass")
            if Int(patternView.trackFX(track).filterType) == 1 { Image(systemName: "checkmark") }
        }
    }
    Button {
        var st = patternView.trackFX(track)
        st.filterType = 2
        patternView.setTrackFX(track, st)
        pushState()
    } label: {
        HStack {
            Text("Bandpass")
            if Int(patternView.trackFX(track).filterType) == 2 { Image(systemName: "checkmark") }
        }
    }
} label: {
    pulldownPill(["LP", "HP", "BP"][Int(patternView.trackFX(track).filterType)])
}
.menuStyle(.button)
.buttonStyle(.plain)
.fixedSize()
```

Replace with:
```swift
Picker("Filter type", selection: Binding<Double>(
    get: { patternView.trackFX(track).filterType },
    set: { newValue in
        var st = patternView.trackFX(track)
        st.filterType = newValue
        patternView.setTrackFX(track, st)
        pushState()
    }
)) {
    Text("LP").tag(Double(0))
    Text("HP").tag(Double(1))
    Text("BP").tag(Double(2))
}
.pickerStyle(.menu)
.labelsHidden()
.fixedSize()
```

The `Picker` content uses the abbreviated labels (LP / HP / BP) so the rendered selected value matches what the old `pulldownPill` displayed. The accessibility label (`"Filter type"`) is the long-form name -- `.labelsHidden()` hides it visually but keeps it for VoiceOver.

- [ ] **Step 2: Migrate the delay type pulldown (`delayTypeChip`, lines ~534-553)**

Find:
```swift
@ViewBuilder
private var delayTypeChip: some View {
    let dt = Int(patternView.trackFX(track).delayType)
    let helpText = ["No delay", "Euclidean delay", "BBD / PT2399 bucket-brigade", "Per-band delay", "Pitch-shift delay", "Waveguide network delay"][dt]
    Menu {
        ForEach(Array(zip(1..., ["Euclidean", "BBD", "Per-Band", "Pitch-Shift", "Waveguide"])), id: \.0) { (idx, name) in
            Button {
                setDelayType(Double(idx))
            } label: {
                HStack { Text(name); if dt == idx { Image(systemName: "checkmark") } }
            }
        }
    } label: {
        pulldownPill(["", "EUCLID", "BBD", "BAND", "PITCH", "WGUIDE"][dt], compact: true)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .fixedSize()
    .tooltip(helpText)
}
```

Replace with:
```swift
@ViewBuilder
private var delayTypeChip: some View {
    let dt = Int(patternView.trackFX(track).delayType)
    let helpText = ["No delay", "Euclidean delay", "BBD / PT2399 bucket-brigade", "Per-band delay", "Pitch-shift delay", "Waveguide network delay"][dt]
    Picker("Delay type", selection: Binding<Double>(
        get: { patternView.trackFX(track).delayType },
        set: { newValue in setDelayType(newValue) }
    )) {
        Text("EUCLID").tag(Double(1))
        Text("BBD").tag(Double(2))
        Text("BAND").tag(Double(3))
        Text("PITCH").tag(Double(4))
        Text("WGUIDE").tag(Double(5))
    }
    .pickerStyle(.menu)
    .labelsHidden()
    .fixedSize()
    .tooltip(helpText)
}
```

`setDelayType(_:)` is the existing helper that handles "remember last active type" semantics; the Picker's `set` just delegates to it.

The Picker has 5 options (delay types 1-5). Type 0 = bypassed and is reached via the bypass button next to the chip, not the chip itself, so the Picker doesn't need a "no delay" option. This matches the original Menu (which also only listed types 1-5).

- [ ] **Step 3: Migrate the chip menu (`chipMenu`, lines ~725-746)**

Find:
```swift
private var chipMenu: some View {
    VStack(spacing: 6) {
        Menu {
            ForEach(Array(["MN3005", "MN3205", "SAD1024", "PT2399"].enumerated()), id: \.offset) { idx, name in
                Button {
                    var st = patternView.trackFX(track); st.dlChip = Double(idx)
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text(name); if Int(patternView.trackFX(track).dlChip) == idx { Image(systemName: "checkmark") } }
                }
            }
        } label: {
            pulldownPill(["MN3005", "MN3205", "SAD1024", "PT2399"][Int(patternView.trackFX(track).dlChip)])
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        Text("CHIP")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

Replace with:
```swift
private var chipMenu: some View {
    VStack(spacing: 6) {
        Picker("Chip", selection: Binding<Double>(
            get: { patternView.trackFX(track).dlChip },
            set: { newValue in
                var st = patternView.trackFX(track)
                st.dlChip = newValue
                patternView.setTrackFX(track, st)
                pushDelayState()
            }
        )) {
            Text("MN3005").tag(Double(0))
            Text("MN3205").tag(Double(1))
            Text("SAD1024").tag(Double(2))
            Text("PT2399").tag(Double(3))
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        Text("CHIP")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

- [ ] **Step 4: Migrate the bands menu (`bandsMenu`, lines ~748-769)**

Find:
```swift
private var bandsMenu: some View {
    VStack(spacing: 6) {
        Menu {
            ForEach(2...4, id: \.self) { n in
                Button {
                    var st = patternView.trackFX(track); st.dlBands = Double(n)
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text("\(n)"); if Int(patternView.trackFX(track).dlBands) == n { Image(systemName: "checkmark") } }
                }
            }
        } label: {
            pulldownPill("\(Int(patternView.trackFX(track).dlBands))")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        Text("BANDS")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

Replace with:
```swift
private var bandsMenu: some View {
    VStack(spacing: 6) {
        Picker("Bands", selection: Binding<Double>(
            get: { patternView.trackFX(track).dlBands },
            set: { newValue in
                var st = patternView.trackFX(track)
                st.dlBands = newValue
                patternView.setTrackFX(track, st)
                pushDelayState()
            }
        )) {
            ForEach(2...4, id: \.self) { n in
                Text("\(n)").tag(Double(n))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        Text("BANDS")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

The `ForEach(2...4)` inside the `Picker` content is supported -- SwiftUI's `Picker` content is a `ViewBuilder` that accepts `ForEach`.

- [ ] **Step 5: Migrate the shift menu (`shiftMenu`, lines ~771-792)**

Find:
```swift
private var shiftMenu: some View {
    VStack(spacing: 6) {
        Menu {
            ForEach(-24...24, id: \.self) { st in
                Button {
                    var fxSt = patternView.trackFX(track); fxSt.dlShift = Double(st)
                    patternView.setTrackFX(track, fxSt); pushDelayState()
                } label: {
                    HStack { Text("\(st > 0 ? "+" : "")\(st) st"); if Int(patternView.trackFX(track).dlShift) == st { Image(systemName: "checkmark") } }
                }
            }
        } label: {
            pulldownPill("\(Int(patternView.trackFX(track).dlShift) > 0 ? "+" : "")\(Int(patternView.trackFX(track).dlShift)) st")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        Text("SHIFT")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

Replace with:
```swift
private var shiftMenu: some View {
    VStack(spacing: 6) {
        Picker("Shift", selection: Binding<Double>(
            get: { patternView.trackFX(track).dlShift },
            set: { newValue in
                var fxSt = patternView.trackFX(track)
                fxSt.dlShift = newValue
                patternView.setTrackFX(track, fxSt)
                pushDelayState()
            }
        )) {
            ForEach(-24...24, id: \.self) { st in
                Text("\(st > 0 ? "+" : "")\(st) st").tag(Double(st))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        Text("SHIFT")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

49 options is a long menu but native `Picker(.menu)` handles it fine (macOS will scroll).

- [ ] **Step 6: Migrate the preset menu (`presetMenu`, lines ~794-815)**

Find:
```swift
private var presetMenu: some View {
    VStack(spacing: 6) {
        Menu {
            ForEach(Array(["Unison", "Fifth", "Metal", "Custom"].enumerated()), id: \.offset) { idx, name in
                Button {
                    var st = patternView.trackFX(track); st.dlPreset = Double(idx)
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text(name); if Int(patternView.trackFX(track).dlPreset) == idx { Image(systemName: "checkmark") } }
                }
            }
        } label: {
            pulldownPill(["Unison", "Fifth", "Metal", "Custom"][Int(patternView.trackFX(track).dlPreset)])
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        Text("PRESET")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

Replace with:
```swift
private var presetMenu: some View {
    VStack(spacing: 6) {
        Picker("Preset", selection: Binding<Double>(
            get: { patternView.trackFX(track).dlPreset },
            set: { newValue in
                var st = patternView.trackFX(track)
                st.dlPreset = newValue
                patternView.setTrackFX(track, st)
                pushDelayState()
            }
        )) {
            Text("Unison").tag(Double(0))
            Text("Fifth").tag(Double(1))
            Text("Metal").tag(Double(2))
            Text("Custom").tag(Double(3))
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        Text("PRESET")
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
}
```

- [ ] **Step 7: Migrate the reverb type pulldown (`reverbTypeChip`, lines ~854-873)**

Find:
```swift
@ViewBuilder
private var reverbTypeChip: some View {
    let rt = Int(patternView.trackFX(track).reverbType)
    let helpText = ["No reverb", "FDN reverb", "Spring reverb", "Diffusion reverb", "Granular reverb", "Plate reverb", "Modal reverb"][rt]
    Menu {
        ForEach(Array(zip(1..., ["FDN", "Spring", "Diffusion", "Granular", "Plate", "Modal"])), id: \.0) { (idx, name) in
            Button {
                setReverbType(Double(idx))
            } label: {
                HStack { Text(name); if rt == idx { Image(systemName: "checkmark") } }
            }
        }
    } label: {
        pulldownPill(["", "FDN", "SPRING", "DIFF", "GRAIN", "PLATE", "MODAL"][rt], compact: true)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .fixedSize()
    .tooltip(helpText)
}
```

Replace with:
```swift
@ViewBuilder
private var reverbTypeChip: some View {
    let rt = Int(patternView.trackFX(track).reverbType)
    let helpText = ["No reverb", "FDN reverb", "Spring reverb", "Diffusion reverb", "Granular reverb", "Plate reverb", "Modal reverb"][rt]
    Picker("Reverb type", selection: Binding<Double>(
        get: { patternView.trackFX(track).reverbType },
        set: { newValue in setReverbType(newValue) }
    )) {
        Text("FDN").tag(Double(1))
        Text("SPRING").tag(Double(2))
        Text("DIFF").tag(Double(3))
        Text("GRAIN").tag(Double(4))
        Text("PLATE").tag(Double(5))
        Text("MODAL").tag(Double(6))
    }
    .pickerStyle(.menu)
    .labelsHidden()
    .fixedSize()
    .tooltip(helpText)
}
```

`setReverbType(_:)` is the existing helper for last-active-type semantics. Type 0 = bypassed, reached via the bypass button, not the chip.

- [ ] **Step 8: Delete the `pulldownPill` helper**

Find the helper at lines ~111-130:
```swift
/// Shared label for in-panel `Menu` pulldowns. Adds a subtle chevron
/// next to the value so it's visibly a menu instead of a static label.
/// `compact = true` uses tighter padding + smaller corner radius to
/// match the title-pill row in the delay / reverb sections; default
/// matches the knob-slot pickers used elsewhere.
private func pulldownPill(_ text: String, compact: Bool = false) -> some View {
    HStack(spacing: 5) {
        Text(text)
            .font(.mono(.callout, weight: .semibold))
            .foregroundStyle(Color.primary)
        Image(systemName: "chevron.down")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
    .padding(.horizontal, pillHorizontalPadding)
    .padding(.vertical, compact ? pillVerticalPaddingCompact : pillVerticalPadding)
    .background(
        RoundedRectangle(cornerRadius: compact ? 4 : 6).fill(theme.crust)
    )
}
```

Delete it entirely. Run:
```bash
grep -n "pulldownPill" Sources/GroovyBox/Views/FXPanel.swift
```
Expected: no matches. If any remain, those call sites haven't been migrated -- go back and migrate them.

If the `pillHorizontalPadding`, `pillVerticalPadding`, `pillVerticalPaddingCompact` constants were only used by `pulldownPill`, also delete them. Run:
```bash
grep -n "pillHorizontalPadding\|pillVerticalPadding\|pillVerticalPaddingCompact" Sources/GroovyBox/Views/FXPanel.swift
```
For each constant, if its only remaining mentions are the declaration itself, delete the declaration. If something else uses them, leave them.

- [ ] **Step 9: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 10: Run full suite**

Run: `swift test`
Expected: full suite green.

- [ ] **Step 11: Manual smoke test**

Run: `swift run`. Open the FX panel for a track. For each pulldown:
- Filter (LP / HP / BP): click, select each option, confirm filter behaviour changes.
- Delay type (EUCLID / BBD / BAND / PITCH / WGUIDE): click, select each, confirm the appropriate delay knobs appear and the delay sounds correct. Hover for tooltip.
- Reverb type (FDN / SPRING / DIFF / GRAIN / PLATE / MODAL): same.
- Chip (MN3005 / MN3205 / SAD1024 / PT2399): inside BBD delay, click, select each.
- Bands (2 / 3 / 4): inside Per-Band delay, click, select each.
- Shift (-24 to +24): inside Pitch-Shift delay, click, scroll long menu.
- Preset (Unison / Fifth / Metal / Custom): inside Pitch-Shift delay, click, select each.

All Pickers should render with the macOS-native menu appearance (single click opens, selected option has a checkmark, etc.).

- [ ] **Step 12: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: native Picker(.menu) for FXPanel pulldowns"
```

---

## Task 5: TODO close-out

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Mark the v0.7 sub-bullet done**

Find the line:
```markdown
  - [ ] Use `.controlGroup` and `.bordered` button styles instead of fully custom shapes
```

Change it to:
```markdown
  - [x] Use `.bordered` button styles + native `Picker(.menu)` where appropriate -- TAP TEMPO, algorithm-controls preset rows + Aksak `+2`/`+3`, and ExportView Cancel migrated to `.bordered`. 7 FXPanel `Menu`-disguised-as-pill pulldowns migrated to `Picker(.menu)`; `pulldownPill` helper deleted. Selection pills, REROLL, Aksak group cells, and accent-palette swatches stay custom (color = state identity). `.controlGroup` deferred. See `docs/plans/2026-05-07-bordered-buttons-design.md`.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO bordered buttons + pickers complete"
```

---

## Self-review notes

1. **Picker tag types match Double state.** Each `Tag(Double(N))` cast matches the underlying `trackFX.X: Double` type. SwiftUI's Picker requires the tag type to exactly match the selection binding's wrapped type, so `Double(0)` is correct (not `0` or `Int(0)`).

2. **`pushState()` vs `pushDelayState()`.** Filter / crush / stutter Pickers need `pushState()`. Delay-related Pickers (delayTypeChip, chipMenu, bandsMenu, shiftMenu, presetMenu) and Reverb (reverbTypeChip) need `pushDelayState()` (or its reverb equivalent if one exists). The plan threads each through the existing helper functions (`setDelayType`, `setReverbType`) where they exist; otherwise the `set` closure mirrors the original Button action.

3. **No new imports needed.** SwiftUI's `Picker` and `.bordered` button style are both already in use elsewhere in the project.

4. **No new tests.** Pure presentational migration; existing tests cover the underlying state mutations.

5. **Stale SourceKit diagnostics.** As established across earlier batches, SourceKit may show "cannot find type" errors on first incremental build. `swift build` is the source of truth.
