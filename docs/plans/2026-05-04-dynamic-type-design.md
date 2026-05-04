# Dynamic Type Support -- Design

**Date:** 2026-05-04
**Target version:** v0.7

## Goal

Make every textual element in GroovyBox scale with macOS's Dynamic Type
setting. Migrate the 89 numeric `Font.mono(_:weight:)` call sites onto
Apple's 11 semantic text styles via a new `Font.mono(_:Font.TextStyle, weight:)`
overload. Apply `@ScaledMetric` to padding values that should grow with
the text. Accept the visual size growth at default Dynamic Type (knob
labels at 11pt -> 16pt, etc.) -- the dense DAW look gives way to a more
accessible, "mac-native" presentation. Fill in the typography and
spacing sections of `docs/UI_GUIDELINES.md` that have been waiting on
this work.

## Non-goals

- **In-app font-scale multiplier.** The deferred Preferences bullet for
  a multiplier (`Font.mono` * 0.85 / 1.0 / 1.15 / 1.3) stays deferred.
  v0.7 ships OS Dynamic Type only. If accessibility testing later shows
  OS Dynamic Type isn't enough on its own, the multiplier becomes a
  v0.8 follow-up.
- **Step grid / mini-step lane / cursor scaling.** Fixed-pitch geometry
  by design -- 16-step rows must stay aligned, cell sizes stay at raw
  CGFloat values.
- **`KnobView` slot width / circle scaling.** The 56 pt circle stays
  56 pt. Only the knob's label text scales.
- **Localization-aware typography** (vertical scripts etc.). English /
  Latin only.
- **Custom font face.** We stay on `.monospaced` system design.
- **Migrating raw `.font(.system(...))` call sites.** A handful of
  views use raw `Font.system(...)` for SF Symbol-adjacent text. They're
  non-monospaced and out of scope for this typography pass; they
  already inherit Dynamic Type if they use a TextStyle, and tuning them
  is independent.

## Architecture

### `Font.mono(_:Font.TextStyle, weight:)` -- the new entry point

```swift
extension Font {
    /// Monospaced font tied to one of Apple's 11 semantic text styles.
    /// Auto-scales with the system Dynamic Type setting. New code uses
    /// this overload; the numeric overload below is deprecated and
    /// kept only for incremental migration.
    static func mono(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .monospaced).weight(weight)
    }

    @available(*, deprecated, message: "Use mono(_:Font.TextStyle, weight:) for Dynamic Type support")
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
```

The `@available(*, deprecated, ...)` annotation on the numeric overload
produces compiler warnings during the migration. Once every call site
is moved, the numeric overload can be deleted in a follow-up commit.

### Migration map (raw -> Apple text style)

| Old raw size | Count | New tier | Apple default size |
|---|---|---|---|
| 8 pt | 1 | `.caption2` | 11 pt |
| 9 pt | 5 | `.caption` | 12 pt |
| 10 pt | 10 | `.footnote` | 13 pt |
| **11 pt** | **32** | `.callout` | 16 pt |
| 12 pt | 6 | `.body` | 17 pt |
| 13 pt | 16 | `.subheadline` | 15 pt |
| 14 pt | 11 | `.headline` | 17 pt |
| 15 pt | 1 | `.title3` | 20 pt |
| 16 pt | 4 | `.title3` | 20 pt |
| 18 pt | 1 | `.title2` | 22 pt |

(Total: 87. The remaining 2 from the audit's 89 are dynamic / template
calls that don't fit a fixed slot; they get migrated case-by-case.)

### Accepted ordering inversion

Apple's `.subheadline` (15 pt default) is smaller than `.callout` (16
pt default). Our 13 pt -> `.subheadline` and 11 pt -> `.callout`
mapping inverts the relative size of those two tiers (a 13 pt label
is now visually smaller than an 11 pt label by 1 pt at default). Apple's
text styles are semantic, not strictly ordered by size, and the 1 pt
delta is rarely noticeable. We accept the inversion rather than collapse
12 pt and 13 pt onto the same `.body` tier.

### Visual outcome at default Dynamic Type

The dense DAW look gives way to a "mac-native" feel. Examples:

- Knob labels: 11 pt -> 16 pt (~+45 %).
- Track display name: 14 pt -> 17 pt.
- BPM big number: 16 pt -> 20 pt.
- Knob value readout: 9 pt -> 12 pt.

Users who prefer the original tight density can tune Dynamic Type
smaller via System Settings -> Display -> Text Size.

### Spacing -- `@ScaledMetric` per call site

For padding / spacing values logically tied to text size, declare a
`@ScaledMetric` property in the consuming View:

```swift
struct FXSectionRow: View {
    @ScaledMetric private var horizontalPadding: CGFloat = 16
    @ScaledMetric private var verticalPadding: CGFloat = 6

    var body: some View {
        // ... existing chrome ...
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
    }
}
```

`@ScaledMetric` reads `dynamicTypeSize` from the environment and
applies the matching scale factor. macOS 14+ supports it natively.

**Don't migrate all padding** -- the step-grid's 4 pt spacing stays
raw because the grid geometry is fixed-pitch. Only views whose padding
visually wraps text get `@ScaledMetric`:

- Section title pills (FILTER / CRUSH / etc. in FXPanel)
- Knob row vertical padding
- Pulldown label padding (rhythm / engine pulldowns)
- Track-row pill padding
- TransportToolbar items (the toolbar takes care of itself, but custom
  views inside it -- BPMControl, MeterView -- have their own padding)

### Fixed-pitch surfaces (do NOT scale)

Document explicitly in `UI_GUIDELINES.md`:

- **Step grid cells** -- 16-step row geometry must stay aligned. Cell
  size, `MultiStepCell` border widths, beat-emphasis spacing all stay
  raw CGFloat.
- **Mini step lane** -- same reason.
- **Sequencer cursor** -- sized to a step cell.
- **`KnobView.slotWidth: CGFloat = 64`** -- knobs themselves are fixed;
  only their LABEL text scales. The 56 pt circle stays 56 pt.
- **`MeterView` widths** -- 3 pt / 6 pt / 8 pt bar widths are fixed
  geometry, not text-tied.

### Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Theme/Typography.swift` | Add `Font.mono(_:Font.TextStyle, weight:)` overload. Mark numeric overload `@available(*, deprecated, ...)`. Update file-level doc comment. |
| 26 files containing `.mono(N)` calls (every view + ContentView + ExportView) | Migrate every numeric `.mono(N, weight:)` to `.mono(.X, weight:)` per the table. |
| Selected views with text-tied padding | Add `@ScaledMetric` for the relevant padding values. Surveyed in the implementation plan. |
| `docs/UI_GUIDELINES.md` | Fill in "Typography" section: 11-tier mapping table + the deprecated-numeric note. Fill in "Spacing" section: `@ScaledMetric` rule + the fixed-pitch surfaces list. |
| `TODO.md` | Mark Dynamic Type bullet done. Mark the UI guidelines typography / spacing sub-bullet done. |

### Tests

No new tests. SwiftUI font rendering is presentational; the existing
338 tests cover behaviour, not visual sizing. Manual verification
during smoke-test:

- Open the app at default Dynamic Type, verify nothing clips.
- Open System Settings -> Display -> Text Size, slide to medium /
  larger, return to the app, verify text grows proportionally and
  layout doesn't break.
- Toggle a few different sizes including the largest accessibility
  size; confirm the editor remains usable (some clipping at
  extra-large sizes is acceptable).

### Migration strategy

1. Add the new `mono(_:Font.TextStyle, weight:)` overload + deprecate
   the numeric overload.
2. Mechanical migration of all 87+ numeric call sites in a single
   pass. Each becomes a one-token edit (`.mono(11, weight: .semibold)`
   -> `.mono(.callout, weight: .semibold)`).
3. Add `@ScaledMetric` to the surveyed padding sites.
4. Verify build clean (no remaining deprecation warnings).
5. Delete the numeric overload entirely; build now fails for any
   missed call site.

The deprecation warning step lets us catch missed call sites without
breaking the build mid-migration.

## Out of scope (recap)

- In-app font-scale multiplier slider in Preferences.
- Scaling the fixed-pitch step grid / mini lane / cursor / knob circles
  / meter bars.
- Localization.
- Tests for visual sizing (manual verify only).
- Migrating raw `Font.system(...)` call sites that aren't `.mono(...)`.
