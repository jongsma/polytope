# What's New Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A small "What's New in Polytope" window that opens once the first time a Mac launches a new build. It lists what changed since the build that Mac last opened and the current build's known issues, and Help > What's New in Polytope reopens it at any time.

**Architecture:** Swift only, UI thread, no audio-thread or C++ change. Pure value types (`BuildID`, `ReleaseNoteEntry`, `WhatsNewSelection`) and pure functions (`WhatsNew.launchDecision`, `WhatsNew.helpSelection`) decide what to show. The notes are a Swift array (`ReleaseNotes.all`). A `WhatsNewStore` protocol wraps `UserDefaults` and is injected. One `@MainActor @Observable WhatsNewPresenter` holds the selection and runs the launch check at most once per process. `ContentView` calls the presenter when `engine.isReady` turns true. A SwiftUI `Window` scene shows the notes, and a `HelpCommands` group adds the menu item.

**Tech Stack:** Swift 6, SwiftUI `Window` / `Commands` / `openWindow` / `dismissWindow`, Foundation `UserDefaults`, Swift Testing (`@Suite`, `@Test`, `#expect`).

**Spec:** `docs/plans/2026-10-31-whats-new-design.md` (approved 2026-10-31). It is binding. This plan settles its "Left to the builder" items (below).

## Global Constraints

- macOS 14+, Swift 6, SwiftUI `@Observable`, no external dependencies. The sandbox needs nothing new: `UserDefaults` only, no file access, no network.
- **Naming:** user-facing text says "Polytope" (window title "What's New in Polytope", menu item "What's New in Polytope"). Code says GroovyBox. Never change the bundle id, the session folder or the `.groovy` extension.
- **Notes copy:** user-facing language, no internal names (GroovyBox, GroovyDSP, C++, seedTap, branch names, test or type names), no emojis. Markdown inline styling only, rendered by `Text(LocalizedStringKey(item))`.
- **"Build"** = `CFBundleShortVersionString` + `CFBundleVersion`, compared numerically: the version components first, then the build number.
- **Never blocks, never nags:** the window is a normal window and never modal. It opens on launch only when the current build is newer than the recorded one and has an entry. The launch check is one comparison plus one `UserDefaults` read and at most one write. Nothing runs on the audio thread.
- **Dev builds:** `swift run` / `swift test` have no usable bundle version. Production code reads `Bundle.main` only in `WhatsNewPresenter.shared`, and tests never touch `.shared` or `UserDefaults.standard`: they inject a store, a `BuildID?` and the notes.
- **Xcode project:** `GroovyBox.xcodeproj` is generated from `project.yml` by `xcodegen generate`, and both are committed (CLAUDE.md). The pbxproj lists every source file and carries `CURRENT_PROJECT_VERSION` / `MARKETING_VERSION`. Any task that adds a file under `Sources/GroovyBox/` or edits `project.yml` must run `xcodegen generate` and commit the regenerated project in the same commit.
- **UI:** follow `docs/UI_GUIDELINES.md`. Fonts are `Font.mono(_:weight:)` (`Sources/GroovyBox/Theme/Typography.swift`). Use semantic colours (`Color.primary` / `.secondary`) and `.regularMaterial` chrome like `MixerWindow`. Inject `\.theme` and `preferredColorScheme` like the Mixer and LFO Routing scenes.
- **Commits:** `feat:` / `test:` / `docs:` / `chore:`, first line under 70 characters, no emojis, ending with exactly:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  `Claude-Session: https://claude.ai/code/session_01HiGG4KQyfgyzwJPQfmYSW3`
- **Branch:** `feat/whats-new` in `/Users/grandcru/git/groovy-box-wt/whats-new`. Do not push unless the user asks.

## Decisions on "Left to the builder"

1. **Window size and type:** `defaultSize(width: 480, height: 560)`, minimum content 420 x 320, `.windowResizability(.contentMinSize)`, `.defaultPosition(.center)`. Content padding is 20 pt; the button bar padding is 12 pt. Typography: title `.mono(.title2, weight: .semibold)`, headline line `.mono(.callout)` in `.secondary`, build heading `.mono(.headline)`, section heading `.mono(.subheadline, weight: .semibold)`, items `.mono(.body)`, each with a bullet (U+2022) in `.secondary`.
2. **Help > What's New shows the current build only.** If the current build has no entry (dev builds, `swift run`), it shows the newest entry. If there are no notes at all, it shows "No release notes in this build."
3. **UserDefaults key** `com.tonefreak.groovybox.whatsNew.lastShownBuild` (the `Preferences` key prefix style). The value is a `String` in `BuildID.description` form, e.g. `"0.8.0 (4)"`. It is read with `BuildID(storageString:)`. An unreadable value counts as nothing recorded (first launch). The version-comparison helper is `BuildID: Comparable`: version components compared as integers, with missing trailing components counted as 0 (`0.8` == `0.8.0`), then the build number.
4. **Downgrade** (current older than recorded): show nothing and keep the recorded build.
5. **Menu placement:** `CommandGroup(replacing: .help)`. The item replaces the system "Polytope Help" item, which only says help is not available because the app has no help book. The system's Help search field stays.
6. **Headline separator:** the spec's ASCII "--" becomes an en dash in the UI: `"Since build 0.8.0 (3) – 2 builds"`. A single build reads `"Build 0.8.0 (4) – 2026-11-02"` (version, number, date). The strings are pinned in Task 3 tests, so a different taste is a one-line change.
7. **Trigger hook:** `ContentView` `.onChange(of: engine.isReady, initial: true)`. `SessionPersistence.restoreOrSeed` runs synchronously in `GroovyBoxApp.init()`, before any view exists, and `isReady` turns true when `initBridge()` finishes, after the main window has appeared. `WhatsNewPresenter.launchCheck()` runs at most once per process, so reopening the main window (`openWindow(id: "main")` from the LFO window) does not show it again.
8. **Build bump:** the first entry is **0.8.0 (4)**. `CURRENT_PROJECT_VERSION` goes from `"3"` to `"4"` in `project.yml`, and `xcodegen generate` is run (the pbxproj holds `CURRENT_PROJECT_VERSION = 3;` twice and must change too). `MARKETING_VERSION` stays `0.8.0` (`docs/TESTFLIGHT.md`: a marketing bump restarts Beta App Review). See Task 0 for the open question about build 3.

## Review Focus

1. **No bundle version, or the wrong one.** Under `swift run` there is no version. Under `swift test`, `Bundle.main` is the xctest runner, whose version is not ours. Expected: nothing is shown or recorded, and tests never read `Bundle.main`. Pinned by `presenterWithoutBuildDoesNothing` (Task 4) and by `BuildID.current(infoDictionary:)` taking the dictionary as a parameter (Task 1).
2. **A stored value that cannot be read** (hand-edited, or a future format). Expected: treated as a first launch, so only the current build is shown, and then overwritten. Pinned by `storeReadsGarbageAsNil` (Task 4).
3. **The main window reopened in the same launch** (closed, then reopened from the LFO window). Expected: no second show. Pinned by `launchCheckRunsOnce` (Task 4).
4. **macOS restores the What's New window at launch** because it was open at quit, before or without the launch check. Expected: it shows the Help selection, never an empty window. Pinned by `presenterStartsWithHelpSelection` (Task 4).
5. **Marketing-version bump with a lower build number** (0.8.0 (4) -> 0.9.0 (1)), and skipped builds without entries. Expected: the newer version shows, and the range counts entries, not numbers. Pinned by `marketingBumpIsNewer` (Task 1) and `skippedBuildsAreCumulative` / `rangeCountsEntriesNotNumbers` (Task 3).

---

### Task 0: Confirm the build baseline (no code change)

**Files:** none.

- [ ] **Step 1: Ask the user** whether 0.8.0 (3) was uploaded, and from which commit or date. `docs/TESTFLIGHT.md` still lists build 3 as "next upload" (spent: 1 and 2), and no "What to Test -- build 0.8.0 (3)" section exists. This plan assumes build 3 shipped, so the first entry is **0.8.0 (4)** and the draft below covers the work after build 2's notes (2026-09-28). If build 3 was never uploaded, the first entry is **0.8.0 (3)**: Task 2 skips the bump, and the entry keeps the same text. If build 3 was uploaded from a commit later than 2026-09-28, remove from the draft whatever it already contained.
- [ ] **Step 2: Run** `swift test` (green, about 10 s) and record the test count as the baseline. Confirm `which xcodegen` resolves. No commit.

### Task 1: `BuildID`

**Files:**
- Create: `Sources/GroovyBox/Models/BuildID.swift`
- Test: `Tests/GroovyBoxTests/WhatsNewTests.swift` (new, `@Suite("What's New") @MainActor struct WhatsNewTests`)
- Regenerate: `GroovyBox.xcodeproj` (`xcodegen generate`)

**Interfaces (produces):**
- `struct BuildID: Comparable, Hashable, Sendable, CustomStringConvertible`
  - `let versionParts: [Int]`, `let build: Int`
  - `init(version: [Int], build: Int)`: non-failable, used by the notes literals.
  - `static func parse(version: String?, build: String?) -> BuildID?`: nil when either is nil, empty, or has a non-integer component (`"0.8.0b"`, `"4.1"` as a build).
  - `static func current(infoDictionary: [String: Any]?) -> BuildID?`: reads `CFBundleShortVersionString` and `CFBundleVersion`.
  - `init?(storageString: String)`: parses `description`.
  - `description`: `"0.8.0 (4)"`. `==`, `hash` and `<` compare the version with trailing zero components dropped, then the build.

- [ ] **Step 1: Write the failing tests:**
  - `parsesBundleStrings`: `parse(version: "0.8.0", build: "4")` == `BuildID(version: [0, 8, 0], build: 4)`. nil for `(nil, "4")`, `("0.8.0", nil)`, `("", "4")`, `("0.8.0b", "4")`, `("0.8.0", "4.1")`.
  - `currentReadsInfoDictionary`: `current(infoDictionary: ["CFBundleShortVersionString": "0.8.0", "CFBundleVersion": "4"])` == 0.8.0 (4). `current(infoDictionary: nil)` and `current(infoDictionary: [:])` are nil.
  - `ordersByVersionThenBuild`: 0.8.0 (3) < 0.8.0 (4); 0.8.0 (10) > 0.8.0 (9) (numeric, not lexical); 0.10.0 (1) > 0.9.0 (5).
  - `marketingBumpIsNewer`: 0.9.0 (1) > 0.8.0 (4).
  - `trailingZerosAreEqual`: `BuildID(version: [0, 8], build: 4) == BuildID(version: [0, 8, 0], build: 4)`, with equal hashes.
  - `storageRoundTrip`: `BuildID(storageString: "0.8.0 (4)")` == 0.8.0 (4), and `description == "0.8.0 (4)"`. nil for `""`, `"0.8.0"`, `"0.8.0 (x)"`, `"garbage"`.
- [ ] **Step 2: Run** `swift test --filter WhatsNewTests`. Expected: it fails to compile (`BuildID` missing).
- [ ] **Step 3: Implement** `BuildID.swift`.
- [ ] **Step 4: Run** `swift test --filter WhatsNewTests` (green), then `xcodegen generate` and `git diff --stat GroovyBox.xcodeproj` (only the new file reference). Run `swift build`.
- [ ] **Step 5: Commit** `feat: BuildID for comparing app builds` (source, test, project).

### Task 2: Release notes data, the first entry and the build bump

**Files:**
- Create: `Sources/GroovyBox/Models/ReleaseNotes.swift`
- Modify: `project.yml` (`CURRENT_PROJECT_VERSION: "4"`; see Task 0)
- Regenerate: `GroovyBox.xcodeproj`
- Test: `Tests/GroovyBoxTests/ReleaseNotesTests.swift` (new, `@Suite("Release notes") struct ReleaseNotesTests`)

**Interfaces:**
- Consumes: `BuildID` (Task 1).
- Produces:
  - `struct ReleaseNoteEntry: Equatable, Sendable { let build: BuildID; let date: String /* "YYYY-MM-DD" */; let new: [String]; let changed: [String]; let knownIssues: [String] }`
  - `enum ReleaseNotes { static let all: [ReleaseNoteEntry] }`: newest first. The file header comment states the rules: one entry per shipped build, newest first, user-facing, "Polytope", no internal names, no emojis. Claude drafts each entry at release time and the user edits it. Known issues are kept as history, but only the newest shown entry's are displayed.

- [ ] **Step 1: Write the failing tests:**
  - `entriesAreNewestFirstAndUnique`: `ReleaseNotes.all` is non-empty and strictly descending by `build`.
  - `everyEntryHasContent`: `new + changed` is non-empty for each entry; no item is empty or only whitespace; `date` matches `^\d{4}-\d{2}-\d{2}$`; dates do not increase going down the list.
  - `projectBuildHasEntry`: read `project.yml` at `URL(fileURLWithPath: #filePath)` with three path components removed, plus `project.yml`. Extract `MARKETING_VERSION: "x"` and `CURRENT_PROJECT_VERSION: "n"` with a regex, build `BuildID.parse(version:build:)`, and expect `ReleaseNotes.all.first?.build` to equal it. (This catches a forgotten entry or bump at release time.)
  - `xcodeprojMatchesProjectYml`: every `CURRENT_PROJECT_VERSION = n;` and `MARKETING_VERSION = x;` in `GroovyBox.xcodeproj/project.pbxproj` equals the `project.yml` values (catches a forgotten `xcodegen generate`).
  - `notesAreUserFacing`: no item contains a scalar with `properties.isEmojiPresentation` or U+FE0F, and none contains (case-sensitive) any of `"GroovyBox"`, `"GroovyDSP"`, `"C++"`, `"seedTap"`, `"feat/"`, `"fix/"`, `"TODO"`, `"Claude"`, `"callback"`.
- [ ] **Step 2: Run** `swift test --filter ReleaseNotesTests`. Expected: it fails to compile.
- [ ] **Step 3: Implement** `ReleaseNotes.swift` with the single entry below (version `[0, 8, 0]`, build 4, date `"2026-10-31"`, to be set to the upload date at Archive). Copy it verbatim; the user edits it before the release. Mark it in the source with `// DRAFT: user edits before Archive (docs/TESTFLIGHT.md)`, and remove that comment once the user has approved the text.
- [ ] **Step 4: Run** `swift test --filter ReleaseNotesTests`. Expected: `projectBuildHasEntry` and `xcodeprojMatchesProjectYml` still fail while the project says 3.
- [ ] **Step 5: Bump** `CURRENT_PROJECT_VERSION` to `"4"` in `project.yml`, run `xcodegen generate`, and check that `grep -c "CURRENT_PROJECT_VERSION = 4;" GroovyBox.xcodeproj/project.pbxproj` gives 2.
- [ ] **Step 6: Run** `swift test --filter ReleaseNotesTests` (green), then `swift test` (green).
- [ ] **Step 7: Commit** `feat: release notes for 0.8.0 (4), bump build to 4` (source, test, `project.yml`, project).

#### Draft entry 0.8.0 (4) (DRAFT, for the user to edit)

Drafted from `main` after build 2's notes (2026-09-28): the commits from 2026-10-02 (step brush) to 2026-10-31 (filter MODEL handovers), the TODO.md Done items and the beta-feedback batch of 2026-10-09.

**New**
- What's New: this window. It opens once the first time you launch a new build and lists what changed since the build you last opened. Reopen it any time from Help > What's New in Polytope.
- Step brush: drag across steps to paint or erase, also across tracks. Clicking a step on a generated track switches it to Manual and keeps its pattern.
- FILL (4/4, 8ths, 16ths, Offbeat, Backbeat, Clear) and SHIFT < > in the Manual panel. SHIFT replaces ROTATE.
- Mutate, Randomise and Back next to ENGINE and RHYTHM: nudge or re-roll the selected track's sound or pattern, and step back through earlier rolls.
- Sound presets: the SOUND menu next to ENGINE saves a track's engine, knobs and FX, and loads them onto any track.
- Edit menu: Undo and Redo for pattern edits (Cmd+Z, Cmd+Shift+Z), Copy Track and Paste Track (Cmd+C, Cmd+V) and Clear Pattern (Cmd+Delete).
- File > New Pattern (Cmd+N) starts again from a blank pattern, after asking.
- Every synth engine now plays live, so an LFO can sweep a Sound knob within a single hit.
- LFOs can drive every Sound knob, every track FX knob, and the track level, pan and pan spread. Each binding has a signed amount, each LFO has BI / UNI polarity, and a binding can be muted without deleting it.
- A new LFO panel with shape buttons, knobs and a live one-bar display.
- A Tune knob (semitones, -12 to +12) on the tonal engines in place of the old pitch knob, and a new pitch section for KarplusStrong.
- New FILTER models on every track and on the master: a Moog-style ladder and the rough SCREAM (CLIP and DIODE voicings), with DRIVE.
- The window title shows the name of the loaded pattern.

**Changed**
- Presets and the last session now keep every track's FX, the MASTER filter, crusher and stutter, and the master bus (compressor, limiter, tape, transformer, valve, console). Older files still open, with defaults for what they did not save.
- Older sessions convert their pitch knobs to Tune and keep their sound.
- Synced LFOs stay locked to the beat instead of slowly drifting.
- Switching the filter MODEL, or switching into NOTCH, while the filter resonates no longer jumps.
- A new Modal reverb starts at a usable tone instead of its lowest setting.
- Cmd+N no longer opens a second main window.
- A damaged or hand-edited preset file can no longer crash Polytope; out-of-range values are clamped on load.

**Known issues**
- Exports apply LFOs on Sound knobs only. LFOs on track FX, level, pan and spread play live but not in the exported file, so an exported filter sweep comes out static.
- Exports do not apply choke groups: the closed hi-hat does not cut the open hi-hat in the file.
- On engines with many knobs the Sound row runs past the panel edge. Scroll it sideways with a trackpad or a horizontal scroll wheel to reach the last knobs and LEVEL.
- If you close the editor while assigning an LFO, the grid stays disabled until you press Escape or the X on the banner.
- Both stems of a Phase or Polyrhythm track play the same noise (most audible on Stochastic).
- In the LFO target list, pan does nothing on Phase and Polyrhythm tracks, and pan spread does nothing on other tracks.

### Task 3: Selection logic (pure)

**Files:**
- Create: `Sources/GroovyBox/Models/WhatsNew.swift`
- Test: `Tests/GroovyBoxTests/WhatsNewTests.swift`
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `BuildID`, `ReleaseNoteEntry` (Tasks 1-2).
- Produces:
  - `struct WhatsNewSection: Equatable, Sendable { let heading: String; let items: [String] }`. Headings are exactly `"New"`, `"Changed"`, `"Known issues"`.
  - `struct WhatsNewGroup: Equatable, Sendable { let title: String /* "0.8.0 (4) – 2026-10-31" */; let sections: [WhatsNewSection] /* New, Changed; empty ones omitted */ }`
  - `struct WhatsNewSelection: Equatable, Sendable { let entries: [ReleaseNoteEntry] /* newest first */; let since: BuildID? }`, with computed:
    - `headline: String`: more than one entry and `since != nil` gives `"Since build \(since) – \(entries.count) builds"`; one entry gives `"Build \(entries[0].build) – \(entries[0].date)"`; none gives `"No release notes in this build."`
    - `groups: [WhatsNewGroup]`: one per entry, in order.
    - `showsGroupTitles: Bool`: `entries.count > 1`.
    - `knownIssues: WhatsNewSection?`: from `entries.first` only; nil when empty.
  - `enum WhatsNewLaunchDecision: Equatable { case none; case show(WhatsNewSelection, record: BuildID) }`
  - `enum WhatsNew`:
    - `static func launchDecision(current: BuildID?, lastShown: BuildID?, notes: [ReleaseNoteEntry]) -> WhatsNewLaunchDecision`. Rules: `current == nil`, or no entry whose build equals `current`, gives `.none`. `lastShown == nil` shows only the current entry (`since: nil`). `lastShown >= current` (same build, or a downgrade) gives `.none`. Otherwise it shows the entries with `lastShown < build <= current`, newest first, `since: lastShown`. Every `.show` records `current`.
    - `static func helpSelection(current: BuildID?, notes: [ReleaseNoteEntry]) -> WhatsNewSelection`: the current build's entry if present, else `notes.first`, else empty; `since: nil`.

Tests use a fixture list (0.8.0 builds 4, 5, 7 and 0.9.0 build 1, each with distinct items and known issues), never `ReleaseNotes.all`.

- [ ] **Step 1: Write the failing tests:**
  - `firstLaunchShowsCurrentOnly`: lastShown nil, current 0.8.0 (7) gives `.show` with entries [7], `since` nil, record 7.
  - `sameBuildShowsNothing`: lastShown 7, current 7 gives `.none`.
  - `skippedBuildsAreCumulative`: lastShown 0.8.0 (4), current 0.8.0 (7) gives entries [7, 5], `headline == "Since build 0.8.0 (4) – 2 builds"`, `knownIssues` equal to build 7's only.
  - `rangeCountsEntriesNotNumbers`: lastShown 0.8.0 (3) (no entry), current 5 gives entries [5, 4], headline "Since build 0.8.0 (3) – 2 builds". lastShown 5, current 7 gives one entry, so the headline is the single-build form.
  - `buildWithoutEntryShowsNothing`: current 0.8.0 (6) gives `.none` (and so records nothing).
  - `unknownBuildShowsNothing`: current nil gives `.none`, with any lastShown.
  - `downgradeShowsNothing`: lastShown 0.9.0 (1), current 0.8.0 (7) gives `.none`.
  - `marketingBumpShowsAcrossVersions`: lastShown 0.8.0 (5), current 0.9.0 (1) gives entries [0.9.0 (1), 0.8.0 (7)].
  - `helpShowsCurrentOnly`: `helpSelection(current: 5, ...)` gives [5]. Current 6 or nil gives [0.9.0 (1)] (newest). Empty notes give entries [] and the "No release notes in this build." headline.
  - `emptySectionsOmitted`: an entry with `new: []` gives a group whose headings are `["Changed"]`. Empty known issues give `knownIssues == nil`.
  - `singleBuildHeadline`: `"Build 0.8.0 (7) – 2026-10-31"` for the fixture date; `showsGroupTitles` false for one entry, true for two.
- [ ] **Step 2: Run** `swift test --filter WhatsNewTests`. Expected: it fails to compile.
- [ ] **Step 3: Implement** `WhatsNew.swift` (types and `enum WhatsNew` only; the store and presenter come in Task 4).
- [ ] **Step 4: Run** `swift test --filter WhatsNewTests` (green), `xcodegen generate`, `swift build`.
- [ ] **Step 5: Commit** `feat: What's New selection logic`.

### Task 4: Store and presenter

**Files:**
- Modify: `Sources/GroovyBox/Models/WhatsNew.swift`
- Test: `Tests/GroovyBoxTests/WhatsNewTests.swift`

**Interfaces:**
- Consumes: Task 3.
- Produces:
  - `protocol WhatsNewStore: AnyObject { var lastShown: BuildID? { get set } }`
  - `final class UserDefaultsWhatsNewStore: WhatsNewStore { static let key = "com.tonefreak.groovybox.whatsNew.lastShownBuild"; init(defaults: UserDefaults) }`. It stores `description` and reads with `BuildID(storageString:)`.
  - `@MainActor @Observable final class WhatsNewPresenter`
    - `init(store: any WhatsNewStore, current: BuildID?, notes: [ReleaseNoteEntry])`. The store, current and notes are `@ObservationIgnored`.
    - `static let shared = WhatsNewPresenter(store: UserDefaultsWhatsNewStore(defaults: .standard), current: BuildID.current(infoDictionary: Bundle.main.infoDictionary), notes: ReleaseNotes.all)`. This is the only `Bundle.main` / `.standard` read in the feature.
    - `private(set) var selection: WhatsNewSelection`, which starts as `WhatsNew.helpSelection(current:notes:)`.
    - `func launchCheck() -> Bool`. The first call per instance applies `WhatsNew.launchDecision`; on `.show` it sets `selection` and `store.lastShown = record` and returns true. Every later call returns false without reading the store.
    - `func showFromHelp()`: `selection = WhatsNew.helpSelection(...)`. It never writes the store.

- [ ] **Step 1: Write the failing tests** (use an in-memory `final class MemoryStore: WhatsNewStore` in the test file, and the `UserDefaults(suiteName: "WhatsNewTests.store")` suite, wiped with `removePersistentDomain(forName:)` at the start of the test):
  - `storeRoundTrips`: writing 0.8.0 (4) stores the string `"0.8.0 (4)"` under `UserDefaultsWhatsNewStore.key` and reads it back. A fresh suite reads nil.
  - `storeReadsGarbageAsNil`: the string `"garbage"`, or an `Int`, under the key reads nil. A presenter over that store at current 7 shows [7] and the store then holds 7.
  - `launchCheckRecordsAndShows`: MemoryStore(lastShown 4), current 7: `launchCheck()` is true, `selection.entries` is [7, 5], `store.lastShown` is 7.
  - `launchCheckRunsOnce`: a second `launchCheck()` on the same presenter is false, even after `store.lastShown = nil`.
  - `relaunchSameBuildIsQuiet`: a second presenter on the same store at current 7 returns false and leaves `selection` as the Help selection.
  - `presenterWithoutBuildDoesNothing`: current nil, or a build without an entry: false, and `store.lastShown` is unchanged (nil stays nil, 4 stays 4).
  - `downgradeKeepsRecord`: lastShown 0.9.0 (1), current 0.8.0 (7): false, and the store still holds 0.9.0 (1).
  - `presenterStartsWithHelpSelection`: before any call, `selection == WhatsNew.helpSelection(current:notes:)`.
  - `helpAfterLaunchShowsCurrentOnly`: after a cumulative `launchCheck`, `showFromHelp()` sets `selection.entries` to [7], and the store is untouched.
- [ ] **Step 2: Run** `swift test --filter WhatsNewTests`. Expected: it fails to compile.
- [ ] **Step 3: Implement** the store and the presenter.
- [ ] **Step 4: Run** `swift test --filter WhatsNewTests` (green), then `swift test` (green).
- [ ] **Step 5: Commit** `feat: What's New presenter shows each build once`.

### Task 5: Window, Help menu and launch trigger

**Files:**
- Create: `Sources/GroovyBox/Views/WhatsNewWindow.swift` (`struct WhatsNewWindow: View`)
- Create: `Sources/GroovyBox/Views/HelpCommands.swift` (`struct HelpCommands: Commands`)
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift` (new `Window` scene after "LFO Routing"; `HelpCommands()` in the `WindowGroup(id: "main")` `.commands`, after `FileCommands(engine: engine)`)
- Modify: `Sources/GroovyBox/ContentView.swift` (`@Environment(\.openWindow) private var openWindow`, plus the trigger)
- Test: `Tests/GroovyBoxTests/WhatsNewTests.swift`
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `WhatsNewPresenter.shared`, `selection.headline / groups / showsGroupTitles / knownIssues` (Tasks 3-4).
- Produces:
  - `WhatsNewWindow.sceneID = "whats-new"`, `WhatsNewWindow.title = "What's New in Polytope"`; `init(presenter: WhatsNewPresenter)`.
  - Layout, top to bottom: a header (title, then headline); a `Divider`; a `ScrollView` with the groups (a group title only when `showsGroupTitles`), each section's heading and bulleted items rendered with `Text(LocalizedStringKey(item))`, then the Known issues section last; a `Divider`; a bottom bar with a trailing `Button("Close") { dismissWindow(id: WhatsNewWindow.sceneID) }.keyboardShortcut(.defaultAction)`. The background is `.regularMaterial`, with `.frame(minWidth: 420, minHeight: 320)`. Items use `.textSelection(.enabled)` and `.fixedSize(horizontal: false, vertical: true)` so they wrap.
  - Scene: `Window(WhatsNewWindow.title, id: WhatsNewWindow.sceneID) { WhatsNewWindow(presenter: .shared).environment(\.theme, theme).environment(\.preferences, preferences).preferredColorScheme(theme.preferredColorScheme) }.defaultSize(width: 480, height: 560).defaultPosition(.center).windowResizability(.contentMinSize)`. No keyboard shortcut.
  - `HelpCommands`: `@Environment(\.openWindow)`, `static let menuTitle = "What's New in Polytope"`, `CommandGroup(replacing: .help) { Button(Self.menuTitle) { WhatsNewPresenter.shared.showFromHelp(); openWindow(id: WhatsNewWindow.sceneID) } }`.
  - `ContentView` trigger: `.onChange(of: engine.isReady, initial: true) { _, ready in guard ready, WhatsNewPresenter.shared.launchCheck() else { return }; openWindow(id: WhatsNewWindow.sceneID) }`. Add it next to the existing `.onAppear { engine.initBridge() }`. If the window does not come to the front over the main window in the manual check, wrap the `openWindow` in `DispatchQueue.main.async`.

- [ ] **Step 1: Write the failing test** `windowAndMenuNames`: `WhatsNewWindow.sceneID == "whats-new"`, `WhatsNewWindow.title == "What's New in Polytope"`, `HelpCommands.menuTitle == "What's New in Polytope"`. These names are user-facing copy and must say "Polytope".
- [ ] **Step 2: Run** `swift test --filter WhatsNewTests/windowAndMenuNames`. Expected: it fails to compile.
- [ ] **Step 3: Implement** the two files and wire them into `GroovyBoxApp` and `ContentView`.
- [ ] **Step 4: Run** `swift build`, then `swift test` (green; `AudioThreadSafetyTests` included, unchanged).
- [ ] **Step 5: Run** `xcodegen generate` and confirm the pbxproj lists `WhatsNewWindow.swift`, `HelpCommands.swift`, `WhatsNew.swift`, `ReleaseNotes.swift` and `BuildID.swift` (`grep -c` gives 4 each, like `FileCommands.swift`).
- [ ] **Step 6: Commit** `feat: What's New window and Help menu item`.

### Task 6: Manual check in the app (no code change)

Neither `swift run` nor `swift test` has a bundle version, so the launch path needs the Xcode build. Hand this checklist to the user; nobody claims to have run it.

Corrected after the build-3 ruling (build 3 was never uploaded, so the first entry is 0.8.0 (3) and the build is not bumped).

- [ ] Clearing the key on the sandboxed build: the record lives in the container: `defaults delete ~/Library/Containers/com.tonefreak.groovybox/Data/Library/Preferences/com.tonefreak.groovybox.plist com.tonefreak.groovybox.whatsNew.lastShownBuild`; if a value seems to stick, quit the app and `killall cfprefsd`.
- [ ] Xcode Run shares the container with a TestFlight install: after this check, your own TestFlight install of build 3 will not open the window at launch (Help still works).
- [ ] `swift run`: no window at launch; Help > What's New in Polytope shows 0.8.0 (3) with "Build 0.8.0 (3) – 2026-10-31"; it scrolls; closes with Close, Return and the red button; the Help menu keeps its search field and no longer has "Polytope Help".
- [ ] Xcode Run, key cleared: the window opens once, in front of the main window, after the session is restored; the grid behind it plays and edits; relaunch: no window.
- [ ] Older record (container path): "0.8.0 (2)" -> one build shown, single-build headline; "0.8.0 (3)" -> nothing; "0.9.0 (1)" -> nothing and the value unchanged; "garbage" -> shown as a first launch, value overwritten with "0.8.0 (3)".
- [ ] Restore: leave the window open, quit, relaunch: the restored window shows notes, not an empty page.
- [ ] Copy: select text in the window, Cmd+C and right-click Copy (Cmd+C may be taken by Copy Track); note what Cmd+Z does while this window is key.
- [ ] Looks: light and dark, a Catppuccin theme; text wraps at the 420 pt minimum width; bullets line up with each item's first line.

### Task 7: Docs

**Files:**
- Modify: `README.md` ("Features": a bullet "**What's New** -- a window shown once per new build with what changed since the build you last opened and the current known issues; Help > What's New in Polytope reopens it". "Controls": a row "Help > What's New in Polytope | Show the current build's release notes").
- Modify: `TODO.md` (tick the v0.9 "What's New splash screen" item: "Done 2026-xx-xx: ..." with the design and plan paths. Note that the "Don't show this again" checkbox was replaced by once-per-build, per the design.)
- Modify: `docs/UI_GUIDELINES.md` (a short "Informational windows" paragraph next to the Mixer reference: a standalone `Window` scene, opened with `openWindow(id:)`, never modal, `.regularMaterial`, a trailing Close button with `.defaultAction`; Help-menu items use `CommandGroup(replacing: .help)`).
- Modify: `docs/TESTFLIGHT.md`: in "Each subsequent upload", before Archive, add the step "Claude drafts the new build's `ReleaseNotes.all` entry from the commits merged since the last upload and TODO.md, the user edits it, then bump `CURRENT_PROJECT_VERSION`, `xcodegen generate`, `swift test` (`ReleaseNotesTests` fails if the entry or the regeneration is missing), commit." In "Facts you'll reuse", set the build number to 4 and record build 3 as spent (per Task 0's answer). The "What to Test" text for the upload can reuse the entry.
- Modify: `docs/testing.md` (coverage map: `WhatsNewTests`, `ReleaseNotesTests`).
- Modify: `docs/plans/2026-10-31-whats-new-design.md` (Status: `implemented 2026-xx-xx on feat/whats-new (plan: docs/plans/2026-10-31-whats-new-plan.md)`, plus the decisions above in one line each).

- [ ] **Step 1: Update** the docs above from what was built.
- [ ] **Step 2: Run** `swift test` (green), and check that `git diff --stat` touches only the listed docs.
- [ ] **Step 3: Commit** `docs: What's New window`.

---

## Self-review notes

- **Spec coverage:** separate window, scrolls and closes -> Task 5. Once per new build, no checkbox -> Tasks 3-4. Cumulative with the "Since build" line -> Task 3. First launch shows current only -> Task 3. Help menu -> Tasks 4-5. Notes in a Swift file with sanity tests -> Task 2. Build without an entry, and dev builds -> Tasks 3-4 (`buildWithoutEntryShowsNothing`, `presenterWithoutBuildDoesNothing`). No backfill -> Task 2 (one entry). Range counts entries -> Task 3. The record stores version and build -> Tasks 1 and 4. Known issues from the current entry only -> Task 3. Trigger after restore -> Task 5 (decision 7). Release workflow -> Task 7. Docs -> Task 7.
- **Names across tasks:** `BuildID(version:build:)`, `BuildID.parse(version:build:)`, `BuildID.current(infoDictionary:)`, `BuildID(storageString:)`, `ReleaseNoteEntry`, `ReleaseNotes.all`, `WhatsNewSection`, `WhatsNewGroup`, `WhatsNewSelection`, `WhatsNewLaunchDecision`, `WhatsNew.launchDecision(current:lastShown:notes:)`, `WhatsNew.helpSelection(current:notes:)`, `WhatsNewStore`, `UserDefaultsWhatsNewStore.key`, `WhatsNewPresenter.shared / launchCheck() / showFromHelp() / selection`, `WhatsNewWindow.sceneID / title`, `HelpCommands.menuTitle`.
- **Risks:**
  1. `CommandGroup(replacing: .help)` also drops "Polytope Help". That is intended (decision 5), but check that the search field remains.
  2. `openWindow` from `onChange(initial:)` can open the window behind the main window. The `DispatchQueue.main.async` fallback is in Task 5.
  3. The sandboxed build's `UserDefaults` live in the container, so the manual `defaults` commands need the container domain path.
