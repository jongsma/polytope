# New Synthesis Engines -- Swift Implementation Spec

Reference document for implementing additional synthesis engines in Swift.
Companion to `SYNTH_ENGINES.md`. All engines should follow the same interface
pattern as existing engines: `func render(n: Int, sr: Double, params: [String: Double]) -> [Double]`

All existing DSP primitives (`_lp`, `_hp`, `_bp`, `_pink`, `_env_exp`, `_asymm`, `_fold`, `_norm`)
are assumed available. New primitives are described in the final section.

---

## Engines

### 1. FM -- 2-Operator / 4-Operator Frequency Modulation

**Technique:** Classic FM synthesis (Chowning/Yamaha DX-style). A modulator oscillator
drives the frequency of a carrier oscillator. The modulation index controls the richness
of the resulting spectrum. 2-operator is a single carrier/modulator pair; 4-operator
adds two pairs that can be configured in two algorithms: serial (mod chain) or parallel
(two independent pairs summed).

**Algorithms (4-operator):**
- `algo_serial`: MOD2 → MOD1 → CAR2 → CAR1 (chain)
- `algo_parallel`: (MOD1 → CAR1) + (MOD2 → CAR2) (two independent pairs)

**Signal chain (2-operator):**
1. Modulator envelope: ADSR on modulator amplitude
2. Modulator output: `mod_amp * env_mod * sin(2π * mod_freq * t)`
3. Carrier frequency deviation: `carrier_freq + mod_output`
4. Carrier output: `sin(2π * (carrier_freq + mod_output) * t)`
5. Carrier envelope: ADSR on carrier amplitude
6. Optional feedback: modulator output fed back into itself (fb_amt)
7. Drive + asymmetric saturation

**Signal chain (4-operator, adds to above):**
- Steps 1-6 repeated for second pair
- Output = mix of both pairs (parallel) or chained (serial) per algorithm

**Parameters (2-operator, 10):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| car_freq | 20-8000 | 440 | Carrier base frequency (Hz) |
| mod_ratio | 0.25-8 | 2.0 | Modulator/carrier frequency ratio |
| mod_index | 0-12 | 3.5 | Modulation index (spectral richness) |
| car_attack | 0-0.5 | 0.005 | Carrier attack time (s) |
| car_decay | 0.01-2 | 0.3 | Carrier decay time (s) |
| car_sustain | 0-1 | 0.0 | Carrier sustain level |
| mod_attack | 0-0.5 | 0.001 | Modulator attack time (s) |
| mod_decay | 0.01-2 | 0.15 | Modulator decay time (s) |
| feedback | 0-1 | 0.0 | Modulator self-feedback |
| drive | 0.5-4 | 1.2 | Output saturation |

**Additional parameters (4-operator, 4 extra):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| mod_ratio2 | 0.25-8 | 3.0 | Second modulator ratio |
| mod_index2 | 0-12 | 2.0 | Second modulation index |
| algo | 0-1 | 0 | 0 = serial, 1 = parallel |
| op_mix | 0-1 | 0.5 | Balance between operator pairs |

**Swift notes:**
- ADSR envelope: accumulate phase per sample, no scipy needed
- Feedback: single sample delay on modulator, store previous output in a variable
- Keep phase accumulator as a `Double` to avoid drift over long renders
- 4-operator: implement as two instances of the 2-op engine + mix/chain logic

---

### 2. Subtractive -- Classic Analog-Style

**Technique:** Traditional subtractive synthesis. A harmonically rich oscillator (sawtooth,
square, or mixed) is fed through a resonant lowpass filter with its own envelope. A second
oscillator (detuned) adds thickness. Noise layer adds breath. Closely models classic
hardware synths (Moog, Roland Juno style).

**Signal chain:**
1. OSC1: bandlimited sawtooth or square at `osc_freq`
2. OSC2: same waveform at `osc_freq * detune_ratio`, mixed with `osc2_level`
3. White noise generator mixed at `noise_level`
4. Sum OSC1 + OSC2 + noise
5. Resonant lowpass filter (2-pole) with cutoff envelope:
   `cutoff(t) = lp_cutoff * env_filter(t) * env_amount`
6. Filter envelope: ADSR
7. Amplitude envelope: ADSR
8. Asymmetric saturation + drive

**Parameters (15):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| osc_freq | 20-4000 | 110 | Oscillator 1 base frequency |
| osc_wave | 0-1 | 0.0 | 0 = sawtooth, 1 = square |
| osc2_level | 0-1 | 0.4 | OSC2 mix level |
| detune_ratio | 0.9-1.1 | 1.008 | OSC2 detune (1.0 = no detune) |
| noise_level | 0-0.5 | 0.05 | White noise mix level |
| lp_cutoff | 200-8000 | 1800 | Filter base cutoff frequency |
| resonance | 0-0.95 | 0.3 | Filter resonance (Q) |
| env_amount | 0-1 | 0.7 | Filter envelope depth |
| f_attack | 0-1 | 0.005 | Filter envelope attack |
| f_decay | 0.01-2 | 0.2 | Filter envelope decay |
| f_sustain | 0-1 | 0.3 | Filter envelope sustain |
| a_attack | 0-1 | 0.005 | Amplitude envelope attack |
| a_decay | 0.01-2 | 0.4 | Amplitude envelope decay |
| a_sustain | 0-1 | 0.7 | Amplitude envelope sustain |
| drive | 0.5-4 | 1.3 | Output saturation |

**Swift notes:**
- Bandlimited sawtooth: use PolyBLEP correction to avoid aliasing. Add correction
  term at each discontinuity: `x - polyblep(phase, dt)` where `polyblep` is a
  piecewise polynomial. This is the standard lightweight antialiasing method.
- Resonant 2-pole lowpass: implement as two cascaded one-pole filters with feedback
  from second pole into first. State variables `s1, s2` persist between samples.
- ADSR: simple state machine (attack/decay/sustain/release), update per sample.

---

### 3. Phase Distortion -- Casio CZ-Style

**Technique:** A sine oscillator whose phase accumulator is read through a nonlinear
mapping function instead of linearly. The mapping distorts the shape of the sine without
adding harmonics incoherently (unlike clipping). Different mapping shapes produce
characteristic timbres. Significantly cheaper than FM for similar brightness range.

**Mapping functions (selected by `pd_shape`):**
- `0` — Half-sine: distorts only one half of the cycle
- `1` — Sawtooth: compresses then stretches the phase, producing a sawtooth-like bright tone
- `2` — Pulse: sharp midpoint discontinuity, resonant/nasal
- `3` — Resonance: adds a secondary high-frequency ripple inside the cycle

**Signal chain:**
1. Phase accumulator: `phase += freq / sr` per sample, wrap to [0, 1]
2. Apply PD mapping to phase: `distorted_phase = pd_map(phase, pd_amount, pd_shape)`
3. Output: `sin(2π * distorted_phase)`
4. Second oscillator with own PD settings, mixed at `osc2_level`
5. Ring mod between OSC1 and OSC2 if `ring_mod > 0`
6. Amplitude envelope: ADSR
7. Drive + wave-folding

**PD mapping (sawtooth example):**
```
pd_map(p, amount):
    if p < amount:
        return p / (2 * amount)        // compressed first half
    else:
        return 0.5 + (p - amount) / (2 * (1 - amount))  // stretched second half
```

**Parameters (11):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| osc_freq | 20-8000 | 440 | Base frequency |
| pd_amount | 0-0.99 | 0.6 | Distortion depth |
| pd_shape | 0-3 | 1 | Mapping function (integer) |
| osc2_level | 0-1 | 0.0 | Second oscillator mix level |
| osc2_ratio | 0.5-4 | 2.0 | OSC2 frequency ratio |
| pd_amount2 | 0-0.99 | 0.4 | OSC2 distortion depth |
| ring_mod | 0-1 | 0.0 | Ring modulation amount |
| a_attack | 0-0.5 | 0.005 | Amplitude attack |
| a_decay | 0.01-2 | 0.3 | Amplitude decay |
| a_sustain | 0-1 | 0.0 | Amplitude sustain |
| drive | 0.5-4 | 1.4 | Output saturation |

**Swift notes:**
- No filters or complex DSP needed — pure phase math
- `pd_shape` is an integer switch, implement as an enum in Swift
- Ring mod: multiply OSC1 * OSC2 sample-by-sample, mix with dry signal
- Very lightweight — suitable for polyphonic use

---

### 4. Modal -- Struck Object Resonance

**Technique:** Models the resonant modes of a physical object (bell, bar, bowl, plate).
Each mode is a damped sine oscillator at a specific frequency ratio from the fundamental.
The object is "struck" by an impulse or noise burst, which excites all modes simultaneously.
Modal frequencies use real measured ratios from physical acoustics.

**Mode frequency ratios (presets):**
- `preset 0` — Marimba bar: [1.0, 4.07, 10.6, 18.1, 25.6]
- `preset 1` — Vibraphone bar: [1.0, 3.99, 9.01, 16.6]
- `preset 2` — Bell/tubular: [1.0, 2.76, 5.40, 8.93, 13.4, 18.7]
- `preset 3` — Plate/cymbal: [1.0, 1.71, 2.27, 3.54, 4.18, 5.02, 6.89]
- `preset 4` — Custom: use `ratio_1..ratio_6` parameters

**Signal chain:**
1. Strike excitation: short noise burst or impulse (width = `strike_width` ms)
2. N modal oscillators, each: `amp_n * sin(2π * freq * ratio_n * t) * exp(-decay_n * t)`
3. Each mode has independent amplitude and decay from lookup table (or custom)
4. Inharmonicity parameter slightly randomizes mode ratios
5. Sum all modes
6. Optional lowpass (remove excitation noise)
7. Drive + asymmetric saturation

**Parameters (10):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| base_freq | 40-4000 | 260 | Fundamental frequency |
| preset | 0-4 | 0 | Mode frequency preset (integer) |
| n_modes | 2-8 | 5 | Number of active modes |
| decay_scale | 0.1-5 | 1.0 | Global decay multiplier |
| inharmonicity | 0-0.3 | 0.02 | Mode ratio spread |
| strike_width | 0.5-20 | 3.0 | Strike excitation width (ms) |
| strike_noise | 0-1 | 0.3 | Noise vs impulse in strike |
| mode_slope | 0-2 | 1.2 | Amplitude rolloff across modes |
| drive | 0.5-4 | 1.2 | Output saturation |
| asym | 0-0.6 | 0.1 | Asymmetric distortion |

**Swift notes:**
- Each mode is just a sine at a fixed frequency with exponential decay — trivially parallelizable
- Presets: store ratio and relative amplitude tables as static arrays
- `mode_slope`: divide mode amplitude by `mode_slope ^ n` for mode index n
- This engine is extremely cheap; 8 modes at 44100 Hz is trivial for Accelerate

---

### 5. Pulsar -- Periodic Burst Synthesis

**Technique:** Developed by Curtis Roads. Generates a stream of micro-events (pulsars)
at a controllable rate. Each pulsar is a short burst of a waveform (pulsaret) multiplied
by an envelope window. The pulsar period controls perceived pitch; the pulsaret duration
controls timbre. When pulsarets fill the period: tonal. When short: sparse, granular,
noisy. A single algorithm covers everything from pitched tones to noise.

**Signal chain:**
1. Pulsar clock: period = `sr / pulsar_freq` samples
2. At each pulsar onset: generate pulsaret waveform of `pulsaret_dur` samples
3. Pulsaret waveform: sine or FM pair (controlled by `wave_type`)
4. Pulsaret envelope: Hann window of same duration
5. Pulsarets placed into output buffer at each clock tick
6. Masking envelope: amplitude modulation of pulsar train (LFO or ADSR)
7. Noise pulsars: occasional pulsarets replaced by noise burst (prob = `noise_prob`)
8. Drive

**Pulsar duty cycle:** `duty = pulsaret_dur / pulsar_period`. At duty=1.0 → fully tonal.
At duty<0.2 → sparse/clicking. Sweep over time for timbral morphing.

**Parameters (11):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| pulsar_freq | 20-4000 | 220 | Pulsar rate (perceived pitch) |
| pulsaret_dur | 0.1-1.0 | 0.5 | Pulsaret duration as fraction of period |
| wave_type | 0-1 | 0 | 0 = sine, 1 = FM pair |
| fm_ratio | 1-8 | 2.0 | FM ratio inside pulsaret (wave_type 1) |
| fm_index | 0-6 | 1.5 | FM index inside pulsaret |
| noise_prob | 0-0.5 | 0.05 | Probability of noise pulsaret |
| mask_rate | 0-20 | 0.0 | Masking LFO rate (Hz, 0 = off) |
| mask_depth | 0-1 | 0.0 | Masking LFO depth |
| a_attack | 0-1 | 0.02 | Amplitude envelope attack |
| a_decay | 0.01-2 | 0.5 | Amplitude envelope decay |
| drive | 0.5-4 | 1.3 | Output saturation |

**Swift notes:**
- Maintain a sample counter per pulsar; on each period boundary, write a Hann-windowed
  pulsaret into the output buffer (can overlap previous if duty > 0.5)
- Hann window: `0.5 * (1 - cos(2π * i / N))` — no lookup table needed
- `noise_prob`: draw uniform random per pulsar; if < threshold, replace waveform with noise
- Masking LFO: `mask_amp(t) = 1 - mask_depth * (0.5 + 0.5 * sin(2π * mask_rate * t))`

---

### 6. Scanned -- Mass-Spring Network

**Technique:** A network of masses connected by springs is set into motion (plucked or
struck). A virtual scanner reads positions along the network at a rate that determines
pitch. The network dynamics produce slowly evolving, organic waveforms that never exactly
repeat — unlike any static waveform oscillator. The network state is updated every
control period (not every audio sample) for efficiency.

**Network topology:** Circular chain of `n_masses` masses. Each mass has position, velocity.
Spring forces pull adjacent masses toward each other. Damping dissipates energy.

**Update equations (per control period):**
```
for i in 0..<n_masses:
    force = stiffness * (pos[i-1] - 2*pos[i] + pos[i+1])  // spring
    force -= damping * vel[i]                               // damping
    vel[i] += force * dt
    pos[i] += vel[i] * dt
```

**Signal chain:**
1. Initialize: excite one or several masses with a displacement (strike or bow)
2. Update mass-spring network every `control_period` samples
3. Scanner reads positions along network using linear interpolation:
   `scan_pos = (scan_rate * t) mod n_masses`
4. Scanner output is the audio signal
5. Amplitude envelope: ADSR
6. Drive + wave-folding

**Parameters (11):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| scan_freq | 20-2000 | 220 | Scanner rate (perceived pitch) |
| n_masses | 8-64 | 24 | Network resolution |
| stiffness | 0.1-5 | 1.8 | Spring stiffness |
| damping | 0.001-0.2 | 0.02 | Energy loss per period |
| excite_pos | 0-1 | 0.25 | Excitation position (fraction of network) |
| excite_amp | 0.1-2 | 1.0 | Initial displacement amplitude |
| excite_width | 1-8 | 3 | Number of masses excited |
| control_period | 8-64 | 32 | Samples between network updates |
| a_decay | 0.1-4 | 1.5 | Amplitude envelope decay |
| fold_amt | 0-0.8 | 0.2 | Wave-folding |
| drive | 0.5-4 | 1.3 | Saturation drive |

**Swift notes:**
- Network update runs at `sr / control_period` Hz — at control_period=32 this is ~1378 Hz,
  very cheap. Audio rate only reads the scanner interpolation.
- Use a fixed-size array for pos[] and vel[]; n_masses max 64 so stack allocation is fine
- Linear interpolation between masses for smooth scanner output
- This is the most stateful engine — the network evolves over the whole render buffer,
  so it cannot be parallelized per sample; process sequentially

---

### 7. VOSIM -- Vocal Formant Pulse

**Technique:** Voice Simulation, developed by Werner Kaegi (1978). Models the vocal
tract using double-sine pulses. A pulse train at the glottal frequency contains pairs
of sine segments; the ratio of the two sines controls perceived formant frequency.
Produces a nasal, vowel-like character that is nearly impossible to achieve otherwise.

**One VOSIM pulse:**
```
pulse(t) = sin²(π * formant_freq * t)   for 0 ≤ t < 1/formant_freq
           sin²(π * formant_freq * t)   for 1/formant_freq ≤ t < N/formant_freq
           0                             for t until next period
```
where N controls how many sine-squared cycles fit per glottal period.

**Signal chain:**
1. Glottal pulse clock at `glottal_freq`
2. At each glottal period: generate N sine-squared cycles at `formant_freq`
3. Second formant (formant_freq2) mixed at `f2_level` — produces vowel character
4. Voiced/unvoiced mix: blend pulse train with noise at `uv_mix`
5. Amplitude envelope: ADSR
6. Optional highpass to remove DC
7. Drive

**Vowel approximations (formant_freq / formant_freq2 ratios):**
- /a/ (father): ~800 Hz / 1200 Hz
- /e/ (bed):    ~500 Hz / 1750 Hz
- /i/ (meet):   ~270 Hz / 2300 Hz
- /o/ (go):     ~450 Hz / 750 Hz
- /u/ (boot):   ~325 Hz / 700 Hz

**Parameters (11):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| glottal_freq | 50-500 | 120 | Glottal pulse rate (voice pitch) |
| formant_freq | 200-3000 | 800 | First formant center |
| formant_freq2 | 500-4000 | 1200 | Second formant center |
| f2_level | 0-1 | 0.6 | Second formant level |
| n_cycles | 1-8 | 3 | Sine-squared cycles per pulse |
| uv_mix | 0-1 | 0.05 | Unvoiced (noise) amount |
| a_attack | 0-0.5 | 0.02 | Amplitude attack |
| a_decay | 0.01-2 | 0.3 | Amplitude decay |
| a_sustain | 0-1 | 0.8 | Amplitude sustain |
| hp_freq | 10-200 | 40 | High-pass DC removal |
| drive | 0.5-3 | 1.2 | Saturation |

**Swift notes:**
- `sin²(x)` = `(1 - cos(2x)) / 2` — avoids repeated sin() calls
- Glottal clock: same approach as pulsar engine (sample counter)
- At each glottal onset, write N sine-squared cycles into output buffer
- If N * (sr / formant_freq) > glottal_period → clip to period length (avoid overlap)
- Good candidate for morphing between vowel presets by interpolating formant frequencies

---

### 8. Stochastic -- Statistical Waveform Synthesis

**Technique:** Inspired by Iannis Xenakis. Audio samples are drawn from probability
distributions rather than deterministic functions. Different distributions produce
dramatically different textures — Gaussian gives soft noise, Cauchy gives impulsive
crackling, Beta with alpha/beta control produces pitched components from noise.
A control envelope shapes amplitude and distribution parameters over time.

**Supported distributions:**
- `0` — Gaussian: `N(0, σ)` — smooth, white-noise-like
- `1` — Cauchy: heavy tails, impulsive crackling, "electric" texture
- `2` — Beta(α, β): bounded [−1, 1]; tuning α/β creates spectral bias
- `3` — Uniform: classic white noise reference
- `4` — Logistic: between Gaussian and Cauchy in character

**Signal chain:**
1. Generate N samples from selected distribution each block
2. Distribution parameters modulated by LFO at `lfo_rate`
3. Bandpass filter to focus spectral energy at `center_freq` (optional, `filter_amt`)
4. Short-time autocorrelation feedback: previous output sample mixed back in
   (`pitch_feedback`) — creates quasi-periodic structure from noise
5. Amplitude envelope: exponential decay
6. Drive + wave-folding

**Pitch feedback explanation:**
A small amount of the output (delayed by `sr / pitch_freq` samples) mixed back creates
a comb filter effect, making the noise appear to have pitch. Not true oscillation but
perceptually effective for percussive sounds.

**Parameters (12):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| distribution | 0-4 | 0 | Probability distribution (integer) |
| sigma | 0.1-2 | 0.8 | Distribution spread (σ or β parameter) |
| alpha | 0.1-5 | 1.0 | Alpha shape (Beta distribution only) |
| lfo_rate | 0-20 | 0.0 | Parameter modulation LFO rate |
| lfo_depth | 0-1 | 0.0 | LFO depth on sigma |
| center_freq | 200-12000 | 3000 | Bandpass filter center |
| filter_amt | 0-1 | 0.0 | Bandpass filter amount (0 = off) |
| pitch_feedback | 0-0.6 | 0.0 | Pitched comb feedback amount |
| pitch_freq | 40-2000 | 200 | Comb filter pitch target |
| decay | 0.01-2 | 0.3 | Amplitude decay |
| fold_amt | 0-0.8 | 0.1 | Wave-folding |
| drive | 0.5-4 | 1.5 | Saturation drive |

**Swift notes:**
- Gaussian: Box-Muller transform from two uniform random values
  `z = sqrt(-2 * log(u1)) * cos(2π * u2)`
- Cauchy: `tan(π * (u - 0.5))` where u is uniform [0,1]
- Beta: use Johnk's method or a simple rejection sampler
- Comb feedback: circular delay buffer of length `sr / pitch_freq`, mix output back in
- All random generation can use Swift's `Float.random(in:)` or `vDSP` noise fill

---

## New DSP Primitives Required

Primitives not present in the current codebase that these engines need:

| Function | Used by | Description | Complexity |
|----------|---------|-------------|------------|
| `_adsr(n, a, d, s, r, sr)` | FM, Subtractive, PD, VOSIM | ADSR envelope array | Easy |
| `_polyblep(phase, dt)` | Subtractive | PolyBLEP antialiasing correction | Easy |
| `_resonant_lp(sig, cutoff, q, sr)` | Subtractive | 2-pole resonant lowpass (state variable) | Medium |
| `_hann(n)` | Pulsar | Hann window array of length n | Easy |
| `_comb(sig, delay_samples, feedback)` | Stochastic | Comb filter / feedback delay | Easy |
| `_interp_linear(buf, pos)` | Scanned | Linear interpolation into float array | Easy |
| `_gaussian(n, sigma)` | Stochastic | Gaussian noise array (Box-Muller) | Easy |
| `_cauchy(n)` | Stochastic | Cauchy-distributed noise array | Easy |
| `_modal_freqs(preset, n, base, inharmonicity)` | Modal | Returns array of mode frequencies | Easy |

### Implementation Notes

**`_adsr`:** State machine with four phases. Track current phase and accumulated
time per sample. Returns array of amplitude values. No scipy equivalent needed.

**`_polyblep`:** Corrects sawtooth/square discontinuities. Two-sample correction
applied around each phase reset. Formula is a piecewise polynomial; well-documented
and ~10 lines of code. Critical for aliasing-free oscillators above ~1 kHz.

**`_resonant_lp`:** State variable filter form: maintain two state variables `s1, s2`
across samples. Per sample: `f = 2 * sin(π * cutoff / sr)`, then update states.
This form is numerically stable and gives clean resonance without instability below
Q=0.95. Preferred over biquad for resonant sweeps.

**`_comb`:** Circular buffer of floats, length = max delay samples. Read-write with
feedback coefficient. Supports fractional delay if needed (use linear interpolation).

---

## Implementation Priority

Suggested order for implementation based on complexity and musical utility:

| Priority | Engine | Reason |
|----------|--------|--------|
| 1 | Modal | Lowest complexity, immediately useful for percussion |
| 2 | FM 2-op | Well-understood algorithm, high musical value |
| 3 | Subtractive | Foundational, enables melodic/bass sounds |
| 4 | Phase Distortion | Cheap, unique character, good FM alternative |
| 5 | Pulsar | Medium complexity, covers noise-to-tone range |
| 6 | VOSIM | Niche but distinctive; good for vocal textures |
| 7 | Stochastic | Experimental; most useful for percussive noise sounds |
| 8 | Scanned | Most complex state management; implement last |
| 9 | FM 4-op | Extend FM 2-op after it is stable |

---

## Shared Architecture Notes

All engines should conform to the same Swift protocol:

```swift
protocol SynthEngine {
    // Render n samples at sample rate sr with given parameters
    // Returns normalized float array in [-1, 1]
    func render(n: Int, sr: Double, params: [String: Double]) -> [Double]

    // List of parameter names and their default values
    var defaultParams: [String: Double] { get }

    // Human-readable name
    var name: String { get }
}
```

Integer parameters (`pd_shape`, `preset`, `distribution`, `algo`) should be passed as
`Double` and cast with `Int(params["key"] ?? default)` inside the engine. This keeps
the interface uniform.

Parameter validation: clamp all incoming parameters to their documented ranges inside
each engine. Do not trust the caller to provide valid ranges.
