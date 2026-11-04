# Trigger Envelopes (Modulation Slice G) -- Design

Status: **approved by the user** (2026-11-04; builder check done, its questions settled as Claude's calls below).

## Why

The modulation system has four LFOs (slices A-E): free-running or tempo-synced, assignable to almost any knob with assign mode, signed amounts, halos and mute. What it cannot do is shape a single hit: a snappy filter sweep on each snare, a pitch drop on each tom, a bass filter that opens on every kick. The user asked for assignable envelopes on 2026-10-17 (`TODO.md`, v0.9 Modulation system, Slice G) and decided the shape of them on 2026-11-04. The envelope followers (Slice F) move to v0.10.

## Goals

1. **Four envelopes, ENV 1-4, a global bank like the LFOs.** They sit in the existing modulation (LFO routing) window next to LFO 1-4, with the same assign mode (click a knob to bind), signed amount per binding, halo on bound knobs, mute per binding, and the Option-drag amount edit. Up to four bindings each, like an LFO.
2. **Trigger source: one track's hits.** Each envelope has a TRIGGER pulldown choosing a track (None, or one of the six). Every hit that track plays starts the envelope, on the hit's exact sample (groove offset included). An envelope can modulate any knob on any track, so the kick can open the bass filter.
3. **ADSR with GATE.** Controls: ATTACK, DECAY, SUSTAIN, RELEASE, GATE and CURVE.
   - **GATE** is the hold length in steps. The envelope runs attack, decay and sustain for GATE steps after the trigger, then releases.
   - **CURVE** shapes the attack, from a fast parabola (a quick rise that eases in at the top, punchy) through linear to a slow parabola (it starts gently and rises late).
4. **Velocity scales the envelope, always.** The envelope's output is multiplied by the trigger hit's velocity (127 = full, 64 about half), so accents sweep further. There is no control for this.
5. **Fast.** This is a drum sequencer. Attack goes down to 0 ms, decay and release from about 1 ms. Synth-engine and track-filter targets follow the envelope per sample, or in short sub-blocks of at most 32 samples. Today's block-rate modulation (one value per 512-frame block, about 11.6 ms) is far too slow for a snappy filter or pitch envelope.
6. **Saved** in `.groovy` presets and the last session (old files load with the four envelopes off), and reset by New Pattern / Init.
7. **Export** renders envelopes exactly as playback does: mix, stems, LOOP and RING OUT.
8. **Trigger tag.** A track that triggers envelopes shows a small static tag on its row header ("E1", or "E1 E3"), in the track colour, next to the name like the choke-group mark. Its tooltip lists each envelope and its targets ("ENV 1: Bass filter FREQ, Snare TUNE"); clicking it opens the modulation window on that envelope. It does not pulse on hits. It explains why a muted track still moves other sounds.

## Non-goals

- Envelope followers (Slice F, now v0.10).
- Looping or multi-stage envelopes, tempo-synced envelope times, or envelopes as LFO rate modulators (modulating modulation).
- Per-step triggers other than a track's hits (for example a separate trigger pattern).

## Anti-goals

- Nothing on the audio thread allocates or locks (`AudioThreadSafetyTests`). Real-time work goes into C++ (the layer rule). The Swift callback only passes triggers and published configs.
- No clicks: a retrigger while the envelope is still high starts the new attack from the current level, not from zero.
- The interface does not grow beyond the modulation window. There are no envelope panels in the editor, and the bound-knob halos and assign mode work as they do for LFOs.
- LFOs sound and behave exactly as before (their identity guards stay green).

## Decisions by the user

- Only the trigger envelopes in this batch; the followers move to v0.10.
- A global bank, like the LFOs, with a chosen trigger track.
- ADSR, with an option for the attack curve: fast parabola or slower.
- A GATE knob per envelope, in steps.
- Velocity always scales the envelope.
- A static tag on the trigger track's row header (no pulsing).
- A muted or solo-silenced trigger track still fires its envelopes (ghost triggers). Envelope triggers therefore get their own path, apart from voice triggers, which skip inaudible tracks.

## Claude's calls (for the user to check)

- **Count and ranges:** four envelopes with four bindings each (like the LFOs).
  - ATTACK 0-2000 ms.
  - DECAY and RELEASE 1-4000 ms.
  - SUSTAIN 0-100 %.
  - GATE 1-16 steps, default 1.
  - CURVE -1 (slow) to +1 (fast), default 0 (linear).
  - Defaults: A 0 ms, D 200 ms, S 0 %, R 100 ms, GATE 1, so a new envelope is a plain decay.
- **Unipolar:** the envelope runs 0 to 1. The binding amount's sign sets the direction (negative = the knob goes down on each hit), as LFO bindings already allow.
- **Retrigger:** a new hit restarts the attack from the current level, and GATE restarts.
- **Two stems:** on a multi-stem track (Phase, Polyrhythm) both stems' hits trigger the envelope.
- **Which targets go per sample:** synth-engine knobs (C++ voices) and the track filter (C++ filter bank) follow the envelope per sample or per sub-block of at most 32 samples. The Swift-side FX targets (crush, stutter, delay, reverb, level, pan) take one envelope value per block until those effects move to C++ (v0.10). The manual says so.
- **Trigger-time synth slots** (knobs read once per hit, such as Waveguide excite time) take the envelope value at the trigger sample, evaluated before same-sample triggers. At ATTACK 0 that is the full peak; with a longer attack it is near 0, and the manual says so.
- **Window layout:** the routing window's sidebar lists LFO 1-4 and then ENV 1-4, with the same status chips. The detail panel shows the envelope's controls with a small drawn ADSR shape. The window keeps its name and shortcut (Cmd+Shift+L).
- **Halo:** a bound knob's halo shows the envelope's live reach, as it does for an LFO.

## Builder-check rulings (Claude's calls)

- **Where it runs:** envelopes live in C++ and trigger from the hit events `gdsp_render` receives, after groove deferral, so the trigger sample is exact even for a hit deferred to a later block. C++ fills a per-sample buffer for each envelope. Voices and the track filter read it in sub-blocks of at most 32 samples, cut at trigger offsets, and the filter's envelope modulation is computed in C++ from that buffer, not in Swift. This needs an ABI change: an envelope-config publish, the buffer, and the filter mod input.
- **Timing test:** the envelope buffer itself is tested per sample (the peak at attack end, the jump on the trigger sample at ATTACK 0). Knob values may lag it by up to 32 samples.
- **Velocity and retrigger:** the level is stored already scaled by velocity (linear, vel / 127), and a retrigger attacks from that level toward the new peak, so two hits of different velocity never step.
- **GATE** = GATE x the step length in samples, from the trigger sample. Times convert at the render's sample rate (an export at another rate stays right). An envelope is off when TRIGGER is None.
- **Assign mode** takes a source (LFO n or ENV n) instead of an LFO index. The halo shows the block's peak, held for the 30 Hz display poll.
- **RING OUT:** the block-0 filter priming includes the envelopes.

## Done when

1. Tests show:
   - the envelope buffer reaches its peak at attack end, counted from the trigger hit's exact sample (groove offset included, also for a hit deferred to a later block), and the bound knob follows within 32 samples;
   - at ATTACK 0 the envelope buffer jumps on the trigger sample itself;
   - the per-sample (or 32-sample sub-block) values follow the ADSR with GATE: decay to sustain, then release after GATE steps;
   - the peak scales with velocity (64/127 gives about half);
   - a retrigger starts from the current level (no step);
   - CURVE changes the attack shape monotonically.
2. Tests show:
   - envelopes are saved and loaded with presets (old files load all off) and reset by New Pattern;
   - a playback render and an export render of an enveloped pattern are equal;
   - `AudioThreadSafetyTests` render with all four envelopes bound and triggering, with zero allocations;
   - a muted trigger track still fires its envelope, and the trigger tag model lists the right envelopes and targets for each track;
   - the LFO identity guards are unchanged;
   - the release bench stays within budget with four envelopes on synth and filter targets.

`Check: hand` -- the user tries envelopes on the filter and pitch in the app before the batch is merged.

## Left to the builder

- How envelope state and bindings reach the C++ voice pool and filter bank (a per-sample envelope buffer per envelope, or envelope state in C++ evaluated per voice), and the ABI change.
- The exact CURVE law.
- The detail-panel layout within `docs/UI_GUIDELINES.md`.
- Manual pages (LFO routing chapter, a modulation In-depth section) and the release note.
