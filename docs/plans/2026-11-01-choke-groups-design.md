# Choke Groups -- Design

Status: **approved by the user 2026-11-01** (builder check done); **implemented 2026-11-01, checked and approved by the user in the app**. Plan: `docs/plans/2026-11-01-choke-groups-plan.md`. TODO.md v0.10 "Choke groups (user request 2026-11-01)".

## Why

Choke is fixed in code today: a closed HIHAT hit fades the OPEN hat, one way, and nothing else chokes (`makeChokeTargets`, `SequencerCallback.swift`). The user wants to choose which sounds choke each other. It is about sounds (tracks), not about hi-hats: whatever a track plays, if it is in a choke group, it cuts the other members of that group.

## Goals

- Three choke groups. Each track is in None, 1, 2 or 3.
- Every track in a group cuts every other track in that group when it plays (mutual, both ways).
- Set per track with a CHOKE pulldown in the rhythm section; each track's group visible at a glance in the grid.
- Default: HIHAT and OPEN in group 1, groups 2 and 3 unused.

## Non-goals

- More than three groups, or per-group settings (fade time, priority, one-way choke).
- A choke group control in the Mixer.
- Changing how a choke sounds (the existing voice fade is kept).

## Anti-goals

- A sound cutting its own previous hit (repeat hits on one track ring as they do today).
- Old patterns or a fresh launch losing the familiar hi-hat choke.
- Playback and export disagreeing about who chokes whom.
- Any allocation or lock on the audio thread.

## Behaviour (the user's decisions)

1. **Groups are about sounds.** Any track can be in a group, whatever it plays.
2. **Mutual choke.** A hit on a track fades every other track in the same group. Today's one-way HIHAT -> OPEN becomes two-way: OPEN now also cuts HIHAT (accepted).
3. **Three groups,** chosen with a None / 1 / 2 / 3 pulldown labelled CHOKE, next to the RHYTHM pulldown in the editor's rhythm section; it sets the selected track's group.
4. **Grid mark (option A of the mockup):** a small round chip with the group number, just left of each grouped track's name pill in the step grid. A track with no group shows an empty slot of the same width, so the names stay lined up.
5. **Default:** HIHAT and OPEN in group 1; groups 2 and 3 empty. New patterns, File > New Pattern ("clear a pattern" reverts to this) and older saved patterns without groups all start this way.
6. **Saved with the pattern:** a preset or session file carries its groups.
7. **Same-step hits both play** (the user's decision): when two members of a group hit on the same step, both sound; a choke cuts only voices that were already ringing before the choking hit, never a hit that starts at the same step. (Today's queue order would let the later track's choke fade the earlier track's fresh hit; the builder must prevent that, e.g. chokes first then triggers, or a choke that spares voices started at or after its offset.)
8. **Same-step behaviour is a setting** (the user's decision): Preferences gets a choice for what happens when two sounds of one group hit on the same step: "Both play" (the default, Behaviour 7) or "One wins". Claude's calls: it is an app-wide preference (like the other Preferences, not saved in the pattern); "One wins" means the track lower in the grid cuts the other at once, so only the lower track's hit is heard; the setting reaches the audio thread through the published pattern or a C atomic, never through observed state; export uses the same setting. Suggested Preferences wording: "Choke groups, sounds on the same step: Both play / Lower track wins", with the tooltip "When two sounds in one choke group hit on the same step".
9. **Export follows the groups** (export already runs the live pipeline, so it reads the same groups).

## Decisions Claude made (accepted by the user in the playback)

- **Chip colours:** each group has its own fixed colour, the same in every theme, with black numbers (memory: text on bright pills is `.black`). Distinct from the track colours enough to read as a different thing; the builder picks three from the theme-independent palette and documents them in `docs/UI_GUIDELINES.md`.
- **Per-track Clear (Cmd+Delete and the toolbar Clear, `clearPattern`)** resets the track's pattern as it does today; the group stays.
- **Copy / Paste Track** do not carry the group: it belongs to the track's place in the kit, like its FX and mix.
- **Undo / redo** cover a group change, like other pattern edits. Note for the builder: pattern undo records only `TrackPatternState` and `TrackSound` (`PatternHistoryEntry`), and Copy / Paste Track is built from `TrackPatternState`, so the group needs its own field in the history entry; adding it to `TrackPatternState` would make paste carry it, which is not wanted.

## Decisions Claude made (Claude's call, not yet discussed)

- **Where the group lives:** on the track in the pattern (`TrackState`), so it reaches the audio thread through the existing pattern publish (`PatternView.publish`, `PatternHandoff`), is recorded by pattern undo (with its own history field, see above), saved via `GroovyPreset` / `TrackPreset`, and reaches export through the snapshot's pattern copy. Group changes are pattern edits (`PatternView.edit`), published once.
- **Choke on the audio thread:** pass 1 replaces the fixed `chokeTargets` table: when a track triggers and has a group, every other track with the same group (muted or not) in the playing pattern is choked (`StreamingVoices.addChoke`). Allocation-free: a loop over the pattern's tracks. The `chokeTargets` parameter, `makeChokeTargets` and `defaultChokeTargets` go away (or become unused and are removed), and `ExportSnapshot.chokeTargets` goes with them; the tests that emptied the table use a pattern with no groups instead.
- **A muted or solo-silenced track still gets choked** by a group member (its voices are already ringing); its own hits do not play (`SequencerPattern.isAudible`), so they do not choke (as today: only triggering tracks choke). Tests cover mute and solo.
- **The choke lands on the hit** (Claude's call): today a choke fades from the start of the audio block, up to a block plus the swing offset before the choking hit is heard; with mutual groups across instruments that early cut becomes audible. The choke carries the choking hit's sample offset through `StreamingVoices` (including its held-over queue for hits past the block end) into the C++ voice pool, so the fade starts exactly where the hit sounds. This is a C++ change (`GDSP_NONBLOCKING`, no allocation); the export path gets it for free.
- **Old files:** a `TrackPreset` without a group decodes to the default (HIHAT and OPEN in 1, others None), keyed by the track id, not the display name, so renamed tracks keep it.
- **Accessibility and tooltips:** the pulldown's tooltip "Sounds in the same choke group cut each other off"; the chip's accessibility label "Choke group 1"; the pulldown follows the existing `pulldownLabel` style; tooltips follow the Preferences toggle (`.tooltip`).

## Constraints

- CLAUDE.md: the audio thread reads only the published pattern; no allocation, lock or ObjC bridging; `AudioThreadSafetyTests` stay green. Wrap multi-setter paths in `PatternView.batch`.
- Grid key handling: no new key handlers.
- UI: `docs/UI_GUIDELINES.md` tokens, `.mono` fonts; update the guidelines with the chip.
- Tests (Swift Testing): mutual choke in live render (HIHAT cuts OPEN and OPEN cuts HIHAT); same-step hits of two group members both sound, and with "One wins" only the lower track's hit sounds; the choke starts at the choking hit's sample (with swing); a track in another group or none is not choked; a track does not choke itself; default groups on a new pattern, on New Pattern and on an old file; save / load round trip; undo / redo of a group change; copy / paste and per-track clear leave groups alone; export follows a user group (e.g. KICK and BASS in group 2: the kick cuts the bass in the file).

## Docs to update when built

TODO.md (tick the item), `docs/UI_GUIDELINES.md` (the chip and the pulldown), README.md if it describes choke, `docs/testing.md`, the build 3 DRAFT release note (a New item: "Choke groups: put sounds in group 1, 2 or 3 and they cut each other off").

## Left to the builder

- The chip's exact size and the three colours (within the guidelines).
- Where in the rhythm header the pulldown sits relative to the other pulldowns, as long as it is next to RHYTHM.
- Whether the old `chokeTargets` parameter is removed outright or replaced by a group lookup with the same shape.
