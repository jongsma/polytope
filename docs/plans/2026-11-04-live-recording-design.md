# Live Recording -- Design

Status: **Implemented 2026-11-04**; plan `docs/plans/2026-11-04-live-recording-plan.md`. (Approved by the user 2026-11-04; builder check done, its questions settled as Claude's calls below. The plan review replaced the AVAudioFile writer with a plain streaming 24-bit PCM writer for crash safety.)

## Why

Export renders a pattern offline, but a jam -- twisting knobs, muting tracks, switching presets while it plays -- cannot be exported. `TODO.md` (v0.9) has "Live recording -- capture master bus output to WAV/AIFF while playing for live jam recording". The user wants takes saved automatically so recording never interrupts the flow.

## Goals

1. **Record button** in the transport bar, next to Play. It records the master output exactly as heard: after the master bus chain and limiter, at master volume. While it records, the button is red and shows the elapsed time.
2. **Starting and stopping.**
   - Pressing Record while stopped starts playback and recording together.
   - Pressing Record while playing starts recording at once.
   - Pressing Record again ends the take and keeps playing; Stop ends both.
   - Changing presets, Init, New Pattern and every edit keep recording (the take is the jam).
3. **Saved automatically.** When a take ends it is written to the Recordings folder (default `~/Music/Polytope/Recordings`, created when needed) with a generated name. A small notice in the transport bar ("Saved <name>", with Show in Finder) appears for a few seconds. No dialog.
4. **Settings** (a Recording section in the app's Settings window, Polytope > Settings..., Cmd+,):
   - **Folder:** Choose... and Reset to default.
   - **Name prefix:** default "Polytope".
   - **Date format:** a pulldown of a few fixed formats, for example `2026-11-04 21.30.15`, `20261104-213015`, `04-11-2026 21.30`.
   - **Include the preset name:** on or off.
   - **Format:** WAV or AIFF, 24-bit, 44.1 kHz.
   - A live preview of the next file name.
5. **Never lose a take.** Audio is streamed to disk while recording, so a long jam does not fill memory and a crash keeps what was written. A name that already exists gets " 2", " 3" and so on.

## Non-goals

- Multitrack or per-stem live recording (export already does stems).
- Recording an external input, overdubbing, or a take list or browser inside the app.
- MIDI recording.

## Anti-goals

- Nothing on the audio thread allocates, locks or does file I/O. The callback copies frames into a pre-allocated lock-free ring buffer, and a background writer drains it to disk (`AudioThreadSafetyTests` with recording on).
- Recording must not change the sound or add latency.
- The transport bar gains one button, not a panel.

## Decisions by the user

- Takes save automatically to a Recordings folder (default `~/Music/Polytope/Recordings`), with a notice and Show in Finder.
- Settings can change the folder and the naming: prefix, date format and the like.

## Claude's calls (for the user to check)

- **Shortcut:** Cmd+R for Record (it must not fire while a text field has focus, as with New Pattern).
- **Names:** `<prefix> <preset name> <date>.wav`. The preset name is included when one is loaded and the option is on, and the parts are joined by spaces. The date format list is fixed; there is no free-form pattern.
- **Ring buffer:** about 10 seconds. If the writer ever falls behind (a very slow disk), the take stops cleanly with a message rather than glitching the audio.
- **Sandbox:** the default folder and a folder chosen in Settings are kept with a security-scoped bookmark (and whatever entitlement the sandboxed TestFlight build needs). If the folder is gone, the take goes to the default folder and the notice says so.
- **Manual:** a Recording section in the Transport / Export chapter and the Settings page (the manual's Preferences page); a release note.

## Builder-check rulings (Claude's calls)

- **Folder access:** the app gets the Music-folder entitlement (`com.apple.security.assets.music.read-write`, via `project.yml` and `xcodegen generate`), so the default `~/Music/Polytope/Recordings` works on the first take without a prompt. This is the normal entitlement for an audio app that saves into Music. A folder chosen in Settings uses the existing user-selected access with a security-scoped bookmark, the same way the export folder preference already does.
- **Master volume:** master volume is applied after the callback (on the main mixer node), so the callback multiplies the recorded copy by the master volume, read from a heap atomic. The take matches what was heard.
- **Sample rate:** the app runs at a fixed 44.1 kHz, so takes are 44.1 kHz.
- **Where the take ends:** a take ends where the sound ends. Stop stops the audio engine at once, so the take ends there too, with no extra tail. Ending a take with Record while it keeps playing cuts at that moment; reverb and delay tails continue in the room, not in the file.
- **Engine restarts:** the ring buffer and writer outlive engine start and stop (Stop detaches the source node), and Stop flushes the ring before the file is finalised.
- **Button and writer:** the Record button sits beside Play in the toolbar's primary group, and the red elapsed time shows only while recording. The writer is an AVAudioFile on a background thread, apart from the export controller.

## Done when

1. Tests show:
   - a recorded take equals the live render of the same blocks, sample for sample, at 24-bit;
   - the writer produces a valid WAV and AIFF with the expected length;
   - names follow the prefix, preset and date-format settings, with " 2" on a clash;
   - `AudioThreadSafetyTests` render with recording on and allocate nothing;
   - a writer that cannot keep up stops the take cleanly instead of blocking the callback.
2. Tests show the Recording settings are saved and restored, and a missing folder falls back to the default.

The record button, the notice, and a real jam take are judged by hand in the batch test.

## Left to the builder

- Where the tap sits in the callback (after the master chain and soft clip), the ring-buffer type, and the writer (AVAudioFile or a plain WAV/AIFF writer).
- The transport-bar layout and the Settings section layout (`docs/UI_GUIDELINES.md`).
