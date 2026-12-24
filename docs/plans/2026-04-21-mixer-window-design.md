# Mixer Window -- Design

> Superseded for placement by `2026-12-24-mixer-in-main-window-design.md`: the mixer is now a column on the grid rows; the standalone window is gone.

**Date:** 2026-04-21
**Status:** Proposed (v0.7 sub-project)
**Related:** `TODO.md` v0.7 "Move MIX panel to transport bar"; `docs/plans/2026-04-20-native-theme-foundation-design.md`; `docs/UI_GUIDELINES.md`

---

## Purpose

Replace the cramped MIX tab inside the editor panel with a proper DAW-style mixer: a standalone floating window invoked from the transport bar, featuring per-track vertical faders with dB meters beside each, a master strip, and a visual reference for the pan spread on multi-stem (Phase / Polyrhythm) tracks.

This is the first greenfield HIG-themed surface after the theme foundation; it doubles as a reference implementation of the v0.7 visual language.

## Brainstorming outcomes

Decisions captured during brainstorming before this spec was written:

- **Placement:** MIXER button in the transport bar opens a separate macOS window (not an inline strip, popover, sheet, or inspector).
- **Scope:** Fader + dB meter per track, plus a visual spread indicator for multi-stem tracks. Plus a master strip.
- **Master strip:** Right-edge strip with its own fader + stereo meter. Transport's master volume slider stays as a duplicate control bound to the same state.
- **Pan:** Multi-stem tracks show an interactive pan-spread indicator bound to the existing `panSpread` state. Single-stem tracks show empty space. True per-track pan for single-stem tracks is deferred to v0.8.
- **Metering:** Peak with 2 s peak-hold (configurable via Preferences); mono per-track, stereo on master; post-fader; range -60 dB to 0 dB; green below -12, yellow -12 to -3, red above -3.
- **Surface:** SwiftUI `Window` scene -- native `NSWindow`. Toggle via MIXER button, `Cmd+Shift+M`, or Window menu.
- **Theming:** Greenfield themed (no `GroovyTheme.*` references). Reference example for the new v0.7 style.

## Non-goals

This PR deliberately does not:

- Introduce true per-track pan for single-stem tracks. That gets a v0.8 bullet.
- Implement mute / solo buttons. That remains a separate v0.7 sub-project (existing TODO bullet) because of the audio-path gate logic.
- Build the Preferences window. This spec only adds the `@AppStorage` key for peak-hold duration; the UI for editing it ships with the Preferences sub-project.
- Add FX sends / aux returns.
- Add RMS or VU ballistics. Peak-only is the v0.7 answer; RMS can come later.
- Migrate or touch the legacy `EditorPanel` / `FXPanel` / `SoundEditor` chrome. Those wait for the editor panel theme migration.
- Add peak-hold reset / mixer preset save/load. Out of scope.

## Architecture

### 1. Window scene

A new SwiftUI `Window` scene in `GroovyBoxApp.swift`:

```swift
Window("Mixer", id: "mixer") {
    MixerWindow(engine: engine)
        .environment(\.theme, selectedVariant.makeTheme())
        .frame(minWidth: 520, minHeight: 380)
}
.defaultSize(width: 560, height: 420)
.keyboardShortcut("m", modifiers: [.command, .shift])
.commandsRemoved()  // do not add redundant File/Edit commands for this window
```

- The `Window` scene automatically appears in the macOS Window menu as "Mixer", with the Cmd+Shift+M shortcut displayed.
- Multiple invocations of `openWindow(id: "mixer")` bring the existing window forward rather than opening duplicates (SwiftUI default behavior).
- The `.environment(\.theme, ...)` is applied at the scene body so the mixer sees the same theme as the main window.

A `MIXER` pill-button in `TransportBar` uses `@Environment(\.openWindow)` to invoke the scene:

```swift
@Environment(\.openWindow) private var openWindow
...
Button {
    openWindow(id: "mixer")
} label: {
    Text("MIXER")
        .font(GroovyTheme.mono(12, weight: .bold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 6))
}
.buttonStyle(.plain)
.accessibilityLabel("Open mixer")
```

No `.keyboardShortcut` on the Button -- the Window scene's own `.keyboardShortcut("m", modifiers: [.command, .shift])` is the single source of truth and already appears in the Window menu with the shortcut label, so users who don't find the button still discover the shortcut through the menu.

### 2. Mixer window layout

`MixerWindow` body is a horizontal `HStack` with spacing 0:

```
[channel strip: kick] [snare] [hihat] [openhat] [clap] [bass] | [master strip]
```

Each strip is a fixed-width VStack (approximately 64 pt wide). The divider between the last track and the master is a subtle `Color.secondary.opacity(0.2)` vertical rule of 1 pt width with 8 pt padding.

Window background: `Color(nsColor: .windowBackgroundColor)` at root. Inside, a `.regularMaterial` rounded-rectangle card hosts the strips, mirroring the transport bar's pill styling. On macOS 26+ the outer material uses `.glassEffect` (gated via `@available(macOS 26, *)`).

### 3. Channel strip (track)

Top to bottom, inside a `VStack(spacing: 8)`:

1. **Name label** -- uppercase track id (`"KICK"`, `"SNARE"`, ...). `GroovyTheme.mono(11, weight: .bold)` for now (typography refactor will replace). Foreground: `theme.trackColor(id)`. Tracks using custom names (via rename) show the custom name truncated to 6 chars uppercase; full name in `.accessibilityLabel`.

2. **Pan spread indicator** -- fixed 16 pt height slot. If `patternView.rhythmMode(for: id)` is `.phase` or `.polyrhythm`, render a `PanSpreadIndicator` bound to `patternView.panSpread(for: id)`. Otherwise, render `Color.clear.frame(height: 16)` to keep all strips vertically aligned.

3. **Fader + meter pair** -- `HStack(spacing: 4)` containing:
   - `VerticalFader` bound to `patternView.gain(for: id)` in a `Float` 0.0...1.5 range
   - `MeterView(level:, peakHold:, style: .mono)` showing the post-fader peak for the track

4. **Numeric readout** -- current gain in dB. `GroovyTheme.mono(10)` at `.secondary`. Format: sign + 1 decimal dB ("+1.5 dB", "-3.2 dB", "-inf dB" at 0 gain).

### 4. Master strip

Same shape as a track strip with three differences:

1. **Name label** -- "MASTER" in `Color.primary` (neutral, not themed).
2. **Pan slot** -- empty (16 pt spacer). Master has no pan concept.
3. **Meter** -- `MeterView(leftLevel:, rightLevel:, peakHoldL:, peakHoldR:, style: .stereo)` with two adjacent bars (3 pt each, 2 pt gap). Total meter width matches the mono meter on track strips (roughly 10 pt).
4. **Fader** -- bound to `SequencerEngine.masterVolume` in `Float` 0.0...1.0 range.
5. **Readout** -- master volume in dB, same format as tracks.

### 5. VerticalFader

Custom control; stock SwiftUI `Slider` is horizontal only, and `.rotationEffect` breaks hit-testing and VoiceOver. Design:

- 24 pt wide × `maxHeight: .infinity` tall (parent provides frame; typically 180 pt)
- Background track: `Color.secondary.opacity(0.12)` rounded-rectangle (4 pt corner, 6 pt wide centered within the 24 pt slot)
- Filled track: `Color.secondary.opacity(0.25)` from handle down to bottom, showing the current level visually
- Handle: 20 pt × 8 pt rounded rectangle (2 pt corner) filled with `Color.primary.opacity(0.9)` and a subtle `shadow(radius: 1.5)` for lift. Horizontally centered.
- Scale: gain 0.0 maps to bottom, gain 1.5 maps to top with 0 dB (gain 1.0) at 2/3 up. Linear in gain, non-linear in dB (deliberately -- a linear-in-gain fader is what most DAW-style users expect).
- Tick marks: subtle 4 pt horizontal lines inside the track at 0 dB (gain 1.0), -6 dB (0.5), -12 dB (0.25), drawn as `Color.secondary.opacity(0.3)`.
- Gesture: `DragGesture(minimumDistance: 0)` with `coordinateSpace: .local`. `onChanged`: map `value.location.y` linearly from `[0, height]` to `[1.5, 0.0]` gain. Captured gain on drag-start so small movements don't snap to the raw click position.
- Accessibility: `.accessibilityLabel("\(trackName) fader")`, `.accessibilityValue("\(dbString)")`, `.accessibilityAdjustableAction { direction in ... }` with ±0.5 dB per step.
- Double-click returns to gain 1.0 (unity) via `.onTapGesture(count: 2)`.

### 6. MeterView

Peak meter with peak-hold overlay.

- `style: .mono` renders one 6 pt-wide vertical bar; `style: .stereo` renders two 3 pt-wide bars with 2 pt gap.
- Background: `Color.secondary.opacity(0.08)` (matches meter-track rest state).
- Fill: `LinearGradient` from bottom to top, stops:
  - 0% (bottom) → `Color.green` for levels below -12 dB
  - 75% → `Color.yellow` for -12 dB
  - 95% → `Color.red` for -3 dB
- Current level: fill bar height = `levelToHeight(currentPeak)` where `levelToHeight` converts linear peak (0.0...1.0) to 0...height using `dbToHeight(dbFromLinear(peak))` with dB range -60...0.
- Peak-hold marker: horizontal 1 pt line at `peakHoldLevel` across the bar width, `Color.primary.opacity(0.7)`. Hidden when peakHoldLevel <= -60 dB or equals current level.
- No accessibility value (meters are decorative; primary info is the fader).

### 7. PanSpreadIndicator

Horizontal bar showing the stem L/R split for multi-stem tracks.

- Container: 48 pt wide × 16 pt tall, centered horizontally.
- Centerline: 1 pt horizontal line across full width at `Color.secondary.opacity(0.3)`.
- Left dot: 6 pt diameter circle at `x = (0.5 - panSpread/2) * width`, filled with `theme.trackColor(id).opacity(0.7)`, labeled "L" (invisible, accessibilityLabel only).
- Right dot: same on the right side at `x = (0.5 + panSpread/2) * width`.
- Drag gesture: `DragGesture` on the whole bar maps horizontal drag to `panSpread`. Drag direction away from center increases spread; drag toward center decreases. Clamped 0...1.
- At spread = 0: both dots sit at center (overlapping).
- At spread = 1: dots at bar edges.
- Accessibility: `.accessibilityLabel("\(trackName) stem pan spread")`, `.accessibilityValue("spread \(Int(spread*100))%")`, `.accessibilityAdjustableAction { ±0.1 }`.

### 8. Metering pipeline (lock-free)

The sequencer's audio callback already produces per-track stereo accumulators (`trackBufL[i]`, `trackBufR[i]`). We add a peak-detection step after per-track FX and before master-bus mixing, publishing results via a lock-free pointer-backed shared state.

#### `MeterState.swift`

A reference type (`final class`) that owns the shared memory:

```swift
final class MeterState: @unchecked Sendable {
    // Layout: [kick_peak, snare_peak, hihat_peak, openhat_peak, clap_peak, bass_peak, master_L_peak, master_R_peak]
    // 8 floats, 32 bytes. Aligned-Float stores on ARM64 / x86_64 are naturally atomic.
    private let storage: UnsafeMutablePointer<Float>
    let count: Int = 8

    init() {
        storage = UnsafeMutablePointer<Float>.allocate(capacity: count)
        storage.initialize(repeating: 0, count: count)
    }

    deinit {
        storage.deinitialize(count: count)
        storage.deallocate()
    }

    /// Audio-thread write. Single Float store; atomic on aligned memory.
    @inline(__always)
    func writePeak(index: Int, value: Float) {
        storage[index] = value
    }

    /// Main-thread read. Tolerates brief staleness.
    @inline(__always)
    func readPeak(index: Int) -> Float {
        storage[index]
    }

    /// Atomic reset of all peaks to 0 (used on playback stop).
    func resetAll() {
        for i in 0..<count { storage[i] = 0 }
    }
}
```

Indices are documented constants in the file (e.g. `static let kickIndex = 0`, `static let masterLeftIndex = 6`).

**Audio-thread discipline check:** `writePeak` is `@inline(__always)` and does one aligned store. No allocation, no lock, no ObjC bridge, no runtime reflection. Matches `CLAUDE.md` audio-thread invariants.

#### Audio callback integration (`SequencerCallback.swift`)

After per-track FX (pass 3) and before master summing (pass 4):

```swift
// Per-track peak write (post-FX, post-gain)
for t in 0..<trackCount {
    let lPeak = vDSP_maxmgv(trackBufL[t], frameCount)  // unsigned max-magnitude
    let rPeak = vDSP_maxmgv(trackBufR[t], frameCount)
    meterState.writePeak(index: t, value: max(lPeak, rPeak))
}
```

After master-bus chain runs and output is computed:

```swift
meterState.writePeak(index: MeterState.masterLeftIndex,
                     value: vDSP_maxmgv(outputL, frameCount))
meterState.writePeak(index: MeterState.masterRightIndex,
                     value: vDSP_maxmgv(outputR, frameCount))
```

`vDSP_maxmgv` is zero-allocation, takes nanoseconds, respects the audio-thread contract.

#### `MixerViewState.swift`

UI-side `@Observable` state with smoothing and peak-hold:

```swift
@Observable
final class MixerViewState {
    struct MeterValues {
        var currentDb: Float = -60
        var peakHoldDb: Float = -60
        var peakHoldTimeRemaining: Float = 0  // seconds
    }

    var trackMeters: [MeterValues] = Array(repeating: .init(), count: 6)
    var masterLeft: MeterValues = .init()
    var masterRight: MeterValues = .init()

    private let meterState: MeterState
    private var pollTimer: Timer?

    // Configurable peak-hold duration. Default 2.0 seconds.
    private var peakHoldDuration: Float {
        let persisted = UserDefaults.standard.double(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
        return persisted > 0 ? Float(persisted) : 2.0
    }
    // Fall rate when released, in dB per second.
    private let releaseRateDbPerSec: Float = 30.0

    init(meterState: MeterState) {
        self.meterState = meterState
    }

    func start() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func tick() {
        let dt: Float = 1.0 / 30.0
        for t in 0..<6 {
            let linear = meterState.readPeak(index: t)
            update(&trackMeters[t], newLinear: linear, dt: dt)
        }
        let lL = meterState.readPeak(index: MeterState.masterLeftIndex)
        let lR = meterState.readPeak(index: MeterState.masterRightIndex)
        update(&masterLeft, newLinear: lL, dt: dt)
        update(&masterRight, newLinear: lR, dt: dt)
    }

    private func update(_ values: inout MeterValues, newLinear: Float, dt: Float) {
        let newDb = max(-60, linearToDb(newLinear))
        // Current level: instant rise, fall at release rate.
        if newDb > values.currentDb {
            values.currentDb = newDb
        } else {
            values.currentDb = max(-60, values.currentDb - releaseRateDbPerSec * dt)
        }
        // Peak-hold: reset timer if we exceed held peak, else countdown.
        if newDb >= values.peakHoldDb {
            values.peakHoldDb = newDb
            values.peakHoldTimeRemaining = peakHoldDuration
        } else if values.peakHoldTimeRemaining > 0 {
            values.peakHoldTimeRemaining -= dt
        } else {
            values.peakHoldDb = max(-60, values.peakHoldDb - releaseRateDbPerSec * dt)
        }
    }
}

private func linearToDb(_ x: Float) -> Float {
    guard x > 0 else { return -.infinity }
    return 20 * log10(x)
}
```

**Peak-hold preferences integration.** The `peakHoldDuration` property reads from `UserDefaults` via the scaffolded key `com.tonefreak.groovybox.preferences.peakHoldSeconds`. On first launch (no key set), falls back to 2.0. When the Preferences window sub-project ships, it wires a `@AppStorage` double binding to this key; no changes needed in `MixerViewState` (it already reads the persisted value).

### 9. Ownership and lifecycle

`SequencerEngine` owns:
- `let meterState = MeterState()` -- allocated once, held for app lifetime
- `lazy var mixerViewState = MixerViewState(meterState: meterState)` -- created on first access
- The `MixerViewState` is exposed as a read-only property to `ContentView` / `MixerWindow`.

The polling `Timer` is started when `MixerWindow` appears (`onAppear`) and stopped when it disappears (`onDisappear`) to avoid ticking when the mixer is closed. Audio-side peak writes continue regardless (they're cheap).

On stop/pause (`SequencerEngine.isPlaying = false`), call `meterState.resetAll()` so meters drop to silence within one UI tick rather than decaying over seconds.

### 10. Editor panel cleanup

`EditorPanel.swift`:
- Remove `case .mix = "MIX"` from the tab enum.
- Remove the `case .mix: return GroovyTheme.hihat` color mapping.
- Remove the `case .mix: MixerPanel(...)` branch.
- The three remaining tabs (MANUAL, SOUND, FX) retain their current layout.

`MixerPanel.swift`: **delete** entirely. Its responsibilities move to `ChannelStrip` inside `MixerWindow`.

## Theme integration

Every new view reads `@Environment(\.theme)` where a theme token is needed:
- `ChannelStrip`: `theme.trackColor(id)` for the name label.
- `PanSpreadIndicator`: `theme.trackColor(id)` for the stem dots.
- `MasterStrip`: no thematic tokens (uses `Color.primary` / `Color.secondary` only).
- `MeterView`: no thematic tokens; meter zones use stock `Color.green` / `.yellow` / `.red` so they track the OS semantic colours instead of a theme override (red should always mean clip, regardless of Catppuccin variant choice).
- `VerticalFader`: neutral — `Color.primary` / `Color.secondary` only.

The window uses `Color(nsColor: .windowBackgroundColor)` at root. Surface materials (`.regularMaterial`, `.glassEffect` on macOS 26+) follow the HIG pattern established in the transport bar.

## Accessibility

- The mixer window declares itself as a focusable region (SwiftUI default for scenes).
- VoiceOver order: track strips left-to-right, master last. Within each strip: name → spread indicator (if present) → fader → readout. Meter is `.accessibilityHidden(true)` since the dB readout duplicates the information.
- Each fader: `.accessibilityAdjustableAction` supporting `.increment` / `.decrement` with ±0.5 dB steps.
- Reduce Motion: peak-hold line uses an opacity step rather than a fade animation when the released marker drops.
- Escape dismisses the window (standard NSWindow behaviour; no custom handler).

## Testing

`Tests/GroovyBoxTests/MeterStateTests.swift`:

- `linearToDb(1.0)` ≈ 0 dB.
- `linearToDb(0.5)` ≈ -6.02 dB.
- `linearToDb(0.0)` is `-.infinity`.
- `linearToDb(2.0)` ≈ +6.02 dB.
- `MeterState.writePeak` / `readPeak` round-trips by index.
- `MeterState.resetAll` zeroes all 8 floats.

`Tests/GroovyBoxTests/MixerViewStateTests.swift`:

- First `tick()` with silence → currentDb and peakHoldDb both at -60.
- Inject a peak via `MeterState.writePeak(0, 1.0)`; after one tick, `trackMeters[0].currentDb == 0` and `peakHoldDb == 0` and `peakHoldTimeRemaining == peakHoldDuration`.
- Simulate silence across many ticks; `currentDb` decays at the release rate and `peakHoldDb` stays at 0 until `peakHoldTimeRemaining <= 0`, then decays.
- Peak-hold duration reads from `UserDefaults` key; test by setting the key and verifying new `MixerViewState` instances pick it up.

No UI tests (project convention). Manual verification in the Task N smoke test.

## Risk and mitigations

| Risk | Mitigation |
| --- | --- |
| Aligned `Float` store not atomic on unexpected architecture. | macOS runs ARM64 (Apple Silicon) or x86_64 (Intel). Both guarantee aligned 32-bit stores are atomic. `UnsafeMutablePointer<Float>.allocate(capacity:)` returns naturally aligned memory. |
| Meter `Timer` keeps running when mixer is closed. | Start on window `onAppear`, stop on `onDisappear`. Audio-side writes are cheap and continue regardless. |
| Custom `VerticalFader` accessibility is worse than stock `Slider`. | Explicit `.accessibilityAdjustableAction` + labels make it at parity with a stock Slider for VoiceOver. `.focusable` ensures keyboard users can Tab to it. |
| Meter gradient `.green`/`.yellow`/`.red` collides with a Catppuccin variant that uses similar track colours. | Meter colours are stock SwiftUI (system red/yellow/green), not theme tokens. A track's name label can be the same green as the meter without confusion because they're in different zones of the strip. |
| Opening the Mixer window before the engine is initialized (before `initBridge`) returns a no-level mixer. | `MixerViewState` is lazy on `SequencerEngine`. If engine is mid-init, meters show -60 dB and peak-holds at -60; harmless. |
| `@AppStorage` for peak-hold duration read by plain `UserDefaults.standard.double(forKey:)` won't react to live changes during playback. | Acceptable -- peak-hold duration is a preference, not a performance knob. The Preferences window sub-project can trigger a `MixerViewState` re-read on change if it ever matters. |
| Lock-free pointer storage leaks if `MeterState` is replaced. | `MeterState.deinit` deallocates the pointer. `SequencerEngine` holds exactly one `MeterState` for its lifetime. |

## Files touched

### Created

- `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`
- `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift`
- `Sources/GroovyBox/Views/Mixer/MasterStrip.swift`
- `Sources/GroovyBox/Views/Mixer/VerticalFader.swift`
- `Sources/GroovyBox/Views/Mixer/MeterView.swift`
- `Sources/GroovyBox/Views/Mixer/PanSpreadIndicator.swift`
- `Sources/GroovyBox/Sequencer/MeterState.swift`
- `Sources/GroovyBox/Sequencer/MixerViewState.swift`
- `Tests/GroovyBoxTests/MeterStateTests.swift`
- `Tests/GroovyBoxTests/MixerViewStateTests.swift`

### Modified

- `Sources/GroovyBox/GroovyBoxApp.swift` -- add `Window("Mixer", id: "mixer")` scene with Cmd+Shift+M.
- `Sources/GroovyBox/Views/TransportBar.swift` -- add MIXER button next to SAVE / OPEN / EXPORT.
- `Sources/GroovyBox/Sequencer/SequencerCallback.swift` -- add per-track and master peak writes.
- `Sources/GroovyBox/Sequencer/SequencerEngine.swift` -- own `MeterState` and expose `MixerViewState`; call `meterState.resetAll()` on playback stop.
- `Sources/GroovyBox/Views/EditorPanel.swift` -- remove `.mix` tab case and `MixerPanel` invocation.
- `docs/UI_GUIDELINES.md` -- populate "Section and panel layouts" with the mixer window as the first concrete entry, plus a note that the Mixer is the reference example of the v0.7 visual language.
- `TODO.md` -- tick "Move MIX panel to transport bar"; add v0.8 bullet for per-track pan; add sub-note on the Preferences bullet about peak-hold duration.

### Deleted

- `Sources/GroovyBox/Views/MixerPanel.swift`

## TODO updates

Exact edits to `TODO.md`:

1. Tick the existing v0.7 bullet: `- [x] Move MIX panel to transport bar -- mixer is a global control, not per-track editor content. Now lives in a standalone Window (Cmd+Shift+M) with vertical faders, post-fader dB meters, and a stem-spread indicator for multi-stem tracks. Master strip with stereo meter included. Spec: docs/plans/2026-04-21-mixer-window-design.md.`

2. Add to v0.8 under Polish + Features:
   `- [ ] Per-track static pan for single-stem tracks -- new pan: Float per TrackState (range -1 ... 1), wire through SequencerCallback's single-stem voice trigger (currently hardcoded pan: 0 at SequencerCallback.swift:227), expose as a pan knob above the fader in mixer ChannelStrip. Multi-stem tracks continue to use panSpread; the two are mutually exclusive.`

3. Under the existing "Preferences window" bullet's Accessibility section, add "peak-hold duration (default 2.0 s, range 0.5...5.0 s) -- wired to UserDefaults key com.tonefreak.groovybox.preferences.peakHoldSeconds, read live by MixerViewState".

## Compat notes

- `Window("...", id:)` scene is macOS 13+, we're on 14+. Fine.
- `@Environment(\.openWindow)` is macOS 13+. Fine.
- `.keyboardShortcut` on a `Window` scene is macOS 13+. Fine.
- `.glassEffect` is macOS 26+ only; gated via `@available`. macOS 14/15 fall back to `.regularMaterial`.
- `vDSP_maxmgv` is always available.
- `UnsafeMutablePointer<Float>.allocate` / `deallocate` are standard Swift.
- `UserDefaults.standard.double(forKey:)` is Foundation.
