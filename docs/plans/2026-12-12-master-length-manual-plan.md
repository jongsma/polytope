# Plan: master length in the manual

Spec: `2026-12-12-master-length-manual-design.md`. Manual text only, no code change.

## Facts checked in code

- `SequencerPattern.masterLength` and `PatternRhythm.masterLength` are the maximum track `length`; `resetAtMaster` is not read.
- `publishedMasterLength` is `max(1, masterLength)` at publish; `advanceAtWrap` switches pattern when `local % publishedMasterLength == 0`, and pass 1 sets `position.step = local % publishedMasterLength`. So a pattern ends when its longest track ends.
- The TRACK tab's "?" opens `ManualAnchor.track`, the Track page, which holds the corrected LENGTH / RESET AT MASTER text. The RESET AT MASTER tooltip ("Restart at step 1 each time the longest track wraps") is already right.
- Grep of the manual for "master length" / "longest track": only `PatternsPage.swift` states the wrong rule. Grid, Song and Export mentions are correct.

## Steps

1. Tests (red): `ManualMasterLengthTests` -- no manual page's plain text contains the reset-at-master rule ("resets at the master"); `ManualSearch.results(for: "master length", in: ManualBook.pages)` contains the Track page; the Track page has a "Master length" section heading.
2. Patterns page: "A pattern ends when its longest track ends (its master length)".
3. Track page: `### Master length` under LENGTH; KEEP RUNNING / RESET AT MASTER says "the master length (the longest track)".
4. `swift build`, full `swift test`.

## Rulings (cost if wrong)

- R1: a `### Master length` sub-heading rather than a bold lead-in, so it is a visible, scannable entry in the page. Cost if wrong: a one-line restyle.
- R2: the red test matches the phrase "resets at the master" (and "reset at the master") case-insensitively over every page's plain text, not a broader regex. Cost if wrong: a future rewording of the wrong rule slips past; low, the rule is written down now.
- R3: the tooltip in `TrackPanel.swift` is left alone (already correct, "longest track"). Cost if wrong: none.
