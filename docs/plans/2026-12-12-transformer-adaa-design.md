# Transformer ADAA: less aliasing at extreme drive

Status: dropped 2026-12-14. Measured before planning: the Transformer does not alias (a 5 kHz sine at 48 kHz leaves alias bins at -117 to -122 dB at every DRIVE; the flux integrator divides by 2 pi f, so high notes barely reach the saturator), and ADAA on the whole curve moved default-drive harmonics by up to 22 dB. The premise below ("folds audible high harmonics at DRIVE >= 3") was wrong. Originally specced 2026-12-12 with the user as one Loop queue item.

## Why

The master Transformer (`Sources/GroovyDSP/MasterTransformer.cpp`) saturates its flux with the polynomial `fluxSaturate(x, sat) = x - sat*x^3 + sat^2*x^5/3` inside an integrate -> saturate -> differentiate loop. Block oversampling cannot be used there: the oversampler's group delay inside that loop shifts the in-band harmonic profile (MASTER_BUS_EFFECTS.md, Transformer notes). At `xform_drive >= 3.0` the fifth-order term folds audible high harmonics back down; the default 1.8 is clean. Low priority, but small and measurable.

## Approach (decided)

First-order antiderivative anti-aliasing (ADAA) on `fluxSaturate` only: replace `f(x[n])` with `(F(x[n]) - F(x[n-1])) / (x[n] - x[n-1])`, where `F` is the exact antiderivative of the polynomial (`x^2/2 - sat*x^4/4 + sat^2*x^6/18`), with the usual fallback to `f((x[n] + x[n-1]) / 2)` when `|x[n] - x[n-1]|` is below a small epsilon. It adds no latency in the usual sense, keeps the feedback path's structure, and costs a few multiplies per sample.

Builder's calls: the epsilon; whether to apply ADAA above a drive threshold only or always (always is simpler; if the default-drive sound moves by more than -60 dB, apply it only where it is needed and crossfade nothing: a threshold must not click when DRIVE is swept across it); float vs double for the difference quotient (precision near the fallback).

ADAA's half-sample delay and gentle top-octave roll-off sit inside the loop; measure that the in-band harmonic profile at the default drive stays where it is.

## Done when

- At `xform_drive` 3.0 and 4.0, a 5 kHz sine at 48 kHz: the summed level of the aliased (non-harmonic) components drops by at least 10 dB against today's render.
- At the default drive 1.8, a 100 Hz sine: H2-H7 each within 0.5 dB of today, and the whole render within -60 dB peak of today (or the threshold path above with no change at default).
- A DRIVE sweep 1.0 -> 4.0 over 1 s shows no click (the existing curvature-spike check).
- Fixtures moved by the change are re-recorded and named with their difference; zero audio-thread allocations; release benchmark means for the master cases do not rise more than 2 %.

Check: hand (a drum loop through the Transformer at DRIVE 3-4, A/B against the previous build).
