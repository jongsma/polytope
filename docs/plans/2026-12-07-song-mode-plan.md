# Song mode Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** one tracker-style song per session (up to 128 rows of pattern / repeats / row mutes, with row times and a total), played sample-accurately by the render callback, a PATTERN / SONG switch, a side panel right of the grid, song export (audio always RING OUT, capped at 30 minutes; MIDI with every repeat, row-muted notes left out), undo, presets and session.

**Architecture:** The song is plain data on `SequencerPattern` (`song: Song`, `songMode: Bool`), so it reaches the audio thread in every `PatternHandoff` slot as full state. The callback owns the song position in `SequencerPosition` (playing row id, its index hint, passes done, row start, row mute mask, ended flag). `nextPatternAtWrap` (R14 of Multiple patterns) is replaced by one allocation-free helper, `advanceAtWrap(slot:position:)`, that makes every end-of-pass decision: the pattern queue in PATTERN mode, the next pass / next row / loop / song end in SONG mode, and a mode switch requested while playing. Row mutes are a bit mask latched at the row start and ANDed into the audibility check of pass 1 (after the envelope trigger, as the mixer mute). Play in SONG puts the master clock (`stepsElapsed`) at the start row's song position and primes the synced LFOs (phase and sample-and-hold draws) to match. The song position reaches the UI through a second heap atomic (`songState`) read by the 30 Hz poll; the poll stops the transport after the song end. Pure timing (`SongTiming`) is shared by the time column, the toolbar, Play-from-row, the export length and the 30-minute cap.

**Tech Stack:** Swift 6 / SwiftUI / Swift Testing, SwiftPM + xcodegen. No C++ change expected.

**Spec:** `docs/plans/2026-12-06-song-mode-design.md` (binding; read it all). Builds on `docs/plans/2026-12-06-multiple-patterns-plan.md` (its R1-R16 stand).

## Global Constraints

- One song per session; at most 128 rows (`Const.songMaxRows = 128`); row numbers shown in hex `00`-`7F`; a row = pattern (0..15, shown `01`-`16`), repeats 1..64 (`Const.songMaxRepeats = 64`), one mute per track.
- Row `r` plays its pattern for `repeats` passes of the pattern's master length; the next row starts on the next sample with the pattern-start rules of Multiple patterns (every track, the groove and keep-running tracks restart; synced LFOs keep running on `stepsElapsed`; the PASS event resets the seed banks). A row with the same pattern as the row before restarts it too. Within one row the passes loop as PATTERN mode loops a pattern (the pattern-local clock is not reset between passes of one row).
- Row mute = stop new hits only: a track triggers in a row only if `isAudible` (mixer mute / solo as today) and it is not muted in the row. Envelope triggers still fire for a row-muted track (as for a mixer-muted one). Nothing is cut; tails ring on.
- Row duration (samples) = `repeats x masterLength(pattern) x stepSamples(bpm)`; start = sum of earlier durations; shown `mm:ss` rounded down; follows edits at once.
- PATTERN mode is unchanged for users who never touch SONG: every existing bit-identity guard stays green.
- SONG: Play starts at the selected row with `stepsElapsed` = that row's song position in steps and synced LFOs matching; the song stops after its last row (transport stops as Stop), or with LOOP on continues at row 00. Empty song in SONG: Play disabled (no error).
- In SONG a plain pad click only selects (no queue, whatever the "Pattern pad click" preference); Cmd+Return (queue) does nothing.
- Mode switch while playing takes effect at the end of the playing pattern's current pass (pattern -> song: the song starts at the selected row; song -> pattern: the playing pattern keeps looping and row mutes end).
- Editing rows while playing: the playing row keeps its identity (stable row ids); deleting it lets its current pass finish, then the song continues at the row that took its place.
- Every song edit is one undo step in the session's single history; the mode switch and selecting a row are not undo steps.
- Audio thread (`CLAUDE.md`): no allocation, lock, ObjC, observed state; the song goes through `PatternHandoff` as full state; read in place through the slot pointer (no local copy of `song.rows`); zero allocations across row changes, loops and the song end (`AudioThreadSafetyTests`).
- Export: Song renders from row 00 through `OfflineRender`, mix or stems, always RING OUT (LOOP not offered); unavailable past 30 minutes (`ExportLength.songCapSeconds = 1800`) with a note why. MIDI Song export writes every repeat and leaves out row-muted notes. The song export equals playback from row 00.
- Saving: `GroovyPreset` gains the song and the mode; files without them open with an empty song in PATTERN mode; New Pattern clears the song and selects PATTERN.
- UI: side panel right of the grid, only in SONG; tracker style in `GroovyTheme.mono()`; colours from theme tokens per `docs/UI_GUIDELINES.md`; accessibility labels per row; every control reachable by keyboard; no shortcut clash with `KeyboardShortcutsPage`.
- User-facing name Polytope; no emojis; commits `feat:` / `test:` / `docs:`, first line < 70 chars.

## Rulings made in this plan

- S1 Model: `struct SongRow: Equatable, Sendable { var id: Int; var pattern: Int; var repeats: Int; var muteMask: Int }` (bit `t` = `Const.tracks[t]` muted), `struct Song: Equatable, Sendable { var rows: [SongRow]; var loop: Bool }`. Row ids come from a session counter that is *not* part of `Song` (plan review I3): `PatternView.nextSongRowID` (`@ObservationIgnored`), passed into `Song.insert` / `duplicate`; after any restore (undo, redo, load) it becomes `max(counter, maxRowID + 1)`, so an undone insert's id is never handed out again. On `SequencerPattern`: `song: Song` (empty), `songMode: Bool = false`, `songStartRowID: Int = -1` (the selected row's id, published so a pattern -> song switch while playing knows where to start). Row ids are unique within the session, never reused; not saved (reassigned on load). Cost if wrong: none outside the session.
- S2 The callback re-finds the playing row by id (linear scan of at most 128 rows, in place) at every step boundary where `swapAtBoundary()` adopted a new slot, and at every wrap, and keeps the index it last found it at (`songRowIndex`) (plan review I2). If the id is gone (the row was deleted), the song continues at the row now at that index (or ends / loops past the end). Cost if wrong: an insert above and a delete of the playing row published within one step (two publishes, only the newest adopted) can continue one row off.
- S3 Repeats are compared live: at each pass end `songPass += 1`; the row ends when `songPass >= rows[i].repeats`. Lowering repeats below the passes already played ends the row at the current pass end; raising it extends the row. Cost if wrong: one rule to change in `advanceAtWrap`.
- S4 Changing the playing row's pattern takes effect at its next pass boundary (the new pattern starts from its step 1 there: `patternStart` moves). Row mutes are latched at the row start only (the design's anti-goal: a mute switches only on a row boundary), so editing the playing row's mutes is heard the next time that row plays. Cost if wrong: users may expect a mute click on the playing row to be heard at once.
- S5 A mode switch while playing does not move the clock: synced LFOs stay continuous; only Play-from-row places the clock at the song position. Cost if wrong: the elapsed time after a live pattern -> song switch counts from the row start, not from the clock.
- S6 Free-rate LFOs are not tied to the song clock (as in PATTERN mode, they are never reset at Play); "LFOs included" covers synced LFOs, all shapes, sample-and-hold too (draws advanced to the start row with the play's seed). `tick` draws at most once per block, so S&H draw parity holds for blocks shorter than one LFO cycle; the draw count is `1 + floor(c + frac(phaseOffset))` (plan review C2). The modulation memory a running play carries over one block is primed too (plan review C1): mix ramps (gain / pan / spread start from the LFO value at the start position, as after a block ending there) and the track filters (primed to the modulated coefficients at the start position, as `OfflineRender.primeTrackFilters` does for RING OUT). Bit-exact targets: mix gain / pan / spread and the track filter; other FX routes (delay, reverb, crusher smoothers) start from rest and may differ in the first block. Cost if wrong: a free LFO, or an LFO on a delay / reverb knob, sounds slightly different for one block starting mid-song. The narrowing to synced LFOs goes in the batch report for the user.
- S7 Song end in playback: the callback marks `songEnded` at the boundary after the last row's last pass, triggers nothing from there (no PASS event either) and keeps rendering, so tails ring until the poll (<= 33 ms later) runs Stop. Cost if wrong: tails cut at Stop as they do today.
- S8 A load (file / preset / session restore) while playing keeps R13 (play-now at the next step boundary); if the loaded state is in SONG mode with rows, the play-now enters the song at its start row (row 00 after a load, clock kept). Cost if wrong: a less musical entry point.
- S9 Song positions reported by one heap atomic `songState`: -1 when no song plays, else `SongState.pack(row:rowSteps:ended:)` = `ended << 23 | row << 16 | min(rowSteps, 0xFFFF)` (`rowSteps` = steps since the row started). The UI computes elapsed = `SongTiming.rowStartSamples(row) + rowSteps x stepSamples`. Cost if wrong: one block of tearing against `renderedState` at a row boundary in the display only.
- S10 Saved form: `GroovyPreset.song: SongPreset?` with `rows: [SongRowPreset]` (`pattern` 0-based like `selectedPattern`, `repeats`, `mutes: [String]` track names) and `loop: Bool`; `GroovyPreset.songMode: Bool?`. `version` stays 1. Mutes by name so a future track order change cannot move them. `songMode` (like `selectedPattern`, R16) is not part of the unsaved-changes check; the song is. Cost if wrong: switching mode does not mark the session edited.
- S11 Shortcuts: Cmd+Shift+K toggles PATTERN / SONG (menu item "Song Mode", checkmarked). Song panel keys while it has focus (no Cmd, like the grid): Up / Down select row; Option+Up / Option+Down move the row; Left / Right pattern -1 / +1 (clamped 01-16); `-` / `=` (and `+`) repeats -1 / +1 (clamped 1-64); `1`-`6` toggle the mute of track 1-6; Return inserts a row after the selected one (copy of its pattern, repeats 1, no mutes); `D` duplicates; Delete deletes. The grid key handlers return `.ignored` while the song list has focus. Cost if wrong: key remaps.
- S12 Inserting a row with no selection appends; a new row copies the selected row's pattern (or pattern 1 / the selected pattern when the song is empty), repeats 1, no mutes. Insert / duplicate are refused at 128 rows. Cost if wrong: none.
- S13 The export sheet gets a SOURCE choice, Pattern / Song; Song is offered when the song has rows, preselected when the app is in SONG mode. With Song: LENGTH and REPEAT are hidden, TAIL shows RING OUT only; past 30 minutes Song is disabled with the note "Song export is limited to 30 minutes (this song is mm:ss)". `ExportRequest.source: ExportSource` (`.pattern` / `.song`). Cost if wrong: one control.
- S14 Panel: fixed width 300 pt (not resizable), right of the grid, inside the same window; the grid keeps its paging. Slides in / out with the mode (`.transition(.move(edge: .trailing))`, no animation under Reduce Motion). Cost if wrong: a resize handle later.
- S15 New Pattern / Init clears the song (rows empty, LOOP off, `nextRowID` kept growing) and selects PATTERN; not an undo step (as Init today). Cost if wrong: none.
- S17 A 30-minute song export is rendered in memory as pattern exports are (about 0.64 GB for the mix, 3.8 GB for six stems at 30 minutes), with the recorded arrays moved out to the writer without a copy (no doubling at hand-over). Cost if wrong: very long six-stem song exports need several GB of RAM; streaming to the file writer is a follow-up. Goes in the batch report.
- S18 `advanceAtWrap` returns at once while `songEnded` (no row is re-entered before the poll stops the transport). A load in PATTERN mode while a song plays leaves the song at once in the play-now block (`songActive = false`, `rowMuteMask = 0`, `patternStart = stepsElapsed`, so the loaded pattern starts at its step 1) (plan review I7).
- S19 Tests that compare renders run at 180 BPM (3675-sample steps, under `GDSP_MAX_FRAMES`) when they need step-sized blocks; export-vs-playback compares within 1e-4, the `OfflineRenderTests` convention for "equals".
- S16 No DRAFT entry exists in `ReleaseNotes.swift`; the release-note line goes into the batch report (as Multiple patterns' R15).

## Review Focus

- Pass 1 reads `slot.pointee.song.rows[i]` fields in place; no binding of `song` / `rows` to a local (retain on the audio thread).
- The row mute mask is latched in `SequencerPosition` at the row start, not read from the slot per step.
- Song start: `stepsElapsed` and `patternStart` at the start row's song position, `armForStart` keeping `gridSteps` exactly at that position on the first sample; PATTERN mode start unchanged (bit-identity guards).
- A wrap with an empty song (all rows deleted while playing): the song ends (or with LOOP and no rows, ends too) without indexing out of range.
- Undo / redo of a song edit restores the song exactly (ids included) and republishes.
- Export: the song export's pre-tail length equals `SongTiming.totalSamples`, and Song export refuses past 1800 s.

---

### Task 1: Song model and timing

**Files:**
- Create: `Sources/GroovyBox/Sequencer/Song.swift` (`SongRow`, `Song`, `SongTiming`, `SongState`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (`song`, `songMode`, `songStartRowID`), `Sources/GroovyBox/Models/Constants.swift` (`songMaxRows = 128`, `songMaxRepeats = 64`)
- Test: `Tests/GroovyBoxTests/SongModelTests.swift`

**Interfaces (produces):**
- `SongRow` / `Song` as S1. `Song` mutating helpers that keep invariants (clamp pattern 0..15, repeats 1..64, mask to `(1 << Const.tracks.count) - 1`, at most 128 rows), each returning the affected row id or index: `insert(after index: Int?, pattern: Int, id: Int) -> Int?` (S12; nil when full; returns the new index), `duplicate(at:id:) -> Int?`, `maxRowID: Int` (-1 when empty), `delete(at:)`, `move(from:to:)`, `setPattern(_:at:)`, `setRepeats(_:at:)`, `toggleMute(track:at:)`, `index(ofID:) -> Int?`. `static let empty`.
- `enum SongTiming` (pure, UI thread): `rowSteps(_ row: SongRow, masterLength: (Int) -> Int) -> Int` (= repeats x masterLength(pattern)); `rowStartSteps(song:upTo:masterLength:) -> Int`; `totalSteps`; the same in samples given `stepSamples` (`rowStartSamples`, `rowDurationSamples`, `totalSamples`); `static func mmss(samples: Int) -> String` (`"%02d:%02d"`, minutes may exceed 99 as plain digits, rounded down). `SequencerPattern` convenience: `songMasterLength(ofPattern:)` = `masterLength(ofPattern:)` (the selected one reads the working copy) and `songTotalSamples`.
- `enum SongState { static func pack(row: Int, rowSteps: Int, ended: Bool) -> Int32; static func unpack(_ v: Int32) -> (row: Int, rowSteps: Int, ended: Bool)? }` per S9 (nil for -1).

- [ ] **Step 1: Failing tests** in `SongModelTests`: insert / duplicate / delete / move / clamp behaviour and the 128-row limit; insert and duplicate use the id given; `maxRowID`; `SongTiming` on a three-row song (16-, 12- and 16-step patterns, repeats 2 / 1 / 3, 120 BPM): row starts 0, 32, 44 steps, total 92 steps, samples = steps x `SequencerPosition.stepSamples(bpm: 120)`; `mmss` rounding down (59.99 s -> "00:59", 3600 s -> "60:00"); `SongState` pack / unpack round-trip, -1, row 127, rowSteps clamp; `SequencerPattern()` has an empty song, `songMode == false`.
- [ ] **Step 2:** `swift test --filter SongModelTests` fails to compile.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Filter green; full `swift test` green.
- [ ] **Step 5:** Commit `feat: song model and timing`.

### Task 2: The callback plays the song

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternBank.swift` (replace `nextPatternAtWrap` with `advanceAtWrap`), `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (`SequencerPosition` song fields), `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (pass 1)
- Test: `Tests/GroovyBoxTests/SongPlaybackTests.swift`, `Tests/GroovyBoxTests/PatternBankTests.swift` (adapt the `nextPatternAtWrap` test to `advanceAtWrap` in PATTERN mode), `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`

**Interfaces:**
- Consumes: Task 1.
- Produces on `SequencerPosition`: `songActive: Bool = false`, `songRowID: Int = -1`, `songRowIndex: Int = 0`, `songPass: Int = 0`, `songRowStart: Int = 0` (`stepsElapsed` at the row start), `rowMuteMask: Int = 0`, `songEnded: Bool = false`; `mutating func enterSong(slot:atRow index: Int)` (sets the row fields, `pattern` = the row's pattern, `patternStart = songRowStart = stepsElapsed`, `songPass = 0`, `rowMuteMask` = the row's mask, `songActive = true`, `songEnded = false`; an index past the end with LOOP -> 0, without -> `songEnded = true`); `var rowSteps: Int { stepsElapsed - songRowStart }`. `reset(...)` clears every song field (PATTERN start unchanged). `mutating func armForStart(atStep s: Int)` = `armForStart()` with `stepsElapsed = s - 1` and `patternStart = songRowStart = s` (the first boundary is step `s`; `gridSteps` = `s` at the first sample); `armForStart()` stays as is. Start order is always `reset`, `enterSong`, `armForStart(atStep:)`.
- `func advanceAtWrap(slot: UnsafeMutablePointer<SequencerPattern>, position: inout SequencerPosition)` (allocation-free; reads the slot in place), called where `nextPatternAtWrap` was. At a wrap of the playing pattern (`local > 0 && local % publishedMasterLength == 0`, as today):
  1. `songActive && !slot.songMode` -> leave the song: `songActive = false`, `rowMuteMask = 0`; the pattern keeps looping (no `patternStart` change). Then the PATTERN queue rule applies.
  2. `!songActive && slot.songMode` -> `enterSong` at the index of `songStartRowID` (row 0 if not found; an empty song: stay in PATTERN behaviour, `songActive` stays false).
  3. `songActive`: find `songRowID` (S2); `songPass += 1`; if the row still exists and `songPass < repeats` -> next pass of the same row: if the row's pattern changed, `pattern` = new and `patternStart = stepsElapsed` (S4); else nothing. Otherwise the next row (`index + 1`, or the stale index when the id is gone): exists -> `enterSong`; past the end -> LOOP and rows -> `enterSong(0)`, else `songEnded = true`.
  4. PATTERN (`!songActive`): the queue rule of `nextPatternAtWrap`, unchanged.
  Also when `songActive && !songEnded` and the song lost all rows -> `songEnded = true` at that wrap. While `songEnded`, return at once (S18). At every boundary where a new slot was adopted and `songActive`, refresh `songRowIndex` from `songRowID` (S2).
- Pass 1: skip the whole trigger loop and the PASS event while `songEnded` (the clock still advances); the audibility check becomes `slot.pointee.isAudible(trackIndex:) && position.rowMuteMask & (1 << trackIdx) == 0` (the envelope trigger stays before it). The R13 play-now block: when the slot is in SONG mode with rows, `enterSong` at the index of `songStartRowID` (S8); otherwise the current behaviour, and if a song was playing it is left at once (S18).
- [ ] **Step 1: Failing tests** in `SongPlaybackTests` (drive the by-value `sequencerRender` or `prepareTransport` + `renderBlock` with a trigger tap, groove "none"; give every pattern hits; gotcha: `SequencerPattern()` is silent). A helper starts the song at row 00 by setting `songMode` and calling, in this order, `position.reset(...)`, `position.enterSong(... atRow: 0)`, `position.armForStart(atStep: 0)` (Task 3 wires Play; plan review I1):
  - `threeRowSongSwitchesOnTheSample` (Done when): patterns 1 / 2 / 3 = 16 / 12 / 16 steps, each with a distinct track on step 0 only, repeats 2 / 1 / 3: trigger offsets of row 01's first hit = `32 x stepSamples`, row 02's = `44 x stepSamples`; row 00's track hits exactly twice, row 02's three times.
  - `rowMuteStopsHitsOnlyInThatRow` (Done when): row 00 and 01 play the same pattern (kick every 4 steps), row 01 mutes kick, row 02 not: no kick trigger in row 01, kicks in rows 00 and 02.
  - `tailRingsIntoMutedRow` (Done when): a long-decay hit on row 00's last step, row 01 mutes that track: the track's output in the first 1000 samples of row 01 equals the same render with row 01 unmuted but that track's steps off (bit-identical) and is non-silent.
  - `rowMutedTrackStillFiresEnvelope`: an envelope triggered by a row-muted track starts at the hit sample.
  - `songStopsAfterLastRow` (Done when): after the last row no trigger, `songEnded` true at the boundary at `totalSteps`; `loopContinuesAtRow00` (Done when): with LOOP row 00's hit plays at `totalSteps x stepSamples`.
  - `playingRowKeepsIdentityUnderEdits`: while row 01 plays, insert a row above it and publish: the next pass / row is what row 01 / its successor would play; delete the playing row mid-pass: the pass finishes, then the row that took its place plays.
  - `repeatsEditAppliesToRemainingPasses` (S3): repeats 4 -> 2 during pass 1 ends the row after pass 2; repeats 4 -> 1 during pass 2 ends it after pass 2.
  - `rowStartRestartsPattern` (plan review I6): a 6-step keep-running track in a 16-step pattern; rows 00 and 01 both play that pattern with repeats 2 each; the hits from step 32 on equal those of steps 0..31 (restart) and differ from one row with repeats 4; a PASS event at every row start. Check it goes red with the restart removed.
  - `loadInPatternModeLeavesSong` (S18).
  - `modeSwitchWhilePlayingAtPassEnd`: PATTERN playing pattern 1, publish SONG with start row 01: the song row 01 starts at pattern 1's wrap; SONG -> PATTERN: the playing pattern keeps looping from that wrap, row mutes gone.
  - `patternModeUnchanged`: the existing `PatternSwitchTests` stay green (queue rule via `advanceAtWrap`).
  - `AudioThreadSafetyTests.noAllocationsAcrossSongRowChangesAndEnd` (Done when): a song with three short rows rendered across every row change, a loop to row 00 and (LOOP off) the song end, malloc counter zero.
- [ ] **Step 2:** fails. **Step 3:** implement. **Step 4:** `swift test --filter "SongPlayback|PatternSwitch|PatternBank|AudioThreadSafety"` then full suite green (bit-identity guards unchanged).
- [ ] **Step 5:** Commit `feat: render callback plays the song`.

### Task 3: Play from a row, LFO matching, song position and song end in the engine

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`prepareTransport`, `renderBlock`, `pollAudioThread`, `stop`, observed song position), `Sources/GroovyBox/DSP/LFO.swift` (`primeSyncedStart`), `Sources/GroovyBox/Sequencer/PatternView.swift` (`selectedSongRow`, `setSongMode`, publishes `songStartRowID`)
- Test: `Tests/GroovyBoxTests/SongTransportTests.swift`, `AudioThreadSafetyTests`

**Interfaces:**
- `PatternView`: `var selectedSongRow: Int?` (a row id; UI state, kept valid when rows are deleted: the row that took its place, or the last, or nil); `func selectSongRow(_ id: Int?)` publishes `songStartRowID`; `var songMode: Bool { pending.songMode }`; `func setSongMode(_ on: Bool)` (publishes; not an undo step).
- Modulation priming (S6, plan review C1): when `s > 0`, after the LFO priming, compute the LFO offsets as for a block ending at grid `s` (on `exportCopy()` copies, as `OfflineRender.blockZeroModulation` does), set every track's `mixRamps` entry active with `gain1` / `pan1` / `spread1` from them (what `computeMixRamps` would have left), and prime the track filters to those modulated targets (`OfflineRender.primeTrackFilters` seam, moved to a shared place if needed). The test must go red without this priming.
- `prepareTransport`: in SONG mode with rows: start row = the selected row's index (row 0 when none), `s = SongTiming.rowStartSteps(...)` from `pending` (published master lengths), `position.reset`, then `position.enterSong(atRow:)` semantics with the clock at `s` (`armForStart(atStep: s)`); then every synced LFO: `lfo.primeSyncedStart(gridSteps: Double(s), seed: <the play's S&H seed>)`, quiescent: `phase = frac(c)`, `lastGridCycles = c` with `c = s x division.cyclesPerBeat / 4`, and for sample-and-hold the generator reseeded with the play's seed, the first draw made and `floor(c + phaseOffset)` further draws (the draws a play from 0 makes by `c`; verify by a unit test comparing against ticking from 0 in step-sized blocks), with `appliedSampleHoldSeed` set so `tick` does not redraw. PATTERN mode and SONG from row 0 (`s == 0`) keep today's exact start path. The S&H seed comes from an injectable `@ObservationIgnored var sampleHoldSeedSource: () -> UInt64` (default `UInt64.random(in: 1 ... .max)`), so tests can fix it.
- `renderBlock` also stores `songState` (S9; -1 while `!songActive`). `SequencerEngine` observed `playingSongRow: Int` (-1), `songElapsedSamples: Int` (-1), both set by the poll only on change. The poll: unpack; if `ended` -> `stop()` (S7). `stop()` and `prepareTransport` store -1.
- `start()` in SONG with an empty song does nothing; `canPlay: Bool` (false in SONG with no rows) for the Play button and Space.
- [ ] **Step 1: Failing tests** in `SongTransportTests` (NullAudioOutput + `prepareTransport` / `renderBlock`; blocks of exactly `stepSamples` frames, so playback from row 00 and from row 02 share the block grid):
  - `playFromRow02BitIdenticalToReachedFromRow00` (Done when): rows 00 / 01 / 02, row 01 a silent pattern long enough for row 00's voices to end, no FX tails (if the default master chain holds state, bypass it in the test and say so), at 180 BPM (S19), a synced square LFO bound to a track's gain and a synced S&H LFO (division well under one cycle per step) bound to its filter FREQ, fixed S&H seed: output from row 02's start sample in the play from row 00 equals the play started at row 02, sample for sample, over row 02.
  - `primeSyncedStartMatchesTickingFromZero` for sine, square and S&H at several divisions (all under one cycle per 64 frames) and phase offsets including 0 and 0.75: the reference ticks from 0 in 64-frame blocks.
  - `rowTimesEqualRenderedLength` (Done when, playback half): the poll's `songElapsedSamples` at each row start equals `SongTiming.rowStartSamples`; the song end is signalled in the block containing sample `totalSamples`.
  - `songEndStopsTransport`: after the end the poll stops (`isPlaying == false`, `songState` -1) and the meter poll does not keep updating meters after it (`MeterUiState.tick` checks a stopped flag after `onPoll`); LOOP keeps playing.
  - `emptySongCannotPlay`; `patternModeStartUnchanged` (existing guards stay green).
  - `AudioThreadSafetyTests.noAllocationsStartingMidSong`.
- [ ] **Step 2-4:** fail, implement, filter + full suite green.
- [ ] **Step 5:** Commit `feat: play the song from a row with LFOs matching`.

### Task 4: Song editing, undo, mode and pads

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (song edit API), `Sources/GroovyBox/Models/PatternHistory.swift` (`song` in entries), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`recordEdit` / undo / redo, `padClick`, queue key, New Pattern / Init)
- Test: `Tests/GroovyBoxTests/SongEditingTests.swift`

**Interfaces:**
- `PatternView` song edits, each through `edit(PatternEdit(name:tracks: [], coalesceKey:, includesSound: false))` so it is one undo step, publishing once: `insertSongRow()`, `duplicateSongRow()`, `deleteSongRow()`, `moveSongRow(by delta: Int)`, `setSongRowPattern(_:id:)`, `setSongRowRepeats(_:id:)` (coalesce key `"song-repeats-<id>"`), `toggleSongRowMute(track:id:)`, `setSongLoop(_:)`; they keep `selectedSongRow` sensible (insert / duplicate select the new row; delete selects the row that took its place). Undo names: "Insert Row", "Duplicate Row", "Delete Row", "Move Row", "Change Row Pattern", "Change Repeats", "Mute in Row", "Song Loop".
- `PatternHistoryEntry.song: Song?` (the before state; nil when the edit is not a song edit). `PatternEdit` gains `includesSong: Bool = false`, and every song edit passes `includesSong: true`. `currentEntry`, `inverse(of:)` and `apply` in `SequencerEngine` all carry `song` (plan review I4: `finishEdit` drops an entry equal to its inverse, so a song entry must differ from it when the song changed and equal it when not). Undo / redo of an entry with `song` restores `pending.song` (ids included), keeps `selectedSongRow` valid and publishes; it does not change the selected pattern (`pattern` stays nil for song-only entries).
- In SONG mode `padClick` only selects; `queueSelectedPattern` (Cmd+Return) does nothing.
- New Pattern / Init: song cleared, `songMode = false`, `selectedSongRow = nil` (S15).
- [ ] **Step 1: Failing tests:** a no-change song edit (repeats set to its own value) leaves no undo step; undo an insert, insert again: the two ids differ (I3); each edit is exactly one undo step and undo / redo restore the song byte-identically (ids included); repeats drag coalesces into one step; edits publish (the handoff's newest slot carries the song); `padClickInSongModeOnlySelects`; `queueKeyIgnoredInSongMode`; `newPatternClearsSong`; selection after delete / undo stays valid.
- [ ] **Step 2-4:** fail, implement, filter + full suite green.
- [ ] **Step 5:** Commit `feat: edit the song with undo`.

### Task 5: Presets and session

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (`SongPreset`, `SongRowPreset`, `song`, `songMode`), `Sources/GroovyBox/Sequencer/PatternView.swift` (save / `loadPreset`, comparison data), `Sources/GroovyBox/Models/SessionPersistence.swift` if needed
- Test: `Tests/GroovyBoxTests/SongPresetTests.swift`

**Interfaces:** S10. Load: rows clamped (pattern 0..15, repeats 1..64, at most 128 rows, unknown mute names ignored), fresh ids, `selectedSongRow` = row 0 or nil, `songMode` from the file (nil -> false). A file without `song` -> empty song, PATTERN. The load while playing follows S8.
- [ ] **Step 1: Failing tests:** `songRoundTripsThroughPreset` (Done when: three rows with mutes, LOOP on, SONG mode: encode, decode, load into a fresh engine: rows equal ignoring ids, loop and mode equal); `songRoundTripsThroughSession` (SessionPersistence save / restore into a fresh engine); `oldFileOpensWithEmptySongInPatternMode` (and renders bit-identically: existing guard); `malformedSongClamps`; `songEditMarksUnsavedButModeDoesNot`; `openWhilePlayingInSongMode` (S8).
- [ ] **Step 2-4:** fail, implement, filter + full suite green.
- [ ] **Step 5:** Commit `feat: save and load the song`.

### Task 6: Song export (audio and MIDI)

**Files:**
- Modify: `Sources/GroovyBox/Export/OfflineRender.swift` (song render), `Sources/GroovyBox/Export/ExportLength.swift` (`songCapSeconds = 1800`, availability), `Sources/GroovyBox/Export/BackgroundExport.swift` (`ExportRequest.source`), `Sources/GroovyBox/Export/ExportController.swift` / wherever the request is run, `Sources/GroovyBox/Export/ExportView.swift` (SOURCE, S13), `Sources/GroovyBox/Export/MIDIExporter.swift` (song events), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`makeExportSnapshot` keeps the song)
- Test: `Tests/GroovyBoxTests/SongExportTests.swift`

**Interfaces:**
- `OfflineRender.renderSong(_ snapshot:, trackIndices:, output:, progress:) -> [StereoBuffer]?`: the snapshot's pattern with `songMode = true`, `song.loop = false`, queue dropped, `preparePublished`; position `reset`, `enterSong(atRow: 0)`, `armForStart(atStep: 0)` (as Play from row 00), length `N = SongTiming.totalSamples`; RING OUT through the existing ring-out loop, except that no silent swap is needed (the callback goes silent at the song end); `dry` (BYPASS FX) records `N`. Progress budget `N + ringOutCapSeconds`. Hand the recorded arrays to the writer without a copy (S17). An empty song renders nothing (the sheet never offers it).
- `ExportLength.songAvailable(totalSamples:) -> Bool` (`<= 1800 s`), `ExportSource { case pattern, song }`.
- `MIDIExporter.generateSongEvents(pattern:trackIndex:) -> [MIDIEvent]`: for each row in order, its pattern's rhythm (`rhythm(at:)`, kit from `tracks`), `repeats x masterLength` steps on the row-local clock (`trackStep` with the row's `masterStep` / local count, as the callback plays it), tick offset = the row's start steps x ticks per step; no events for a track muted in that row. `exportMix` / `exportStems` take the source.
- [ ] **Step 1: Failing tests:** `songExportEqualsPlaybackFromRow00` (Done when: the three-row song with a synced LFO: the RING OUT mix equals whole-callback playback from row 00 (`OfflineRenderTests.playback` style) on `0..<N` within 1e-4, stems too); `songExportPreTailLengthIsTotal` (Done when: a song whose last row ends in silence exports exactly `totalSamples` long; with a ringing tail it is longer and the first `totalSamples` match); `songExportUnavailablePast30Minutes` (Done when, asserted on `ExportLength.songAvailable` in samples, never by rendering 30 minutes: 1800 s available, 1800 s + one step not; the sheet model disables Song with the note); `midiSongWritesRepeatsAndOmitsRowMutes`; `exportRequestSourceDefaults` (Song preselected in SONG mode with rows).
- [ ] **Step 2-4:** fail, implement, filter + full suite green.
- [ ] **Step 5:** Commit `feat: export the song (audio and MIDI)`.

### Task 7: Song panel, toolbar switch, keys

**Files:**
- Create: `Sources/GroovyBox/Views/SongPanel.swift`, `Sources/GroovyBox/Models/SongRowModel.swift` (pure, testable)
- Modify: `Sources/GroovyBox/ContentView.swift` (panel right of the grid in SONG), `Sources/GroovyBox/Views/TransportToolbar.swift` (PATTERN / SONG switch next to Play; in SONG `elapsed / total`; Play disabled per `canPlay`), `Sources/GroovyBox/Views/PatternCommands.swift` (Song Mode Cmd+Shift+K, S11), `Sources/GroovyBox/KeyboardNavigation.swift` (song-list keys; grid ignores keys while the song list has focus), `Sources/GroovyBox/Views/PatternPadStrip.swift` (SONG click = select), `docs/UI_GUIDELINES.md` (side panel convention)
- Test: `Tests/GroovyBoxTests/SongRowModelTests.swift`, `Tests/GroovyBoxTests/KeyboardNavigationTests.swift`

**Interfaces:**
- `struct SongRowModel: Equatable { let id, index: Int; let number: String /* "00"-"7F" */; let pattern: String /* "01"-"16" */; let repeats: String /* "x4" */; let mutes: [MuteLetter]; let time: String /* "00:32-00:48" */; let isPlaying, isSelected: Bool; let accessibilityLabel: String }`, `struct MuteLetter { let letter: Character; let muted: Bool }` (letters K S H O C B from the track names; fallback the label's first letter), `static func rows(song:, masterLength:, stepSamples:, playingRow:, selected:, trackNames:) -> [SongRowModel]`, `static func total(...) -> String`. Label like "Row 01, pattern 2, 2 times, snare muted, 0:32 to 0:48, playing".
- Panel per the design mockup: header `ROW PAT REP MUTE TIME`, rows (pattern and repeats via menus / steppers, mute letters as buttons, muted letter in the muted colour, unmuted dimmed), playing row highlighted and scrolled into view (`ScrollViewReader`), buttons Insert / Duplicate / Delete / Up / Down, LOOP toggle, `total mm:ss`; empty song shows a hint ("No rows yet. Add a row to start the song.") and an Add Row button. Fixed width 300 pt (S14).
- [ ] **Step 1: Failing tests:** row model numbers / times / labels for the three-row song, playing and selected flags, hex 7F at row 127; mute letters; song-list key mapping (pure function from key to song action, as `KeyboardNavigation` does for the grid) and the grid returning `.ignored` while the song list has focus.
- [ ] **Step 2-4:** fail, implement, `swift build`, filter + full suite green. Launch is a hand check.
- [ ] **Step 5:** Commit `feat: song side panel and PATTERN / SONG switch`.

### Task 8: Manual, docs, Xcode project

**Files:**
- Create: `Sources/GroovyBox/Manual/Pages/SongPage.swift` (Part 1, plain language: rows, repeats, mutes, time, PATTERN / SONG, Play from a row, LOOP, editing while playing, export), register it in `ManualBook`.
- Modify: `PresetsSessionsPage.swift`, `ExportPage.swift`, `KeyboardShortcutsPage.swift` (S11 keys), `PatternsPage.swift` (pads in SONG), `README.md`, `TODO.md` (backlog line for a pattern sequencer / song if any), `docs/UI_GUIDELINES.md` (if Task 7 did not), `docs/testing.md` (new suites), design status line ("Status: built 2026-12-07, plan `docs/plans/2026-12-07-song-mode-plan.md`"), `GroovyBox.xcodeproj` via `xcodegen generate`.
- [ ] **Step 1:** `swift test --filter Manual` green.
- [ ] **Step 2:** `xcodegen generate`; the project lists the new files.
- [ ] **Step 3:** Commit `docs: song mode manual page, shortcuts, docs`.
