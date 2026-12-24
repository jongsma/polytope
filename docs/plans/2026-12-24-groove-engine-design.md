# Groove engine -- Design

Status: approved, 2026-12-24 (issue #14).

## Why

The user: "There is a lack of customisability in the grooves. We should also have the option to import user grooves."

Today a groove is one of four fixed styles (`Const.grooveStyles`) that delay every second 16th for the whole kit. The names overstate the swing. With swing measured the usual way (where the second 16th falls within its pair, 50% is straight, 66.7% is triplets):

| Style today | Offset (steps) | Real swing |
| --- | --- | --- |
| Straight | 0 | 50% |
| Swing 55% | 0.05 | 52.5% |
| Swing 65% | 0.12 | 56% |
| Shuffle | 0.16 | 58% |

Groove cannot play a hit early, cannot change velocity, cannot differ between tracks, and is left out of MIDI export.

## Goals

- A groove the user can shape: swing amount, timing, velocity and random, plus an amount per track.
- A good built-in set: plain swing, the MPC / Linn and TR-909 settings, and a few played feels from real drummers.
- Import of the user's own grooves from MIDI files and Ableton `.agr` files.
- MIDI export plays in a DAW the way the session plays in Polytope.

## Non-goals

- Extracting a groove from audio.
- A different groove per pattern or per track (one groove for the kit).
- A groove editor with a handle per step.
- Exporting grooves as files.
- Live 12's binary `.agr` format.
- Hiccup mode (issue #10): per-hit drift of the sound stays its own item.

## Anti-goals

- No clutter in the main window: the only additions are the popover, opened from the groove name, and one knob on the TRACK tab.
- Existing sessions must not change sound.
- No groove content we have no right to ship. Ableton's library is under its EULA (no redistribution), and the "Grooves From Mars" pack has no open licence: neither is a source for built-ins.

## Approaches

How early hits play:

- **1. Look one step ahead (chosen).** At each step boundary the callback also schedules the next step's early hits. The beat stays on the grid, which suits a later plugin and Link. Cost: a hit is decided up to one step before it sounds, and step 1 of a pattern cannot play early.
- **2. Delay the whole kit by a constant.** Simpler, keeps every early hit, but the sound trails the playhead and the synced LFOs, and exports and the plugin need a correction.
- **3. Late only.** Least work, but imported grooves lose their early hits.

The user picked 1.

Who the groove applies to: one groove for the kit with an amount per track (chosen), a groove per track (six menus, clutter), or one amount for everything (the kick always swings along).

Where the controls live: **A, a small popover plus a GROOVE knob on the TRACK tab (chosen)**, or B, a large popover with the full list and all six amounts (covers the grid).

## Decided

Items marked (call) were filled in by Claude; the user can veto them on reading.

### The groove

- A groove is a name plus a table of 1 to 64 steps (16ths). Each step has a timing offset as a fraction of a step, from -0.5 (early) to +0.5 (late), and a velocity ratio relative to the groove's own average (1 = unchanged).
- The table repeats at its own length: index = pattern-local elapsed step modulo the groove's length, so a 3/4 or 7/8 groove repeats correctly. As today it follows time, not a track's own step, and restarts when a pattern starts.
- A step the groove has no note for has offset 0 and ratio 1. (call)

### Controls

Kit-wide, in the popover:

| Knob | Range | Default | Effect |
| --- | --- | --- | --- |
| SWING | 50 to 75%, steps of 0.5 | 56% | Only for the Swing groove, in the place of TIMING. Offset of every second step = 2 x swing - 1 |
| TIMING | 0 to 100% | 100% | Scales the groove's offsets |
| VELOCITY | 0 to 100% | 100% | Scales the groove's velocity ratios towards 1. Disabled for a groove with no velocity differences |
| RANDOM | 0 to 100% | 0% | Adds a random offset to each hit, at 100% at most 0.12 step either way (15 ms at 120 BPM). Timing only |

Per track, on the TRACK tab after VELOCITY: **GROOVE**, 0 to 100%, default 100%, in the track colour. It scales the track's offset, velocity change and random together; at 0% the track plays exactly on the grid with its own velocities.

- Final offset = track amount x (timing x groove offset + random), clamped to -0.5...+0.5 step.
- Final velocity = step velocity x (1 + track amount x velocity x (ratio - 1)), clamped to the 1...127 range.
- Choosing another groove keeps the knob positions. (call)
- None of these are LFO targets. (call)
- Undo follows what the groove menu (kit knobs) and the CHOKE and MONO controls (GROOVE) do today. (call)

RANDOM is a fixed function of the track and the elapsed step since Play, so it differs from pass to pass, but an export always gives the same result, equal to playback from Play. No allocation and no system random source on the audio thread.

### Built-in grooves

| Group | Grooves |
| --- | --- |
| Basic | Straight; Swing (with the SWING knob) |
| MPC / Linn | 54, 58, 60, 62, 66, 70, 75% |
| TR-909 | Shuffle 2 to 6: offsets of 1/12, 2/12, 3/12, 4/12, 5/12 step (54.2, 58.3, 62.5, 66.7, 70.8%) |
| Drummers | about 8 played feels, among them funk, hip hop and jazz |

- The 50% settings of the MPC and 909 groups are left out because they equal Straight. (call)
- MPC / Linn values: Roger Linn's own list, given for the LM-1 (Attack Magazine interview, https://www.attackmagazine.com/features/interview/roger-linn-swing-groove-magic-mpc-timing/2/). The 909 values agree between the MIT-licensed Replicant909 project's README and 909 groove files measured on the user's Mac. Only the numbers are used; no code or files are copied. The SP-1200 is described as almost identical to the Linn set, so it gets no group.
- Drummers: derived from the Groove MIDI Dataset (Google LLC, CC BY 4.0, https://magenta.tensorflow.org/datasets/groove). Each is a 1 or 2 bar, 4/4 table averaged over the bars of one performance. A script in `scripts/` makes the tables from a downloaded copy; the dataset itself is not committed. The builder downloads the MIDI-only version from the dataset page; if that is not possible, the item is built without the Drummers group and the batch report says so. (call) Names describe the feel ("Funk 1"), not a person. The builder makes the selection, and the user judges it by ear in the hand check.
- Credit: `NOTICE`, the About window's Acknowledgements and the manual name the dataset, its authors, the licence, and that the data was changed.

### Import

- **Import...** in the popover opens a file panel for `.mid`, `.midi` and `.agr`; several files at once are fine.
- MIDI: Standard MIDI Files type 0 and 1 with ticks-per-quarter timing. All tracks and channels count. Tempo is ignored. The length is the end of the last track, rounded up to a whole bar of the file's time signature (4/4 if none). (call)
- `.agr`: XML, either plain or gzip-compressed (both exist in the user's library). Note times and velocities come from the `MidiNoteEvent` elements (`Time` in quarter notes) and the length from `LoopStart` / `LoopEnd`. The amounts stored in the file are ignored; Polytope's knobs do that job. (call) Decompression and XML parsing use system frameworks only.
- Each note belongs to its nearest 16th; an exact tie goes to the earlier one, so 75% swing survives. If several notes share a 16th, the loudest counts, and among equals the earliest. A note just before the loop end that belongs to the next bar's first 16th becomes an early step 1.
- At most 64 steps (4 bars of 4/4): longer files use their first 64 steps, and the user is told.
- Velocity ratios are taken against the average velocity of the steps kept.
- Failure is always a plain message naming the file, with nothing imported from it: a Live 12 binary file (first bytes `ab 1e 56 78`; the message says Polytope reads MIDI files and older `.agr` files), a file with no notes, SMPTE timing, or damaged data. Files are untrusted input: cap the read and the decompressed size, and never crash on malformed data.
- An imported groove is selected at once and appears under **My Grooves**, named after its file; a name already in use gets a number.
- Stored one file per groove in `~/Library/Application Support/GroovyBox/Grooves/`, following `SoundLibrary` and `PresetLibrary`.
- When a My Grooves entry is selected, a small menu beside the groove menu offers Rename and Delete. (call)

### Sessions and presets

- A session stores the whole selected groove (name and table), the kit knobs and each track's GROOVE amount, so it plays the same on another Mac and after the groove is deleted from My Grooves. A groove found only in the session still shows by name.
- Files from before this change load with the same sound: Swing 55% becomes Swing at 52.5%, Swing 65% becomes 56%, Shuffle becomes 58%, Straight stays, and every GROOVE amount is 100%. Hits land on the same samples as before.
- The `defaultGrooveStyle` preference is mapped the same way; the factory default keeps its sound (Swing 56%). The Preferences picker offers the built-in grooves, with Swing at 56% (a mapped older value is kept until changed). (call)
- Factory presets keep their sound; their files may be rewritten to the new form.
- Sound presets do not carry the GROOVE amount: it belongs to the track, like choke and mute.

### The popover

```
[ Drummers / Funk 2  v ]                 [ Import... ]
1 BAR
|  |  |  |  |  |  |  |  |  |  |  |  |  |  |  |     one line per 16th
   (TIMING)        (VELOCITY)        (RANDOM)
```

- Opened by clicking the groove name in the control bar's display, or the note icon in SONG. The display keeps its fixed width; a long name is truncated, with the full name in the tooltip and the accessibility value.
- The groove menu groups the grooves as in the table above, with My Grooves last.
- The picture shows one bar: a bar per 16th, its height the velocity and its position the timing, with early steps in a second colour. It follows the knobs (not RANDOM). A groove longer than a bar shows its first bar and its length in bars. (call)
- VoiceOver gets a text summary of the picture; the knobs follow the existing `KnobView` accessibility.

### Playback

- Early hits: at a step boundary the callback plays the current step's hits and queues the next step's hits whose final offset is negative. It remembers, per track, which step was already played early, so a hit never plays twice.
- A hit that should have been early but was not queued in time (a step just switched on, a knob just turned, the first step after a load) plays on its grid line instead of being missed.
- A master pass's first step never plays early: its negative offsets become 0. So a pattern switch, a song row change, the pass marker and the per-pass noise restart stay decided at the wrap, and nothing plays before Play or before an export starts.
- An early-played hit is remembered by pattern and track step as well as elapsed step. If an edit, a load or a length change makes the next step a different hit, or a pass start, that hit still plays on the grid. (call)
- Mute, solo, song-row mutes, steps and velocities are read when the hit is queued.
- The pass marker (`addPassStart`) sits on the boundary itself, so it always comes after the previous pass's hits and before the new pass's.
- Events reach the voice pool in time order. Today the queue relies on one offset per step; with per-track offsets the merge in `StreamingVoices.prepareBlock` has to order by sample, keeping scan order for equal samples (a track's chokes before its trigger).
- The queue's capacity (`GDSP_MAX_EVENTS`, 128) is checked for the new worst case (two steps' events, all tracks, chokes included) and raised if needed.
- Choke groups: "same step" keeps meaning the same step, not the same sample. With "both play", two members on one step both sound even when their GROOVE amounts differ; with "lower track wins", only the lower one sounds. Across steps the later-sounding hit cuts the earlier. The "both play" rule compares sample offsets today (`StreamingVoices.addChoke`, `spareSameOffset`), so it has to compare the step instead. (call)
- Trigger envelopes fire on the hit's final sample with its final velocity.
- STUTTER, delays, synced LFOs, the playhead and the song clock stay on the grid.
- The audio-thread rules hold: tables are prepared at publish, and nothing on the audio thread allocates or locks.

### Export

- Audio export goes through the same callback and matches playback.
- "Full cycle" uses the groove table's repeat period; RANDOM does not count towards it, since it never repeats. (call)
- MIDI export, pattern and song, includes the groove: note times (rounded to the file's 480 ticks per quarter), velocities and RANDOM. A note ends before the same note's next start. With Straight and RANDOM 0, the file is byte for byte what it is today. As today, mixer mute and solo and the choke rules are not applied to MIDI. (call)

### Docs and manual

- A new `docs/engines/GROOVE.md` (model, formulas, sources, import rules); `docs/architecture.md` for the look-ahead and the event order; `docs/UI_GUIDELINES.md` for the popover; `docs/testing.md`; notes elsewhere that say a groove only delays.
- Manual: the groove in Getting started, the GROOVE knob on the track settings page, Preferences, Presets and sessions, Export (the MIDI section now says the groove is included), and a section on importing.
- The batch report carries the line for the next release notes.

## Left to the builder

- Data types and file format, whether the look-ahead lives in Swift or C++, and how the event order is kept, within the rules above.
- Popover sizes, the wording of messages, the second colour.
- Which performances become the Drummers grooves, and their exact number (6 to 10).

## Tests the design needs

- Built-in tables: each swing groove's odd steps land at the stated percentage.
- Old sessions: for each of the four old styles at several tempos, trigger samples equal the old formula's.
- Early hits: a groove with an early step triggers on the exact sample, once per pass, across block boundaries and at several tempos; step 1 of a pass never plays early; a step switched on too late plays on the grid; turning GROOVE across zero neither doubles nor loses a hit.
- Per-track amounts: one track at 0% stays on the grid while another at 100% is grooved; events come out in time order; the choke rules hold with differing amounts.
- Velocity: ratios scale as stated, stay within range, and a groove's average step velocity ratio is 1.
- RANDOM: two passes differ, and two exports are identical and equal playback.
- Import: MIDI, plain `.agr` and gzip `.agr` files give the expected tables, from small fixtures written for the tests (never Ableton's own files); the binary format, truncated and empty files give an error without a crash.
- A session with an imported groove round-trips and plays the same without the My Grooves file.
- MIDI export: grooved ticks and velocities match the played hits to the tick; the straight case is byte-identical to today.
- `AudioThreadSafetyTests` stay at zero allocations with an early, random groove and all tracks hitting.
- The control bar fits with the longest groove name; `ManualCompletenessTests` stay green.

## Hand check

Yes: the feel is judged by ear. The Drummers selection, an import of the user's own `.agr` files, the popover, and a MIDI export opened in a DAW.
