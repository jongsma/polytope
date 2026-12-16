# Portable libm follow-up -- design

Status: approved for the loop 2026-12-15 (the user asked for "the leftover work for the libm stuff" right after moving the VST3 plugin into v1.0); built 2026-12-16 on item/portable-libm; Done when met (final bench gate on the shipped tree: every case within +2 %, worst +1.35 %); four sites remain on libm as measured exemptions (plan, As built).

## Intent

Post-migration clean-up B (`docs/plans/2026-12-13-post-migration-cleanup-b-plan.md`, quirk 2) made the master path portable: no libm call whose result differs between platforms, so a build on another platform gives the same bits. It left the rest of the FX code on libm and listed every site ("libm sites left in the FX code after this commit", As built, Task 6 second half). This item finishes that list, so the whole C++ FX path (track filter, track FX, delays, reverbs, master) sounds the same in a non-Darwin build. It is groundwork for the VST3 plugin (v1.0) and any build off macOS.

## Goals

- Every libm call in FX code whose result can differ between IEEE-754 platforms goes through `PortableMath.h` / `PortableTanh.h` instead. IEEE-exact calls stay (`sqrt`, `floor`, `ceil`, `fabs`, `fmin`, `fmax`, `round`, `trunc`, `fmod`, `copysign`).
- Scope is the list in clean-up B's As built plus anything that list missed in FX code, found by the source pin (below): the reverbs (Spring, Modal, Plate, Diffusion, Granular, FDN), the delays (BBD, Euclidean, Per-Band, Waveguide, `Delay.cpp`, `PitchShift.cpp`), the track FX knob table (`TrackFX.cpp`), the track and master filter (`Filter.cpp`, `Filter.h`, `Ladder.cpp`, `Scream.cpp`), Valve's per-block `powf`, and the FX use of shared helpers in `DSPCore.h`.
- Missing portable functions are added the clean-up B way: float in and out, double inside, constants as bit patterns, no libm but the IEEE-exact ones, about half an ulp (bar 0.51 ulp), golden tables and accuracy sweeps in `PortableMathTests`, a C pin each. Expected new ones: `pow`, `log` (ln), `log1p`, `tan`, and double-precision forms where a site works in double (`PitchShift.cpp`, `Delay.cpp`, `DelayWaveguide.cpp`, `Filter.h`).
- Sound may move by the last bit and what it feeds (beta may change old sound); every move is measured.

## Non-goals

- The engine voices (`Voices`, the per-engine `.cpp` / `.h`, `Quindar`, and `DSPCore.h` as the voices use it). They stay bit identical to the Swift reference engines, which run on Darwin libm. Making them portable means giving up that reference or porting the Swift engines too; that is a decision for the VST3 spec, not this item.
- No change to how an effect is meant to sound, no new parameters, no UI.

## Constraints

- CLAUDE.md C++ rules (`GDSP_NONBLOCKING`, `-ffp-contract=off`, no allocation, storage at create) and the Darwin-rewrite gotcha: never put a libm call back at a portable site.
- Clean-up B's measurement protocol, unchanged: dump before, change, dump after, `FixtureCompareTests/compareDumps`, re-record moved fixtures with `GROOVY_FIXTURE_REASON`, re-pin moved export hashes by name, release families in the release run. Per family in the commit: re-recorded key count, largest `movedDB`, largest full-render difference, every key above -60 dB by name.
- Through the high-Q and hysteresis paths (Modal, Spring, Tape downstream) a last-bit change does not stay small (CLAUDE.md gotcha): judge those by level and by ear; anything louder than -60 dB goes on the hand-check list with what to listen for.
- CPU: the release bench, interleaved A / B x 3, medians of the means; every case within +2 % of the base. A per-sample site over budget gets one attempt to make it cheaper (a batched or vectorised loop, as Valve's curve in clean-up B ruling R-b); if still over, it stays on libm and is listed as remaining, with its cost.

## Approaches

1. **Site by site, grouped by unit (chosen).** One task per family (reverbs, delays, PitchShift, track FX, filter, shared helpers), each measured on its own, so a fixture move or a bench cost is attributable. This is what clean-up B did and what its fixtures and protocol are built for.
2. One sweep over every file at once. Fewer runs, but a moved fixture or a slow case cannot be traced to a site, and Filter's large surface would hide the rest.
3. A compile-time shim (`#define tanhf portableTanh` or a namespace swap). Cheap to write, but it would also catch voice files through shared headers, breaking their Swift identity, and it hides which sites changed.

## Decided

- Approach 1. Order: smallest sound risk first (per-block coefficient sites), per-sample sites after, `Filter.cpp` / `Filter.h` / `Ladder` / `Scream` last as the widest.
- The source pin `PortableMathTests.noDarwinLibmAtPortableSites` widens from the master files to every FX file in `Sources/GroovyDSP` (every file that is not an engine voice, read from the directory with an explicit voice list), with exemptions only by exact text and count, each with a reason.

## Left to the builder

- The exact inventory (start from clean-up B's list; the pin finds the rest), the task split, which sites need double forms, and how `DSPCore.h` gives FX callers portable variants while the voices keep theirs.

## Done when

- `noDarwinLibmAtPortableSites` covers every non-voice file in `Sources/GroovyDSP`, is shown red on the old tree, and is green with no exemption except ones listed by exact text with a reason (each over-budget site, if any).
- Every new float portable function passes its golden table and accuracy sweep at or below 0.51 ulp, and its specials (0, negatives, NaN, infinities, range edges of its sites). Double forms (amended by the coordinator at plan review, 2026-12-15: half a double ulp means correctly rounded, which is not cheap): within 2 double ulps of a reference (pow: 2 + 3 |y ln x| double ulps on |y ln x| <= 64 (R-3 / R-6)), and wherever a site ends in float, the float result within 0.51 float ulp of a correctly rounded reference, with hard points checked against references computed offline in arbitrary precision.
- Every moved fixture family is re-recorded with a reason naming this item, with the per-family numbers in the commit; the full suite, `AudioThreadSafetyTests` and `ReleaseFidelityTests` (every `RELEASE FIXTURE` line at or below -120 dB) are green.
- Release bench: every case within +2 % of the base on interleaved runs.
