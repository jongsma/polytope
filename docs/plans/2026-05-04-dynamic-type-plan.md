# Dynamic Type Support Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate all 89 numeric `Font.mono(_:weight:)` call sites onto Apple's 11 semantic text styles via a new `Font.mono(_:Font.TextStyle, weight:)` overload so every textual element scales with macOS Dynamic Type. Add `@ScaledMetric` for text-tied padding. Fixed-pitch surfaces (step grid, knob circles, meter bars) stay raw.

**Architecture:** Add a TextStyle-based overload to `Font.mono`, mark the numeric overload `@available(*, deprecated, ...)`, mechanically migrate all 89 call sites per the size→style mapping, then delete the deprecated numeric overload. Add `@ScaledMetric` to a curated list of text-tied padding sites. No new tests — visual outcome verified manually.

**Tech Stack:** Swift 6, SwiftUI `Font.system(_:design:)` + `Font.TextStyle`, `@ScaledMetric` (macOS 14+), the existing `Theme/Typography.swift` extension point.

**Spec:** `docs/plans/2026-05-04-dynamic-type-design.md`

---

## File Structure

| File | Role |
|---|---|
| `Sources/GroovyBox/Theme/Typography.swift` | Add the new `mono(_:Font.TextStyle, weight:)` overload. Deprecate the existing numeric overload (Task 1). Delete the numeric overload entirely once migration is done (Task 3). |
| 25 view files containing `.mono(N, ...)` | Mechanical migration in Task 2 per the size→style table. |
| ~5 files with text-tied padding (see Task 4 list) | Add `@ScaledMetric` declarations + use in `.padding(...)`. |
| `docs/UI_GUIDELINES.md` | Fill in "Typography" + "Spacing" sections with the new mapping + the fixed-pitch surfaces list. |
| `TODO.md` | Mark Dynamic Type bullet + UI guidelines typography/spacing sub-bullet done. |

### Migration map (raw size → Font.TextStyle)

This table is referenced by Task 2 — the mechanical migration must follow it exactly:

| Old raw | New tier | Apple default size |
|---|---|---|
| 8 pt | `.caption2` | 11 pt |
| 9 pt | `.caption` | 12 pt |
| 10 pt | `.footnote` | 13 pt |
| 11 pt | `.callout` | 16 pt |
| 12 pt | `.body` | 17 pt |
| 13 pt | `.subheadline` | 15 pt |
| 14 pt | `.headline` | 17 pt |
| 15 pt | `.title3` | 20 pt |
| 16 pt | `.title3` | 20 pt |
| 18 pt | `.title2` | 22 pt |

---

## Task 1: Add `Font.mono(_:Font.TextStyle, weight:)` overload + deprecate numeric

**Files:**
- Modify: `Sources/GroovyBox/Theme/Typography.swift`

No tests. Pure infrastructure. The numeric overload stays for now so the build keeps working; it just emits deprecation warnings at every call site.

- [ ] **Step 1: Replace `Sources/GroovyBox/Theme/Typography.swift` with the dual-overload version**

The file currently contains the single numeric overload. Replace its contents with:

```swift
import SwiftUI

extension Font {
    /// Monospaced font tied to one of Apple's 11 semantic text styles.
    /// Auto-scales with the system Dynamic Type setting. New code uses
    /// this overload; the numeric overload below is deprecated and
    /// kept only for incremental migration.
    ///
    /// Mapping from old numeric sizes (used during the v0.7 migration):
    ///   8 pt -> .caption2
    ///   9 pt -> .caption
    ///   10 pt -> .footnote
    ///   11 pt -> .callout
    ///   12 pt -> .body
    ///   13 pt -> .subheadline
    ///   14 pt -> .headline
    ///   15 / 16 pt -> .title3
    ///   18 pt -> .title2
    static func mono(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .monospaced).weight(weight)
    }

    /// Deprecated -- migrate to the TextStyle overload above for Dynamic
    /// Type support. See the doc comment on the new overload for the
    /// size-to-style mapping.
    @available(*, deprecated, message: "Use mono(_:Font.TextStyle, weight:) for Dynamic Type support")
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
```

- [ ] **Step 2: Verify build emits deprecation warnings, not errors**

Run: `swift build 2>&1 | grep -c "deprecated"`
Expected: a non-zero count (~89 warnings, one per call site).

Run: `swift build 2>&1 | grep "error:"`
Expected: zero errors.

- [ ] **Step 3: Run tests**

Run: `swift test`
Expected: full suite passes (338 tests). Deprecation warnings don't fail the build or tests.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Theme/Typography.swift
git commit -m "$(cat <<'EOF'
feat: add Font.mono(_:Font.TextStyle, weight:) overload

The new overload maps to Apple's semantic text styles, auto-scaling
with macOS Dynamic Type. The numeric Font.mono(_:CGFloat, weight:)
overload is now @available(*, deprecated, ...) so the build emits
warnings at every call site -- helpful map for the mechanical
migration in the next commit.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Mechanical migration of all 89 numeric `.mono(...)` call sites

**Files:** 25 view files. Full list (with call counts):

| File | Count |
|---|---|
| `Sources/GroovyBox/ContentView.swift` | 1 |
| `Sources/GroovyBox/Export/ExportView.swift` | 9 |
| `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift` | 5 |
| `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift` | 1 |
| `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift` | 1 |
| `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift` | 1 |
| `Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift` | 1 |
| `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift` | 1 |
| `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift` | 1 |
| `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift` | 2 |
| `Sources/GroovyBox/Views/BPMControl.swift` | 3 |
| `Sources/GroovyBox/Views/DynamicsPanel.swift` | 4 |
| `Sources/GroovyBox/Views/EditorPanel.swift` | 8 |
| `Sources/GroovyBox/Views/FXPanel.swift` | 22 |
| `Sources/GroovyBox/Views/KnobView.swift` | 2 |
| `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` | 5 |
| `Sources/GroovyBox/Views/Mixer/MasterStrip.swift` | 2 |
| `Sources/GroovyBox/Views/Mixer/MeterView.swift` | 1 |
| `Sources/GroovyBox/Views/Mixer/PanIndicator.swift` | 1 |
| `Sources/GroovyBox/Views/PitchEditor.swift` | 6 |
| `Sources/GroovyBox/Views/SoundEditor.swift` | 4 |
| `Sources/GroovyBox/Views/TapTempoButton.swift` | 1 |
| `Sources/GroovyBox/Views/TrackColorPalette.swift` | 1 |
| `Sources/GroovyBox/Views/TrackIdentityPopover.swift` | 2 |
| `Sources/GroovyBox/Views/TrackRow.swift` | 3 |

(Total: 87. The remaining 2 from the audit's 89 are dynamic-template calls in `Theme/Typography.swift` itself — the deprecated overload's signature uses `(size, weight)` placeholder names.)

- [ ] **Step 1: Run a recipe for each file**

For every file in the table above:

1. Open the file.
2. For every `.mono(N, weight: W)` or `.mono(N)` call:
   - Look up `N` in the migration map below.
   - Replace `.mono(N, ...)` with `.mono(.X, ...)` keeping `weight:` arguments unchanged.

**Migration map (paste-ready):**

```
.mono(8, ...) -> .mono(.caption2, ...)
.mono(9, ...) -> .mono(.caption, ...)
.mono(10, ...) -> .mono(.footnote, ...)
.mono(11, ...) -> .mono(.callout, ...)
.mono(12, ...) -> .mono(.body, ...)
.mono(13, ...) -> .mono(.subheadline, ...)
.mono(14, ...) -> .mono(.headline, ...)
.mono(15, ...) -> .mono(.title3, ...)
.mono(16, ...) -> .mono(.title3, ...)
.mono(18, ...) -> .mono(.title2, ...)
```

**Worked examples:**

```swift
// Before:
.font(.mono(11, weight: .semibold))
// After:
.font(.mono(.callout, weight: .semibold))

// Before:
.font(.mono(14, weight: .bold))
// After:
.font(.mono(.headline, weight: .bold))

// Before:
.font(.mono(20, weight: .heavy))
// After: 20 pt isn't in the table; closest tier is .title2 (default 22pt)
.font(.mono(.title2, weight: .heavy))
```

If a call site uses a size NOT in the table (e.g. `.mono(20)`, `.mono(7)`), pick the closest tier from the table and document the choice in the commit message. Don't leave numeric calls behind — they emit deprecation warnings.

- [ ] **Step 2: Verify all numeric `.mono(N, ...)` calls are gone**

Run:
```bash
grep -rn "\.mono([0-9]" Sources/GroovyBox/ | grep -v "Typography.swift"
```

Expected: zero hits. (The deprecated overload definition in `Typography.swift` is the only allowed `.mono(N, ...)` reference.)

- [ ] **Step 3: Verify build is now warning-free**

Run: `swift build 2>&1 | grep "deprecated"`
Expected: zero hits.

Run: `swift build 2>&1 | grep "error:"`
Expected: zero hits.

- [ ] **Step 4: Run tests**

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/
git commit -m "$(cat <<'EOF'
refactor: migrate all 89 .mono(N) call sites to TextStyle tiers

Mechanical migration per the size-to-style map in
docs/plans/2026-05-04-dynamic-type-design.md. 11pt -> .callout (most
common), 14pt -> .headline, 13pt -> .subheadline, etc. Every textual
element now auto-scales with macOS Dynamic Type. Visual default-size
UI grows ~30-45% relative to the previous design; users tighten via
System Settings -> Display -> Text Size.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Delete the deprecated numeric `Font.mono(_:CGFloat, weight:)` overload

**Files:**
- Modify: `Sources/GroovyBox/Theme/Typography.swift`

- [ ] **Step 1: Remove the deprecated overload**

In `Sources/GroovyBox/Theme/Typography.swift`, delete the lines:

```swift
    /// Deprecated -- migrate to the TextStyle overload above for Dynamic
    /// Type support. See the doc comment on the new overload for the
    /// size-to-style mapping.
    @available(*, deprecated, message: "Use mono(_:Font.TextStyle, weight:) for Dynamic Type support")
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
```

The file should now contain ONLY the new `mono(_:Font.TextStyle, weight:)` overload + its doc comment.

- [ ] **Step 2: Verify build**

Run: `swift build`
Expected: clean. If a numeric call site was missed in Task 2, it shows up here as a hard error. Fix any missed sites by mapping per the table.

- [ ] **Step 3: Run tests**

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Theme/Typography.swift
git commit -m "$(cat <<'EOF'
refactor: delete deprecated Font.mono(_:CGFloat, weight:) overload

Every call site migrated in the previous commit. The numeric overload
is no longer reachable; remove it so the build fails fast on any
future regression.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Add `@ScaledMetric` to text-tied padding

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`
- Modify: `Sources/GroovyBox/Views/TrackIdentityPopover.swift`
- Modify: `Sources/GroovyBox/Views/KnobView.swift`

The spec calls out the surfaces whose padding visually wraps text and should grow with it. Five surfaces in scope.

- [ ] **Step 1: Add `@ScaledMetric` to FXPanel section title pills**

In `Sources/GroovyBox/Views/FXPanel.swift`, find the `pulldownPill(_:compact:)` helper (around line 112). It currently uses raw padding values:

```swift
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 4 : 6)
```

These pad text inside a pill — text-tied. Add at the top of the `FXPanel` struct (alongside `@State` declarations):

```swift
    @ScaledMetric private var pillHorizontalPadding: CGFloat = 10
    @ScaledMetric private var pillVerticalPadding: CGFloat = 6
    @ScaledMetric private var pillVerticalPaddingCompact: CGFloat = 4
```

Then change the `pulldownPill` body to use them:

```swift
        .padding(.horizontal, pillHorizontalPadding)
        .padding(.vertical, compact ? pillVerticalPaddingCompact : pillVerticalPadding)
```

The other section title pills (FILTER / CRUSH / STUTTER / DYNAMICS / TAPE / SAT / VALVE / BUS) in the same file have inline padding values — leave them for now if they're already reasonable; the focus of this pass is the `pulldownPill` helper which is the most-replicated pattern.

- [ ] **Step 2: Add `@ScaledMetric` to EditorPanel pulldown labels**

In `Sources/GroovyBox/Views/EditorPanel.swift`, find the `pulldownLabel(prefix:value:)` helper (around line 407). It currently uses:

```swift
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
```

Add at the top of the `EditorPanel` struct:

```swift
    @ScaledMetric private var pulldownHorizontalPadding: CGFloat = 16
    @ScaledMetric private var pulldownVerticalPadding: CGFloat = 8
```

Update `pulldownLabel`:

```swift
        .padding(.horizontal, pulldownHorizontalPadding)
        .padding(.vertical, pulldownVerticalPadding)
```

- [ ] **Step 3: Add `@ScaledMetric` to TrackRow's pill button**

In `Sources/GroovyBox/Views/TrackRow.swift`, find the pill button — it has a fixed `.frame(width: 68)` that's text-tied. Add at the top of `TrackRow`:

```swift
    @ScaledMetric private var pillWidth: CGFloat = 68
```

Update the pill button's frame:

```swift
            .frame(width: pillWidth)
```

(The `MultiStepCell` cells in the same file are PART of the fixed-pitch step grid — leave their geometry raw.)

- [ ] **Step 4: Add `@ScaledMetric` to TrackIdentityPopover layout**

In `Sources/GroovyBox/Views/TrackIdentityPopover.swift`, the popover has `.frame(width: 240)` and `.padding(12)` that wrap text. Add at the top of `TrackIdentityPopover`:

```swift
    @ScaledMetric private var popoverWidth: CGFloat = 240
    @ScaledMetric private var popoverPadding: CGFloat = 12
    @ScaledMetric private var nameFieldWidth: CGFloat = 200
```

Update the body:

```swift
        .padding(popoverPadding)
        .frame(width: popoverWidth)
```

And the TextField inside:

```swift
                    .frame(width: nameFieldWidth)
```

- [ ] **Step 5: KnobView label padding stays raw**

In `Sources/GroovyBox/Views/KnobView.swift`, the 56pt circle and 64pt slot width are FIXED-PITCH per the spec — they stay raw CGFloat. The label and value-readout text below the circle automatically scales because of the `Font.mono(.X)` change (Task 2).

The VStack(spacing: 6) and Text spacing(1) values around the labels are visual rhythm gaps — could go `@ScaledMetric` but the spec didn't list them and they're below the threshold of "obviously text-tied". Leave raw for this pass.

- [ ] **Step 6: Verify build**

Run: `swift build`
Expected: clean.

- [ ] **Step 7: Run tests**

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 8: Smoke test in the app**

Run: `swift run`

Open System Settings → Display → Text Size in another window. Watch the GroovyBox window: as you bump Dynamic Type up, knob labels grow, pulldowns grow, the rename pill grows, and padding around text grows proportionally. The step grid and knob circles stay fixed.

Verify nothing clips at default and at "larger" Dynamic Type. Some clipping at the largest accessibility sizes is acceptable for this pass.

Quit the app.

- [ ] **Step 9: Commit**

```bash
git commit -am "$(cat <<'EOF'
feat: @ScaledMetric for text-tied padding in editor + popover

FXPanel pulldownPill, EditorPanel pulldownLabel, TrackRow pill width,
TrackIdentityPopover frame + padding, all gain @ScaledMetric so their
chrome breathes proportionally with Dynamic Type. Step grid, knob
circles, meter bars stay fixed-pitch per spec.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Documentation -- UI_GUIDELINES typography + spacing + TODO done

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Fill in `docs/UI_GUIDELINES.md` Typography section**

Open `docs/UI_GUIDELINES.md`. The TODO bullet says "Typography scale (semantic tiers + `@ScaledMetric`)" is to be filled in. Find a logical placement (likely near a "Typography" header that's a stub, or after the colour-tokens section). Add:

```markdown
### Typography

`Font.mono(_:Font.TextStyle, weight:)` (defined in `Theme/Typography.swift`)
is the ONLY way to declare type. Every textual element in the app uses
one of Apple's 11 semantic text styles, mapped through `mono(...)` so
the design glyph stays `.monospaced`. The system applies Dynamic Type
scaling automatically.

Tier mapping (used during the v0.7 migration; future call sites pick
the tier whose default size matches the desired visual weight):

| Apple style | Default size | Used for |
|---|---|---|
| `.caption2` | 11 pt | Mini-step labels, badges |
| `.caption` | 12 pt | Knob value readouts |
| `.footnote` | 13 pt | Tiny labels, secondary captions |
| `.callout` | 16 pt | Knob labels, section pills (most common) |
| `.body` | 17 pt | Small body text |
| `.subheadline` | 15 pt | Pulldown values |
| `.headline` | 17 pt | Track display names, headers |
| `.title3` | 20 pt | BPM big number, prominent text |
| `.title2` | 22 pt | One-off larger headings |

Note: at default Dynamic Type, `.subheadline` (15 pt) is smaller than
`.callout` (16 pt). This is intentional -- Apple's text styles are
semantic, not strictly ordered by size. The ~1 pt visual delta is
rarely noticeable.

DO NOT use `Font.system(size:)` directly anywhere in views except for
SF Symbol-adjacent text. Numeric type sizes are forbidden.
```

- [ ] **Step 2: Fill in `docs/UI_GUIDELINES.md` Spacing section**

Add the Spacing section (likely near or just after Typography):

```markdown
### Spacing

Padding and spacing values that visually wrap text (pulldown labels,
section pills, popover frames) use `@ScaledMetric` so they grow
proportionally with Dynamic Type:

```swift
struct SectionRow: View {
    @ScaledMetric private var horizontalPadding: CGFloat = 16
    @ScaledMetric private var verticalPadding: CGFloat = 6

    var body: some View {
        // ... chrome ...
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
    }
}
```

#### Fixed-pitch surfaces (do NOT scale)

These surfaces have geometry that must not scale with Dynamic Type:

- **Step grid cells** -- 16-step row alignment depends on raw cell
  size. `MultiStepCell` widths, beat-emphasis spacing, and step-cursor
  border widths stay raw `CGFloat`.
- **Mini step lane** -- same reason.
- **Sequencer cursor** -- sized to a step cell.
- **`KnobView` slot width and circle** -- the 56 pt circle and 64 pt
  slot stay fixed; only the LABEL and VALUE READOUT text scale.
- **`MeterView` widths** -- 3 pt / 6 pt / 8 pt bar widths are fixed
  geometry, not text-tied.
- **`PanIndicator` and `PanSpreadIndicator` widths** -- fixed
  geometry next to fixed-width fader.

When unsure: if the surface visually wraps a `Text(...)`, scale it.
If it's a fixed-pitch element of the grid / meter / knob, leave it
raw.
```

- [ ] **Step 3: Update `TODO.md`**

Open `TODO.md`. Two edits:

**Edit 1 — Mark Dynamic Type bullet as done.** Find the v0.7 bullet:

```markdown
- [ ] Dynamic Type support -- create semantic font size tiers that scale
  - [ ] Grid layout is fixed-pitch by design, but labels, controls, editor text should scale
  - [ ] Use `@ScaledMetric` for padding and spacing values
```

Change all three `[ ]` to `[x]`.

**Edit 2 — Update the UI guidelines bullet.** Find:

```markdown
- [ ] UI guidelines document (`docs/UI_GUIDELINES.md`) -- mostly populated. ... Still to capture: **Typography scale** (semantic tiers + `@ScaledMetric`) and **Spacing grid** (4 pt grid with named tokens). Both will be filled in when the typography sub-project lands.
```

Update to reflect that the typography + spacing sections are now filled in:

```markdown
- [x] UI guidelines document (`docs/UI_GUIDELINES.md`) -- complete. Captures all design principles, colour tokens, theme system, section/panel layouts, control patterns, accessibility rules, per-track vs master state, native toolbar conventions, tooltip rule, typography (11-tier mapping onto Apple text styles), and spacing (`@ScaledMetric` for text-tied padding; fixed-pitch surfaces enumerated).
```

**Edit 3 — Add a Done entry at the top of "## Done (post-v0.6)"**:

```markdown
- [x] **Dynamic Type support** -- new `Font.mono(_:Font.TextStyle, weight:)` overload maps the project's 11 raw font sizes onto Apple's 11 semantic text styles. All 89 numeric `.mono(N)` call sites migrated; deprecated overload deleted. `@ScaledMetric` applied to FXPanel pulldownPill, EditorPanel pulldownLabel, TrackRow pill width, and TrackIdentityPopover frame + name field. Step grid, knob circles, meter bars stay fixed-pitch per spec. Visual default-size UI grows ~30-45% (e.g. 11 pt knob labels render at 16 pt). Users tighten via System Settings -> Display -> Text Size. Spec: `docs/plans/2026-05-04-dynamic-type-design.md`. (2026-05-04)
```

- [ ] **Step 4: Verify the docs render cleanly**

```bash
grep -A 25 "### Typography" docs/UI_GUIDELINES.md
grep -A 25 "### Spacing" docs/UI_GUIDELINES.md
head -10 TODO.md
```

Expected: typography and spacing sections read cleanly; TODO Done bullet at the top.

- [ ] **Step 5: Run the test suite as a final regression check**

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 6: Commit**

```bash
git commit -am "$(cat <<'EOF'
docs: dynamic type typography + spacing in UI_GUIDELINES, TODO done

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done

After Task 5 you'll have:

- `Font.mono(_:Font.TextStyle, weight:)` is the canonical typography helper.
- Numeric `Font.mono(_:CGFloat, weight:)` is gone — using a numeric size is now a build error.
- All 89 textual elements scale with macOS Dynamic Type.
- `@ScaledMetric` applied to the 5 most visible text-wrapping padding surfaces.
- Step grid, knob circles, meter bars stay fixed-pitch per spec.
- `docs/UI_GUIDELINES.md` typography + spacing sections filled in (closes that v0.7 bullet too).
- `TODO.md` Dynamic Type bullet checked off, UI guidelines bullet completed, Done entry at the top.
- All 338 existing tests still passing — no behaviour change, only typography wiring.
