# Batch Feedback 2: PITCH Runaway, ATTACK CURVE, Selected-Hit Triggers, "Track" Wording -- Design

Status: **approved by the user** (2026-11-05; builder check done, its questions settled as Claude's calls below).

## Why

The user tested the v0.9 batch (`loop/batch-2026-11-02b`) and asked for four changes before it is merged.

## Goals

1. **PITCH feedback can go into runaway.**
   - FDBK on the PITCH delay goes past 1, up to about 1.2.
   - A soft saturator inside the loop keeps it bounded. At high settings the shifted echoes keep stacking into an endless shimmer wash that sustains until FDBK is turned down.
   - Below 1 the delay behaves as it does today: same decay, same sound at low levels.
2. **ATTACK CURVE comes first.** The envelope's CURVE knob is labelled ATTACK CURVE and moves to the front of the envelope controls, before ATTACK.
3. **Selected-hit triggers.**
   - **Third TRIGGER choice.** Besides None and a whole track, an envelope's TRIGGER pulldown offers "Selected hits...".
   - **The overlay.** "Selected hits..." opens an overlay on the main grid: everything dims except the hits, and clicking a hit on any track toggles it as a trigger for that envelope. Done (or Escape) closes it.
   - **Firing.** The envelope then fires only on the selected hits, each with its own velocity, with the same timing as track triggers: exact sample, groove included, and muted tracks still fire.
   - **Dots, not grid marks.** In the editor's mini step lane, a step that triggers an envelope shows a small dot, with "ENV n" in its tooltip. The main grid shows no trigger marks, so it stays clean.
4. **"Track" everywhere.** Every user-visible word for a track says "track" (today only the Settings text "per-track lane colours" says "lane"). The "mini step lane" keeps its name: it is the name of a control, not a word for track (user, 2026-11-05).

## Non-goals

- Triggers on steps with no hit (a free trigger row). The user chose hits only.
- Parameter locks. This overlay-plus-dots pattern is noted as the intended model for p-locks later (v0.10), but nothing for p-locks is built now.
- Renaming code identifiers, file formats or preset keys.

## Anti-goals

- Nothing allocates or locks on the audio thread (`AudioThreadSafetyTests`). Selected-hit triggers reach the audio thread through the existing envelope publish path and C++ events.
- Envelopes on a whole track, and PITCH at FDBK below 1, keep their current behaviour (the identity guards stay as they are, except where PITCH above 1 is new).
- The PITCH runaway can never blow up: output stays bounded at every FDBK, SHIFT, GRAIN and TIME, with no NaN or inf.

## Decisions by the user

- PITCH: option A, runaway but bounded (FDBK past 1 with a saturator, endless shimmer).
- The attack curve control is labelled ATTACK CURVE and moves to the start of the controls.
- Selected-hit triggers (option A): pick specific hits from any track, through an overlay; dots on the editor's mini step lane, not on the main grid.
- "Track" everywhere in user-facing text (option A); the "mini step lane" keeps its name.

## Claude's calls (for the user to check)

- **FDBK range:** 0 to 1.2. The saturator is unity-slope below about 0.5 of full scale, so FDBK below 1 sounds as it does today. Above 1 the loop settles at a level set by FDBK, well under 0 dBFS, and the master limiter stays the final ceiling. The knob shows FDBK above 1 in a warning tint. This bends the "gain above 1 in a feedback loop" Gotcha on purpose: the loop self-sustains by design and is bounded by the saturator.
- **Selection storage:** selected hits are stored per envelope as (track, step) pairs and saved with presets and the session. A selected step that has no hit (turned off, or moved by a generator) stays stored but does nothing until there is a hit there again. A selection on a step beyond a track's length is ignored.
- **Pulldown wording:** with "Selected hits", the TRIGGER pulldown reads "N hits". Re-choosing it opens the overlay again. Choosing a track or None keeps the selection stored but unused.
- **Overlay:** it covers the visible page, and page and Follow still work inside it. Hits of all tracks are clickable, while other steps and the editor are disabled. The trigger tag on a track's pill also shows for tracks that hold selected hits.
- **Dots:** the dot sits in the bottom corner of the mini-lane cell, in the envelope's accent colour. Several envelopes on one step show one dot, and the tooltip lists them all.

## Builder-check rulings (Claude's calls)

- **Every FDBK cap moves to 1.2 for PITCH:** the C++ clamp, the adapter, the PITCH knob range in `ModTarget`, the help text and the load clamp (`TrackFXUIState`, so a saved 1.2 survives). `dlFeedback` is shared by every delay type, so each other type clamps it to its own old maximum (a switch from PITCH at 1.2 to Euclidean or PerBand must not blow up). The two tests that prove the old 0.95 clamp are rewritten for the new range.
- **Saturator:** exactly transparent below a 0.5 knee (not tanh everywhere), applied only to the fed-back signal (`fb * lp`), not the dry input. A ceiling near 0.6 gives a bounded steady level where x = sat(1.2 x). So the bit-exact PITCH goldens (FDBK 0.5 and 0.8) and the FDBK 0.95 decay test stay unchanged.
- **Runaway hygiene:** a gentle high-pass of about 20 Hz inside the loop, active only while FDBK is above 1, so negative SHIFT does not pile up subsonic energy (and the goldens hold). Sustain is tested at SHIFT 0 and +7 with FILTER open. The "peak at most 1.0" bar is measured on the wet signal at MIX 1 with a stated burst level.
- **Selected hits in C++:** `GDSPEnvConfig` gains a 64-bit step mask per track. The envelope event carries the track's step, and an envelope fires when its trigger track matches or the step's mask bit is set. Tracks that hold selections join the trigger mask, so muted tracks and deferred hits fire exactly as track triggers do. The trigger mode has three states (None, a track, selected hits), next to the stored selection.
- **UI plumbing:** the TRIGGER control becomes a menu (it needs the "Selected hits..." entry). Choosing it brings the main window forward with the overlay, since the modulation window is separate. The envelope controls are drawn from a model list, so "ATTACK CURVE first" is testable. The trigger tag also covers tracks with selected hits.

## Done when

1. Tests show:
   - PITCH at FDBK 1.2 with a burst input sustains (level after 30 s within 6 dB of its level at 5 s), stays bounded (wet peak at most 1.0 at MIX 1 for a stated burst level) and finite at every SHIFT, GRAIN and TIME corner;
   - FDBK 0.95 still decays below -60 dB within the old bound;
   - an envelope set to selected hits fires on exactly those hits (sample-exact, velocity-scaled, muted tracks included) and on no others;
   - selections persist in presets and the session, and New Pattern clears them;
   - the mini-lane dot model marks exactly the selected steps;
   - zero allocations on the audio thread.
2. Tests show:
   - the ATTACK CURVE control is the first envelope control and carries that label;
   - no user-visible string in the app or the manual says "lane" where it means a track (a scan test whose allow-list holds "mini step lane").

`Check: hand` -- the PITCH runaway by ear, and the overlay and dots by eye.

## Left to the builder

- The saturator shape and its makeup (it must keep FDBK below 1 transparent).
- The overlay's exact look within `docs/UI_GUIDELINES.md`.
- The manual updates (FX PITCH, LFO routing / envelopes, the grid page) and the release note.
