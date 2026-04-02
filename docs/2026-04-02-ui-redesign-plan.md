# UI Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Redesign groovy.swift with a hardware-inspired aesthetic, full-height sequencer grid, and a slide-up bottom editor panel with variable height. Touch-friendly for iPad.

**Architecture:** Update GroovyTheme with new base color and font. Rebuild TransportBar, TrackRow/StepCell, and SequencerGrid to use larger touch targets and fill available space. Replace the fixed EditorPanel with a slide-up sheet that overlays the grid, containing track selector pills, tab switcher, and variable-height content (knobs, mixer sliders, or bass pitch sliders).

**Tech Stack:** Swift 6, SwiftUI, macOS 14+

**Spec:** `docs/2026-04-02-ui-redesign-design.md`

**Branch:** `feature/swiftui-migration`

---

## File Structure

```
Sources/GroovyBox/
├── Theme/
│   └── GroovyTheme.swift              # Update: darker base, add font helpers
├── Views/
│   ├── TransportBar.swift             # Rewrite: hardware aesthetic
│   ├── SequencerGrid.swift            # Rewrite: full-height flex layout
│   ├── TrackRow.swift                 # Rewrite: larger pads, flex height
│   ├── EditorPanel.swift              # Rewrite: slide-up sheet with drag handle
│   ├── KnobView.swift                # Update: larger 56px knobs
│   ├── SoundEditor.swift             # Update: centered layout, larger labels
│   ├── MixerPanel.swift              # Update: larger text and sliders
│   └── BassPitchEditor.swift         # Create: vertical slider pitch editor
├── ContentView.swift                  # Rewrite: full-height grid, sheet overlay
└── GroovyBoxApp.swift                 # No changes
```

---

## Task 1: Update Theme

**Files:**
- Modify: `Sources/GroovyBox/Theme/GroovyTheme.swift`

- [ ] **Step 1: Update base color and add font constant**

Change `base` from `1e1e2e` to `11111b` (darkest Catppuccin). Add a monospace font helper. The old `base` color becomes useful as the pad inactive color, so keep it as `surface0` (already exists as `313244` -- we'll use `1e1e2e` for pad backgrounds).

```swift
// In GroovyTheme, change:
static let base = Color(hex: "11111b")

// Add new color for inactive pad background (the old base):
static let padInactive = Color(hex: "1e1e2e")
static let padBeat = Color(hex: "181825")

// Add font helper:
static let monoFont = Font.system(.body, design: .monospaced)
static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .monospaced)
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete, no errors.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Theme/GroovyTheme.swift
git commit -m "style: update theme with darker base and mono font helpers"
```

---

## Task 2: Redesign TransportBar

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`

- [ ] **Step 1: Rewrite TransportBar with hardware aesthetic**

Replace the entire body of `TransportBar.swift`:

```swift
import SwiftUI

struct TransportBar: View {
    @Bindable var pattern: Pattern
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    let onRandomize: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text("GROOVY.SWIFT")
                .font(GroovyTheme.mono(20, weight: .heavy))
                .foregroundStyle(GroovyTheme.accent)
                .tracking(3)

            Spacer()

            // Groove selector
            HStack(spacing: 8) {
                Text("GRV")
                    .font(GroovyTheme.mono(14))
                    .foregroundStyle(GroovyTheme.overlay1)
                Picker("", selection: $pattern.groove) {
                    ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) {
                        Text($0).font(GroovyTheme.mono(16, weight: .semibold))
                    }
                }
                .frame(width: 140)
                .onChange(of: pattern.groove) { _, newValue in
                    pattern.setGroove(newValue)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(GroovyTheme.mantle)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            // BPM display
            HStack(spacing: 8) {
                Text("\(Int(pattern.bpm))")
                    .font(GroovyTheme.mono(36, weight: .light))
                    .foregroundStyle(GroovyTheme.hihat)
                Text("BPM")
                    .font(GroovyTheme.mono(12))
                    .foregroundStyle(GroovyTheme.overlay1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(GroovyTheme.mantle)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            // Play button
            Button(action: onPlayToggle) {
                Circle()
                    .fill(isPlaying ? GroovyTheme.destructive : GroovyTheme.bass)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(GroovyTheme.base)
                    }
            }
            .buttonStyle(.plain)

            // Rand button
            Button(action: onRandomize) {
                Text("RAND")
                    .font(GroovyTheme.mono(14, weight: .semibold))
                    .foregroundStyle(GroovyTheme.overlay1)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(GroovyTheme.surface1, lineWidth: 1.5)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/TransportBar.swift
git commit -m "style: redesign TransportBar with hardware aesthetic"
```

---

## Task 3: Redesign TrackRow and StepCell

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`

- [ ] **Step 1: Rewrite TrackRow with larger pads and flex height**

Replace entire file:

```swift
import SwiftUI

struct TrackRow: View {
    let track: String
    @Bindable var pattern: Pattern
    let isSelected: Bool
    let currentStep: Int
    let onSelect: () -> Void

    private var trackColor: Color { GroovyTheme.trackColor(track) }
    private var label: String { Const.trackLabels[track] ?? track.uppercased() }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                Text(label)
                    .font(GroovyTheme.mono(14, weight: .bold))
                    .foregroundStyle(isSelected ? GroovyTheme.base : trackColor)
                    .frame(width: 68, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(isSelected ? trackColor : Color.clear)
                    )
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                ForEach(0..<Const.steps, id: \.self) { step in
                    StepCell(
                        isActive: pattern.steps[track]?[step] ?? false,
                        velocity: pattern.velocities[track]?[step] ?? 0.8,
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor
                    ) {
                        pattern.toggleStep(track: track, step: step)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }
}

struct StepCell: View {
    let isActive: Bool
    let velocity: Double
    let isCurrent: Bool
    let isBeat: Bool
    let color: Color
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isCurrent ? GroovyTheme.text.opacity(0.5) : Color.clear,
                            lineWidth: 2.5
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var fillColor: Color {
        if isActive {
            return color.opacity(0.4 + velocity * 0.6)
        }
        return isBeat ? GroovyTheme.padBeat : GroovyTheme.padInactive
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/TrackRow.swift
git commit -m "style: redesign TrackRow with larger pads and flex height"
```

---

## Task 4: Redesign SequencerGrid

**Files:**
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift`

- [ ] **Step 1: Rewrite SequencerGrid to fill available space**

Replace entire file. Key change: track rows use `flex:1` equivalent (no fixed height) so they expand to fill the parent.

```swift
import SwiftUI

struct SequencerGrid: View {
    @Bindable var pattern: Pattern
    let selectedTrack: String
    let currentStep: Int
    let onSelectTrack: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Beat markers
            HStack(spacing: 4) {
                Color.clear.frame(width: 76)
                ForEach(0..<Const.steps, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == currentStep
                              ? GroovyTheme.accent
                              : (step % 4 == 0 ? GroovyTheme.surface0 : GroovyTheme.padInactive))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)

            // Track rows fill remaining space equally
            ForEach(Const.tracks, id: \.self) { track in
                TrackRow(
                    track: track,
                    pattern: pattern,
                    isSelected: track == selectedTrack,
                    currentStep: currentStep,
                    onSelect: { onSelectTrack(track) }
                )
                .padding(.vertical, 2)
            }
        }
        .padding(.vertical, 4)
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/SequencerGrid.swift
git commit -m "style: redesign SequencerGrid with full-height flex layout"
```

---

## Task 5: Update KnobView

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift`

- [ ] **Step 1: Increase knob size and label font**

Replace entire file:

```swift
import SwiftUI

struct KnobView: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                // Track arc
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(GroovyTheme.surface0, lineWidth: 3)
                    .rotationEffect(.degrees(90))

                // Value arc
                Circle()
                    .trim(from: 0.15, to: 0.15 + normalizedValue * 0.7)
                    .stroke(color, lineWidth: 3)
                    .rotationEffect(.degrees(90))

                // 3D gradient fill
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [GroovyTheme.surface0, GroovyTheme.padInactive],
                            center: .init(x: 0.35, y: 0.35),
                            startRadius: 0,
                            endRadius: 28
                        )
                    )
                    .padding(6)
            }
            .frame(width: 56, height: 56)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let delta = -drag.translation.height / 150
                        let span = range.upperBound - range.lowerBound
                        value = min(range.upperBound,
                                    max(range.lowerBound,
                                        value + delta * span))
                    }
            )
            .onTapGesture(count: 2) {
                value = (range.lowerBound + range.upperBound) / 2
            }

            Text(label)
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
                .lineLimit(1)
        }
    }

    private var normalizedValue: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return (value - range.lowerBound) / span
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/KnobView.swift
git commit -m "style: larger knobs with 3D gradient and readable labels"
```

---

## Task 6: Update SoundEditor and MixerPanel

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`
- Modify: `Sources/GroovyBox/Views/MixerPanel.swift`

- [ ] **Step 1: Update SoundEditor with centered layout**

Replace entire file:

```swift
import SwiftUI

struct SoundEditor: View {
    @Bindable var pattern: Pattern
    let track: String

    private var trackColor: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let params = pattern.params[track] {
                HStack(spacing: 24) {
                    ForEach(Array(params.keys.sorted()), id: \.self) { key in
                        KnobView(
                            label: key.replacingOccurrences(of: "_", with: " ").uppercased(),
                            value: Binding(
                                get: { pattern.params[track]?[key] ?? 0 },
                                set: { pattern.params[track]?[key] = $0 }
                            ),
                            range: 0...1,
                            color: trackColor
                        )
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            } else {
                Text("Tap RAND to generate sounds")
                    .font(GroovyTheme.mono(14))
                    .foregroundStyle(GroovyTheme.overlay1)
                    .frame(maxWidth: .infinity)
                    .padding()
            }
        }
    }
}
```

- [ ] **Step 2: Update MixerPanel with larger text**

Replace entire file:

```swift
import SwiftUI

struct MixerPanel: View {
    @Bindable var pattern: Pattern

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Const.tracks, id: \.self) { track in
                HStack(spacing: 12) {
                    Text(Const.trackLabels[track] ?? track)
                        .font(GroovyTheme.mono(14, weight: .bold))
                        .foregroundStyle(GroovyTheme.trackColor(track))
                        .frame(width: 60, alignment: .leading)

                    Slider(
                        value: Binding(
                            get: { pattern.gains[track] ?? 1.0 },
                            set: { pattern.gains[track] = $0 }
                        ),
                        in: 0...1.5
                    )
                    .tint(GroovyTheme.trackColor(track))

                    Text(String(format: "%.1f", pattern.gains[track] ?? 1.0))
                        .font(GroovyTheme.mono(13))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .frame(width: 36)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}
```

- [ ] **Step 3: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift Sources/GroovyBox/Views/MixerPanel.swift
git commit -m "style: update SoundEditor and MixerPanel with larger text"
```

---

## Task 7: Create BassPitchEditor

**Files:**
- Create: `Sources/GroovyBox/Views/BassPitchEditor.swift`

- [ ] **Step 1: Create the vertical slider pitch editor**

```swift
import SwiftUI

struct BassPitchEditor: View {
    @Bindable var pattern: Pattern
    @State private var selectedOctave = 2

    private let noteNames = ["C", "D", "E", "F", "G", "A", "B"]

    var body: some View {
        VStack(spacing: 12) {
            // Header with octave selector
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(GroovyTheme.bass)
                        .frame(width: 8, height: 8)
                    Text("BASS PITCH")
                        .font(GroovyTheme.mono(16, weight: .bold))
                        .foregroundStyle(GroovyTheme.bass)
                }

                Spacer()

                Text("RANGE")
                    .font(GroovyTheme.mono(13))
                    .foregroundStyle(GroovyTheme.subtext0)

                HStack(spacing: 4) {
                    ForEach(1...3, id: \.self) { octave in
                        Button {
                            selectedOctave = octave
                        } label: {
                            Text("C\(octave)-B\(octave)")
                                .font(GroovyTheme.mono(14, weight: octave == selectedOctave ? .bold : .semibold))
                                .foregroundStyle(octave == selectedOctave ? GroovyTheme.base : GroovyTheme.subtext0)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(octave == selectedOctave ? GroovyTheme.bass : GroovyTheme.padInactive)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    fillAllWithLastNote()
                } label: {
                    Text("FILL ALL")
                        .font(GroovyTheme.mono(14, weight: .semibold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(GroovyTheme.surface1, lineWidth: 1.5)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)

            // Vertical sliders
            HStack(spacing: 0) {
                // Y-axis note labels
                VStack(spacing: 0) {
                    ForEach(noteNames.reversed(), id: \.self) { note in
                        Text(note)
                            .font(GroovyTheme.mono(13, weight: .semibold))
                            .foregroundStyle(GroovyTheme.subtext0)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: 36)

                // 16 slider columns
                HStack(spacing: 4) {
                    ForEach(0..<Const.steps, id: \.self) { step in
                        let isActive = pattern.steps["bass"]?[step] ?? false
                        PitchSlider(
                            noteName: pattern.bassNotes[step],
                            isActive: isActive,
                            octave: selectedOctave,
                            noteNames: noteNames,
                            onNoteChanged: { newNote in
                                pattern.bassNotes[step] = newNote
                            }
                        )
                    }
                }
                .padding(.trailing, 24)
            }
        }
        .padding(.vertical, 16)
    }

    private func fillAllWithLastNote() {
        // Find the first active bass step's note and copy to all active steps
        guard let firstActive = (0..<Const.steps).first(where: {
            pattern.steps["bass"]?[$0] ?? false
        }) else { return }
        let note = pattern.bassNotes[firstActive]
        for i in 0..<Const.steps {
            if pattern.steps["bass"]?[i] ?? false {
                pattern.bassNotes[i] = note
            }
        }
    }
}

struct PitchSlider: View {
    let noteName: String
    let isActive: Bool
    let octave: Int
    let noteNames: [String]
    let onNoteChanged: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            let totalHeight = geo.size.height
            let noteCount = noteNames.count
            let slotHeight = totalHeight / CGFloat(noteCount)
            let noteIndex = noteIndexFromName(noteName)
            let thumbY = totalHeight - (CGFloat(noteIndex) + 0.5) * slotHeight

            ZStack {
                // Track background
                RoundedRectangle(cornerRadius: 10)
                    .fill(GroovyTheme.padInactive)
                    .opacity(isActive ? 1.0 : 0.3)

                if isActive {
                    // Thumb
                    RoundedRectangle(cornerRadius: 8)
                        .fill(GroovyTheme.bass)
                        .frame(height: 32)
                        .padding(.horizontal, 4)
                        .position(x: geo.size.width / 2, y: thumbY)
                        .overlay(
                            Text(noteName)
                                .font(GroovyTheme.mono(15, weight: .heavy))
                                .foregroundStyle(GroovyTheme.base)
                                .position(x: geo.size.width / 2, y: thumbY)
                        )
                }
            }
            .gesture(
                isActive ?
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let y = drag.location.y
                        let index = Int((totalHeight - y) / slotHeight)
                        let clamped = max(0, min(noteCount - 1, index))
                        let newNote = "\(noteNames[clamped])\(octave)"
                        onNoteChanged(newNote)
                    }
                : nil
            )
        }
    }

    private func noteIndexFromName(_ name: String) -> Int {
        let letter = String(name.prefix(1))
        return noteNames.firstIndex(of: letter) ?? 0
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/BassPitchEditor.swift
git commit -m "feat: add BassPitchEditor with vertical sliders"
```

---

## Task 8: Rewrite EditorPanel as Slide-Up Sheet

**Files:**
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`

- [ ] **Step 1: Rewrite EditorPanel with slide-up behavior**

Replace entire file. The panel now includes a drag handle, track selector pills, tab pills, and variable-height content.

```swift
import SwiftUI

enum EditorTab: String, CaseIterable {
    case sound = "SOUND"
    case mix = "MIX"
    case reverb = "REV"
    case delay = "DLY"

    var color: Color {
        switch self {
        case .sound: return GroovyTheme.accent
        case .mix: return GroovyTheme.hihat
        case .reverb: return GroovyTheme.clap
        case .delay: return GroovyTheme.kick
        }
    }
}

struct EditorPanel: View {
    @Bindable var pattern: Pattern
    @Binding var selectedTrack: String
    @State private var activeTab: EditorTab = .sound
    @State private var showPitch = false

    private var availableTabs: [EditorTab] {
        EditorTab.allCases
    }

    var body: some View {
        VStack(spacing: 0) {
            // Drag handle
            RoundedRectangle(cornerRadius: 2)
                .fill(GroovyTheme.surface1)
                .frame(width: 40, height: 4)
                .padding(.top, 10)
                .padding(.bottom, 10)

            // Track selector + tab selector
            HStack(spacing: 0) {
                // Track pills
                HStack(spacing: 6) {
                    ForEach(Const.tracks, id: \.self) { track in
                        let label = shortLabel(track)
                        let color = GroovyTheme.trackColor(track)
                        let isActive = track == selectedTrack

                        Button {
                            selectedTrack = track
                            // Reset pitch tab when switching away from bass
                            if track != "bass" { showPitch = false }
                        } label: {
                            Text(label)
                                .font(GroovyTheme.mono(13, weight: .bold))
                                .foregroundStyle(isActive ? GroovyTheme.base : color)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(isActive ? color : GroovyTheme.padInactive)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                // Tab pills
                HStack(spacing: 4) {
                    // Pitch tab only for bass
                    if selectedTrack == "bass" {
                        Button {
                            showPitch.toggle()
                        } label: {
                            Text("PITCH")
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(showPitch ? GroovyTheme.base : GroovyTheme.surface1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(showPitch ? GroovyTheme.bass : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(availableTabs, id: \.self) { tab in
                        Button {
                            activeTab = tab
                            showPitch = false
                        } label: {
                            Text(tab.rawValue)
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(
                                    activeTab == tab && !showPitch
                                    ? GroovyTheme.base
                                    : GroovyTheme.surface1
                                )
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(activeTab == tab && !showPitch
                                              ? GroovyTheme.trackColor(selectedTrack)
                                              : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            // Tab content
            if showPitch && selectedTrack == "bass" {
                BassPitchEditor(pattern: pattern)
                    .frame(height: 300)
            } else {
                switch activeTab {
                case .sound:
                    SoundEditor(pattern: pattern, track: selectedTrack)
                case .mix:
                    MixerPanel(pattern: pattern)
                case .reverb, .delay:
                    Text("\(activeTab.rawValue) -- coming soon")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                }
            }
        }
        .background(GroovyTheme.mantle)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func shortLabel(_ track: String) -> String {
        switch track {
        case "kick": return "KICK"
        case "snare": return "SNR"
        case "hihat": return "HH"
        case "openhat": return "OPN"
        case "clap": return "CLP"
        case "bass": return "BAS"
        default: return track.uppercased()
        }
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "feat: rewrite EditorPanel as slide-up sheet with track pills"
```

---

## Task 9: Rewrite ContentView with Sheet Overlay

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Rewrite ContentView**

The editor panel now overlays the grid from the bottom using a sheet. The grid fills all remaining space. Track label taps open the panel.

```swift
import SwiftUI

struct ContentView: View {
    @State private var engine = AudioEngine()
    @State private var selectedTrack = "kick"
    @State private var showEditor = false

    var body: some View {
        ZStack(alignment: .bottom) {
            // Full-screen background
            GroovyTheme.base.ignoresSafeArea()

            if engine.isReady {
                VStack(spacing: 0) {
                    TransportBar(
                        pattern: engine.pattern,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() },
                        onRandomize: { engine.randomize() }
                    )

                    SequencerGrid(
                        pattern: engine.pattern,
                        selectedTrack: selectedTrack,
                        currentStep: engine.currentStep,
                        onSelectTrack: { track in
                            selectedTrack = track
                            showEditor = true
                        }
                    )
                }

                // Slide-up editor panel
                if showEditor {
                    VStack(spacing: 0) {
                        // Tap-to-dismiss area
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { showEditor = false }

                        EditorPanel(
                            pattern: engine.pattern,
                            selectedTrack: $selectedTrack
                        )
                        .transition(.move(edge: .bottom))
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Initializing Python bridge...")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showEditor)
        .onAppear {
            engine.initBridge()
            engine.randomize()
        }
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Run the app and verify visually**

Run: `swift run`
Expected:
- Dark background (#11111b)
- Transport bar with monospace "GROOVY.SWIFT" title, large BPM, round play button
- Full-height sequencer grid with large rounded pads
- Tapping a track label opens the editor panel from the bottom
- Tapping outside the panel closes it
- Track pills and tab pills in the editor panel work

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/ContentView.swift
git commit -m "feat: full-height grid with slide-up editor overlay"
```

---

## Task 10: Run Tests and Final Polish

**Files:**
- Modify: various as needed

- [ ] **Step 1: Run the full test suite**

Run: `swift test`
Expected: All tests pass. The tests don't depend on UI layout so they should be unaffected.

- [ ] **Step 2: Visual verification checklist**

Run `swift run` and verify:
1. App background is darkest Catppuccin (#11111b)
2. Transport bar: monospace font, large BPM number, round play button
3. Grid pads are large, rounded (8px radius), fill vertical space
4. Track labels are 14px readable monospace text
5. Tapping track label opens editor panel from bottom
6. Editor panel has drag handle, track pills, tab pills
7. SOUND tab shows 56px knobs with gradient fill
8. MIX tab shows sliders with 14px track labels
9. When bass is selected, PITCH tab appears
10. PITCH tab shows vertical sliders with large green thumbs showing note names
11. Tapping outside editor panel closes it

- [ ] **Step 3: Commit any polish fixes**

```bash
git add -A
git commit -m "polish: UI redesign complete with hardware aesthetic"
```

- [ ] **Step 4: Push**

```bash
git push origin feature/swiftui-migration
```
