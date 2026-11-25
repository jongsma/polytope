# Batch report: loop/batch-2026-11-02b

Branch: `loop/batch-2026-11-02b` (worktree `../groovy-box-wt/loop`)
Base: `fffccc3` (main, docs: spec the Polytope manual (beta) for the loop)

## Items

### Background export with progress (feat)

After you press Export and pick a file or folder, the export window closes and the export renders and writes in the background. A compact status item next to the toolbar Export button shows a progress bar, "Exporting mix..." / "Exporting stems..." and Cancel, then "Exported to <folder>" with Reveal in Finder; it is invisible when idle. Export and Cmd+E are disabled while one runs. MIDI export is unchanged.

Rulings:
- Cancel works while rendering; the short write step cannot be cancelled ("Writing...").
- Progress measures against the worst case (LOOP warm-up up to 30 s, RING OUT tail up to 30 s) and jumps forward when they end early.
- The export lives at app level: closing the main window does not cancel; a failure with no window open shows an app-modal alert.
- Quitting while an export renders asks first (Quit cancels); quitting while it writes waits for the write, then quits.
- The export window keeps your last choices for the session.
- With two windows open, a second export attempt says "Another export is running." and keeps its sheet open.
- An empty render now fails with "Nothing was rendered." instead of claiming success.
- The release note line "the export window stays open after a failed export" was removed, since the window now closes first.

Hand check (batch):
1. The idle toolbar looks exactly as before.
2. Start a long export (Full cycle stems) while playing and editing: the bar moves, playback stays smooth, Cancel stops it and nothing is written.
3. During "Writing..." Cancel is greyed; the finish message's Reveal in Finder selects the file or folder and clears after about 4 s.
4. Export into a read-only folder: "Export failed" appears (also with the main window closed).
5. Cmd+Q while rendering asks; while writing it waits, then quits; the session is still saved.
6. The status item fits at the minimum window width; VoiceOver reads its progress.

### Row transforms: Invert, Reverse, Invert To (feat)

A TRANSFORM group in the Manual row controls, next to FILL and SHIFT: INVERT flips every step within the track's length, REVERSE plays the row backwards (velocities and notes move with their steps), and INVERT TO writes this row's inverse onto another track, wrapped to that track's own length.

Rulings:
- INVERT TO is a small bordered menu that acts at once and never stays "set".
- Invert and Invert To leave stored velocities as they are (the spec); the velocity-editing item in this batch makes newly switched-on steps start at 127.
- A migrated Polyrhythm track's kept stems are dropped on whichever row is written (source for Invert / Reverse, target for Invert To).

Hand check (batch):
1. Closed hat pattern, INVERT TO open hat: the open hat fills exactly the gaps; with a 12-step open hat it wraps.
2. INVERT and REVERSE twice restore the row; each is one Cmd+Z.
3. The INVERT TO menu looks like its bordered neighbours.

### Velocity editing (feat)

Press an on step and hold it still for about a third of a second: it shows a ring, and dragging up or down sets its velocity (1-127, shown while you drag). Shift-click on steps holds several; the TRACK tab's VELOCITY knob sets them all. A quick click and the brush work as before, except that switching an on step off now happens when you release the click. New steps start at velocity 127. Velocity now follows a 24 dB curve: 127 full level, 64 about -12 dB, 1 about -24 dB.

Rulings:
- Old sessions sound exactly as before (a full-velocity guard recorded before the change is unchanged). The earlier sound guards were re-recorded only for their test patterns that use lowered velocities.
- Held steps are let go by Escape (after LFO assign), a page change, a track change, or an edit that changes the held track's steps; a choke or reset change keeps them.
- An on step that plays no hit turns off on release, however long the press.
- Velocities move with their hits under Rotate / Offset and after Randomise / Back.
- MIDI export now rounds velocities (100 stays 100).
- VoiceOver: cells that are on offer "Hold for velocity"; the knob reads "No steps held" when nothing is held.

Hand check (batch):
1. Click an off step: on at once. Click an on step: off when you let go. Brush across a row: as before.
2. Press and hold an on step: the ring and value appear; drag up and down; one Cmd+Z undoes the drag.
3. Shift-click a few steps: the TRACK tab opens; turn VELOCITY; all held steps change. Escape lets them go; a second Escape closes the editor.
4. Listen: 127 / 64 / 1 sound clearly different, and 1 is still audible.
5. Adjacent held steps' rings do not merge into one band.
6. VoiceOver: "Hold for velocity" on a cell; the knob reads "No steps held".

### Polytope Manual (beta), item A (feat, Check: hand)

Help > Polytope Manual (Option-Cmd-?) opens the manual: chapters on the left, the page on the right, search on top. Part 1, Using Polytope, covers the whole app (getting started, grid, track, pitch, rhythm generators, all 14 engines, FX, master bus, mixer, LFO routing, export, presets, preferences, shortcuts). Small "?" buttons open the matching chapter. A test fails when an engine, rhythm mode or "?" panel has no section. CLAUDE.md and the loop's docs step now say every user-visible feature updates the manual.

Rulings:
- Pages are compiled into the app (works in both builds, offline).
- The editor has one "?" that follows the open tab (TRACK, RHYTHM, PITCH, SOUND, FX or the master bus) instead of one per panel, to keep it uncluttered. Please confirm.
- The prose is monospaced, following the app's font rule. Please judge readability.
- A fact-check against the code corrected 17 claims and added 3 missing controls before this commit.

Found in the app while writing (not fixed; for you to decide):
- Tooltips that disagree with the code: Drunk ("each pass" -- it only reshuffles on regenerate), CRUSH RATE ("1-44 kHz" -- 1 is no reduction, 44 about 1 kHz), STUTTER LEN ("1/N of a step" -- it loops LEN steps).
- Turning DYNAMICS off hides the limiter's knobs, but the limiter keeps working.
- Save and Open failures are only logged; no message appears.
- Golomb orders 7 and 8 repeat a gap, so they are not true Golomb rulers (the manual's Golomb sentence is wrong for those two until the app is fixed).

Hand check:
1. Read a few pages: is monospaced text comfortable? (Fallback: normal text font for paragraphs.)
2. The editor "?" follows the open tab: fine, or do you want one per panel?
3. Help > Polytope Manual and Option-Cmd-?; Cmd-? still opens the system Help search.
4. Search finds a word in a page body; chapter titles come first.
5. Each "?" (editor, Mixer, LFO routing, Export, Preferences) lands on the right section; the Mixer title bar and the Preferences "?" cover no control.
6. Knob keyboard focus: click a knob and use the arrow keys (the manual says click or Tab).
7. Skim the facts: anything that does not match what you see.

### Polytope Manual (beta), item B: Part 2 In depth (docs, Check: hand)

Eight In depth pages: drum engines, physical models, oscillator engines, rhythm algorithms, filter models, delays, reverbs, and the master-bus chain. Each engine and mode section explains how it works, what the knobs do, and some background, and links back to its Part 1 section ("How it works" links were added in Part 1). Every claim was checked against the code (each writing commit carries a "Facts checked" table); a final review spot-checked about 60 claims. The manual now loads in the background at launch (parsing takes about 75 ms).

Rulings:
- Where the engine notes in docs/engines disagreed with the code, the code won. One-line errors there were fixed; larger stale parts are listed in the commits.
- Part 1 corrections found during this work: Karplus Strong HARMONICS (2nd and 3rd harmonics), WG SCATTER, NOISE COLOR (higher is darker), BODY SPREAD, the Golomb orders 7 and 8, WGUIDE pitch, shared delay / reverb knobs, BYPASS letting delay echoes ring out, the final clip.

Hand check:
1. Read a couple of In depth sections (for example your favourite engine and the filters): right depth, readable?
2. Unsure citations to confirm or drop: Brailoiu "Le rythme aksak" (1951 or 1952), Chowning / Bristow (1986), TX81Z (1987), Moog AES 1965 and US 3,475,623, Simper 2013, Gerzon 1971, SSL 4000 "around 1980", Adrien 1991, the MN3205 stage count.

### Batch feedback (feat) -- your remarks from the batch test

- New steps and new or cleared tracks start at velocity 100 (127 is free for accents). Old sessions keep their stored velocities. Double-clicking VELOCITY resets to 100.
- Shift-click steps to hold them, keep Shift down and drag up or down on a held step: every held step moves by the same amount (80 and 110 become 90 and 120), clamped, one undo step.
- The manual's chapter list has subchapters (Sound: each engine; Rhythm: each mode; In depth likewise); click one to jump to it.
- The "?" buttons are bigger and framed like the editor tabs.
- The toolbar Clear (Cmd+Delete) resets velocities to 100; FILL's Clear only turns steps off and keeps velocities (the manual says so).

Hand check:
1. Place new steps: they look slightly dimmer than before (100); a held step dragged to 127 is an accent.
2. Shift-click three steps, keep Shift, drag on one: all three move together.
3. Manual sidebar: expand Sound, click FM4 Op: the page jumps there.
4. The "?" buttons are easy to find, and the Mixer / LFO Routing ones have a single frame.

## Found in the app during this batch

All of these were fixed in "Fixes from the manual work" below (BBD, TAPE, SPRING, WGUIDE, Golomb, TUBE, tooltips, limiter, Save/Open, engine notes).

### Fixes from the manual work (fix, Check: hand) -- these change sound (beta rule)

- BBD delay: repeats always die away now (no more endless feedback); the first echo is as loud as before.
- TAPE: MIX below 100% no longer colours the sound (no comb filter); TAPE stays about level-neutral (makeup 1.85 -> 1.70).
- SPRING: DRIVE keeps the level (0.3 dB across DRIVE, was 14.5 dB).
- WGUIDE delay: rings at FREQ at every IMPED (within 1%). Turning IMPED steps the line lengths like FREQ; an LFO glides them. Unison at IMPED 4 also rings an octave up, louder than FREQ (+5.5 dB) -- your ear.
- Golomb 7 and 8 are true Golomb rulers now (same hit counts, moved positions).
- VALVE: new TUBE menu (12AX7, 12AU7, EF86, 6SL7, Custom), saved with the preset.
- Limiter knobs stay visible with DYNAMICS off; four tooltips corrected.
- A failed Save or Open shows an alert with the file and reason.
- Engine notes in docs/engines and the manual updated.

Hand check:
1. By ear: BBD at high FDBK and DRIVE 3; TAPE at MIX 50% on a snare; sweep SPRING DRIVE; WGUIDE Fifth and Unison across IMPED (knob and LFO), Unison at IMPED 4.
2. In the app: VALVE TUBE menu and that it is saved; limiter knobs with DYNAMICS off; Save into a read-only folder shows the alert; one Save in the sandboxed Xcode build.

### Audio-thread safety (fix) -- no change in sound

Every hand-off from the interface to the audio thread now goes through one lock-free three-slot buffer: FX controls, LFO settings and routings, delay and reverb settings and type swaps, PerBandDelay bands, the Euclidean delay layout, the master-bus chain, and patterns (the third pattern slot; the 30 Hz poll no longer flushes late edits). Nothing allocates, frees or locks on the audio thread, proven by allocation counters, a 3000-edit stress test while rendering, and Thread Sanitizer (0 warnings).

Also found and fixed along the way (older glitches you may have heard as a click):
- Five delay / reverb types and the tape, valve and oversampler stages allocated memory on the audio thread the first time they played (and Diffusion again after New Pattern).
- A data race on the delay / reverb lists between the interface and the audio thread.
- PerBandDelay doubled its CPU mid-item; fixed and now slightly cheaper than before (8% vs 9%), with a new bench case to catch it next time.

Sound guards: all unchanged (plus new guards for FX, LFO, master and a live-edit script). Bench within noise.

Gotcha added: array literals in an effect's stored state allocate on the first write on the audio thread; lazy statics too.

Hand check (batch): play and edit freely while tweaking delays, reverbs, the master bus and LFOs -- nothing should click or drop out.

### Filter follow-ups (feat, Check: hand) -- ladder drift changes sound (beta rule)

- Ladder drift, always on: every track's ladder filter (and the master's) has its own small fixed mismatch between stages and between left and right, like a real analog ladder. It stays in tune.
- Heard in mono, a self-oscillating ladder beats slowly (up to about 2 Hz at 440 Hz; most on snare, clap, openhat).
- The ladder NOTCH is shallower with drift (-26 to -36 dB at RES 10, was -58 dB). If you want the deep notch back, the fix is to leave NOTCH out of the drift.
- Switching a screaming CLIP to LADDER NOTCH overshoots up to +2.1 dB (was +0.5).
- RING OUT exports with a filter LFO start at the LFO's value instead of sweeping in from the knob over the first 12 ms. Play and LOOP unchanged.
- Steady filter blocks are faster (SCREAM -7%, SVF / ladder about -4%), bit-identical; nothing slower.
- Filter tests are tolerance-based now and catch a one-sample click anywhere. One known issue added to TODO (SVF RES 20 DRIVE 1 peak 2.114 vs 2.1).

Hand check: a self-oscillating ladder on the snare and the clap, in mono and stereo; ladder NOTCH sweep at RES 10 (is the shallower notch OK?); switch a screaming CLIP to LADDER NOTCH; a RING OUT export with a filter LFO.

### Small features: unit readouts, brush cursor, Option-drag LFO amount (feat)

- Every engine knob in the Sound editor shows its value with a unit (Hz, ms / s, %, x, st, counts); the two DAMPING knobs show two decimals (99.99%).
- Over the step grid the pointer is a pencil where a click would paint and an eraser where it would erase; it holds during a stroke and updates on release.
- Option-drag on a knob that has an LFO binding changes that binding's amount (lowest-numbered LFO first) without moving the knob; a small "LFO n +0.42" tag shows while dragging. Not undoable, like other LFO edits.
- Stale value ranges were removed from engine knob tooltips.

Hand check: hover the grid (pencil / eraser, then paint a stroke); Option-drag a knob with an LFO on it; check the readouts and the tag don't overlap neighbouring knobs.

### Preset browser (feat, Check: hand)

- PRESETS pulldown in the toolbar (after Open / Save): Init (= New Pattern, asks only if you changed something), eight "Starter: ..." placeholders, then your own presets (alphabetical, artist shown after the name), Rename / Delete submenus and Show in Finder.
- Save as Preset (Option-Cmd-S, also in the pulldown and File menu): name plus optional artist; the last artist is remembered. Stored in Application Support/GroovyBox/Presets as .groovy files. A clash asks to replace (Return = Cancel). Delete asks, then moves the file to the Trash.
- Loading a preset keeps playing and behaves exactly like Open. Open and preset loads now ask only when the pattern changed since it was loaded or saved; after relaunching into your last pattern the first load asks once (the session is autosaved, so this protects unsaved work).
- Artist is saved in .groovy files, so it survives sharing. Older files open unchanged.
- Starters are placeholders for you to curate: export a pattern with Save and paste the file's text over a starter in Sources/GroovyBox/Presets/Factory/ (note in FactoryPresets.swift). Five starters keep New Pattern's 65 % swing. The default kit drives every starter into the master limiter (all peak at the same level) -- worth a listen when you curate.
- Manual Presets chapter and shortcut row updated.

Hand check: the pulldown at the narrowest window (1080 pt) with a long preset name; Save as Preset with Return / Space typed in the fields and Option-Cmd-S while the sheet is open; rename, delete (Trash), replace prompt; audition the starters while playing; relaunch, then load a preset (asks once).

### PitchShift delay redesign in C++ (feat, Check: hand) -- changes the sound (beta rule)

- PITCH is now in tune: worst pitch error 0.001 cents and ripple 0.04 dB over the test grid (the old engine: up to 413 cents and 13.2 dB; at the defaults +37 cents and 12.6 dB). Exact at SHIFT -24..+24 and at 48 kHz.
- New C++ grain shifter: two heads drift at the exact pitch ratio and crossfade; each new grain starts where the waveform best matches (nearest the nominal time, so drum echoes stay on the beat). SHIFT 0 is a plain delay. Same knobs and keys; presets load unchanged.
- CPU: lower than the old Swift engine (mean -36 % at GRAIN 60, -2 % at GRAIN 20; p99 at GRAIN 20 is a bit higher, logged in TODO).
- At SHIFT -24 an echo can skip a very short transient (a hat), as the old engine did. At TIME 1 ms and -24 splices cannot phase-match (only checked to stay finite and bounded).

A/B signed off by the user (2026-11-04): "the new ones sound better, more defined details are audible and less ringing, which makes it musically more useful"; the difference at -12 is minimal, the big gain is on positive shifts. Legacy class deletion goes into the v0.9 clean-ups item.

Hand check (remaining): PITCH in the app with SHIFT and TIME LFOs. Done: the A/B WAVs in ~/Desktop/pitchshift-ab/ (old vs new; synth, bass, drums at SHIFT +7/+12/-12, GRAIN 30/60/120); PITCH on a track in the app with SHIFT and TIME LFOs. After sign-off the legacy class is deleted (TODO line).

### Trigger envelopes, ENV 1-4 (feat, Check: hand)

- Four envelopes in the modulation window (Cmd+Shift+L) next to LFO 1-4: TRIGGER (a track), ATTACK, DECAY, SUSTAIN, RELEASE, GATE (steps), CURVE (slow to fast attack), with a live ADSR drawing. Same assign mode, amounts, halos, mute and Option-drag as the LFOs.
- Each hit of the trigger track starts the envelope on its exact sample (groove included), scaled by the hit's velocity; muted or solo-silenced trigger tracks still fire (ghost triggers). Retriggers start from the current level (no clicks).
- Synth knobs and the track filter follow per 32 samples or faster (C++); crush, stutter, delay, reverb, level and pan once per block (until those move to C++ in v0.10).
- A trigger track shows a small "E1" / "E13" tag on its name pill (top-left corner); the tooltip lists the targets; click opens the envelope.
- Saved in presets and the session; old files load with envelopes off; New Pattern / Init resets them. Export (mix, stems, LOOP, RING OUT) equals playback. Without envelopes nothing changes (LFO identity guards unchanged).
- CPU: an envelope-heavy kit costs about 5 % more than the same kit with all filters (bar 1.5x).

Hand check:
1. ENV on the bass filter FREQ triggered by the kick (A 0, D 50-200 ms): snappy, no clicks; mute the kick, the bass still pumps.
2. ENV on a tom's Tune with a negative amount: pitch drop per hit; fast runs never click.
3. The trigger tag on selected and unselected pills in every theme, next to the FX-bypass balloon; tooltip; click opens the envelope. Also on a Euclidean kick (clear of the badge; a double-click on the tag does not open the identity popover).
4. The ADSR drawing follows every knob live; GATE labels at slow and fast tempos; dimmed with TRIGGER None.
5. The modulation window: sidebar sections, the "Assigning ENV n" banner, rings, Option-drag on a knob both an LFO and an envelope drive.
6. The halo flashes on each hit.

### Live recording (feat, Check: hand)

- Record button left of Play (Cmd+R in the File menu): records the master output after the limiter, at master volume, exactly as heard. Record while stopped starts both; Record again ends the take and keeps playing; Stop ends both. Knob moves, mutes, preset changes, New Pattern and Init all stay in one take (New Pattern is a hard splice that may click).
- Takes stream to disk and save automatically to ~/Music/Polytope/Recordings as `<prefix> <preset> <date>` (" 2" on a clash); a "Saved ..." notice with Show in Finder appears for a few seconds.
- Crash-safe: a plain 24-bit WAV (WAVE_FORMAT_EXTENSIBLE) / AIFF writer updates the file size at least once a second, so a crash or quit keeps a readable take. (This replaces the design's AVAudioFile choice, which only writes the size on close.) A WAV or AIFF take ends cleanly at the 4 GB format limit (about 4.5 h).
- Settings > Recording: folder (Choose / Reset), prefix, date format, include preset name, WAV / AIFF, a live name preview. A missing folder falls back to the default with a note. The app now has the Music-folder entitlement.
- The audio side is a lock-free C++ ring (GroovyDSP ABI 11); nothing allocates on the audio thread.

Hand check:
1. Record a jam with knob moves, mutes, a preset change and New Pattern / Init: one continuous take; listen at the New Pattern splice.
2. The Record button turns red with the time; Record again ends the take and keeps playing; Stop (Space) ends both.
3. The "Saved" notice and Show in Finder; quick re-record gives two files.
4. Cmd+R in the track-rename field and the Settings prefix field does nothing.
5. Settings > Recording: every option, the preview; a chosen folder survives a relaunch; a folder moved to the Trash falls back with "(folder not found)".
6. The TestFlight (sandboxed) build writes to ~/Music/Polytope/Recordings on the first take without a prompt.
7. Quit while recording: the take opens elsewhere at full length. WAV and AIFF open in Logic / Audacity / Quick Look.
8. Toolbar layout with the notice showing (nothing jumps).

### v0.9 clean-ups: streamed-engine follow-ups and crash reporting (fix) -- per-hit noise changes the sound (beta rule)

- Per-hit noise: each track now cycles four noise variations per hit (and per stem), level-matched within 0.23 dB, restarting at each pattern pass so playback and LOOP exports match. Before, every hit and both stems played identical noise (most audible on Stochastic).
- Knob latency: after a knob change the playing notes are calibrated first, then the rest. Worst heard delay went from 22 / 85 / 257 ms (Waveguide / Waveguide drift / Scanned heavy drift) to 12 / 25 / 49 ms. Limit: Scanned heavy with drift and 3-4 playing notes is about 66-70 ms (logged in TODO).
- Fixes: hostile note frequencies render finite; delay line caps follow the sample rate; Euclidean delay crossfades when STEPS / TAPS change under TIME modulation (no click); Waveguide delay gains follow the slewed time; reverbs snap on a sample-rate change (Plate too); silent pan targets are hidden in the binding menu; closing the editor ends assign mode.
- Bit-identical CPU trims in MetallicPartials, Modal, KarplusStrong and Scanned and a shared FM / PD output stage; cached target keys and precomputed note indices. PhaseDist about 18 % and Scanned heavy about 8.5 % faster; nothing more than 5 % slower.
- The old Swift PITCH delay is deleted (A/B signed off).
- Crash reporting: Release archives keep dSYMs; docs/TESTFLIGHT.md has a Crash reports section.

Hand check:
1. Per-hit noise on Stochastic, VOSIM and a hihat: varies hit to hit, no level jumps between hits or stems.
2. LayeredTransient with only the body layers: the third and fourth hits of a pass (pre-existing onset and 50 ms cut, measured spiky).
3. LFOs on the click-unproven knobs (TODO B2-B5 ear-check lines).
4. Drag a Waveguide and a Scanned (128 masses, sim speed 4) knob on a playing bass with drift: the change follows the drag.
5. The binding menu's Mix section on a Polyrhythm vs a Manual track; close the editor (X, Esc, menu) while assigning: the grid comes back.
6. Next TestFlight archive: dSYMs inside, Organizer > Crashes symbolicated.

### Batch code review (Fable) -- last in the batch (user request)

- Four Fable reviewers covered the whole batch (C++ core, Swift audio, app and UI, tests and docs): 63 findings, no critical. A Fable verifier tried to disprove each against the code: 52 confirmed, 7 plausible, 4 rejected (with reasons in the verified table).
- Fixed: all 59 confirmed / plausible rows (37 code and test, 19 docs and manual; the rest notes). The two real bugs: a crash when Record starts on a full disk (double free in the take writer, reproduced) and Save as Preset dead after closing the main window. Five tests that could not fail now go red on their bug (proven by mutation). No identity guard moved.
- Small behaviour changes: Replace in the preset sheet moves the old preset to the Trash; the Aksak 7/8 starter plays straight (no swing); PITCH is smoother while a rising TIME sweep catches up.
- Full suite 2175 tests (1 known issue, pre-existing).

Hand check:
1. Close the main window with Cmd+W (Mixer open), then Option-Cmd-S: the main window comes back with the Save as Preset sheet.
2. VoiceOver: the export and recording notices can be dismissed.

### Batch feedback 2: PITCH runaway, ATTACK CURVE, selected-hit triggers, "track" wording (feat, Check: hand)

- PITCH FDBK now goes to 1.2. Above 1 a saturator keeps the loop bounded and the wash level rises with FDBK. Measured wash RMS 9-10 s after a burst: SHIFT 0: -13.9 dB at 1.02, -6.7 dB at 1.1, -5.2 dB at 1.2; SHIFT +7: fades below 1.2 (-112 dB at 1.02, -34 dB at 1.1) and sustains at 1.2 (-13.4 dB). So at pitched shifts only the top of the range runs away; tell me by ear if it should sustain earlier. Below 0.95 PITCH is bit-for-bit as before, also with loud input. The FDBK readout turns pink above 1. Old LFO bindings on PITCH FDBK reach about 1.4x further and can now run away. Switching to another delay type caps FDBK at that type's old maximum. PITCH CPU about 3-6 % above the earlier C++ version.
- ATTACK CURVE is the first envelope control.
- TRIGGER > "Selected hits...": an overlay on the grid where you click hits on any track; the envelope fires only on those (exact sample, velocity, muted tracks too). The menu reads "N hits"; dots in the mini step lane mark them; the trigger tag shows on tracks with picks. Undo, paste and clear are blocked while picking.
- "Track" in user-facing text (the mini step lane keeps its name).

Hand check:
1. PITCH runaway at FDBK 1.05 / 1.1 / 1.2, SHIFT 0, +7, +12, -12, GRAIN 20 / 60 / 120, FILTER open and low: sustains, bounded, no rumble or DC; is SHIFT 0 too harsh?
2. PITCH at FDBK 0.5 / 0.8 / 0.95 sounds as before; sweep FDBK across 1 (by hand and LFO): no click, readout pink above 1.
3. Switch a track at PITCH FDBK 1.2 to EUCLID / PER-BAND / BBD: echoes die away; back to PITCH restores 1.2.
4. ATTACK CURVE first and its label fits.
5. TRIGGER menu and the overlay: dimmed non-hits, rings, click toggles, Done / Escape, New Pattern and a preset load end it; from the modulation window it brings the main window forward.
6. Selected hits fire in time (muted tracks, shuffled steps) with their velocity; dots and tooltip in the mini step lane; VoiceOver ", triggers ENV n".
7. Settings / manual wording: "track colours", "mini step lane".

### v0.9 known issues: Scanned knob latency, LayeredTransient fade (fix)

- Knob drags on Scanned heavy (128 masses, sim speed 4) with drift are heard in 16 ms with one playing note (was 49) and 44 ms with four (was 69); every engine's bench case now asserts 50 ms. Exception: the Noise exciter recalibrates fully (its levels move with every knob), still about 95 / 126 ms; logged in TODO.
- LayeredTransient body layers fade over 10 ms instead of a hard cut: the last millisecond is -45 dB below the layer (was -19 dB); the hit's level is unchanged (within 0.02 dB). Changes the clap tail slightly (beta rule).
- The Modulation system line is ticked (only the envelope followers remain, in v0.10).

Hand check: the clap (LayeredTransient) tail on its own and in the kit; a knob drag on a Scanned bass with drift.

### Release notes and version for v0.9 (docs)

- Version 0.9.0, build 4 (project.yml and the Xcode project); docs/TESTFLIGHT.md notes that build 0.8.0 (3) was never uploaded and that 0.9.0 goes through Beta App Review.
- What's New entry for 0.9.0 (4): 12 New, 8 Changed, 2 known issues, written for testers. Still marked DRAFT: the user reads and edits it before the archive.

Hand check: read the What's New text (Sources/GroovyBox/Models/ReleaseNotes.swift, or Help > What's New in Polytope) and edit; then remove the DRAFT marker.


---

## Batch 2026-11-23: fix batch 0.9.2 (7)

- Deterministic engine tests: every engine has a seeded render; 64 test calls in 12 files moved to it; a guard test blocks the unseeded one; new Gotcha in CLAUDE.md (user-approved). This is the real Clap-flake fix. The app still draws a random seed per hit, so nothing sounds different.
- LFO sample-and-hold: seeded generator, a new seed per play (no system random call on the audio thread); an export from bar 1 plays the same levels as playback.
- SVF 12: an output trim above RES 19, scaled by DRIVE, brings the RES 20 DRIVE 1 peak from 2.114 to 2.090. Only that corner changes (self-oscillation at RES 20 DRIVE 1 is 0.1 dB quieter); DRIVE 0 and SVF 24 unchanged. The suite now has no known issues.
- PITCH: bit-exact faster search; GRAIN 20 p99 0.1321 -> 0.1266 ms (bar 0.1221 missed, still open in TODO); same sound.
- Scanned Noise knob latency: not fixed (no faster phase 1 kept the level within 0.5 dB); 91 / 117 ms measured, still open in TODO.
- New TODO: a pre-existing RING OUT vs playback mismatch at a block-rate modulation crossing.
- Version 0.9.2 (7) (build number only). 10 consecutive full test runs green, 2295 tests.

Hand check: an LFO with S&H on a filter, play twice (different levels each play), export from bar 1 (matches what you heard); SVF 12 at full RES with DRIVE (no harsh peak, same character).

---

# Batch loop/batch-2026-11-25 (base a2459fe)

## Batch 0.9.2 (8): About window, MONO, Undo with the popover open

- About Polytope (Polytope menu): version and build, Beta below 1.0, release date from What's New, copyright for Klaas-Jan Jongsma and Tonie van der Loon, Acknowledgements (the NOTICE text), links to the manual and What's New, "Send feedback through TestFlight".
- MONO on the TRACK tab, next to CHOKE: a new hit cuts the track's previous hit with the choke fade, in playback and export; off is bit-identical to before; saved only when on, undoable, cleared by New Pattern. The two stems of a Polyrhythm / Phase track on one step both play.
- Undo / Redo (and Copy / Paste / Clear) reach the pattern while the track name popover is open and its name field is not being edited.
- Version 0.9.2 (8) with What's New and What to Test.

Rulings: (R1) the only popover is the track name / colour popover; pulldowns are menus and never had the bug, so nothing is claimed for them. (R2) Space, T and Cmd+R keep today's rule while a popover is open; only the Edit menu changed. (R3) a two-stem MONO test. (R4) docs note the shared event queue and that hits keep their order. (R5) release copy says a same-version build may still get a short review. The implementer added two factual notes to the design doc (the review wording and R1).

Hand check (short): Polytope > About Polytope; MONO on a tonal track (Scanned bass) on and off while playing; open a track's name popover, click a colour, Cmd+Z undoes the last pattern edit.
