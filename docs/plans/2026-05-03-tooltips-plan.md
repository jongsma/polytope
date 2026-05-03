# Tooltips Coverage Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring tooltip coverage from 6 call sites to ~220 across the entire interactive surface (toolbar, FX/Dynamics panels, rhythm-mode pickers, every engine knob, track pill, palette swatches), behind a `Preferences.tooltipsEnabled` toggle, with a `CONTRIBUTING.md` rule mandating tooltips on every new interactive control.

**Architecture:** New `.tooltip(_:)` view modifier wraps `.help(...)` and reads `Preferences.tooltipsEnabled` from the environment. New `var paramHelp: [String: String]` field on `SynthEngine` populated per engine from `docs/engines/SYNTH_ENGINES.md` parameter tables. `KnobView` gains an optional `help: String?` parameter that emits `.tooltip(help)`. `SoundEditor` plumbs `engine.paramHelp[key]` into each engine knob automatically. All other tooltips (toolbar, FX panel, Dynamics panel, rhythm pickers, etc.) are inline `.tooltip("...")` at the call site.

**Tech Stack:** Swift 6, SwiftUI `.help` + `ViewModifier`, `@Environment`, `@Observable @MainActor` Preferences singleton with UserDefaults backing.

**Spec:** `docs/plans/2026-05-03-tooltips-design.md`

---

## File Structure

| File | Role |
|---|---|
| `Sources/GroovyBox/Theme/Tooltip.swift` | **New.** `TooltipModifier` + `View.tooltip(_:)` extension. Reads `Preferences.tooltipsEnabled` from environment; no-op when disabled or text empty. |
| `Sources/GroovyBox/Models/Preferences.swift` | Add `var tooltipsEnabled: Bool` field (default `true`), UserDefaults-backed at `com.tonefreak.groovybox.preferences.tooltipsEnabled`. |
| `Sources/GroovyBox/Views/PreferencesView.swift` | Add `Toggle("Show tooltips", isOn: $preferences.tooltipsEnabled)` row to `AccessibilityPreferences`. |
| `Sources/GroovyBox/Views/KnobView.swift` | Gain `var help: String? = nil` parameter; emit `.tooltip(help)` on the outer chain. |
| `Sources/GroovyBox/SynthEngines/SynthEngine.swift` | Add `var paramHelp: [String: String] { get }` to protocol; default `[:]` via extension. |
| `Sources/GroovyBox/SynthEngines/*.swift` (13 engines) | Each gains a `let paramHelp: [String: String] = [...]` mined from `docs/engines/SYNTH_ENGINES.md`. |
| `Sources/GroovyBox/Views/SoundEditor.swift` | Pass `engine.paramHelp[key]` into `KnobView`'s help parameter at the engine-knob call site. |
| `Sources/GroovyBox/Views/TransportToolbar.swift` | Add `.tooltip(...)` to ~8 toolbar items + GRV menu items. |
| `Sources/GroovyBox/Views/FXPanel.swift` | Replace existing 4 `.help(...)` with `.tooltip(...)`. Add `.tooltip(...)` to ~10 section title pills + ~30 knob call sites. |
| `Sources/GroovyBox/Views/DynamicsPanel.swift` | Add `.tooltip(...)` to LIM/COMP section title pills + ~10 knob call sites. |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Add `.tooltip(...)` to rhythm-mode picker buttons, the rhythm/engine pulldown header pills, and use `engine.subtitle` for engine-pulldown nested entries. |
| `Sources/GroovyBox/Views/TrackRow.swift` | Add `.tooltip("...")` to the pill button + extend M/S chip tooltips. |
| `Sources/GroovyBox/Views/TrackColorPalette.swift` | Add `.tooltip(entry.label)` to swatch buttons (already have `accessibilityLabel`). |
| `Sources/GroovyBox/Views/TapTempoButton.swift` | Replace existing `.help(...)` with `.tooltip(...)`. |
| `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` | Replace existing `.help(...)` with `.tooltip(...)`. |
| `CONTRIBUTING.md` | Add a "Tooltips" section codifying the rule. |
| `docs/UI_GUIDELINES.md` | Add a tooltip subsection cross-referencing CONTRIBUTING. |
| `TODO.md` | Add a "Done" entry. |

---

## Task 1: Infrastructure -- `.tooltip(_:)` modifier + `Preferences.tooltipsEnabled` + migrate existing `.help(...)` calls

**Files:**
- Create: `Sources/GroovyBox/Theme/Tooltip.swift`
- Modify: `Sources/GroovyBox/Models/Preferences.swift`
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift`
- Modify: `Sources/GroovyBox/Views/TapTempoButton.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift`

No new tests. The modifier is presentational; the preference field follows the existing pattern (already covered by integration via the Preferences MVP).

- [ ] **Step 1: Create `Sources/GroovyBox/Theme/Tooltip.swift`**

```swift
import SwiftUI

/// View modifier that emits SwiftUI's `.help(...)` only when the user's
/// `Preferences.tooltipsEnabled` toggle is on AND the text is non-empty.
/// Use via the `View.tooltip(_:)` extension below.
struct TooltipModifier: ViewModifier {
    let text: String
    @Environment(\.preferences) private var preferences

    func body(content: Content) -> some View {
        if preferences.tooltipsEnabled, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}

extension View {
    /// Tooltip honouring the user's `Preferences.tooltipsEnabled`
    /// toggle. Use in place of SwiftUI's `.help(...)` everywhere in
    /// the app -- raw `.help(...)` bypasses the toggle. Passing nil
    /// or empty text is a no-op.
    func tooltip(_ text: String?) -> some View {
        modifier(TooltipModifier(text: text ?? ""))
    }
}
```

- [ ] **Step 2: Add `tooltipsEnabled` to `Preferences`**

In `Sources/GroovyBox/Models/Preferences.swift`, find the existing key declarations (around lines 19-22):

```swift
    static let themeKey = prefix + "theme"
    static let peakHoldKey = prefix + "peakHoldSeconds"
    static let hideStepLaneKey = prefix + "hideMiniStepLane"
    static let respectReduceMotionKey = prefix + "respectReduceMotion"
```

Add a new key after `respectReduceMotionKey`:

```swift
    static let tooltipsEnabledKey = prefix + "tooltipsEnabled"
```

Then find the existing properties (around lines 24-49). After the `respectReduceMotion` property, add:

```swift
    /// When true (default), interactive controls show tooltips on
    /// hover via the `.tooltip(_:)` view modifier. When false, all
    /// `.tooltip(...)` calls are no-ops.
    var tooltipsEnabled: Bool {
        didSet { UserDefaults.standard.set(tooltipsEnabled, forKey: Self.tooltipsEnabledKey) }
    }
```

Then find the `init()` (around line 50). After the `respectReduceMotion` init block (lines 58-63), add the same default-true pattern:

```swift
        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.tooltipsEnabledKey) == nil {
            tooltipsEnabled = true
            defaults.set(true, forKey: Self.tooltipsEnabledKey)
        } else {
            tooltipsEnabled = defaults.bool(forKey: Self.tooltipsEnabledKey)
        }
```

- [ ] **Step 3: Add the toggle to AccessibilityPreferences**

In `Sources/GroovyBox/Views/PreferencesView.swift`, find `AccessibilityPreferences` (line 72). Find the existing `Toggle("Respect Reduce Motion", isOn: $preferences.respectReduceMotion)` row (line 105). Add a new row immediately after it:

```swift
                Toggle("Show tooltips", isOn: $preferences.tooltipsEnabled)
                    .help("Show hover tooltips on interactive controls. When off, .tooltip(...) calls are no-ops.")
```

(The `.help(...)` here is intentional — this is the toggle to turn tooltips off; using `.tooltip(...)` on it would create a self-disabling tooltip.)

- [ ] **Step 4: Migrate the 6 existing `.help(...)` call sites to `.tooltip(...)`**

Three files, six replacements. The substitution is `.help(` → `.tooltip(` everywhere except the new toggle in `PreferencesView.swift` (which intentionally stays as `.help(`).

In `Sources/GroovyBox/Views/TapTempoButton.swift` line 25:
```swift
        .help("Tap tempo (T) -- click on each beat to set BPM from your tapping")
```
Replace with:
```swift
        .tooltip("Tap tempo (T) -- click on each beat to set BPM from your tapping")
```

In `Sources/GroovyBox/Views/FXPanel.swift` lines 503, 537, 790, 824 — each is a `.help(...)` call. Replace each with `.tooltip(...)` keeping the same string argument.

In `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` line 168 — replace `.help(...)` with `.tooltip(...)` keeping the same string argument.

Verify with:
```bash
grep -rn "\.help(" Sources/GroovyBox/ | grep -v "PreferencesView.swift"
```

Expected: zero hits (the only remaining `.help(...)` is the one on the tooltips toggle in `PreferencesView.swift`).

- [ ] **Step 5: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Theme/Tooltip.swift Sources/GroovyBox/Models/Preferences.swift Sources/GroovyBox/Views/PreferencesView.swift Sources/GroovyBox/Views/TapTempoButton.swift Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/Mixer/ChannelStrip.swift
git commit -m "$(cat <<'EOF'
feat: tooltip infrastructure -- .tooltip(_:) modifier + Preferences toggle

New View.tooltip(_:) modifier in Theme/Tooltip.swift wraps SwiftUI's
.help(...) and reads Preferences.tooltipsEnabled from the environment;
no-op when disabled or text empty. Preferences gains a tooltipsEnabled
field (default true), surfaced as a Toggle in the Accessibility tab.
Migrated all 6 existing .help(...) call sites (TapTempoButton,
FXPanel, ChannelStrip) to .tooltip(...). The toggle's own .help is
kept literal so it remains visible when tooltips are off.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: `KnobView.help` parameter + `SynthEngine.paramHelp` protocol field

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift`
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift`

- [ ] **Step 1: Add `help: String?` parameter to `KnobView`**

In `Sources/GroovyBox/Views/KnobView.swift`, find the existing properties (lines 11-25). Just below the existing `var valueScale: Double = 1` line (around line 24), add:

```swift
    /// Optional tooltip text shown on hover. Nil / empty = no tooltip.
    /// Honours the user's `Preferences.tooltipsEnabled` toggle via
    /// the `.tooltip(_:)` modifier (see `Theme/Tooltip.swift`).
    var help: String? = nil
```

Then find the body's outer modifier chain (around lines 90-103). The current chain ends with `.accessibilityAdjustableAction { ... }` (line 102). Append `.tooltip(help)` as the final modifier:

```swift
        .accessibilityAdjustableAction { direction in
            let normStep = 1.0 / 20.0
            let norm = normalizedValue
            switch direction {
            case .increment: value = denormalize(min(1, norm + normStep))
            case .decrement: value = denormalize(max(0, norm - normStep))
            @unknown default: break
            }
        }
        .tooltip(help)
    }
```

- [ ] **Step 2: Add `paramHelp` to the `SynthEngine` protocol**

In `Sources/GroovyBox/SynthEngines/SynthEngine.swift`, find the protocol declaration (lines 3-17). Add `paramHelp` as a new requirement after `discreteParams`:

```swift
protocol SynthEngine: Sendable {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }
    /// Params with discrete labeled choices, rendered as menus instead of knobs.
    var discreteParams: [String: [String]] { get }
    /// Tooltip help text per parameter key. Default empty -- engines
    /// providing per-knob tooltips populate this dict alongside
    /// `defaultParams`. Read by `SoundEditor` and passed into the
    /// underlying `KnobView.help` parameter.
    var paramHelp: [String: String] { get }
    var isTonal: Bool { get }
    var group: String? { get }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float]
}
```

Then find the protocol extension (lines 19-22). Add a default `[:]` for `paramHelp` so engines that don't override compile unchanged:

```swift
extension SynthEngine {
    var discreteParams: [String: [String]] { [:] }
    var paramHelp: [String: String] { [:] }
    var isTonal: Bool { false }
    var group: String? { nil }
}
```

- [ ] **Step 3: Verify build + tests**

Run: `swift build`
Expected: clean. The default `[:]` extension means every existing engine compiles unchanged.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/KnobView.swift Sources/GroovyBox/SynthEngines/SynthEngine.swift
git commit -m "$(cat <<'EOF'
feat: KnobView.help + SynthEngine.paramHelp protocol field

KnobView gains an optional help: String? parameter that emits
.tooltip(help) on the outer modifier chain. SynthEngine gains a
paramHelp: [String: String] requirement with a default empty
extension so existing engines keep compiling. Task 3 will populate
the dictionaries; Task 4 will plumb engine.paramHelp[key] into
SoundEditor's KnobView call.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Populate `paramHelp` for all 13 engines

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift`
- Modify: `Sources/GroovyBox/SynthEngines/DualOscNoise.swift`
- Modify: `Sources/GroovyBox/SynthEngines/MetallicPartials.swift`
- Modify: `Sources/GroovyBox/SynthEngines/LayeredTransient.swift`
- Modify: `Sources/GroovyBox/SynthEngines/QuindarTone.swift`
- Modify: `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/ModalEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/WaveguideEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/VosimEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/PulsarEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/StochasticEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/PhaseDistEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/ScannedEngine.swift`

**Mining recipe** (apply to every engine):

1. Open the engine's source file. Find its existing `defaultParams` declaration.
2. Open `docs/engines/SYNTH_ENGINES.md`, find the engine's `### <Name>` section, and locate its `**Parameters (N):**` table.
3. The table has columns `| Parameter | Range | Default | Description |`.
4. Build a `paramHelp` dictionary mapping each parameter key (column 1) to the description (column 4), formatted to fit the terse style guide:
   - Drop trailing periods.
   - Where the description is bare ("Algorithm number"), append the range hint from column 2 in parentheses: "Algorithm number (1-8)".
   - Where the description already includes units ("Base pitch in Hz"), leave it as-is — the unit substitutes for the range hint.
   - Aim for 50-80 chars per entry, 120 max.
5. Add `let paramHelp: [String: String] = [...]` immediately below `defaultParams` in the engine struct.

**Worked example for `FM2OpEngine`** (full set; the others follow the same pattern):

In `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`, find the existing properties block:

```swift
struct FM2OpEngine: SynthEngine {
    let name = "FM2Op"
    let subtitle = "2-op FM synth"
    let isTonal = true
    let group: String? = "FM"

    let defaultParams: [String: Double] = [
        "fm_algo": 1, "fm_pitch": 220, "fm_attack": 0.003, "fm_drive": 1.5, "fm_hp": 30,
        "op1_freq": 1.0, "op1_wave": 0, "op1_level": 1.0, "op1_decay": 0.3,
        "op2_freq": 2.0, "op2_wave": 0, "op2_level": 0.8, "op2_decay": 0.2, "op2_feedback": 0
    ]
```

Add immediately after `defaultParams`:

```swift
    let paramHelp: [String: String] = [
        "fm_algo": "Algorithm number (1-4)",
        "fm_pitch": "Base pitch (Hz)",
        "fm_attack": "Attack ramp time (s)",
        "fm_drive": "Output saturation drive",
        "fm_hp": "Highpass filter cutoff (Hz)",
        "op1_freq": "Op1 frequency ratio (0.5-16)",
        "op1_wave": "Op1 waveform",
        "op1_level": "Op1 output level (0-1)",
        "op1_decay": "Op1 amplitude decay (s)",
        "op2_freq": "Op2 frequency ratio (0.5-16)",
        "op2_wave": "Op2 waveform",
        "op2_level": "Op2 output / mod depth (0-1)",
        "op2_decay": "Op2 amplitude decay (s)",
        "op2_feedback": "Op2 self-feedback (0-1)"
    ]
```

**Apply the same recipe to the other 12 engines.** For each engine:

- [ ] PitchSweepDrum (~8 params from `### Kick -- Pitch Sweep Drum`)
- [ ] DualOscNoise (~10 params from `### Snare -- Dual Oscillator Noise`)
- [ ] MetallicPartials (~5 params from `### HiHat / Open Hat -- Metallic Partials`)
- [ ] LayeredTransient (~10 params from `### Clap -- Four-Stage Layered Transient`)
- [ ] QuindarTone (~8 params from `### Quindar -- Apollo Comm Tone`)
- [ ] KarplusStrongEngine (~8 params from `### KarplusStrong -- Plucked String`)
- [ ] ModalEngine (~8 params from `### Modal -- Struck Object Resonance`)
- [ ] FM2OpEngine (14 params, as worked above)
- [ ] FM4OpEngine (28 params from `### FM4Op -- 4-Operator FM Synthesis`)
- [ ] WaveguideEngine (~24 params from `### Waveguide -- Bidirectional Delay Line`)
- [ ] VosimEngine (~8 params from `### VOSIM -- Vocal Formant Pulses`)
- [ ] PulsarEngine (~11 params from `### Pulsar -- Periodic Burst Synthesis`)
- [ ] StochasticEngine (~12 params from `### Stochastic -- Xenakis Probability Synthesis`)
- [ ] PhaseDistEngine (~8 params from `### PhaseDist -- CZ-Style Phase Distortion`)
- [ ] ScannedEngine (~11 params from `### Scanned -- Mass-Spring Network`)

Total: ~150 entries across 13 engines (Kick / Snare / HiHat / Clap / Quindar / KS / Modal / FM2 / FM4 / Waveguide / VOSIM / Pulsar / Stochastic / PhaseDist / Scanned).

For engines whose param tables in `SYNTH_ENGINES.md` are out-of-date relative to the engine's actual `defaultParams` (verify by comparing the keys), use the engine's `defaultParams` keys as the source of truth and write tooltip strings inline based on what the param does (refer to the engine's render() implementation for hints). Don't introduce keys that aren't in `defaultParams` and don't omit keys that are.

- [ ] **Step 1: Verify build + tests after every batch of engines**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 2: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/
git commit -m "$(cat <<'EOF'
feat: paramHelp dictionaries for all 13 synth engines

Each engine now provides a paramHelp: [String: String] mapping every
parameter key to a terse hover-tooltip description, mined from
docs/engines/SYNTH_ENGINES.md parameter tables. ~150 entries total.
Format: "What it does (units / range hint)", 50-80 chars typical.
SoundEditor will plumb these through KnobView in Task 4.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Plumb `engine.paramHelp[key]` into `SoundEditor`'s engine knobs

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`

- [ ] **Step 1: Pass `engine.paramHelp[key]` to KnobView's help param**

In `Sources/GroovyBox/Views/SoundEditor.swift`, find the engine-knob `KnobView(...)` call (around lines 107-122 — inside the `ForEach(group.keys, id: \.self) { key in` block). The current call looks like:

```swift
KnobView(
    label: displayLabel(key),
    value: Binding(
        get: { patternView.params[track]?[key] ?? 0 },
        set: { newValue in
            patternView.params[track]?[key] = newValue
            if let allParams = patternView.params[track] {
                onParamsChanged?(track, allParams)
            }
        }
    ),
    range: patternView.paramRanges[track]?[key] ?? 0...1,
    color: trackColor,
    curve: curveForParam(key)
)
```

The `engine` for this track is reachable via `patternView.engine(for: track)` (existing API on PatternView; verify with `grep -n "func engine" Sources/GroovyBox/Sequencer/PatternView.swift`). If that accessor returns `any SynthEngine`, we can read `paramHelp[key]` directly. Add the help argument:

```swift
KnobView(
    label: displayLabel(key),
    value: Binding(
        get: { patternView.params[track]?[key] ?? 0 },
        set: { newValue in
            patternView.params[track]?[key] = newValue
            if let allParams = patternView.params[track] {
                onParamsChanged?(track, allParams)
            }
        }
    ),
    range: patternView.paramRanges[track]?[key] ?? 0...1,
    color: trackColor,
    curve: curveForParam(key),
    help: patternView.engine(for: track).paramHelp[key]
)
```

If `patternView.engine(for: track)` doesn't exist, search for the equivalent existing API:

```bash
grep -n "engine\|patternView.params\[track\]" Sources/GroovyBox/Sequencer/PatternView.swift | head -20
```

Use whatever accessor is present. The intent is: from `(track, key)`, find the engine's `paramHelp[key]`. If the only path requires touching `pending.tracks[idx].engine.paramHelp[key]`, prefer adding a small accessor on PatternView like:

```swift
func engineParamHelp(track: String, key: String) -> String? {
    guard let idx = pending.trackIndex(for: track) else { return nil }
    return pending.tracks[idx].engine.paramHelp[key]
}
```

Then call `help: patternView.engineParamHelp(track: track, key: key)`.

- [ ] **Step 2: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 3: Smoke-test in the app**

Run: `swift run`

Hover any engine knob in the SoundEditor (e.g. select the kick track, hover the FREQ knob). Expected: a tooltip appears after ~1 second showing the help text from `paramHelp` for that param.

Quit the app.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift Sources/GroovyBox/Sequencer/PatternView.swift
git commit -m "$(cat <<'EOF'
feat: plumb engine.paramHelp into SoundEditor's KnobView

Each engine knob now reads its tooltip from the engine's paramHelp
dictionary, populated in Task 3. Free coverage for ~150 engine knobs
without touching individual call sites.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Tier 1 -- TransportToolbar + FXPanel/DynamicsPanel section title pills

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportToolbar.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/DynamicsPanel.swift`

- [ ] **Step 1: Add tooltips to TransportToolbar items**

In `Sources/GroovyBox/Views/TransportToolbar.swift`, append `.tooltip(...)` to each toolbar item. The intended texts:

- Open Button: `.tooltip("Open preset (⌘O)")`
- Save Button: `.tooltip("Save preset (⌘S)")`
- Export Button: `.tooltip("Export pattern (⌘E)")`
- Mixer Button: `.tooltip("Open mixer window")`
- GRV Menu: `.tooltip("Groove style")`
- Volume cluster (the outer `HStack` containing speaker / Slider / MeterView): `.tooltip("Master volume and output meter")`
- Play Button: `.tooltip(isPlaying ? "Stop (Space)" : "Play (Space)")`

Each `.tooltip(...)` is appended to the item's existing modifier chain (after `.keyboardShortcut(...)` etc.). Example:

```swift
            Button { onOpen?() } label: {
                Label("Open", systemImage: "folder")
            }
            .keyboardShortcut("o", modifiers: .command)
            .tooltip("Open preset (⌘O)")
```

For the Play button:

```swift
            Button(action: onPlayToggle) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
            }
            .tint(isPlaying ? theme.destructive : theme.bass)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
            .tooltip(isPlaying ? "Stop (Space)" : "Play (Space)")
```

For the GRV menu's individual entries inside its body, add `.tooltip(groove)` per entry — keeps it simple, the groove name is self-explanatory.

For TapTempoButton — no change; already has its own `.tooltip(...)` via Task 1's migration.

For BPMControl — add a `.tooltip("Tempo (BPM) -- drag to adjust, click to type")` at its outer view modifier chain. (BPMControl is in `Sources/GroovyBox/Views/BPMControl.swift`; touch that file too if it isn't already wrapped.)

- [ ] **Step 2: Add tooltips to FXPanel section title pills**

In `Sources/GroovyBox/Views/FXPanel.swift`, find the section title pills (FILTER / CRUSH / STUTTER / DYNAMICS / TAPE / SAT / VALVE / BUS / DELAY / REVERB). Each is a Button with a Text label that toggles bypass. Add `.tooltip(...)` to each:

- FILTER: `"Filter -- click to enable/bypass"`
- CRUSH: `"Bit crusher -- click to enable/bypass"`
- STUTTER: `"Stutter -- click to enable/bypass"`
- DYNAMICS: `"Master bus dynamics (compressor + limiter)"`
- TAPE: `"Tape machine saturation -- click to enable/bypass"`
- SAT: `"Transformer saturation -- click to enable/bypass"`
- VALVE: `"Valve amplifier -- click to enable/bypass"`
- BUS: `"Console bus -- click to enable/bypass"`
- DELAY: `"Delay effect -- click to enable/bypass"` (this section already has `.help(...)` from Task 1's migration — verify it's now `.tooltip(...)` and the text matches the new style)
- REVERB: `"Reverb effect -- click to enable/bypass"`

If the existing `.help(...)` from Task 1 already covers DELAY/REVERB, leave it; just verify the text fits. Otherwise update.

- [ ] **Step 3: Add tooltips to DynamicsPanel section title pills**

In `Sources/GroovyBox/Views/DynamicsPanel.swift`, find the COMP and LIM section title labels (COMP at around line 42, LIM at around line 65). They're rotated `Text` labels, not buttons — no hover affordance. Skip these specifically. Add `.tooltip(...)` only to interactive elements: the DYNAMICS bypass button at top (around line 30). Since DYNAMICS already gets a tooltip via FXPanel's section list above, verify it's not duplicated. If DynamicsPanel's DYNAMICS button is a separate one, add:

```swift
.tooltip(bypassed ? "Enable dynamics" : "Bypass dynamics")
```

- [ ] **Step 4: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/TransportToolbar.swift Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/DynamicsPanel.swift Sources/GroovyBox/Views/BPMControl.swift
git commit -m "$(cat <<'EOF'
feat: Tier 1 tooltips -- toolbar + FX/Dynamics section title pills

TransportToolbar items (Open/Save/Export/Mixer/GRV/Volume/Play) gain
tooltips with keyboard shortcuts where applicable. FXPanel section
title pills (FILTER/CRUSH/STUTTER/DYNAMICS/TAPE/SAT/VALVE/BUS/DELAY/
REVERB) gain enable/bypass tooltips. DynamicsPanel DYNAMICS button
covered. BPMControl gains a "drag to adjust, click to type" hint.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 6: Tier 2 -- TrackRow, TrackColorPalette, EditorPanel pulldowns, GRV menu items

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`
- Modify: `Sources/GroovyBox/Views/TrackColorPalette.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`

- [ ] **Step 1: Add tooltips to TrackRow's pill button + M/S chips**

In `Sources/GroovyBox/Views/TrackRow.swift`, find the pill `Button(action: onSelect)` block (lines 43-61). Append:

```swift
.tooltip("\(label) -- click to select, double-click or right-click to edit identity")
```

(`label` is the existing computed property for the track's display name.)

Find the `muteSoloChip` helper (lines 117-137). It already has `.accessibilityLabel(...)`. Add `.tooltip(accessibilityLabel)` after the existing accessibility chain:

```swift
        Button(action: action) {
            Text(label)
                // ... existing chrome ...
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(active ? .isSelected : [])
        .tooltip(accessibilityLabel)
    }
```

- [ ] **Step 2: Add tooltips to TrackColorPalette swatches**

In `Sources/GroovyBox/Views/TrackColorPalette.swift`, find the `swatchButton(entry:)` helper. It already has `.accessibilityLabel(entry.label)`. Add `.tooltip(entry.label)` immediately after:

```swift
        .buttonStyle(.plain)
        .accessibilityLabel(entry.label)
        .tooltip(entry.label)
    }
```

For the "Default" row Button at the top of `paletteContent`, add:

```swift
.tooltip("Default (theme colour)")
```

after its `.buttonStyle(.plain)`.

- [ ] **Step 3: Add tooltips to EditorPanel's rhythm/engine pulldowns and rhythm-mode picker buttons**

In `Sources/GroovyBox/Views/EditorPanel.swift`, find the rhythm-mode picker buttons (search for `RhythmMode.allCases` or similar; if the codebase uses a static list of `(label, mode)` tuples, find that). For each rhythm mode, add `.tooltip(...)` describing the algorithm:

- Manual: `"Manual -- toggle steps directly"`
- Euclidean: `"Euclidean -- distribute k pulses across n steps as evenly as possible"`
- Aksak: `"Aksak -- additive Balkan/Turkish meter from configurable beat-block sequences"`
- Polyrhythm: `"Polyrhythm -- two independent step grids running together"`
- Phase: `"Phase -- pattern that drifts in time, two stems out of sync"`
- Golomb: `"Golomb -- ruler-based pattern with no two equal pairwise distances"`
- Drunk: `"Drunk -- random walk; each pass slightly displaces hits from the previous"`
- Fibonacci: `"Fibonacci -- 1,1,2,3,5,8,... beat positions"`
- Cellular: `"Cellular -- 1D cellular automaton (Wolfram rules) over the step grid"`

Find the rhythm-pulldown header button (around line 340) and engine-pulldown header button (around line 366). Add tooltips:

- Rhythm pulldown: `.tooltip("Select rhythm generator")`
- Engine pulldown: `.tooltip("Select synth engine")` (this already has `.accessibilityLabel("Select synth engine")` — mirror it)

For each engine inside the engine pulldown's nested entries (the `engineButton(_:)` helper), add `.tooltip(engine.subtitle)` after the existing `.buttonStyle` so each engine row's description is hover-discoverable:

```swift
        Button {
            onEngineChanged?(selectedTrack, engine)
        } label: {
            // ... existing Label ...
        }
        .tooltip(engine.subtitle)
```

- [ ] **Step 4: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/TrackRow.swift Sources/GroovyBox/Views/TrackColorPalette.swift Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "$(cat <<'EOF'
feat: Tier 2 tooltips -- track pill, palette, rhythm + engine pulldowns

TrackRow pill describes "click to select, double-click or right-click
to edit identity". M/S chips mirror their accessibilityLabel. Palette
swatches mirror entry.label. Rhythm-mode picker buttons describe
each algorithm in one line. Engine pulldown nested entries reuse
engine.subtitle as the tooltip.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 7: Tier 3 -- FXPanel + DynamicsPanel knob tooltips

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/DynamicsPanel.swift`

The FX-panel and Dynamics-panel knobs aren't engine-bound (no `paramHelp` dict), so they get inline `.tooltip(...)` per call site.

**Mining recipe** (apply per FX section):

For each section in FXPanel.swift, the param descriptions are documented in the matching engine doc:

- FILTER / CRUSH / STUTTER → no separate doc; use the formula `<knob's label> -- <param noun> (<unit if any>)` from the call site itself.
- DELAY (Euclidean / BBD-PT2399 / Per-Band / Pitch-Shift / Waveguide-Network) → `docs/engines/DELAY_EFFECTS.md`. Each delay type has a parameter table.
- REVERB (FDN / Spring / Diffusion / Granular / Plate / Modal) → `docs/engines/REVERB_EFFECTS.md`.
- DYNAMICS / TAPE / SAT / VALVE / BUS / LIM → `docs/engines/MASTER_BUS_EFFECTS.md`.

For each `KnobView(...)` call in `FXPanel.swift`:

1. Read the call's `label:` argument (e.g. `"FREQ"`, `"RATE"`).
2. Read its `unit:` argument if present (e.g. `"Hz"`, `"ms"`).
3. Find the matching parameter in the appropriate doc above. The doc's "Description" column maps to the tooltip text.
4. Format using the project style: terse, ~50-80 chars, "What it does (units / range hint)".
5. Add `help: "..."` as a new argument on the `KnobView(...)` call.

**Worked examples** (pattern for the implementer to follow for the remaining ~25 knobs):

- FILTER FREQ: `help: "Filter cutoff frequency (Hz)"`
- FILTER RES: `help: "Filter resonance (0-1)"`
- CRUSH RATE: `help: "Sample-rate reduction (Hz)"`
- CRUSH BITS: `help: "Bit-depth reduction (1-16)"`
- STUTTER LEN: `help: "Stutter division (1/N of a step)"`

**For the master-bus sections** (DYNAMICS / TAPE / SAT / VALVE / BUS / LIM) — `docs/engines/MASTER_BUS_EFFECTS.md` is the source of truth. Open that doc, locate each effect's parameter table, and mine the description column for every `KnobView` call in FXPanel that touches the corresponding section.

**For DELAY and REVERB** — both effects have multiple types (delay types: Euclidean / BBD / Per-Band / Pitch-Shift / Waveguide-Network; reverb types: FDN / Spring / Diffusion / Granular / Plate / Modal). The relevant doc has a separate parameter table per type. The same `KnobView` (e.g. one labeled `DECAY`) can mean different things across types, but the call site is gated by the active type — read the FXPanel code around each call to see which type it belongs to, and pick the matching description from the doc.

When the doc and the FXPanel call site disagree on a parameter (e.g. the doc lists a knob the FXPanel doesn't render, or vice versa) — trust the FXPanel call site and write a one-line tooltip from scratch using the knob's label and unit.

If a knob's purpose isn't clear from any source, default to `help: "\(label) (\(unit ?? "0-1 range"))"` — better than no tooltip, and the next pass can refine.

**End state:** every `KnobView(...)` in `FXPanel.swift` has a `help:` argument. Verify with:

```bash
grep -c "KnobView(" Sources/GroovyBox/Views/FXPanel.swift
grep -c "help:" Sources/GroovyBox/Views/FXPanel.swift
```

The two counts should be equal (or `help:` higher if it's used elsewhere).

- [ ] **Step 2: Add tooltips to DynamicsPanel knobs**

In `Sources/GroovyBox/Views/DynamicsPanel.swift`, find each `KnobView(...)` call. The DynamicsPanel hosts only COMP and LIM controls (10 knobs total: THRESH / RATIO / ATTACK / RELEASE / MAKEUP / MIX in COMP; DRIVE / CEILING in LIM). Add `help:` to each, using the same texts as the FXPanel COMP / LIM section above.

(There may be duplication if DYNAMICS lives in both FXPanel and DynamicsPanel — verify which one renders the COMP/LIM knobs. Likely DynamicsPanel owns them and FXPanel only has the bypass title pill. Don't double-tooltip — tooltips on the knobs themselves should live in whichever file actually constructs the `KnobView`.)

- [ ] **Step 3: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/DynamicsPanel.swift
git commit -m "$(cat <<'EOF'
feat: Tier 3 tooltips -- FXPanel and DynamicsPanel knobs

~30 FXPanel knobs and ~10 DynamicsPanel knobs gain inline help:
parameter. Style follows the engine-knob convention -- terse,
"What it does (units)" format, mac-HIG-friendly length.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 8: Documentation -- CONTRIBUTING.md, UI_GUIDELINES.md, TODO.md

**Files:**
- Modify: `CONTRIBUTING.md`
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Add the "Tooltips" section to `CONTRIBUTING.md`**

Open `CONTRIBUTING.md`. Find an existing section heading on conventions or testing. Add a new section (or insert near other UI conventions) titled `## Tooltips`:

```markdown
## Tooltips

Every new interactive control (`Button`, `Menu`, `KnobView` call site,
`Toggle`, custom press-able view, etc.) MUST attach a `.tooltip(...)`
modifier with a brief, mac-HIG-style description.

- Use `.tooltip(...)`, NOT `.help(...)` -- the custom modifier honours
  the user's `Preferences.tooltipsEnabled` toggle.
- Style: terse, ~50-80 chars typical, 120 max. Format: "What it does
  (units / range hint)". Include the keyboard shortcut for toolbar
  items, e.g. `"Save preset (⌘S)"`.
- Engine knobs get their tooltip automatically from the engine's
  `paramHelp` dictionary -- when adding a new engine param, add an
  entry to `paramHelp` alongside `defaultParams`.

PR checklist:
- [ ] Every new interactive control has a `.tooltip(...)`.
- [ ] Every new engine param has a `paramHelp` entry.
```

- [ ] **Step 2: Add the "Tooltips" subsection to `docs/UI_GUIDELINES.md`**

Open `docs/UI_GUIDELINES.md`. Find a logical placement (near the "Native toolbar for transport" entry or any other recently-added subsection). Add:

```markdown
### Tooltips

Use `.tooltip(_:)` (defined in `Theme/Tooltip.swift`) on every
interactive control. The custom modifier honours
`Preferences.tooltipsEnabled` so a user who finds tooltips noisy can
disable them globally without losing accessibility for users who
don't.

Style: terse, ~50-80 chars, "what it does (units / range hint)"
format. For toolbar items include the keyboard shortcut. See
`CONTRIBUTING.md` for the PR checklist rule.

Engine knobs read their tooltip from `engine.paramHelp[paramKey]`,
plumbed automatically by `SoundEditor`. New engines populate
`paramHelp` alongside `defaultParams`. FX-panel and Dynamics-panel
knobs use inline `help:` arguments at the `KnobView(...)` call site
since they aren't engine-bound.
```

- [ ] **Step 3: Update `TODO.md`**

Open `TODO.md`. Add a "Done" entry at the **top** of the "## Done (post-v0.6)" section (immediately after the section heading):

```markdown
- [x] **Tooltips coverage** -- ~220 tooltips across toolbar, FX/Dynamics panels, rhythm-mode pickers, every engine knob, track pill, and palette swatches. New `.tooltip(_:)` modifier (`Theme/Tooltip.swift`) wraps `.help(...)` and honours a `Preferences.tooltipsEnabled` toggle (Accessibility tab). Engine knobs read their help text from a new `SynthEngine.paramHelp` dict mined from `docs/engines/SYNTH_ENGINES.md`. `CONTRIBUTING.md` codifies a mandatory tooltip rule for all interactive controls + a `paramHelp` rule for new engine params. Spec: `docs/plans/2026-05-03-tooltips-design.md`. (2026-05-03)
```

- [ ] **Step 4: Verify the docs render cleanly**

```bash
head -10 TODO.md
grep -A 18 "Tooltips" docs/UI_GUIDELINES.md
grep -A 18 "## Tooltips" CONTRIBUTING.md
```

Expected: TODO bullet sits at the top of "## Done (post-v0.6)"; UI_GUIDELINES section reads cleanly; CONTRIBUTING section reads cleanly.

- [ ] **Step 5: Run the test suite as a final regression check**

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 6: Commit**

```bash
git commit -am "$(cat <<'EOF'
docs: tooltip coverage rule in CONTRIBUTING + UI guidelines + TODO done

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done

After Task 8 you'll have:

- `Theme/Tooltip.swift` — new `.tooltip(_:)` modifier honouring `Preferences.tooltipsEnabled`.
- `Preferences.tooltipsEnabled` — UserDefaults-backed toggle, default true, surfaced in the Accessibility tab.
- `SynthEngine.paramHelp` — protocol field with a default-empty extension.
- All 13 engines populated with `paramHelp` dictionaries (~150 entries).
- `KnobView.help` parameter; `SoundEditor` plumbs `engine.paramHelp[key]` automatically.
- ~70 inline tooltips across `TransportToolbar`, `FXPanel`, `DynamicsPanel`, `EditorPanel`, `TrackRow`, `TrackColorPalette`, etc.
- 6 existing `.help(...)` call sites migrated to `.tooltip(...)`.
- `CONTRIBUTING.md` codifies the rule for future contributors.
- `UI_GUIDELINES.md` cross-references the rule.
- All 338 existing tests still passing — no behaviour change, pure UI surface addition.
