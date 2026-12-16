# Batch report: loop/batch-2026-12-15

Branch: `loop/batch-2026-12-15`, base `81fb72a` (main).

## 1. Portable libm follow-up (`1fa5846`)

The whole C++ FX path (reverbs, delays, PITCH, track FX knob table, trigger envelopes, track and master filter, Valve) now uses Polytope's own portable maths instead of Darwin's libm, so a build on another platform (the VST3 plugin, Windows) can sound the same. 101 of 105 sites converted; four stay on libm because the portable form cost more than 2 % CPU: the filter's prewarp while FREQ moves, the ladder's input stage, Granular's grain window, Plate's modulation sine. Engine voices are untouched. Final bench on the shipped tree: every case within +2 % (worst +1.35 %). 3134 tests green.

Rulings: R-1 to R-10 (in the commit body and the plan). Ones to know about: the design's accuracy bar for double-precision functions was amended (2 double ulps; pow 2 + 3|y ln x|), the saturated PITCH loop (FDBK above 0.95) is 10-12 % slower per unit, two filter pin sets marked "never re-pin" were re-pinned once.

Check: hand (A/B main against the loop branch):
1. Bass track, Waveguide delay into Modal reverb (delay FB 0.5, MIX 0.6; reverb MODES 2, MIX 0.5), 97 BPM: same ring and level, no pitch change in the tail.
2. Master filter SVF LP 3200, RES 3 into Tape, Transformer and Valve on a hot mix: same level and colour.
3. DRIVE swept 0 to 1 on SVF, LADDER, SCREAM CLIP and DIODE (SLOPE 12 and 24, LP 1500, RES 5) on a drum loop: same grit, no added aliasing or DC.
4. SCREAM CLIP 12 LP, RES 20, DRIVE 1, FREQ swept 60 to 12000 Hz: no zipper, same ring.
5. CRUSH and STUTTER after a filtered lane with LFOs: no audible change.
Optional: Spring DRIVE 3 / Modal Cymbal DRIVE 2.5; PITCH SHIFT +7 GRAIN 60 FDBK 1.0 and 1.2 wash; DIODE/CLIP at RES 20 self-oscillating.

Gotchas: four added or extended in CLAUDE.md.

### Harness problems
- Several subagents reported "waiting on its own background work" before their final report; no cost beyond extra notifications.
- A bench run first failed because it was built without GROOVY_BENCH=1 (release build of the full test target); rebuilt, about 5 minutes lost.
