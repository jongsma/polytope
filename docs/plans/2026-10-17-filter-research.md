# Track Filter Research

Date: 2026-10-17
Status: research, not approved

Question: beta feedback (confirmed by the developer by ear) says "the filter
doesn't sound great". What does a filter model need to sound warm and deep, and
what should Polytope build to replace the per-track and master FILTER?

Scope: research only. Nothing in the source tree was changed. A scratch C++
microbenchmark was run outside the repo to put numbers on CPU cost (section 3.5).

## 0. Summary

The current filter is a textbook RBJ biquad run through `vDSP_biquad`, with
coefficients recomputed once per 512-frame block when an LFO moves it, no
nonlinearity anywhere, a resonance knob that is a raw linear Q of 0.5...20
with no gain compensation, and a quadratic cutoff knob curve. The modulated
path also allocates on the audio thread. Section 1 ranks the problems.

The literature and the open-source filters people rate highly agree on what
is missing: (1) a topology-preserving (TPT / zero-delay-feedback) structure
whose state means something physical, so cutoff and resonance can move per
sample without transients; (2) a saturating nonlinearity inside the resonant
loop, so resonance compresses, self-oscillation settles to a stable amplitude,
and drive changes character rather than level; (3) a resonance law that does
not throw away bass; (4) an exponential cutoff law.

Recommendation (section 4): build a C++ `TrackFilter` in `GroovyDSP` as a
family of zero-delay-feedback models with per-sample parameter ramps, starting
with a nonlinear OTA-style state-variable filter (which reproduces today's
LP/HP/BP responses exactly at drive 0, so old presets sound the same minus the
artefacts) and adding a 2x-oversampled transistor ladder in the second stage.
Measured scalar cost on this machine is 0.5% of the 512-frame budget for all
14 channels with the SVF and about 4-5% with the ladder, well inside the
headroom reported in `TODO.md`.

## 1. Diagnosis of the current filter

Ranked by estimated contribution to "doesn't sound great". Line numbers refer
to the branch `docs/todo-export-lfo` at commit `35ef361`.

| # | Problem | Where | Audible as |
|---|---------|-------|------------|
| 1 | No nonlinearity anywhere: the filter is linear, so resonance is a bare +Q peak, self-oscillation is impossible, drive does not exist, and the loud resonant peak only ever hits the master `tanh` soft clip (`SequencerCallback.swift:329-332`) | `FXState.swift:100-107`, `DSPFilters.swift:238-245` | thin, "digital", harsh at high RES |
| 2 | Resonance is a raw linear Q 0.5...20 with no gain compensation; RBJ peak gain is about Q, so RES at 20 is a +26 dB peak and the default 2.0 already adds +6 dB | `ModTarget.swift:221`, `TrackFXUIState.swift:12,388`, `DSPFilters.swift:163` | levels jump during sweeps, most of the knob is unusable |
| 3 | Block-rate coefficient updates: an LFO moves the cutoff once per 512-frame block (86 Hz). A 4 Hz sine sweep gets ~21 steps per cycle, S&H and square shapes land as hard steps. Direct-form biquads carry state that is not physical, so a coefficient jump at high Q rings or clicks | `FXState.swift:190-205`, `SequencerCallback.swift:167-169,274-281` | zipper / stepping on sweeps, clicks on S&H |
| 4 | Audio-thread allocation on every modulated block: `recalculateFilter` calls `updateLowpass/Highpass/Bandpass`, each of which `vDSP_biquad_DestroySetup` + `vDSP_biquad_CreateSetup` (malloc/free) per channel | `FXState.swift:199`, `DSPFilters.swift:198-199,210-211,223-224` | dropouts under load; violates the lock-free rule in `CLAUDE.md` |
| 5 | Lazy creation on the audio thread: if `filterL == nil` the callback allocates two class instances and a vDSP setup | `FXState.swift:102-104`; `SequencerEngine.swift:401-403` sets them to nil on a type change | same, plus a state reset click when switching LP/HP/BP |
| 6 | Modulated coefficients stick: recalculation only runs while an offset is non-zero (`m[.filterFreq] != 0`), and the callback passes `nil` once `hasAnyOffset` is false. When an LFO is disabled or unbound the filter keeps the last modulated cutoff until a knob is touched (code reading; not yet reproduced with a test) | `FXState.swift:192`, `SequencerCallback.swift:275-281` | filter "stuck" after turning an LFO off |
| 7 | Quadratic cutoff law: `ModKnob(20...20000, curve: 2)` gives `20 + n^2 * 19980`, so the knob midpoint is 5 kHz and the top half of the travel covers 5...20 kHz where an LP does little to drums. A sine LFO in knob space sweeps lopsidedly in pitch | `ModTarget.swift:220`, `ParamCurve.swift:25-29`, `FXControls.swift:112-138` | hard to dial in; sweeps rush the high end |
| 8 | Cutoff clamp at 0.49 fs with a bilinear design: resonant peaks near Nyquist are cramped (narrower, steeper) and the LP never quite opens fully at 20 kHz / 44.1 kHz | `DSPFilters.swift:162,191`, `Constants.swift:45` | dull top end at full open |
| 9 | Float coefficients near z = 1: coefficients are computed in Float then widened (`DSPFilters.swift:196-197`) and `vDSP_biquad` runs single precision; at 20 Hz HP the repo already measured float direct-form noise at -60 dB and moved the engines' HP to double (`DSPCore.h` `HighpassD` comment) | `DSPFilters.swift:190-200` | noise / limit cycles at very low cutoffs with high Q |
| 10 | BP is the RBJ constant-0 dB-peak form with `bandwidth = cutoff / q` clamped to 10 Hz, so at low Q it is a very wide, quiet band and at high Q a narrow one; there is no notch or peak mode | `FXState.swift:48,60`, `DSPFilters.swift:181-183` | BP sounds "thin" at the default Q |
| 11 | Export runs the filter statically on the whole render with no modulation (`AudioExporter.swift:137-139,159-160`), already noted in `TODO.md:129` | | exported sweeps come out static |
| 12 | Stereo: two identical independent instances. Fine for a linear filter, but any nonlinear model must keep L/R identical unless a spread is intended | `FXState.swift:10-11` | n/a today |
| 13 | Denormals: no FTZ handling anywhere. Apple silicon handles subnormals at full speed, so this is only a concern for an Intel build | `Sources/` (none) | n/a on arm64 |

Not a sound problem but relevant: the UI thread writes `trackFX[index]` while
the audio thread reads it (`SequencerEngine.swift:398-423`), the accepted
torn-read posture (`TODO.md:188`). A C++ setup published through the existing
seqlock pattern (`VoicePool.h` `TrackSlot`) would remove it for the filter.

What is already right and should be kept: block processing, explicit delay
state so coefficient changes do not reset the filter, the LFO offset model in
normalised knob space (`ModTarget.modulated`, `ModTarget.swift:318-329`), the
`.groovy` fields `filterType` / `filterFreq` / `filterRes` with decode-time
clamping (`TrackFXUIState.swift:279-281,386-388`).

## 2. What makes a filter sound warm and deep

### 2.1 Measurable correlates

"Warm" and "deep" are not one quantity. The behaviours the literature and
the SPICE-referenced comparisons attribute to analog filters are:

- Harmonic spectrum of the saturation. tanh-type stages add odd harmonics
  that grow smoothly with level; asymmetry (the Korg35's forward-path diode
  pair, a mismatched diode pair) adds even harmonics. Lazzarini and Timoney
  measured a driven SVF: at half drive "reduced filter peaking ... but also
  a somewhat steeper rolloff, particularly in the stopband"; at full drive
  "no resonance at the cutoff frequency and significant high frequency
  attenuation" [LT21]. That is the "rounder" top end people describe.
- Level-dependent cutoff and resonance. In the ladder the stage
  nonlinearity sits inside the integrator, so a hot signal lowers the
  effective cutoff and resonance ("drive-dependent cutoff motion", Oyama
  measured a 427-cent discrepancy for a model that only saturates at the
  boundary [Oy26]). Stinchcombe measured the Korg35's resonance ringing at
  about 2 kHz on the negative half-cycle and 1.7 kHz on the positive one
  [St06].
- Resonance that compresses instead of exploding: the saturator inside the
  loop reduces the effective feedback gain as level rises, so self-oscillation
  settles to a stable sine and loud input damps it (Zavalishin 6.3 [Za20];
  Parker et al. observe the MS-20's self-oscillation "being damped with
  increased input level" [PEB19]).
- Passband bass. A 4-pole ladder has DC gain 1/(1+k), -14 dB at the
  self-oscillation point [SS96, Za20 eq. 5.1]. "Deep" on a kick means either
  compensating that or using a topology that does not lose it (SVF).
- Self-oscillation that tracks cutoff and starts cleanly (hardware: Ripples
  calibrates 1 V/oct tracking of the self-oscillation tone [MI20]).

### 2.2 Why linear digital filters sound thin

- No nonlinear feedback: resonance is an ideal peak that only gets louder.
  Rossum's 1992 ICMC paper is the earliest statement that putting saturation
  in the feedback path of a digital filter is the practical route to
  analog-like overload behaviour [Ro92]; Huovilainen's 2004 paper opens with
  exactly this complaint about linear SVF and Stilson-Smith ladders ("some
  people feel that they sound 'digital' and lack the 'warmth'") [Hu04].
- Hard-clipped resonance: when the only limiter is a clipper after the
  filter (Polytope's master `tanh`), the peak clips as a whole rather than
  compressing in the loop.
- Cramping near Nyquist: the bilinear transform warps the axis so a resonant
  lowpass gets "a steeper than nominal (12 dB/octave) falloff for high cutoff
  frequencies, and a narrowing of the resonant peak" [Vi16]; Orfanidis's
  prescribed-Nyquist-gain design and Vicanek's matched biquads exist to fix
  this [Or97, Vi16]. At 44.1 kHz with a 20 kHz cutoff this is real but minor
  for drums; oversampling the nonlinear models removes it as a side effect.
- Unit delay in the feedback loop: a one-sample delay in the resonance path
  detunes the resonance and changes the feedback gain needed for a given Q,
  so cutoff and resonance stop being independent (Stilson-Smith: "the
  controls [are] no longer uncoupled" [SS96]; Huovilainen adds a half-sample
  delay and 2x oversampling to pull the loop phase back to 180 degrees at
  cutoff [Hu04]). Zero-delay-feedback solving removes the problem at the
  source [Za20, UH].
- Coefficient-update transients: direct-form state is not a physical
  quantity, so a coefficient jump leaves the state inconsistent with the new
  filter. Trapezoidal (TPT) integrator state is a capacitor voltage and can be
  retuned every sample; Heckmann: "changing coefficients in a biquad breaks
  it ... A ZDF filter doesn't suffer from that problem" [UH-KVR]; Simper's SVF
  papers are written for "filter modulation with near sample rate updating"
  [Si13].

### 2.3 Topologies

| Model | Structure | Resonance law | Character | Primary sources |
|-------|-----------|---------------|-----------|-----------------|
| Transistor ladder (Moog) | 4 one-pole LP stages, inverted feedback k | self-osc at k = 4; DC gain 1/(1+k) | the canonical "warm" 24 dB LP; bass drops with resonance; tanh in every stage | [SS96, Hu04, DV14a, DV14b, Za20 ch. 5] |
| Diode ladder (EMS VCS3, TB-303) | 4 stages with inter-stage feedback (not buffered), one feedback k | self-osc around k = 17-18 in the TPT form; weaker, "sloppier" resonance | squelchy, aggressive, gentler slope near cutoff; bass loss stronger | [FC10, CF08, Za20 5.10, Pi-AN6] |
| OTA state-variable (Oberheim SEM, Ripples, Rytm) | 2 integrators, damping 2R on the BP path, LP/BP/HP/notch from one structure | self-osc at R = 0; LP DC gain is 1 for any R (no bass loss); peak = 1/(2R) | clean, musical multimode; OTA tanh at the integrator inputs gives the drive | [Za20 ch. 4, Si13, LT21, MI20] |
| Sallen-Key (Korg35 / MS-20) | 2-pole with feedback through a one-pole HP; later MS-20 rev. uses OTAs with clipping diodes in the feedback amp | self-osc at k = 2; feedback couples with effective cutoff | screaming, asymmetric resonance (Korg35), characteristic diode distortion (rev. 2) | [St06, PEB19, Za20 5.8, Pi-AN5] |
| Steiner-Parker | SK-like 2-pole with three inputs (LP/HP/BP injected at different nodes) | similar to SK | multimode by input selection; "chaotic" resonance in hardware | [LT21, Csound spf] |
| Chamberlin SVF | naive (Euler) SVF with f = 2 sin(pi fc/fs) | | cheap but only stable for cutoffs below roughly fs/6 (stmlib clips its naive SVF at 0.158 fs), response errors at high fc | [LT22, stmlib] |

The 2-pole SVF is also what the drum-machine references ship (section 2.12).

### 2.4 Where the nonlinearities sit, and why it matters

- Per-stage tanh (Huovilainen): each ladder stage is `y[n] = y[n-1] +
  g (tanh(x/2Vt) - tanh(y[n-1]/2Vt))`; five tanh evaluations per sample
  because each stage's output tanh is reused as the next stage's input
  [Hu04]. Csound's `moogladder`, Surge's "Vintage Ladder (Huovilainen)" and
  VCV's VCF keep this distributed placement. JUCE's `LadderFilter` instead
  saturates only at the signal boundary, and Oyama's SPICE comparison shows
  that this keeps the linear response but loses self-oscillation sustain and
  the large-signal cutoff shift entirely [Oy26]. His ablation also finds
  that if the nonlinear budget must be cut, keeping the earlier stages
  nonlinear preserves the harmonic structure better than keeping the later
  ones.
- Feedback-path saturation (Rossum; Zavalishin 6.3): a single saturator
  anywhere in the loop bounds the loop gain so the filter cannot explode and
  self-oscillation stabilises; a bounded saturator (tanh) guarantees BIBO
  stability of the whole filter [Za20]. In the SVF the natural place is the
  damping (2R) path or the integrator inputs (OTA input stage, [LT21]).
- Input drive with output compensation: a gain before the saturating stages
  and 1/sqrt(drive)-style trim after (Vital `post_multiply_ = 1/sqrt(drive)`
  for the diode filter, `1/sqrt((drive-1)*0.5+1)` for the ladder). This is
  the repo's own invariant ("normalise before saturation so drive changes
  character, not volume", `CLAUDE.md`).
- Asymmetry: a small even-order term (the OB-Xd port in sst-filters uses a
  "Taylor approximation of a slightly mismatched diode pair" in the 2-pole
  feedback; the Korg35's forward-path diodes are the source of its uneven
  resonance [St06]). The repo's `saturateAsym` in `DSPCore.h` already has an
  asymmetry parameter.

### 2.5 Resonance behaviour

- Self-oscillation point: k = 4 (ladder), R = 0 (SVF), k = 2 (SK/TSK),
  k ~ 1.9 for Zavalishin's 8-pole and ~17 for the Pirkle/Odin diode ladder.
  Hardware allows going past it; the saturator sets the amplitude. VCV adds
  1e-6 of noise so self-oscillation starts from silence.
- Passband loss and compensation: for the ladder, boost the input by (1+k)
  (Zavalishin 5.4) or kill the feedback at low frequencies with a highpass in
  the feedback path, which "kills the resonance effect at low frequencies
  regardless of the master cutoff" [Za20]. Implementations use partial
  constants: Surge Huovilainen 0.5, RK 0.666, JUCE a resonance-dependent
  trim, Vital's diode filter a fixed 20 Hz feedback highpass. Moog-style
  hardware is split on whether to compensate at all (Moon 504 jumper), and
  Korg added compensation to the minilogue xd after bass-loss complaints.
  For a drum machine the knob should exist (section 4).
- Resonance gain: the SVF's peak is exactly 1/(2R) at cutoff for all three
  outputs [Za20 4.1]; with a loop saturator the peak compresses with level,
  so RES can stay a 0...1 control without the current +26 dB cliff.
- Resonance law mapping: Zavalishin notes Q = 1/(2R) "doesn't allow" the
  self-oscillation range, so the practical control is `r = 1 - R` or a
  shaped curve (Vital: `sin(res * pi/2)` in "style" mode; VCV: `res^2 * 10`).

### 2.6 Slopes and multimode

- 12 dB: SVF gives LP/BP/HP/notch/peak/allpass from one structure
  (Simper's all-outputs paper [Si-all]). Continuous LP-notch-HP morphing
  (SEM style) is `lp*(1-m) + hp*m` with a notch at m = 0.5.
- 24 dB: a ladder gives LP6/12/18/24 from the four taps and HP/BP by pole
  mixing (JUCE/Vital/OB-Xd "xpander" tables, e.g. HP24 = {1,-4,6,-4,1}).
  Two cascaded SVFs give a 24 dB SVF with the resonance split between them.
- Zavalishin shows the multimode ladder (5.5) and HP/BP ladders (5.6, 5.7).

### 2.7 Modulation at audio or sample rate

- TPT structures can take a new g (= tan(pi fc/fs)) every sample. Simper's
  "sin-only" coefficient forms and stmlib's polynomial `tan` approximations
  exist to make per-sample retuning cheap [Si13, stmlib].
- Polytope's LFO offsets are per block; the C++ core already ramps every
  synth slot per sample (`Smoother` in `DSPCore.h`, `BlockRamp` in Swift).
  The filter needs the same: ramp cutoff in the log domain (or ramp g),
  ramp R and drive linearly, every sample. Audio-rate modulation is then
  free if ever wanted.
- Mystran's method and Vital's one-pole both rely on "the signal changes
  slowly" between samples, which is why both oversample 2x-4x.

### 2.8 Solving the zero-delay feedback loop

- Linear loop: closed form. Ladder: `u = (x - k S) / (1 + k G)` where G is
  the instantaneous gain of the four stages and S their state contribution
  [Za20 eq. 5.8]; SVF: Simper's `v1 = a1 ic1eq + a2 (v0 - ic2eq)` form [Si13].
- Nonlinear loop: Newton-Raphson converges in 1-3 iterations near the
  operating point but "the potential convergence problems ... can be
  difficult to predict" [Za20 6.5]; Heckmann warns about overshoot with
  exp() terms and NaNs [UH-KVR]. Diva iterates to a residual "below a
  millionth" [UH]. The OB-Xd port in sst-filters runs a fixed Newton-Raphson
  per sample.
- Cheap methods: (a) Zavalishin's linearisation at zero (one Newton step
  from u = 0) [Za20 6.5]; (b) mystran's fixed-pivot linearisation: treat
  tanh(x)/x evaluated at the previous output as a per-stage gain, then solve
  the now-linear loop in closed form, "almost exactly the cost of solving a
  linear zero-delay filter" plus one nonlinearity evaluation [My12]; VCV's
  Fundamental VCF uses exactly this per stage with a one-sample-delayed
  resonance term [VCV]; (c) Huovilainen's Euler step with the one-sample
  feedback delay plus half-sample compensation and 2x oversampling [Hu04];
  (d) D'Angelo and Valimaki's explicit delay-free-loop method that keeps the
  linear response exact around an operating point with "strong stability
  guarantees" [DV14b].
- Lookup tables: tanh LUTs (JUCE `saturationLUT`), coefficient LUTs for
  `tan` (Vital `cubicLookup`). On Apple silicon a clamped rational tanh is
  about the same cost as `std::tanh` (both ~14 ns latency in the scratch
  benchmark); a division-free odd polynomial with clamp is cheaper but
  cruder.

### 2.9 Aliasing: oversampling vs antiderivative antialiasing

- Oversampling is the standard answer for filters with nonlinear state:
  Huovilainen 2x, Surge Huovilainen 2x, Surge RK 4 sub-steps, VCV 2x with a
  polyphase IIR halfband (two branches of three first-order allpasses,
  "78 dB stopband"), JUCE 2x, mystran "4 times or so" for his method. The
  repo's `WaveshaperOversampler4x` is a 43-tap linear-phase halfband with
  31 samples of group delay, designed for a memoryless span; a filter cannot
  use it as-is because the delay would sit inside the feedback loop (the same
  constraint already noted for the transformer in `MASTER_BUS_EFFECTS.md`
  lines 399-407). A filter oversampler must be a short minimum-phase or
  polyphase-IIR halfband running the whole filter at 2x fs, not a wrapper.
- ADAA (Parker, Zavalishin, Le Bivic 2016 [PZL16]; higher orders in Bilbao
  et al. 2017 [BEPV17]) is cheap and delay-free for memoryless waveshapers,
  but inside a filter the half-sample delay of first-order ADAA lands in the
  feedback loop; Holters' stateful extension [Ho19] and the frequency-
  compensated variant [Ho20] address this for circuits in state-space form.
  It is the right tool for the transformer (`TODO.md:186`) and a possible
  later refinement for the filter's drive stage, not the first thing to
  build.
- For a drum machine at 44.1 kHz, 2x oversampling of the nonlinear filter is
  enough: the valve stage's measured alias floor after 4x is -55 dB at 12 kHz
  (`MASTER_BUS_EFFECTS.md:526-529`); a filter's saturators see mostly
  low-passed material, so 2x gets similar numbers at moderate drive.

### 2.10 Drift, stereo, denormals, precision, smoothing

- Component tolerance / drift: the repo already has `TimbreDrift`; a filter
  can take a per-track static offset of cutoff (cents) and asymmetry
  (percent) seeded per track, which is how VA synths get stereo width and
  "aliveness" without a modulator. Keep it off by default.
- Stereo: one model per channel with shared parameters; optional spread =
  opposite cutoff detune on L/R (not a DJ-filter feature, but cheap).
- Denormals: integrator states decay toward zero after a hit. On arm64 there
  is no penalty; for a future Intel build add a tiny DC dither (1e-18) or
  FTZ in the render thread. VCV's 1e-6 noise doubles as a self-oscillation
  seed.
- Precision: keep integrator state in float but compute g with prewarping
  from a float `tan`; the state-increment ("sin-only") forms are more
  robust at low cutoffs [Si13]; if a 20 Hz HP at high R shows noise, promote
  the SVF state to double like `HighpassD`.
- Smoothing: ramp g, R, drive per sample; ramp the model/type switch with a
  short crossfade or a state copy (the SVF LP/BP/HP outputs share state so
  the type switch is free; a model switch needs a 64-sample fade like
  `CutFade`).

### 2.11 Open-source implementations and what they do differently

| Implementation | Model | Nonlinearity | Loop solve | Oversampling | Resonance / compensation | Notes |
|---|---|---|---|---|---|---|
| Surge XT / sst-filters "Vintage Ladder (Huovilainen)" | 4-stage ladder, thermal 1/70, half-sample delay | tanh at input and after each stage (5 per step) | one-sample feedback | 2x | reso clamped 0...0.9925 and reduced at high cutoff; comp 0.5 | 10 tanh/sample; cites Huovilainen 2004/2010, Lazzarini's Csound port |
| sst-filters "Vintage Ladder (RK)" | ladder ODE, RK4 | cubic soft clip per state and feedback | explicit RK4 | 4 sub-steps | reso * 4.5, "self-oscillating above about 4"; comp 0.666 | from Miller Puckette's model |
| sst-filters OB-Xd 12/24 | SVF (2-pole) and 4-pole cascade | diode-pair polynomial in 2-pole feedback; atan on the 4-pole first stage | Newton-Raphson per sample | none | R12 = 1 - reso; R24 = 3.5 reso; output * (1 + 0.45 R24) * 0.6; self-osc push 1.035 | multimode LP/BP/HP/notch morph, pole-mix 24 dB modes |
| sst-filters K35 (Odin 2) | Korg35 SK | tanh clipper on the feedback | TPT one-poles | none | k = 1.96 reso, output / k | |
| sst-filters Diode (Odin 2) | 4-stage diode ladder | none in the port | TPT, implicit inter-stage | none | k = 16 reso; comp (0.3 k + 1) | from Pirkle AN-6 lineage |
| Vital ladder | 4 one-poles, `algebraicSat` per stage (`x - 0.9 x^3/(x^2+3)`) | tanh at input plus per-stage algebraic saturator | one-sample feedback through saturated states | none shown | res 0.001...4.1 (`sin` shaped), drive-res boost 5, post 1/sqrt((d-1)/2+1) | 12/24 LP/BP/HP by stage mixing |
| Vital diode | 4 stages, stages 2-3 averaged (cross-coupled), 20 Hz HP in feedback | tanh at input, hard clip at stage 4 | explicit | | res 0.7...17 cubed, post 1/sqrt(drive) | |
| Vital Sallen-Key | SK | | | | res 0...2.15 + drive boost 1.1 | |
| VCV Fundamental VCF | ladder, TPT stages | rational tanh at input, per-stage tanh(x)/x linearisation, soft clip to +-2 | mystran linearised, resonance one sample late | 2x polyphase IIR halfband | res^2 * 10, self-osc "near 4"; drive (1+d)^5; 1e-6 noise seed | cites Huovilainen, Zavalishin, mystran |
| Mutable stmlib `Svf` (Plaits etc.) | linear TPT SVF, g = tan(pi f), r = 1/Q, h = 1/(1+rg+g^2) | none | closed form | none | LP/BP/BP-normalised/HP, multimode crossfades | polynomial tan approximations for per-sample retune |
| JUCE `dsp::LadderFilter` | ladder, modes LP/HP/BP 12/24 | tanh at the signal boundary only (per Oyama) | | | res 0...1 ("can self-oscillate"), drive >= 1 | loses self-osc sustain and cutoff shift vs SPICE [Oy26] |
| Faust `ve.` | moogLadder (Zavalishin, linear), lowpassLadder4, diodeLadder (Pirkle AN-6), korg35LPF/HPF, oberheim (Pirkle SVF with cubic soft clip), sallenKey2ndOrder, Vicanek matched biquads | cubic in oberheim only | | none | moogLadder Q 0.707...25 (Q = 25 is k = 4) | reference textbook ports |
| Cytomic (Simper) | trapezoidal SVF and SK, input-mixing variants, Nyquist-matched SVF | nonlinear OTA models in the ADC 2020 talk | closed form / Newton | | | the SVF the industry copies |
| Csound `moogladder` / `diode_ladder` / `zdf_ladder` / `spf` | Huovilainen ladder; Pirkle diode ladder; Zavalishin ZDF ladder; Steiner-Parker | tanh (diode ladder with 1/tanh(sat) normalisation) | | | | Csound's `moogladder` tracked SPICE within a few cents in [Oy26] |
| Airwindows | mostly non-biquad, "interleaved IIR" with level-dependent cutoff; XLowpass = biquads with hard clipping inside | varied | | | | design philosophy: character from level dependence, not accuracy |

Takeaways for Polytope: every model that is praised has (a) TPT one-poles
or an SVF, (b) at least one saturator in the loop plus one at the input,
(c) a resonance control normalised to 0...1 with its own law, (d) explicit
passband compensation, (e) 2x oversampling when the nonlinearity is per
stage. The two ports that skipped the in-loop nonlinearity (JUCE, the Odin
diode port) are the ones measured or described as missing the analog
behaviours.

### 2.12 What drum-machine filters need

Hardware references: the Analog Rytm gives every voice one 2-pole analog
multimode filter followed by an analog overdrive (7 modes: 2-pole LP, 1-pole
LP, BP, 1-pole HP, 2-pole HP, band-stop, peak); the Digitakt II gives every
track a digital "base-width" filter (a bandpass set by its low edge and
width) plus one swappable multimode / 4-pole LP / comb / EQ filter and a
digital overdrive [El-DT2, El-AR]. Ripples (the modular reference for a
musical OTA filter) is a 4-pole OTA cascade with 2- and 4-pole LP and BP
outputs and resonance "overdrive" above 5 V [MI20]. None of them is a
ladder-first design; the 2-pole multimode is the drum default and the
ladder is the special sauce.

What the material demands:

- Transients: a kick or clap is a 2-50 ms event. Resonance ring time at a
  given R is fixed by the cutoff, so a high-R LP at 100 Hz rings for tens of
  ms after a kick (desired: 808-style boom) but a high-R HP at 8 kHz on a
  hat must not smear. Bass-weight on kicks therefore needs either an SVF (no
  bass loss) or a ladder with the compensation on.
- Short decays mean the filter spends most of its time in its linear region
  with a loud transient hitting the saturator once per hit: input drive and
  the first stage's nonlinearity matter most (consistent with [Oy26]).
- Resonant hats and claps: BP/HP with resonance is where the current filter
  is worst (bare +Q peak into the master clipper). A 12 dB SVF BP with a
  loop saturator and 0 dB peak normalisation is the fix.
- Sweeps: DJ-style LP/HP sweeps across a whole track or the master are the
  main use. Exponential cutoff law, per-sample smoothing, resonance that
  does not change level during the sweep.
- Held notes do not exist here (`feedback_engine_scope_rhythm_box`), so key
  tracking and envelope-to-cutoff are out of scope; LFO and per-step
  modulation already cover the movement.
- Polyphony is small (6 tracks + master, stereo), so a more expensive model
  per channel is affordable (section 3.5).

## 3. Options for Polytope

### 3.1 Option A: fix the biquad (smallest)

Keep RBJ/`vDSP_biquad`, but: preallocate the vDSP setups (or drop vDSP and
run the `BiquadFilter` struct / C++ `Biquad` directly), recompute
coefficients from a per-sample-ramped cutoff and Q in a short inner loop
(e.g. every 32 samples with linear coefficient interpolation), fix the stuck
coefficients and the type-switch reset, change the cutoff curve to
exponential, map RES to a 0...1 control with peak-gain compensation
(`gain = 1/Q` above Q = 1), add an optional `tanh` drive before the filter.

- Sound: removes zipper, clicks, level jumps and the allocation; still a
  linear filter with no self-oscillation and no in-loop compression. Drive
  before a linear filter is a waveshaper, not a filter character.
- CPU: unchanged (~5 ns/sample).
- Size: 1-2 days in Swift. Testable with the existing `FXTests` and a new
  modulation-click test. Migration trivial.
- Risk: solves the complaints about artefacts, not the complaint about tone.
  Does not meet the "new real-time DSP goes into C++" layer rule.

### 3.2 Option B: linear TPT SVF with drive, in C++

Replace the biquad with Simper's trapezoidal SVF (LP/BP/HP/notch/peak
outputs, 12 dB; optional second SVF for 24 dB), per-sample ramped g/R/drive,
a `tanh` input drive with output trim, in `GroovyDSP` with a small C API.

- Sound: identical linear response to today at drive 0 (both are bilinear
  transforms of the same prototype, prewarped at cutoff), clean under
  modulation, exponential cutoff, usable RES. Still no in-loop nonlinearity:
  resonance does not compress, no self-oscillation.
- CPU: ~3 ns/sample/channel scalar (measured), 0.2% of the budget for 14
  channels.
- Size: 2-3 days C++ plus Swift bridging, UI and migration.
- Testability: analytic response (peak = 1/(2R) at cutoff, DC = 1),
  modulation smoothness with the curvature metric, zero allocation.
- Risk: low; but it stops one step short of the "warmth" the feedback is
  about.

### 3.3 Option C: nonlinear zero-delay-feedback filter family in C++ (recommended)

A `TrackFilter` C++ unit with selectable models behind one parameter set
(TYPE, SLOPE, FREQ, RES, DRIVE, BASS), per-sample ramps, 2x oversampling for
the per-stage-nonlinear models:

1. OTA SVF: Simper/Zavalishin SVF with a `tanh` (or asymmetric saturator)
   on the input and on the damping path, solved with mystran's linearisation
   (one `tanh(x)/x` per sample), 12 dB LP/BP/HP/notch and 24 dB by
   cascading. Self-oscillates at R = 0 with stable amplitude. No bass loss.
2. Transistor ladder: four TPT one-poles with per-stage tanh, feedback
   solved in closed form with mystran's linearisation (VCV's structure) or
   Huovilainen's delayed loop with half-sample compensation, 2x oversampled,
   LP 12/24, HP/BP by pole mixing, BASS knob = input boost (1+k)*b blended
   with a feedback highpass.
3. Later: MS-20 (Korg35 SK with clipping diodes in the feedback amplifier)
   and diode ladder, both already expressible with the same one-pole
   primitives [Za20 5.8, 5.10].

- Sound: this is what every reference in 2.11 does; the biggest change in
  tone available.
- CPU: measured scalar, all 14 channels on: SVF 0.5%, ladder 4-5% of the
  512-frame budget (section 3.5). Only enabled filters cost anything.
- Size: 1-2 weeks including tests, migration, docs, UI; the SVF stage alone
  is about half of that.
- Testability: everything in option B plus self-oscillation pitch tracking,
  alias floor under drive, harmonic spectrum pins, SPICE-free but SPICE-
  informed thresholds (Oyama's testbench is open and could be reused for the
  ladder).
- Risk: the nonlinear loop needs the stability discipline the repo already
  has for KarplusStrong (gain <= 1 inside a loop); 2x oversampling adds a
  halfband design; a model switch mid-hit needs a fade.

### 3.4 Option D: circuit simulation (DK-method, WDF, neural) -- not recommended

Nodal DK (Yeh [Ye09], Holters-Zolzer [HZ15]), wave digital filters (Werner
[We16], Bernardini [BW16]) and grey/black-box neural models (Eichas-Zolzer
[EZ], Wright et al. [WDV19], Parker et al. [PEB19], Esqueda et al. [EKP21])
give the most faithful models of a specific circuit, but they need a target
circuit and measurements, cost 10-100x more per sample, and the neural
ones are not realistically `[[clang::nonblocking]]`-friendly at 14
channels. Their value here is as references: Parker's MS-20 model confirms
which behaviours matter (diodes in the feedback amplifier, self-oscillation
damped by input level), and Esqueda's differentiable white-box work is how
one would fit the Korg35 constants later if a hardware target is chosen.

### 3.5 CPU measurements (scratch benchmark, not in the repo)

Apple M2 Ultra, `clang++ -O2 -ffp-contract=off -fno-exceptions -fno-rtti`,
scalar float, four independent channels interleaved per loop (the ILP a
6-track loop has), 440 Hz saw, cutoff swept per block, 2000 blocks of 512.
Per channel-sample, and the whole-callback share for 14 channels (6 tracks
plus master, stereo) all switched on:

| Filter | ns / channel-sample | 14 ch x 512 | share of 11.61 ms |
|---|---|---|---|
| RBJ biquad DF-I (today) | 5.0 | 36 us | 0.31% |
| linear TPT SVF | 2.7 | 20 us | 0.17% |
| nonlinear SVF (input tanh + loop tanh, mystran) | 7.4 | 53 us | 0.46% |
| ladder, tanh per stage, 2x, rational tanh (10 tanh) | 80 | 574 us | 4.95% |
| same with a clamped polynomial tanh | 61 | 437 us | 3.77% |
| ladder ZDF mystran-linearised, 2x | 72 | 516 us | 4.44% |

Serial single-channel figures are 1.5-2.5x worse because the rational tanh
and the stage divides form a dependency chain; interleaving channels or
SIMD lanes (Surge/Vital process four at once) recovers it. The existing
callback peaks at 10-25% (`TODO.md:79-99`), so even the ladder on every
channel fits.

### 3.6 Comparison

| | A: fix biquad | B: linear SVF (C++) | C: nonlinear ZDF family (C++) |
|---|---|---|---|
| Artefacts (zipper, clicks, alloc, stuck) | fixed | fixed | fixed |
| Tone ("warmth, depth") | no change | no change at drive 0; drive adds grit | yes: loop saturation, self-osc, level-dependent cutoff |
| Multimode | LP/HP/BP | + notch, peak, 24 dB | + ladder modes, later MS-20 / diode |
| Preset migration | none | exact (same linear response) | exact for the SVF at drive 0 |
| CPU (14 ch) | 0.3% | 0.2% | 0.5% (SVF) ... 5% (ladder) |
| Layer rule | Swift (violates) | C++ | C++ |
| Effort | days | days | 1-2 weeks |
| Tests | response, click | + analytic, alloc | + self-osc tracking, alias floor, harmonic pins |

## 4. Recommendation

Build option C, staged so that stage 1 alone is already a shippable
improvement.

### 4.1 Models and order

Stage 1 (ship first): nonlinear OTA-style SVF, 12 dB, modes LP / BP / HP /
NOTCH, with DRIVE and the per-sample ramps. Reasons: it is the drum-machine
default topology (Rytm, Digitakt, Ripples' 2-pole outputs); its LP keeps
bass at any resonance; at DRIVE 0 and the migrated RES it reproduces the
current linear responses exactly, so every existing session sounds the same
minus the artefacts; it costs nothing; and it exercises the whole new path
(C API, publish, ramps, tests, migration, UI) with the simplest DSP.

Stage 2: transistor ladder (LP 12/24, HP 24, BP 24 by pole mixing), 2x
oversampled, with BASS compensation. This is the "warm" model the feedback
is asking for; A/B it against the Waveguide-through-SVF reference and
against VCV Fundamental VCF or Surge XT on exported stems.

Stage 3 (optional, after listening): MS-20 (SK with feedback diodes) for
screaming hats and claps; diode ladder for 303-style basslines on the
KarplusStrong track. Both reuse the one-pole primitive.

### 4.2 Parameters

| Param | Range / curve | Default | Notes |
|---|---|---|---|
| MODEL | SVF, LADDER (later MS20, DIODE) | SVF | menu; switch fades 64 samples |
| TYPE | LP, BP, HP, NOTCH (ladder: LP, BP, HP) | LP | preset `filterType` 0/1/2 map 1:1 |
| SLOPE | 12, 24 dB | 12 | SVF 24 = two cascaded SVFs with R split; ladder 12 = tap 2 |
| FREQ | 20...20000 Hz, exponential (1 V/oct) | 1000 | stored in Hz as today; only the knob/LFO curve changes |
| RES | 0...1, per-model law | SVF: value giving R = 1/(2*2.0) = 0.25 | SVF: R = 1 - res (self-osc at 1); ladder: k = 4.2 res; show the model's own scale in the tooltip |
| DRIVE | 0...1 -> input gain 1...16 (0...+24 dB), output trim 1/sqrt(gain) | 0 | normalise before saturation; 0 is bit-transparent for the SVF |
| BASS | 0...1 | 0.5 | ladder only: blend of (1+k) input boost and a feedback HP (Zavalishin 5.4); SVF ignores it |

LFO targets: FREQ, RES, DRIVE (new), via `ModTarget` in knob space as today;
`ModTarget.knob` ranges and `TrackFXUIState.clampedToUIRanges` must change
together (there is a test that checks them against each other for engines;
add the same for the filter).

### 4.3 Where it lives and how it plugs in

- `Sources/GroovyDSP/TrackFilter.h/.cpp`: `struct TrackFilterState` (two
  channels), `gdsp_filter_setup` (off-thread: model, type, slope, base
  params, computed constants), `gdsp_filter_publish(h, track, setup)` through
  the same seqlock pattern as `TrackSlot`, and
  `gdsp_filter_process(h, track, L, R, frames, freqOffset, resOffset,
  driveOffset) GDSP_NONBLOCKING` taking the block's knob-space offsets and
  ramping per sample inside. Track index 6 = master. Oversampler state and
  the halfband live in the handle; no allocation after `gdsp_create`.
- `DSPCore.h` gains `OnePoleTPT` (shared by SVF, ladder, SK, diode),
  `tanhXdX`, a clamped rational `tanh`, and `Halfband2x` (polyphase IIR,
  VCV's coefficients or a Simper design). Keep `-ffp-contract=off` and the
  nonblocking markers.
- Swift: `FXState` loses `filterL/filterR`; `FXProcessor.process` calls
  `gdsp_filter_process` first in the chain (order filter -> crush -> stutter
  -> delay -> reverb is unchanged), passing `m[.filterFreq]` etc.
  `TrackFXUIState.toFXState` becomes `toFilterSetup`. `StreamingVoices`
  already wraps the handle; the filter uses the same handle so export
  (`StreamedExport`) gets it for free once export ticks LFOs for FX
  (`TODO.md:129`).
- Keeping the filter out of `gdsp_render` keeps the engine/FX layering
  clear and lets the master use the same code with track index 6. Moving
  crush/stutter/delay/reverb to C++ is a separate decision (section 6).

### 4.4 Migration

- `filterType` 0/1/2 -> TYPE LP/BP/HP, MODEL SVF, SLOPE 12, DRIVE 0, BASS 0.5.
- `filterRes` Q -> RES such that R = 1/(2Q): the SVF LP/HP then equals the RBJ
  LP/HP with that Q, and the SVF normalised BP (bp * 2R) equals the RBJ
  constant-0 dB-peak BP. Clamp R to [0.025, 1]; Q = 20 maps to R = 0.025,
  just below self-oscillation.
- `filterFreq` stays in Hz. The knob curve change alters the Hz span of
  existing LFO bindings on FREQ (amounts are in knob space); either accept
  it or convert each binding's amount so the Hz excursion is preserved
  (`ParamMigration` already does engine-aware key migrations).
- Add `filterModel`, `filterSlope`, `filterDrive`, `filterBass` with
  `decodeIfPresent` defaults; decode-time clamps for the new fields.
- The old `VDSPBiquad` stays for the delays/reverbs that use it.

### 4.5 Staged plan

1. Spec + plan docs in `docs/plans/` (this workflow), including the test
   thresholds below.
2. C++ primitives (`OnePoleTPT`, saturators, `Halfband2x`) with unit tests
   against analytic responses and the allocation counter.
3. SVF model, C API, Swift bridge, per-sample ramps; FXState/FXProcessor
   rewire; migration; UI (MODEL/TYPE/SLOPE menus, DRIVE knob, FREQ curve);
   tests; `docs/engines/` reference page for the filter; TODO/README.
   Ship as a TestFlight build and gather feedback.
4. Ladder model with BASS; A/B and measurement round; ship.
5. MS-20 / diode if the listening round asks for them; export-time FX LFOs.

## 5. Listening and measurement plan

### 5.1 By ear (A/B against the current build and external references)

Export dry stems with the current build (per-stem export exists) so the same
material can be run through the old filter, the new filter, and a reference
(VCV Rack Fundamental VCF, Surge XT's filters as an effect, or a hardware
Rytm/Ripples if available).

| Sound | Settings | Listen for |
|---|---|---|
| Kick (PitchSweepDrum or Waveguide bass) | LP 24, FREQ 60-150 Hz, RES 0.6-0.9, DRIVE 0 / 0.5 | weight stays (SVF), controlled boom; ladder with BASS 0 vs 1 |
| KarplusStrong bass line, C1-C3 | LP, FREQ LFO sine 0.25 Hz over 100 Hz-5 kHz, RES 0.7 | no steps, no level pumping, resonance "sings" without peaking the master clipper |
| Hat (MetallicPartials) | HP 12, FREQ 4-10 kHz, RES 0.8; then BP sweep | no smear, resonant whistle stays musical, no aliasing fizz |
| Clap / snare (DualOscNoise, LayeredTransient) | BP, RES 0.9, FREQ 800 Hz-3 kHz, DRIVE 0.7 | the clap body compresses into the resonance instead of spiking |
| Self-oscillation | RES 1.0, any type, DRIVE 0, no input except one hit | clean sine that tracks FREQ over four octaves; a hit "damps" it then it recovers |
| S&H LFO on FREQ at 8 Hz, square at 4 Hz | | no clicks at the steps (the main complaint today) |
| Master view sweep | LP then HP, RES 0.5, DRIVE 0.3, full kit | DJ sweep feels like the hardware references |
| Drive sweep on the Waveguide benchmark sound | DRIVE 0 -> 1 at fixed FREQ/RES | tone darkens and thickens, level stays within +-1 dB |

Blind the comparison where possible (same stems, randomised order, notes
before reveal). Use the Waveguide engine as the quality anchor (repo
convention).

### 5.2 Objective checks (new tests, Swift Testing, using the existing helpers)

| Check | Method | Threshold |
|---|---|---|
| Linear response | DRIVE 0, measure magnitude at DC, cutoff, 2 fc, 8 fc for LP/BP/HP vs the analytic bilinear prototype | within 0.1 dB; SVF LP/HP equal the RBJ response for the migrated Q within 0.05 dB (regression for presets) |
| Self-oscillation pitch tracking | RES 1, impulse, `PitchMeasure` on the tail at FREQ 55, 110, ..., 7040 Hz | within +-5 cents up to 2 kHz, +-15 cents to 7 kHz (ladder) |
| Self-oscillation amplitude | same, final 0.5 s RMS | stable (no growth, no decay below -40 dBFS) |
| Alias floor under drive | 12 kHz sine, DRIVE 1, RES 0.8 | worst non-harmonic component < -50 dB (the valve test's bar) |
| Harmonic pins | 100 Hz sine, DRIVE 0.5: H2/H3 levels | odd-dominant for symmetric models, even content present only with asymmetry on |
| Modulation smoothness | FREQ offsets with a 4 Hz full-depth sine in 512-blocks, and +-0.6 steps every 32 samples; `maxCurvatureSpikeRatio` (`DSPProbeHelpers.swift:286`) on a sustained tone through the filter, shipped vs a no-ramp mutant like `StreamedSweep` / `StreamedSmoothing` | shipped ratio <= 3x the unmodulated ratio; mutant demonstrably worse |
| Stuck-coefficient regression | modulate FREQ, then pass `nil`; measure cutoff | back at base within one block |
| Zero allocation | `gdsp_alloc_counter` around 2000 blocks with every filter param moving, all models, type and model switches | 0 |
| Hostile params | NaN / -inf / 0 / 1e9 in every field, DRIVE max, RES 1 | output finite, bounded, no NaN after 10 s |
| Bit identity | FNV hashes of SVF and ladder output on fixed inputs (as `FMBitIdentityTests`) | pinned |
| CPU | `StreamingBenchmark` case with all 14 filter channels on, ladder, modulated | mean + max reported; gate at the existing 25% |
| Export parity | offline render equals live render for an unmodulated filter | bit-identical |

## 6. Open questions for the developer

1. Model order: SVF first (safe, exact migration) then ladder, as proposed,
   or ladder first because that is the sound the feedback asks for?
2. Should the master FILTER get the same model set, or a reduced one (SVF
   only) to keep the master view simple? Master state is not saved yet
   (`TODO.md:76`); this round could fix that.
3. RES law per model: expose the model's own scale (R, k) in the tooltip or
   hide it behind 0...1?
4. Change the FREQ knob to an exponential curve now (affects every existing
   LFO binding's Hz excursion) or keep curve 2 for one release and migrate
   binding amounts?
5. Oversampling policy: 2x for the ladder only, or 2x for every nonlinear
   model including the SVF (cost is trivial either way)?
6. Move the rest of the per-track FX chain (crush, stutter, delay, reverb)
   into C++ in the same round, or only the filter? The TODO's AU-port note
   (`TODO.md:202`) argues for eventually moving the whole callback.
7. Drift / stereo spread as hidden per-track seeds (like `TimbreDrift`), as
   a knob, or not at all?
8. Should DRIVE live in the filter or become a separate per-track OVERDRIVE
   stage after it (the Rytm/Digitakt layout), reusing `saturateAsym` and an
   ADAA stage? Both are cheap; the filter-internal drive is what changes the
   filter's character.
9. Is a hardware target wanted for stage 3 (MS-20 rev. 2 vs Korg35, TB-303
   diode ladder), which would decide whether to fit constants from
   measurements or stay with textbook values?

## References

Primary literature

- [SS96] T. Stilson, J. O. Smith, "Analyzing the Moog VCF with considerations
  for digital implementation", ICMC 1996.
  https://ccrma.stanford.edu/~stilti/papers/moogvcf.pdf
- [Ro92] D. Rossum, "Making digital filters sound 'analog'", ICMC 1992,
  pp. 30-34. https://quod.lib.umich.edu/i/icmc/bbp2372.1992.009
- [Hu04] A. Huovilainen, "Non-linear digital implementation of the Moog
  ladder filter", DAFx-04. https://dafx.de/paper-archive/2004/P_061.PDF
- [VH06] V. Valimaki, A. Huovilainen, "Oscillator and filter algorithms for
  virtual analog synthesis", Computer Music Journal 30(2), 2006, pp. 19-31.
  https://doi.org/10.1162/comj.2006.30.2.19
- [DV13] S. D'Angelo, V. Valimaki, "An improved virtual analog model of the
  Moog ladder filter", ICASSP 2013.
- [DV14a] S. D'Angelo, V. Valimaki, "Generalized Moog ladder filter: Part I -
  Linear analysis and parameterization", IEEE/ACM TASLP 22(12), 2014.
  https://doi.org/10.1109/TASLP.2014.2352495
- [DV14b] S. D'Angelo, V. Valimaki, "Generalized Moog ladder filter: Part II
  - Explicit nonlinear model through a novel delay-free loop implementation
  method", IEEE/ACM TASLP 22(12), 2014.
  https://doi.org/10.1109/TASLP.2014.2352556
- [DA14] S. D'Angelo, "Virtual analog modeling of nonlinear musical
  circuits", doctoral thesis, Aalto University, 2014.
  https://aaltodoc.aalto.fi/items/08b88f1e-4cc4-4dee-a53f-8aa63c5c5da4
- [Za20] V. Zavalishin, "The Art of VA Filter Design", rev. 2.1.2, 2020
  (ch. 4 SVF, ch. 5 ladder / Sallen-Key / diode ladder, ch. 6
  nonlinearities). https://www.discodsp.net/VAFilterDesign_2.1.2.pdf
  (announcement: https://www.kvraudio.com/forum/viewtopic.php?p=7675354)
- [PY09] J. Pakarinen, D. T. Yeh, "A review of digital techniques for
  modeling vacuum-tube guitar amplifiers", Computer Music Journal 33(2),
  2009. https://research.aalto.fi/en/publications/a-review-on-digital-techniques-for-modeling-vacuum-tube-guitar-am/
- [PZL16] J. D. Parker, V. Zavalishin, E. Le Bivic, "Reducing the aliasing of
  nonlinear waveshaping using continuous-time convolution", DAFx-16.
  https://dafx.de/paper-archive/details/vem_XXF5qBbfiWOH2RVVAA
- [BEPV17] S. Bilbao, F. Esqueda, J. D. Parker, V. Valimaki, "Antiderivative
  antialiasing for memoryless nonlinearities", IEEE Signal Processing
  Letters 24(7), 2017.
  https://aaltodoc.aalto.fi/items/470aab15-1702-4ccf-a148-24e6173079fb
- [Ho19] M. Holters, "Antiderivative antialiasing for stateful systems",
  DAFx-19 (best paper). https://www.hsu-hh.de/ant/wp-content/uploads/sites/699/2020/10/DAFx2019_paper_4.pdf
- [Ho20] M. Holters, "Antiderivative antialiasing with frequency compensation
  for stateful systems", DAFx-20.
  https://dafx.de/paper-archive/details/vhT2Sz-JpSJ4Br8g236cRg
- [We16] K. J. Werner, "Virtual analog modeling of audio circuitry using wave
  digital filters", PhD thesis, Stanford, 2016.
  https://purl.stanford.edu/jy057cz8322
- [BW16] A. Bernardini, K. J. Werner, A. Sarti, J. O. Smith, "Modeling
  nonlinear wave digital elements using the Lambert function", IEEE TCAS-I,
  2016; and "Multi-port nonlinearities in wave digital structures",
  EUSIPCO 2015.
  https://new.eurasip.org/Proceedings/Eusipco/Eusipco2015/papers/1570104375.pdf
- [HZ15] M. Holters, U. Zolzer, "A generalized method for the derivation of
  non-linear state-space models from circuit schematics", EUSIPCO 2015.
  https://new.eurasip.org/Proceedings/Eusipco/Eusipco2015/papers/1570103545.pdf
- [Ye09] D. T. Yeh, "Digital implementation of musical distortion circuits by
  analysis and simulation", PhD thesis, Stanford (CCRMA), 2009 (nodal DK
  method).
- [EZ] F. Eichas, U. Zolzer et al., "Block-oriented modeling of distortion
  audio effects using iterative minimization", DAFx-15
  (https://dafx.de/paper-archive/details/bKxNxdS0ua9iEdRrM6zPlg); "Block-
  oriented gray box modeling of guitar amplifiers", DAFx-17
  (https://dafx.de/paper-archive/details/Vbz-fSagQBocRJGPBog3qA); "Gray-box
  modeling of guitar amplifiers", AES 2018
  (https://aes2.org/publications/elibrary-page/?id=19874).
- [WDV19] A. Wright, E.-P. Damskagg, V. Valimaki, "Real-time black-box
  modelling with recurrent neural networks", DAFx-19.
  https://dafx.de/paper-archive/details/tieFMcaohHBxl_2yPyIGFA
- [PEB19] J. D. Parker, F. Esqueda, A. Bergner, "Modelling of nonlinear
  state-space systems using a deep neural network", DAFx-19 (Korg MS-20
  rev. 2 lowpass). https://dafx.de/paper-archive/2019/DAFx2019_paper_42.pdf
- [EKP21] F. Esqueda, B. Kuznetsov, J. D. Parker, "Differentiable white-box
  virtual analog modeling", DAFx-21.
  https://dafx.de/paper-archive/details/BuG_2piIUOi3oZvJGTn48g
- [FC10] F. Fontana, M. Civolani, "Modeling of the EMS VCS3 voltage-
  controlled filter as a nonlinear filter network", IEEE TASLP 18(4), 2010.
  https://iris.univr.it/handle/11562/342221
- [CF08] M. Civolani, F. Fontana, "A nonlinear digital model of the EMS VCS3
  voltage-controlled filter", DAFx-08.
  https://dafx.de/paper-archive/details/y9N6dG2Rw_L1-hVzFviCrw
- [St06] T. E. Stinchcombe, "A study of the Korg MS10 & MS20 filters", 2006.
  http://www.timstinchcombe.co.uk/synth/MS20_study.pdf
- [LT21] V. Lazzarini, J. Timoney, "Linear and nonlinear digital filters from
  the analog and beyond" (Steiner-Parker and nonlinear SVF), Computer Music
  Journal 45(2), 2021, pp. 67-83. https://doi.org/10.1162/COMJ_a_00599
- [LT22] V. Lazzarini, J. Timoney, "Improving the Chamberlin digital state
  variable filter", JAES 2022 / arXiv 2111.05592.
  https://arxiv.org/abs/2111.05592
- [Or97] S. J. Orfanidis, "Digital parametric equalizer design with
  prescribed Nyquist-frequency gain", JAES 45(6), 1997, pp. 444-455.
- [Vi16] M. Vicanek, "Matched second order digital filters", 2016.
  https://www.vicanek.de/articles/BiquadFits.pdf
- [Oy26] H. Oyama, "Quantifying nonlinear behavior in digital Moog ladder
  filters: cross-implementation comparison and common-core ablation",
  DAFx-26. https://www.dafx.de/paper-archive/2026/papers/DAFx26_paper_29.pdf
  (testbench: https://github.com/oyama/ladder-filter-testbench)
- [Pi] W. Pirkle, "Designing Software Synthesizer Plug-ins in C++" (2nd ed.)
  and app notes AN-4 (VA filter implementation), AN-5 (Korg35 LPF), AN-6
  (diode ladder), AN-8 (Moog half ladder); see the Faust `vaeffects`
  citations and https://www.willpirkle.com/706-2/ (link locations change).

Technical notes and talks

- [Si13] A. Simper, "Solving the continuous SVF equations using trapezoidal
  integration and equivalent currents" (`SvfLinearTrapOptimised2.pdf`), and
  the related notes (all outputs, input mixing, Nyquist-matched, sin-only
  coefficients). https://cytomic.com/technical-papers/
- [Si-ADC] A. Simper, "From Circuit To Code: Under the Hood of Analog
  Modelling", ADC 2020. https://cytomic.com/files/dsp/adc-2020-andrew-simper-circuit-to-code-slides.pdf
- [My12] T. "mystran" Voipio, "Cheap non-linear zero-delay filters", KVR DSP
  forum, 2012. https://www.kvraudio.com/forum/viewtopic.php?t=349859
- [UH] U. Heckmann, "Zero delay feedback", u-he blog.
  https://urs.silvrback.com/zero-delay-feedback
- [UH-KVR] U. Heckmann in the KVR ZDF threads (coefficient changes in
  biquads vs ZDF; Newton-Raphson overshoot with exp terms).
  https://www.kvraudio.com/forum/viewtopic.php?p=8067092

Open-source implementations

- Surge XT `sst-filters` (GPL-3): `VintageLadders.h`, `OBXDFilter.h`,
  `K35Filter.h`, `DiodeLadder.h`. https://github.com/surge-synthesizer/sst-filters
- Vital (GPL-3): `ladder_filter.cpp/.h`, `diode_filter.cpp/.h`,
  `sallen_key_filter.cpp/.h`, `one_pole_filter.h`, `futils.h`.
  https://github.com/mtytel/vital/tree/main/src/synthesis/filters
- VCV Rack Fundamental VCF (GPL-3). https://github.com/VCVRack/Fundamental/blob/v2/src/VCF.cpp
- Mutable Instruments stmlib `dsp/filter.h` (MIT).
  https://github.com/pichenettes/stmlib/blob/master/dsp/filter.h
- JUCE `dsp::LadderFilter` docs. https://docs.juce.com/master/classdsp_1_1LadderFilter.html
- Faust `vaeffects.lib`. https://faustlibraries.grame.fr/libs/vaeffects/
- Csound `moogladder`, `diode_ladder`, `zdf_ladder`, `spf` opcodes.
  https://csound.com/manual/diode_ladder.html
- Airwindows filter notes. https://airwindows.com/xlowpass , https://airwindows.com/capacitor

Hardware references

- [MI20] Mutable Instruments Ripples (2020).
  https://pichenettes.github.io/mutable-instruments-documentation/modules/ripples_2020/
- [El-DT2] Elektron Digitakt II per-track filters.
  https://www.elektron.se/en/digitakt-ii-explorer
- [El-AR] Elektron Analog Rytm MKII: one 2-pole analog multimode filter and
  analog overdrive per voice (spec sheets; mode list per the user manual).
  https://www.sonicstate.com/news/2014/03/31/elektron-publish-details-of-analog-rytm/

Licensing note: Surge, Vital and VCV are GPL-3; Polytope is a proprietary
App Store product, so these are references to read, not code to copy.
stmlib (MIT), the Cytomic notes, Zavalishin's book and the papers are free
to implement from.
