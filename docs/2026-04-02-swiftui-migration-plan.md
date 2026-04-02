# SwiftUI Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a native SwiftUI macOS app that bridges to the existing Python audio engine via PythonKit, with layout designed for future iPad support.

**Architecture:** Swift `@Observable` Pattern model drives SwiftUI views. `AudioBridge` serializes Pattern to Python dict, calls `render_pattern()` via PythonKit, feeds audio to `AVAudioEngine` for gapless playback. Views are built incrementally — playable app first, then sound shaping, then polish.

**Tech Stack:** Swift 6, SwiftUI, macOS 14+, PythonKit (SPM), AVAudioEngine

**Spec:** `docs/2026-04-02-swiftui-migration-design.md`

**Branch:** `feature/swiftui-migration`

---

## File Structure

```
GroovyBox/
├── GroovyBox.xcodeproj
├── GroovyBox/
│   ├── GroovyBoxApp.swift              # @main entry point
│   ├── ContentView.swift               # App shell, adaptive layout
│   │
│   ├── Models/
│   │   ├── Pattern.swift               # @Observable pattern data model
│   │   ├── AudioBridge.swift           # PythonKit bridge to sequencer
│   │   ├── AudioPlayer.swift           # AVAudioEngine gapless playback
│   │   └── Constants.swift             # TRACKS, STEPS, note names
│   │
│   ├── Views/
│   │   ├── TransportBar.swift          # Play/stop, BPM, groove, randomize
│   │   ├── SequencerGrid.swift         # 6-track step grid container
│   │   ├── TrackRow.swift              # Single track: 16 step cells
│   │   ├── EditorPanel.swift           # Tab bar + editor content
│   │   ├── KnobView.swift             # Rotary knob control
│   │   ├── SoundEditor.swift           # Synth parameter knobs per track
│   │   ├── PianoGrid.swift             # Bass note keyboard
│   │   ├── MixerPanel.swift            # Track levels + mute
│   │   ├── FXPanel.swift               # Reverb/delay parameter knobs
│   │   └── ExportMenu.swift            # WAV/MIDI export
│   │
│   ├── Theme/
│   │   └── GroovyTheme.swift           # Catppuccin Mocha colors, fonts
│   │
│   └── Resources/
│       └── python/                     # Bundled Python modules
│           ├── sequencer.py
│           ├── synths.py
│           ├── fx.py
│           └── audio_engine.py
│
└── GroovyBoxTests/
    ├── PatternTests.swift
    └── AudioBridgeTests.swift
```

---

## Task 1: Xcode Project Setup

**Files:**
- Create: `GroovyBox/` Xcode project
- Create: `GroovyBox/GroovyBoxApp.swift`
- Create: `GroovyBox/ContentView.swift`
- Create: `GroovyBox/Theme/GroovyTheme.swift`

- [ ] **Step 1: Create Xcode project**

Create a new SwiftUI App project at `/Users/grandcru/git/groovy-box/GroovyBox/`:
- Product name: GroovyBox
- Organization identifier: com.tonefreak
- Interface: SwiftUI
- Language: Swift
- Deployment target: macOS 14.0

Use `swift package init` or create the project structure manually with the required files.

- [ ] **Step 2: Add PythonKit SPM dependency**

Add to `Package.swift` or Xcode project:
```
https://github.com/pvieito/PythonKit.git
```
Branch: `master`

- [ ] **Step 3: Create GroovyTheme.swift**

```swift
import SwiftUI

enum GroovyTheme {
    // Catppuccin Mocha base colors
    static let base = Color(hex: "1e1e2e")
    static let mantle = Color(hex: "181825")
    static let crust = Color(hex: "11111b")
    static let surface0 = Color(hex: "313244")
    static let surface1 = Color(hex: "45475a")
    static let surface2 = Color(hex: "585b70")
    static let overlay0 = Color(hex: "6c7086")
    static let overlay1 = Color(hex: "7f849c")
    static let text = Color(hex: "cdd6f4")
    static let subtext0 = Color(hex: "a6adc8")
    static let subtext1 = Color(hex: "bac2de")

    // Track colors (Catppuccin Mocha accents)
    static let kick = Color(hex: "fab387")     // Peach
    static let snare = Color(hex: "f9e2af")    // Yellow
    static let hihat = Color(hex: "89dceb")    // Sky
    static let openhat = Color(hex: "74c7ec")  // Sapphire
    static let clap = Color(hex: "cba6f7")     // Mauve
    static let bass = Color(hex: "a6e3a1")     // Green

    // UI accents
    static let accent = Color(hex: "fab387")   // Peach (primary)
    static let destructive = Color(hex: "f38ba8") // Red

    // Functional colors
    static let activeStep = Color(hex: "fab387")
    static let inactiveStep = Color(hex: "313244")
    static let playingStep = Color(hex: "a6e3a1")

    static func trackColor(_ track: String) -> Color {
        switch track {
        case "kick": return kick
        case "snare": return snare
        case "hihat": return hihat
        case "openhat": return openhat
        case "clap": return clap
        case "bass": return bass
        default: return text
        }
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
```

- [ ] **Step 4: Create placeholder GroovyBoxApp.swift and ContentView.swift**

```swift
// GroovyBoxApp.swift
import SwiftUI

@main
struct GroovyBoxApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1080, minHeight: 760)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1300, height: 880)
    }
}
```

```swift
// ContentView.swift
import SwiftUI

struct ContentView: View {
    var body: some View {
        ZStack {
            GroovyTheme.base.ignoresSafeArea()
            Text("GROOVY BOX")
                .font(.largeTitle.bold())
                .foregroundStyle(GroovyTheme.accent)
        }
    }
}
```

- [ ] **Step 5: Build and verify app launches**

Run: `xcodebuild -scheme GroovyBox -destination 'platform=macOS' build`
Or open in Xcode and press Cmd+R.
Expected: Window appears with "GROOVY BOX" text on dark background.

- [ ] **Step 6: Commit**

```bash
git add GroovyBox/
git commit -m "feat: scaffold Xcode project with Catppuccin theme"
```

---

## Task 2: Constants and Pattern Model

**Files:**
- Create: `GroovyBox/Models/Constants.swift`
- Create: `GroovyBox/Models/Pattern.swift`
- Create: `GroovyBoxTests/PatternTests.swift`

- [ ] **Step 1: Create Constants.swift**

```swift
import Foundation

enum Const {
    static let tracks = ["kick", "snare", "hihat", "openhat", "clap", "bass"]
    static let steps = 16
    static let sampleRate = 44100

    static let trackLabels: [String: String] = [
        "kick": "KICK", "snare": "SNARE", "hihat": "HIHAT",
        "openhat": "OPEN", "clap": "CLAP", "bass": "BASS"
    ]

    static let grooveStyles: [String: [Double]] = [
        "Straight": Array(repeating: 0.0, count: 16),
        "Swing 55%": Array(repeating: [0.0, 0.05, 0.0, 0.05], count: 4).flatMap { $0 },
        "Swing 65%": Array(repeating: [0.0, 0.12, 0.0, 0.12], count: 4).flatMap { $0 },
        "Shuffle": Array(repeating: [0.0, 0.16, 0.0, 0.16], count: 4).flatMap { $0 },
    ]

    static let bassNotes: [String: Double] = [
        "C1": 32.70, "D1": 36.71, "E1": 41.20, "F1": 43.65,
        "G1": 49.00, "A1": 55.00, "B1": 61.74,
        "C2": 65.41, "D2": 73.42, "E2": 82.41, "F2": 87.31,
        "G2": 98.00, "A2": 110.0, "B2": 123.47,
        "C3": 130.81, "D3": 146.83, "E3": 164.81, "F3": 174.61,
        "G3": 196.00, "A3": 220.0, "B3": 246.94,
    ]

    static let bassNoteNames: [String] = [
        "C1", "D1", "E1", "F1", "G1", "A1", "B1",
        "C2", "D2", "E2", "F2", "G2", "A2", "B2",
        "C3", "D3", "E3", "F3", "G3", "A3", "B3",
    ]
}
```

- [ ] **Step 2: Create Pattern.swift**

```swift
import Foundation

@Observable
final class Pattern {
    var steps: [String: [Bool]]
    var velocities: [String: [Double]]
    var bassNotes: [String]
    var params: [String: [String: Double]]
    var reverb: [String: Double]
    var delay: [String: Double]
    var gains: [String: Double]
    var revSteps: [String: [Double]]
    var dlySteps: [String: [Double]]
    var grooveOffsets: [Double]
    var bpm: Double
    var groove: String

    init() {
        let n = Const.steps
        steps = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Bool](repeating: false, count: n)) })
        velocities = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Double](repeating: 1.0, count: n)) })
        bassNotes = [String](repeating: "C2", count: n)
        params = [:]  // populated from Python defaults via AudioBridge
        reverb = [:]
        delay = [:]
        gains = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, 1.0) })
        revSteps = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Double](repeating: 0.12, count: n)) })
        dlySteps = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Double](repeating: 0.0, count: n)) })
        grooveOffsets = Const.grooveStyles["Swing 65%"] ?? Array(repeating: 0.0, count: n)
        bpm = 120.0
        groove = "Swing 65%"
    }

    func toggleStep(track: String, step: Int) {
        steps[track]?[step].toggle()
    }

    func setGroove(_ name: String) {
        groove = name
        grooveOffsets = Const.grooveStyles[name] ?? Array(repeating: 0.0, count: Const.steps)
    }
}
```

- [ ] **Step 3: Write PatternTests.swift**

```swift
import Testing
@testable import GroovyBox

@Test func patternInitialization() {
    let pattern = Pattern()
    #expect(pattern.steps.count == 6)
    #expect(pattern.steps["kick"]?.count == 16)
    #expect(pattern.steps["kick"]?.allSatisfy { !$0 } == true)
    #expect(pattern.bpm == 120.0)
    #expect(pattern.groove == "Swing 65%")
}

@Test func toggleStep() {
    let pattern = Pattern()
    pattern.toggleStep(track: "kick", step: 0)
    #expect(pattern.steps["kick"]?[0] == true)
    pattern.toggleStep(track: "kick", step: 0)
    #expect(pattern.steps["kick"]?[0] == false)
}

@Test func setGroove() {
    let pattern = Pattern()
    pattern.setGroove("Straight")
    #expect(pattern.groove == "Straight")
    #expect(pattern.grooveOffsets.allSatisfy { $0 == 0.0 })
}
```

- [ ] **Step 4: Build and run tests**

Run: `xcodebuild test -scheme GroovyBox -destination 'platform=macOS'`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add GroovyBox/
git commit -m "feat: add Pattern model and Constants with tests"
```

---

## Task 3: PythonKit AudioBridge

**Files:**
- Create: `GroovyBox/Models/AudioBridge.swift`
- Copy: Python modules to `GroovyBox/Resources/python/`

- [ ] **Step 1: Copy Python modules to Resources**

```bash
mkdir -p GroovyBox/GroovyBox/Resources/python
cp sequencer.py synths.py fx.py audio_engine.py GroovyBox/GroovyBox/Resources/python/
```

Also copy the `gui/save_menu.py` for export functions (only the MIDI helpers, no tkinter).

- [ ] **Step 2: Create AudioBridge.swift**

```swift
import Foundation
import PythonKit

@Observable
final class AudioBridge {
    private let sequencer: PythonObject
    private let np: PythonObject
    private var pythonReady = false

    init() {
        // Set up Python path to include bundled modules
        let sys = Python.import("sys")
        if let resourcePath = Bundle.main.resourcePath {
            let pythonPath = "\(resourcePath)/python"
            sys.path.insert(0, PythonObject(pythonPath))
        }
        // Also add the project root for development
        let projectRoot = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .path
        sys.path.insert(0, PythonObject(projectRoot))

        sequencer = Python.import("sequencer")
        np = Python.import("numpy")
        pythonReady = true
    }

    /// Render a pattern to a stereo Float array.
    /// Returns interleaved [L, R, L, R, ...] samples.
    func renderPattern(_ pattern: Pattern) -> [Float]? {
        guard pythonReady else { return nil }

        // Build Python Pattern object
        let pyPattern = sequencer.Pattern()

        // Set steps
        for track in Const.tracks {
            guard let steps = pattern.steps[track] else { continue }
            for (i, active) in steps.enumerated() {
                pyPattern.steps[PythonObject(track)][PythonObject(i)] = PythonObject(active)
            }
        }

        // Set velocities
        for track in Const.tracks {
            guard let vels = pattern.velocities[track] else { continue }
            for (i, vel) in vels.enumerated() {
                pyPattern.velocities[PythonObject(track)][PythonObject(i)] = PythonObject(vel)
            }
        }

        // Set bass notes
        for (i, note) in pattern.bassNotes.enumerated() {
            pyPattern.bass_notes[PythonObject(i)] = PythonObject(note)
        }

        // Set gains
        var trackGains = PythonObject([:] as [String: Double])
        for track in Const.tracks {
            trackGains[PythonObject(track)] = PythonObject(pattern.gains[track] ?? 1.0)
        }

        // Render
        let result = sequencer.render_pattern(
            pyPattern,
            bpm: PythonObject(pattern.bpm),
            track_gains: trackGains
        )

        // Convert numpy array to Swift [Float]
        // result shape is (N, 2) — stereo interleaved
        let flat = result.flatten()
        let count = Int(flat.shape[0])!
        var buffer = [Float](repeating: 0, count: count)
        for i in 0..<count {
            buffer[i] = Float(flat[PythonObject(i)])!
        }
        return buffer
    }

    /// Call Python pattern.randomize()
    func randomize(_ pattern: Pattern) {
        guard pythonReady else { return }
        let pyPattern = sequencer.Pattern()
        pyPattern.randomize(
            style: PythonObject("random"),
            groove: PythonObject(pattern.groove)
        )

        // Copy back to Swift pattern
        for track in Const.tracks {
            for i in 0..<Const.steps {
                pattern.steps[track]?[i] = Bool(pyPattern.steps[PythonObject(track)][PythonObject(i)])!
                pattern.velocities[track]?[i] = Double(pyPattern.velocities[PythonObject(track)][PythonObject(i)])!
            }
        }
        for i in 0..<Const.steps {
            pattern.bassNotes[i] = String(pyPattern.bass_notes[PythonObject(i)])!
        }
        // Copy synth params
        let paramDict = pyPattern.params
        for track in Const.tracks {
            let trackParams = paramDict[PythonObject(track)]
            var swiftParams: [String: Double] = [:]
            for key in trackParams.keys() {
                let k = String(key)!
                swiftParams[k] = Double(trackParams[key])!
            }
            pattern.params[track] = swiftParams
        }
    }

    /// Get the number of samples in one bar
    func barSamples(bpm: Double) -> Int {
        return Int(sequencer.bar_samples(bpm: PythonObject(bpm)))!
    }
}
```

- [ ] **Step 3: Verify PythonKit can import sequencer**

Add a temporary test or debug print in ContentView to confirm PythonKit loads:

```swift
// In ContentView.swift, temporarily:
let bridge = AudioBridge()
// If no crash, Python loaded successfully
```

Build and run. Expected: no crash, app launches.

- [ ] **Step 4: Commit**

```bash
git add GroovyBox/
git commit -m "feat: add AudioBridge with PythonKit integration"
```

---

## Task 4: AVAudioEngine Playback

**Files:**
- Create: `GroovyBox/Models/AudioPlayer.swift`

- [ ] **Step 1: Create AudioPlayer.swift**

```swift
import AVFoundation
import Foundation

final class AudioPlayer {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var isPlaying = false
    private let lock = NSLock()

    init() {
        format = AVAudioFormat(
            standardFormatWithSampleRate: Double(Const.sampleRate),
            channels: 2
        )!
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: format)
    }

    func start() throws {
        try engine.start()
        playerNode.play()
        isPlaying = true
    }

    func stop() {
        playerNode.stop()
        engine.stop()
        isPlaying = false
    }

    /// Schedule a bar of audio for gapless playback.
    /// `samples` is interleaved stereo [L, R, L, R, ...].
    func pushBar(_ samples: [Float]) {
        let frameCount = samples.count / 2
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(frameCount)
        ) else { return }

        buffer.frameLength = AVAudioFrameCount(frameCount)
        let left = buffer.floatChannelData![0]
        let right = buffer.floatChannelData![1]

        for i in 0..<frameCount {
            left[i] = samples[i * 2]
            right[i] = samples[i * 2 + 1]
        }

        playerNode.scheduleBuffer(buffer, completionHandler: nil)
    }
}
```

- [ ] **Step 2: Wire up ContentView to play a hardcoded pattern**

Update ContentView to create a Pattern, randomize it via AudioBridge, render, and play:

```swift
struct ContentView: View {
    @State private var pattern = Pattern()
    @State private var bridge = AudioBridge()
    @State private var player = AudioPlayer()
    @State private var isPlaying = false

    var body: some View {
        ZStack {
            GroovyTheme.base.ignoresSafeArea()
            VStack(spacing: 20) {
                Text("GROOVY BOX")
                    .font(.largeTitle.bold())
                    .foregroundStyle(GroovyTheme.accent)

                Button(isPlaying ? "STOP" : "PLAY") {
                    togglePlay()
                }
                .buttonStyle(.borderedProminent)
                .tint(isPlaying ? GroovyTheme.destructive : GroovyTheme.bass)
            }
        }
        .onAppear {
            bridge.randomize(pattern)
        }
    }

    private func togglePlay() {
        if isPlaying {
            player.stop()
            isPlaying = false
        } else {
            isPlaying = true
            Task.detached {
                try player.start()
                while isPlaying {
                    if let samples = bridge.renderPattern(pattern) {
                        player.pushBar(samples)
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
    }
}
```

- [ ] **Step 3: Build and test playback**

Run the app. Click PLAY. Expected: hear a randomized drum pattern loop. Click STOP to silence.

- [ ] **Step 4: Commit**

```bash
git add GroovyBox/
git commit -m "feat: add AVAudioEngine playback with PythonKit rendering"
```

---

## Task 5: TransportBar View

**Files:**
- Create: `GroovyBox/Views/TransportBar.swift`
- Modify: `GroovyBox/ContentView.swift`

- [ ] **Step 1: Create TransportBar.swift**

```swift
import SwiftUI

struct TransportBar: View {
    @Bindable var pattern: Pattern
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    let onRandomize: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            // App title
            Text("GROOVY BOX")
                .font(.title2.bold())
                .foregroundStyle(GroovyTheme.accent)

            Divider()
                .frame(height: 30)

            // Play/Stop
            Button(action: onPlayToggle) {
                Label(
                    isPlaying ? "STOP" : "PLAY",
                    systemImage: isPlaying ? "stop.fill" : "play.fill"
                )
                .font(.headline)
            }
            .buttonStyle(.borderedProminent)
            .tint(isPlaying ? GroovyTheme.destructive : GroovyTheme.bass)

            // Randomize
            Button(action: onRandomize) {
                Label("RAND", systemImage: "dice.fill")
                    .font(.headline)
            }
            .buttonStyle(.bordered)
            .tint(GroovyTheme.bass)

            Divider()
                .frame(height: 30)

            // BPM
            HStack(spacing: 8) {
                Text("BPM")
                    .font(.caption.bold())
                    .foregroundStyle(GroovyTheme.subtext0)
                Text("\(Int(pattern.bpm))")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(GroovyTheme.hihat)
                    .frame(width: 40)
                Slider(value: $pattern.bpm, in: 60...200, step: 1)
                    .frame(width: 120)
                    .tint(GroovyTheme.hihat)
            }

            Divider()
                .frame(height: 30)

            // Groove selector
            HStack(spacing: 8) {
                Text("GROOVE")
                    .font(.caption.bold())
                    .foregroundStyle(GroovyTheme.subtext0)
                Picker("", selection: $pattern.groove) {
                    ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) {
                        Text($0)
                    }
                }
                .frame(width: 130)
                .onChange(of: pattern.groove) { _, newValue in
                    pattern.setGroove(newValue)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(GroovyTheme.mantle)
    }
}
```

- [ ] **Step 2: Update ContentView to use TransportBar**

Replace the placeholder VStack with:
```swift
VStack(spacing: 0) {
    TransportBar(
        pattern: pattern,
        isPlaying: isPlaying,
        onPlayToggle: togglePlay,
        onRandomize: { bridge.randomize(pattern) }
    )
    Spacer()
}
```

- [ ] **Step 3: Build and verify**

Expected: Transport bar at top with play, randomize, BPM slider, groove picker. All functional.

- [ ] **Step 4: Commit**

```bash
git add GroovyBox/
git commit -m "feat: add TransportBar with BPM and groove controls"
```

---

## Task 6: SequencerGrid and TrackRow Views

**Files:**
- Create: `GroovyBox/Views/TrackRow.swift`
- Create: `GroovyBox/Views/SequencerGrid.swift`
- Modify: `GroovyBox/ContentView.swift`

- [ ] **Step 1: Create TrackRow.swift**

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
        HStack(spacing: 0) {
            // Track label button
            Button(action: onSelect) {
                Text(label)
                    .font(.caption.bold().monospaced())
                    .foregroundStyle(isSelected ? GroovyTheme.base : trackColor)
                    .frame(width: 56, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(isSelected ? trackColor : GroovyTheme.surface0)
                    )
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)

            // Step cells
            HStack(spacing: 2) {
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
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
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
            RoundedRectangle(cornerRadius: 3)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(
                            isCurrent ? GroovyTheme.text.opacity(0.6) : Color.clear,
                            lineWidth: 1.5
                        )
                )
                .frame(height: 32)
        }
        .buttonStyle(.plain)
    }

    private var fillColor: Color {
        if isActive {
            return color.opacity(0.4 + velocity * 0.6)
        }
        return isBeat ? GroovyTheme.surface1 : GroovyTheme.surface0
    }
}
```

- [ ] **Step 2: Create SequencerGrid.swift**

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
            HStack(spacing: 0) {
                Color.clear.frame(width: 72) // offset for track labels
                HStack(spacing: 2) {
                    ForEach(0..<Const.steps, id: \.self) { step in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(step == currentStep
                                  ? GroovyTheme.accent
                                  : (step % 4 == 0 ? GroovyTheme.surface2 : GroovyTheme.surface0))
                            .frame(height: 4)
                    }
                }
                .padding(.horizontal, 8)
            }
            .padding(.bottom, 4)

            // Track rows
            ForEach(Const.tracks, id: \.self) { track in
                TrackRow(
                    track: track,
                    pattern: pattern,
                    isSelected: track == selectedTrack,
                    currentStep: currentStep,
                    onSelect: { onSelectTrack(track) }
                )
            }
        }
        .padding(.vertical, 8)
        .background(GroovyTheme.mantle)
    }
}
```

- [ ] **Step 3: Update ContentView**

```swift
struct ContentView: View {
    @State private var pattern = Pattern()
    @State private var bridge = AudioBridge()
    @State private var player = AudioPlayer()
    @State private var isPlaying = false
    @State private var selectedTrack = "kick"
    @State private var currentStep = -1

    var body: some View {
        VStack(spacing: 0) {
            TransportBar(
                pattern: pattern,
                isPlaying: isPlaying,
                onPlayToggle: togglePlay,
                onRandomize: { bridge.randomize(pattern) }
            )

            SequencerGrid(
                pattern: pattern,
                selectedTrack: selectedTrack,
                currentStep: currentStep,
                onSelectTrack: { selectedTrack = $0 }
            )

            Spacer()
        }
        .background(GroovyTheme.base)
        .onAppear {
            bridge.randomize(pattern)
        }
    }

    // ... togglePlay stays the same
}
```

- [ ] **Step 4: Build and verify**

Expected: 6 track rows with colored step cells. Click to toggle steps. Track selection highlights. Beat position indicator animates during playback.

- [ ] **Step 5: Commit**

```bash
git add GroovyBox/
git commit -m "feat: add SequencerGrid and TrackRow views"
```

---

## Task 7: EditorPanel with Sound/Mixer Tabs

**Files:**
- Create: `GroovyBox/Views/EditorPanel.swift`
- Create: `GroovyBox/Views/KnobView.swift`
- Create: `GroovyBox/Views/SoundEditor.swift`
- Create: `GroovyBox/Views/MixerPanel.swift`
- Modify: `GroovyBox/ContentView.swift`

This task adds the bottom editor area with SOUND and MIXER tabs. PITCH, REVERB, and DELAY tabs are added in subsequent tasks.

- [ ] **Step 1: Create KnobView.swift**

A rotary knob SwiftUI control with drag gesture:

```swift
import SwiftUI

struct KnobView: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color

    @State private var isDragging = false

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                // Track arc
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(GroovyTheme.surface1, lineWidth: 3)
                    .rotationEffect(.degrees(90))

                // Value arc
                Circle()
                    .trim(from: 0.15, to: 0.15 + normalizedValue * 0.7)
                    .stroke(color, lineWidth: 3)
                    .rotationEffect(.degrees(90))

                // Value text
                Text(String(format: "%.2f", value))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(GroovyTheme.subtext0)
            }
            .frame(width: 44, height: 44)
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
                // Reset to midpoint
                value = (range.lowerBound + range.upperBound) / 2
            }

            Text(label)
                .font(.system(size: 8).bold())
                .foregroundStyle(GroovyTheme.subtext0)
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

- [ ] **Step 2: Create SoundEditor.swift**

Displays knobs for the selected track's synth parameters:

```swift
import SwiftUI

struct SoundEditor: View {
    @Bindable var pattern: Pattern
    let track: String

    private var trackColor: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let params = pattern.params[track] {
                LazyHStack(spacing: 12) {
                    ForEach(Array(params.keys.sorted()), id: \.self) { key in
                        KnobView(
                            label: key.replacingOccurrences(of: "_", with: " ").capitalized,
                            value: Binding(
                                get: { pattern.params[track]?[key] ?? 0 },
                                set: { pattern.params[track]?[key] = $0 }
                            ),
                            range: 0...1,  // will be refined with PARAM_RANGES from Python
                            color: trackColor
                        )
                    }
                }
                .padding()
            } else {
                Text("No parameters loaded")
                    .foregroundStyle(GroovyTheme.subtext0)
                    .padding()
            }
        }
    }
}
```

- [ ] **Step 3: Create MixerPanel.swift**

```swift
import SwiftUI

struct MixerPanel: View {
    @Bindable var pattern: Pattern

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TRACK LEVELS")
                .font(.caption.bold())
                .foregroundStyle(GroovyTheme.hihat)
                .padding(.leading, 8)

            ForEach(Const.tracks, id: \.self) { track in
                HStack(spacing: 12) {
                    Text(Const.trackLabels[track] ?? track)
                        .font(.caption.bold().monospaced())
                        .foregroundStyle(GroovyTheme.trackColor(track))
                        .frame(width: 50, alignment: .leading)

                    Slider(
                        value: Binding(
                            get: { pattern.gains[track] ?? 1.0 },
                            set: { pattern.gains[track] = $0 }
                        ),
                        in: 0...1.5
                    )
                    .tint(GroovyTheme.trackColor(track))

                    Text(String(format: "%.1f", pattern.gains[track] ?? 1.0))
                        .font(.caption.monospaced())
                        .foregroundStyle(GroovyTheme.subtext0)
                        .frame(width: 30)
                }
                .padding(.horizontal, 8)
            }
        }
        .padding()
    }
}
```

- [ ] **Step 4: Create EditorPanel.swift**

```swift
import SwiftUI

enum EditorTab: String, CaseIterable {
    case sound = "SOUND"
    case pitch = "PITCH"
    case mixer = "MIXER"
    case reverb = "REVERB"
    case delay = "DELAY"

    var color: Color {
        switch self {
        case .sound: return GroovyTheme.accent
        case .pitch: return GroovyTheme.bass
        case .mixer: return GroovyTheme.hihat
        case .reverb: return GroovyTheme.clap
        case .delay: return GroovyTheme.kick
        }
    }
}

struct EditorPanel: View {
    @Bindable var pattern: Pattern
    let selectedTrack: String
    @State private var activeTab: EditorTab = .sound

    var body: some View {
        VStack(spacing: 0) {
            // Tab bar
            HStack(spacing: 0) {
                Text("EDITOR  ·  \(Const.trackLabels[selectedTrack] ?? "")")
                    .font(.caption.bold())
                    .foregroundStyle(GroovyTheme.trackColor(selectedTrack))
                    .padding(.leading, 12)

                Spacer()

                HStack(spacing: 4) {
                    ForEach(EditorTab.allCases, id: \.self) { tab in
                        Button(tab.rawValue) {
                            activeTab = tab
                        }
                        .font(.caption2.bold())
                        .foregroundStyle(
                            activeTab == tab ? GroovyTheme.base : GroovyTheme.subtext0
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(activeTab == tab ? tab.color : Color.clear)
                        )
                        .buttonStyle(.plain)
                    }
                }
                .padding(.trailing, 8)
            }
            .padding(.vertical, 6)
            .background(GroovyTheme.surface0)

            // Tab content
            Group {
                switch activeTab {
                case .sound:
                    SoundEditor(pattern: pattern, track: selectedTrack)
                case .mixer:
                    MixerPanel(pattern: pattern)
                case .pitch, .reverb, .delay:
                    Text("\(activeTab.rawValue) — coming soon")
                        .foregroundStyle(GroovyTheme.subtext0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(GroovyTheme.mantle)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
```

- [ ] **Step 5: Update ContentView layout**

Add EditorPanel below SequencerGrid:

```swift
VStack(spacing: 0) {
    TransportBar(...)
    SequencerGrid(...)

    EditorPanel(
        pattern: pattern,
        selectedTrack: selectedTrack
    )
    .frame(minHeight: 200)
    .padding(8)
}
```

- [ ] **Step 6: Build and verify**

Expected: Tab bar below sequencer. SOUND tab shows knobs. MIXER tab shows level sliders. Tabs switch on click.

- [ ] **Step 7: Commit**

```bash
git add GroovyBox/
git commit -m "feat: add EditorPanel with Sound and Mixer tabs"
```

---

## Task 8: Polish and Verify Milestone

**Files:**
- Modify: various as needed

- [ ] **Step 1: Run full test suite**

```bash
xcodebuild test -scheme GroovyBox -destination 'platform=macOS'
```

- [ ] **Step 2: Verify end-to-end flow**

1. App launches with Catppuccin dark theme
2. Randomized pattern visible in grid
3. Click PLAY — hear audio
4. Toggle steps — hear changes on next bar
5. Adjust BPM — tempo changes
6. Change groove — swing/shuffle applied
7. Click track name — editor shows that track's params
8. SOUND tab shows knobs
9. MIXER tab shows level sliders
10. Click STOP — audio stops

- [ ] **Step 3: Commit any polish fixes**

```bash
git add -A
git commit -m "polish: milestone 1 — playable SwiftUI app with PythonKit bridge"
```

- [ ] **Step 4: Push branch**

```bash
git push -u origin feature/swiftui-migration
```

---

## Future Tasks (Subsequent Plan)

These will be covered in a follow-up plan after Milestone 1 is validated:

- **PianoGrid view** — bass note keyboard with scale fill
- **FXPanel views** — reverb and delay parameter knobs
- **ExportMenu** — WAV/MIDI export via Python
- **MatrixEditor** — F-MTX and S-MTX per-step editing
- **Step position animation** — sync currentStep to playback
- **iPad layout adaptation** — responsive layout with NavigationSplitView
