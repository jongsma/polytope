# Choke Groups Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Three user-assignable choke groups: tracks in a group cut each other (both ways) at the exact sample of the hit, set with a CHOKE pulldown and shown as a numbered chip in the grid, with a Preferences choice for same-step hits.

**Architecture:** The group is a per-track field of the published pattern (`TrackState.chokeGroup`), so the audio thread, undo, presets and export all get it through existing paths. Pass 1 of the render callback replaces the fixed `chokeTargets` table with a loop over the pattern's tracks. A choke event gains a sample offset and a "spare same-offset voices" flag, carried through `StreamingVoices`' deferred queue into the C++ voice pool, so the fade starts at the hit and same-step hits both play unless the preference says the lower track wins.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, C++20 (GroovyDSP).

**Spec:** `docs/plans/2026-11-01-choke-groups-design.md` (approved 2026-11-01).

## Global Constraints

- Audio thread: no allocation, lock, ObjC bridging or observed state; C++ audio functions keep `GDSP_NONBLOCKING`; `AudioThreadSafetyTests` stay green. C++ flags as in CLAUDE.md (`-ffp-contract=off`, no exceptions / RTTI).
- Groups: `0` = none, `1`, `2`, `3`. Default: `hihat` and `openhat` in group 1, every other track 0. Keyed by track id (`Const.tracks` name), never display name.
- A track never chokes itself. Only a track whose hit plays (`SequencerPattern.isAudible`) chokes; every other member of its group is choked, muted or solo-silenced or not.
- Same-step preference: `enum ChokeSameStep: String, CaseIterable { case bothPlay, lowerWins }`, default `.bothPlay`, `Preferences` key `prefix + "chokeSameStep"`, app-wide, not saved in presets. "Lower track" = higher index in `Const.tracks` (lower in the grid).
- Copy (exact): pulldown prefix "CHOKE", values "None", "1", "2", "3"; pulldown tooltip "Sounds in the same choke group cut each other off"; chip accessibility label "Choke group \(n)"; Preferences label "Choke groups, sounds on the same step" with options "Both play" / "Lower track wins" and tooltip "When two sounds in one choke group hit on the same step"; release note New item "Choke groups: put sounds in group 1, 2 or 3 and they cut each other off".
- Chip text `.black` on a fixed per-group colour (same in every theme); `.mono` fonts; tooltips via `.tooltip`.
- No emojis; commit prefixes feat/fix/refactor/test/docs; commits end with the session attribution lines. New source files: `xcodegen generate`, commit `GroovyBox.xcodeproj`.

## Review Focus

1. A choke of a voice that started earlier in the same block (a fast pattern, or a large buffer): the fade starts at the choke offset, not before it. Test in Task 1 (`chokeFadesFromOffset` with the choked voice triggered in the same block before the offset).
2. A choke whose offset lands past the block end (big swing on the last step of a block): it is deferred with the triggers and lands at the right sample in the next block. Test in Task 1 (`deferredChokeLands`).
3. Changing a group while playing: the change takes effect from the next step boundary (pattern publish), never mid-voice weirdness; undo restores the old group and the audio follows. Test in Task 2 (`groupUndoRepublishes`).
4. Old preset and session files with no group field load with the default (HIHAT + OPEN in 1), including when a track has been renamed. Test in Task 2 (`oldFileDefaults`).
5. Export with a user group and "Lower track wins": the file matches playback. Test in Task 3 (`exportFollowsGroupsAndPreference`).

---

### Task 1: Choke at the hit's sample (C++ and StreamingVoices)

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (choke event semantics), `Sources/GroovyDSP/VoicePool.cpp` (choke handling, fade start), `Sources/GroovyBox/Sequencer/StreamingVoices.swift` (`addChoke`, deferral)
- Test: `Tests/GroovyBoxTests/ChokeOffsetTests.swift` (new)

**Interfaces:**
- Produces: `StreamingVoices.addChoke(track: Int, offset: Int, spareSameOffset: Bool)`. The choke fades every active voice on `track` starting at sample `offset` of this block (samples before it are untouched; the fade is `kChokeFade` long), except, when `spareSameOffset`, voices whose trigger offset is `>= offset` in this block. An `offset >= frames` choke is deferred exactly like a trigger, keeping event order. The C event reuses `GDSPEvent.offset`; the flag goes in a field the choke does not use today (document which, e.g. `stemB`) or a new field appended to the struct (then update every initialiser).
- The old `addChoke(track:)` is removed; its callers move in Task 3 (until then, Task 1 updates the single call site in `SequencerCallback.swift` to `addChoke(track:offset: 0, spareSameOffset: false)` so behaviour is unchanged).

- [ ] **Step 1: Write the failing tests** in `ChokeOffsetTests` (drive `StreamingVoices` directly with a published Waveguide or PitchSweep setup, as the existing streamed tests do):
  - `chokeFadesFromOffset`: a voice on track 0 triggered at offset 0 of block 1; in block 2 a choke at offset 200: output samples 0..<200 equal an unchoked control render exactly; samples from 200 + `kChokeFade` (180) on are 0.
  - `chokeOfVoiceStartedEarlierInBlock`: trigger at offset 10 and choke at offset 300 in the same 512 block: samples 10..<300 equal the control.
  - `spareSameOffset`: track 0 trigger at offset 100, then choke of track 0 at offset 100 with `spareSameOffset: true`: track 0 output equals the control (the hit plays); with `false`: track 0 is silent from 100 + 180 on.
  - `deferredChokeLands`: block of 512 with a ringing voice; choke at offset 600: block 1 equals the control; block 2 samples 0..<88 equal the control and samples from 88 + 180 on are 0.
- [ ] **Step 2: Run** `swift test --filter ChokeOffsetTests`: compile failure.
- [ ] **Step 3: Implement** the event field, the C++ fade start at the offset (a ringing voice keeps its samples before the offset; a voice started in this block fades from `max(its start, offset)`), the spare rule, and the deferral of chokes in `StreamingVoices.render`.
- [ ] **Step 4: Run** `swift test --filter ChokeOffsetTests`, `swift test --filter AudioThreadSafetyTests`, then `swift test`: all pass.
- [ ] **Step 5: Commit** `feat: chokes land at the hit's sample`.

### Task 2: Choke group model, persistence, undo and preference

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (`TrackState.chokeGroup`, `SequencerPattern.chokeLowerWins`), `Sources/GroovyBox/Sequencer/PatternView.swift` (getter / setter, publish), `Sources/GroovyBox/Models/PatternHistory.swift` + `SequencerEngine` record / apply (group in history), `Sources/GroovyBox/Models/GroovyPreset.swift` (`TrackPreset.chokeGroup: Int?`, `blank`), `Sources/GroovyBox/Models/Preferences.swift` (`chokeSameStep`)
- Create: `Sources/GroovyBox/Models/ChokeGroups.swift` (defaults and `ChokeSameStep`)
- Test: `Tests/GroovyBoxTests/ChokeGroupModelTests.swift` (new)

**Interfaces:**
- Produces:
  ```swift
  enum ChokeGroups {
      static let count = 3
      static func defaultGroup(forTrack id: String) -> Int   // hihat, openhat -> 1; else 0
  }
  enum ChokeSameStep: String, CaseIterable, Sendable { case bothPlay, lowerWins }  // displayName "Both play" / "Lower track wins"
  TrackState.chokeGroup: Int            // 0...3, default from ChokeGroups.defaultGroup at init
  SequencerPattern.chokeLowerWins: Bool // not saved in presets; set by PatternView from the preference
  PatternView.chokeGroup(for track: String) -> Int
  PatternView.setChokeGroup(_ group: Int, for track: String)   // inside edit(...), undoable, publishes once; clamps to 0...3
  PatternView.setChokeLowerWins(_ on: Bool)                     // publishes; not an undo step
  Preferences.shared.chokeSameStep: ChokeSameStep               // default .bothPlay
  ```
  Undo: `PatternHistoryEntry` gains `chokeGroups: [String: Int]` (the edited tracks' groups); a group edit records and restores it. `TrackPatternState` and `TrackClipboard` do not change (paste does not carry the group). `clearPattern` keeps the group.
  Persistence: `TrackPreset.chokeGroup` optional; missing decodes to `ChokeGroups.defaultGroup(forTrack:)` of the track id; saving writes it. `GroovyPreset.blank` uses the defaults. The app pushes `Preferences.shared.chokeSameStep == .lowerWins` into `PatternView.setChokeLowerWins` at launch and on change (wire it where other preferences reach the engine, e.g. `ContentView` `.onChange`).

- [ ] **Step 1: Write the failing tests** in `ChokeGroupModelTests`:
  - `defaults`: a fresh `SequencerEngine` pattern has hihat 1, openhat 1, every other track 0; `GroovyPreset.blank(...)` and `newPattern` give the same.
  - `setAndPublish`: `setChokeGroup(2, for: "kick")`: `pending.tracks[kick].chokeGroup == 2` and a publish happened (use the handoff's published sequence the existing publish tests read).
  - `clamps`: `setChokeGroup(7, ...)` stores 3; `-1` stores 0.
  - `groupUndoRepublishes`: set kick to 2, undo: kick back to 0 and republished; redo: 2.
  - `pasteAndClearLeaveGroup`: kick in 2, copy snare (group 0) and paste onto kick: kick still 2; `clearPattern("kick")`: still 2.
  - `saveLoadRoundTrip`: groups survive `GroovyPreset.from` + apply.
  - `oldFileDefaults`: a preset JSON with no `chokeGroup` keys (and a renamed hihat display name) loads hihat 1, openhat 1, others 0.
  - `preferenceDefault`: isolated `Preferences` has `.bothPlay`; `setChokeLowerWins(true)` sets `pending.chokeLowerWins` and publishes; `GroovyPreset.from` does not carry it.
- [ ] **Step 2: Run** `swift test --filter ChokeGroupModelTests`: compile failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the suite, then `swift test`: pass.
- [ ] **Step 5:** `xcodegen generate`; **Commit** `feat: choke group per track, saved, undoable`.

### Task 3: Group choke in the render pipeline

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (pass 1; remove `chokeTargets` parameters, `makeChokeTargets`, `defaultChokeTargets`), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (drop `chokeTargets`, its warm-up line), `Sources/GroovyBox/Export/ExportSnapshot.swift` / `OfflineRender.swift` (drop `chokeTargets`)
- Modify tests that used the table: `AudioThreadSafetyTests` (Rig `chokeTargets`, the choke test at ~258-276), `ExportSnapshotTests` (~38), `OfflineRenderTests` (`emptyChoke` ~162: use a pattern with groups cleared instead)
- Test: `Tests/GroovyBoxTests/ChokeGroupRenderTests.swift` (new)

**Interfaces:**
- Consumes: Task 1 `addChoke(track:offset:spareSameOffset:)`; Task 2 `TrackState.chokeGroup`, `SequencerPattern.chokeLowerWins`.
- Pass 1 rule: when track `t` triggers (audible, step on, streamed) with `chokeGroup g > 0`, for every other track `u` with `chokeGroup == g` whose engine streams: `addChoke(track: u, offset: <t's trigger offset incl. groove>, spareSameOffset: !pattern.chokeLowerWins)`. Queue order as today: per track, its chokes, then its trigger. With `chokeLowerWins`, the lower track's choke (queued after the upper track's trigger at the same offset) cuts the upper hit; the upper track's choke comes before the lower trigger exists, so the lower hit plays.

- [ ] **Step 1: Write the failing tests** in `ChokeGroupRenderTests` (EngineRig, 512-frame `renderBlock`; per-track output via the rig's track buffers or stem export):
  - `mutualChoke`: OPEN on step 0, HIHAT on step 4: OPEN's energy after step 4 + 10 ms is at least 20 dB below the same render with groups cleared; and the reverse (HIHAT on 0 with a long decay, OPEN on 4) cuts HIHAT.
  - `otherGroupsUntouched`: kick in 2, OPEN ringing: a kick hit does not cut OPEN.
  - `notItself`: HIHAT on steps 0 and 1 renders the same with and without groups.
  - `sameStepBothPlay`: HIHAT and OPEN both on step 0, `.bothPlay`: both tracks' outputs equal their solo renders for the first 10 ms.
  - `sameStepLowerWins`: same pattern with `chokeLowerWins`: OPEN (lower) plays; HIHAT is silent after 180 samples.
  - `chokeAtHitSample`: swing groove on, OPEN ringing, HIHAT on an off-beat step: OPEN's output is unchanged up to HIHAT's trigger sample and faded within 180 samples after it.
  - `mutedAndSoloed`: OPEN muted and ringing from before the mute is still cut by HIHAT; a muted HIHAT's steps do not cut OPEN; with KICK soloed, HIHAT's (silent) steps do not cut OPEN.
  - `exportFollowsGroupsAndPreference`: kick and bass in group 2, `.lowerWins`: `OfflineRender` RING OUT mix's first N samples equal the live render (diff 0) and the kick-on-bass cut is in the file.
- [ ] **Step 2: Run** `swift test --filter ChokeGroupRenderTests`: fail.
- [ ] **Step 3: Implement** pass 1 and remove the table and its plumbing; migrate the listed tests.
- [ ] **Step 4: Run** the suite, `AudioThreadSafetyTests`, then `swift test`: pass.
- [ ] **Step 5: Commit** `feat: choke groups in playback and export`.

### Task 4: CHOKE pulldown, grid chip, preference and docs

**Files:**
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift` (CHOKE pulldown next to the RHYTHM pulldown, `pulldownLabel` style), the grid track row view (`Sources/GroovyBox/Views/TrackRow.swift`: chip slot left of the name pill), `Sources/GroovyBox/Views/PreferencesView.swift` (picker), `Sources/GroovyBox/Theme/` (three chip colours, theme-independent)
- Create: `Sources/GroovyBox/Views/ChokeChip.swift` (the chip view and its text helpers)
- Docs: `docs/UI_GUIDELINES.md` (chip, pulldown, colours), `docs/testing.md`, `TODO.md` (tick "Choke groups"), `README.md` if it mentions choke, `Sources/GroovyBox/Models/ReleaseNotes.swift` (add the New item to the 0.8.0 (3) DRAFT, keep `// DRAFT`), the design doc status ("implemented")
- Test: `Tests/GroovyBoxTests/ChokeChipTests.swift` (new: text helpers only)

**Interfaces:**
- Consumes: Task 2 API.
- `enum ChokeChipText { static func accessibilityLabel(group: Int) -> String?  /* nil for 0 */ ; static func menuTitle(group: Int) -> String /* "None", "1"... */ }`.
- Chip: 16 pt circle, number in `.mono(.caption2, weight: .bold)`, `.black`, fill = the group's colour; group 0 keeps an empty 16 pt slot so names line up; `accessibilityLabel` from the helper; not interactive.
- Pulldown: `Menu` with "None", "1", "2", "3" (checkmark on the current), label `pulldownLabel(prefix: "CHOKE", value: ...)`, `.tooltip` with the exact copy, `accessibilityLabel("Choke group")`.

- [ ] **Step 1: Write the failing tests** `ChokeChipTests`: `accessibilityLabel(group: 1) == "Choke group 1"`, `group: 0 == nil`; `menuTitle(0) == "None"`, `menuTitle(3) == "3"`; `ChokeSameStep.bothPlay.displayName == "Both play"`, `.lowerWins == "Lower track wins"` (if not already tested in Task 2).
- [ ] **Step 2: Run**: compile failure.
- [ ] **Step 3: Implement** the chip, pulldown, Preferences picker (exact copy) and colours.
- [ ] **Step 4: Run** `swift build`, the suite, then `swift test`: pass.
- [ ] **Step 5: Update the docs** listed above.
- [ ] **Step 6:** `xcodegen generate`; **Commit** `feat: CHOKE pulldown, grid chip and same-step preference`.

### Task 5: Hand check (the user, in the app)

Not dispatched. From `swift run` in the worktree: pulldown and chip look in light and dark; HIHAT / OPEN cut each other; put KICK and BASS in group 2 and hear the cut on the hit (also with swing); same-step hits both play, and with "Lower track wins" only the lower one; undo a group change; New Pattern resets to HIHAT + OPEN in 1; an old pattern file loads with the default; export follows.
