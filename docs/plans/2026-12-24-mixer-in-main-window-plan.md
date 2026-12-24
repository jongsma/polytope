# Mixer in the main window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move the mix (meter, gain fader, dB readout, pan / pan spread) onto a column at the right end of each grid row, shown and hidden by the Mixer toolbar button and Cmd+Shift+M, and remove the standalone Mixer window (issue #12).

**Architecture:** Every width the main window needs is computed in one place, `MainWindowLayout`, which both the window minimum (in `ContentView`) and the fit tests read. The selected track and the editor's open state move from `@State` in `ContentView` into an injectable `@Observable TrackSelection`, so the column's two callbacks (select only, select and open) act on the same object the tests read. Hosted-window tests run the real `ContentView` in an `NSWindow`, read view frames through a test-only `LayoutProbe` environment value (nil in the app) and drive the column with synthetic mouse events.

**Tech Stack:** Swift 6.3, SwiftUI + AppKit (macOS 14+), Swift Testing. No C++ or audio-thread change.

**Spec:** `docs/plans/2026-12-24-mixer-in-main-window-design.md` (Done when: `TASKS.md` Loop queue, "Mixer in the main window (#12)").

## Global Constraints

- No DSP, render-callback, hand-off or `GroovyDSP` change. Gain, pan, pan spread, mute and solo keep their current setters (`patternView.setGain(track:gain:)`, `setPan(track:pan:)`, `setPanSpread(track:spread:)`) and sound.
- Meters read `engine.meterUiState.trackMeters[i]` (main thread, 30 Hz poll started and stopped by `SequencerEngine`); nothing new on the audio thread. Each meter reads `MeterUiState` in its own leaf view body, never in `TrackRow`, `SequencerGrid` or `ContentView` (same rule as `MasterOutputMeter`).
- Window minimum: 1080 x 760 pt unless the mixer column and the song panel are both open; then the computed minimum. Step cells never below 16 pt wide.
- Fader range 0...1.5, unity 1.0; dB text exactly `-inf dB` at 0 and `%+.1f dB` otherwise.
- New Preferences key under the existing prefix: `com.tonefreak.groovybox.preferences.showsMixerColumn`, default true.
- User-facing strings say "Polytope" / "mixer", never "Mixer window". No emojis. Fonts `.mono(...)`; new views use `@Environment(\.theme)`; text on track-colour fills is `.black`.
- No `ReleaseNotes.swift` entry. Keep `ManualAnchor.mixer`; no help button is added for the column.
- Window tests: all hosted main-window tests live in one suite, `MainWindowTests`, `.serialized`, `.enabled(if: ControlBarHarness.hasWindowServer)`, synchronous `@MainActor` test functions, every test window `isReleasedWhenClosed = false` and closed in a `defer`. A test whose window may be wider than the screen carries the trait `.enabled("needs a screen <W> pt wide") { await MainWindowRig.screenFits(<W>) }` (`@MainActor static func screenFits(_ width: CGFloat) -> Bool`, true when `NSScreen.main?.visibleFrame.width >= width`), so a narrow screen (the CI runner) lists it as skipped, never green. The gate machine must fit the grown minimum (Task 6 notes this in `docs/testing.md`).
- Build like CI before every commit: `swift build --build-tests -Xswiftc -warnings-as-errors -Xcxx -Werror`; pass the same flags to `swift test`.
- A task that adds or removes a file under `Sources/` runs `xcodegen generate` and commits `GroovyBox.xcodeproj` with it.
- Commit prefixes `feat:` / `refactor:` / `test:` / `docs:` / `chore:`, first line under 70 characters, trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **LFO assign mode with the grid no longer disabled as a whole.** Today `ContentView` puts `.notMappable(exempt:)` on the whole `SequencerGrid`; that would disable the column's faders, which must stay assign targets. Once the dimming moves into the rows, a brush drag over the cells during LFO assign must still paint nothing. Pinned in Task 3 (`brushPaintsNothingWhileAssigning`).
2. **Hit picking.** While envelope hits are picked, the row header is locked; a click on the column must neither select nor open, and the fader must not move. Pinned in Task 3 (`columnIsLockedWhileHitPicking`).
3. **A restored session at launch with both panels on.** The window opens at its saved 1080 pt frame with SONG and the mixer already on; it must widen once the window is known, not only when the minimum changes. Pinned in Task 4 (`widensAtLaunchWithBothOpen`).
4. **Screen narrower than the grown minimum.** Widening stops at the screen's visible width. Pinned in Task 1 (`widenedFrameStopsAtTheScreen`).
5. **Window near the right screen edge.** Widening shifts the window left to stay on screen rather than running off it. Pinned in Task 1 (`widenedFrameShiftsLeftAtTheEdge`).

## File structure

| File | Task | Responsibility |
| --- | --- | --- |
| Create `Sources/GroovyBox/Views/MainWindowLayout.swift` | 1 | The row's layout constants, `requiredWidth`, `minimumWidth`, `widenedFrame` |
| Modify `Sources/GroovyBox/Models/EnvelopeTriggerTag.swift` | 1 | `EnvelopeTriggerTag.widestPossibleLabel` |
| Modify `Sources/GroovyBox/Models/Preferences.swift` | 1 | `showsMixerColumn` |
| Create `Sources/GroovyBox/Views/TrackSelection.swift` | 2 | Selected track + editor open state, `select` / `selectAndOpen` |
| Create `Sources/GroovyBox/Views/LayoutProbe.swift` | 2 | Test-only frame reporting (inert when the environment value is nil) |
| Modify `Sources/GroovyBox/ContentView.swift` | 2, 3, 4 | Uses `TrackSelection`; mixer callbacks; minimum width and widening |
| Create `Sources/GroovyBox/Views/Mixer/HorizontalFader.swift` | 3 | Horizontal gain fader |
| Create `Sources/GroovyBox/Views/Mixer/MixerColumn.swift` | 3 | One row's column: `TrackMeter`, fader, readout, pan |
| Modify `Views/Mixer/MeterView.swift`, `PanIndicator.swift`, `PanSpreadIndicator.swift` | 3 | Horizontal meter style; `onTouch` hooks; label-less pan dial |
| Modify `Views/TrackRow.swift`, `Views/SequencerGrid.swift` | 3 | Column at the row end; header inset; assign dimming moved into rows |
| Modify `Views/TransportToolbar.swift`, `Views/PatternCommands.swift`, `GroovyBoxApp.swift` | 4, 5 | Mixer toggle, View-menu command, scene removal |
| Delete `Views/Mixer/MixerWindow.swift`, `ChannelStrip.swift`, `MasterStrip.swift`, `VerticalFader.swift` | 5 | Window-only views |
| Create `Tests/GroovyBoxTests/MainWindowLayoutTests.swift` | 1 | Pure layout math |
| Create `Tests/GroovyBoxTests/MainWindowHarness.swift` | 2 | `HostedWindow`, `MainWindowRig` |
| Create `Tests/GroovyBoxTests/MainWindowTests.swift` | 2, 3, 4 | Hosted selection, fit and minimum-width tests |
| Create `Tests/GroovyBoxTests/MixerColumnTests.swift` | 3, 5 | Fader math and text, source scan for the removed window |

---

### Task 1: Layout math and the shown preference [own reviewer: layout / fit math]

**Files:**
- Create: `Sources/GroovyBox/Views/MainWindowLayout.swift`
- Modify: `Sources/GroovyBox/Models/EnvelopeTriggerTag.swift`, `Sources/GroovyBox/Models/Preferences.swift`, `Sources/GroovyBox/Views/TrackRow.swift` (pill width constant only; the song panel width is read from `SongPanel.width`)
- Test: `Tests/GroovyBoxTests/MainWindowLayoutTests.swift`, `Tests/GroovyBoxTests/PreferencesTests.swift`

**Interfaces:**
- Produces:
  - `enum MainWindowLayout` with `static let` constants: `gridHorizontalPadding: CGFloat = 24`, `rowSpacing = 8`, `chokeSlot = ChokeChip.size`, `namePillWidth = 68`, `muteSoloWidth = 22`, `cellSpacing = 4`, `stepsPerPage = CGFloat(GridPaging.pageSize)`, `minimumCellWidth = 16`, `tagColumnReserve` (see Step 3), `meterWidth = 56`, `faderWidth = 104`, `panWidth = 40`, `mixerColumnWidth = meterWidth + 8 + faderWidth + 8 + panWidth` (= 216), `songPanelTrailing = 24`, `minimumHeight: CGFloat = 760`.
  - `static func requiredWidth(mixerShown: Bool, songPanelShown: Bool) -> CGFloat`: the narrowest window at which every row fits with 16 pt cells and the tag column at `tagColumnReserve` (always counted, so setting an envelope trigger never moves the minimum).
  - `static func minimumWidth(mixerShown: Bool, songPanelShown: Bool) -> CGFloat` = `max(ControlBarLayout.minimumWindowWidth, ceil(requiredWidth(...)))`.
  - `static func widenedFrame(_ frame: CGRect, minimumWidth: CGFloat, visibleFrame: CGRect) -> CGRect?`: nil when `frame.width >= minimumWidth`; else width `min(minimumWidth, visibleFrame.width)`, same y and height, x kept unless `maxX` would pass `visibleFrame.maxX`, then `x = max(visibleFrame.minX, visibleFrame.maxX - width)`.
  - `EnvelopeTriggerTag.widestPossibleLabel: String` (static): the label of every envelope on custom hits, built from `label` of a tag with one custom entry per envelope for `0..<Int(GDSP_ENVELOPES)` (not a hard-coded four); with today's 4 envelopes it is `"E1\u{2022} E2\u{2022} E3\u{2022} E4\u{2022}"`.
  - `Preferences.showsMixerColumnKey`, `var showsMixerColumn: Bool` (default true, sentinel pattern as `tooltipsEnabled`).

- [ ] **Step 1: Write the failing tests** in `MainWindowLayoutTests` (`@Suite("Main window layout") @MainActor`; `import GroovyDSP` for `GDSP_ENVELOPES`). `requiredWidthAddsUp` is only a guard on the constants (it restates the sum); the proof that rows fit is the hosted fit tests in Tasks 3 and 4.

```swift
@Test("the required width adds up the row from its constants")
func requiredWidthAddsUp() {
    let L = MainWindowLayout.self
    let fixed = 2 * L.gridHorizontalPadding + L.chokeSlot + L.rowSpacing + L.namePillWidth
        + L.rowSpacing + L.muteSoloWidth + L.rowSpacing
    let cells = L.stepsPerPage * L.minimumCellWidth + (L.stepsPerPage - 1) * L.cellSpacing
    let tag = L.tagColumnReserve + L.rowSpacing
    let mixer = L.rowSpacing + L.mixerColumnWidth
    let song = SongPanel.width + L.songPanelTrailing
    #expect(L.requiredWidth(mixerShown: false, songPanelShown: false) == fixed + cells + tag)
    #expect(L.requiredWidth(mixerShown: true, songPanelShown: true) == fixed + cells + tag + mixer + song)
    #expect(L.mixerColumnWidth == 216)
}

@Test("only the mixer and the song panel together grow the minimum")
func minimumGrowsOnlyWithBoth() {
    let L = MainWindowLayout.self
    #expect(L.requiredWidth(mixerShown: true, songPanelShown: false) <= 1080)   // the design's claim
    for (m, s) in [(false, false), (true, false), (false, true)] {
        #expect(L.minimumWidth(mixerShown: m, songPanelShown: s) == 1080)
    }
    let both = L.minimumWidth(mixerShown: true, songPanelShown: true)
    #expect(both > 1080)
    #expect(both == L.requiredWidth(mixerShown: true, songPanelShown: true).rounded(.up))
}

@Test("the tag reserve holds the widest possible tag")
func tagReserveHoldsWidestTag() {
    let chip = NSHostingView(rootView: EnvelopeTagChip(label: EnvelopeTriggerTag.widestPossibleLabel))
    let w = chip.fittingSize.width
    #expect(w <= MainWindowLayout.tagColumnReserve)
    #expect(w >= MainWindowLayout.tagColumnReserve - 4)   // tight, not a guess
    #expect(Int(GDSP_ENVELOPES) == 4)   // the literal below assumes four
    #expect(EnvelopeTriggerTag.widestPossibleLabel == "E1\u{2022} E2\u{2022} E3\u{2022} E4\u{2022}")
}

@Test("the grown minimum fits a common laptop screen") func grownMinimumFitsALaptop()  // minimumWidth(mixerShown: true, songPanelShown: true) <= 1440
@Test("a narrow window is widened in place")      func widenedFrameInPlace()      // x 100, w 1080 -> w M, x 100, y/h kept
@Test("a wide enough window is left alone")       func widenedFrameNilWhenWide()   // w == M and w > M -> nil
@Test("widening stops at the screen")             func widenedFrameStopsAtTheScreen()   // visible w 1100 < M -> w 1100, x = visible.minX
@Test("widening shifts left at the screen edge")  func widenedFrameShiftsLeftAtTheEdge() // x near right edge -> maxX == visible.maxX
```

The four `widenedFrame` tests use `visibleFrame = CGRect(x: 0, y: 25, width: 1440, height: 875)` (and 1100 wide for the screen case) and assert exact rects.

In `PreferencesTests` add `showsMixerColumnRoundTrips`: a fresh suite reads true; set false; `Preferences.makeForTesting(seededDefaults: UserDefaults(suiteName: suite)!)` reads false; the raw key `"com.tonefreak.groovybox.preferences.showsMixerColumn"` holds false.

- [ ] **Step 2: Run them to see them fail**

Run: `swift test --filter "MainWindowLayoutTests|PreferencesTests"`
Expected: compile failure (`MainWindowLayout`, `showsMixerColumn` undefined).

- [ ] **Step 3: Implement** the Interfaces above. `tagColumnReserve` is a literal: measure the chip once (the test's `fittingSize`), round up to the next whole point and write that number with a comment saying how it was measured. `TrackRow` takes its pill width from `@ScaledMetric private var pillWidth: CGFloat = MainWindowLayout.namePillWidth`; leave the other literals in `TrackRow` / `SequencerGrid` as they are in this task (Task 3 points them at the constants).

- [ ] **Step 4: Run the tests to see them pass** (same command). Expected: PASS.

- [ ] **Step 5: Commit** (`xcodegen generate` first: a new Sources file)

```bash
git add Sources/GroovyBox/Views/MainWindowLayout.swift Sources/GroovyBox/Models/EnvelopeTriggerTag.swift Sources/GroovyBox/Models/Preferences.swift Sources/GroovyBox/Views/TrackRow.swift Tests/GroovyBoxTests/MainWindowLayoutTests.swift Tests/GroovyBoxTests/PreferencesTests.swift GroovyBox.xcodeproj
git commit -m "feat: main window layout math and mixer column preference"
```

---

### Task 2: Selection model and the hosted main-window harness [own reviewer: selection wiring]

**Files:**
- Create: `Sources/GroovyBox/Views/TrackSelection.swift`, `Sources/GroovyBox/Views/LayoutProbe.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`, `Sources/GroovyBox/Views/TrackRow.swift` (probe keys only)
- Test: `Tests/GroovyBoxTests/MainWindowHarness.swift`, `Tests/GroovyBoxTests/MainWindowTests.swift`

**Interfaces:**
- Produces:
  - `@Observable @MainActor final class TrackSelection { var selectedTrack: String = "kick"; var showEditor = false; func select(_ track: String); func selectAndOpen(_ track: String); func mixerTouched(_ track: String, modAssign: ModulationAssignState) -> Bool; func mixerOpened(_ track: String, modAssign: ModulationAssignState) -> Bool }`. `select` sets only the track; `selectAndOpen` sets the track and `showEditor = true`. Neither ever closes the editor. The two mixer entry points share one guard: while `modAssign.isAssigning` (LFO or envelope) or `modAssign.isPickingHits` they change nothing and return false; otherwise `mixerTouched` calls `select`, `mixerOpened` calls `selectAndOpen`, and both return true (ContentView then sets `gridFocused = true`).
  - `ContentView.init(engine: SequencerEngine, recorder: LiveRecorder, selection: TrackSelection = TrackSelection())`, held as `@State private var selection` (`_selection = State(initialValue:)`). Every former use of the `selectedTrack` / `showEditor` `@State` goes through it (`EditorPanel` gets `$selection.selectedTrack` via `@Bindable`). The name pill's `onSelectTrack` becomes `selection.selectAndOpen(track); gridFocused = true`. No behaviour change in this task.
  - `@MainActor final class LayoutProbe { var frames: [String: CGRect]; var mixerCallbacks: [String: (touch: () -> Void, open: () -> Void)] }`. The file's header comment says it is test-only and must stay unobserved (never `@Observable`: a write from `onGeometryChange` would re-run the bodies that report it). `MixerColumn` registers its `onTouch` / `onOpen` under its track when a probe is present, so a test can call the real ContentView closures directly. `EnvironmentValues.layoutProbe: LayoutProbe?` (default nil), `View.probeFrame(_ key: String) -> some View`: when the probe is non-nil, `onGeometryChange(for: CGRect.self) { $0.frame(in: .global) }` writes `frames[key]`; when nil it adds nothing that runs. Key builders: `LayoutProbe.row(_ track:)` = `"row.<track>"`, `cells(_:)`, `namePill(_:)`, `mixer(_:)`, `meter(_:)`, `fader(_:)`, `pan(_:)` likewise, `songPanel = "songPanel"`.
  - This task wires `row`, `cells`, `namePill` in `TrackRow` (row: the row's HStack before its horizontal padding; cells: the cell-area HStack) and `songPanel` in `ContentView`.
  - Test side (`MainWindowHarness.swift`):
    - `@MainActor final class HostedWindow { init<V: View>(width: CGFloat, height: CGFloat, probe: LayoutProbe, root: V); let window: NSWindow; var contentBounds: CGRect; func settle(until: () -> Bool = { true }); func frame(_ key: String) -> CGRect?; func click(_ key: String, from point: UnitPoint = .center, clickCount: Int = 1); func drag(_ key: String, from point: UnitPoint = .center, dx: CGFloat = 0, dy: CGFloat = 0); func close() }`
    - `@MainActor struct MainWindowRig { let engine: SequencerEngine; let selection: TrackSelection; let preferences: Preferences; let hosted: HostedWindow; static func open(width: CGFloat, height: CGFloat = 760, mixerShown: Bool, songMode: Bool = false, widestTagColumn: Bool = false) -> MainWindowRig; static func screenFits(_ width: CGFloat) -> Bool; func close() }`
  - `ContentView.init` gains `runsLaunchWork: Bool = true`; false skips `engine.initBridge()` in `onAppear` and the `WhatsNewPresenter.shared.launchCheck()` / `openWindow` on `isReady`. The app never passes it.

Harness rules (decided here, the implementer fills in the bodies):
- `HostedWindow`: `NSHostingController(rootView: root.environment(\.layoutProbe, probe))`, `sceneBridgingOptions = [.toolbars, .title]`, `sizingOptions = [.minSize]` (so the root's min frame becomes `window.contentMinSize`, as a resizable `WindowGroup` does), style `[.titled, .closable, .miniaturizable, .resizable]`, `toolbarStyle = .expanded`, `isReleasedWhenClosed = false`, `setContentSize`, `orderFrontRegardless()`, `makeKey()`. `contentBounds` is `host.view.bounds`.
- `settle` spins `RunLoop.current.run(until:)` in 0.1 s steps until `until()` holds and two reads of `probe.frames` agree, capped at 5 s; past the cap it records `Issue.record("not settled")`.
- Process-wide state the real `ContentView` touches, and how the rig keeps out of it: `initBridge` (skipped: `runsLaunchWork: false`, `isReady` set directly); `WhatsNewPresenter.shared.launchCheck()` (skipped the same way; it writes the shared presenter's store); `WeakWindowRef.main.window` (the WindowAccessor overwrites it: the rig saves the old value at open and puts it back in `close()`); `PresetBrowser.shared` (read only: its `saveRequest` / `renaming` handlers run with `initial: true`; the rig never writes or clears it, and a test that finds a sheet open records an issue rather than discarding the request). No hosted test clears shared state.
- Events: the probe frame's point at `from` (a `UnitPoint` inside the frame, default the centre) in `host.view` coordinates (flipped, as `.global` is) converted with `host.view.convert(_:to: nil)`; `NSEvent.mouseEvent(with:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:)` sent with `window.sendEvent`, a 0.05 s run-loop spin after each. `drag` is down at that point, four `.leftMouseDragged` steps to `point + (dx, dy)`, up.
- `MainWindowRig.open`: a fresh `SequencerEngine()` with `isReady = true`, `ControlBarFitTests.recorder()`, `Preferences.makeForTesting(suiteName: "test.mainwindow.\(UUID())")` with `showsMixerColumn = mixerShown`, `patternView.setSongMode(songMode)`; `widestTagColumn` turns kick step 0 on, sets every envelope's `source = .selectedHits` and calls `engine.toggleSelectedHit(envelope: e, track: 0, step: 0)`, then `#expect(engine.envelopeTagColumn().widestLabel == EnvelopeTriggerTag.widestPossibleLabel)`. Root: `ContentView(engine:recorder:selection:).environment(\.preferences, prefs)`. Settles until `hosted.frame(LayoutProbe.row("hat")) != nil` (or the last track in `Const.tracks`).

- [ ] **Step 1: Write the failing tests** in `MainWindowTests` (`@Suite("Main window", .serialized, .enabled(if: ControlBarHarness.hasWindowServer)) @MainActor`):

```swift
@Test("the harness reports frames and delivers clicks and drags")
func harnessSelfCheck() {
    // A probe root: a 100 x 40 Button at padding 20 counting clicks, and a
    // 200 x 40 area with DragGesture(minimumDistance: 0) recording translation.
    // Expect: frame("button") == CGRect(x: 20, y: 20, width: 100, height: 40) (+-0.5);
    // click("button") -> count 1; drag("area", dx: 60) -> translation.width within 60 +- 2.
}

@Test("a click on the name pill selects the track and opens the editor")
func namePillSelectsAndOpens() {
    let rig = MainWindowRig.open(width: 1080, mixerShown: false)
    defer { rig.close() }
    rig.hosted.click(LayoutProbe.namePill("snare"))
    #expect(rig.selection.selectedTrack == "snare")
    #expect(rig.selection.showEditor)
}
```

Plus plain unit tests (no window, a fresh `SequencerEngine()` for its `modAssign`), in a new `Tests/GroovyBoxTests/TrackSelectionTests.swift` (`@Suite("Track selection") @MainActor`; add it to the commit):
- `selectNeverClosesTheEditor`: `selectAndOpen("kick")`, `select("snare")` -> track snare, `showEditor` still true.
- `mixerEntryPointsInEveryMode`, one case per mode, each starting from kick with the editor closed: normal (`mixerTouched("snare")` -> true, snare, closed; `mixerOpened("bass")` -> true, bass, open); LFO assign (`modAssign.begin(.lfo(0))`: both return false, nothing changes); envelope assign (`begin(.env(0))`, check the `ModSource` case name: same); hit picking (`beginHitPicking(0)`: same).

If `harnessSelfCheck` cannot be made to pass (synthetic events do not reach SwiftUI gestures on this macOS), do not stop: keep the frame and fit tests, replace each event-driven selection test in Task 3 with a direct call of the registered `probe.mixerCallbacks[track]` closures (the real ContentView closures) plus the same assertions, delete the self-check's event part, and say so in the task report.

- [ ] **Step 2: Run to see them fail**

Run: `swift test --filter MainWindowTests`
Expected: compile failure (`TrackSelection`, `LayoutProbe`, the `selection:` init undefined).

- [ ] **Step 3: Implement** `TrackSelection`, `LayoutProbe`, the `ContentView` refactor and the probe keys, then the harness.

- [ ] **Step 4: Run to see them pass**, then the suites that touch `ContentView` behaviour:

Run: `swift test --filter "MainWindowTests|KeyboardNavigationTests|ControlBarFitTests|AssignModeTabTests"`
Expected: PASS.

- [ ] **Step 5: Commit** (`xcodegen generate` first)

```bash
git add Sources/GroovyBox/Views/TrackSelection.swift Sources/GroovyBox/Views/LayoutProbe.swift Sources/GroovyBox/ContentView.swift Sources/GroovyBox/Views/TrackRow.swift Tests/GroovyBoxTests/TrackSelectionTests.swift Tests/GroovyBoxTests/MainWindowHarness.swift Tests/GroovyBoxTests/MainWindowTests.swift GroovyBox.xcodeproj
git commit -m "refactor: track selection model and hosted main-window harness"
```

---

### Task 3: The mixer column on the grid rows [own reviewer: layout and selection wiring]

**Files:**
- Create: `Sources/GroovyBox/Views/Mixer/HorizontalFader.swift`, `Sources/GroovyBox/Views/Mixer/MixerColumn.swift`
- Modify: `Views/Mixer/MeterView.swift`, `Views/Mixer/PanIndicator.swift`, `Views/Mixer/PanSpreadIndicator.swift`, `Views/TrackRow.swift`, `Views/SequencerGrid.swift`, `ContentView.swift`
- Test: `Tests/GroovyBoxTests/MixerColumnTests.swift`, `Tests/GroovyBoxTests/MainWindowTests.swift`

**Interfaces:**
- Consumes: `MainWindowLayout` constants, `Preferences.showsMixerColumn` (Task 1); `TrackSelection.select` / `selectAndOpen`, `LayoutProbe`, `MainWindowRig` (Task 2).
- Produces:
  - `struct HorizontalFader: View { init(value: Binding<Float>, range: ClosedRange<Float> = 0...1.5, unityGain: Float = 1.0, accessibilityLabel: String, onTouch: @escaping () -> Void = {}) }` with statics `unityDetent: Float = 0.02`, `value(forX x: CGFloat, width: CGFloat, range: ClosedRange<Float>, unity: Float) -> Float` (linear, clamped, snaps to `unity` when strictly within `unityDetent`: `abs(v - unity) < unityDetent`; used by drags only, never by double-click or VoiceOver steps). The detent is new behaviour the design asked for: the task report carries a line for the batch report so the user can veto it., `dbLabel(_ gain: Float) -> String` (`-inf dB` / `%+.1f dB`). Click jumps the handle there and drags absolutely (as `VerticalFader` did); a unity tick; double-click sets `unityGain` only when `Preferences.shared.doubleClickResetEnabled`; VoiceOver label, value `dbLabel`, adjustable action step 0.02; tooltip `dbLabel`. `onTouch` fires once per press, at its first event. A readout capsule (`dbLabel`, `.mono(.caption)`, `.regularMaterial` as the velocity readout) overlays the fader only while it is hovered or dragged and never takes layout width.
  - `MeterView.Style`: `case horizontal(currentDb: Float, peakHoldDb: Float)` (fills left to right, peak-hold line vertical, same -60 dB floor and green-yellow-red gradient). The `.mono` case stays until Task 5.
  - `PanIndicator` and `PanSpreadIndicator` gain `var onTouch: () -> Void = {}` (once per press, at press start, through a `simultaneousGesture(DragGesture(minimumDistance: 0))` so their own gestures are unchanged); `PanIndicator` gains `var showsLabel = true` (the column passes false and sets the label text as its tooltip; the VoiceOver value is unchanged).
  - `struct MixerColumn: View { let track: String; let patternView: PatternView; let engine: SequencerEngine; let onTouch: () -> Void; let onOpen: () -> Void }`: width `MainWindowLayout.mixerColumnWidth`, content no taller than the row's M/S stack (38 pt). Left to right: `TrackMeter` (`meterWidth`), `HorizontalFader` (`faderWidth`), pan slot (`panWidth`: `PanSpreadIndicator` for Phase / Polyrhythm tracks, `PanIndicator` otherwise, the same rule as `ChannelStrip.isMultiStem`). Fader and pan carry `.assignableTarget(LFOTarget(trackIndex:kind: .gain / .pan / .panSpread), engine:, ring: .rect)` exactly as `ChannelStrip`, and their `onTouch` is the column's `onTouch`. The meter and the column background are one plain `Button(action: onOpen)` behind the controls (a Button, like the name pill, so the click does not fall through to the grid's brush gesture), `.notMappable()`. Meter and fader dim to 0.35 when the track is silenced (muted, or another track soloed); the whole column gets `.bypassedLook(patternView.isFXBypassed(.track(track)), mark: .track, accessibilityLabel: FXBypassText.balloonLabel(...), stripes: .light)`. Probe keys `mixer`, `meter`, `fader`, `pan`.
  - `struct TrackMeter: View { let meterUiState: MeterUiState; let index: Int }` reads `meterUiState.trackMeters[index]` in its own body only.
  - `TrackRow`: `var mixerColumn: MixerColumn? = nil`, laid out after the cells (row spacing 8), with `.transition(.move(edge: .trailing))`; disabled and at 0.35 opacity while `hitPicking != nil`. Everything left of the column (choke chip to cells) is wrapped in `.notMappable(exempt: assignTriggers != nil)`. Row literals (24, 8, 22, 4) read the `MainWindowLayout` constants.
  - `SequencerGrid`: new `let mixerShown: Bool`, `let onMixerTouch: (String) -> Void`, `let onMixerOpen: (String) -> Void`; builds each row's `MixerColumn` when shown. The beat-marker line and its leading inset are left as they are (no `MIX` label, no new inset). The beat markers get `.notMappable(exempt: envAssign)`. The brush gesture is attached with `.gesture(_:including:)`: `.subviews` while an LFO (not an envelope) is assigning, `.all` otherwise. The column's show and hide animates with `reduceMotion ? nil : .easeInOut(duration: 0.25)` on `mixerShown`.
  - `ContentView`: removes `.notMappable(exempt:)` from the `SequencerGrid` call; passes `mixerShown: preferences.showsMixerColumn`, `onMixerTouch: { t in if selection.mixerTouched(t, modAssign: engine.modAssign) { gridFocused = true } }` and `onMixerOpen` the same with `mixerOpened`: one guard, in `TrackSelection`, for both.

- [ ] **Step 1: Write the failing tests.**

`MixerColumnTests` (plain):

```swift
@Test("the fader maps x to gain and snaps to unity")
func faderMapsAndSnaps() {
    let f = HorizontalFader.self
    #expect(f.value(forX: 0, width: 150, range: 0...1.5, unity: 1) == 0)
    #expect(f.value(forX: 150, width: 150, range: 0...1.5, unity: 1) == 1.5)
    #expect(f.value(forX: 200, width: 150, range: 0...1.5, unity: 1) == 1.5)
    #expect(f.value(forX: 101, width: 150, range: 0...1.5, unity: 1) == 1)    // 1.01, in the detent
    #expect(f.value(forX: 103, width: 150, range: 0...1.5, unity: 1) == 1.03) // 0.03 off: outside
    #expect(f.value(forX: 75, width: 150, range: 0...1.5, unity: 1) == 0.75)
}

@Test("the dB text matches the old strip")
func dbText() {
    #expect(HorizontalFader.dbLabel(0) == "-inf dB")
    #expect(HorizontalFader.dbLabel(1) == "+0.0 dB")
    #expect(HorizontalFader.dbLabel(1.5) == "+3.5 dB")
    #expect(HorizontalFader.dbLabel(0.5) == "-6.0 dB")
}
```

`MainWindowTests` (hosted, each `defer { rig.close() }`, all at 1080 pt; `snare` is the target track, the rig starts on kick with the editor closed):

```swift
@Test("a fader drag selects its track and leaves a closed editor closed")
func faderDragSelectsOnly() {
    let rig = MainWindowRig.open(width: 1080, mixerShown: true)
    let before = rig.engine.patternView.gain(for: "snare")
    rig.hosted.drag(LayoutProbe.fader("snare"), dx: -30)
    #expect(rig.engine.patternView.gain(for: "snare") != before)   // the drag reached the fader
    #expect(rig.selection.selectedTrack == "snare")
    #expect(!rig.selection.showEditor)
}

@Test("a pan touch selects its track only")            func panTouchSelectsOnly()          // drag(pan("snare"), dy: -30): the dial turns on vertical drags; snare selected, editor closed, pan changed
@Test("a click on the meter selects and opens")        func meterClickSelectsAndOpens()    // click meter.snare -> snare, showEditor true, gain unchanged
@Test("a fader drag keeps an open editor open")        func faderDragKeepsOpenEditorOpen() // selection.selectAndOpen("kick") first; drag fader.snare -> snare, showEditor true

@Test("in LFO assign mode the fader binds and the selection stays")
func assignModeBindsWithoutSelecting() {
    let rig = MainWindowRig.open(width: 1080, mixerShown: true)
    rig.engine.modAssign.begin(.lfo(0)); rig.hosted.settle()
    let gain = rig.engine.patternView.gain(for: "snare")
    rig.hosted.click(LayoutProbe.fader("snare"))
    let snare = Const.tracks.firstIndex(of: "snare")!
    #expect(rig.engine.bindings(of: .lfo(0)).contains { $0.target == LFOTarget(trackIndex: snare, kind: .gain) })
    #expect(rig.selection.selectedTrack == "kick")
    #expect(rig.engine.patternView.gain(for: "snare") == gain)
}

@Test("in envelope assign mode the fader binds and the selection stays")
func envelopeAssignModeBindsWithoutSelecting()   // as above with begin(.env(0)) and bindings(of: .env(0)); then click meter.snare: selection still kick

@Test("the brush paints nothing while an LFO is assigning")
func brushPaintsNothingWhileAssigning()   // begin(.lfo(0)); drag(cells("kick"), from: UnitPoint(x: 0.02, y: 0.5), dx: 200); no kick step 0...15 changed

@Test("the column is locked while picking hits")
func columnIsLockedWhileHitPicking()      // engine.modAssign.beginHitPicking(0); click meter.snare, drag fader.snare; selection kick, showEditor false, gain unchanged

@Test("1080 x 760 with the mixer and the widest tag column: every row fits",
      .enabled("needs a screen 1080 pt wide") { await MainWindowRig.screenFits(1080) })
func fitsAtMinimumWithMixer() {
    let rig = MainWindowRig.open(width: 1080, height: 760, mixerShown: true, widestTagColumn: true)
    defer { rig.close() }
    Self.expectRowsFit(rig, songPanel: false)
}

@Test("1080 x 760 with the mixer and the editor open: every row still fits", .enabled(...same...))
func fitsAtMinimumWithMixerAndEditor()   // as above, then selection.selectAndOpen("kick"); settle; expectRowsFit
```

`static func expectRowsFit(_ rig: MainWindowRig, songPanel: Bool, sourceLocation:)` (shared with Task 4) asserts: `contentBounds.width` is the requested width (window not constrained); for each track the `row`, `cells`, `mixer` frames exist and lie inside `contentBounds` (0.5 pt slack); the `mixer` frame lies inside its `row` frame and has width `mixerColumnWidth`; cell width `(cells.width - 15 * cellSpacing) / 16 >= 16 - 0.5`; with `songPanel`, the `songPanel` frame lies inside `contentBounds` and its `minX >= max(row.maxX) - 0.5`. Failure messages print every frame.

- [ ] **Step 2: Run to see them fail.** Run: `swift test --filter "MixerColumnTests|MainWindowTests"`. Expected: compile failure (`HorizontalFader`, `LayoutProbe.fader` undefined).

- [ ] **Step 3: Implement** the Interfaces above.

- [ ] **Step 4: Run to see them pass**, then the related suites: `swift test --filter "MixerColumnTests|MainWindowTests|ControlBarFitTests|AssignModeTabTests|AssignTriggerCellsTests|HitPickerTests|BrushStrokeTests|FXBypassTests|MeterUiStateTests"`. Expected: PASS. Then run the app (`swift run`) and look once: column at each row's end, markers over the cells, green outlines in assign mode, readout on hover.

- [ ] **Step 5: Commit** (`xcodegen generate` first)

```bash
git add Sources/GroovyBox Tests/GroovyBoxTests/MixerColumnTests.swift Tests/GroovyBoxTests/MainWindowTests.swift GroovyBox.xcodeproj
git commit -m "feat: mixer column on the grid rows"
```

---

### Task 4: Show and hide, and the grown window minimum [own reviewer: window-minimum behaviour]

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`, `Views/TransportToolbar.swift`, `Views/PatternCommands.swift`, `GroovyBoxApp.swift`, `Tests/GroovyBoxTests/ControlBarHarness.swift` (pass the new binding)
- Test: `Tests/GroovyBoxTests/MainWindowTests.swift`, `Tests/GroovyBoxTests/MixerColumnTests.swift`

**Interfaces:**
- Consumes: `MainWindowLayout.minimumWidth`, `minimumHeight`, `widenedFrame` (Task 1); `MainWindowRig`, `expectRowsFit` (Tasks 2, 3).
- Produces:
  - `TransportToolbar`: `var mixerShown: Binding<Bool> = .constant(true)`. The Mixer button becomes `Toggle(isOn: mixerShown) { Label("Mixer", systemImage: "slider.vertical.3") }` (reads as selected while shown), `.accessibilityLabel("Mixer")`, `.tooltip(Self.mixerTooltip(shown:))` with `static func mixerTooltip(shown: Bool) -> String` = `"Hide mixer (Cmd+Shift+M)"` / `"Show mixer (Cmd+Shift+M)"`. The `openWindow(id: "mixer")` call goes.
  - `PatternCommandTitles.showMixer = "Show Mixer"`, `hideMixer = "Hide Mixer"`, `static func mixerCommand(shown: Bool) -> String`; `PatternCommands(engine:preferences:)` adds `CommandGroup(before: .toolbar)` (View menu): a `Button(PatternCommandTitles.mixerCommand(shown: preferences.showsMixerColumn))` whose title swaps (no checkmark Toggle) and whose action flips `preferences.showsMixerColumn`, `.keyboardShortcut("m", modifiers: [.command, .shift])`, then a `Divider()`. Not gated on forwarding (it edits no text). `GroovyBoxApp` passes its `preferences`; the `.keyboardShortcut` on the Mixer `Window` scene is removed in this task (the scene itself goes in Task 5) so Cmd+Shift+M has one owner.
  - `ContentView`: `private var minimumWidth: CGFloat { MainWindowLayout.minimumWidth(mixerShown: preferences.showsMixerColumn, songPanelShown: engine.patternView.songMode) }`; `.frame(minWidth: minimumWidth, minHeight: MainWindowLayout.minimumHeight)` on its root (moved from `GroovyBoxApp`, which drops its `.frame(minWidth:minHeight:)` and adds `.windowResizability(.contentMinSize)` to the main `WindowGroup`, so the app itself enforces the content's minimum, not only the harness). One `private func widenToMinimum()` is called from `.onChange(of: minimumWidth, initial: true)` and from the `WindowAccessor` callback once `mainWindow.window` is set (the `initial` run comes before the window is known, so a restored session opening at 1080 pt with both panels on is widened from the callback): when the window is narrower, `MainWindowLayout.widenedFrame(window.frame, minimumWidth:, visibleFrame: (window.screen ?? NSScreen.main)?.visibleFrame)` and `window.setFrame(_, display: true, animate: false)`. A shrinking minimum never touches the frame. The toolbar gets `mixerShown: Binding(get: { preferences.showsMixerColumn }, set: { preferences.showsMixerColumn = $0 })`. `ControlBarLayout` keeps reading the real width (unchanged).

- [ ] **Step 1: Write the failing tests.**

`MixerColumnTests.mixerTooltipNamesTheShortcut`: both tooltip strings exactly as above; `mixerCommand(shown: false) == "Show Mixer"`, `mixerCommand(shown: true) == "Hide Mixer"`.

`MainWindowTests` (hosted; `let grown = MainWindowLayout.minimumWidth(mixerShown: true, songPanelShown: true)`):

```swift
// Every test below carries .enabled("needs a screen <grown> pt wide") { await MainWindowRig.screenFits(MainWindowLayout.minimumWidth(mixerShown: true, songPanelShown: true)) }
@Test("at the grown minimum with the mixer and the song panel every row fits", .enabled(...))
func fitsAtGrownMinimum() {
    let rig = MainWindowRig.open(width: grown, mixerShown: true, songMode: true, widestTagColumn: true)
    Self.expectRowsFit(rig, songPanel: true)
    #expect(abs(rig.hosted.window.contentMinSize.width - grown) <= 0.5)
}

@Test("opening the song panel with the mixer open widens the window")
func songPanelWidens() {
    let rig = MainWindowRig.open(width: 1080, mixerShown: true)
    defer { rig.close() }
    #expect(abs(rig.hosted.window.contentMinSize.width - 1080) <= 0.5)
    rig.engine.patternView.setSongMode(true); rig.hosted.settle()
    #expect(abs(rig.hosted.window.frame.width - grown) <= 0.5)
    #expect(abs(rig.hosted.window.contentMinSize.width - grown) <= 0.5)
    let visible = rig.hosted.window.screen?.visibleFrame ?? .zero
    #expect(visible.contains(rig.hosted.window.frame))   // widened on screen
    Self.expectRowsFit(rig, songPanel: true)
    // Closing one panel: the minimum is 1080 again, the size stays.
    rig.engine.patternView.setSongMode(false); rig.hosted.settle()
    #expect(abs(rig.hosted.window.contentMinSize.width - 1080) <= 0.5)
    #expect(abs(rig.hosted.window.frame.width - grown) <= 0.5)
}

@Test("showing the mixer with the song panel open widens the window")
func mixerWidens()   // open(width: 1080, mixerShown: false, songMode: true); preferences.showsMixerColumn = true; same widening, then hide the mixer: min 1080, width stays

@Test("a session that opens with both panels on is widened at launch")
func widensAtLaunchWithBothOpen()   // open(width: 1080, mixerShown: true, songMode: true); settle; frame.width == grown, contentMinSize.width == grown, frame inside visibleFrame

@Test("a window already wider than the grown minimum is left alone")
func widerWindowUntouched()   // open(width: grown + 100, mixerShown: true); setSongMode(true); frame.width == grown + 100
```

A narrow screen lists these tests as skipped (the trait). The plain test `MainWindowLayoutTests.grownMinimumFitsALaptop` (`#expect(grown <= 1440)`) runs everywhere, so the number itself is always checked.

- [ ] **Step 2: Run to see them fail.** Run: `swift test --filter "MainWindowTests|MixerColumnTests"`. Expected: compile failure (`mixerTooltip`, `showMixer`), then `songPanelWidens` failing on width.

- [ ] **Step 3: Implement** the Interfaces above.

- [ ] **Step 4: Run to see them pass**, plus `swift test --filter "ControlBarFitTests|ControlBarLayoutTests|BPMControlTests|PatternToolbarTests"` (the bar must still fit at 1080 with the Toggle). Expected: PASS. Hand check, once, in `swift run`: at 1080 pt with the mixer shown, turn SONG on (the window grows to the minimum), turn it off (the window keeps its size and can be narrowed to 1080 again); note it in the task report.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox Tests/GroovyBoxTests
git commit -m "feat: mixer toggle, Cmd+Shift+M and the grown window minimum"
```

---

### Task 5: Remove the Mixer window [mechanical]

**Files:**
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift`, `Views/Mixer/MeterView.swift`, comments in `Sequencer/MeterUiState.swift`, `Sequencer/SequencerEngine.swift` (lines near 126 and 963), `Views/Routing/AssignFocus.swift`, `Theme/Materials.swift`, `Views/BypassedLook.swift`, `Views/FileCommands.swift`, `Views/MasterVolumeControl.swift`, `Views/TrackRow.swift`, `Views/FX/FXPanel.swift`, `Views/TransportToolbar.swift`, `Tests/GroovyBoxTests/NewSessionTests.swift`; the user-visible string in `Views/Routing/ModBindingList.swift`; the test title in `Tests/GroovyBoxTests/FXBypassTests.swift`
- Delete: `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`, `ChannelStrip.swift`, `MasterStrip.swift`, `VerticalFader.swift`
- Test: `Tests/GroovyBoxTests/MixerColumnTests.swift`

- [ ] **Step 1: Write the failing test** `noMixerWindowRemains`: walk every `.swift` file under `Sources/` (root from `#filePath`, as `PortableMathTests.noDarwinLibmAtPortableSites` does) and expect none contains `openWindow(id: "mixer")`, `id: "mixer"`, `MixerWindow`, `ChannelStrip`, `MasterStrip` or `VerticalFader`; also expect at least 100 files were read.

- [ ] **Step 2: Run to see it fail.** `swift test --filter MixerColumnTests/noMixerWindowRemains`. Expected: FAIL listing `GroovyBoxApp.swift` and the Mixer files.

- [ ] **Step 3: Remove.** The `Window("Mixer", id: "mixer")` scene (its Window-menu entry goes with it) and the four files; `MeterView` loses the `.mono` case (keep `.stereo` for the toolbar and `.horizontal`). Check each with `rg -n "MixerWindow|ChannelStrip|MasterStrip|VerticalFader|\.mono\(currentDb" Sources Tests` until empty. Comments that name the window now name the mixer column (or drop the mixer). `ModBindingList` reads "Click a knob or a mixer control with a green ring in the main window". `FXBypassTests.mixerPillsWhileBypassedStaySilent` is retitled "FX switches while bypassed change the effect but stay silent" (function `fxSwitchesWhileBypassedStaySilent`; body unchanged). Keep `PanIndicator` and `PanSpreadIndicator` and `ManualAnchor.mixer`. Run `xcodegen generate`.

- [ ] **Step 4: Run** `swift build --build-tests -Xswiftc -warnings-as-errors -Xcxx -Werror` and `swift test --filter "MixerColumnTests|FXBypassTests|NewSessionTests|MainWindowTests|ManualContextHelpTests"`. Expected: PASS, no warnings.

- [ ] **Step 5: Commit**

```bash
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "chore: remove the standalone Mixer window"
```

---

### Task 6: Manual and docs [mechanical]

**Files:**
- Modify: `Sources/GroovyBox/Manual/Pages/MixerPage.swift`, `KeyboardShortcutsPage.swift`, `GettingStartedPage.swift`, `GridPage.swift`, `FXPage.swift`, `LFORoutingPage.swift`, `AboutPage.swift` (and any other hit of `rg -n -i "mixer window|in the mixer|the mixer's|mixer strip" Sources/GroovyBox/Manual`)
- Modify: `CONTRIBUTING.md` (line 208, the `Mixer/` folder: "the mixer column on the grid rows (Cmd+Shift+M shows or hides it)"), `docs/UI_GUIDELINES.md`, `docs/architecture.md` (line 65), `docs/engines/TRACK_FX.md` ("Bypass look" and "Mixer pills"), `docs/testing.md`, `docs/plans/2026-04-21-mixer-window-design.md`, `docs/plans/2026-12-24-mixer-in-main-window-design.md`
- Test: `Tests/GroovyBoxTests/ManualCompletenessTests.swift`

- [ ] **Step 1: Write the failing test** `mixerPageDescribesTheColumn`: no manual page's `plainText` contains "Mixer window" (case-insensitive); the `mixer` page contains "Cmd+Shift+M", "Mixer", "LEVEL" or "fader", and does not contain "FLT" or "MASTER strip"; the shortcuts page markdown contains `| Cmd+Shift+M | Show or hide the mixer |`.

- [ ] **Step 2: Run to see it fail.** `swift test --filter ManualCompletenessTests`. Expected: FAIL on the old text.

- [ ] **Step 3: Write the text.** Part 1, plain user language:
  - **Mixer page:** the mixer is a column at the right end of each track row: meter, fader, pan (or pan spread). Show or hide it with **Mixer** in the toolbar or **Cmd+Shift+M** (View > Show Mixer); Polytope remembers the choice. Level (click or drag; 0, marks, up to about +3.5 dB; dB shows while you hover or drag, and in the tooltip; double-click resets to 0 dB when Reset on double-click is on in Preferences). Pan and pan spread as today. Mute and solo are the **M** and **S** buttons at the left of the row. Meters (post-fader, peak line, Preferences duration). Selection: touching a fader or pan selects that track (an open editor follows; a closed one stays closed); clicking the meter or an empty part of the column selects it and opens the editor. With the mixer and the song panel both open the window needs more room and widens itself when it can. Bypassed look: faint stripes on the column. LFO section as today ("green outline on the row's fader and pan"). The master volume is the toolbar's volume slider (one sentence, link to Getting started). Drop the effect-buttons and MASTER-strip sections.
  - **Shortcuts:** the Cmd+Shift+M row reads `| Cmd+Shift+M | Show or hide the mixer |`.
  - **Getting started** line 39: "**Mixer** shows or hides the mixer column on the track rows (Cmd+Shift+M)." **Grid** line 59: drop "The same buttons are in the Mixer", add that the mixer column sits at the row's right end, with a link. **FX** line 27: "its mixer column"; remove the "Effects in the Mixer" section (lines 92 to 94). **LFO routing** lines 26 and 61: the row's fader, pan dial and pan spread bar. **About** line 17: drop the Mixer from the list of **?** buttons.
  - **UI_GUIDELINES:** line 399 (Mixer: the whole `MixerColumn`, light stripes; no master strip), 628 (only `ContentView` sets `\.assignFocus`; the grid's dimming lives in the rows so the column's targets stay live), 685, 701 and 705 (replace the window paragraph with a "Mixer column" entry: order, widths from `MainWindowLayout`, hover-only readout, the two selection callbacks, stock green / yellow / red meters, slide from trailing, Reduce Motion), 711 (no help button for the column; the page is reached from the manual, like the song panel's), 731, 888 and 904 (per-track meters are now in the main grid), 923 and 940 (Mixer is a toggle). Name `MainWindowLayout.minimumWidth` as the one place the window minimum is computed.
  - **testing.md:** rows for `MainWindowLayoutTests`, `MainWindowTests` (hosted `ContentView`, `LayoutProbe`, synthetic events, screen-guarded widths) and `MixerColumnTests`, and a note in the CI section: the grown-minimum tests skip on a screen narrower than `MainWindowLayout.minimumWidth(mixerShown: true, songPanelShown: true)` (the CI runner), so the machine that runs the gate must have a screen at least that wide.
  - **2026-04-21 design:** first line under the title: "> Superseded for placement by `2026-12-24-mixer-in-main-window-design.md`: the mixer is now a column on the grid rows; the standalone window is gone."
  - **2026-12-24 design:** status line becomes "Status: built 2026-12-24 (issue #12), on the loop branch; see the plan `2026-12-24-mixer-in-main-window-plan.md`."
  - The batch-report lines from Task 3 (the unity detent, for a possible veto) and this one go to the loop's batch report.
  - No `ReleaseNotes.swift` change; the release-note line (the mixer moved into the main window; the Mixer button and Cmd+Shift+M show and hide it) is for the loop's batch report.

- [ ] **Step 4: Run** `swift test --filter "ManualCompletenessTests|ManualContextHelpTests|ManualBookTests|ManualMarkdownTests|ManualSearchTests"` and `rg -n -i "mixer window" Sources docs --glob '!docs/plans/**' --glob '!docs/DONE.md'` (expected: no hits). Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Manual docs Tests/GroovyBoxTests/ManualCompletenessTests.swift
git commit -m "docs: mixer column in the manual and guidelines" -m "Closes #12"
```

---

## After the last task

Run the `groovy-verify` gate (build with the strict flags, full suite, `AudioThreadSafetyTests`, Xcode project sync, emoji scan; no release benchmark: no DSP change).
