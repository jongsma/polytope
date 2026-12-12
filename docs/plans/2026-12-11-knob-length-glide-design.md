# Knob drags on delay and reverb lengths glide instead of clicking

Status: built 2026-12-11 on item/knob-length-glide, awaiting the hand check.

## Why

The user hears clicks and crackles while turning Per-Band BASE and SPREAD and reverb SIZE (FDN, Diffusion, Plate) by hand. The cause is the same in every case:
- When a length knob changes and no LFO is on it, the delay lines jump to the new length ("snap").
- Only a modulated knob glides.

The Swift FX worked this way before FX to C++, and the C++ port copies it bit for bit. So this is old behaviour, not a regression of that batch.

## Decision (user, 2026-12-11)

Option A, glide: a knob change moves the delay length with the slew that the LFO path already uses. While you turn the knob you hear a short pitch bend, like a tape delay. Option B, a crossfade between the old and the new length, was rejected.

The user said "go for A" after a recommendation of A for the delays and B for the reverbs. The builder applies A everywhere, reverbs included. That is the reading of this spec.

## Scope

Every place where a length snaps on a knob change with no modulation. In each, the snap is kept only for a fresh start (`cachedSize == -1`, first block, reset, sample-rate change); a knob change always glides.

| Place | C++ | Swift reference |
|---|---|---|
| Per-Band delay BASE / SPREAD | `DelayPerBand.cpp`, around 284-308 | Per-Band delay |
| Waveguide delay lengths | `DelayWaveguide.cpp`, around 136-153 | Waveguide delay |
| FDN reverb SIZE and PREDELAY | `ReverbFDN.cpp`, around 139-152 | `FDNReverb.swift`, around 165 and 198 |
| Diffusion reverb SIZE | `ReverbDiffusion.cpp`, around 136-151 | `DiffusionReverb.swift`, around 185 |
| Plate reverb SIZE | `ReverbPlate.cpp`, around 133-145 | Plate reverb |
| Spring reverb TENSION | `ReverbSpring.cpp`, around 184-193 | Spring reverb |

The builder checks Granular and Modal for the same pattern, and includes them if they snap on a knob change.

## Constraints

- **Both sides.** Every change is made in C++ and in the Swift reference in the same item (FX to C++ ruling 19), so the C++ stays bit identical to the Swift reference.
- **The glide rate.** It is the existing slew rate of the LFO path. No new knob, no new UI.
- **Moved test hashes.** Renders whose params change mid-render without an LFO change sound (beta may change old sound). Their re-recorded hashes are named with their difference. Steady-state renders and LFO-modulated renders do not move.
- **Gate scope.** The gain / feedback recomputation that already runs with the slews stays as it is. Only the snap condition changes.
- **Audio-thread rules.** No allocation, `GDSP_NONBLOCKING` (CLAUDE.md).

## Done when

1. A click test drives each of the knobs above with a step change while audio runs, with no LFO and noise-free input where the effect allows it. The test measures the largest sample-to-sample jump (second difference) of the output around the change. The test fails on today's snap (the builder confirms it goes red) and passes with the glide, and it stays below the level of the same render with no knob change plus a margin the builder sets and records as a ruling.
2. The C++ and the Swift reference stay bit identical for these effects (the existing fidelity suites, extended with an un-modulated step change). There are zero audio-thread allocations, and the release benchmark means do not rise.

## Hand check

Turn Per-Band BASE and SPREAD, Waveguide delay lengths, and SIZE on FDN, Diffusion and Plate (plus Spring TENSION and FDN PREDELAY) while a pattern plays.
- Expected: no clicks; a short tape-like pitch bend while turning.
- Say if the bend on the reverbs sounds wrong. Option B (crossfade) is then the follow-up.
