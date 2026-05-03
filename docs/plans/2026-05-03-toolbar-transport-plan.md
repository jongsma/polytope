# Native Toolbar for Transport Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move every transport / file / session control from the in-body `TransportBar` HStack into a native macOS `.toolbar` attached to the main window. Adopt system chrome where SwiftUI has equivalents; keep custom views only for `BPMControl`, `TapTempoButton`, and `MeterView`.

**Architecture:** New `struct TransportToolbar: ToolbarContent` containing two `ToolbarItemGroup`s — `.navigation` (Open / Save / Export) and `.primaryAction` (Mixer / GRV / TAP / BPM / Volume+meter / Play). `ContentView` swaps its in-body `TransportBar(...)` for a `.toolbar { TransportToolbar(...) }` modifier on the root view. The 48 pt circular Play button and the `GROOVY.SWIFT` text logo are deleted; a tinted system-sized Play button preserves the bass-green colour identity.

**Tech Stack:** Swift 6, SwiftUI `ToolbarContent` / `ToolbarItemGroup`, SF Symbols, `.tint`, `.keyboardShortcut`.

**Spec:** `docs/plans/2026-05-03-toolbar-transport-design.md`

---

## File Structure

| File | Role |
|---|---|
| `Sources/GroovyBox/Views/TransportToolbar.swift` | **New.** `struct TransportToolbar: ToolbarContent` with all transport / file / session items as `ToolbarItem`s in two groups. |
| `Sources/GroovyBox/ContentView.swift` | Replace the `TransportBar(...)` instantiation in the body with `.toolbar { TransportToolbar(...) }` on the root view. The body's outer `VStack(spacing: 0)` no longer starts with the transport row. |
| `Sources/GroovyBox/Views/TransportBar.swift` | **Delete.** Replaced by the toolbar. |
| `docs/UI_GUIDELINES.md` | Add a one-paragraph entry on the native-toolbar idiom adoption. |
| `TODO.md` | Mark "Use `.toolbar` for transport controls" as done. Drop the now-deferred "Sidebar approach for tracks" bullet (we agreed earlier to leave that to v1.0's NavigationSplitView for iPad). Add a new TODO entry for "Commission a real logo design" (the text logo is gone; a proper logo is a separate creative task). |

---

## Task 1: Create `TransportToolbar.swift`

**Files:**
- Create: `Sources/GroovyBox/Views/TransportToolbar.swift`

No tests — pure UI, the underlying API (`patternView`, `engine`, master volume binding) is already covered by existing tests.

- [ ] **Step 1: Create the new file**

Create `Sources/GroovyBox/Views/TransportToolbar.swift`:

```swift
import SwiftUI

/// Native macOS toolbar containing every transport / file / session
/// control. Attached to the root window via `.toolbar { TransportToolbar(...) }`
/// in `ContentView`. Replaces the in-body `TransportBar` HStack as part
/// of the v0.7 "drop custom chrome" direction.
///
/// Native chrome where SwiftUI has equivalents (Button + SF Symbols,
/// Slider, Menu); custom views remain for BPMControl, TapTempoButton,
/// and MeterView, which have no good native equivalents.
struct TransportToolbar: ToolbarContent {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?

    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { onOpen?() } label: {
                Label("Open", systemImage: "folder")
            }
            .keyboardShortcut("o", modifiers: .command)

            Button { onSave?() } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .keyboardShortcut("s", modifiers: .command)

            Button { onExport?() } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .keyboardShortcut("e", modifiers: .command)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button { openWindow(id: "mixer") } label: {
                Label("Mixer", systemImage: "slider.vertical.3")
            }
            .accessibilityLabel("Open mixer")

            Menu {
                ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) { groove in
                    Button(groove) { patternView.setGroove(groove) }
                }
            } label: {
                Label(patternView.groove, systemImage: "music.note")
            }

            TapTempoButton(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            BPMControl(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            HStack(spacing: 6) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")
                MeterView(style: .stereo(
                    leftCurrentDb: engine.meterUiState.masterLeft.currentDb,
                    leftPeakHoldDb: engine.meterUiState.masterLeft.peakHoldDb,
                    rightCurrentDb: engine.meterUiState.masterRight.currentDb,
                    rightPeakHoldDb: engine.meterUiState.masterRight.peakHoldDb
                ))
                .frame(width: 8, height: 18)
            }

            Button(action: onPlayToggle) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
            }
            .tint(isPlaying ? theme.destructive : theme.bass)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
        }
    }
}
```

- [ ] **Step 2: Verify build**

Run: `swift build`
Expected: clean. `TransportToolbar` compiles standalone — no call site uses it yet, but the type is well-formed (`ToolbarContent` protocol satisfied).

- [ ] **Step 3: Run tests as a regression check**

Run: `swift test`
Expected: full suite passes (338 tests). The new file adds no new tests; existing tests cover the underlying `PatternView` / `SequencerEngine` API.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/TransportToolbar.swift
git commit -m "$(cat <<'EOF'
feat: TransportToolbar -- native macOS toolbar transport

ToolbarContent struct with two groups: .navigation (Open / Save /
Export with SF Symbols + Cmd+O/S/E) and .primaryAction (Mixer / GRV
menu / TapTempoButton / BPMControl / Volume+Slider+MeterView / Play
tinted theme.bass with Space shortcut). Custom views (BPMControl,
TapTempoButton, MeterView) hosted inside ToolbarItems where no
native equivalent fits. Not yet wired into ContentView -- that's
Task 2.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Wire toolbar into `ContentView` and delete `TransportBar.swift`

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`
- Delete: `Sources/GroovyBox/Views/TransportBar.swift`

- [ ] **Step 1: Replace the `TransportBar(...)` instantiation with the toolbar modifier**

Open `Sources/GroovyBox/ContentView.swift`. Find the existing `TransportBar(...)` block (around line 21):

```swift
            if engine.isReady {
                VStack(spacing: 0) {
                    TransportBar(
                        patternView: engine.patternView,
                        engine: engine,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() },
                        masterVolume: Binding(
                            get: { engine.masterVolume },
                            set: { engine.masterVolume = $0 }
                        ),
                        onSave: { savePreset() },
                        onOpen: { openPreset() },
                        onExport: { showExport = true }
                    )
                    .zIndex(1)

                    SequencerGrid(
                        // ... existing ...
                    )
                    // ... rest of body ...
                }
                // ... existing modifiers on the VStack ...
            }
```

Delete the `TransportBar(...)` block plus the `.zIndex(1)` modifier on it. The `VStack(spacing: 0)` body now starts directly at `SequencerGrid`. Then add a `.toolbar { TransportToolbar(...) }` modifier to the VStack (or to whatever modifier chain wraps it) — match argument list to TransportToolbar's signature:

```swift
            if engine.isReady {
                VStack(spacing: 0) {
                    SequencerGrid(
                        // ... existing ...
                    )
                    // ... rest of body ...
                }
                // ... existing modifiers on the VStack ...
                .toolbar {
                    TransportToolbar(
                        patternView: engine.patternView,
                        engine: engine,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() },
                        masterVolume: Binding(
                            get: { engine.masterVolume },
                            set: { engine.masterVolume = $0 }
                        ),
                        onSave: { savePreset() },
                        onOpen: { openPreset() },
                        onExport: { showExport = true }
                    )
                }
            }
```

The `.toolbar { ... }` modifier on a SwiftUI view inside a `WindowGroup` automatically attaches to the window's native `NSToolbar`. No additional configuration is needed in `GroovyBoxApp.swift`.

- [ ] **Step 2: Delete `TransportBar.swift`**

```bash
git rm Sources/GroovyBox/Views/TransportBar.swift
```

- [ ] **Step 3: Verify zero remaining references to `TransportBar`**

```bash
grep -rn "TransportBar" Sources/ Tests/
```

Expected: zero hits. The standalone view is gone; the new `TransportToolbar` lives in its own file with a different name.

- [ ] **Step 4: Verify build**

Run: `swift build`
Expected: clean.

- [ ] **Step 5: Run the test suite as a regression check**

Run: `swift test`
Expected: full suite passes (338 tests).

- [ ] **Step 6: Smoke-test in the app**

Run: `swift run`

Then in the running app:
1. Confirm there is **no transport row** at the top of the window content. The window content is just the sequencer grid + editor. The native macOS title bar at the top should now have a row of toolbar items: Open / Save / Export on the left, then a gap (window title), then Mixer / GRV / TAP / BPM / Volume+slider+meter / Play on the right.
2. Press **Space** — Play button toggles to Stop, the audio starts. Press Space again — stops.
3. Press **Cmd+S** — Save preset dialog opens. Cancel.
4. Press **Cmd+O** — Open preset dialog opens. Cancel.
5. Press **Cmd+E** — Export panel opens. Close.
6. Click the **Mixer** toolbar button — mixer window opens.
7. Click the **GRV** menu — pick a different groove style. Confirm it applies.
8. Click **TAP** four times to set a BPM. Confirm BPM matches the tap rate (verify via the BPM toolbar item).
9. Drag the **BPM** value up/down. Confirm it changes.
10. Drag the **Volume** slider. Confirm master output level changes (master meter reflects).
11. Resize the window narrower until items collapse. Confirm SwiftUI auto-collapses overflow into a "..." menu.
12. Switch the active theme via Preferences (`Cmd+,`). Confirm the toolbar Play button tint follows the theme's `bass` accent.

Quit the app.

- [ ] **Step 7: Commit**

```bash
git commit -am "$(cat <<'EOF'
feat: wire native TransportToolbar into ContentView

Delete the in-body TransportBar HStack and attach TransportToolbar
to the root view via .toolbar. The window content is now just the
sequencer grid + editor -- gains ~50 pt of vertical space. Native
macOS NSToolbar handles chrome, hover state, and overflow collapse
automatically. The 48 pt circular Play button is replaced by a
system-sized button tinted theme.bass; the GROOVY.SWIFT text logo
is gone.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

(Use `commit -am` so both the ContentView.swift modification and the TransportBar.swift deletion are staged in one commit.)

---

## Task 3: Documentation updates

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Add a "Native toolbar for transport" subsection to `docs/UI_GUIDELINES.md`**

Open `docs/UI_GUIDELINES.md`. Find a logical placement — near "Per-track custom colours" or "Always-visible meters" if those exist; otherwise append at the end of the file before any final examples appendix. Add this subsection:

```markdown
### Native toolbar for transport

The window's native macOS toolbar (`.toolbar { TransportToolbar(...) }`
in `ContentView`) hosts every transport / file / session control:
Open / Save / Export, Mixer, groove menu, tap-tempo, BPM, volume +
master meter, and Play. Use `Button + Label(systemImage:)` with SF
Symbols where SwiftUI has a native equivalent; reserve custom views
for controls without one (`BPMControl` for drag-to-edit numeric,
`TapTempoButton` for the active-tap pulse animation, `MeterView` for
the peak meter).

The Play button is tinted via `.tint(theme.bass)` (or
`theme.destructive` when playing) to preserve the bass-green colour
identity inside the system-styled toolbar. Do not re-introduce custom
chrome (liquid-glass pills, fixed-size circles, etc.) on toolbar items
-- the whole point of moving here is to let the OS render its own
chrome.

When adding a new persistent global control, default to a `ToolbarItem`
inside `TransportToolbar` rather than a new in-body row.
```

- [ ] **Step 2: Update `TODO.md`**

Open `TODO.md`. Make three edits:

**Edit 1 — mark the toolbar bullet done.** Find the v0.7 sub-bullet `- [ ] Use \`.toolbar\` for transport controls (play, BPM, volume) in the window toolbar` (under the "Native UI refresh" item). Change `[ ]` → `[x]`.

**Edit 2 — drop the sidebar bullet.** Find the v0.7 bullet `- [ ] Sidebar approach for tracks -- consider a sidebar with track list instead of inline buttons`. Delete that entire single-line bullet. (We agreed earlier this is out of scope for v0.7; v1.0's NavigationSplitView for iPad covers the use case.)

**Edit 3 — add real-logo entry.** Add a new bullet under the v0.7 list (or v0.8 if v0.7 feels packed):

```markdown
- [ ] Real logo design -- the `GROOVY.SWIFT` text logo was deleted in the toolbar migration. Commission a proper wordmark / icon from a designer. Decision points for then: where it goes (toolbar leading, app icon, splash) and whether the colour follows `theme.accent` or has its own palette identity.
```

Then add a "Done" entry at the **top** of the "## Done (post-v0.6)" section:

```markdown
- [x] **Native toolbar for transport** -- moved every transport / file / session control out of the in-body `TransportBar` HStack and into a native macOS `.toolbar` (`TransportToolbar` ToolbarContent struct). Native chrome via SF Symbol Buttons / Slider / Menu where SwiftUI has equivalents; custom views (`BPMControl`, `TapTempoButton`, `MeterView`) hosted inside ToolbarItems where no native equivalent fits. Play button shrunk from 48 pt circle to system-sized button tinted `theme.bass` (or `theme.destructive` when playing). `GROOVY.SWIFT` text logo deleted; real-logo design tracked separately. Spec: `docs/plans/2026-05-03-toolbar-transport-design.md`. (2026-05-03)
```

- [ ] **Step 3: Verify the docs render cleanly**

```bash
head -10 TODO.md
grep -A 14 "Native toolbar for transport" docs/UI_GUIDELINES.md
```

Expected: TODO bullet sits at the top of "## Done (post-v0.6)"; UI_GUIDELINES section reads cleanly with no broken markdown.

- [ ] **Step 4: Run the test suite as a final regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 5: Commit**

```bash
git commit -am "$(cat <<'EOF'
docs: native-toolbar transport landed; sidebar dropped; real-logo TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done

After Task 3 you'll have:

- `Sources/GroovyBox/Views/TransportToolbar.swift` — the new `ToolbarContent` struct.
- `Sources/GroovyBox/Views/TransportBar.swift` — gone.
- `Sources/GroovyBox/ContentView.swift` — the body is just the sequencer grid + editor; transport lives in the native window toolbar via `.toolbar { TransportToolbar(...) }`.
- 48 pt circular Play button → system-sized tinted Play button.
- `GROOVY.SWIFT` text logo → gone.
- All keyboard shortcuts, drag behaviours, and meter readouts unchanged.
- Docs in sync; sidebar TODO retired; real-logo TODO added.
- All 338 tests still passing.
