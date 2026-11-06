# Synthesis Engines

The answer to life, the universe, and everything may be 42, but the answer to a good kick drum is 52 Hz with a pitch drop of 2.

---

## Streamed engines

Every registered engine is rendered live by the C++ core (`Sources/GroovyDSP/`); there is no pre-rendered playback path any more. Streamed engines: Waveguide (B1), the four default-kit percussion engines (B2: PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient), the tonal KarplusStrong (the default bass) and Modal (B3), FM2Op, FM4Op and PhaseDist (B4), and VOSIM, Pulsar, Stochastic and Scanned (B5); QuindarTone (post-B5 cleanup, unregistered). Each hit is a voice in the streaming pool, so a Sound knob bound to an LFO sweeps inside a ringing hit. The Swift engine stays the reference: with no LFO bound, each streamed hit matches the seeded Swift render (fidelity tests, RMS error at most -60 dB).

- **Seed and noise streams (per-hit noise, A8, v0.9 clean-ups).** Each track has a bank of 4 seeds, `gdsp_bank_seed(track, k) = 0x5EED + 4 * track + k` (`StreamedEngines.bankSeed`; the track is its index in `Const.tracks`). The pool keeps a per-track hit counter and each trigger takes `k = counter++ % 4`, so successive hits and a same-step stem A / stem B pair play different noise. The counters reset with the pool (`gdsp_reset`, at transport start) and at every master-pattern pass start (`GDSP_EVENT_PASS`, queued before that step's triggers), so a LOOP export equals playback pass for pass; the cost is that the noise variation repeats per pattern pass. Track 0's first hit (seed `0x5EED`, `StreamedEngines.calibrationSeed`) is the hit the seeded Swift reference renders. Each noise source draws from its own numbered stream of the seed (`streamRng(seed, k)` in C++, `VoiceRng.stream(seed, k)` in Swift, bit-identical), so the Swift reference and the C++ voice see the same noise.
- **Per-seed level matching.** Gains are calibrated with seed 0. Each seed k > 0 gets its own `prepare` aux (`auxSeeds`) and a level scale (`seedScale`), the factor that gives seed k the post-saturation output RMS of seed 0 at the reference note (C2 on tonal engines): first the pre-saturation RMS ratio, then, when it misses by more than 0.05 dB, one multiplicative and one log-space secant step. Engines without noise keep scale 1. The scale multiplies the fixed per-voice gain, so normalisation stays ahead of saturation. Measured worst spread of four successive hits against the first, every engine at C1 / C2 / C3 / B3: 0.228 dB (Waveguide B3).
- **`prepare` and aux.** A few steps of the Swift engines look at a whole buffer: `pinkNoise` normalises each pink buffer by its own peak, and LayeredTransient runs its tone band-pass twice over one buffer. A per-engine `prepare` computes those constants off the audio thread for each published setup (base and drifted params), into the 16-float `aux` array of the track setup: pink peaks, and the band-pass end state of the clap's first tone pass.
- **Hit length and calibration.** Percussion hits are `sr / 2` samples long, the length of the Swift reference render. Percussion calibrates once per track (one gain for every note slot), tonal engines once per note. A knob change on a tonal track publishes twice (A9): first a setup that calibrates only the notes the track plays plus C2 (other notes copy the nearest calibrated gain, the lower one on a tie), then the full 21 notes; a newer knob value abandons a running calibration between notes and between the seeds of the seed-scale step (v0.9 known issues). Scanned's phase 1 reuses the seed scales of the track's last fresh-scale setup (cached per track by the publisher, keyed by engine, drift and menus; `StreamedEngines.reusesSeedScales`), so it renders only the reference note and the playing notes; phase 2 recomputes them, so the final setup equals a one-shot calibration byte for byte. Reuse is limited to exciter shapes that draw nothing from the seed (every shape but Noise), where every scale is exactly 1 and the reuse is exact; the Noise exciter's scales move with the knobs by up to 2.9 dB (`sc_brightness`) and 21.6 dB (`sc_nonlin`) across their ranges, so it always recalibrates. Release worst knob-drag latency to the first publish (worst of 9, `calibrationLatency`, asserted at 50 ms): Waveguide 12.5 ms, with drift 26.8 ms, Scanned heavy (128 masses, sim speed 4) with drift 16.6 ms for one playing note and 44.1 ms for four (before the reuse: 48.8 and 68.9 ms). Scanned heavy with the Noise exciter and drift still takes about 95 ms (one note) and 125 ms (four). The gain is fixed per voice, applied where Swift normalises, before saturation.
- **Note sanitising and sample-rate caps.** A tonal note is sanitised at trigger, calibration and `render_hit` (`gdsp::sanitizeNoteHz`): NaN or <= 0 plays the fallback C2, anything else is clamped to 8...8000 Hz (the note table spans 32.7-246.9 Hz, so real notes are untouched). Delay-line storage is sized for `gdsp::kMaxSampleRate` (96 kHz): each Waveguide voice derives its power-of-two line mask, and each PitchSweepDrum voice its KS-membrane cap (`int(sr / 80) + 2`), from the sample rate at trigger; at 44.1 kHz both are what they always were.
- **Velocity.** A step's velocity scales its hit once, at trigger (`gdsp::velocityGain` in `DSPCore.h`, applied in `handleTrigger`), on a decibel-linear curve over 24 dB: with `n = max(v * 127, 1)`, the gain is `10^(-24 (127 - n) / 126 / 20)`. Full velocity (127, `v >= 1`) is exactly 1.0, so full-velocity sessions render bit-identically to before the curve; 64 is -12 dB, 1 is -24 dB, and 0 is silent. The event queue carries the stored velocity; the curve lives only in the pool. `gdsp_velocity_gain` exposes it for tests.
- **Structural params.** A param that only sets the layout of a hit is read from the base params at trigger and is not an LFO target (no green ring in assign mode). A param with a structural and a live part takes the structural part at trigger and modulates only the live part. Each engine below lists its own.
- **Tune slot.** Tonal engines have a Tune knob (semitones, -12 to +12, default 0, shown as signed "st": "+7.0 st"): Waveguide `wg_tune`, KarplusStrong `ks_tune`, Modal `body_tune`, FM2Op / FM4Op `fm_tune`, PhaseDist `pd_tune`, Vosim `vo_tune`, Pulsar `pu_tune`, Scanned `sc_tune`. The sounding pitch is the step's note times `2^(tune / 12)`. The engine table's `tuneSlot` holds semitones; the pool converts it to Hz (`gdsp::tunedHz`) before a voice sees it, so voices read Hz at the same slot index. A trigger with no note plays the fallback note C2 (65.41 Hz) for both pitch and calibrated gain. An LFO on Tune gives vibrato at small depths and sweeps at large ones, around the note (C1 and D1 included). Old `*_pitch` / `body_freq` / `note_hz` values are dropped on load (`ParamMigration`); their LFO bindings move to Tune. TimbreDrift skips the Tune keys, and the randomiser rolls Tune within -7 to +7.
- **Latched cut fades.** Where a structural cut stops a stage whose live decay an LFO can lengthen (DualOscNoise body, MetallicPartials hit end, LayeredTransient tone and air, Modal body and strike), the voice fades that stage into the cut over its last 64 samples (`CutFade`, `DSPCore.h`). The fade latches only once that decay has been modulated in the hit, so unmodulated hits stay bit-identical to the Swift render; modulated hits change slightly (they lose at most 1.5 ms before the cut, instead of clicking).

## Percussion Engines

These engines produce unpitched sounds and do not respond to per-step pitch.

### Kick -- Pitch Sweep Drum

**Technique:** Pitch-dropping sine wave with sub oscillator, Karplus-Strong membrane texture, and transient click. Pre-saturation asymmetric waveshaping for analog character.

**Signal chain:**
1. Sine oscillator with exponential pitch sweep (body_freq * (1 + 2^pitch_drop) -> body_freq, clamped 10-1200 Hz)
2. Short Karplus-Strong burst for membrane texture
3. High-frequency click transient (bandpass filtered noise)
4. Sub-bass sine oscillator
5. Pre-saturation asymmetric waveshaping + tanh saturation
6. High-pass filter

**Parameters (12):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| body_freq | 30-120 | 52 | Fundamental frequency |
| pitch_drop | 1-5 | 2.0 | Pitch sweep multiplier |
| pitch_time | 0.01-0.15 | 0.038 | Sweep duration (seconds) |
| body_decay | 0.05-0.5 | 0.1625 | Body envelope decay |
| click_tone | 800-6000 | 2800 | Click center frequency |
| click_decay | 0.002-0.02 | 0.006 | Click envelope decay |
| click_level | 0-1 | 0.55 | Click mix level |
| sub_level | 0-0.8 | 0.35 | Sub oscillator level |
| drive | 0.5-11 | 2.2 | Saturation drive. This one goes to eleven. |
| asym | 0-1 | 0.0 | Asymmetric waveshaping (pre-saturation bias) |
| tone_fold | 0-1 | 0.0 | Wave-folding amount |
| hp_freq | 10-80 | 28 | High-pass filter cutoff |

**Streamed (C++, B2):** every continuous param is an LFO target. `body_freq` is split: the membrane (Karplus-Strong) pitch comes from the base value at trigger, and the live value drives the body sweep. The click and membrane pink peaks come from `prepare`. The output high-pass runs with double state on both sides (Swift and C++), because a float recursion near z = 1 at low `hp_freq` makes input-dependent noise.

---

### Snare -- Dual Oscillator Noise

**Technique:** Two phase-coupled sine modes simulate top and bottom drum heads. Pink noise bandpass filter simulates snare wire rattle with controllable ring. Shell body resonance adds low-end thump.

**Signal chain:**
1. Two sine oscillators at head_freq and head_freq2, phase-coupled via FM
2. Head ring control scales decay from tight percussive to sustained tonal
3. Shell body mode (two-harmonic sine burst at body_freq and 1.58 x body_freq, cut at 4 x body_decay)
4. Pink noise through bandpass at wire_tone with tonal wire ring
5. Mix heads + wire + body
6. Drive + wave-folding distortion

**Parameters (14):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| head_freq | 80-400 | 177 | Top head frequency |
| head_freq2 | 150-600 | 286 | Bottom head frequency |
| coupling | 0-0.8 | 0.16 | Phase coupling between heads |
| head_decay | 0.01-0.2 | 0.016 | Head envelope decay |
| head_ring | 0-1 | 0.20 | Head tonal ring (0=tight, 1=full ring) |
| wire_decay | 0.04-0.5 | 0.08 | Wire noise decay |
| head_wire | 0.1-0.9 | 0.30 | Wire level in mix |
| wire_tone | 2000-12000 | 4500 | Wire bandpass center |
| wire_ring | 0-1 | 0.18 | Wire tonal ring (0=noise, 1=pitched) |
| body_level | 0-1 | 0.40 | Shell body level |
| body_freq | 60-250 | 120 | Shell body resonance frequency |
| body_decay | 0.01-0.12 | 0.035 | Shell body envelope decay |
| drive | 0.5-5 | 1.4 | Saturation drive |
| fold_amt | 0-0.8 | 0.16 | Wave-folding amount |

**Streamed (C++, B2):** every continuous param is an LFO target. `body_decay` is split: the body cut (`4 x body_decay`) comes from the base value at trigger, and the live value drives the body envelope. Once `body_decay` is modulated, the body fades into its cut (latched cut fade). The wire pink peak comes from `prepare`.

---

### HiHat / Open Hat -- Metallic Partials

**Technique:** Inharmonic partial series based on Bessel function zero-crossing ratios (simulating circular plate vibration modes). Mixed with pink noise carrier.

**Signal chain:**
1. N sine partials at inharmonic frequency ratios from base_freq
2. Each partial has independent decay envelope
3. Pink noise carrier (noise_color controls brightness)
4. Plate mode resonance (optional)
5. Drive distortion

**Parameters (7):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| decay | 0.008-1.2 | 0.038 | Amplitude envelope decay |
| base_freq | 1500-8000 | 7000 | Fundamental frequency |
| tone_partials | 3-10 | 5 | Number of partials (menu) |
| inharmonicity | 0-0.8 | 0.55 | Partial spacing randomness |
| plate_shimmer | 0-1 | 0.08 | Plate resonance amount |
| noise_color | 0-1 | 0.72 | Noise blend, white (0) to pink (1) |
| drive | 0.5-4 | 1.6 | Saturation drive |

**Streamed (C++, B2):** every continuous param is an LFO target; `tone_partials` (the partial count) is a menu and is read at trigger. `decay` is split: the hit length comes from the base value at trigger, and the live value drives the partial, plate, tonal and noise envelopes. Once `decay` is modulated, the tonal + noise sum fades into the hit end (latched cut fade). The pink peak comes from `prepare`. A closed hat chokes a ringing streamed open hat over 180 samples.

---

### Clap -- Four-Stage Layered Transient

**Technique:** Four distinct synthesis stages model the anatomy of a hand clap: initial smack transient, staggered body hits (808-style multi-hit texture), tonal color, and airy room tail. Defaults to a punchy 808 clap; body_spread dials from tight electronic to loose acoustic.

**Signal chain:**
1. Smack: white noise burst + click sine, bandpass at 2 kHz, ~5ms
2. Body: N staggered noise layers (pink+white), bandpass 600-1440 Hz per layer, spread over body_spread ms; each layer lasts 50 ms and fades out over its last 10 ms (raised cosine) instead of a hard cut
3. Tone: pink noise through double-filtered resonant bandpass at tone_freq
4. Air: coloured noise (pink/white blend) + resonant ring at 3.2 kHz, crossfade onset
5. Wave fold + asymmetric saturation + highpass at 120 Hz

**Parameters (13):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| smack_level | 0-1 | 0.8 | Initial transient crack level |
| body_layers | 3-8 | 4 | Number of staggered hits |
| body_spread | 1-80 | 8 | Time spread between layers (ms) |
| body_level | 0-1 | 0.7 | Body hits level |
| tone_freq | 800-3000 | 1200 | Tonal color frequency |
| tone_decay | 0.01-0.12 | 0.04 | Tone decay time |
| tone_level | 0-1 | 0.5 | Tonal color level |
| air_start | 5-80 | 30 | Air tail onset (ms) |
| air_decay | 0.03-0.35 | 0.09 | Room tail decay |
| air_color | 0-1 | 0.6 | Noise color (0=dark pink, 1=bright white) |
| air_level | 0-1 | 0.3 | Room tail level |
| drive | 0.5-6 | 2.0 | Saturation drive |
| fold_amt | 0-0.8 | 0.1 | Wave-folding amount |

**Streamed (C++, B2):** every continuous param is an LFO target except the structural `body_layers`, `body_spread` and `air_start`, which set the layout of the clap and are read at trigger only (no green ring in assign mode; an old binding to them is inactive). `air_decay` is split: the air length comes from the base value at trigger, and the live value drives the air and ring envelopes. The tone stops at a fixed 60 ms. Each body layer fades out over its last 10 ms (raised cosine, 0 on its last sample; `LTLayout::fade`, and the Swift reference alike) inside its 50 ms, so a layer no longer ends in a step (v0.9 known issues: an isolated layer's last 1 ms went from -18.7 dB to -44.8 dB of its loudest 1 ms; 5 ms measured -35.6 dB, held up by the 120 Hz output high-pass ringing; the whole-hit RMS moved -0.019 dB). Once `tone_decay` or `air_decay` is modulated, that stage fades into its cut (latched cut fade). `prepare` supplies the pink peaks of each layer, the tone and the air, and the end state of the tone band-pass's first pass.

---

### Quindar -- Apollo Comm Tone

**Technique:** Pure sine wave burst with bandwidth reduction, coloured noise, mains hum, and vintage transistor distortion. Recreates NASA ground-to-capsule communication tones. Inspired by the AJH Synth Lunar Module.

**Signal chain:**
1. Sine oscillator at tone_freq with linear attack/release ramp
2. Coloured noise (pink/white blend) while tone is active
3. Mains hum bleed (50/60 Hz)
4. Vintage transistor distortion (tanh waveshaping)
5. Bandwidth reduction: highpass (LF cut) + lowpass (HF cut)

**Parameters (10):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| tone_freq | 2475-2525 | 2525 | Tone frequency (2525=intro, 2475=outro) |
| tone_duration | 0.05-0.5 | 0.25 | Tone length in seconds |
| tone_level | 0-1 | 0.35 | Tone output level |
| noise_level | 0-0.6 | 0.15 | Noise addition amount |
| noise_color | 0-1 | 0.4 | Noise character (0=dark pink, 1=bright white) |
| bw_lf_cut | 100-1000 | 300 | Bandwidth LF cutoff (highpass) |
| bw_hf_cut | 1500-8000 | 3400 | Bandwidth HF cutoff (lowpass) |
| distort | 0-1 | 0.1 | Vintage transistor distortion |
| hum_level | 0-0.3 | 0.05 | Mains hum bleed level |
| hum_freq | 50-60 | 60 | Mains frequency (50=EU, 60=US) |

**Streamed (C++, engine 15, post-B5 cleanup):** QuindarTone is the one streamed engine that is not in `SynthEngines.all`; the CAPCOM easter egg (`PatternView.setDisplayName`) is the only way to reach it. It is percussion with one calibration and a 0.5 s hit. `tone_duration` is structural (not an LFO target): it is read at trigger and sets the tone length and the pink-noise normalisation peak, which `prepare` precomputes into `aux[0]`. Every other param is an LFO target. White noise is stream 0 and pink noise stream 1, both drawn on every tone sample; they are added only while the live `noise_level` is above 0.001. The tone and the hum run on double phase accumulators, and the filters are float biquads re-tuned every 16 samples. Worst fidelity against the seeded Swift render is -71.09 dB RMS (peak 0.0 dB). Click sweeps prove only `tone_level` (noise zeroed for the sweeps); `smoothingWired` covers the rest.

---

## Tonal Engines

These engines follow the per-step note, offset by their Tune knob. On the bass track, each step plays the note set in the pitch editor. They can be used on any track.

### KarplusStrong -- Plucked String

**Technique:** Karplus-Strong delay line for notes above 80 Hz, switching to additive synthesis for sub-bass frequencies. Bend drops the whole sound (string, additive partials, harmonics and sub) from up to two octaves above the note onto the note. Sub oscillator adds fundamental weight, an octave below the note or at it.

**Signal chain:**
1. Karplus-Strong string (IIR feedback loop with brightness filter)
   - Below 80 Hz: switches to additive synthesis (avoids long delay lines)
2. Bend on the whole sound: pitch(t) = note * 2^((ks_bend / 12) * exp(-t / bend_time)), applied to the string length, the additive partials, the harmonics and the sub
3. Sub-bass sine oscillator
4. Harmonic partials (2nd and 3rd harmonics)
5. Lowpass filter at lp_cutoff
6. Asymmetric saturation + drive
7. Body decay envelope

**Parameters (14):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| ks_tune | -12 to +12 st | 0 | Tune in semitones around the step's note |
| ks_bend | 0-24 | 13 | Bend: semitones above the note at the attack |
| bend_time | 0.01-0.1 | 0.038 | Bend duration (seconds) |
| ks_ring | 0.05-8 | 4.0 | Ring: 60 dB decay time of the string (seconds), knob curve 2 |
| ks_brightness | 0.3-1 | 0.72 | KS loop lowpass; on the additive voice, partial k is scaled by brightness^(k-1) |
| ks_loop_drive | 0-1 | 0.15 | In-loop saturation (string) and additive-voice saturation |
| sub_level | 0-0.8 | 0.42 | Sub oscillator level |
| sub_decay | 0.1-1 | 0.45 | Sub envelope decay |
| sub_octave | -1 OCT / NOTE | -1 OCT | Sub oscillator an octave down or at the note (discrete) |
| body_decay | 0.1-0.8 | 0.30 | Body envelope decay |
| harmonics | 0-0.5 | 0.18 | 2nd and 3rd harmonic level |
| drive | 0.5-6 | 1.9 | Saturation drive |
| asym | 0-0.8 | 0.35 | Asymmetric distortion |
| lp_cutoff | 200-8000 | 1400 | Lowpass filter cutoff |


**Streamed (C++, B3, reworked with Tune):** every continuous param is an LFO target except `sub_octave` (discrete, read at trigger). `ks_tune` is the Tune slot (`note_hz` stays only the per-note key the Swift reference injects). The algorithm is chosen once at trigger from the trigger pitch and kept for the hit: KS delay loop at 80 Hz and above (notes E2-B3 at Tune 0; the voice choice uses the tuned trigger pitch), additive below (C1-D2). The pitch is `p(t) = note * 2^(tune/12) * 2^((bend/12) exp(-t/bend_time))`, clamped 20-4000 Hz, and moves the string length (always fractional, slewed, target recomputed per sample), the additive sine frequencies (a `double` phase accumulator), the harmonics and the sub. **Ring** sets the loop gain `10^(-3 / (ring * p))` per sample (60 dB decay in `ring` seconds) on the string, and the partial decays `exp(-6.91 t / (ring / sqrt(k)))` on the additive voice, so it is audible on every note. The in-loop drive is normalised to a maximum slope of 1, `(tanh(g x + b) - tanh(b)) / g` with `g = 1 + 4 ld`, `b = 0.25 ld`, so Ring (times the loop filter) alone decides whether the string sustains and any Loop Drive is stable; the default string no longer self-sustains. **Brightness** and **Loop Drive** act on low notes too: brightness tilts the additive partials, loop drive saturates the additive sum. The additive voice's old fixed 0.985 scale is gone. `prepare` supplies the pink peak of noise stream 0 over the 1 s hit (`aux[0]`). The fixed 22 Hz output high-pass runs with double state on both sides (`HighpassD` in `DSPCore.h`, Swift `highpassDouble`).

---

### Modal -- Struck Object Resonance

**Technique:** Additive synthesis with tunable sinusoidal modes. A noise burst strike excites a bank of decaying sine oscillators whose frequencies follow a controllable harmonic/inharmonic series. Produces bells, woodblocks, metallic percussion, and pitched tones.

**Signal chain:**
1. Strike: white noise burst bandpass filtered at strike_freq
2. Body: sum of N sinusoidal modes at frequencies note * n^body_spread + inharm * n^2 * note
3. Higher modes decay faster (decay / (1 + (n - 1) * 0.3)) and are quieter (1/n)
4. Asymmetric saturation + highpass

**Parameters (10):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| strike_freq | 100-12000 | 440 | Strike noise center frequency |
| strike_decay | 0.001-0.2 | 0.008 | Strike envelope decay |
| strike_level | 0-1 | 0.7 | Strike mix level |
| body_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| body_decay | 0.03-1.0 | 0.15 | Body resonance decay |
| body_modes | 2-8 | 4 | Number of resonant modes |
| body_spread | 1.0-3.0 | 1.4 | Frequency spread exponent (1=harmonic, >1=metallic) |
| body_inharm | 0-0.1 | 0.02 | Inharmonicity factor |
| drive | 0.5-11 | 1.5 | Saturation drive |
| hp_freq | 20-800 | 40 | Highpass cutoff |

**Streamed (C++, B3):** every continuous param is an LFO target except the structural `body_modes` (the mode count, read at trigger; no green ring in assign mode). `body_tune` is the Tune slot (see Tune slot above). `body_decay` is split: the body length (`5 x body_decay`) comes from the base value at trigger, and the live value drives the mode envelopes. The strike stops at a fixed 30 ms. Once `body_decay` or `strike_decay` is modulated, that stage fades into its cut (latched cut fade). The strike stage always runs and is added while the live `strike_level` is above 0.001, so an LFO can raise a strike from a base of 0. Mode sines use a `double` phase accumulator (bit-exact with the Swift `sin(Float(i) * w)` while the pitch is constant). The output high-pass runs with double state on both sides.

---

### FM2Op -- 2-Operator FM Synthesis

**Technique:** Classic Yamaha-style FM with 4 routing algorithms and TX81Z waveform subset. Two operators with independent frequency ratios, waveforms, and envelopes. Self-feedback on Op2 for richer harmonics.

**Algorithms:**
| # | Routing | Description |
|---|---------|-------------|
| 1 | Op2 -> Op1 | Serial FM -- classic modulator/carrier |
| 2 | Op2(fb) -> Op1 | Serial + Op2 self-feedback |
| 3 | Op1 + Op2 | Parallel -- additive |
| 4 | Op1 + Op2(fb) | Parallel + Op2 feedback |

**Waveforms (per operator):**
| # | Waveform | Character |
|---|----------|-----------|
| 0 | Sine | Pure, clean FM |
| 1 | Half sine | Brighter, even harmonics |
| 2 | Abs sine | Octave up, even harmonics |
| 3 | Squared sine | Softer, mellower |

**Parameters (14):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| fm_algo | 1-4 | 1 | Algorithm number |
| fm_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| fm_attack | 0.001-0.05 | 0.003 | Attack ramp time |
| fm_drive | 0.5-11 | 1.5 | Output saturation drive |
| fm_hp | 20-400 | 30 | Highpass filter cutoff |
| op1_freq | 0.5-16 | 1.0 | Op1 frequency ratio |
| op1_wave | 0-3 | 0 | Op1 waveform |
| op1_level | 0-1 | 1.0 | Op1 output level |
| op1_decay | 0.01-2 | 0.3 | Op1 amplitude decay |
| op2_freq | 0.5-16 | 2.0 | Op2 frequency ratio |
| op2_wave | 0-3 | 0 | Op2 waveform |
| op2_level | 0-1 | 0.8 | Op2 output / mod depth |
| op2_decay | 0.01-2 | 0.2 | Op2 amplitude decay |
| op2_feedback | 0-1 | 0 | Op2 self-feedback |

**Streamed (C++, B4):** every continuous param is an LFO target. `fm_tune` is the Tune slot (see Tune slot above). `fm_algo`, `op1_wave` and `op2_wave` are held per hit (a ringing hit keeps its algorithm and waves; out-of-range values clamp to the nearest valid one). Operator decays are exact decays (`ExactDecay`, bit-exact until a decay LFO moves, then a latched envelope with no level jump). An `fm_attack` LFO acts only during the attack ramp (`AttackRamp`) and never re-attacks. Op2 feedback at full depth (algorithms 2 and 4) is chaotic, so the operator loop mirrors the Swift float phase arithmetic sample for sample.

---

### FM4Op -- 4-Operator FM Synthesis

**Technique:** Inspired-by-TX81Z 4-op FM. Four operators with independent
frequency ratios, waveforms, AD envelopes, and self-feedback. Eight static
routing graphs cover the timbral range from linear-chain bass through
parallel-additive bell. Operators iterate in topological order 4 -> 1 each
sample so source ops are always available when consumed.

**Algorithms (8):**
| # | Edges | Carriers | Sound |
|---|---|---|---|
| 1 | 4->3, 3->2, 2->1 | {1} | Linear chain -- brightest serial FM, brassy / lead |
| 2 | 4->2, 3->2, 2->1 | {1} | Stacked mods -- two mods sum into Op2 then chain |
| 3 | 4->3, 3->1, 2->1 | {1} | Dual mod path -- thick / detuned-feeling |
| 4 | 4->3, 2->1 | {1, 3} | Two pairs -- DX7 EP gesture |
| 5 | 4->1, 3->1, 2->1 | {1} | Triple mod, one carrier -- dense |
| 6 | 4->3 | {1, 2, 3} | One mod, three carriers -- additive + sparkle |
| 7 | 3->2 | {1, 2, 4} | Mid mod -- single-mod, three-carrier |
| 8 | (none) | {1,2,3,4} | Full additive -- bell, organ cluster |

**Waveforms (per operator, 8):**

The first 4 indices match FM2Op so a hypothetical preset migration would
preserve character on those slots.

| # | Waveform | Character |
|---|---|---|
| 0 | Sine | Pure |
| 1 | Half Sine | Bright, even harmonics |
| 2 | Abs Sine | Octave up, even harmonics |
| 3 | Squared | Sine^2 -- mellow, smoothed |
| 4 | Quarter Sine | Sharp, very bright |
| 5 | Alt Sine | PWM character |
| 6 | Half Sine Sq | Soft, even harmonics |
| 7 | Abs Sine Sq | Same wave as Squared (abs(sin)^2 = sin^2) |

**Parameters (28):**
| Parameter | Range | Default | Description |
|---|---|---|---|
| fm_algo | 1-8 | 1 | Algorithm |
| fm_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| fm_drive | 0.5-11 | 2.0 | Output saturation |
| fm_hp | 20-400 | 30 | Highpass cutoff (Hz) |
| op{1..4}_freq | 0.5-16 | 1.0 / 1.0 / 3.0 / 7.0 | Pitch ratio |
| op{1..4}_wave | 0-7 | 0 | Waveform |
| op{1..4}_level | 0-1 | 1.0 / 0.85 / 0.6 / 0.4 | Output / mod-depth level |
| op{1..4}_attack | 0.001-0.5 | 0.002 / 0.001 / 0.001 / 0.001 | Attack ramp (s) |
| op{1..4}_decay | 0.01-2 | 0.5 / 0.18 / 0.08 / 0.04 | Exp decay (s) |
| op{1..4}_feedback | 0-1 | 0 / 0 / 0 / 0.5 | Self-feedback |

Default patch: algo 1 linear chain, cascading decays (Op4 dies fastest at
0.04 s, Op2 holds the harmonic body at 0.18 s, Op1 sustains the carrier
at 0.5 s) plus Op4 self-feedback at 0.5. Sound: punchy "Solid Bass" /
"Lately Bass" archetype -- metallic attack click decaying into a clean
fundamental.

**Streamed (C++, B4):** every continuous param is an LFO target. `fm_tune` is the Tune slot (see Tune slot above). `fm_algo` and the four wave menus are held per hit (a ringing hit keeps its algorithm and waves; out-of-range values clamp to the nearest valid one). Operator decays are exact decays (`ExactDecay`, bit-exact until a decay LFO moves, then a latched envelope with no level jump). An `op{n}_attack` LFO acts only during that operator's attack ramp (`AttackRamp`) and never re-attacks. Operator feedback at full depth is chaotic, so the operator loop mirrors the Swift float phase arithmetic sample for sample.

---

### Waveguide -- Delay-Line Loop

**Technique:** A single forward delay line one cycle of the note long, closed into a loop through a one-pole lowpass, a damping gain and a one-sample backward return. Configurable exciter, scattering loss and nonlinear feedback produce sounds from plucked strings to blown pipes to distorted feedback textures.

**Signal chain:**
1. Exciter written into the line at the configurable position
2. Fractional read of the line -> one-pole lowpass (brightness) -> damping gain, returned through a one-sample backward stage
3. Scatter loss, then optional nonlinearity (tanh blend + darkening filter) with a clip at 0.95, written back into the line (loop)
4. Body resonance bandpass at pitch, blended by body; wet/dry mix against the raw exciter
5. Output: highpass, then normalise (fixed per-note gain), then saturation, then x0.5 level match

**Streamed:** Waveguide is the first engine rendered live by the C++ core (`Sources/GroovyDSP/`, `GroovyDSP`) as a live voice in the streaming pool. The setup publisher calibrates it: one gain per note (`1 / pre-saturation peak`, taken over 44100 samples, fixed per voice so a knob drag never changes a ringing voice's level), published to the audio thread. With no LFO bound it matches the Swift `WaveguideEngine.render` (fidelity tests). Every continuous parameter is an LFO target ("Sound" section of the binding menu), so it can sweep inside a hit. Body bandpass and highpass coefficients are recomputed every 16 samples; brightness, damping, scatter, nonlin, body, drive, hp and mix are ramped per sample; pitch and detune glide the delay length by at most 0.5 samples per sample. Once a voice's pitch or detune has been modulated it keeps the exact fractional delay length until it ends (an unmodulated voice uses the Swift reference's truncated integer length), so an LFO passing exactly 0 does not blip the pitch. A voice that reaches its 1 s maximum length fades linearly over its last 64 samples, like the Swift render's trim fade. `wg_excite_time` and `wg_position` shape the exciter and are read at trigger time only, so an LFO on them is sampled at each trigger: it changes each new hit, not a ringing one (fixed in B2, ruling H; before, the trigger ignored the LFO offset). Noise exciters use a seeded RNG (hashed SplitMix64); each hit takes the next seed of the track's 4-seed bank (see "Seed and noise streams" above). Switching a track off Waveguide publishes the new engine's setup, and the next hit plays it. See `docs/plans/2026-10-12-realtime-voices-b1-design.md`.

**Exciter types:**
| # | Type | Character |
|---|------|-----------|
| 0 | Noise Burst | Plucked/struck, broadband |
| 1 | Impulse | Sharp click, metallic |
| 2 | Filtered Noise | Breathy, blown, pipe-like |
| 3 | Sine Burst | Tonal strike, bell-like |

**Parameters (13):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| wg_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| wg_excite | 0-3 | 0 | Exciter type |
| wg_excite_time | 0.0005-0.1 | 0.005 | Exciter duration |
| wg_brightness | 0.05-1 | 0.7 | Junction B lowpass (1=bright) |
| wg_damping | 0.8-0.9999 | 0.98 | Loop feedback / sustain |
| wg_scatter | 0-1 | 0.1 | Junction A scattering |
| wg_nonlin | 0-1 | 0 | Feedback nonlinearity |
| wg_detune | 0-0.1 | 0 | Forward/backward length asymmetry |
| wg_position | 0.01-0.99 | 0.5 | Exciter injection point |
| wg_body | 0-1 | 0.2 | Body resonance mix |
| wg_drive | 0.5-11 | 1.5 | Output saturation |
| wg_hp | 10-800 | 30 | Highpass cutoff |
| wg_mix | 0-1 | 0.8 | Wet/dry mix |

---

### VOSIM -- Vocal Formant Pulses

**Technique:** Werner Kaegi's Voice Simulation method. A train of squared-sine pulses at a formant frequency repeats at the fundamental pitch rate. The gap between bursts creates the pitch. Two formants allow vowel-like sounds (ah, ee, oo, eh).

**Signal chain:**
1. Per pitch period: burst of N sin^2 pulses at formant1 frequency
2. Parallel burst at formant2 frequency (scaled by f2_level)
3. Pulses decay in amplitude across the burst
4. Brightness raises pulse shape to a power for sharper harmonics
5. Gap fill at low density settings
6. Saturation + highpass

**Parameters (12):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| vo_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| vo_formant1 | 200-5000 | 800 | First formant frequency |
| vo_formant2 | 150-8000 | 1200 | Second formant frequency |
| vo_f2_level | 0-1 | 0.4 | Second formant mix |
| vo_pulses | 1-16 | 4 | Pulses per burst |
| vo_pulse_decay | 0.1-1 | 0.7 | Amplitude decay across pulses |
| vo_brightness | 0-1 | 0.5 | Pulse shaping power |
| vo_body_decay | 0.05-1 | 0.25 | Overall amplitude decay |
| vo_noise | 0-0.5 | 0.05 | Breathy noise level |
| vo_drive | 0.5-11 | 1.5 | Output saturation |
| vo_hp | 20-400 | 40 | Highpass cutoff |
| vo_density | 0-1 | 0.9 | Burst/silence ratio |

**Streamed (C++, B5):** every continuous param is an LFO target (no structural params, no menus). `vo_tune` is the Tune slot (see Tune slot above). The burst layout latches once per pitch period, as the Swift render computes it per period: when the period counter returns to 0 the voice latches the period (from the tuned pitch), both formant pulse lengths, the pulse count and the gap-fill burst length from the smoothed live values. So a Tune or formant LFO moves in whole-sample period steps (about 2.5 cents at C2, 10 cents at C4), and `vo_pulses` steps through whole pulse counts. `vo_f2_level`, `vo_pulse_decay`, `vo_brightness`, `vo_body_decay`, `vo_noise`, `vo_density`, `vo_drive` and `vo_hp` act per sample. Pulses are computed in closed form from their index in the period (no pulse buffer). Formant 1 noise draws from stream 0 and formant 2 noise from stream 1, only while the live noise level is above 0.001. The output high-pass runs with double state on both sides.

---

### Pulsar -- Periodic Burst Synthesis

**Technique:** Curtis Roads' Pulsar synthesis. A short windowed waveform (pulsaret) repeats at the fundamental frequency, occupying only a fraction of each period (duty cycle). As duty shrinks, the harmonic spectrum explodes. The pulsaret shape and formant control define the timbre.

**Signal chain:**
1. Per pitch period: render pulsaret of period * duty * width samples
2. Pulsaret = windowed oscillator (sine/gaussian/triangle/square window)
3. Internal oscillator blends between pitch-locked and formant frequency
4. Masking LFO modulates duty cycle for timbral tremolo
5. Brightness lowpass + saturation + highpass

**Pulsaret shapes:**
| # | Shape | Character |
|---|-------|-----------|
| 0 | Windowed Sine | Smooth, vocal-like |
| 1 | Gaussian | Soft, round |
| 2 | Triangle | Brighter, edgy |
| 3 | Square | Harsh, maximum harmonics |

**Parameters (13):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| pu_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| pu_duty | 0.05-1 | 0.4 | Duty cycle |
| pu_shape | 0-3 | 0 | Pulsaret window shape |
| pu_formant | 200-8000 | 1000 | Internal oscillator frequency |
| pu_formant_mix | 0-1 | 0.5 | Pitch-locked vs formant blend |
| pu_masking | 0-1 | 0 | Duty cycle LFO modulation depth |
| pu_mask_rate | 0.5-20 | 3 | Masking LFO rate (Hz) |
| pu_body_decay | 0.05-1 | 0.3 | Overall amplitude decay |
| pu_brightness | 0-1 | 0.6 | Post-filter brightness |
| pu_noise | 0-0.5 | 0.03 | Noise in pulsaret |
| pu_drive | 0.5-11 | 1.5 | Output saturation |
| pu_hp | 20-400 | 30 | Highpass cutoff |
| pu_width | 0.5-2 | 1.0 | Pulsaret window width multiplier |

**Streamed (C++, B5):** every continuous param is an LFO target. `pu_tune` is the Tune slot (see Tune slot above). `pu_shape` is held per hit (out-of-range values clamp to the nearest shape). The pulsaret layout latches once per pitch period: the period, the masked duty, the width, the formant, the formant mix, the masking depth and rate, and the pulsaret length are latched from the smoothed live values when the period counter returns to 0, so LFOs on these move in steps at the period rate (pitch in whole-sample period steps). `pu_body_decay`, `pu_brightness`, `pu_noise`, `pu_drive` and `pu_hp` act per sample. The window and oscillator are computed in closed form at each sample of the period (no pulse buffer). Noise draws from stream 0 while the live noise level is above 0.001. The brightness low-pass is a float biquad on both sides; the output high-pass runs with double state on both sides.

---

## Percussion Engines (continued)

### Stochastic -- Xenakis Probability Synthesis

**Technique:** Iannis Xenakis-inspired synthesis where each sample is drawn from a probability distribution. Control points are generated at a configurable density and interpolated. The result ranges from smooth noise to harsh digital crackle depending on distribution, interpolation, and processing.

**Signal chain:**
1. Generate control points from probability distribution at density rate
2. Interpolate between points (6 modes)
3. Bit crush (optional)
4. Resonant bandpass (optional)
5. Wave fold + highpass + saturation

**Distributions:**
| # | Distribution | Character |
|---|-------------|-----------|
| 0 | Uniform | Flat, even -- wind, hiss |
| 1 | Gaussian | Bell curve -- natural, organic |
| 2 | Cauchy | Heavy tails -- crackle, spikes |
| 3 | Logistic | Gritty, textured |

**Interpolation modes:**
| # | Mode | Character |
|---|------|-----------|
| 0 | None | Sample-and-hold -- digital, harsh |
| 1 | Linear | Angular, gritty |
| 2 | Cubic | Smooth, flowing |
| 3 | Sinusoidal | Wobbly, liquid |
| 4 | Exponential | Percussive, spiky |
| 5 | Drunk | Chaotic, unpredictable |

**Parameters (13):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| st_density | 20-12000 | 2000 | Control points per second |
| st_dist | 0-3 | 1 | Probability distribution |
| st_interp | 0-5 | 1 | Interpolation mode |
| st_walk | 0-1 | 0.3 | Random walk constraint |
| st_step | 0.1-2 | 0.6 | Maximum step size |
| st_resonance | 0-1 | 0 | Bandpass resonance amount |
| st_res_freq | 100-8000 | 1000 | Resonance center frequency |
| st_body_decay | 0.02-1 | 0.15 | Amplitude envelope decay |
| st_chaos | 0-1 | 0.3 | Distribution mutation rate |
| st_crush | 0-1 | 0 | Bit reduction |
| st_drive | 0.5-11 | 1.5 | Output saturation |
| st_hp | 20-800 | 40 | Highpass cutoff |
| st_fold | 0-1 | 0 | Wave-folding amount |

**Streamed (C++, B5):** every continuous param is an LFO target; `st_dist` and `st_interp` are held per hit. Control points are generated lazily into a four-point ring, two points ahead of playback, from stream 0 (chaos, then the distribution draw, per point); the Drunk wobble draws from stream 1. The voice counts samples within the current point segment and re-reads the samples-per-point from the live `st_density` at each segment boundary, so a density LFO changes the point rate from the next point on, without a jump in position. Once the live samples-per-point differs from its trigger value, the end-of-hit clamp on the point index is lifted, so a faster density never runs out of points. `st_walk`, `st_step` and `st_chaos` act when a point is generated; `st_body_decay`, `st_crush` (steps through quantiser levels), `st_resonance`, `st_res_freq`, `st_fold`, `st_hp` and `st_drive` act per sample. The resonant band-pass runs on every sample and is mixed in while the live resonance is above 0.01, so its state stays continuous under an LFO. The output high-pass runs with double state on both sides.

---

## Tonal Engines (continued)

### PhaseDist -- CZ-Style Phase Distortion

**Technique:** Casio CZ-inspired synthesis. A cosine wavetable is read with a distorted phase index. The distortion function warps the linear phase into nonlinear curves, morphing the waveshape from pure cosine into saw, square, pulse, or resonant peaks. PD envelope sweeps distortion from bright attack to mellow sine. Dual oscillator lines with ring modulation.

**Signal chain:**
1. Phase accumulator at pitch frequency
2. Distortion function warps linear phase
3. Cosine lookup at warped phase
4. Distortion amount decays via PD envelope (timbral sweep)
5. Second line with independent waveform and detune
6. Ring modulation crossfade between lines
7. Brightness lowpass + saturation + highpass

**Distortion waveforms (10):**
| # | Waveform | Character |
|---|----------|-----------|
| 0 | Sawtooth | Bright, buzzy |
| 1 | Square | Hollow, woody |
| 2 | Pulse | Thin, nasal |
| 3 | Double Sine | Octave-up, bell-like |
| 4 | Saw-Pulse | Complex, reedy |
| 5 | Resonance 1 | Formant peak, vocal |
| 6 | Resonance 2 | Sharper resonance |
| 7 | Resonance 3 | Extreme resonance |
| 8 | Fractal | Glitchy, digital artifacts |
| 9 | Staircase | Lo-fi, 8-bit quantized |

**Parameters (14):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| pd_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| pd_wave1 | 0-9 | 0 | Line 1 waveform |
| pd_dist1 | 0-1 | 0.5 | Line 1 distortion |
| pd_dist_decay | 0.01-2 | 0.3 | Distortion envelope decay |
| pd_wave2 | 0-9 | 3 | Line 2 waveform |
| pd_dist2 | 0-1 | 0.3 | Line 2 distortion |
| pd_detune | 0-0.05 | 0.005 | Line 2 detune |
| pd_line2_level | 0-1 | 0.3 | Line 2 mix |
| pd_ring | 0-1 | 0 | Ring modulation |
| pd_body_decay | 0.05-2 | 0.4 | Amplitude decay |
| pd_brightness | 0-1 | 0.7 | Post lowpass |
| pd_drive | 0.5-11 | 1.5 | Output saturation |
| pd_hp | 20-400 | 30 | Highpass cutoff |
| pd_res_freq | 0.5-8 | 2.0 | Resonance multiplier (waveforms 5-7) |

**Streamed (C++, B4):** every continuous param is an LFO target (no structural params). `pd_tune` is the Tune slot (see Tune slot above). The wave menus (`pd_wave1`, `pd_wave2`) are held per hit; a hit already ringing keeps its waves, and out-of-range values clamp to the nearest valid wave. The body and distortion envelopes are exact decays (`ExactDecay`): bit-exact with the Swift render until a decay LFO moves, then a latched envelope changes rate without a level jump. Staircase (wave 9) and Fractal (wave 8) step through shapes as the distortion amount moves, so a `pd_dist1` / `pd_dist2` / `pd_dist_decay` LFO on those waves steps audibly. The output high-pass runs with double state on both sides; the brightness low-pass is a float biquad on both.

---

### Scanned -- Mass-Spring Network

**Technique:** Bill Verplank / Max Mathews scanned synthesis. A chain of masses connected by springs is simulated. The displacement of the chain is scanned as a wavetable at the pitch frequency. The wavetable evolves as the physics simulation runs, producing naturally morphing timbres.

**Signal chain:**
1. Initialize mass chain with selected shape
2. Physics simulation: spring forces, velocity damping, optional nonlinearity
3. Scan mass positions as wavetable at pitch rate
4. Brightness lowpass + saturation + highpass

**Initial shapes (8):**
| # | Shape | Character |
|---|-------|-----------|
| 0 | Pluck | Single mass displaced |
| 1 | Hammer | Gaussian group displaced |
| 2 | Noise | Random per mass |
| 3 | Sine | Smooth wave |
| 4 | Square | Half up, half down |
| 5 | Sawtooth | Linear ramp |
| 6 | Impulse Train | Multiple spikes |
| 7 | Spiral | Sine with increasing amplitude |

**Parameters (13):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| sc_tune | -12 to +12 | 0 | Tune in semitones around the step's note |
| sc_shape | 0-7 | 0 | Initial shape |
| sc_masses | 16-128 | 32 | Number of masses |
| sc_stiffness | 0.01-1 | 0.3 | Spring constant |
| sc_damping | 0.99-0.9999 | 0.998 | Energy retention |
| sc_strike | 0-1 | 0.8 | Initial displacement |
| sc_strike_pos | 0.01-0.99 | 0.25 | Strike position on chain |
| sc_nonlin | 0-0.5 | 0 | Spring nonlinearity |
| sc_body_decay | 0.05-2 | 0.5 | Amplitude decay |
| sc_brightness | 0-1 | 0.7 | Post lowpass |
| sc_drive | 0.5-11 | 1.5 | Output saturation |
| sc_hp | 20-400 | 30 | Highpass cutoff |
| sc_sim_speed | 0.5-4 | 1.0 | Simulation speed |

**Streamed (C++, B5):** every continuous param is an LFO target except the structural `sc_masses` (the chain size, read at trigger; no green ring in assign mode). `sc_tune` is the Tune slot (see Tune slot above). `sc_shape` is held per hit. `sc_strike` and `sc_strike_pos` only shape the initial displacement, so they are trigger-time targets: an LFO on them changes each new hit, not a ringing one. `sc_stiffness`, `sc_damping`, `sc_nonlin`, `sc_body_decay`, `sc_brightness`, `sc_drive`, `sc_hp` and `sc_sim_speed` act inside a hit; the voice counts down to the next physics step and reloads the interval `max(1, Int(8 / sim_speed))` from the live value at each step. The physics step is three scalar loops on both sides (forces, velocities, positions with the clip), so the chain is bit-exact with the Swift render unmodulated (the scalar loops are also bit-identical to the old vDSP code). The Noise shape draws its initial displacement from stream 0 at trigger. The brightness low-pass is a float biquad; the output high-pass runs with double state on both sides.

---

## Shared DSP Primitives

All DSP is implemented in native Swift in the `DSP/` directory.

| Function | File | Description |
|----------|------|-------------|
| `BiquadFilter.lowpass/highpass/bandpass` | DSPFilters.swift | Biquad IIR filters with configurable cutoff/Q |
| `expDecayEnvelope(into:)` | DSPEnvelope.swift | Exponential decay envelope |
| `whiteNoise` / `pinkNoise` | DSPNoise.swift | Noise generators (Paul Kellet IIR for pink) |
| `asymmetricSaturation` | DSPSaturation.swift | Asymmetric tanh waveshaping |
| `waveFold` | DSPSaturation.swift | Soft wave-folding distortion |
| `karplusStrong` | DSPKarplus.swift | KS delay line synthesis |
| `normalize` | DSPUtils.swift | Normalize to peak +/-1 |
