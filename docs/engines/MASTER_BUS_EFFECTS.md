# Master Bus Effects -- As-Built Reference

> **As-built sync: 2026-11-07; where each stage runs updated 2026-12-11
> (FX to C++ item 4); the Swift stages deleted 2026-12-13 (post-migration
> clean-up A).** Every stage runs in C++, in one unit per chain:
> `Sources/GroovyDSP/Master.h/.cpp` (the unit, the bus, pass 4 and the C API
> `gdsp_master_*`), `MasterCompressor.cpp`, `MasterTape.cpp`,
> `MasterTransformer.cpp`, `MasterValve.cpp` (with the 4x oversampler in
> `Oversampler.h`), `MasterConsole.cpp`, `MasterLimiter.cpp`, sharing the
> Swift-exact biquad `SwiftBiquad.h` and the portable soft clip
> `PortableTanh.h`. Each was ported line for line from a Swift class
> (`BusCompressor`, `TapeMachine`, `TransformerSaturation`, `ValveAmplifier`,
> `ConsoleBusAccumulation`, `BusLimiter`) and was bit identical to it; the
> Swift classes were deleted in post-migration clean-up A, so each stage
> lives only in C++, pinned by the `master-stage`, `master-chain` and
> `pass4` fixture families (`release-master`, `release-chain`,
> `release-pass4` and `release-tanh` in release; `docs/testing.md` "Stored
> C++ fixtures"). The stage sections below keep the Swift class names they
> were written with.
> `MasterBusChain` (`DSP/MasterBusChain.swift`) owns the chain; the panels
> are `Views/DynamicsPanel.swift` and `Views/FX/AnalogSections.swift`.
> Measured numbers below are the probes that set the current constants; the
> test named next to a number pins it.

On the Swift side each stage is a `MasterStage` descriptor
(`DSP/MasterStage.swift`), which renders nothing:

```swift
final class MasterStage {
    enum Kind: Int32 { case none = 0, compressor, tape, transformer, valve, console, limiter }
    let kind: Kind                        // raw value: the GDSP_MASTER_* stage id
    let name: String
    let bypassParamKey: String?           // nil: never bypassed (the limiter)
    let defaultBypassed: Bool             // analog stages true, dynamics false
    let defaultParams: [String: Double]
    var bypass = false                    // the bypass the audio side last adopted
}
```

The sound is the C++ stage of the same kind in the chain's unit
(`gdsp_master_unit_create`), dispatched on the stage type. Every stage has
persistent state. Input and output are the
stereo master buffers, processed in place. `updateParams` is
keep-current-on-missing: a field changes only when its key is in the dict, so
a partial push (only tape keys, say) never resets another stage; each stage
clamps its own keys. A reset zeroes signal-path state (envelopes, filter
states, delay lines, flux, sag, oversampler buffers) and never touches
settings; smoothers whose clean value is their target snap to the target.

---

## Signal flow

The master bus runs after the six tracks are summed (pass 3's C++ call sums
them into the master buffers, a one-lane `TrackBuffers`). Pass 4 of the
render callback (`SequencerCallback.swift`) is one C++ call,
`gdsp_master_process` through `MasterBusChain.processPass4`, which runs
steps 1 to 4 below in order and writes the device buffers:

1. Master **FILTER**, **CRUSH** and **STUTTER**, in C++ on the track-FX
   chain's master lane (`TrackFXChain`, `TrackFXChain.masterLane`,
   `gdsp_fx_process_lane`; the same effects a track has, see `FILTERS.md`
   and `TRACK_FX.md`).
2. `MasterBusChain`, in a fixed order:
   **Compressor -> Tape -> Transformer -> Valve -> Console Bus -> Limiter**.
   Dynamics tame transients before the colour stages; the limiter is always
   last as the safety ceiling. Keep this order when editing the chain
   (`SequencerEngine.makeMasterBusChain`).
3. Final soft clip: `tanh(x) * Const.softClipCeiling` (0.98), with the
   portable tanh (see "Soft clip" below), not `vvtanhf`. Stem exports clip
   each stem with the same function (`gdsp_soft_clip`). It works at every
   level, so it also lowers the limited mix: at the default -0.3 dB
   ceiling, peaks leave near -2.7 dBFS.
4. Master meters (post soft clip: max of `|x|`, NaN ignored, computed in
   C++; the Swift glue writes them to `MeterState`), then the copy to the
   device buffers.
5. Master volume: `SequencerEngine.masterVolume` (0...1, default 0.8 or the
   `defaultMasterVolume` preference) is the `mainMixerNode.outputVolume`,
   applied after the callback, so it scales nothing inside the chain. A
   recording take gets it from the recording tap's gain instead.

The four analog stages start bypassed (pills read **TAPE OFF**, **SAT OFF**,
**VALVE OFF**, **BUS OFF**); the compressor starts active; the limiter has no
bypass. In the UI the DYNAMICS panel (compressor and limiter) sits before
TAPE, SAT, VALVE and BUS, in MASTER view of the FX tab. The transformer's
pill is labelled **SAT**.

---

## Stages

### 1. Compressor (`BusCompressor`) -- SSL-style bus compressor with NY parallel mix

**Detector:** stereo-linked peak, `max(|L|, |R|)`, into a one-pole envelope
(attack coefficient from `comp_attack`). Gain computer: hard knee,
`dbGain = max(0, envDb - threshold) * (1 - 1/ratio)`, then makeup. Both
channels get the same gain.

**Auto release (`comp_release` below 1 ms, the default 0):** program-dependent
dual envelope. The fast envelope releases in 50 ms; a slow envelope charges
with `30 * attack` (90 ms at the 3 ms default) and releases in
`200 * ratio / 4` ms. The level estimate is `max(fast, slow)`, so after a
dense passage the slow envelope holds the gain reduction longer. Any release
of 1 ms or more is a plain single-envelope release.

**Parallel mix:** below `comp_mix` 0.999 the dry signal is blended
`dry * (1 - mix) + wet * mix` in a plain loop, written as two roundings
(`wet = (x * gain) * mix; out = dry * dryMix + wet`); the C++ keeps the dry
sample in a local (the Swift original copied the dry block into
preallocated scratch). Until 2026-12-10 the
Swift used `vDSP_vsma`, a fused multiply-add the portable C++ cannot match;
the plain loop moved the compressor output by -144.5 dB at MIX 0.6
(-150.5 dB at 0.9, exact at 0.5), which the 20-30 Hz high-passes of Tape,
Transformer and Valve amplify to about -80 dB (-78.2 dB at MIX 0.6 with
the three at defaults; measured in FX to C++ item 4,
`docs/plans/2026-12-10-fx-to-cpp-4-plan.md`). `PortableTanhTests.compressorNYMixFormula`
pins the formula on the C++ stage.

**Meter:** `gainReductionDb` is the block's peak reduction, read by the
DYNAMICS panel's GR meter (24 dB scale, 30 Hz).

| Parameter | UI range | Default | Description |
|---|---|---|---|
| comp_threshold | -40...0 dB | -12 | Threshold |
| comp_ratio | 1...20 | 4 | Ratio 1:N (engine clamps to >= 1) |
| comp_attack | 0.1...30 ms | 3 | Attack (engine clamps to >= 0.1) |
| comp_release | 0...1200 ms | 0 | Release; 0 = auto |
| comp_makeup | 0...20 dB | 0 | Makeup (engine clamps 0...24) |
| comp_mix | 0...1 | 1.0 | Parallel mix (knob shows %) |
| comp_bypass | 0/1 | 0 | The DYNAMICS button |

**DYNAMICS button:** bypasses the compressor only. While it is off the COMP
knobs and GR meter are hidden, and the LIM knobs (DRIVE, CEILING) and the
limiter's GR meter stay on screen (`DynamicsPanel.sections(bypassed:)`),
because the limiter keeps working.

`reset()` clears both envelopes and the meter.

**Non-finite input:** at the end of every block the stage checks both
envelopes; if one is not finite (a NaN or infinity on the input, or a NaN
ATTACK, RATIO or RELEASE param) it runs its own reset, so the next block
compresses from a clean envelope ("Non-finite input", below). The meter keeps
that block's peak. A NaN on the right channel alone never reaches the
detector and flushes nothing.

---

### 2. Tape (`TapeMachine`) -- hysteresis, head bump, wow and flutter, hiss

**Signal chain (per sample):**
1. Input high-pass, fixed 20 Hz.
2. Jiles-Atherton hysteresis on `H = input * tape_drive`.
3. Head bump peaking EQ.
4. Write into the wow/flutter delay line; read at a modulated offset.
5. Add pink noise (`tape_noise`).
6. Output high-pass, fixed 30 Hz.
7. Fixed makeup x1.70.
8. Linear safety clamp at +-0.98.
9. Dry/wet mix against the aligned dry (below).

**a) Hysteresis.** Simplified Jiles-Atherton with one magnetisation state per
channel:

```
dH    = H - H_prev
M_an  = langevin(H, a)                 // coth(H/a) - a/H; H/(3a) for |H| < 1e-5
delta = dH >= 0 ? 1 : -1
denom = k * delta - 0.02 * (M_an - M)  // alpha fixed at 0.02, not a knob
dM    = |denom| > 1e-6 ? (M_an - M) / denom * dH : 0
M    += clamp(dM, -0.1, 0.1)           // per-sample slew guard
```

`a` is `tape_sat_a` (thermal shape: wide is soft, narrow is hard), `k` is
`tape_sat_k` (coercivity, hysteresis width). The +-0.1 clamp on `dM` only
fires on transient discontinuities that would otherwise ring the head-bump
biquad as crackle. Attack and release saturate differently, which is what
separates it from a static waveshaper.

**b) Head bump.** `BiquadFilter.peak` at Q 1, gain `tape_head_bump` dB,
centre by speed (table below). Coefficients are rebuilt only when the gain or
speed changes, through `updateCoefficients(from:)`, which keeps the filter
state, so a knob move does not click.

**c) Wow and flutter.** A modulated read from a 0.5 s `CircularBuffer`
(`readLinear`), nominal delay `round(256 * sr / 44100)` samples (256 at
44.1 kHz, 279 at 48 kHz, 557 at 96 kHz, 1115 at 192 kHz: 5.8 ms at every
rate).

- Depth knobs are peak speed deviation (0.001 = 0.1%). A delay modulated by
  `A * sin(2 pi f t)` deviates pitch by `A * 2 pi f / sr`, so
  `A = depth * sr / (2 pi f)`, and the knob equals the measured pitch
  deviation at any speed or rate.
- Stability scaling: both depths are multiplied by 1.0 / 0.7 / 0.5 at
  7.5 / 15 / 30 ips (faster transports run steadier).
- Flutter is three sines at 1.00x / 1.83x / 2.71x the flutter rate (capstan,
  pinch roller, idler), weighted 0.55 / 0.28 / 0.17.
- Scrape flutter: white noise from an inline LCG (`rngState`, Knuth
  1664525 / 1013904223, high bits `>> 8`), one-pole lowpassed at 45 Hz,
  amplitude `0.2 * effFlutter * sr / (2 pi 45)`.
- Transient boost: a 2 ms / 120 ms envelope of the undelayed dry mono level
  multiplies the flutter and jitter sum by `1 + min(1, 2 * env)` (1 in
  silence, up to 2 on a loud hit). Built in, no knob.
- Headroom: the excursion and the nominal delay both scale with the sample
  rate, so the headroom is the same at every rate. Worst case at max wow and
  30 ips is `0.0040 * sr` samples of wow plus `0.0001 * sr` of flutter and
  jitter (about 176 + 4 samples at 44.1 kHz, 764 + 17 at 192 kHz), inside the
  nominal delay of `0.0058 * sr` (256 and 1115 samples); the longest read,
  `0.0099 * sr`, is far inside the 0.5 s line. The read offset clamp is
  defensive only. (Until clean-up B the nominal delay was 256 samples at
  every rate, so above WOW 0.0134 at 96 kHz and 0.0067 at 192 kHz the read
  offset sat on its floor and the wow flat-topped; `TapeWowRateTests`.)

**d) Noise.** A three-stage pink approximation (one-pole filtered white
sources with poles 0.99 / 0.96 / 0.85) fed by a second LCG (`pinkRngState`),
scaled by `tape_noise`. No `Float.random` on the audio thread (it can take
the `arc4random_buf` lock). Two instances from the same seed produce
bit-identical noise (`tapeNoiseIsDeterministic`). The noise goes through the
output high-pass and the makeup.

**Speed presets (`tape_speed`, the SPEED menu):**

| Value | Speed | Head bump | Wow rate | Flutter rate | Stability |
|---|---|---|---|---|---|
| 0 | 7.5 ips | 60 Hz | 1.0 Hz | 10 Hz | 1.0 |
| 1 | 15 ips | 120 Hz | 0.6 Hz | 12 Hz | 0.7 |
| 2 | 30 ips | 240 Hz | 0.4 Hz | 15 Hz | 0.5 |

There is no speed-dependent HF roll-off.

**Makeup (1.70) and the dry-path delay.** The wet path reads the delay line
`nominalDelay - 1` samples late (255 at 44.1 kHz: `nominalDelay` 256 in the
`CircularBuffer` read convention). The dry is delayed to match: `dryLineL/R`,
a `CircularBuffer` of `nominalDelay + 4` samples (260 at 44.1 kHz, sized at
create) written then read at offset `nominalDelay`, so MIX below 1 blends two
aligned copies instead of combing. The input envelope still reads the
undelayed dry. The mixed output is therefore 5.8 ms later than the input at
every rate (255 samples at 44.1 kHz, 1114 at 192 kHz); bypass is an
undelayed pass-through.

Tape is a level-dependent saturator: Jiles-Atherton loss depends on amplitude
and spectrum, so no single makeup is neutral at every level. The makeup is
calibrated for drum-program level. History of the constant:

- 1.735 was neutral in the quiet, linear region but left a solo kick
  -6.3 to -6.9 dB down.
- 2.0 armed the +-0.98 clamp on dense program (wet peaks about 0.98).
- 1.85 was chosen with the dry path still 255 samples ahead of the wet.
- 1.70 (current): aligning the dry made dry and wet add in phase (about
  +1.2 dB at MIX 0.85), so the makeup came down. Measured at defaults,
  `tape_noise` 0: multi-tone sine +1.06 dB; solo kick -4.33 dB (peak 0.8)
  and -4.81 dB (peak 0.7); broadband drums +1.57 / -0.21 / +2.19 dB at peaks
  0.75 / 0.7 / 0.6, all output peaks below 0.69.

The solo-kick shortfall is clip-limited (full compensation would need about
3.6, far above the clamp) and is expected, not a regression;
`tapeLevelNeutralProgram` pins the bands. The stage does not normalise; the
limiter and the final soft clip are the ceiling.

| Parameter | Range | Default | Description |
|---|---|---|---|
| tape_drive | 0.5...4 | 1.5 | Input level into the hysteresis (DRIVE) |
| tape_speed | 0...2 | 1 | 7.5 / 15 / 30 ips (SPEED menu) |
| tape_sat_a | 0.1...2 | 0.5 | JA thermal shape (SAT A, curved knob) |
| tape_sat_k | 0.1...5 | 1.2 | JA coercivity (SAT K, curved knob) |
| tape_head_bump | 0...8 dB | 3.0 | Head bump gain (HEAD) |
| tape_wow | 0...0.02 | 0.003 | Wow, peak speed deviation (WOW) |
| tape_flutter | 0...0.01 | 0.001 | Flutter, peak speed deviation (FLUT) |
| tape_noise | 0...0.05 | 0.004 | Pink noise level (NOISE) |
| tape_mix | 0...1 | 0.85 | Dry/wet (MIX) |
| tape_bypass | 0/1 | 1 | The TAPE pill |

The input and output high-pass, head-bump Q and the JA alpha are fixed.

`reset()` clears magnetisation, LFO phases, jitter, input envelope, both
delay lines and both dry lines, all biquads and the pink state, re-seeds both
LCGs to their initial values (so every re-enable produces the same noise),
and marks the head-bump coefficients stale.

**Non-finite input:** at the end of every block the stage checks the input
high-pass, the magnetisation and its previous field, the input envelope, the
head bump and the output high-pass, on both channels; if one is not finite
it runs its own reset ("Non-finite input", below), which also empties the
wow ring and the dry lines.

---

### 3. Transformer (`TransformerSaturation`, the SAT pill) -- core flux model

**Technique:** core flux is the integral of the input voltage, so bass builds
more flux per cycle than treble at the same peak level: the transformer
colours the low end first and leaves the top clean.

**Signal chain (per sample):**
1. `hp(x * xform_drive)`: drive, then the input high-pass at `xform_hp`
   (absolute Hz on every core).
2. Integrate: `flux += hp * dt`.
3. Pre-scale by `fluxScale` 150 (maps typical flux, about 0.001-0.01, into the
   polynomial's working zone) and soft-ceil.
4. Symmetric B-H curve plus the AC-coupled even term, then divide by 150.
5. Differentiate back to voltage: `out = (flux - fluxPrev) * sr`.
6. Flux leak: `flux *= 1 - xform_flux_leak`.
7. Self-resonance sheen.
8. Drive makeup and headroom guard.
9. Dry/wet mix.

```
xs    = fluxSoftCeil(flux * 150)                  // identity |x| <= 0.8, tanh to 1.2
msq  += (xs*xs - msq) * coeff(50 ms)              // slow mean of x^2
even  = asym * sat * (xs*xs - msq)                // 2nd-harmonic source
flux  = (xs * (1 - sat*xs^2 * (1 - sat*xs^2 * 0.333)) + even) / 150
```

- **Harmonics.** The B-H polynomial is odd, so it makes odd harmonics only.
  The 2nd harmonic comes from the even term, with
  `asym = 0.15 * coreAsym * xform_harmonic` and
  `sat = clamp(xform_sat * satMul, 0, 1)`. Subtracting the 50 ms mean of x^2
  keeps the even term AC-coupled; without it the term ratchets a DC offset
  into the core (measured -9.1 dB of fundamental). Measured at 200 Hz, amp
  0.5, drive 1.8, sat 0.5, Neve: H2/H1 = -111 dB at HARM 0, 6.9% at 0.5,
  13.5% at 1, with `|mean(out)| < 1e-3` (`harmGeneratesSecondHarmonic`).
- **Soft ceiling.** `sign(x) * (0.8 + 0.4 * tanh((|x| - 0.8) / 0.4))` above
  0.8, identity below: C1-continuous and asymptotic to 1.2, which keeps the
  iterated map inside its stable basin. The old hard clamp clamped 46% of
  samples at sat 0 / drive 4 / 40 Hz and threw off-harmonic junk (maxDelta
  0.847, -43 dB at 5-10 kHz). Sustained 40 Hz at amp 0.95 with every knob at
  maximum on Vintage stays finite (`sustainedBassStableAtExtremes`).
- **RESO.** A bandpass (`BiquadFilter.bandpass`, 6 kHz bandwidth) at the
  core's resonance frequency runs every sample on the wet signal; its output
  is added at `xform_resonance * 3`, gated by a 10 ms / 200 ms envelope of the
  dry input through a smooth ramp (`clamp((env - 0.2) * 5, 0, 1)`: closed
  below 0.2, open above 0.4). The old per-sample `|out| > 0.3` gate made AM
  sidebands at -47.6 dB; the envelope gate measures below -90 dB.
- **Drive makeup.** The wet is divided by `drive * 2.0`, passed through
  `2.5 * tanh(x / 2.5)` and multiplied by 2.0 (output trim 1.0), so DRIVE
  changes character, not level: the span over drive 0.5...4 went from
  17.6 dB to under 1 dB.
- **Not oversampled.** The integrate, saturate and differentiate loop is a
  per-sample feedback path; the oversampler's 31-sample group delay inside it
  would shift the in-band harmonic profile. It needs none: the integrator
  divides by 2 pi f, so high notes barely reach the saturator. Measured
  2026-12-14, a 5 kHz sine at 48 kHz leaves alias bins at -117 to -122 dB at
  every DRIVE, and 100-2930 Hz tones show only the float noise floor. ADAA on
  the polynomial was specced and dropped: it moved default-drive harmonics by
  up to 22 dB (`docs/plans/2026-12-12-transformer-adaa-design.md`).

**Core presets (`xform_core`, the CORE menu):**

| Value | Core | satMul | Resonance | coreAsym | Character |
|---|---|---|---|---|---|
| 0 | Neve | 1.0 | 9000 Hz | 1.0 | Warm, generous 2nd |
| 1 | API | 0.7 | 12000 Hz | 0.5 | Punchy, cleaner, airier |
| 2 | Vintage | 1.4 | 7000 Hz | 1.4 | Most colour, strongest 2nd |
| 3 | Custom | 1.0 | 10000 Hz | 0.8 | Neutral, knobs act absolutely |

Cores differ in saturation depth, resonance and asymmetry; the HP knob is
absolute on all of them. HP and bandpass coefficient changes go through
`updateCoefficients(from:)`, so knob moves and core switches do not click.

| Parameter | Range | Default | Description |
|---|---|---|---|
| xform_drive | 0.5...4 | 1.8 | Input drive (DRIVE; character, not level) |
| xform_core | 0...3 | 0 | Core preset (CORE menu) |
| xform_sat | 0...1 | 0.4 | B-H nonlinearity depth (AMOUNT) |
| xform_hp | 10...120 Hz | 30 | Input high-pass (HP) |
| xform_resonance | 0...0.3 | 0.05 | Self-resonance sheen (RESO) |
| xform_harmonic | 0...1 | 0.3 | 2nd-harmonic amount (HARM) |
| xform_flux_leak | 0...0.05 | 0.001 | Flux bleed; high values thin the bass (LEAK) |
| xform_mix | 0...1 | 0.7 | Dry/wet (MIX) |
| xform_bypass | 0/1 | 1 | The SAT pill |

`reset()` clears flux, flux history, the x^2 mean, both RESO envelopes, the
HP and bandpass states, and marks the coefficients stale.

**Non-finite input:** at the end of every block the stage checks the input
high-pass, the flux, its previous value, the x^2 mean, the RESO envelopes and
the bandpass, on both channels; if one is not finite it runs its own reset
("Non-finite input", below).

---

### 4. Valve (`ValveAmplifier`) -- push-pull triode and plate sag

**Signal chain (per sample):**
1. Input high-pass, fixed 20 Hz (coupling capacitor).
2. At 4x oversampling (`Oversampler4x`, `Oversampler.h`): triode curve with
   unity small-signal gain, wet makeup x(1/0.7), headroom `2 * tanh(x / 2)`.
3. Plate sag gain reduction.
4. EVEN trim: `out += even * out^2` (skipped below 0.01).
5. Output high-pass, fixed 30 Hz (removes the EVEN DC).
6. Output trim `valve_out_gain`.
7. Safety clamp at +-0.98.
8. Dry/wet mix against the delay-compensated dry.

**Triode curve.** A push-pull class A pair, each half a 3/2-power law from a
positive quiescent point:

```swift
pos = max(v + qp, 0); neg = max(qn - v, 0)
out = (pos * sqrt(pos) - neg * sqrt(neg) - g0) * norm
```

- `v = x * drive * (mu / 100)^0.25` (the mu taper runs 0.67 for 12AU7 to
  1.19 for EF86, so a hotter tube reaches its knee earlier).
- `q = 2^((valve_bias - 0.5) * 5)`: bias 0.3...0.8 maps to q 0.5...2.83, 1.0
  at the default. THD is monotonic over the knob: 4.7% at 0.3, 3.0% at 0.5,
  0.8% at 0.8, so the tooltip "0.5 = class A, lower = more saturation" holds.
- Mismatch: `qp = q * (1 + asym)`, `qn = q * (1 - asym)`. This is the 2nd
  harmonic source; at 12AX7 defaults H2/H1 = 0.027 and H3/H1 = 0.013.
- `g0` is the curve value at 0, so silence is exactly zero and the sag
  detector does not pre-charge.
- `norm = 1 / (drive_eff * 1.5 * (sqrt(qp) + sqrt(qn)))` divides out the slope
  at 0: low-level wet gain is unity, so DRIVE, BIAS and TUBE change
  character, not level (normalise before saturation).

**Headroom.** `2 * tanh(x / 2)` is within 0.1 dB below |x| of about 0.37 and
compresses above, so the stage compresses with level: wet gain falls from
+3.1 dB at amp 0.05 (the 1/0.7 makeup) to +2.2 dB at 0.6 and +1.8 dB at 0.8.
The old curve expanded by up to +16.6 dB.

**Plate sag.** A 0.5 ms follower on the curve output feeds a sag state with
`valve_sag_atk` / `valve_sag_rel` times; gain is `1 / (1 + 3 * sagAmt^2 * sag)`.
The squared taper keeps the defaults level-neutral (sag -0.6 dB at amp 0.4)
while maximum sag still gives at least 2.5 dB of reduction (`valveSagAudible`)
and at least a 1.5x attack bloom (`sagBloomsOnAttack`).

**EVEN.** `even * out^2` adds a 2nd harmonic at about `even * |out| / 2`
relative to the fundamental (about -13 dB at maximum on 0.4-level program).
It runs before the output high-pass, which removes its DC (after the HP it
left +0.149 of standing DC).

**Level.** At defaults, enable against bypass reads -0.3 dB at amp 0.1 and
-1.0 dB at amp 0.4 (`levelNeutralAtDefaults`, +-1.5 dB budget); the residual
at 0.4 is genuine curve and sag compression.

**Tube presets (`valve_tube`, the TUBE menu):**

| Value | Tube | mu | asym | Character |
|---|---|---|---|---|
| 0 | 12AX7 | 100 | 0.45 | Studio standard, clear 2nd |
| 1 | 12AU7 | 20 | 0.30 | Low gain, most headroom, cleanest |
| 2 | EF86 | 200 | 0.35 | High gain, saturates first |
| 3 | 6SL7 | 70 | 0.55 | Vintage, loosest matching, most 2nd |
| 4 | Custom | 100 | 0.20 | 12AX7 gain with tight matching |

Custom is a fixed tight-matched 12AX7, not a free mu knob. The TUBE menu sits
after DRIVE in the VALVE section (`ValveSection.tubeOptions`, in the order of
the engine table) and is saved with the preset.

**4x oversampling.** Only the memoryless span (curve, makeup, headroom tanh)
is oversampled; the high-passes, sag and EVEN stay at base rate, so their
state and the in-band profile are unchanged. 4x, not 2x: a near-Nyquist tone
drives harmonics above the 2x clean band (a steep tanh at 12 kHz measured
-10.8 dB without oversampling, -23.4 dB at 2x, -42.3 dB at 4x). On the valve
at 12 kHz and high drive, the worst non-harmonic fold went from -39.2 dB to
-55.2 dB; the test threshold is -50 dB.

**Dry-path delay compensation.** The oversampler delays the wet by
`Oversampler4x::kGroupDelaySamples` (31). The dry goes through a
31-sample ring buffer (`dryLineL/R`) so dry and wet line up at the mix.
Without it, at the default mix 0.6, the blend combed: -4.95 dB at 1 kHz and
a -16 dB notch near 5 kHz. The ring length is `kGroupDelaySamples` by
construction (`kDryDelay` in `MasterValve.cpp`; the Swift test that checked
it, `valveGroupDelayMatchesHardcode`, went with the Swift stage). The valve's output is therefore 31 samples
later than its input while it is on.

| Parameter | Range | Default | Description |
|---|---|---|---|
| valve_drive | 0.5...6 | 2.0 | Grid drive (DRIVE) |
| valve_tube | 0...4 | 0 | Tube preset (TUBE menu) |
| valve_bias | 0.3...0.8 | 0.5 | Operating point (BIAS) |
| valve_sag_amt | 0...1 | 0.3 | Sag depth, squared taper (SAG) |
| valve_sag_atk | 1...50 ms | 10 | Sag charge time (SAG ATK) |
| valve_sag_rel | 50...1000 ms | 250 | Sag recovery (SAG REL) |
| valve_even | 0...1 | 0 | Even-harmonic trim (EVEN) |
| valve_out_gain | 0.1...2 | 0.7 | Output trim (OUT) |
| valve_mix | 0...1 | 0.6 | Dry/wet (MIX) |
| valve_bypass | 0/1 | 1 | The VALVE pill |

`reset()` clears both high-passes, both oversamplers, the sag envelopes and
states, and the dry ring buffers and their position.

**Non-finite input:** at the end of every block the stage checks the input
and output high-passes and the sag envelopes and states, on both channels;
if one is not finite it runs its own reset ("Non-finite input", below),
which also empties the oversampler rings and the dry ring.

---

### 5. Console Bus (`ConsoleBusAccumulation`) -- analog summing glue

Models the sum of many small console-channel effects that together give the
"glued" sound.

**Signal chain (per sample):**
1. Slew limiter with a soft knee (skipped at SLEW 1.0).
2. Low-end density: `y = x + c * lp120(y_prev)`.
3. Summing saturation: `(tanh(k*g*x + b) - tanh(b)) * satNormInv`.
4. AIR high shelf.
5. Output guard `4.5 * tanh(x / 4.5)`.
6. 5 Hz DC blocker.
7. Dry/wet mix.

- **Slew.** `maxDelta = 0.009 / (1 - slew) * 32 / channels` FS per sample
  (0.30 at the 0.97 default and 32 channels, 0.06 at 0.85; more channels give
  a smaller delta). Deltas below `0.6 * maxDelta` pass bit-exactly; above, a
  tanh ramp approaches `maxDelta` without a corner. Diff against SLEW 1.0 on a
  bright probe: -125 dB at 0.99, -20 dB at 0.97, -8.4 dB at 0.85
  (`slewEngagesOnBrightMaterial`). At 1.0 the stage is bit-transparent
  (`slewTransparentAtMax`). 0.9999 is not: its knee is never reached, but
  the rounding of `prev + (x - prev)` leaves -114.3 dB against 1.0
  (`consoleSlewKnee`).
- **Density.** `c = density * 10 * channels / 32`, fed back through a 120 Hz
  one-pole of the stage's own output. Loop gain is at most `c` (0.40 at the
  worst case), so it is stable. Lift at 60 Hz: +0.31 dB at the default,
  +1.42 dB at maximum and 32 channels (-0.01 dB at 1 kHz), +3.04 dB at maximum
  and 64 channels (`densityLiftsLowEnd`).
- **Saturation.** `k` 0.28, `g = 1 + 5 * (drive - 1)` (knob 1.0...1.3 maps to
  1.0...2.5), `b = 1.1 * asym`,
  `satNormInv = 1 / (k * g * (1 - tanh(b)^2))`: unity small-signal gain at any
  DRIVE. THD 1.03% at drive 1.0, 1.44% at the 1.06 default, 3.94% at 1.3
  (`cleanAtMinimumDrive`, `driveRangeHasSpan`).
- **ASYM.** The bias `b` makes the 2nd harmonic level-dependent: at ASYM 0.3,
  H2/H1 is 5.3% at full scale, 0.06% at amp 0.01 and 3.9% at amp 0.7
  (`asymVanishesAtLowLevel`).
- **AIR.** `BiquadFilter.highShelf`, Q 0.707, coefficients swapped with
  `updateCoefficients(from:)`, so a knob drag does not click
  (`airKnobChangeNoClick`).
- **Guard and DC blocker.** The guard is transparent at master levels and
  rounds an everything-maxed peak (1.48) smoothly; the limiter downstream is
  the real ceiling. The DC blocker (`R = 1 - 2 pi 5 / sr`) runs after the
  guard, because the asymmetry re-rectifies in the guard's tanh: `|mean|` is
  about 1e-6 after it (`asymAddsNoDC`).

| Parameter | Range | Default | Description |
|---|---|---|---|
| bus_slew | 0.85...1 | 0.97 | Slew knob; 1.0 = transparent (SLEW) |
| bus_channels | 8...64 | 32 | Simulated channels; scales slew and density (CH) |
| bus_drive | 1...1.3 | 1.06 | Summing saturation (DRIVE) |
| bus_asym | 0...0.3 | 0.08 | Level-dependent 2nd harmonic (ASYM) |
| bus_density | 0...0.02 | 0.005 | 120 Hz feedback (DENS) |
| bus_air_freq | 8000...20000 Hz | 14000 | AIR shelf frequency (AIR FQ) |
| bus_air_gain | -3...6 dB | 1.5 | AIR shelf gain (AIR DB) |
| bus_mix | 0...1 | 1.0 | Dry/wet (MIX) |
| bus_bypass | 0/1 | 1 | The BUS pill |

`reset()` clears the slew, density and DC-blocker states and the shelf
biquads, and marks the shelf coefficients stale.

**Non-finite input:** at the end of every block the stage checks the slew,
density and DC-blocker states and the shelf, on both channels; if one is not
finite it runs its own reset ("Non-finite input", below). A NaN gets there
through the slew limiter. An infinity is absorbed by the slew's soft knee
while SLEW is below 1, so no state holds it and nothing is flushed.

---

### 6. Limiter (`BusLimiter`) -- brickwall safety ceiling

**Per sample:**

```
currentCeilingDb, currentDriveDb  -> 5 ms one-pole toward their targets
driven    = x * drive
sidechain = max(|drivenL|, |drivenR|), Inf/NaN -> 8.0 (+18 dBFS), capped at 8.0
envelope  -> one-pole, attack 0.1 ms, release 50 ms
gain      -> soft knee, 3 dB wide, around the ceiling
out       = clamp(driven * gain, -ceilingLinear, ceilingLinear)
```

The envelope does the musical work; the final clamp catches the few samples
of attack lag (under 0.14 ms), which makes the ceiling a hard guarantee.
Without it a +12 dB drive spike measured an output of 1.99. The sidechain
guard lets the envelope recover within about 150 ms after a non-finite sample
instead of staying NaN (`BusLimiterSafetyTests`). Linear ceiling and drive
are recomputed only while the smoothed dB values move.

**Always on.** `bypassParamKey` is nil: DYNAMICS does not bypass it, and its
DRIVE / CEILING knobs and GR meter (12 dB scale) stay visible with DYNAMICS
off.

**Ceiling seeding.** Until the user moves CEILING, the limiter takes the
safety-clip preference (`Preferences.safetyClipCeiling`, default -0.3);
`DynamicsUIState.panelParams` leaves `lim_ceiling` out of pushes until then,
so a compressor move does not cache the preference as a patch setting.

**Inter-sample peaks.** The ceiling bounds sample values. At 0 dBFS,
reconstruction can overshoot by a few tenths of a dB on bright material; a
ceiling of -0.3 to -1.0 dBFS avoids it. (The final soft clip also lowers
peaks, see Signal flow.)

| Parameter | Range | Default | Description |
|---|---|---|---|
| lim_drive | 0...12 dB | 0 | Input drive (DRIVE) |
| lim_ceiling | -3...0 dB | -0.3 | Ceiling, smoothed over 5 ms (CEILING) |

`reset()` zeroes the envelope and meter and snaps the smoothed ceiling and
drive to their targets (a zero would ramp up from silence). The chain never
calls it in practice: there is no bypass edge, and each transport start
installs a fresh limiter.

---

## Shared Architecture Notes

### Lock-free hand-off (`MasterBusChain`)

The chain state is one `Config` (effects array, merged params, per-stage
bypass and reset counts, chain count, the chain's C++ unit and the C
struct `GDSPMasterConfig` the C++ bus adopts) handed from the UI thread to
the audio thread through a `TripleBuffer`. The UI thread is the single
writer: `setDynamicsParams` / `setAnalogParams` merge the pushed keys into
their caches (`lastDynamicsParams` / `lastAnalogParams`) and publish one
edit. Every publish rebuilds `GDSPMasterConfig` on the writer: the params
as a flat `GDSPMasterParams` (one `double` per key of `MasterParams.keys`
plus a presence mask, so a stage applies only the keys present: the
keep-current-on-missing rule), the bypass flags and reset counts.

**The unit.** Replacing the effects (`effects` set, `install(from:)` at a
rebuild) builds a new `MasterChainUnit` off the audio thread: a Swift class
owning one `GDSPMasterUnit` (`gdsp_master_unit_create`, the stages in chain
order, dispatched on their stage type, all storage allocated and touched at
create, the rate fixed at create: the FX units' shared rule, `clampRate` in
`DSPCore.h`, <= 0 is 44100 and above 192 kHz clamps to 192 kHz; the app
creates it at `Const.sampleRate`, 44100). The unit rides in the config slot and is
carried forward by every edit of the same chain, so the `TripleBuffer`
release rule frees it on the writer's thread; the audio thread never frees
one.

**Adoption.** At the start of `processPass4` (and `process`) the audio
thread adopts the newest config: one persistent `GDSPMasterBus` per chain
(`gdsp_master_bus_adopt`, ported line for line from the former Swift
`applyAdopted`) holds the applied chain count, reset counts and bypass
flags, and borrows the slot's unit. On a new chain it copies the reset
counts and resets nothing (the unit is fresh); otherwise it applies the
params to every stage, sets each stage's bypass, and resets any stage whose
reset count moved. Then the non-bypassed stages run in order. The
`MasterStage` descriptors stay in the config (name, bypass key, defaults,
the UI); the audio side writes only their `bypass`. No allocation, free or lock happens on the audio thread. After
adoption, a stage's `bypass` and params belong to the audio thread; change
them only through the chain (a DEBUG assert catches a direct write). At
most 8 stages (`maxStages`, `GDSP_MASTER_MAX_STAGES`). A stage type with no
C++ port (test doubles) is a NONE stage that passes audio through.

On every transport start (`prepareTransport`), `rebuildMasterChain` builds
fresh stage descriptors from the caches and installs them under a new chain
count (and a new C++ unit), so every start begins from clean state. Analog
stages with no cached bypass key take `defaultBypassed`. The meters
(`gainReductionDb`, `limiterGainReductionDb`) read the first Compressor or
Limiter stage of the writer's latest unit (a relaxed atomic each stage
stores once per block), so just after
a rebuild they can show 0 dB for one callback.

### Bypass and reset on un-bypass

A `*_bypass` key above 0.5 bypasses its stage: the chain skips it, and each
stage's `process` also returns early. A bypassed-to-active edge bumps that
stage's reset count (`Config.setBypass(_:at:resetOnEnable:)`), and the C++
bus resets the stage when it adopts the config, even if it skipped the
intermediate bypassed one. So a re-enabled stage starts from silence: no
frozen envelope, flux, sag or delay-line content from an earlier loud
passage. A plain param push or an active-to-active push never resets. A
freshly built chain (cold start) does not reset; it is already clean.

The master **BYPASS** in MASTER view bypasses only the master FILTER, CRUSH
and STUTTER; the dynamics and analog stages keep running. FX bypass is not
saved.

### Persistence (`GroovyPreset.masterBus`)

`MasterBusPreset { dynamics, analog }` (both `[String: Double]`) is saved in
`.groovy` presets and the session. `persistedMasterBus()` stores the full
effective panel state (`DynamicsUIState` / `MasterAnalogUIState`), so a file
does not depend on the defaults of the build that reads it; `lim_ceiling` is
stored only when the user set it, so a listener's own safety ceiling holds.
On load, `applyMasterBus` sanitises both dicts (known keys only, finite,
clamped to the UI ranges in `MasterBusPreset.dynamicsRanges` /
`analogRanges`, menus and bypass flags rounded), replaces both caches, and
pushes through the normal setters. A file without `masterBus` (saved before
2026-10-28) loads the default master bus. `masterBusLoadGeneration` tells
open panels to re-read the caches, so a knob move after a load does not push
the previous pattern's values. `MasterBusPersistenceTests` covers this.

### Export

Exports render through the live pipeline with their own chain
(`makeExportSnapshot`, built by `makeMasterBusChain`, with its own C++ unit
and bus, and adopted before the render), so an export never touches the
live bus. Pass 4 is the
same `gdsp_master_process` call. A dry export (BYPASS FX) uses an empty
chain: no compressor, colour stages or limiter, only the final soft clip. A
stem export soft clips each stem with `gdsp_soft_clip` on the recorded copy
(it still runs pass 4 and discards it, as the Swift pass 4 did). Master
volume is not part of the render.

### Soft clip

`portableTanh(x) * 0.98` per sample, self-written and portable (no Apple
routine, no libm), in C++ (`gdsp::portableTanh`, `gdsp_soft_clip`,
`PortableTanh.h`; tests call `gdsp_portable_tanh`), cephes style: `|x| < 0.625` an odd polynomial;
`0.625 <= |x| < 9` `1 - 2 / (e + 1)` with `e = portableExp(2|x|)` (cephes
`expf`, `2^n` built from the exponent bits), sign restored; `|x| >= 9` +-1;
NaN in, the same NaN out; -0 stays -0. Every constant is a bit pattern.
Accuracy: within 1.27 ulp of double `tanh` (`vvtanhf`, used before
2026-12-10, is 2.70 ulp); it differs from `vvtanhf` by at most -138.5 dB.
The loops are vectorised (branch-free selects) and equal the scalar bit for
bit; a golden table pins the values (`PortableTanhTests`), and the
`release-tanh` fixtures pin the release build bit for bit
(`ReleaseFidelityTests.portableTanhRelease`). The Swift `PortableTanh`, once
written identically, was deleted in post-migration clean-up A.

### DSP primitives used

The former Swift stages used these primitives; the C++ stages use their
ports, named in the paragraph below.

| Primitive (Swift name) | Used by |
|---|---|
| `BiquadFilter.highpass`, `.updateCoefficients(from:)` | Tape, Transformer, Valve |
| `BiquadFilter.peak(freq:gain_dB:q:sampleRate:)` | Tape head bump |
| `BiquadFilter.bandpass(center:bandwidth:sampleRate:)` | Transformer RESO |
| `BiquadFilter.highShelf(freq:gain_dB:q:sampleRate:)` | Console AIR |
| `CircularBuffer` (`write`, `read(offset:)`, `readLinear(offset:)`) | Tape |
| `EnvelopeFollower`, `envCoeff(timeMs:sampleRate:)` | Transformer, Valve |
| `WaveshaperOversampler4x` (two cascaded 43-tap halfband 2x stages) | Valve |

The C++ ports use `gdsp::SwiftBiquad` (`SwiftBiquad.h`: the Swift
`BiquadFilter`'s factories and arithmetic, with the portable sin / cos of
`PortableMath.h`), the oversampler in
`Oversampler.h` (the 43 taps as a table of the Swift-computed bit
patterns, no libm; pinned by `gdsp_master_os_taps` and the 4x cascade
tests), and their own ports of the circular buffer and the envelope
followers (`envCoeff` in `Master.h`, `EnvelopeFollower` in
`MasterTransformer.cpp`).

**Portable math (post-migration clean-up B).** The stages no longer depend
on Darwin's libm where it rewrote calls or ran per sample: every tanh in
Tape (the Langevin function), Transformer (flux knee, guard), Valve (the
oversampled headroom curve) and Console (slew knee, saturation and its
per-block `tanh(bias)`, guard) is the soft clip's portable tanh
(`PortableTanh.h`), called as `portableTanhScalar` (`PortableMath.h`: the
same expressions branched instead of selected, the same bits, cheaper for
one value at a time), except in Valve, which shapes the eight 4x points of
a frame (four per channel) in one loop with the branch-free `portableTanh`
so the curve vectorises (`Oversampler4x::up4` / `down4`: the oversampler
in two halves, the same bits as point by point); the biquad factories take `portableSin` / `portableCos`
and Valve's bias curve `portableExp2` (`PortableMath.h`: float in and out,
double arithmetic inside, no libm, every constant a bit pattern, within
half an ulp of the true value; `PortableMathTests`). The sound moved by
last bits only, but the stages amplify a last bit: sample for sample the
renders moved by up to -46 dB (Tape alone) and -27 dB (a hot chain), with
levels unchanged within 0.03 dB (measured in
`docs/plans/2026-12-13-post-migration-cleanup-b-plan.md`, As built). The
rest of the master path followed in the same clean-up: Tape's four
per-sample wow / flutter sins (`portableSinScalar`, the branched form of
`portableSin`, the same bits), the Compressor's and Limiter's per-sample
dB conversions (`portableLog10`, `portableExp10`), the peak and shelf
`10^x` of the biquad factories, and every coefficient `exp`
(`portableExpWide`: `envCoeff`, the Compressor's and Limiter's time
constants, Tape's and Console's one-poles). The Compressor and Limiter
alone moved by -110 dB or less; behind them Tape and the hot chain again
moved sample for sample as above. The last libm call in the master
stages, Valve's per-block tube scale `pow(mu / 100, 0.25)`, became
`portablePow` in the portable libm follow-up (Task 5), so the master stages
call no libm but `sqrt`, which IEEE defines exactly.

### Non-finite input

A NaN or infinity on the input used to stay in a stage's recursive state
(an envelope, a filter, the flux) until the stage was reset: the Compressor
stopped compressing, Tape and Valve played on changed, the Transformer and
the Console put out NaN from then on. Now the Compressor, Tape, Transformer,
Valve and Console check their recursive states at the end of every process
call (a handful of `isfinite` per block, nothing per sample; `allFinite` and
`biquadFinite` in `Master.h`) and run their own reset when one is not finite,
the same function a chain reset runs, so params, seeds and coefficients are
as after a reset. The block that holds the bad sample may be bad from that
sample on; the next block starts from a reset stage and is bit identical to
a render that reset the stage there. A bad sample no state holds triggers
nothing. The Limiter needs no flush: its sidechain guard and brickwall clamp
handle it (section 6). Proof: `MasterNaNRecoveryTests`.

### Audio-thread rules

Everything a C++ stage needs is allocated and touched in
`gdsp_master_unit_create` (Tape's delay lines on the heap in the unit,
oversampler rings, scratch), off the audio thread; the per-chain
`GDSPMasterBus` holds only a unit pointer and small adoption arrays. Every
audio-thread function is `GDSP_NONBLOCKING`. Noise comes from inline LCGs,
never `Float.random`. `AudioThreadSafetyTests` covers the render path from
the first block of a fresh engine, including chain rebuilds, bypass and
reset flurries and stem exports.
