# Control bar Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** regroup the main window's native toolbar into three zones (files / playing / windows and output) in the expanded toolbar style, with a two-row display (PATTERN / SONG, TAP, BPM, groove, song clock) and the 16 pattern pads as an 8 x 2 block in the centre; the pad strip above the grid goes; every control fits at the minimum window width, proven by a real-window test.

**Architecture:** `TransportToolbar` keeps being the window's `ToolbarContent`, now with three items: `.navigation` (files zone + status items), one `.principal` `ToolbarItem` holding an `HStack` (Record, Play, `ControlBarDisplay`, `PatternPadGrid`) and `.primaryAction` (MOD, Mixer, `MasterVolumeControl`). Narrow windows switch a `ControlBarMode` (computed in `ContentView` from its width with `onGeometryChange`, a pure function of the width, so only threshold crossings re-evaluate the toolbar): first the status items shrink to icons with a popover, then the volume slider collapses into the meter. A test harness hosts the real `TransportToolbar` in an `NSWindow` (expanded style) at a given width and reads `NSToolbar.items` / `visibleItems` and item frames, so overflow and clipping are measured, not estimated (spike 2026-12-07: this works in `swift test`, see Task 1).

**Tech Stack:** Swift 6, SwiftUI + AppKit (`NSToolbar` read-back in tests), Swift Testing, SwiftPM + xcodegen. No audio-thread or C++ change.

**Spec:** `docs/plans/2026-12-07-control-bar-design.md` (binding; read it all). UI rules: `docs/UI_GUIDELINES.md` "Native toolbar for transport", "Pattern pad strip", "Side panels".

## Global Constraints

- Native toolbar only: `.windowToolbarStyle(.expanded)` on the main `WindowGroup`; no hidden title bar, no custom window chrome. The Mixer and LFO Routing windows are untouched.
- Title row: `PatternView.windowTitle` unchanged (preset name, "Polytope" when none); no modified marker, no model change.
- Left: `PolytopeMark`, Open, Save, preset menu (icon only), Export, then the export status item and the recording notice. Centre: Record, Play, display, pads. Right: MOD, Mixer, master volume + meter.
- Pads: 8 x 2 (1-8 top, 9-16 below), 26 x 20 pt, spacing 3, number larger than `.caption`; states, clicks, context menu, accessibility, Edit-menu commands and shortcuts unchanged; no PATTERN label (container label "Patterns").
- No control changes what it does, its shortcut, its accessibility label or tooltip beyond the move. Space (Play) and T (TAP) keep the `isForwarding` gate. `BPMControl` keeps its `BPMEdit` behaviour (0.9.2 must not come back).
- At the minimum window width (`ControlBarLayout.minimumWindowWidth`, today 1080) every bar control shows in full: none in the overflow menu, none clipped, with and without both status items. Status items give way first (icon + popover), then the volume slider (meter only). The centre group never collapses. Raise the minimum width only if nothing else fits, as a ruling in the report.
- High-rate state stays in its own views: `MasterOutputMeter` (meter), `SongClock` (`songElapsedSamples`), `PatternPadGrid` (`playingPattern`). Neither `TransportToolbar.body` nor `ControlBarDisplay.body` nor `MasterVolumeControl.body` reads them.
- Colours and fonts from `docs/UI_GUIDELINES.md` tokens; `Font.mono` / `GroovyTheme.mono()`; filled pad text `.black`; no emojis; user-facing name Polytope.
- New or renamed source files: run `xcodegen generate` and commit `GroovyBox.xcodeproj`.
- Commits `feat:` / `test:` / `docs:` / `refactor:`, first line < 70 chars.

## Rulings made in this plan

- C1 Width guarantee is proven by `ControlBarHarness` (tests): a real `NSWindow` (`toolbarStyle = .expanded`, `isReleasedWhenClosed = false`) hosting a probe view with `.toolbar { TransportToolbar(...) }`, run loop spun until `toolbar.items` is non-empty and two successive frame reads 0.1 s apart agree (cap 3 s; a fixed 0.5 s spin is not enough on a loaded machine), then every `NSToolbar.items` entry with a view must be in `visibleItems` and its view's window frame must lie inside the window and be at least its `fittingSize`. Spike result: `visibleItems` drops overflowed items (4/4 at 1400, 3/4 at 900, 1/4 at 600 for a probe bar); without `isReleasedWhenClosed = false` the test process crashes (signal 11) at teardown; the test function must be synchronous (`RunLoop.run(until:)` is unavailable from async). Cost if wrong: if a CI host has no window server the suite needs a skip trait; local `swift test` works.
- C2 `ControlBarMode` is set by `ContentView` via `.onGeometryChange(for: ControlBarMode.self)` (already used in `OverflowRow`), mapping width to mode, so the toolbar re-evaluates only at threshold crossings. Thresholds are constants (`fullStatusMinWidth`, `volumeSliderMinWidth`) calibrated in Task 5 with the harness, each the smallest multiple of 20 at which the fuller mode passes the fit test with both status items in their widest form. Cost if wrong: thresholds a little conservative.
- C3 Status test seams: `ExportController.setPhaseForTesting(_:fraction:output:)` and `LiveRecorder.setPhaseForTesting(_:)` (internal, "tests only" doc comment, no timers). `TransportToolbar` gains `exportController: ExportController = .shared`, so tests never mutate the singleton. Cost if wrong: two small test-only methods in production types.
- C4 Status items' full forms get bounded widths: the export finished label `.frame(maxWidth: 220)` with `.truncationMode(.middle)` (today `fixedSize`, unbounded with a long folder name); the recording notice keeps `maxWidth: 260`. Compact forms (`compact: true`): export rendering / writing = small circular `ProgressView(value:)` (16 pt), finished = `checkmark.circle`; recording notice = `checkmark.circle` with a file, `exclamationmark.triangle` without. A click opens a popover with the full content (message, Cancel / Reveal in Finder / Show in Finder). Accessibility label = the full message (export: `ExportStatusItem.accessibilityLabel`), hint "Shows details". Cost if wrong: one more click at narrow widths.
- C5 Volume collapse (`MasterVolumeControl(collapsed: true)`): the speaker icon and slider hide; the meter becomes a borderless button whose click opens a popover with the 80 pt slider; the button carries "Master volume" label, the percent value and an adjustable action (+/- 5 %), so VoiceOver still sets it. Volume stays reachable in the Mixer's master fader too. Cost if wrong: one more click at narrow widths.
- C6 Display: `ControlBarDisplay`, fixed width (`ControlBarDisplay.width`, set in Task 3 so the widest row fits: SONG row 2) so PATTERN / SONG switches, BPM edits and the song clock never shift the centred group. Panel: `RoundedRectangle(cornerRadius: 6)` filled `Color.primary.opacity(0.07)`, 1 pt `Color.primary.opacity(0.12)` border, 6 pt horizontal / 3 pt vertical padding, rows 20 pt. Row 1: `SongModeSwitch` (`.controlSize(.small)`) + `TapTempoButton`. Row 2 PATTERN: `BPMControl(style: .display)` + `GrooveMenu(showsValue: true)` (borderless menu showing "Straight" etc.); SONG: `BPMControl(style: .display)` + `SongClock` + `GrooveMenu(showsValue: false)` (`music.note` icon only, value in tooltip and accessibility value). Cost if wrong: the groove is one icon in SONG.
- C7 `BPMControl` gains `style: BPMControl.Style = .standalone` (`.standalone` = today's glass pill; `.display` = no glass, no 14/10 padding, "BPM" in `.mono(.caption)` and the number in `.mono(.body, weight: .semibold)`); the edit model, focus handling, fixed number width and drag are shared, unchanged. Cost if wrong: none.
- C8 `RecordButton` keeps a fixed-width elapsed text (`.frame(width:)` for "0:00:00" in `.mono(.body)` digits), so starting a take does not widen the centre group. Cost if wrong: a little empty space after the icon under an hour.
- C9 Preset menu: icon-only `Menu` (`Label("Presets", systemImage: "square.stack.3d.up")`, the system shows "Presets" in the text toolbar modes; the menu indicator stays); accessibility label "Pattern presets", accessibility value `PresetMenuText.label(presetName:)` (unchanged), tooltip `PresetMenuText.tooltip`. `PresetMenuText.label` stays (tests, VoiceOver value). Cost if wrong: one icon to learn; the name is in the title row.
- C10 Toolbar display modes: the guarantee is for Icon Only (the default). A harness test also runs `.iconAndLabel` at the minimum width and requires the principal (centre) item visible and unclipped; if it fails, disable display-mode switching for the main toolbar (macOS 15+: `NSToolbar.allowsDisplayModeCustomization = false`; macOS 14: force `displayMode = .iconOnly`) through the existing `WindowAccessor` in `ContentView`, and say so in the report. Cost if wrong: users lose Icon and Text on this window.
- C11 No DRAFT entry exists in `ReleaseNotes.swift` (newest is the shipped 0.9.2 (8), and `ReleaseNotesTests` pins the newest entry to project.yml's build); the release-note line goes into the batch report, as Song mode's S16. If a DRAFT entry exists when Task 6 runs, add the line there instead.
- C12 File names: `PatternPadStrip.swift` -> `PatternPadGrid.swift` (`git mv`), struct `PatternPadStrip` -> `PatternPadGrid`; `PatternPad` and `PatternPadText` keep their names.

## Review Focus

- Long preset name: the title row truncates, the bar does not widen (Task 5 fit test with a 200-character `presetName`).
- Recording while both a finished export and the take's later notice are possible: the Record button with elapsed time must not push anything out (Task 5 fit test in `.recording` phase; C8).
- SONG mode at the minimum width: the display's widest row (BPM + clock + groove icon) fits and does not shift the pads (Task 5 fit test with `songMode` on; C6 fixed width).
- Text-field gate and BPM field: Space / T stay off while the BPM field (now inside the display) is edited; the display does not re-evaluate from the meter or clock (Task 5 observation tests; existing `shortcutsGate`).
- Icon and Text toolbar mode at the minimum width: the centre never goes to the overflow menu (Task 5 `centreStaysInIconAndLabelMode`, C10).

---

### Task 1: Toolbar measurement harness and baseline

**Files:**
- Create: `Tests/GroovyBoxTests/ControlBarHarness.swift`
- Create: `Tests/GroovyBoxTests/ControlBarFitTests.swift`
- Modify: `Sources/GroovyBox/Export/ExportController.swift` (test seam), `Sources/GroovyBox/Recording/LiveRecorder.swift` (test seam), `Sources/GroovyBox/Views/TransportToolbar.swift` (`exportController` parameter)
- Modify: `docs/plans/2026-12-07-control-bar-design.md` (append a "Measurements (Task 1)" section)

**Interfaces:**
- Produces:
  - `@MainActor enum ControlBarHarness { static func measure<V: View>(width: CGFloat, displayMode: NSToolbar.DisplayMode = .iconOnly, @ViewBuilder root: () -> V) -> ControlBarReport }`
  - `struct ControlBarReport { struct Item { let identifier: String; let frameInWindow: CGRect; let fitting: CGSize; let isVisible: Bool }; let windowWidth: CGFloat; let items: [Item]; var overflowed: [Item]; var clipped: [Item]; var summary: String }` (`items` = toolbar items with a view, spaces excluded; `clipped` = visible items whose frame leaves `0...windowWidth`, reaches below the toolbar into the content area (`frameInWindow.minY < window.contentLayoutRect.maxY - 0.5`, so a display or pad block taller than the bar row is caught), or is smaller than `fitting` by more than 0.5 pt in either dimension; `summary` one line per item for failure messages).
  - `static func toolbarProbe(engine: SequencerEngine, recorder: LiveRecorder, exportController: ExportController, mode: ControlBarMode = .full) -> some View` in the harness file: `Color.clear.frame(minWidth: 300, minHeight: 200).toolbar { TransportToolbar(...) }.navigationTitle(engine.patternView.windowTitle)`. (`mode` is added to the signature in Task 5; in Task 1 omit it.)
  - `ExportController.setPhaseForTesting(_ phase: Phase, fraction: Double = 0, output: OfflineRender.Output = .mix)`; `LiveRecorder.setPhaseForTesting(_ phase: Phase)`.
  - `TransportToolbar(... exportController: ExportController = .shared)`; the body reads `exportController` instead of `ExportController.shared`.
  - `ControlBarFitTests.recorder() -> LiveRecorder` (as `BPMControlTests.makeToolbar` builds it) and `ControlBarFitTests.bothStatusItems(_ export: ExportController, _ recorder: LiveRecorder)`: export `.rendering` with output `.stems` ("Exporting stems..."), recorder `.notice(TakeNotice(message: "Saved Polytope 2026-12-07 23-59-59.wav", fileURL: URL(fileURLWithPath: "/tmp/x.wav")))`.

- [ ] **Step 1: Write the harness and its self-check tests** in `ControlBarFitTests` (`@Suite("Control bar fit", .serialized) @MainActor`, synchronous test functions):
  - `harnessSeesOverflow`: a probe root with a 16-button `.principal` HStack (26 pt each), 6 `.navigation` buttons and a `.primaryAction` slider (the spike probe); `measure(width: 1400)` -> `overflowed.isEmpty && items.count >= 3`; `measure(width: 600)` -> `!overflowed.isEmpty`.
  - `harnessSeesClipping`: a `.principal` item with `.frame(width: 900)` content at `width: 700` -> `!(overflowed + clipped).isEmpty`.
  - `baselineToday` (no assertion beyond `items.count >= 3`): for widths 1080 and 1400, idle and with `bothStatusItems`, `print(report.summary)`.
- [ ] **Step 2: Add the two seams and the `exportController` parameter; run** `swift test --filter ControlBarFitTests`. Expected: `harnessSeesOverflow` and `harnessSeesClipping` PASS (if `harnessSeesClipping` cannot be made to detect the over-wide item, drop the `fittingSize` part of `clipped`, keep the in-window bounds check, and note it in the design's measurement section). `BPMControlTests` still PASS.
- [ ] **Step 3: Record the baseline.** Append to the design doc a "Measurements (Task 1, 2026-12-07)" section: per width and status state, which items overflowed or clipped, and each zone's item width from the summary. This is the "measure the real bar at 1080 with both status items" step the design asks for.
- [ ] **Step 4: Commit** `test: toolbar measurement harness and baseline`.

### Task 2: Status items compact form, volume control, layout mode

**Files:**
- Create: `Sources/GroovyBox/Views/ControlBarLayout.swift`
- Create: `Sources/GroovyBox/Views/MasterVolumeControl.swift`
- Modify: `Sources/GroovyBox/Views/ExportStatusItem.swift`, `Sources/GroovyBox/Views/RecordButton.swift` (`RecordingStatusItem`, and C8 fixed elapsed width), `Sources/GroovyBox/Views/TransportToolbar.swift` (use `MasterVolumeControl`; `MasterOutputMeter` stays)
- Create: `Tests/GroovyBoxTests/ControlBarLayoutTests.swift`
- Run `xcodegen generate`.

**Interfaces:**
- Produces:
  - `enum ControlBarMode: Equatable, CaseIterable, Sendable { case full, compactStatus, compact; var showsCompactStatus: Bool { self != .full }; var showsVolumeSlider: Bool { self != .compact } }`
  - `enum ControlBarLayout { static let minimumWindowWidth: CGFloat = 1080; static let fullStatusMinWidth: CGFloat; static let volumeSliderMinWidth: CGFloat; static func mode(forWidth width: CGFloat) -> ControlBarMode }` (placeholders 1400 / 1240 until Task 5 calibrates; `>= fullStatusMinWidth` -> `.full`, `>= volumeSliderMinWidth` -> `.compactStatus`, else `.compact`).
  - `ExportStatusItem(controller:compact: Bool = false)`, `RecordingStatusItem(recorder:compact: Bool = false)`; `static func compactSymbol(_ phase: ExportController.Phase) -> String?` (nil for `.rendering` / `.writing`, which show the circular progress; `"checkmark.circle"` for `.finished`; nil for `.idle`) and `RecordingStatusItem.compactSymbol(_ notice: LiveRecorder.TakeNotice) -> String` (C4).
  - `MasterVolumeControl(volume: Binding<Float>, meterUiState: MeterUiState, collapsed: Bool)`; `static func adjusted(_ volume: Float, increment: Bool) -> Float` (+/- 0.05, clamped 0...1); body never reads `meterUiState` itself (passes it to `MasterOutputMeter`).

- [ ] **Step 1: Write failing tests** in `ControlBarLayoutTests`:
  - `modeThresholds`: `volumeSliderMinWidth <= fullStatusMinWidth`; `mode(forWidth: fullStatusMinWidth) == .full`; `mode(forWidth: fullStatusMinWidth - 1) == .compactStatus` (when the two thresholds differ); `mode(forWidth: volumeSliderMinWidth) != .compact`; `mode(forWidth: volumeSliderMinWidth - 1) == .compact`; `mode(forWidth: 0) == .compact`.
  - `compactSymbols`: `ExportStatusItem.compactSymbol(.finished(reveal: URL(fileURLWithPath: "/tmp"), folderName: "x")) == "checkmark.circle"`, `compactSymbol(.rendering) == nil`; recording notice with file -> `"checkmark.circle"`, without -> `"exclamationmark.triangle"`.
  - `volumeSteps`: `adjusted(0.5, increment: true) == 0.55`, `adjusted(0.98, increment: true) == 1`, `adjusted(0.02, increment: false) == 0`.
  - `volumeControlIgnoresMeter`: the `BPMControlTests.meterWriteInvalidates` pattern (copy the helper into a shared `ObservationProbe` in `ControlBarLayoutTests.swift`: `static func invalidates(write: () -> Void, body: () -> Void) -> Bool`) on `MasterVolumeControl(...collapsed: false).body` and `(collapsed: true).body` -> false.
- [ ] **Step 2: Run** `swift test --filter ControlBarLayoutTests` -> FAIL (types missing).
- [ ] **Step 3: Implement** the types above, C4 compact forms with popovers, C5 collapsed volume, C8 fixed elapsed width; `TransportToolbar` uses `MasterVolumeControl(collapsed: false)` for now. Accessibility labels and tooltips of the full forms unchanged.
- [ ] **Step 4: Run** `swift test --filter "ControlBarLayoutTests|BPMControlTests|ExportUITests|ControlBarFitTests"` -> PASS.
- [ ] **Step 5: Commit** `feat: compact status items and collapsible volume`.

### Task 3: The display

**Files:**
- Create: `Sources/GroovyBox/Views/ControlBarDisplay.swift` (`ControlBarDisplay`, `GrooveMenu`)
- Modify: `Sources/GroovyBox/Views/BPMControl.swift` (C7 style), `Sources/GroovyBox/Views/TransportToolbar.swift` (move `SongModeSwitch`, `SongClock` into `ControlBarDisplay.swift`; remove the groove menu, TAP, BPM, switch and clock from the toolbar's primary group and put `ControlBarDisplay` there temporarily, before Record)
- Modify: `Tests/GroovyBoxTests/ControlBarLayoutTests.swift`
- Run `xcodegen generate`.

**Interfaces:**
- Consumes: `ObservationProbe.invalidates` (Task 2).
- Produces:
  - `struct ControlBarDisplay: View { static let width: CGFloat; let patternView: PatternView; let engine: SequencerEngine; let tapShortcut: KeyboardShortcut? }` (C6). BPM bindings route through `engine.setBPM` (keep the RESYNC-CRITICAL comment). Container: `.accessibilityElement(children: .contain)`, label "Tempo and play mode".
  - `struct GrooveMenu: View { let patternView: PatternView; let showsValue: Bool }`; tooltip "Groove style: \(groove)"; accessibility label "Groove style", value the groove name; entries as today (`Const.grooveStyles.keys.sorted()`, `setGroove`).
  - `BPMControl(bpm:style:)`, `enum BPMControl.Style { case standalone, display }`.

- [ ] **Step 1: Write failing tests** in `ControlBarLayoutTests`:
  - `displayIgnoresHighRateState`: engine with `patternView.setSongMode(true)`; for `ControlBarDisplay(...).body`, writes `engine.songElapsedSamples = 44100`, `engine.playingPattern = 3`, meter writes -> `invalidates == false` each.
  - `songClockFollowsPoll` (positive control): `SongClock(engine:).body` with `songElapsedSamples = 44100` -> true.
  - `grooveTooltip`: `GrooveMenu.tooltip(groove: "Swing 55%") == "Groove style: Swing 55%"` (make it a static func).
  - `displayRowsFit`: the fixed `ControlBarDisplay.width` hides truncation from the harness (the item's frame equals its fitting size even when a row is squashed), so expose the rows as internal views `ControlBarDisplay.TopRow` / `BottomRow(songMode:)` and assert, for `songMode` false and true and with the longest groove name in `Const.grooveStyles`, `NSHostingView(rootView: row.fixedSize()).fittingSize.width <= ControlBarDisplay.width - 12` (12 = the panel's horizontal padding).
- [ ] **Step 2: Run** -> FAIL.
- [ ] **Step 3: Implement** C6 / C7. `SongClock` keeps `.mono(.body)` `.secondary` and its accessibility label. The switch keeps label "Play mode" and its tooltip; TAP keeps "Tap tempo" and the `tapShortcut` gate.
- [ ] **Step 4: Run** `swift test --filter "ControlBarLayoutTests|BPMControlTests"` -> PASS (`shortcutsGate` unchanged).
- [ ] **Step 5: Commit** `feat: control bar display with tempo, groove and song clock`.

### Task 4: Pattern pads as an 8 x 2 grid

**Files:**
- Rename: `Sources/GroovyBox/Views/PatternPadStrip.swift` -> `Sources/GroovyBox/Views/PatternPadGrid.swift` (C12)
- Modify: `Sources/GroovyBox/ContentView.swift` (remove the strip and its paddings; the grid / song panel `HStack` starts right under the bar with an 8 pt top gap), `Sources/GroovyBox/Models/PatternPadModel.swift` (doc comment), `Sources/GroovyBox/Views/TransportToolbar.swift` (add `PatternPadGrid` temporarily after the display)
- Modify: `Tests/GroovyBoxTests/ControlBarLayoutTests.swift`
- Run `xcodegen generate`.

**Interfaces:**
- Produces: `struct PatternPadGrid: View { static let columns = 8; let engine: SequencerEngine }`; `PatternPad.width = 26`, `.height = 20`, `.spacing = 3`; number `.mono(.callout, weight: .semibold)`; selected ring `lineWidth 1.5`, `.padding(-1.5)` (fits the 3 pt gap); content dot 4 pt at 2 pt inset. Layout: `Grid` or `VStack` of two `HStack`s, pads 0-7 then 8-15. `.notMappable()` on the grid; container label "Patterns"; no PATTERN text.
- `static func rows() -> [[Int]]` on `PatternPadGrid` returning `[[0...7], [8...15]]` as arrays.

- [ ] **Step 1: Write failing tests**: `padRows` (`PatternPadGrid.rows() == [Array(0..<8), Array(8..<16)]`); `padGridFollowsPoll` (positive: `PatternPadGrid(engine:).body` invalidated by `engine.playingPattern = 3`); `padSizes` (`PatternPad.width == 26 && height == 20 && spacing == 3`, and `2 * height + spacing <= 44`, the toolbar row the spike measured).
- [ ] **Step 2: Run** -> FAIL.
- [ ] **Step 3: Implement**; tooltip, click (`engine.padClick` with Option), context menu, blink, Reduce Motion and accessibility code moves unchanged.
- [ ] **Step 4: Run** `swift test --filter "PatternPadModelTests|PatternToolbarTests|ControlBarLayoutTests|SongEditingTests"` -> PASS.
- [ ] **Step 5: Commit** `feat: pattern pads as an 8 x 2 grid in the toolbar`.

### Task 5: Regroup the bar, expanded style, fit at the minimum width

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportToolbar.swift` (three zones), `Sources/GroovyBox/Views/PresetMenu.swift` (C9), `Sources/GroovyBox/ContentView.swift` (`@State barMode`, `onGeometryChange`, pass `layoutMode`; C10 if needed), `Sources/GroovyBox/GroovyBoxApp.swift` (`.windowToolbarStyle(.expanded)`, `minWidth: ControlBarLayout.minimumWindowWidth`), `Sources/GroovyBox/Views/ControlBarLayout.swift` (calibrated thresholds)
- Modify: `Tests/GroovyBoxTests/ControlBarFitTests.swift`, `Tests/GroovyBoxTests/ControlBarHarness.swift` (probe gets `mode`), `Tests/GroovyBoxTests/ControlBarLayoutTests.swift`

**Interfaces:**
- Consumes: everything above.
- Produces: `TransportToolbar(patternView:engine:recorder:isPlaying:onPlayToggle:masterVolume:onSave:onOpen:onExport:layoutMode: ControlBarMode = .full, exportController: ExportController = .shared)`. Body: `ToolbarItemGroup(.navigation)` { mark, Open, Save, `PresetMenu`, Export, `ExportStatusItem(compact: layoutMode.showsCompactStatus)` when not idle, `RecordingStatusItem(compact:)` when `.notice` }; `ToolbarItem(.principal)` { `HStack(spacing: 10)` { `RecordButton`, Play, `ControlBarDisplay`, `PatternPadGrid` } }; `ToolbarItemGroup(.primaryAction)` { MOD, Mixer, `MasterVolumeControl(collapsed: !layoutMode.showsVolumeSlider)` }. Shortcuts, tints, tooltips and labels as today.

- [ ] **Step 1: Write the Done-when fit tests** in `ControlBarFitTests` (each builds a fresh `SequencerEngine`, recorder and `ExportController()`; `let w = ControlBarLayout.minimumWindowWidth`; `let r = ControlBarHarness.measure(width:) { toolbarProbe(..., mode: ControlBarLayout.mode(forWidth: width)) }`; assert `r.overflowed.isEmpty`, `r.clipped.isEmpty` (message `r.summary`) and `r.items.count >= 3`):
  - `fitsAtMinimumWidthIdle` (w).
  - `fitsAtMinimumWidthWithBothStatusItems` (w, `bothStatusItems`).
  - `fitsAtMinimumWidthWithFinishedExportAndNotice` (w; export `.finished(reveal:, folderName: String(repeating: "Long folder ", count: 8))`, the notice).
  - `fitsWhileRecording` (w; recorder `.recording`, export `.rendering`).
  - `fitsInSongMode` (w; `patternView.setSongMode(true)`, both status items).
  - `fitsWithLongPresetName` (w; `patternView.presetName = String(repeating: "Long name ", count: 20)`, both status items).
  - `fitsAtEachThreshold` (for `fullStatusMinWidth` with mode `.full` and `volumeSliderMinWidth` with `.compactStatus`, both status items in their widest form: finished export with the long folder name and the notice).
  - `centreStaysInIconAndLabelMode` (w, `displayMode: .iconAndLabel`): an item whose frame contains the window's horizontal centre must exist (fail if none), be at least as wide as the pad block (`8 * PatternPad.width + 7 * PatternPad.spacing`, so it is the principal item, not a neighbour), be visible and not clipped (C10).
  - `centreDoesNotShift` (at w and at `fullStatusMinWidth`): the principal item's (identified as above) `frameInWindow.minX` idle equals its minX with `bothStatusItems` within 1 pt (design: status items sit left so the centre never shifts).
  - Remove `baselineToday`.
- [ ] **Step 2: Write the observation tests** in `ControlBarLayoutTests`: `toolbarIgnoresHighRateState` — `TransportToolbar(...).body` in PATTERN and in SONG mode, each of the three writes (meter, `songElapsedSamples`, `playingPattern`) -> not invalidated. Keep `BPMControlTests.toolbarIgnoresMeter`.
- [ ] **Step 3: Run** `swift test --filter "ControlBarFitTests|ControlBarLayoutTests"` -> FAIL (not regrouped yet).
- [ ] **Step 4: Implement** the regroup, C9, the expanded style, `minWidth: ControlBarLayout.minimumWindowWidth`, and `ContentView`: `@State private var barMode: ControlBarMode = .full`, `.onGeometryChange(for: ControlBarMode.self) { ControlBarLayout.mode(forWidth: $0.size.width) } action: { barMode = $0 }` on the root `ZStack`, `layoutMode: barMode`.
- [ ] **Step 5: Calibrate** (C2): run `fitsAtEachThreshold` at candidate widths (print the summary) and set `fullStatusMinWidth` / `volumeSliderMinWidth`. If `.compact` does not fit at 1080, first tighten (spacing, display width, preset/Export icons), then raise `minimumWindowWidth` in steps of 20 and report it as a ruling with the measured widths.
- [ ] **Step 6: Run** `swift test --filter "ControlBarFitTests|ControlBarLayoutTests|BPMControlTests|PatternPadModelTests|PresetMenuTests|ExportUITests"` -> PASS. Then `swift run`, check by eye at the minimum width and at 1400: title row, three zones, pads, display in both modes, status popovers, volume popover; note anything off in the report.
- [ ] **Step 7: Commit** `feat: control bar with three zones and the display`.

### Task 6: Docs

**Files:**
- Modify: `docs/UI_GUIDELINES.md`: rewrite "Native toolbar for transport" (expanded style, title row, three zones and their placements, the display recipe C6 / C7, `ControlBarMode` and the give-way order C2 / C4 / C5, fixed widths C6 / C8, the harness test as the rule for any new bar item: add it, then run `ControlBarFitTests`), rename "Pattern pad strip" to "Pattern pads (control bar)" (8 x 2, sizes, ring inset, no label; table and behaviour unchanged), "Side panels" (inset note: "the grid's horizontal inset", not the strip's; the last paragraph: switch and clock now in the display), "Always-visible meters" (meter in `MasterVolumeControl`, collapsed form).
- Modify manual pages (`Sources/GroovyBox/Manual/Pages/`): `GettingStartedPage` ("The toolbar" by zone, left to right, with the display and the pads; the title row shows the pattern's name; narrow windows: status icons and the meter click for volume), `PatternsPage` ("The pads": in the toolbar, 8 x 2 beside the display, no PATTERN label; first paragraph "The pads above the step grid"), `SongPage` (switch and clock in the display; groove icon in SONG), `PresetsSessionsPage` (the presets menu is the stack icon after Save; the name shows in the title row), `ExportPage` (status after Export on the left; at narrow widths an icon, click for the message and buttons; the Record button position unchanged), `MixerPage` (volume slider, or the meter click at narrow widths). `KeyboardShortcutsPage`: no key moves; leave it unless a line names the strip.
- Modify: `README.md` lines describing the pad strip under the toolbar and the toolbar's export progress; `docs/testing.md` (new suites `ControlBarFitTests`, `ControlBarLayoutTests`, the harness and its window-server need); design doc status line ("Status: built 2026-12-07, plan `docs/plans/2026-12-07-control-bar-plan.md`").
- Release note (C11), for the batch report: "The top bar is regrouped like a studio control bar: files on the left, Record, Play, a display with tempo, groove and PATTERN / SONG, and the 16 pattern pads in the middle, windows and volume on the right. The pattern's name moves to the title row."

- [ ] **Step 1: Edit the docs.** Plain user language in Part 1 pages; no internal type names there.
- [ ] **Step 2: Run** `swift test --filter "Manual"` -> PASS (`ManualCompletenessTests`, `ManualMarkdownTests`).
- [ ] **Step 3: Commit** `docs: control bar in the guidelines, manual and README`.

### Task 7: Verification

- [ ] **Step 1:** `swift build` -> no errors, no new warnings in touched files.
- [ ] **Step 2:** `swift test` (full suite) -> all pass; `ControlBarFitTests` included (run it twice to check it is not timing-flaky; if the 0.5 s spin is too short on a loaded machine, spin until `toolbar.items` is non-empty and two successive frame reads agree, capped at 3 s).
- [ ] **Step 3:** `xcodegen generate` leaves `git status` clean for `GroovyBox.xcodeproj`; emoji scan of the diff empty (`groovy-verify` gate).
- [ ] **Step 4:** Report: the calibrated thresholds, the minimum width (and any raise, as a ruling), C10's outcome, the measurements section, the release-note line.

## Rulings (loop, plan review)

- Ruling: the display's two rows are at most 18 pt each with 3 pt padding (total <= 42 pt), so it fits the 44 pt toolbar row; `displayRowsFit` and the vertical `clipped` check enforce it. (cost if wrong: slightly smaller BPM text than the spike.)
- Ruling: the toolbar fit suite needs a window server; it carries a skip trait when none is available (headless CI), and runs locally. (cost if wrong: the fit tests do not run in a headless CI.)

## Rulings (build, as built 2026-12-07)

Deviations from the plan text that the task reviews noted, kept as built:

- Display rows are 18 pt, not C6's 20 pt (the plan-review ruling above; two rows and 3 pt padding fit the 44 pt row).
- `SongModeSwitch` and TAP use `.controlSize(.mini)`, not `.small`, so they fit the 18 pt row; `TapTempoButton` gained a `size` parameter (default unchanged) for this.
- The export status item and the recording notice share one `.navigation` toolbar item (one `HStack`), not one item each, so they appear and shrink together left of the centre.
- Thresholds as calibrated: `volumeSliderMinWidth` 1020 (below the minimum width, so the volume slider shows at every allowed width and `.compact` is reached only in tests) and `fullStatusMinWidth` 2320 (the full status forms would shift the centre below it). The minimum window width stays 1080; no raise was needed.
- Review fixes: the song clock is in caption (like the groove value it replaces) and the display is 232 pt, so the longest possible clock ("3251:16 / 3276:52": 128 rows x 64 repeats x 64 steps at 40 BPM) fits; pads are 19 pt tall and the grid pads itself by the selected ring's 1.5 pt, so the block is 44 pt with the ring inside it; fit widths wider than the main screen's visible frame are skipped with a printed note (the mode mapping is still checked).
