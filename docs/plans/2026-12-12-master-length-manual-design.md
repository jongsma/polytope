# Manual: say what the master length is and how to change it

Status: specced 2026-12-12 (user question), one Loop queue item (small, manual text only).

## Why

The user could not find how to set the master length. There is no setting: the master length is always the longest track's length (`SequencerPattern.masterLength`, `PatternRhythm.masterLength`: the maximum track LENGTH, RESET AT MASTER plays no part). The manual never says so plainly, and the Patterns page states a wrong rule ("the longest track that resets at the master, or else the longest track"). The RESET AT MASTER button on the TRACK tab suggests a master setting exists somewhere.

## Change

- Patterns page (`PatternsPage.swift`): a pattern ends when its longest track ends; drop the reset-at-master clause.
- Track page (`TrackPage.swift`), under LENGTH: a short "Master length" paragraph: the longest track sets the pattern's master length; to change it, lengthen or shorten a track; there is no separate master setting. Under KEEP RUNNING and RESET AT MASTER: say "the master length (the longest track)" so the button's word is explained where it is used.
- Song page wording ("each pass as long as the pattern's master length") stays; it links to Patterns.
- Check every other manual mention of "master length" / "longest track" for the same wrong rule (grep), and the context-help anchor of the RESET AT MASTER control points at the corrected text.

Not in scope: a settable master length (backlog, post 1.0).

## Done when

No manual page states the reset-at-master rule for the master length (a test over the manual page text); the Track page has a Master length paragraph reachable from the sidebar search for "master length"; `ManualCompletenessTests` and the full suite pass.
