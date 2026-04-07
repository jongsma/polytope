# Synthesis Engines

The answer to life, the universe, and everything may be 42, but the answer to a good kick drum is 52 Hz with a pitch drop of 3.8.

---

## Percussion Engines

These engines produce unpitched sounds and do not respond to per-step pitch.

### Kick -- Membrane Waveguide

**Technique:** Pitch-dropping sine wave + Karplus-Strong membrane texture + transient click + sub oscillator. FM modulator adds analog warmth.

**Signal chain:**
1. Sine oscillator with exponential pitch sweep (body_freq -> body_freq * pitch_drop)
2. Short Karplus-Strong burst for membrane texture
3. High-frequency click transient (bandpass filtered noise)
4. Sub-bass sine oscillator
5. Asymmetric saturation + drive
6. High-pass filter to remove DC offset

**Parameters (12):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| body_freq | 30-120 | 52 | Fundamental frequency |
| pitch_drop | 1-5 | 3.8 | Pitch sweep multiplier |
| pitch_time | 0.01-0.15 | 0.038 | Sweep duration (seconds) |
| body_decay | 0.1-1.2 | 0.32 | Body envelope decay |
| click_tone | 800-6000 | 2800 | Click center frequency |
| click_decay | 0.002-0.02 | 0.006 | Click envelope decay |
| click_level | 0-1 | 0.55 | Click mix level |
| sub_level | 0-0.8 | 0.35 | Sub oscillator level |
| drive | 0.5-11 | 2.2 | Saturation drive. This one goes to eleven. |
| asym | 0-1 | 0.4 | Asymmetric waveshaping (pre-saturation bias) |
| tone_fold | 0-1 | 0.0 | Wave-folding amount |
| hp_freq | 10-80 | 20 | High-pass filter cutoff |

---

### Snare -- Coupled Membrane Oscillators

**Technique:** Two phase-coupled sine modes simulate top and bottom drum heads. Pink noise bandpass filter simulates snare wire rattle. Shell body resonance adds low-end thump.

**Signal chain:**
1. Two sine oscillators at head_freq and head_freq2, phase-coupled
2. Shell body mode (low sine burst)
3. Pink noise -> bandpass filter at wire_tone -> envelope
4. Mix heads + wire + body
5. Drive + wave-folding distortion

**Parameters (10):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| head_freq | 80-400 | 195 | Top head frequency |
| head_freq2 | 150-600 | 312 | Bottom head frequency |
| coupling | 0-0.8 | 0.28 | Phase coupling between heads |
| head_decay | 0.01-0.2 | 0.048 | Head envelope decay |
| wire_decay | 0.04-0.5 | 0.14 | Wire noise decay |
| wire_mix | 0.1-0.9 | 0.58 | Wire level in mix |
| wire_tone | 2000-12000 | 5800 | Wire bandpass center |
| body_mode | 0-0.5 | 0.15 | Shell body level |
| drive | 0.5-5 | 1.6 | Saturation drive |
| fold_amt | 0-0.8 | 0.2 | Wave-folding amount |

---

### HiHat / Open Hat -- Inharmonic Plate Resonator

**Technique:** Inharmonic partial series based on Bessel function zero-crossing ratios (simulating circular plate vibration modes). Mixed with pink noise carrier. HiHat and OpenHat use the same engine -- only decay differs.

**Signal chain:**
1. N sine partials at inharmonic frequency ratios from base_freq
2. Each partial has independent decay envelope
3. Pink noise -> bandpass filter (noise_color controls bandwidth)
4. Plate mode resonance (optional)
5. Drive distortion
6. Exponential amplitude envelope (short for hihat, long for openhat)

**Parameters (7, shared by both):**
| Parameter | Range (hihat) | Range (openhat) | Default | Description |
|-----------|---------------|-----------------|---------|-------------|
| decay | 0.008-0.18 | 0.05-1.2 | 0.038/0.25 | Amplitude envelope |
| base_freq | 1500-8000 | 1500-8000 | 7000 | Fundamental frequency |
| n_partials | 3-10 | 3-10 | 5 | Number of partials |
| inharmonicity | 0-0.8 | 0-0.8 | 0.55 | Partial spacing randomness |
| plate_mode | 0-1 | 0-1 | 0.08 | Plate resonance amount |
| noise_color | 0-1 | 0-1 | 0.72 | Pink noise brightness |
| drive | 0.5-4 | 0.5-4 | 1.6 | Saturation drive |

---

### Clap -- Four-Stage Layered Transient

**Technique:** Four distinct synthesis stages model the anatomy of a hand clap: initial smack transient, staggered body hits (808-style multi-hit texture), tonal color, and airy room tail. Defaults to a punchy 808 clap; body_spread dials from tight electronic to loose acoustic.

**Signal chain:**
1. Smack: white noise burst, bandpass at 1.5 kHz, ~2ms decay
2. Body: N staggered noise layers (pink+white), bandpass ~1 kHz, spread over body_spread ms
3. Tone: pink noise through narrow resonant bandpass at tone_freq
4. Air: highpassed white noise tail (2 kHz cutoff) with long decay
5. Wave fold + asymmetric saturation + highpass at 120 Hz

**Parameters (11):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| smack_level | 0-1 | 0.8 | Initial transient crack level |
| body_layers | 3-8 | 4 | Number of staggered hits |
| body_spread | 1-25 | 8 | Time spread between layers (ms) |
| body_level | 0-1 | 0.7 | Body hits level |
| tone_freq | 800-3000 | 1200 | Tonal color frequency |
| tone_decay | 0.01-0.12 | 0.04 | Tone decay time |
| tone_level | 0-1 | 0.5 | Tonal color level |
| air_decay | 0.03-0.25 | 0.09 | Room tail decay |
| air_level | 0-1 | 0.3 | Room tail level |
| drive | 0.5-4 | 2.0 | Saturation drive |
| fold_amt | 0-0.8 | 0.1 | Wave-folding amount |

---

## Tonal Engines

These engines respond to per-step pitch via `note_hz`. On the bass track, each step plays the note set in the pitch editor. They can be used on any track.

### Bass -- Adaptive Karplus-Strong

**Technique:** Karplus-Strong waveguide for notes above 80 Hz, switching to additive synthesis for sub-bass frequencies. Pitch bend on attack. Sub oscillator adds fundamental weight.

**Signal chain:**
1. Karplus-Strong string (IIR feedback loop with brightness filter)
   - Below 80 Hz: switches to additive synthesis (faster, avoids long delay lines)
2. Pitch bend on attack (exponential sweep over bend_time)
3. Sub-bass sine oscillator
4. Harmonic partials (odd harmonics)
5. Lowpass filter at lp_cutoff
6. Asymmetric saturation + drive
7. Body decay envelope

**Parameters (11):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| pitch_bend | 1-4 | 1.8 | Pitch bend ratio on attack |
| bend_time | 0.01-0.1 | 0.038 | Bend duration (seconds) |
| ks_feedback | 0.95-0.999 | 0.985 | KS loop feedback (sustain) |
| ks_brightness | 0.3-1 | 0.72 | KS lowpass filter (tone) |
| sub_level | 0-0.8 | 0.42 | Sub oscillator level |
| sub_decay | 0.1-1 | 0.45 | Sub envelope decay |
| body_decay | 0.1-0.8 | 0.30 | Body envelope decay |
| harmonics | 0-0.5 | 0.18 | Odd harmonic level |
| drive | 0.5-6 | 1.5 | Saturation drive |
| asym | 0-0.8 | 0.2 | Asymmetric distortion |
| lp_cutoff | 200-8000 | 2000 | Lowpass filter cutoff |

---

### Modal -- Struck Object Resonance

**Technique:** Additive synthesis with tunable sinusoidal modes. A noise burst strike excites a bank of decaying sine oscillators whose frequencies follow a controllable harmonic/inharmonic series. Produces bells, woodblocks, metallic percussion, and pitched tones depending on parameters.

**Signal chain:**
1. Strike: white noise burst bandpass filtered at strike_freq
2. Body: sum of N sinusoidal modes at frequencies body_freq * n^body_spread + inharm * n^2
3. Higher modes decay faster (decay / (1 + n * 0.3)) and are quieter (1/n)
4. Asymmetric saturation + highpass

**Parameters (10):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| strike_freq | 200-8000 | 440 | Strike noise center frequency |
| strike_decay | 0.002-0.03 | 0.008 | Strike envelope decay |
| strike_level | 0-1 | 0.7 | Strike mix level |
| body_freq | 40-2000 | 220 | Fundamental frequency |
| body_decay | 0.03-1.0 | 0.15 | Body resonance decay |
| body_modes | 2-8 | 4 | Number of resonant modes |
| body_spread | 1.0-3.0 | 1.4 | Frequency spread exponent (1=harmonic, >1=metallic) |
| body_inharm | 0-0.1 | 0.02 | Inharmonicity factor |
| drive | 0.5-11 | 1.5 | Saturation drive |
| hp_freq | 20-200 | 40 | Highpass cutoff |

---

### Quindar -- Apollo Comm Tone

**Technique:** Pure sine wave burst with sharp linear attack/release. Recreates the iconic NASA ground-to-capsule communication tones from the Apollo program. The 2525 Hz "intro" tone marked the start of transmission, the 2475 Hz "outro" tone marked the end.

**Signal chain:**
1. Sine oscillator at tone_freq
2. Linear attack ramp (tone_attack duration)
3. Linear release ramp (same duration, at end of tone)

**Parameters (3):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| tone_freq | 2475-2525 | 2525 | Tone frequency (2525=intro, 2475=outro) |
| tone_duration | 0.05-0.5 | 0.25 | Tone length in seconds |
| tone_attack | 0.001-0.01 | 0.002 | Attack/release ramp time |

---

## Shared DSP Primitives

| Function | What it does | scipy dependency? |
|----------|-------------|-------------------|
| `_lp(sig, cutoff, order)` | Butterworth lowpass filter | Yes (butter, sosfilt) |
| `_hp(sig, cutoff, order)` | Butterworth highpass filter | Yes (butter, sosfilt) |
| `_bp(sig, lo, hi, order)` | Butterworth bandpass filter | Yes (butter, sosfilt) |
| `_pink(n)` | Pink noise generator (Paul Kellet IIR) | No |
| `_env_exp(n, decay)` | Exponential decay envelope | No |
| `_asymm(sig, drive, asym)` | Asymmetric saturation | No |
| `_fold(sig, drive)` | Soft wave-folding distortion | No |
| `_ks_fast(freq, n, fb, bright)` | Karplus-Strong string synthesis | No (uses scipy.signal.lfilter) |
| `_norm(sig)` | Normalize to +/-1 | No |

### Porting Strategy Notes

**Easy to port (no scipy):** pink noise, envelopes, saturation, wave-folding, normalization. These are simple math operations that map directly to Swift.

**Medium (scipy.signal.lfilter):** Karplus-Strong uses lfilter for IIR feedback. This can be reimplemented as a simple delay line with a one-pole lowpass.

**Hardest (scipy.signal.butter + sosfilt):** Butterworth filter design requires computing filter coefficients from cutoff frequency and order, then applying them as cascaded second-order sections. Options:
1. Use `vDSP.Biquad` from Accelerate framework (Apple's built-in DSP)
2. Hand-roll biquad coefficient calculation (well-documented formulas)
3. Use Audio Unit EQ nodes in AVAudioEngine

**Recommendation:** Start with `vDSP.Biquad` for filters and simple array math for everything else. Avoid pulling in external DSP libraries -- Accelerate has everything needed.
