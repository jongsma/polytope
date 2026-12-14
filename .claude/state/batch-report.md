# Batch report: loop/batch-2026-12-12

Branch: `loop/batch-2026-12-12`, base `6ecbdfd` (main).

## Benchmark gate on p99 (2026-12-13)
The release benchmark now fails a case only when its p99 thread CPU is over 25 % of the callback budget; the single-block max is still printed but no longer fails a run. Three release runs in a row passed (each would have failed the old max gate); a deliberate overload went red; a small committed test pins the p99 calculation on synthetic numbers. 3018 tests + 15.
Rulings: the overload proof was a temporary edit, not a committed hook (the synthetic test covers the calculation); the calibration-latency bar (worst drag <= 50 ms) stays as it is.
Note for you: the tightest case, "Waveguide screams switching top" (every filter switching MODEL at RES 20), runs at p99 about 23.5 %, about 2 points above the older figures and 1.5 points under the bar; the cause was not looked into. An item that adds filter cost may trip it.
Gotchas checked: nothing new.
No hand check.

## New Session (2026-12-13)
File > New Pattern is now File > New Session (Cmd+N, same behaviour). Its confirmation reads "Start a new session?" with a New Session button, and now says it clears all 16 patterns and the song. The manual, Preferences text, README and docs follow; shipped release notes keep the old name. A test scans the app's sources so the old name cannot come back. 3022 tests.
Rulings: PRESETS > Init shares the dialog, so it also says New Session; the "Blank pattern" launch option keeps its name (it names the startup option); lowercase "a new pattern" stays where it means something else (a song row, a delay's taps).
Decide later (optional): rename the "Blank pattern" launch option to "Blank session" so the manual uses one word.
Gotchas checked: nothing new.
Hand check: File menu shows New Session; Cmd+N asks "Start a new session?"; PRESETS > Init after an edit asks the same.

## Manual: master length (2026-12-13)
Answers your question. The Track page has a new "Master length" section: the longest track sets it; to change it, change the LENGTH of the longest track or make another track longer; there is no separate setting. The Patterns page no longer states the wrong rule (it said reset-at-master tracks decide it), and KEEP RUNNING / RESET AT MASTER now name the master length where they use it. Searching the manual for "master length" finds it. 3025 tests.
Rulings: a sub-heading under LENGTH; the guard test checks sentences, so the correct Export "Full cycle" line is not flagged.
Gotchas checked: nothing new.
Hand check: Help > manual, search "master length".

## Manual: section links on short pages (2026-12-13)
Fixes your report. Clicking a section in the manual sidebar now brings its heading to the top also on a page shorter than the window (About this manual > What's New stayed put before). Each page gets only the blank space its last section needs to reach the top, so long pages are unchanged and the end of a page is never a blank screen. 3030 tests.
Rulings: tested in a real window (like the control bar test); the space is computed from the last section's position, not a fixed window height (a first version left a blank screen at the end of every page; the review caught it).
Gotchas checked: nothing new.
Hand check: Help > manual > About this manual, click each section; also press End on a long page (no blank screen).

## Scanned Noise: first note faster (2026-12-13)
Scanned with the Noise exciter (heavy, with drift) now gets its first sound after a knob change in about 20 ms instead of 90 (4 notes: 37 ms instead of 115). The first publish uses a quick estimate of the per-seed levels; the exact calibration follows a moment later, exactly as before. Exports and session loads always use the exact one. 3032 tests.
Rulings: the quick estimate is only for Scanned Noise and never cached; with drift the two halves calibrate on two cores; the final sound is unchanged.
Trade-off for your ear: during a fast drag, hits on seeds 2-4 before the exact calibration lands can be up to about 3 dB uneven (only with SC NONLIN around the middle; elsewhere under 1 dB). A cheaper fix is measured (1.2 dB) if you hear it.
Gotchas checked: nothing new.
Hand check: a Scanned heavy Noise bass with drift on a busy pattern; drag SC NONLIN around the middle; listen for hit-to-hit level jumps while dragging, and that the sound responds quickly.

## Post-migration clean-up A: Swift FX reference removed (2026-12-13)
The Swift copies of every effect are gone (about 8,600 lines of app code). They were only kept so tests could compare the C++ against them; instead, the tests now compare against stored C++ renders ("fixtures", 3141 entries, 6.5 MB) recorded while the C++ still matched the Swift exactly. No sound change: the C++ is untouched except comments, every whole-app hash is unchanged, all 225 release fixtures match bit for bit. CPU unchanged (median +0.08 % over 50 cases; one case that looked 3.4 % slower was run order, faster in 4 of 4 reversed pairs). 3062 tests. A dump comparer and written steps let clean-up B re-record and measure each fix.
Rulings: 54 (in the plan). Ones for you: the fixture size cap is 10 MB, not the "few MB" of the spec (ruling 35; total 6.5 MB, could be shrunk later); two small witness tests (Transformer flux over the knee, Console slew 1.0) are dropped because C++ exposes no probe for them, their sound stays pinned by fixtures (ruling 49).
Gotchas: added "a test must not clear process-wide test state"; benchmark gotcha extended with the reversed-order rerun.
Hand check: none needed (no sound change); the batch test covers it.

## Post-migration clean-up B: six C++ FX quirks fixed (2026-12-14)
The six leftovers from the Swift-to-C++ port are fixed, each measured: the track FX use the shared rate clamp; the Euclidean delay grid follows the real sample rate; the effects run up to 192 kHz (memory sized for the rate actually used, so the app at 44.1 kHz uses no more); a NaN reaching a master stage now clears within one block (before, all five stages stayed stuck, Transformer and Console put out NaN forever); reverb and delay ramps land exactly on their targets; the master bus uses portable maths instead of Apple's libm, so a future Windows/plugin build can match. The Valve stage was batched along the way, which makes the master bus 3-5 % faster than before. 3101 tests; no bench case over +2 %.
Rulings: 19 in the plan. Ones for you: the portable maths moved the master renders by up to about -27 dB in sample terms although levels stay within 0.027 dB (Tape's hysteresis and Modal's high-Q modes amplify last-bit differences; any correct tanh does the same); the 192 kHz worst case is 232 MB, the voices stay capped at 96 kHz; the remaining libm sites (reverbs, delays, filter, knob tables, Valve's per-block pow) are a backlog line "Portable libm follow-up".
Gotchas: added "raising a rate cap exposes constants fixed in samples"; libm and Apple-vector gotchas updated.
Hand check (listening): 1) Tape alone at defaults, with DRIVE up and with WOW/FLUTTER up: same saturation, level and wobble, no hiss, rumble or pumping. 2) Master chain on the default and a hot chain: same loudness, punch, gain reduction, meters. 3) Modal reverb at long DECAY with TONE modulated: same pitch and ring, no clicks.

## PITCH delay CPU at GRAIN 20 (2026-12-14)
The PITCH delay is faster with the sound bit identical: GRAIN 20 mean 0.0797 -> 0.0742 ms (-7 %), p99 0.1175 ms (bar 0.1221); GRAIN 60 -13 %. The per-sample loop now keeps each channel's state in registers; the release build (-Os) had been storing and reloading it every sample. 3101 tests.
Rulings: 8 in the plan. Note: the base itself read under the bar in this session (machine state moves these numbers about 5 %), so the bar is met with margin only on the mean.
Gotchas: added "release builds GroovyDSP at -Os, which does not unroll small per-channel loops".
Hand check: none (bit identical).

## Transformer ADAA: waiting for your decision (2026-12-14)
Not built. Measuring first showed the Transformer does not alias: at the spec's test point (5 kHz, 48 kHz) the alias bins sit at -117 to -122 dB at every DRIVE, and tones from 100 Hz to 3 kHz show only the float noise floor. Its flux integrator divides by the frequency, so high notes barely reach the saturator. The ADAA from the spec would change the default sound a lot (harmonics up to 22 dB); a gentler version is harmless but has nothing to fix. Recommended: drop the item and correct the docs note that says it folds harmonics at DRIVE 3+. Alternatives: respec with another target, or ship the gentle version as hygiene.
