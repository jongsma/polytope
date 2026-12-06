# Multiple patterns (16 per session)

Date: 2026-12-06. Status: built 2026-12-06 (plan `docs/plans/2026-12-06-multiple-patterns-plan.md`); approved with the user in conversation.

## Intent

Polytope plays one pattern today, which makes it a loop toy rather than a tool for making tracks. This is the first of three projects that make it usable for whole songs:

1. **Multiple patterns** (this design): 16 patterns per session sharing one kit, queued switching.
2. **Song mode** (later design): chain patterns into a song, export the song.
3. **Audio Unit plugin with note triggering** (later design, the v1.x "Audio Unit support" item): in a DAW, holding C3 plays pattern 1, C#3 pattern 2, and so on.

Projects 2 and 3 are out of scope here, but this design must not block them. In particular, the audio thread must be able to switch patterns on its own, sample-accurately, because in project 3 a MIDI note-on arrives on the audio thread.

Replaces the `TODO.md` v1.x backlog line "Support for multiple patterns and a pattern sequencer" (the sequencer half moves to project 2).

## Goals

- 16 pattern slots per session.
- A pattern holds rhythm only; the kit (sounds, FX, mix) is shared by all patterns.
- Switching while playing is queued: the next pattern starts exactly when the current one ends.
- You can edit the next pattern while the current one still plays.
- Copy, paste and clear whole patterns.
- Everything saves: presets, the last session.

## Non-goals

- Song mode / pattern chains (project 2).
- MIDI note triggering and the plugin (project 3).
- Per-pattern sounds, FX, mix, BPM or groove (the user chose a shared kit).
- Immediate (mid-pattern) switching, or "switch at the next 16 steps". Possible later items.
- More than 16 patterns or pattern banks.

## Anti-goals

- A pattern switch that lands late, early, drifts or clicks. Timing is the point.
- The grid showing a pattern without it being clear which one is playing.
- A knob change that reaches only some patterns (one kit, never 16 copies to keep in sync).
- Breaking old sessions: an old `.groovy` file opens as pattern 1.

## What belongs where

**Pattern (x16), per track:** steps, velocities, manual steps, notes, rhythm mode and its generator settings, stems, rotation (`patternOffset`), length, reset-at-master rule. Also the trigger envelopes' selected hits (they mark steps).

**Kit (shared):** engine and synth params, track FX, delay, reverb, gain, pan, pan spread, timbre drift, mute, solo, MONO, choke group, name, display name, colour; LFOs and envelope shapes and bindings; master FX, master bus; BPM, groove, choke same-step rule.

The builder sorts any field not listed by this rule: does it describe *which steps play and how* (pattern) or *how a track sounds* (kit)?

## Behaviour

- **Playing.** The playing pattern loops. Its length is its master length (longest track, up to 64 steps), as today.
- **Pad clicks (user decision).** By default a plain click on a pad while playing *selects and queues* it; Option-click *selects only* (opens it in the grid for editing without queuing). A new preference, "Pattern pad click" (Preferences, Sequencer area), swaps the two: "Select and queue" (default) or "Select only", in which case a plain click selects for editing and Option-click selects and queues. While stopped, any click just selects.
- **Queued switch.** A queued pattern starts on the first step after the playing pattern's last step (the step where the master step would wrap to 0). Queuing again before then replaces the queued choice; queuing the playing pattern cancels the queue. When the switch fires, the selection (what the grid shows) does not move: if you queued with a plain click it is already the queued pattern; if you have since selected another pattern, you keep editing that one.
- **Stop and Play (user decision).** Stop drops the queue. Play always starts the **selected** pattern.
- **Pattern start.** When a pattern starts (transport start or a switch), every track, the groove index and keep-running tracks start from step 1, so a pattern always sounds the same from its downbeat. Tempo-synced LFOs keep running on the global clock (`stepsElapsed`) and do not jump. The noise seed banks reset as at a master-pattern pass (`GDSP_EVENT_PASS`).
- **Editing.** The grid, the editor's rhythm controls, the pitch editor and the mini lanes always show the **selected** pattern, which may be the queued one or any other while another plays. Edits to a pattern that is not playing are published at once and play when it starts.
- **Different lengths.** A 16-step pattern followed by a 12-step one: the switch waits for step 16, then the 12-step pattern loops on its own length. Tracks of different lengths inside a pattern are cut at the pattern's end.
- **Page Follow** follows the playing pattern only while the selected pattern is the playing one.

## UI

A strip of 16 pads between the toolbar and the grid (mockup option A, chosen by the user; label PATTERN, pads 1..16):

- **Playing:** filled, `green`-family (theme token, see `docs/UI_GUIDELINES.md`).
- **Queued:** filled, a contrasting colour, blinking until it starts.
- **Selected (shown in the grid):** an outline ring. Selected and playing or queued can coincide.
- **Has content / empty:** a small dot on pads with any step on; empty pads dimmed.
- Copy, paste and clear of a whole pattern: context menu on a pad, plus Edit menu items. The existing track copy / paste / clear (Cmd+C / Cmd+V / Cmd+Delete) stay per track and act on the selected pattern.
- **Track paste (user decision).** By default Cmd+V keeps today's behaviour: it pastes the track's rhythm into the selected pattern *and* its sound (engine and params) into the kit, so the sound changes in all 16 patterns. A new preference, "Track paste" (Preferences), offers "Rhythm and sound" (default) or "Rhythm only" (pastes into the selected pattern and leaves the kit alone). Clear stays rhythm only, as today.
- Accessibility: each pad is a button with a label like "Pattern 3, queued, selected"; switching is reachable from the keyboard (builder's call on keys; must not clash with `KeyboardShortcutsPage`).

## Approaches considered (how it is built)

- **A. The whole bank on the audio thread (chosen).** Each publish carries all 16 patterns plus the playing and queued indices; the callback switches itself, sample-accurately, at the pattern end. Project 3 needs exactly this (note-ons arrive on the audio thread). Cost: each publish carries about 16x the step data, a few hundred KB, prepared off the audio thread.
- **B. Only the playing and queued pattern on the audio thread.** Switches are on time, but a note for a pattern that is not loaded would have to wait for the UI in project 3. Rejected.
- **C. The UI switches on a timer.** Late and jittery. Rejected.

**Data split (chosen):** split today's `TrackState` into kit fields and pattern fields; the published state holds one kit and 16 patterns. Rejected: 16 full `SequencerPattern` copies with the kit fields synced into each (every knob change written 16 times; a missed sync plays the wrong sound).

## Constraints

- All audio-thread rules in `CLAUDE.md` hold: the bank goes through the existing `TripleBuffer` / `PatternHandoff`, single writer, the callback reads in place, nothing allocates; `AudioThreadSafetyTests` must stay at zero allocations, including across a pattern switch.
- The UI's choice of pattern (queue / cancel) reaches the audio thread as published state, never a delta. The callback reports the playing pattern back through a heap atomic, read by the 30 Hz poll (like `renderedElapsed`), so pads can light up.
- Groove sample offsets, master lengths and note indices are computed at publish for all 16 patterns.
- Envelope selected-hit step masks are per pattern: the callback must use the playing pattern's masks from the step the pattern starts.
- Undo (user decision): **one history for the whole session**, as today (`PatternHistory`), not one per pattern. Each entry records which pattern it touched (if any); Cmd+Z / Cmd+Shift+Z undo the last edit wherever it was made, and if that edit was in a pattern other than the selected one, the selection moves there so the change is visible. Kit edits already in the history (choke group, MONO, the sound part of a track paste) stay in it. Copy / paste / clear of a whole pattern are single undo steps.
- Preferences: the two new preferences ("Pattern pad click", "Track paste") follow the existing `Preferences` pattern, appear in the Preferences window and the manual's Preferences page.
- Saving: `GroovyPreset` gains the 16 patterns and the selected one; the kit stays where it is. A file without patterns opens as pattern 1 with 15 empty patterns. Session persistence (last session) stores the same. File > New Pattern clears all 16 and selects pattern 1. Factory presets keep working unchanged.
- Export (audio and MIDI) renders the **selected** pattern. Song export comes with project 2.
- Randomise / Mutate / Back act on the selected pattern.
- Manual: a Patterns page in Part 1 (plain language: what a pattern holds, queued switching, editing the next pattern, copy / paste); update `GridPage`, `PresetsSessionsPage`, `PreferencesPage` and `KeyboardShortcutsPage` where they change. Update `README.md` and `TODO.md`.
- Beta: changing how old sessions sound is allowed, but they should open and play as pattern 1 unchanged.

## Left to the builder

- Type names and where the split lands in code (`SequencerPattern`, `TrackState`, `PatternView`).
- How the queued index and the playing-pattern atomic are represented.
- Keyboard shortcuts for switching patterns.
- The exact blink and colour tokens, within `docs/UI_GUIDELINES.md`.
- Whether the preset `version` field is bumped.
