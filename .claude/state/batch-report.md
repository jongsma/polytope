# Batch report: loop/batch-2026-12-06

Branch: `loop/batch-2026-12-06`, base `9536144` (main, 2026-12-06).
Queue: RING OUT export matches playback up to N; Multiple patterns (Check: hand); Song mode (Check: hand).

## Items

### RING OUT export matches playback up to N -- done
Exports were already right: the tests compared them against a playback reference that stopped its last audio callback exactly at the pattern end, which real playback never does, so a moving LFO looked different there. The tests now compare against playback in whole callbacks, the loosened S&H test checks all the way to the pattern end, and a square-LFO case was added. No app code changed, so nothing to hear.
Rulings:
- The cause is the tests' reference, not the render path (export vs whole-callback playback measured bit-identical on 0..<N for 3 S&H seeds and the square LFO); no `Sources/` change, a deviation from the design's presumed render-path fix. If wrong: only a different playback model (another device buffer size) would differ, and block-rate LFOs differ per buffer size anyway.
- New `playback` test helper instead of changing `live` (another test needs `live`'s exact frame counts).
- The other three RING OUT-through-N comparisons (filter sweep, envelopes, MONO) switched to `playback` too.
- No release note or manual change (nothing user-visible).
Check: none (covered by the tests).

### Multiple patterns -- done
A session now holds 16 patterns that share one kit (sounds, FX, mixer, LFOs, envelopes). A pad strip above the grid shows them; clicking a pad while playing queues it (the pad blinks orange) and it starts right after the current pattern's last step; when stopped it just selects. Option-click does the other action, and Preferences > Tracks > Patterns can swap the two. Patterns can be copied, pasted and cleared (pad context menu, Edit menu, Option+Cmd+C / V / Delete), stepped with Cmd+[ / Cmd+], and the selected one queued with Cmd+Return. Undo is one history for the whole session and jumps to the pattern an undo step belongs to. Stop drops any queued pattern, Play starts the selected one. Saves hold all 16 patterns; old files open as pattern 1. Export renders the selected pattern. Custom envelope hits are per pattern. The per-track "Clear Pattern" is now "Clear Track".
Rulings:
- R1 rhythm-only bank plus a working copy of the selected pattern in the tracks, synced at publish. If wrong: an edit that bypasses the accessors could land in the wrong pattern.
- R2 the UI publishes a queued pattern index; the callback owns playing pattern and pattern start. If wrong: rework of queue plumbing only.
- R3 one packed atomic for playing pattern and local step (wraps after 2^26 steps, over a month). If wrong: none in practice.
- R4 pattern-local clock for master step, keep-running tracks and groove; synced LFOs stay on the global clock. If wrong: none for one-pattern sessions.
- R5 envelope hits carry a pattern; C++ step masks per pattern; ABI 14. If wrong: one more ABI bump.
- R6 drift setups are published when any pattern has stems for the track. If wrong: a little extra calibration.
- R7 presets gain `patterns` (16) and `selectedPattern`; `tracks` stays pattern 1, version stays 1. If wrong: pattern 1 is stored twice.
- R8 shortcuts: Option+Cmd+C / V / Delete, Cmd+[ / ], Cmd+Return; track "Clear Pattern" renamed "Clear Track". If wrong: a rename users see.
- R9 patterns 2..16 start empty. If wrong: none.
- R10 no grid playhead while the selected pattern is not the playing one. If wrong: the user may want a ghost playhead.
- R11 roll history per (pattern, track). If wrong: none.
- R12 every undo step records its pattern; undo / redo select it first; selecting breaks coalescing. If wrong: none.
- R13 (revised) opening a file while playing plays the loaded selected pattern from the next step (as before this item), not at the pattern end. If wrong: a load mid-play could switch less musically.
- R14 the end-of-pass decision lives in one helper (`nextPatternAtWrap`) for song mode to replace. If wrong: none.
- R15 no DRAFT entry in ReleaseNotes.swift (0.9.2 (8) shipped), so the release line is below, not in code. If wrong: the user adds it at release.
- R16 selecting a pattern does not mark the session unsaved. If wrong: a pad change is not saved as dirty.
- Pattern pad click / Track paste preferences live in a new "Patterns" section on the Tracks tab (no Sequencer tab exists). If wrong: one move.
- Queued colour is a fixed, non-overridable `Theme.queued` (orange / Catppuccin peach), so a user accent cannot hide the queued state. If wrong: none.
- Pan / Spread in the mixer follows the selected pattern's stems. If wrong: the mixer can show a stem control for a pattern not playing.
- Init keeps pattern 1's envelope hits and drops those of patterns 2..16; Init is not an undo step. If wrong: Init could be expected to be undoable.
- Loading reads pattern 1 from `tracks`, matches pattern rows by track name, and resets every rhythm first. If wrong: a renamed track's row in patterns 2..16 is dropped.
- A whole-pattern paste can publish rhythm and envelope hits one block apart (noted for song mode). If wrong: one block.
Check: hand
1. Play, click pad 2: it blinks orange and pattern 2 starts right after pattern 1's last step. Option-click a pad: it only selects (grid shows it, no playhead while another pattern plays).
2. Preferences > Tracks > Patterns: swap Pattern pad click and confirm click / Option-click swap roles.
3. Edit a queued pattern before it starts; make pattern 1 16 steps and pattern 2 12 steps and listen that the switch is on the beat and LFOs keep running smoothly.
4. Stop while a pattern is queued: the queue drops; Play starts the selected pattern.
5. Copy / paste / clear a pattern from the pad context menu and with Option+Cmd+C / V / Delete; Cmd+[ / Cmd+] steps pads; Cmd+Return queues the selected one.
6. Edit in pattern 3, select pattern 1, Cmd+Z: it jumps to pattern 3 and undoes there.
7. Preferences Track paste "Rhythm only": paste a track and check only steps, not sound, change.
8. Save, quit, reopen: all patterns and the selection are back. Open an older .groovy: it appears as pattern 1, others empty.
9. Open a preset while playing: it plays from the next step.
10. Export with pattern 2 selected: the file is pattern 2.
11. Custom envelope hits in pattern 2 do not fire in pattern 1.
12. With Reduce Motion on, the queued pad shows steady orange instead of blinking.
Release note (0.9.x What's New): "16 patterns per session: queue the next one from the pad strip and it starts right after the current pattern ends. Copy, paste and clear patterns; undo follows you across them."
User decisions:
- Add the release-note line above to the next ReleaseNotes.swift entry (none was in draft).
- Whether the "Clear Pattern" -> "Clear Track" rename and the Patterns section on the Tracks tab are where you want them.
- Benchmark: means flat (-12% to +2.6%, noise); the `cpuMax < 0.25` ceiling tripped on 3 Waveguide switching cases on the head and 9 on the base, so it is the known flaky max, not this item.

### Song mode -- done
A session now has one song: a tracker-style list of up to 128 rows (hex 00-7F), each a pattern, a repeat count (x1-x64) and per-track mutes, with each row's start and end time and the total. A PATTERN / SONG switch next to Play (also Edit > Song Mode, Cmd+Shift+K) slides the Song panel in to the right of the grid; Play in SONG starts at the selected row, the song stops after its last row or loops with LOOP, and Export can render the whole song (RING OUT, mix or stems, up to 30 minutes) or write it as MIDI.
Rulings (plan S1-S19, then the build):
- S1 rows have session ids from a counter outside `Song`, never reused (undo / load raise it). If wrong: none outside the session.
- S2 the callback re-finds the playing row by id at every adopted publish and every wrap; a deleted playing row finishes its pass, then the row now at its index plays. If wrong: an insert above plus a delete of the playing row within one step continue one row off.
- S3 repeats are compared live at each pass end (lowering below the passes played ends the row at this pass end). If wrong: one rule.
- S4 a pattern change on the playing row takes effect at its next pass end; row mutes switch only at a row start, so a mute click on the playing row is heard the next time the row starts (manual says so). If wrong: users may expect it at once.
- S5 switching mode while playing never moves the clock (synced LFOs continuous). If wrong: elapsed after a live switch counts from the row start.
- S6 Play from a row past 00 primes synced LFOs (phase, S&H draws), mix ramps and track filters to that song position; free LFOs and delay / reverb / envelope routes start from rest. If wrong: one block can differ there.
- S7 at the song end the callback goes silent and the 30 Hz poll runs Stop (tails ring up to ~33 ms). If wrong: none.
- S8 / S18 a load while playing in SONG enters the loaded song at row 00; a PATTERN load leaves a playing song at once; an ended song stays ended until Stop. If wrong: a less musical entry point.
- S9 song position via one packed heap atomic read by the poll. If wrong: one poll of display tearing.
- S10 saved as `song` (rows: 0-based pattern, repeats, mutes by track name; loop) and `songMode`; version 1; the mode is not part of "unsaved changes", the song is. If wrong: a mode switch does not mark the session edited.
- S11 keys in the focused Song panel: Up / Down, Option+Up / Down move, Left / Right pattern, - / = repeats, 1-6 mutes, Return insert, D duplicate, Delete / Forward Delete, L LOOP; Cmd+Shift+K mode. If wrong: key remaps.
- S12 / T4-1 a new row copies the selected row's pattern (else the selected pattern), x1, no mutes; refused at 128 rows. If wrong: none.
- S13 / T6-1..3 the export sheet gets a SOURCE row (Pattern / Song), shown when the song has rows, Song preselected in SONG mode; Song hides LENGTH / REPEAT and shows RING OUT without touching the saved TAIL; past 30 minutes Song is disabled with a note. If wrong: one control.
- S14 the panel is a fixed 300 pt. If wrong: a resize handle later.
- S15 / T4-6 New Pattern and Init clear the song and select PATTERN. If wrong: none.
- S16 no DRAFT release-notes entry; the line is below.
- S17 / T6-5 a song export is recorded in memory (reserved once, moved to the writer): about 0.64 GB for a 30-minute mix, about 3.8 GB for six stems. If wrong: very long stem exports need several GB; streaming is a follow-up (user decision below).
- S19 render-comparison tests at 180 BPM; export-vs-playback within 1e-4 (the existing convention).
- T2-R1 / R2 / R5 song end and empty-song edge rules (an emptied song ends at its next wrap; a PATTERN load after the end is not stuck silent).
- T3-R1 Play from row 02 equals reaching row 02 from row 00 bit for bit for tracks with the filter off; with the filter on it matches to about 1e-5 (-110 dBFS), because the filter's -120 dBFS dither stream is not reproducible even between two plays from row 00. A self-oscillating filter is not matched mid-song. If wrong: inaudible.
- T3-R2..R7 priming details (zero-frame LFO table, every LFO through the primer, unmodulated tracks as active ramps, envelope-moved filters armed, Play and Space disabled for an empty song).
- Song end ends a recording take as the Stop button does; Record is greyed out when Play is (empty song). If wrong: none.
- T4-2..T4-7 edit details (mute by track index, refused edits record nothing, each Move Row its own undo step, undo of Delete Row does not reselect the restored row, ids never reused).
- T5 an empty song with LOOP off saves as no `song` key; a file in SONG mode with no rows opens in SONG with Play greyed out.
- T6-4 song MIDI ignores mixer mute / solo (as pattern MIDI) and leaves out row-muted notes; T6-6 an empty or over-cap song renders nothing (the sheet never offers it).
- T7-1 MUTE letters are each track's name initial (K S H O C B by default; renamed tracks follow, two may share a letter); T7-3 Up / Down clamp, no wrap; T7-5 the whole panel takes keyboard focus, and a grid click gives it back; T7-6 the toolbar clock shows where Play would start while stopped; T7-7 Edit > Song Mode is greyed while a text field has the keys; T7-8 colours (playing row green tint, muted letter red, LOOP like FOLLOW); T7-9 repeats are a x1-x64 menu.
- Switching to SONG drops a queued pattern (it would otherwise fire on the way back to PATTERN).
- CLAUDE.md's pipeline paragraph updated (`advanceAtWrap`, song state); new gotcha: test callbacks larger than the rig's buffers.
Check: hand
1. Click SONG (or Cmd+Shift+K): the Song panel slides in at the right; PATTERN slides it out and the window looks as before. Check the grid still fits at the narrowest window.
2. Add rows (Add Row, Return), set patterns and repeats from the menus and with Left / Right and - / =; check row numbers 00, 01, ..., the TIME column and the total, and that the toolbar shows elapsed / total.
3. Make a song of a 16-, a 12- and a 16-step pattern (x2 / x1 / x3) and listen that every row change is on the beat.
4. Mute a track in one row (click its letter or press 1-6): it stops only in that row, and a long sound from the row before rings on.
5. Select row 02 and press Play: it starts there with the time showing that row's start; with a synced LFO on a gain or filter it should sound as when row 02 is reached from row 00.
6. Let the song end: transport stops. Turn LOOP on (or press L): it continues at row 00.
7. While it plays, insert / delete / move rows above the playing row and delete the playing row: the highlight follows and nothing jumps; change repeats of the playing row.
8. Undo / redo song edits (Cmd+Z / Cmd+Shift+Z), also while playing.
9. In SONG, pad clicks only select (no orange queue), Cmd+Return does nothing; editing a pattern the song plays is heard.
10. Record in SONG: the take starts with the song and ends when the song ends. With no rows, Play and Record are greyed out.
11. Export: SOURCE Pattern / Song; Song shows RING OUT only and no LENGTH / REPEAT; the file starts at row 00 whatever row is selected; check the disabled Song segment greys out for a song over 30 minutes (and the note). Export MIDI of the song: repeats written out, muted notes missing.
12. Save, quit, reopen: the song, LOOP and the mode are back. File > New Pattern clears the song.
13. Keys in the Song panel: Backspace and Forward Delete delete a row, Option+Up / Down move it, D duplicates; then click the grid and check arrows / Return work on the grid again; Space plays while the panel has focus; Tab to an inner button and press Return (it should not insert a row unexpectedly).
14. VoiceOver on a row reads e.g. "Row 01, pattern 2, 2 times, snare muted, 0:16 to 0:24, playing".
Release note (0.9.x What's New): "Song mode: chain patterns into a song in a tracker-style list (pattern, repeats, mutes per row, with times), play it from any row, loop it, and export it as one file or as MIDI."
User decisions:
- Add the release-note line above to the next ReleaseNotes.swift entry (none was in draft).
- "Bit-identical from any row" holds exactly for tracks with the filter off; filtered tracks match to about -110 dB (filter dither), and free-running LFOs (and delay / reverb / envelope modulation) are not matched when starting mid-song. OK as is?
- Mute clicks on the playing row apply the next time the row starts (the design's "mutes switch only at a row boundary"); say if you want them to apply at the next pass instead.
- Song stem exports are held in memory (about 3.8 GB for a 30-minute six-stem export). Streaming to disk is a possible follow-up.
- Benchmark: means flat against 19254da (-4.0% to +4.9%, average +0.8%, noise); both runs passed the cpuMax ceiling this time.

## Batch feedback fixes (2026-12-07)
- `8106794` style: larger type in the song panel (rows 13 pt, header 10 pt, panel 350 pt wide); `4c68ab4` the UI guidelines follow.

## Control bar (2026-12-07)
The top bar is a three-zone control bar in the expanded toolbar style: the preset name in its own title row; files (logo, Open, Save, a preset icon menu, Export, status icons) left; Record, Play, a display (PATTERN / SONG, TAP, BPM, groove, in SONG the song clock) and the 16 pattern pads as an 8 x 2 grid in the centre; MOD, Mixer, volume and meter right. The pad strip above the grid is gone. Tests in a real window prove nothing overflows or clips at the 1080 pt minimum, idle and with both status items, and the centre does not shift; the toolbar body does not redraw from the meter, clock or playing pattern. 2539 tests.
Rulings:
- Minimum window width stays 1080 (everything fits). If wrong: none.
- Export and recording status show as a small icon (ring / checkmark) with the message, Cancel and Reveal in a popover; the full forms only from 2320 pt wide. Cancel export is now one click more. If wrong: the full form needs a narrower layout.
- Volume slider shows at every allowed width (collapse threshold 1020 is below the minimum; the meter-popover form is a safety net). If wrong: none.
- Display rows 18 pt, PATTERN / SONG and TAP at mini size; the song clock in caption so the longest possible song fits; display 232 pt fixed width. If wrong: small text in the display.
- In SONG the groove is an icon menu (value in its tooltip). If wrong: one more click.
- Pads 26 x 19 pt, ring included in the 44 pt block. If wrong: slightly smaller pads than the spike.
- Fit tests need a window server (skipped headless); widths wider than the screen are skipped with a note.
- Icon and Text toolbar mode also keeps the centre visible at 1080, so toolbar display modes stay enabled.
- New gotcha: tall items in the unified toolbar; test windows need `isReleasedWhenClosed = false`.
Check: hand
1. Open the app: the title row shows the preset's name; files left, Record / Play / display / pads centred, MOD / Mixer / volume right; nothing in a ">>" menu. Narrow the window to its minimum and widen it.
2. Display: switch PATTERN / SONG, tap TAP, click BPM and type a tempo (Return / Escape), change the groove; in SONG the clock shows and the groove is an icon menu.
3. Pads: playing green, queued blinking orange, selected ring (not clipped at the edges), content dots; plain and Option click, right-click Copy / Paste / Clear, Cmd+[ / Cmd+] / Cmd+Return.
4. Export: the ring icon appears after Export; click it for progress and Cancel; when done the checkmark, click for Reveal in Finder. Record a take and check the saved notice.
5. View > Customize Toolbar / right-click the bar > Icon and Text: still fits.
6. Look: is the bar as readable as you hoped, are the pads big enough, does the display feel like an LCD?
Release note: "The top bar is regrouped like a studio control bar: files on the left, Record, Play, a display with tempo, groove and PATTERN / SONG, and the 16 pattern pads in the middle, windows and volume on the right. The pattern's name moves to the title row."
