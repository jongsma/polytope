# Batch report: loop/batch-2026-12-24

Branch: `loop/batch-2026-12-24`, base `8991007` (main).

## 1. Mixer in the main window (#12)

The separate Mixer window is gone. Each track row in the grid now ends in a mixer column: a level meter, a gain fader (its dB value shows while you hover or drag) and pan. The Mixer button in the control bar and View > Show/Hide Mixer (Cmd+Shift+M) show and hide the column. Touching a fader or pan selects that track, and an open editor follows it; clicking the meter selects the track and opens the editor. The song panel and the mixer can be open together: the window's minimum width then grows from 1080 to 1201 pt, and the window widens itself and stays on screen. 3173 tests green.

Rulings:
- R-1: the fader snaps to 0 dB when a drag lands within 0.02 of unity (the design asked for the detent the old fader was thought to have; it never had one). Veto it if you don't want it.
- R-2: the beat markers above the cells were already 26 pt to the left of the cells on main (the M/S chips were never counted). They now sit over the cells.
- R-3: closing a panel brings the minimum back to 1080 pt and leaves the window as it is.
- R-4: the window is pulled back on screen when it grows (at launch or when a second panel opens), never when a panel closes.
- R-5: the toolbar toggle's VoiceOver label is "Mixer" (VoiceOver reads its on/off state); the tooltip says show or hide.
- R-6: test clicks reach buttons but not drag gestures in a test window, so the fader and pan selection is tested through the handlers those controls call; the drag itself is a hand check below.
- R-7: the window minimum is now set in ContentView from one layout calculation, used by the app and the tests alike.
- R-8: the removal and docs tasks had no review of their own; the whole-branch review covered them.

Hand check (this item is marked Check: hand):
1. Run the batch (`swift run` in `../groovy-box-wt/loop`). The mixer column shows at the right end of every row.
2. Make the window as small as it goes (1080 pt), with a track that triggers an envelope. Nothing is clipped; the cells are narrower but usable.
3. Turn SONG on: the window widens to fit both panels. Put the window against the right screen edge first: it must stay on screen. Turn SONG off: the window keeps its size and can be made narrow again.
4. Close the editor, drag a fader and a pan dial: the track becomes selected (row highlight) and the editor stays closed. Open the editor and drag another track's fader: the editor follows that track.
5. Click a meter: the track is selected and the editor opens.
6. Hover a fader: the dB readout appears; on the top row it must not be cut off or cover the beat markers.
7. Double-click a fader with Reset on double-click on: it goes to 0 dB.
8. Cmd+Shift+M and the toolbar button hide and show the column; the button looks selected while it shows. Quit and relaunch: the choice is kept.
9. LFO assign mode: click a fader; it binds and the selected track does not change. Start assign mode and click right away once: in the test window the first click was lost while the animation ran; check it is not lost for you.
10. The beat markers sit over their cells, with the mixer column shown and hidden.

For the next release notes (no draft entry exists): the mixer moved into the main window; the Mixer button and Cmd+Shift+M now show and hide it.

New for the backlog:
- At a larger system text size the name pill grows, so at 1080 pt the step cells can drop below 16 pt before anything clips (the minimum is computed for the default text size). This was already true of the pill before this item.

Harness problems:
- Auto mode refused the first write of this report and the first Skill, Agent and memory writes because they were in scripts with variables; each was redone as a literal-only call. It cost a few round trips.
- A subagent wrote the wrong Co-Authored-By trailer on its item commit despite the instruction; the squash commit has the right one. It cost nothing.
- The agents could not run the hand check themselves: the app window was not on the visible screen and osascript has no accessibility access.
