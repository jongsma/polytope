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
