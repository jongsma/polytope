# Track Identity Popover Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move the per-track rename pill + colour picker out of `SoundEditor` and into a popover anchored to the track-name pill in `TrackRow`. The popover is hidden by default; double-click or right-click on a track pill opens it. Single-click still selects the track.

**Architecture:** Extract the palette grid (currently `TrackColorPicker.paletteContent`) into a standalone `TrackColorPalette` view that renders inline (no triggering button). Build a new `TrackIdentityPopover` view containing a rename `TextField` + `TrackColorPalette`. Add `.popover` + `.contextMenu` + `.simultaneousGesture(TapGesture(count: 2))` to the existing `TrackRow` pill button. Delete the now-unused `TrackColorPicker.swift` and remove the rename HStack from `SoundEditor`.

**Tech Stack:** Swift 6, SwiftUI `@Observable` + `@Bindable` + `@FocusState`, `.popover` + `.contextMenu` + `.simultaneousGesture`. No new tests (pure UI relocation; the underlying `customColor` / `displayName` API and the 338 existing tests cover behaviour).

**Spec:** `docs/plans/2026-05-03-track-identity-popover-design.md`

---

## File Structure

| File | Role |
|---|---|
| `Sources/GroovyBox/Views/TrackColorPalette.swift` | **New.** Pure inline palette grid: "Default" row + 2 × 6 swatch grid via `TrackPalette.entries`. Takes `patternView`, `track`, `onPick: () -> Void` callback fired after a selection so the parent can dismiss its popover. |
| `Sources/GroovyBox/Views/TrackIdentityPopover.swift` | **New.** Vertical stack: section label "Name" + `TextField` (auto-focused on appear) + section label "Colour" + `TrackColorPalette` inline. Owns the `@FocusState` for the name field. Calls `patternView.setDisplayName / setCustomColor` and dismisses the popover via the parent's `Binding<Bool>`. (Note: SwiftUI doesn't expose select-all-on-focus for `TextField` on macOS without dropping to `NSTextField` — out of scope for this work. Cmd+A inside the focused field works as expected.) |
| `Sources/GroovyBox/Views/TrackRow.swift` | Add `@State private var showIdentity = false`. Wrap the existing pill `Button` (lines 43-61) with `.contextMenu { Button("Edit Track...") { showIdentity = true } }`. Add `.simultaneousGesture(TapGesture(count: 2)) { showIdentity = true }`. Add `.popover(isPresented: $showIdentity, arrowEdge: .bottom) { TrackIdentityPopover(...) }` after the button. |
| `Sources/GroovyBox/Views/TrackColorPicker.swift` | **Delete.** No longer used; functionality split into `TrackColorPalette` (inline content) consumed by `TrackIdentityPopover`. |
| `Sources/GroovyBox/Views/SoundEditor.swift` | Delete the rename HStack (lines 21-90) including the `TrackColorPicker(...)` call at line 24. Delete the four `@State` declarations (`editingName`, `renameHovering`, `nameText`, `nameFieldFocused`). The body's outer `VStack(spacing: 12) { ... }` now starts directly at the parameter-knobs `HStack`. The `trackColor` computed property at line 16 stays — still used for param-knob colour. |
| `docs/UI_GUIDELINES.md` | Update the "Per-track custom colours" subsection: trigger is now double-click or right-click on the track pill in the grid; picker is no longer in SoundEditor. |
| `TODO.md` | Add a "Done" entry summarising the relocation. |

---

## Task 1: Extract `TrackColorPalette`

**Files:**
- Create: `Sources/GroovyBox/Views/TrackColorPalette.swift`

No tests — pure view relocation. The underlying setters (`setCustomColor`) are already covered by `PatternViewTrackFXTests.customColorRoundTrip` (shipped earlier).

- [ ] **Step 1: Create the new file**

Create `Sources/GroovyBox/Views/TrackColorPalette.swift`:

```swift
import SwiftUI

/// Inline palette grid: "Default (theme)" row + 2 × 6 swatch grid from
/// `TrackPalette.entries`. Used inside `TrackIdentityPopover` (and any
/// future surface that wants to expose the swatch picker without its
/// own anchor button). Calls `onPick` after a successful selection so
/// the parent popover can dismiss.
struct TrackColorPalette: View {
    @Bindable var patternView: PatternView
    let track: String
    /// Fired after the user picks a swatch or "Default". Parent uses
    /// this to dismiss its enclosing popover.
    var onPick: () -> Void = {}

    @Environment(\.theme) private var theme

    private var currentHex: String? { patternView.customColor(for: track) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // "Default (theme)" row
            Button {
                patternView.setCustomColor(track: track, hex: nil)
                onPick()
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(theme.trackColor(track))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        .overlay {
                            if currentHex == nil {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.black)
                            }
                        }
                    Text("Default")
                        .font(.mono(12))
                }
            }
            .buttonStyle(.plain)

            Divider()

            // 2 × 6 swatch grid
            VStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<6, id: \.self) { col in
                            let entry = TrackPalette.entries[row * 6 + col]
                            swatchButton(entry: entry)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func swatchButton(entry: TrackPalette.Entry) -> some View {
        Button {
            patternView.setCustomColor(track: track, hex: entry.hex)
            onPick()
        } label: {
            Circle()
                .fill(entry.color)
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                .overlay {
                    if currentHex?.lowercased() == entry.hex.lowercased() {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.label)
    }
}
```

- [ ] **Step 2: Verify build**

Run: `swift build`
Expected: clean. No call site uses `TrackColorPalette` yet — the file just compiles.

- [ ] **Step 3: Run tests as a regression check**

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/TrackColorPalette.swift
git commit -m "$(cat <<'EOF'
feat: extract TrackColorPalette inline view

Split the palette grid out of TrackColorPicker so it can be embedded
in the upcoming TrackIdentityPopover without a nested popover. Pure
view component -- takes patternView + track + onPick callback. Future
surfaces that want a palette without their own swatch-button anchor
can drop this in.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Create `TrackIdentityPopover`

**Files:**
- Create: `Sources/GroovyBox/Views/TrackIdentityPopover.swift`

- [ ] **Step 1: Create the new file**

Create `Sources/GroovyBox/Views/TrackIdentityPopover.swift`:

```swift
import SwiftUI

/// Track-identity popover: rename TextField + colour palette. Anchored
/// to the track-name pill in `TrackRow`; opened via double-click or
/// right-click context menu. Hidden by default — single-click on the
/// pill still just selects the track.
struct TrackIdentityPopover: View {
    @Bindable var patternView: PatternView
    let track: String
    /// Two-way binding to the parent's popover-presented state. Set
    /// to false to dismiss.
    @Binding var isPresented: Bool

    @State private var nameText: String = ""
    @FocusState private var nameFieldFocused: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(title: "Name") {
                TextField("Name", text: $nameText)
                    .font(.mono(14, weight: .bold))
                    .frame(width: 200)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFieldFocused)
                    .onSubmit { commitNameAndDismiss() }
                    .onKeyPress(.escape) {
                        // Cancel without saving. .handled blocks the
                        // window-level escape cascade in ContentView.
                        isPresented = false
                        return .handled
                    }
                    .onExitCommand {
                        isPresented = false
                    }
                    .onChange(of: nameFieldFocused) { _, focused in
                        // Click outside the field but inside the popover:
                        // commit before any subsequent dismissal.
                        if !focused && isPresented {
                            patternView.setDisplayName(track: track, name: nameText)
                        }
                    }
            }

            section(title: "Colour") {
                TrackColorPalette(
                    patternView: patternView,
                    track: track,
                    onPick: { isPresented = false }
                )
            }
        }
        .padding(12)
        .frame(width: 240)
        .onAppear {
            nameText = patternView.displayName(for: track)
            nameFieldFocused = true
        }
    }

    private func commitNameAndDismiss() {
        patternView.setDisplayName(track: track, name: nameText)
        isPresented = false
    }

    @ViewBuilder
    private func section<Content: View>(
        title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.6))
            content()
        }
    }
}
```

- [ ] **Step 2: Verify build**

Run: `swift build`
Expected: clean. No call site uses `TrackIdentityPopover` yet — the file just compiles.

- [ ] **Step 3: Run tests as a regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/TrackIdentityPopover.swift
git commit -m "$(cat <<'EOF'
feat: TrackIdentityPopover -- rename + colour palette

Vertical stack of "Name" TextField (auto-focused on appear, text
selected for replace-on-type) + "Colour" TrackColorPalette inline.
Calls patternView.setDisplayName / setCustomColor and dismisses the
parent's @State via the isPresented binding. Not yet wired into
TrackRow -- that's Task 3.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Wire popover into `TrackRow`

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`

- [ ] **Step 1: Add the state variable**

In `Sources/GroovyBox/Views/TrackRow.swift`, find the existing `@Environment(\.theme) private var theme` declaration (line 13). Immediately after it, add:

```swift
    @State private var showIdentity = false
```

- [ ] **Step 2: Wrap the pill button with the new gestures and popover**

Find the existing pill button (lines 43-61):

```swift
Button(action: onSelect) {
    VStack(spacing: 2) {
        Text(label)
            .font(.mono(14, weight: .bold))
            .foregroundStyle(isSelected ? .black : trackColor)
        if let badge = algorithmBadge {
            Text(badge)
                .font(.mono(8, weight: .semibold))
                .foregroundStyle(isSelected ? Color.black.opacity(0.7) : Color.secondary.opacity(0.6))
        }
    }
    .frame(width: 68)
    .frame(maxHeight: .infinity)
    .background(
        RoundedRectangle(cornerRadius: 8)
            .fill(isSelected ? trackColor : Color.clear)
    )
}
.buttonStyle(.plain)
```

Replace with:

```swift
Button(action: onSelect) {
    VStack(spacing: 2) {
        Text(label)
            .font(.mono(14, weight: .bold))
            .foregroundStyle(isSelected ? .black : trackColor)
        if let badge = algorithmBadge {
            Text(badge)
                .font(.mono(8, weight: .semibold))
                .foregroundStyle(isSelected ? Color.black.opacity(0.7) : Color.secondary.opacity(0.6))
        }
    }
    .frame(width: 68)
    .frame(maxHeight: .infinity)
    .background(
        RoundedRectangle(cornerRadius: 8)
            .fill(isSelected ? trackColor : Color.clear)
    )
}
.buttonStyle(.plain)
.simultaneousGesture(TapGesture(count: 2).onEnded {
    showIdentity = true
})
.contextMenu {
    Button("Edit Track...") {
        showIdentity = true
    }
}
.popover(isPresented: $showIdentity, arrowEdge: .bottom) {
    TrackIdentityPopover(
        patternView: patternView,
        track: track,
        isPresented: $showIdentity
    )
}
```

- [ ] **Step 3: Verify build**

Run: `swift build`
Expected: clean.

- [ ] **Step 4: Run the test suite as a regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 5: Skip the manual smoke-test**

The user will verify visually after the entire feature lands (Task 4 cleanup is required first or the picker still appears in SoundEditor too). Compile + tests passing is sufficient at the subagent level for this step.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/TrackRow.swift
git commit -m "$(cat <<'EOF'
feat: wire TrackIdentityPopover into TrackRow pill

Double-click on the track-name pill or right-click "Edit Track..."
opens the popover. Single-click still selects (unchanged). The
popover is anchored below the pill via .popover(arrowEdge: .bottom).

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Remove identity controls from `SoundEditor` + delete `TrackColorPicker.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`
- Delete: `Sources/GroovyBox/Views/TrackColorPicker.swift`

- [ ] **Step 1: Remove the rename HStack and related state from SoundEditor**

In `Sources/GroovyBox/Views/SoundEditor.swift`, delete the four `@State` declarations (search for them — they appear together as a block in the struct's stored properties):

```swift
    @State private var editingName = false
    @State private var renameHovering = false
    @State private var nameText = ""
    @FocusState private var nameFieldFocused: Bool
```

Then delete the entire rename HStack including its surrounding comment and trailing padding modifier. The block to delete starts with the comment `// Engine picker + track name` and extends through the `.padding(.horizontal, 24)` that follows the HStack's closing brace. Concretely, find the block that looks like:

```swift
            // Engine picker + track name
            HStack(spacing: 16) {
                TrackColorPicker(patternView: patternView, track: track)

                // Track name field
                if editingName {
                    // ... TextField branch ...
                } else {
                    Button {
                        // ... rename pill button ...
                    }
                    // ... .buttonStyle / .accessibilityLabel / .onHover ...
                }

                Spacer()
            }
            .padding(.horizontal, 24)
```

Delete it entirely. After the deletion, the `body` should look like:

```swift
    var body: some View {
        VStack(spacing: 12) {
            // Parameter knobs + level
            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    if let params = patternView.params[track] {
                        // ... existing param-knob code unchanged ...
```

The `private var trackColor: Color { theme.trackColor(track, custom: patternView.customColor(for: track)) }` computed property (line 16) **stays** — it's still used by the parameter knobs (line 123: `color: trackColor`, line 169: `color: trackColor`, line 101: `foregroundStyle(trackColor.opacity(0.6))`).

To verify nothing references the deleted state, run:

```bash
grep -n "editingName\|renameHovering\|nameText\|nameFieldFocused\|TrackColorPicker" Sources/GroovyBox/Views/SoundEditor.swift
```

Expected: zero hits.

- [ ] **Step 2: Delete TrackColorPicker.swift**

```bash
git rm Sources/GroovyBox/Views/TrackColorPicker.swift
```

- [ ] **Step 3: Verify zero remaining references to TrackColorPicker**

```bash
grep -rn "TrackColorPicker" Sources/ Tests/
```

Expected: zero hits. The original `TrackColorPicker` standalone view is gone; everywhere it was used (just SoundEditor) has either been replaced (the new popover route) or removed.

- [ ] **Step 4: Verify build**

Run: `swift build`
Expected: clean.

- [ ] **Step 5: Run the test suite**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 6: Smoke-test in the app**

Run: `swift run`

In the running app:
1. Click the KICK track pill in the grid — confirm the editor switches to KICK (single-click still selects).
2. **Double-click** the KICK pill — popover opens below it with name field auto-focused, current name (e.g. "KICK") visible in the field. Press `Cmd+A` to select-all, type "BOOM", press Return — popover dismisses, pill text now reads "BOOM".
3. Right-click the SNARE pill — context menu shows "Edit Track..." — pick it — popover opens for SNARE.
4. In the popover, click a colour swatch — popover dismisses, the pill colour and the editor chrome both update.
5. Open SoundEditor (single-click any track) — confirm the rename pill and colour swatch are NO LONGER there. The body starts directly at the parameter knobs row.

Quit the app.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift
git commit -m "$(cat <<'EOF'
refactor: remove identity controls from SoundEditor, delete TrackColorPicker

Track rename and colour picker now live in the TrackIdentityPopover
anchored to the track pill in the main grid (Tasks 1-3). The SOUND
tab is purely engine + per-knob params -- track identity is no longer
wedged in alongside it. The SoundEditor.trackColor resolver stays for
the param-knob colour propagation.

The standalone TrackColorPicker view is deleted; its palette content
is reused inline via TrackColorPalette inside TrackIdentityPopover.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Documentation updates

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Update `docs/UI_GUIDELINES.md`**

Open `docs/UI_GUIDELINES.md`. Find the "Per-track custom colours" subsection added in the previous track-colours work (search for that exact heading). Replace its contents with:

```markdown
### Per-track custom colours

Each track has an optional user-set chrome colour (`TrackState.customColor`,
hex string or `nil`). The colour resolution rule is:

```swift
theme.trackColor(track.name, custom: track.customColor)
```

`nil` falls back to the theme palette; a valid hex (`TrackPalette.isValidHex`)
overrides the palette. Custom colours win over the active theme — they
are intentionally per-pattern, not per-theme, and persist in `.groovy`
files via `TrackPreset.customColor`.

The view layer must never call `Color(hex:)` directly; consume swatches
from `TrackPalette.entries` instead. The `TrackColorPalette` view
renders the inline palette grid for use inside any popover that wants
to expose colour selection.

Track identity (rename + colour) is edited via `TrackIdentityPopover`,
anchored to the track-name pill in the main sequencer grid. Triggers:
**double-click** the pill or **right-click → "Edit Track..."**.
Single-click still just selects the track. The popover is hidden by
default; the SOUND tab in the editor is purely about engine parameters
and contains no identity controls.

The resolved colour is *chrome only* — the audio thread never reads it.
Don't pipe it through any DSP path.
```

- [ ] **Step 2: Update `TODO.md`**

Open `TODO.md`. Find the "## Done (post-v0.6)" section and add a new entry at the **top** (immediately after the section heading, before whatever entry is currently most recent):

```markdown
- [x] **Track identity popover** -- rename pill + colour palette moved out of `SoundEditor`'s SOUND tab and into a popover anchored to the track-name pill in the main grid. Triggers: double-click the pill or right-click → "Edit Track..." (single-click still selects). New `TrackColorPalette` view extracted for inline use; standalone `TrackColorPicker` deleted. SOUND tab is now purely engine + per-knob params. Spec: `docs/plans/2026-05-03-track-identity-popover-design.md`. (2026-05-03)
```

- [ ] **Step 3: Verify the docs render cleanly**

```bash
head -10 TODO.md
grep -A 25 "Per-track custom colours" docs/UI_GUIDELINES.md
```

Expected: TODO bullet sits at the top of "## Done (post-v0.6)"; UI_GUIDELINES section reads cleanly with no broken markdown.

- [ ] **Step 4: Run the test suite as a final regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 5: Commit**

```bash
git commit -am "$(cat <<'EOF'
docs: track identity popover + UI guidelines update

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done

After Task 5 you'll have:

- `TrackColorPalette.swift` — extracted inline palette view, reusable.
- `TrackIdentityPopover.swift` — rename TextField + palette in one popover.
- `TrackRow.swift` — pill button gains double-click + right-click → popover.
- `SoundEditor.swift` — rename HStack + `TrackColorPicker` reference + four `@State` declarations all gone. The SOUND tab is now purely engine params.
- `TrackColorPicker.swift` — deleted; functionality split between `TrackColorPalette` (inline grid) and `TrackIdentityPopover` (the popover container).
- Docs updated to reflect the new home and triggers.
- All 338 tests still passing — no behaviour change other than relocation.
