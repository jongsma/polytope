# Batch report: loop/batch-2026-11-02

Branch: `loop/batch-2026-11-02` (worktree `../groovy-box-wt/loop`)
Base: `863690f` (main, docs: spec track length, pages and Follow for the loop)

## Items

### Track length, pages and Follow (feat, Check: hand)

Every track has its own length (1-64) on a new TRACK tab, which also holds KEEP RUNNING / RESET AT MASTER and CHOKE (moved from RHYTHM). The grid shows 16 steps at a time with page buttons (only as many as the longest track needs; hidden when every track is 16 or shorter) and a FOLLOW toggle; steps past a track's end are striped grey and inert; every row has its own playhead. Euclidean STEPS (and Polyrhythm's larger N) is the track length. Export: STEPS became Longest track (default) or Full cycle, REPEAT stays, Full cycle capped at 10 minutes. Preferences: "Default track length" 16 / 32 / 64.

Things you will notice that changed for old files:
- A swung 32-step file now swings on steps 17-32 too (it used to play them straight).
- An old Euclidean or Polyrhythm track whose STEPS differed from the pattern length opens as Manual with exactly the steps it played (Polyrhythm keeps its two panned stems until you edit it).
- MIDI export with REPEAT now continues the pattern across repeats instead of restarting it (only shows with uneven lengths).

Rulings (most important first; full list in the commit):
- Groove follows the beat position (elapsed step), so swing never flips on odd master lengths; 16/32/64 sessions sound identical.
- FOLLOW is on by default per session and flips only when the playhead crosses into a page; a page picked by hand stays until the next crossing; the page is held during a brush drag.
- Full cycle leaves out empty and muted tracks and uses the groove's real repeat (shipped swings repeat every 2 steps).
- Clear and Clear All reset length and the reset choice; choke is kept. Clear All now empties every track to Manual.
- Shortening then lengthening a generated track in a later edit does not restore its beats (undo does); within one knob drag it does.
- Undo does not bring back a migrated Polyrhythm track's stems.

Hand check:
1. With every track at 16: the grid looks exactly as before (no page bar, no stripes).
2. TRACK tab: set the hi-hat to 7 and the bass to 35. Three page pills and FOLLOW appear; play and watch FOLLOW flip at each crossing; stripes sit where each track ends; each row's playhead wraps at its own length.
3. Click or brush a striped cell: nothing happens. Brush while FOLLOW is about to flip: the page holds until you let go.
4. Arrow keys: cross pages when stopped; stay on the page while playing with FOLLOW on. Rename a track: Return and arrows stay in the text field.
5. Set the hi-hat to RESET AT MASTER and hear it restart with the bass.
6. LENGTH knob feel (64 detents, double-click resets to the default); TRACK pill text legible on every track colour; VoiceOver labels.
7. PITCH editor and mini lane follow the page.
8. Export: Longest track vs Full cycle; pick a pattern whose full cycle passes 10 minutes and check Full cycle greys out.

