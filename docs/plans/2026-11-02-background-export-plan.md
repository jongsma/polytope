# Background Export with Progress Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Audio exports render and write off the main thread with a progress bar and Cancel in the transport toolbar, producing the same files as today, sample for sample.

**Architecture:** `OfflineRender` gains an overload that reports rendered frames to, and polls a cancel flag on, a lock-protected `ExportProgress` between blocks (output unchanged). `BackgroundExport.run` renders and writes on a `Task.detached(priority: .utility)`. A main-actor, app-level `ExportController` (singleton, like `WhatsNewPresenter.shared`) takes the snapshot on the main thread, owns the phase (idle / rendering / writing / finished), polls the progress at 10 Hz, keeps the export window's last choices for the session and presents the failure alert. The toolbar shows a small status item driven by the controller; an app delegate asks before quitting during a render.

**Tech Stack:** Swift 6 strict concurrency, SwiftUI, AppKit (`NSAlert`, `NSWorkspace`, `NSApplicationDelegateAdaptor`), `OSAllocatedUnfairLock`, Swift Testing.

**Spec:** `docs/plans/2026-11-02-background-export-design.md` (approved; binding).

## Global Constraints

- macOS 14+ (no `Synchronization.Atomic`, it needs macOS 15), Swift 6, no external dependencies.
- The live audio callback is not touched: no allocation, locks or observation added to it; the live engine is never paused or reset.
- An export produces the same files as today, sample for sample; every existing export test stays green unchanged.
- Labels, verbatim: "Exporting mix...", "Exporting stems...", "Writing...", "Exported to <folder name>", "Reveal in Finder", "Export failed", quit prompt "An export is still running. Quit and cancel it?". ASCII "...", no emojis.
- User-facing name is Polytope; code names stay GroovyBox.
- New source files: run `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same task.
- Commit prefixes `feat:` (`test:` for test-only tasks), first line under 70 chars, ending with the session's attribution lines.
- Fonts via `.mono(...)`; colours via `@Environment(\.theme)` / semantic colours (`docs/UI_GUIDELINES.md`).

## Rulings

- Ruling: `ExportSnapshot` becomes `final class ExportSnapshot: @unchecked Sendable` (doc: owned by exactly one render; never touched by the caller after it is handed over) — the codebase already marks its DSP classes this way (`FilterBank`, `LFO`, `StreamingVoices`) and the builder check found the snapshot fully private — cost if wrong: a data race only if a caller keeps using a handed-over snapshot, which no code path does.
- Ruling: progress and cancel go through one `ExportProgress` object guarded by `OSAllocatedUnfairLock`, updated once per 512-frame block — the render is not on the audio thread, so a lock is allowed, and `Atomic` needs macOS 15 — cost if wrong: negligible lock overhead per block.
- Ruling: the toolbar polls `ExportProgress` at 10 Hz from a main-actor task instead of the render hopping to the main actor per block — bounded main-thread work, meets "a few times per second" — cost if wrong: the bar lags by up to 100 ms.
- Ruling: progress budget = dry: `N`; LOOP: `N * max(1, ceil(cap / N))` warm-up frames (cap = `loopWarmUpCapSeconds * Const.sampleRate`) plus `N` for the recorded pass; RING OUT: `N + ringOutCapSeconds * Const.sampleRate`. Early warm-up convergence jumps to the warm-up budget; an early RING OUT end jumps to 1. `ExportProgress` stores `max(old, new)`, so the fraction never decreases — as the spec's call says — cost if wrong: a bar that sits low then jumps, by design.
- Ruling: the bar shows render fraction 0...1; during the write it stays full with the label "Writing..." and Cancel disabled — the spec gives the write no measure and it takes seconds — cost if wrong: none visible.
- Ruling: `ExportProgress.beginWriting() -> Bool` is the single commit point: it returns false if cancel came first (export ends cancelled, nothing written); after it returns true, `cancel()` is ignored — closes the race between Cancel and the end of the render — cost if wrong: a late Cancel writes the files, as the spec accepts.
- Ruling: rendering and writing both run in the detached task; only the snapshot, phase changes and the alert are on the main actor — `ExportWriter` / `AudioExporter.write` use only Foundation / AudioToolbox — cost if wrong: none; writing on main would freeze for seconds.
- Ruling: the controller is `ExportController.shared` (main actor); tests construct their own instances — the spec puts export state at app level and the app delegate needs it — cost if wrong: a refactor to environment injection later.
- Ruling: the "Export failed" alert is an `NSAlert`, as a sheet on `WeakWindowRef.main.window` when visible with no attached sheet, else `runModal()` — the `NewPatternAlert` pattern, one code path for both cases — cost if wrong: none.
- Ruling: MIDI export keeps its current synchronous path and the sheet's own alert; it gets no finish message — the spec's non-goal; smallest UI — cost if wrong: MIDI shows no "Exported to" message.
- Ruling: the finish message clears after 4 s, on Reveal in Finder, on a click on the message, or when a new export starts — "until the next click in the transport" is approximated by a click on the item itself; detecting any toolbar click would need an event monitor — cost if wrong: the message lingers up to 4 s after an unrelated toolbar click.
- Ruling: Reveal in Finder selects the mix file, or for stems selects the chosen folder — one URL, no per-stem bookkeeping — cost if wrong: one more click to open the folder.
- Ruling: the status item sits in the navigation toolbar group right after the Export button and exists only while not idle, so the idle toolbar is unchanged — uncluttered — cost if wrong: layout tweak.
- Ruling: Export button disabled while rendering or writing (this also disables Cmd+E, whose shortcut is on that button); no menu item added — spec's call — cost if wrong: none.
- Ruling: quit during render asks; Quit cancels and returns `.terminateNow`; during writing `applicationShouldTerminate` returns `.terminateLater` and the controller calls `NSApp.reply(toApplicationShouldTerminate: true)` when the write ends — spec's call — cost if wrong: none.
- Ruling: the export window's choices live in `ExportController.settings` (`ExportSettings`), seeded from `Preferences` on first use; `ExportView` binds to them instead of `@State`; the existing TAIL -> `Preferences.defaultExportTail` write stays — spec's call, smallest change — cost if wrong: none.

- Ruling (plan review 1): `ExportController.cancel()` returns `Bool` (true only if it took effect, i.e. `ExportProgress.cancel()` came before `beginWriting()`; `ExportProgress.cancel()` returns `Bool` too); `quitDecision` reads `progress.isWriting` / the live progress directly, not the polled phase; after the user picks Quit, `cancel() == false` means the write has begun, so the delegate sets `replyToTerminateWhenDone = true` and returns `.terminateLater` — the render can reach `beginWriting` while the modal quit alert is up — cost if wrong: a half-written file on quit.
- Ruling (plan review 2): `mainActorRunsDuringRender` proves the render was running: `onReport` sets a `renderStarted` flag in a locked box before it waits; the main-actor task records that flag before signalling, and the test expects it true — otherwise the test passes with the render on main — cost if wrong: a test that proves nothing.
- Ruling (plan review 3): with `replyToTerminateWhenDone` set, every completion (finished, failed, cancelled) calls `NSApp.reply(toApplicationShouldTerminate: true)`; a failure while quitting skips the alert (the app is quitting; the write's own clean-up already ran) and never uses a sheet — cost if wrong: the app never quits, or a sheet blocks termination.
- Ruling (plan review 4): the sheet's Export button is also disabled for audio formats while `controller.isBusy` (MIDI stays enabled) — so a second window's sheet cannot start an export that `start` silently refuses — cost if wrong: none.
- Ruling (plan review 5): the toolbar holds `if controller.phase != .idle { ExportStatusItem(controller:) }` inside the `.navigation` group, so the idle toolbar is unchanged (the item itself no longer handles idle); added to the hand check — cost if wrong: none.

## Questions for the user

None.

## Review Focus

1. Cancel pressed in the same instant the render finishes: must end either cancelled with no file or finished with files, never a half state or a stuck Export button (Task 2 `beginWriting` tests, Task 4 cancel test).
2. A failed write while no main window is open: the alert must still appear (app-modal) and Export must be enabled afterwards (Task 4 failure test pins phase idle and the presenter call; app-modal path hand-checked).
3. Starting a second export while one runs (Cmd+E in another window, double click): must be refused, not run two (Task 4 `startWhileRunningIsRefused`).
4. Edits, Open preset or New Pattern right after Export: must not change the running export (Task 4 `editsAfterStartDoNotChangeAudio`).
5. Quit during the short write step: must wait, then quit, leaving complete files (Task 4 `quitDecision` per phase; the reply hand-checked).

---

### Task 1: Pin today's synchronous export output

**Files:**
- Create: `Tests/GroovyBoxTests/BackgroundExportTests.swift`

**Interfaces:**
- Produces (test-side, used by Tasks 2-4): `BackgroundExportTests.Case` (`.mixLoopWav16`, `.stemsRingOutWav24`, `.mixDryAiff16`), `static func snapshot(_ c: Case) -> ExportSnapshot` (via `ExportTestSupport.snapshot(pattern: CleanupRenderIdentityTests.guardPattern(), dry:)`), `static func syncExport(_ c: Case, into dir: URL) -> ExportOutcome` (today's path: `OfflineRender.render(snap, trackIndices: all 6, length: .longestTrack, repetitions: 1, tail:, output:)` then `ExportWriter.writeMix` / `writeStems`), `static func fileHash(_ c: Case, dir: URL) -> UInt64` (FNV-1a 64 over the bytes of each written file, in track order), `static func expected(_ c: Case) -> UInt64` (the pinned constants), `static func tempDir() -> URL`.

- [ ] **Step 1: Write the tests** — suite `@Suite("Background export") @MainActor struct BackgroundExportTests`. Cases: mix LOOP WAV 16-bit (with FX); stems RING OUT WAV 24-bit (with FX); mix BYPASS FX AIFF 16-bit. Test `syncPinned(_ c: Case)` (parameterised): `syncExport` into a fresh temp dir, `#expect(outcome.succeeded)`, assert each written file is non-silent (re-render the buffers and check peak > 1e-3, as `CleanupRenderIdentityTests.expectAudible`), `#expect(fileHash == expected(c), "got 0x...")` printing the hash. Constants start as `0`.
- [ ] **Step 2: Run, record** — `swift test --filter BackgroundExportTests`; it fails printing three hashes; paste them into `expected(_:)`. Run twice more; must pass both times (header bytes deterministic). If the hash differs between runs, hash the decoded samples (`AVAudioFile` read) instead and note it in the doc comment.
- [ ] **Step 3: Commit** — no `Sources/` change in this commit. `git add Tests/GroovyBoxTests/BackgroundExportTests.swift && git commit -m "test: pin synchronous export files before background export"`

### Task 2: `ExportProgress` and progress / cancel in `OfflineRender`

**Files:**
- Create: `Sources/GroovyBox/Export/ExportProgress.swift`
- Modify: `Sources/GroovyBox/Export/OfflineRender.swift` (both `render` entry points, `Pass` mode loops and `block`)
- Create: `Tests/GroovyBoxTests/ExportProgressTests.swift`
- Modify: `GroovyBox.xcodeproj` (xcodegen)

**Interfaces:**
- Produces:
  - `final class ExportProgress: @unchecked Sendable` — `init(onReport: (@Sendable (Double) -> Void)? = nil)`; `var fraction: Double { get }` (0...1, never decreases); `func report(rendered: Int, of total: Int)` (stores `max(old, min(1, rendered/total))`, then calls `onReport(fraction)` synchronously on the calling thread, outside the lock); `@discardableResult func cancel() -> Bool` (false once `beginWriting()` returned true); `var isCancelled: Bool { get }`; `func beginWriting() -> Bool`; `var isWriting: Bool { get }`. State behind `OSAllocatedUnfairLock`.
  - `OfflineRender.render(_:trackIndices:length:repetitions:tail:output:progress: ExportProgress?) -> [StereoBuffer]?` and the `steps:` twin with the same trailing `progress:` label (required, no default). `nil` means cancelled. The existing signatures stay and call the new ones with `progress: nil` (`?? []` is unreachable there).

- [ ] **Step 1: Write the failing tests** (`@Suite("Export progress") @MainActor`), each collecting reports through `onReport` into a lock-protected array:
  - `fractionNeverDecreases`: `report(rendered: 50, of: 100)`, then `report(rendered: 10, of: 100)` -> `fraction == 0.5`.
  - `beginWritingAfterCancelFails`: `cancel()` then `beginWriting() == false`; fresh progress: `beginWriting() == true`, then `cancel() == false`, `isCancelled == false`, `isWriting == true`.
  - `monotonicDry`, `monotonicLoopConvergesEarly`, `monotonicRingOutEndsEarly`: render `BackgroundExportTests.snapshot(.mixDryAiff16 / .mixLoopWav16 / .stemsRingOutWav24)` with a progress; assert reports non-empty, every report >= the previous, first < 0.2, last == 1. Loop: some consecutive pair differs by > 0.5 (the warm-up jump: 2 s pattern vs 15-pass budget). RING OUT: the report before the last is < 0.5 (tail ends long before the 30 s cap).
  - `progressDoesNotChangeOutput`: for each case, buffers rendered with a progress equal (`==` on samples, all channels) buffers rendered with the old overload from a second snapshot.
  - `cancelMidRenderReturnsNil`: `onReport` calls `cancel()` on the first report (capture the progress through a small `final class Box: @unchecked Sendable { var p: ExportProgress? }`); `render(... progress:)` returns `nil`; for LOOP and RING OUT, `reports.count` stays below 5 (stops within a few blocks).
- [ ] **Step 2: Run** `swift test --filter ExportProgressTests` — fails to compile (no `ExportProgress`).
- [ ] **Step 3: Implement `ExportProgress`** in the new file, then the overloads. In `Pass`: an `ExportProgress?`, a `total` frames budget per the Rulings, a `func reportProgress(_ frames: Int)`, and a `cancelled` check at the top of every block in `renderDry`, `loopPass` / `renderLoop` and `renderRingOut` that unwinds the mode and makes `render` return `nil`. Reported frames: dry and RING OUT report `rendered`; LOOP reports `rendered` during warm-up, then `warmBudget + (rendered - renderedAtRecordStart)` during the recorded pass; every mode reports `total` at the end. The empty-selection / zero-length guard reports `1 of 1`. No change to what is rendered or recorded.
- [ ] **Step 4: Run** `swift test --filter "ExportProgressTests|BackgroundExportTests|OfflineRenderTests|CleanupRenderIdentityTests|AudioExporterTests"` — all pass; then `xcodegen generate`.
- [ ] **Step 5: Commit** — `git add Sources/GroovyBox/Export/ExportProgress.swift Sources/GroovyBox/Export/OfflineRender.swift Tests/GroovyBoxTests/ExportProgressTests.swift GroovyBox.xcodeproj && git commit -m "feat: report export progress and allow cancel between blocks"`

### Task 3: `BackgroundExport` — render and write off the main thread

**Files:**
- Create: `Sources/GroovyBox/Export/BackgroundExport.swift`
- Modify: `Sources/GroovyBox/Export/ExportSnapshot.swift` (`@unchecked Sendable` + doc line)
- Modify: `Tests/GroovyBoxTests/BackgroundExportTests.swift`
- Modify: `GroovyBox.xcodeproj` (xcodegen)

**Interfaces:**
- Consumes: `ExportProgress`, `OfflineRender.render(...progress:)` (Task 2).
- Produces:
  - `struct ExportRequest: Sendable, Equatable { enum Destination: Sendable, Equatable { case mix(URL), stems(folder: URL) }; var trackIndices: [Int]; var length: ExportLengthChoice; var repetitions: Int; var tail: ExportTail; var dry: Bool; var format: AudioExportFormat; var destination: Destination; var output: OfflineRender.Output { get } }` (`AudioExportFormat` gains `Sendable, Equatable` if the compiler asks).
  - `enum ExportResult: Sendable, Equatable { case finished(ExportOutcome), cancelled }`
  - `enum BackgroundExport { static func run(_ snapshot: ExportSnapshot, _ request: ExportRequest, progress: ExportProgress) async -> ExportResult }` — awaits `Task.detached(priority: .utility)` that renders; `nil` -> `.cancelled`; `progress.beginWriting() == false` -> `.cancelled`; else `ExportWriter.writeMix(buffers[0], to:)` or `writeStems(_, into:)` -> `.finished(outcome)`.

- [ ] **Step 1: Write the failing tests** in `BackgroundExportTests`:
  - `backgroundBitIdentical(_ c: Case)` (parameterised): `await BackgroundExport.run(snapshot(c), request(c, dir), progress: ExportProgress())` -> `.finished` with `succeeded`; `fileHash(c, dir) == expected(c)`.
  - `mainActorRunsDuringRender`: progress whose `onReport` on the first report sets `renderStarted = true` in a locked box (plan review 2), then waits on a `DispatchSemaphore` (timeout 10 s, records whether it timed out); start `let t = Task { await BackgroundExport.run(...) }`; then schedule `await Task { @MainActor in semaphore.signal() }.value` (a new main-actor task that first records `renderStarted` into a local); `await t.value` is `.finished`; `#expect(!timedOut)` and `#expect(recordedRenderStarted)` — the render was running and waited for the main actor, which could not run if the render held it.
  - `cancelWritesNothing`: mix case to `dir/out.wav`; `onReport` cancels on the first report; result `.cancelled`; `!FileManager.default.fileExists(atPath:)`; stems case: folder contents empty.
- [ ] **Step 2: Run** `swift test --filter BackgroundExportTests` — fails to compile.
- [ ] **Step 3: Implement** `BackgroundExport.swift` and the `ExportSnapshot` conformance; `xcodegen generate`.
- [ ] **Step 4: Run** `swift test --filter BackgroundExportTests` — pass; `swift build` has no new concurrency warnings.
- [ ] **Step 5: Commit** — `feat: render and write exports on a background task`

### Task 4: `ExportController` — app-level export state

**Files:**
- Create: `Sources/GroovyBox/Export/ExportController.swift` (controller, `ExportSettings`, `ExportAlerts`)
- Create: `Tests/GroovyBoxTests/ExportControllerTests.swift`
- Modify: `GroovyBox.xcodeproj` (xcodegen)

**Interfaces:**
- Consumes: `BackgroundExport.run`, `ExportRequest`, `ExportResult`, `ExportProgress`.
- Produces:
  - `struct ExportSettings: Equatable { var selectedTracks: Set<Int>; var format: String; var lengthChoice: ExportLengthChoice; var repetitions: Int; var exportMode: String; var bypassFX: Bool; var tail: ExportTail; @MainActor static func defaults(_ p: Preferences) -> ExportSettings }` (all tracks, `.longestTrack`, 1, and the four Preferences defaults — what `ExportView` starts from today).
  - `@MainActor @Observable final class ExportController`:
    - `static let shared`; `init(preferences: Preferences = .shared)`
    - `enum Phase: Equatable { case idle, rendering, writing, finished(reveal: URL, folderName: String) }`
    - `private(set) var phase: Phase`, `private(set) var fraction: Double`, `private(set) var output: OfflineRender.Output`, `var settings: ExportSettings` (lazy-seeded at init), `var isBusy: Bool { rendering || writing }`
    - `var label: String { get }` — rendering: "Exporting mix..." / "Exporting stems..."; writing: "Writing..."; finished: "Exported to \(folderName)"; idle: "".
    - `var presentFailure: @MainActor (ExportOutcome) -> Void` (default `ExportAlerts.presentFailure`), `var finishMessageSeconds: Double = 4`
    - `@discardableResult func start(engine: SequencerEngine, request: ExportRequest) -> Task<ExportResult, Never>?` — nil if busy or no `setupPublisher`; else `publisher.waitUntilIdle()`, `engine.makeExportSnapshot(dry: request.dry)`, then `start(snapshot:...)`.
    - `@discardableResult func start(snapshot: ExportSnapshot, request: ExportRequest, progress: ExportProgress = ExportProgress()) -> Task<ExportResult, Never>?` — nil if busy; sets `.rendering`, fraction 0, starts the 10 Hz poll (copies `progress.fraction`, switches to `.writing` once `progress.isWriting`), runs `BackgroundExport.run`, then on the main actor: `.cancelled` -> `.idle`; failed outcome -> `.idle` and `presentFailure(outcome)`; success -> `.finished` (mix: reveal the file, folder name of its parent; stems: the folder and its name), auto-cleared after `finishMessageSeconds` unless replaced. Returns the task (its value is the result, after the phase is set).
    - `@discardableResult func cancel() -> Bool` (only while rendering; returns `progress.cancel()`, false once writing has begun), `func dismissFinished()`, `func revealInFinder()` (`NSWorkspace.shared.activateFileViewerSelecting([url])`, then dismiss)
    - `enum QuitDecision { case now, askToCancel, waitForWrite }`, `var quitDecision: QuitDecision` (from the running export's `ExportProgress` directly: no export -> `.now`; `progress.isWriting` -> `.waitForWrite`; else `.askToCancel`); `var replyToTerminateWhenDone = false` (when set, every completion — finished, failed, cancelled — calls the injectable `var replyToTerminate: @MainActor () -> Void` (default `NSApp.reply(toApplicationShouldTerminate: true)`) and a failure skips `presentFailure`).
  - `enum ExportAlerts { @MainActor static func failure(_ o: ExportOutcome) -> NSAlert` (messageText "Export failed", informativeText `o.alertMessage`, one "OK" button); `@MainActor static func presentFailure(_ o: ExportOutcome)` (sheet on `WeakWindowRef.main.window` if visible and no attached sheet, else `runModal()`; never called while quitting); `@MainActor static func quitDuringExport() -> NSAlert` (messageText "An export is still running. Quit and cancel it?", buttons "Cancel" (Return) then "Quit") }`

- [ ] **Step 1: Write the failing tests** (`@Suite("Export controller") @MainActor`), each with its own `ExportController()`, `presentFailure` replaced by a recorder, and `BackgroundExportTests` helpers:
  - `successFinishesWithFolderName`: mix to `dir/a.wav` -> result `.finished`, `phase == .finished(reveal: dir/a.wav, folderName: dir.lastPathComponent)`, `label == "Exported to \(dir.lastPathComponent)"`, `isBusy == false`; with `finishMessageSeconds = 0.05`, after 0.2 s `phase == .idle`.
  - `startWhileRunningIsRefused`: progress whose first report blocks on a semaphore; second `start` returns nil; signal; first finishes; a third `start` returns non-nil.
  - `cancelLeavesNoFileAndAllowsRestart`: first report blocks until the test calls `controller.cancel()` and signals; result `.cancelled`, `phase == .idle`, no file; a new `start` returns non-nil and finishes.
  - `failureShowsAlertAndGoesIdle`: mix into a missing folder -> recorder got one outcome with one failure, `phase == .idle`.
  - `editsAfterStartDoNotChangeAudio`: `OfflineRenderTests.makeRig(hits: ["kick": [0,4,8,12], "snare": [4,12]])`; reference: sync render + `ExportWriter.writeMix` from that engine into `dirA`; `start(engine:request:)` to `dirB`; immediately `rig.engine.patternView.clearAll()` and `rig.engine.setBPM(90)`; await; files in `dirA` and `dirB` have equal bytes.
  - `labels`: rendering mix / stems and writing labels equal the Global Constraints strings (drive via a blocked first report, and a progress after `beginWriting()` polled once).
  - `quitDecisionPerPhase`: idle `.now`; rendering `.askToCancel`; writing `.waitForWrite` (drive with a progress whose `beginWriting()` is called by the test while the first report is blocked, then `quitDecision` read before releasing); finished `.now`.
  - `cancelAfterWritingBeganReturnsFalse` (plan review 1): first report blocks; test calls `progress.beginWriting()`, then `controller.cancel() == false`; release; result `.finished`, file exists and matches.
  - `replyOnEveryCompletionWhileQuitting` (plan review 3): with `replyToTerminateWhenDone = true` and `replyToTerminate` a counter: a success, a failure (missing folder) and a cancel each call it once; the failure does not call `presentFailure`.
  - `alertTexts`: `ExportAlerts.failure(...)` title and text; `quitDuringExport()` title and button titles in order.
  - `settingsSeededFromPreferences`: a fresh controller's `settings == ExportSettings.defaults(.shared)`; changing `settings.repetitions` persists on the instance.
- [ ] **Step 2: Run** `swift test --filter ExportControllerTests` — fails to compile.
- [ ] **Step 3: Implement** `ExportController.swift`; `xcodegen generate`.
- [ ] **Step 4: Run** `swift test --filter "ExportControllerTests|BackgroundExportTests"` — pass, run three times to check for flakiness.
- [ ] **Step 5: Commit** — `feat: add app-level export controller with progress and cancel`

### Task 5: Wire the UI — export sheet, toolbar status, quit guard, docs

**Files:**
- Modify: `Sources/GroovyBox/Export/ExportView.swift` (bind to `controller.settings`; audio path starts the background export and closes the sheet; MIDI path unchanged)
- Modify: `Sources/GroovyBox/ContentView.swift:153-163` (drop the `default*` arguments, pass `ExportController.shared`)
- Modify: `Sources/GroovyBox/Views/TransportToolbar.swift` (status item after Export; Export disabled while busy)
- Create: `Sources/GroovyBox/Views/ExportStatusItem.swift`
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift` (`@NSApplicationDelegateAdaptor(AppDelegate.self)`; `final class AppDelegate: NSObject, NSApplicationDelegate` in the same file)
- Modify: `docs/UI_GUIDELINES.md` ("Native toolbar for transport": the export status item), `README.md` (Export tree: new files), `docs/testing.md` (rows for the three new suites)
- Modify: `GroovyBox.xcodeproj` (xcodegen)

**Interfaces:**
- Consumes: `ExportController` (Task 4) — `shared`, `settings`, `phase`, `fraction`, `label`, `isBusy`, `start(engine:request:)`, `cancel()`, `dismissFinished()`, `revealInFinder()`, `quitDecision`, `replyToTerminateWhenDone`, `ExportAlerts.quitDuringExport()`.
- Produces: `struct ExportView` init `(patternView:setupPublisher:engine:controller:isPresented:)` (the four `default*` params removed); `struct ExportStatusItem: View { let controller: ExportController }`.

- [ ] **Step 1: ExportView** — replace the seven `@State` choices with `@Bindable var controller: ExportController` and `$controller.settings.<field>`; keep `failedExport` for MIDI only. `exportAudio`: after the panel returns OK, build `ExportRequest` (`length: effectiveLength`, `dry: bypassFX`, destination `.mix(url)` / `.stems(folder:)`), call `controller.start(engine:request:)`, then `isPresented = false`. Remove the local `render` / `finish` for audio. The Export button is `.disabled(selectedTracks.isEmpty || (format != "MIDI" && controller.isBusy))` (plan review 4).
- [ ] **Step 2: ExportStatusItem** — shown only for non-idle phases (the toolbar decides, plan review 5). Rendering / writing: `ProgressView(value: controller.fraction)` (`.progressViewStyle(.linear)`, width 90), the label in `.mono(.caption)` secondary, and a borderless `xmark.circle.fill` button calling `cancel()`, `.disabled(phase != .rendering)`, tooltip outside `.disabled` "Cancel export" / "Writing cannot be cancelled", `accessibilityLabel("Cancel export")`; the item's `accessibilityLabel` is the label plus the percentage. Finished: the label (tap dismisses) and a small `.bordered` "Reveal in Finder" button.
- [ ] **Step 3: TransportToolbar** — Export button `.disabled(ExportController.shared.isBusy)` with its tooltip outside `.disabled`; `if ExportController.shared.phase != .idle { ExportStatusItem(controller: .shared) }` right after it inside the `.navigation` group, so the idle toolbar is unchanged (plan review 5).
- [ ] **Step 4: AppDelegate** — `applicationShouldTerminate`: `.now` -> `.terminateNow`; `.askToCancel` -> run `ExportAlerts.quitDuringExport()`; Quit -> if `cancel()` returns true `.terminateNow`, else (writing began while the alert was up) set `replyToTerminateWhenDone = true` and `.terminateLater` (plan review 1); Cancel -> `.terminateCancel`; `.waitForWrite` -> set `replyToTerminateWhenDone = true`, return `.terminateLater`. The existing `willTerminate` session save stays.
- [ ] **Step 5: Docs** — UI_GUIDELINES: one paragraph under "Native toolbar for transport" (status item appears only while an export is active, after Export; linear bar, label, Cancel; finish message with Reveal for 4 s). README tree lines for `ExportProgress.swift`, `BackgroundExport.swift`, `ExportController.swift`, `ExportStatusItem.swift`. testing.md rows for `BackgroundExportTests`, `ExportProgressTests`, `ExportControllerTests`.
- [ ] **Step 6: Verify** — `xcodegen generate`; `swift build` (no warnings added); `swift test` (full suite green, `AudioThreadSafetyTests` included); `rg -n '[^\x00-\x7F]' <changed files>` shows no emoji.
- [ ] **Step 7: Commit** — `feat: export in the background with progress in the toolbar`

Hand check in the batch test (not automated): the idle toolbar looks exactly as before; the sheet's Export is disabled for audio while an export runs; start a 10-minute Full cycle stems export while playing and editing; bar moves, playback smooth, Cancel stops it; finish message and Reveal; Export failed to a read-only folder with the main window closed (app-modal); Quit during render asks, during write waits.
