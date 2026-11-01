# Track Length, Pages and Follow -- Design

Status: **built** (2026-11-02, loop batch `loop/batch-2026-11-02`; plan `docs/plans/2026-11-02-track-length-pages-plan.md`).

## Why

Patterns longer than 16 steps exist in the data model, and the generators and fills already cover the full length, but the grid always draws 16 steps: 32- and 64-step patterns are edited blind, and Preferences offers only 16 ("32 and 64 ship in a future release"). The user wants to work the way their Elektron boxes do: see 16 steps at a time, page through up to 64, let the grid follow the playhead, and give every track its own length so odd lengths run against each other (a 7-step hat against a 32-step kick and a 35-step bass). Beta tester B asked for the same polymeter ("12-step hat against a 16-step kick").

This design replaces two backlog lines in `TODO.md`: "Show steps beyond 16 in the grid" and "32 and 64 steps per loop", plus the "Per-lane length (polymeter)" sub-item of tester B's per-track lanes line.

## Goals

1. **Per-track length.** Each track has its own length, any whole number from 1 to 64, and loops at that length: a 7-step track in a 64-step pattern keeps looping (7, 14, 21, ...).
1a. **Per-track reset.** Each track chooses on the TRACK tab whether it **keeps running** (default: it just loops at its own length forever, free-running polymeter) or **resets at the master length** (it restarts at its step 1 each time the master-length track wraps, so a 7-step track in a 64-step pattern plays 9 full passes plus one step, then starts over).
2. **Master length.** The longest track's length is the pattern's master length. It sets how many pages exist, when Follow flips, and the default export length.
3. **Pages.** The grid always shows 16 steps. Page buttons (1-16, 17-32, 33-48, 49-64) above the grid pick which 16 every row shows. Only as many buttons as the master length needs are shown (a 35-step master shows three); with every track at 16 or shorter the buttons are hidden.
4. **Follow.** A FOLLOW toggle next to the page buttons. When on, the grid flips to the page the master-length track is playing as its playhead crosses into it (and back to page 1 when it wraps). When off, the page stays where the user put it.
5. **Steps past a track's end.** On a page where a track has fewer steps than shown (a 7-step track on page 1 shows steps 8-16 past its end; a 16-step track on page 2 shows nothing), those cells are drawn with the same diagonal stripe pattern used for a bypassed FX, and they cannot be toggled or painted.
6. **Per-track playhead.** Each row shows its own playing step, since tracks wrap at different moments.
7. **Shortening keeps the steps.** Shortening a track hides the steps past the new end; lengthening it again brings them back as they were (Elektron behaviour). Only "Clear pattern" empties them.
8. **TRACK tab.** A new editor tab, first in the row: TRACK, then RHYTHM, SOUND, FX (PITCH stays where it is for tonal tracks). It holds the selected track's settings that belong to the track itself: LENGTH (new), the reset choice (KEEP RUNNING / RESET AT MASTER, new) and CHOKE (moved here from the RHYTHM panel). Later per-track settings (velocity painting, p-locks, the rest of tester B's lane settings) are meant to land here too.
9. **Export length.** The export sheet's STEPS picker (16 / 32 / 64) is replaced by a length choice: **Longest track** (default) -- the export runs for the master length, and shorter tracks cycle inside it -- or **Full cycle** -- the export runs until every track lines up again, so the file continues the polyrhythm when placed back to back. The full cycle is the least common multiple of the master length and the lengths of the tracks that keep running (a track that resets at the master length repeats with the master). REPEAT (1-16x) stays and repeats whichever length is chosen. Applies to the LOOP tail mode; RING OUT adds its tail after the chosen length, as today.

## Non-goals

- Per-track speed or scale (Elektron's per-track 1/2x, 2x): not asked for.
- More bars (2, 4, 8) and steps beyond 64: separate backlog items.
- Velocity painting, p-locks, brush cursor: separate items that may later use the TRACK tab.
- Changing how a generator's rhythm is computed beyond giving it the track's length.

## Anti-goals

- An existing session or preset must open and play exactly as before (a 16-step session stays 16 on every track; a saved 32-step pattern opens with every track at 32).
- With every track at 16, the app looks and behaves as today: no page buttons, no stripes.
- No new allocation, locks or observation on the audio thread (CLAUDE.md audio pipeline rules); a length change reaches the callback through the existing pattern publish.

## Decisions by the user

- Elektron-style paging with up to four 16-step page buttons and a FOLLOW toggle.
- Track length is set per track, any value 1-64; odd lengths are welcome.
- Every track loops at its own length. A per-track choice on the TRACK tab: keep running (default) or reset at the master length.
- Steps past a track's end on the visible page are greyed with the bypassed-FX stripe pattern.
- Shortened steps come back when the track is lengthened again.
- The longest track decides Follow and the page count (master length).
- A new TRACK tab holds LENGTH; CHOKE moves there.
- Export: the STEPS picker becomes Longest track (default) or Full cycle; REPEAT stays and multiplies the chosen length.
- Generators with their own step count (Euclidean STEPS, Polyrhythm N1 / N2): on a generated track that knob is the track's length -- one value, kept in sync with LENGTH (a 7-step Euclidean hat is STEPS = 7).

## Claude's calls (for the user to check)

- **LENGTH control:** a value the user drags or steps (1-64) with the number shown, not a 64-entry menu. A double-click or keyboard entry may set it directly.
- **Default length:** Preferences "Step count" becomes "Default track length" offering 16, 32 and 64; it sets the length of new and cleared tracks. Out of the box it stays 16.
- **Clear pattern** (Cmd+Delete, one track) resets that track's length to the default length and its reset choice to keep running; Clear All does so for every track. Clear keeps the choke group, as it does today.
- **Randomise / Mutate** work over each track's own length. **Undo** snapshots include length and the reset choice. Changing the "Default track length" preference applies only to new or cleared tracks, never to the open session.
- **Copy / paste of a track** carries its length, as it carries the pattern and sound today.
- **Generators** (Euclidean, Drunk, Fibonacci and the rest, including the ROTATE and K ranges) work over the track's own length. Polyrhythm's two stems use N1 / N2 as written; the track's LENGTH follows the larger of the two (the builder records how N1 and N2 map). Fills (shift and the existing fill actions) cover the track's own length.
- **Generated tracks and shortening:** a generated track is recomputed over its new length, so only a Manual track's hand-set steps are kept hidden and come back when it is lengthened again.
- **Old sessions with a generator step count:** a Euclidean or Polyrhythm track saved with a step count different from the old pattern length (for example Euclid STEPS = 7 on a 16-step pattern, which played 7 steps padded with silence to 16) cannot keep both its generator and its sound under "STEPS is LENGTH". It opens as a Manual track holding exactly the steps it played, with LENGTH = the old pattern length, so it sounds the same (anti-goal); the user can switch it back to Euclidean. Tracks whose step count equals the pattern length keep their generator. (Cost if wrong: such tracks lose their live generator settings on first open.)
- **PITCH editor** (per-step notes on tonal tracks) pages with the grid.
- **Groove / shuffle** keeps following the master clock (indexed by the master step, as today's pattern step), so 16- and 32-step sessions get exactly today's offsets, and a swung odd-length track swings by its position in time, not by its own step index. (Cost if wrong: a 7-step hat swings differently on each pass; the alternative is groove by the track's own step.)
- **Synced LFOs** keep running off the master clock (`SequencerPosition.stepsElapsed`), not off any track's length.
- **Full cycle cap:** if the full cycle times REPEAT would be longer than 10 minutes of audio at the current BPM, the option shows the cycle length and is disabled with a short note; the Longest track export is unaffected.
- **MIDI export** follows the same length rule as audio (master length, or full cycle when chosen).
- **Undo:** a length change is one undoable edit, like other track edits.
- **Old files:** a preset or session with a pattern-wide `stepCount` decodes with every track at that count; new files save a length per track. Old builds opening a new file is not supported (as with earlier format changes).
- **Keyboard navigation** in the grid moves across page borders and flips the page when the cursor leaves the visible 16 (when Follow is off, or always -- the builder picks the one that does not fight Follow, and notes it).
- **Hand check:** this changes the grid used every day, so the item is marked `Check: hand`.

## Left to the builder

- How the callback derives each track's step from the master clock (for example a running step counter and `counter % length` per track), keeping it allocation-free and published through `PatternHandoff`.
- How the existing `SequencerPattern.stepCount` is replaced or redefined (for example as the derived master length).
- The exact look of the page buttons and the per-row playhead, following `docs/UI_GUIDELINES.md`, and the stripe pattern reused from the FX bypass.
- Where the Full cycle option sits in the export sheet (next to LOOP / RING OUT).

## Done when

1. Tests show per-track lengths play correctly: with tracks at 7, 16, 32 and 35 steps (master 35), a trigger-schedule test over at least 245 master steps shows each keep-running track hitting at `step % length` of its own pattern, and a 7-step track set to reset at the master length restarting at its step 1 on every multiple of 35. An old 16-step and an old 32-step session (including a generated Euclidean track) decode and play bit-identically to before (render hash recorded on the base commit).
2. Tests show the export lengths: the Longest track export of a 7 / 35 / 64 pattern (all keep running) is exactly 64 steps long and REPEAT 2 makes it 128; the Full cycle export is exactly lcm(7, 35, 64) = 2240 steps long, or 64 when the 7- and 35-step tracks reset at the master length; and a pattern whose full cycle times REPEAT exceeds 10 minutes reports Full cycle as unavailable.

The pages, Follow, stripes and the TRACK tab are judged by hand in the batch test.
