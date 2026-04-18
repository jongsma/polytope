# Tape Knob UI Fixes -- Design Spec

Follow-up to the TapeMachine DSP finetune. Two UI-only issues remain after the DSP fixes:

1. **SAT A and SAT K feel ineffective** -- the audible range of each parameter is in the lower portion of the value range, but the knobs use linear mapping, so the default position sits right on the "knee" between audible and near-flat.
2. **SPEED knob is missing from the UI** -- the engine supports `tape_speed` (0=7.5 ips, 1=15 ips, 2=30 ips) which changes wow/flutter rates and head-bump center frequency, but no `KnobView` exposes it.

## Evidence

Measured output RMS with a 440 Hz sine at 0.3 peak through the full tape chain at default params:

| sat_a | RMS (dB) | sat_k | RMS (dB) |
|-------|----------|-------|----------|
| 0.1   | -17.0    | 0.1   | -12.9    |
| 0.3   | -22.9    | 0.5   | -19.9    |
| 0.5   | -25.8 (default) | 1.2 | -25.8 (default) |
| 0.8   | -27.9    | 2.5   | -28.7    |
| 2.0   | -29.6    | 5.0   | -29.6    |

Both parameters vary ~13 dB from low end to default, then flatten to ~4 dB variance from default to high end. On a linear knob, half the travel lands in the flat zone.

## Goal

Make SAT A, SAT K, and SPEED feel responsive across their full knob travel without changing DSP behaviour or preset format.

## Non-goals

- No DSP changes.
- No changes to `TapeMachine.defaultParams` values.
- No changes to `paramRanges`.
- No preset migration.

## Changes

All in `Sources/GroovyBox/Views/FXPanel.swift`.

### Change 1 -- Curve on SAT A and SAT K knobs

`KnobView` already accepts a `curve:` parameter. `curve > 1` gives more knob resolution at the low end of the value, which is exactly where SAT A and SAT K have their audible range. Use `curve: 2.0` on both.

Lines 914-915 currently:

```swift
KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: GroovyTheme.accent)
KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: GroovyTheme.accent)
```

Become:

```swift
KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: GroovyTheme.accent, curve: 2.0)
KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: GroovyTheme.accent, curve: 2.0)
```

Effect: with `curve: 2.0`, knob position 50 % maps to value 0.575 for SAT A (in the audible zone, was 1.05 -- in the flat zone). Same shift for SAT K.

### Change 2 -- Add SPEED knob to the TAPE section

The state variable `tapeSpeed` already exists at `FXPanel.swift:61-63`-adjacent block, and `pushAnalogState` already pushes it (line 869). The TAPE state observer at line 1209 also already watches it. The only missing piece is the UI knob itself.

Insert a `SPEED` knob in the tape `HStack` at `FXPanel.swift:913-921`. It is a discrete 3-value selector (0, 1, 2). Add it between `DRIVE` and `SAT A` so the most-used controls stay leftmost:

```swift
HStack(spacing: 12) {
    KnobView(label: "DRIVE", value: $tapeDrive, range: 0.5...4, color: GroovyTheme.accent)
    KnobView(label: "SPEED", value: $tapeSpeed, range: 0...2, color: GroovyTheme.accent)
    KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: GroovyTheme.accent, curve: 2.0)
    KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: GroovyTheme.accent, curve: 2.0)
    KnobView(label: "HEAD", value: $tapeHeadBump, range: 0...8, color: GroovyTheme.accent)
    KnobView(label: "WOW", value: $tapeWow, range: 0...0.02, color: GroovyTheme.accent)
    KnobView(label: "FLUT", value: $tapeFlutter, range: 0...0.01, color: GroovyTheme.accent)
    KnobView(label: "NOISE", value: $tapeNoise, range: 0...0.05, color: GroovyTheme.accent)
    KnobView(label: "MIX", value: $tapeMix, range: 0...1, color: GroovyTheme.accent)
}
```

The engine already handles integer coercion (`speed = max(0, min(2, Int(params["tape_speed"] ?? 1)))`), so a continuous `Double` value from the knob bouncing between e.g. 0.7 and 1.3 will always resolve to 1 (15 ips) on the DSP side. No knob-side snapping needed.

## Testing

- **Manual audio check** (only reliable way to validate perceived responsiveness):
  1. Enable tape, sweep SAT A from min to max. Audible change spread across the full knob travel, not bunched at one end.
  2. Sweep SAT K similarly.
  3. Sweep SPEED from 0 to 2. Audible change in wow/flutter speed and head-bump low-mid character (60 Hz at preset 0, 120 Hz at 1, 240 Hz at 2).
- **Automated:** no new tests needed -- this is pure UI binding. The existing `tapeKnobAudible` test already covers the drive-sweep audibility claim; SAT A / SAT K don't need a parallel test because the DSP hasn't changed.

## Risks

- **Visual: 9 knobs in the TAPE row may crowd** on smaller windows. The other master-bus effect rows have 5-8 knobs; 9 is the new max. If spacing is visibly tight, the `HStack(spacing: 12)` could drop to `10` or the row could wrap to two lines. Acceptable to decide on by eye after the change lands.
- **curve: 2.0 is a guess** -- if SAT A still feels unresponsive at the top of the knob, bumping to `curve: 3.0` concentrates even more travel in the audible zone. Try 2.0 first.
