# Export Matches Playback -- Design

Status: **implemented 2026-11-01** (approved by the user 2026-11-01; builder check done, its questions answered). Code: `Export/ExportSnapshot.swift`, `Export/OfflineRender.swift`, `Export/ExportLFOFit.swift`, `Export/ExportView.swift` (TAIL picker, LFO fit note); `StreamedExport` and the old `AudioExporter` render paths are removed. The export window itself awaits the user's check in the app. Plan: `docs/plans/2026-11-01-export-matches-playback-plan.md`. TODO.md v0.9 "Offline export applies LFO modulation to Sound (synth) knobs only", plus the export choke gap (TODO "Chokes in export (ruling 7)") and the What's New known issue "Exports do not apply choke groups".

## Why

The user exports loops and stems to use in Ableton and other tools. An export must sound exactly as the pattern sounds in Polytope. Today it does not:

- LFOs on track FX (filter, crush, stutter, delay, reverb knobs) and on the mix (level, pan, spread) are live only, so an exported filter sweep or auto-pan comes out static. Only LFOs on Sound (synth) knobs reach the file (`StreamedExport`).
- Choke is not applied, so the closed HIHAT does not cut the OPEN hat in the file (`StreamedExport` "ruling 7: export never chokes").
- Stems are always dry: no track FX at all, whatever BYPASS FX is set to (`ExportView` "Stems are always dry regardless of bypassFX").
- An export starts from silence and cuts the delay and reverb tails at the last sample, so a loop dropped into Ableton has a gap or jump at the seam, and a one-shot loses its tail.

## Goals

- What you hear is what you export: every LFO you hear during playback moves in the file (Sound knobs, track FX, level, pan, spread), and choke applies as it does live.
- Stems sound like their track in Polytope (track FX on) unless BYPASS FX is on.
- A new TAIL choice: LOOP (seamless loop, the default) or RING OUT (tails die away past the end).

## Non-goals

- User-editable choke groups and their visual mark (next round, its own design; see TODO.md "Choke groups"). This round uses the existing fixed choke table, and export must read the same table as playback so user groups carry over with no extra work.
- The "two consecutive exports differ by about 0.045" item (separate TODO; likely the master bus chain state, which `resetFXState` deliberately leaves intact).
- MIDI export.
- LFO targets on the master (none exist; master FX are excluded targets).
- Moving FX DSP to C++.

## Anti-goals

- An export that sounds different from playback with the same settings (apart from where free LFOs happen to be, see Behaviour 2).
- A LOOP file that clicks or gaps at the seam when looped.
- Breaking or changing live playback, or adding work to the audio thread.

## Behaviour (the user's decisions)

1. **Every audible LFO is exported.** Sound knobs (as today), track FX knobs (filter, crush, stutter, delay, reverb) and the mix (level, pan, spread).
2. **Synced vs free LFOs.** Synced LFOs (divisions) start on the bar at the start of the export, as on Play, so the same settings give the same movement. Free (Hz) LFOs are free running: the user accepts that two exports differ, as two playbacks do. The export picks each free LFO up at its current live phase (Claude's reading of "that is why they are free running", accepted in the playback).
3. **Choke applies in export**, the same table and the same behaviour as live (today the fixed table: closed HIHAT cuts OPEN).
4. **Stems carry track FX.** BYPASS FX off: each stem runs through its own track's filter, crush, stutter, delay and reverb, with their LFOs, plus its level, pan and spread movement. BYPASS FX on: stems are dry, with level / pan / spread movement only. (The existing BYPASS FX toggle now applies to both Mix and Stems.)
5. **TAIL: LOOP or RING OUT, LOOP is the default.**
   - LOOP: the file is exactly the export length (steps x repeat) and loops seamlessly. The render first plays the pattern through once unrecorded (a warm-up pass), then records, so the file starts with the delay / reverb (and any other carried-over state) of the previous pass, like the second time round during playback.
   - RING OUT: starts from silence (no warm-up), renders the export length, then keeps rendering with no new hits until the tails die away.
   - Today's cut-off ending goes away.
6. **LFOs that do not fit the export length (the user chose option B).** LOOP promises a seamless seam for the FX tails and every other carried-over state, not for an LFO whose cycle does not fit. The export is the length the user asked for; a synced LFO whose cycle does not divide the export length (for example a 2-bar sweep on a 1-bar export) jumps at the seam, as does any free LFO. The export window shows a short note when an enabled synced LFO with at least one active binding does not fit, for example "LFO 2 runs 2 bars: export 2 bars to loop seamlessly" (one line per such LFO, or one combined line naming the longest; builder's choice). Rejected: auto-extending the export (C) and no note (A).

## Decisions Claude made (stated to and accepted by the user, or Claude's call)

- **Stems skip the master** (stated, not objected to): no master FILTER / CRUSH / STUTTER and no master bus chain (compressor, tape, transformer, valve, console, limiter) on stems, because the master acts on the sum. Export the mix for the master's colour. Stems get the final soft clip the dry stem path already applies today (Claude's call: keep each stem's existing output stage).
- **RING OUT end** (stated): stop when the rendered output has stayed below -60 dBFS for a short hold window (builder's choice, around 100-200 ms), with a hard limit of 30 s past the pattern end. For stems the rule applies per stem file. The file is trimmed to the end point.
- **TAIL with BYPASS FX on** (stated): TAIL is greyed out, because a dry export has no FX tails. A dry export then behaves like LOOP length: exactly steps x repeat (voices still cut at the end, as today). Claude's call: dry exports do not warm up either, so they keep today's output (only the new mix modulation and choke change them).
- **Remembered choice** (Claude's call): TAIL is remembered like the BYPASS FX default (a `Preferences` default, LOOP on first run).
- **Warm-up for LOOP covers the whole chain** (Claude's call): track FX, delay, reverb, master FX and the master bus all run through the warm-up pass, so the compressor and tape are in their steady state at sample 0 as well. Synced LFOs follow the playback grid from the start of the warm-up (as from Play), so the recorded pass is exactly the second pass of playback; when the LFO cycle divides the export length it starts the recorded pass on its cycle start (Behaviour 6 covers the rest). Free LFOs run through the warm-up from their live phase.
- **FX bypass** (from the FX bypass work, unchanged): export honours a bypassed lane, and a stem of a bypassed track comes out without its FX.
- **Mute and solo** (Claude's call, from "what you hear is what you export"): export honours solo as playback does (`SequencerPattern.isAudible`); today it honours only mute.
- **Choke from tracks not in the export** (Claude's call, same rule): an audible track that is not selected for export still chokes a selected one (a closed HIHAT still cuts an exported OPEN stem), so the render runs the triggers of every audible track and outputs only the selected ones.
- **Choke timing** (Claude's call): as live, a choke lands at the start of the block holding the choking hit (`StreamingVoices.addChoke` queues offset 0); export keeps the 512-frame block so it matches live exactly. Sample-accurate choke would need a live change and is out of scope.
- **Sample-and-hold LFOs** (Claude's call): S&H draws a new random value on every wrap (`LFO.tick`, `Float.random`), synced or free, live and in export. Its values differ between exports, like two playbacks; no seeding.
- **Export no longer leaves playback dead** (Claude's call, same code path): `offlineRenderWithFX` pauses the audio engine and never restarts it, so after an export with FX the play button stays lit with silence until Stop / Play (TODO v0.10 "Export with FX leaves the audio engine paused"). The rework restores the engine to the state it was in before the export: if it was playing, playback continues (restarting from the top is acceptable); if stopped, it stays stopped.

## Constraints

- Export runs off the audio thread. It must not share mutable DSP state with the live callback while that runs. Today `offlineRenderWithFX` uses the live engine's processor instances with the engine paused and resets them after; the builder may keep that approach or render through fresh processor instances built from the live settings (preferred if practical: no pause, no reset of what the user hears). Either way the live FX state must come back exactly as it was.
- Modulation must be applied the way the live callback does it, block by block, from one shared code path rather than a copy: `accumulateLFOs` into a `ModOffsetTable`, `computeMixRamps` for level / pan / spread, `FXProcessor.process(... modulation:)`, `DelayProcessor.applyModulation` / `ReverbProcessor.applyModulation`. A per-block offline loop that mirrors passes 2-4 of `SequencerCallback` (block size 512, as `StreamedExport.blockSize`) is expected; the builder decides whether to factor the live pass 3/4 body into a shared function both call. The CLAUDE.md gotcha "Tests must check what the app actually published, not rebuild it" applies: tests compare export against the live render path, not against a hand-built expectation.
- Choke reads the same choke table the live engine uses (`SequencerEngine.chokeTargets`, `defaultChokeTargets`), applied with `StreamingVoices.addChoke` in the block of the choking hit, as the live callback does.
- Free LFO phase: read the live LFOs' running phase (and sample-and-hold value) at export start without racing the audio thread (`LFO.phase` is written by the callback; reading a Double torn is the codebase's accepted posture, but the builder should snapshot once, not read repeatedly).
- `FXSendGate` already handles whole-file calls; a block-based export makes that path moot but it stays for safety.
- Swift Testing; `AudioThreadSafetyTests` must stay green (no audio-thread changes expected). Update `docs/testing.md`, `DELAY_EFFECTS.md` / `REVERB_EFFECTS.md` only if their export notes change, `UI_GUIDELINES.md` if the export window gains a new control pattern, and the What's New known issue about chokes (remove it when fixed) plus a Changed entry in the build 3 DRAFT.

## Export window

- Existing: FORMAT, STEPS, REPEAT, MODE (Mix / Stems), BYPASS FX.
- New: the LFO fit note (Behaviour 6), a secondary-text line under the options, shown only when it applies and TAIL is LOOP.
- New: TAIL, a two-way picker LOOP / RING OUT in the same style as MODE, greyed out while BYPASS FX is on. Tooltips: "LOOP: the file loops seamlessly; it starts with the echoes of the previous pass" / "RING OUT: the file keeps going until the delay and reverb have died away".
- The BYPASS FX tooltip (if any) no longer says stems are always dry.

## Tests the builder should cover

- An FX LFO (filter cutoff) moves in a mix export and matches the live render of the same blocks.
- Level, pan and spread LFOs move in mix and stem exports.
- Choke: closed HIHAT cuts OPEN in an export.
- Stems with BYPASS FX off carry track FX; on, they are dry; stems never include the master.
- LOOP: the file's last sample flows into its first (seam check, with every synced LFO fitting: the file looped twice matches two consecutive passes of a longer render).
- The LFO fit note appears for a 2-bar synced LFO on a 16-step export and not for a 1/4 one; not for a disabled LFO or one with no active binding.
- RING OUT: longer than the pattern, ends below -60 dBFS, never beyond pattern + 30 s; no warm-up (the first samples match a cold start).
- Synced LFO exports (not sample-and-hold) are deterministic; free LFO exports start at the live phase (when stopped, the phase frozen at the last stop: LFOs only advance while the callback runs).
- Solo applies; an unselected audible HIHAT chokes an exported OPEN stem.
- After an export from Play, playback runs again; from Stop, it stays stopped.

## Left to the builder

- Fresh processors vs paused live processors (see Constraints).
- Where the shared per-block render lives and how it is factored.
- The RING OUT hold window length.
- How stems with FX are rendered (one pass with per-track outputs captured before the sum is ideal: one render, all stems).

## As built

Where the build departs from the design above, or settles what it left open (the controller's rulings during implementation).

- **RING OUT end across all outputs (ruling 4).** The design said the end rule applies per stem file. As built, the end is measured once across every output of the export, so every stem of one export has the same length: better for a DAW, where stems line up without padding. The rule: let `L` be the last sample at or above -60 dBFS (0.001) on any measured output, either channel; the file is `max(N, L + 1 + hold)` long, capped at `N + 30 s`, where `hold` is 150 ms plus the longest active delay time and reverb pre-delay (so the file never ends in the gap before an echo).
- **RING OUT end measured before the master bus (ruling 12).** For a mix, the end rule reads the sum of the selected tracks' post-FX buffers (before master FX, the master bus and the soft clip), not the mix output; stems are measured as written. A noise floor the master adds (TAPE hiss, about 0.0035 RMS at the default `tape_noise`) would otherwise hold every RING OUT export with TAPE on open until the 30 s cap. The master's own hiss is in the file up to the end point and stops there.
- **LOOP restart resets the grid and synced LFOs.** The design had synced LFOs run on from the warm-up into the recorded pass. As built, the restart before the recorded pass puts the position back to the start and synced LFOs to phase 0 (as at Play), keeping every DSP state, so the recorded pass is exactly what the file is when looped. An LFO whose cycle does not fit the export length jumps at the seam either way (Behaviour 6 and the fit note cover it).
- **LOOP warms up until the steady state (ruling 13).** One warm-up pass is not seamless when a tail outlives the export: the file's start would carry one pass of tail while its end carries more, so a long reverb or a high-feedback delay steps in level at the seam. As built, LOOP renders pass after pass (each with the restart above) until two consecutive passes match (max abs difference of the mix, or of every stem, below 0.001) or 30 s of audio have been warmed up (at least one pass), then restarts and records. With a tail shorter than the export the file is still the second pass of playback. Free LFOs, synced LFOs that do not fit, and effects whose own clock is not locked to the step grid (the BBD delay) may never match pass for pass; the cap bounds them. Every pass after the first runs on the block grid of playback's second pass.
- **STEPS shorter than the pattern (ruling 6).** Each repetition replays the first `steps` steps (the pattern is cut to `steps`, as the old export did), so a 32-step pattern exported as 16 x 2 plays steps 0-15 twice, not 32 steps of playback. LOOP needs that segment to loop.
- **TAIL remembered, no Preferences control (ruling 11).** TAIL is remembered from the last export (a stored default, LOOP on first run); the Preferences window gets no control for it.
- **LFO fit note for dry exports.** A dry export (BYPASS FX) loops too, and its Sound / level / pan LFOs jump at the seam, so the note shows for every dry audio export as well as for LOOP with FX (never for MIDI).
