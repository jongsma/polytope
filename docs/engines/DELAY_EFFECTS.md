# Delay Effects -- Swift Implementation Spec

Reference document for implementing eccentric delay effects in Swift.
Companion to `NEW_SYNTH_ENGINES.md`. All effects follow the same interface pattern:

```swift
protocol DelayEffect {
    func process(input: [Double], sr: Double, params: [String: Double]) -> [Double]
    var defaultParams: [String: Double] { get }
    var name: String { get }
}
```

Input is a mono signal array. Output is the wet+dry mix at the same length.
All existing DSP primitives (`_lp`, `_hp`, `_bp`, `_norm`, `_fold`, `_asymm`) are
assumed available. New primitives are described in the final section.

---

## Effects

### 1. Euclidean Delay -- Rhythmically Distributed Multi-Tap

**Technique:** Instead of a single delay tap or fixed multi-tap grid, the echo
positions are determined by a Euclidean rhythm: the Bjorklund algorithm distributes
`k` taps as evenly as possible across a grid of `n` steps, each step being
`step_ms` milliseconds wide. This produces delay patterns with the same mathematical
structure as Euclidean rhythms — maximally even, never isochronous unless k divides n
exactly. The result sounds neither like a simple slap-back nor a regular triplet grid;
instead echoes fall on rhythmically meaningful but unexpected positions.

The same algorithm used for the sequencer's Euclidean rhythm generator applies here
directly: `bjorklund(k: Int, n: Int) -> [Bool]` returns a boolean array where `true`
positions become active taps.

**Tap structure:**
- Grid of `n_steps` slots, each `step_ms` wide → total loop length = `n_steps * step_ms` ms
- `n_taps` taps distributed across slots via Bjorklund
- Each tap has the same base feedback coefficient, attenuated by `tap_decay ^ tap_index`
- Optional: rotation of the Euclidean pattern by `rotation` steps (shifts all taps forward)
- Optional: second Euclidean layer at a different `n_taps2 / n_steps` ratio, mixed at `layer2_mix`

**Signal chain:**
1. Compute Euclidean pattern: `bjorklund(k: n_taps, n: n_steps)` → active tap positions
2. Convert tap positions to sample offsets: `tap_samples[i] = slot_index * step_ms * sr / 1000`
3. Allocate circular delay buffer: length = `n_steps * step_ms * sr / 1000` samples
4. Per input sample:
   a. Write input + feedback sum into delay buffer at write pointer
   b. Read all active taps from buffer at their respective offsets
   c. Sum tap outputs, attenuate by `tap_decay ^ tap_index`
   d. Feedback = sum of tap outputs × `feedback`
   e. Output = dry × `(1 - mix)` + wet × `mix`
5. If `layer2_mix > 0`: compute second Euclidean pattern, process identically, mix in

**Parameters (11):**
| Parameter      | Range     | Default | Description                                  |
|----------------|-----------|---------|----------------------------------------------|
| n_steps        | 4–32      | 16      | Grid length (number of slots)                |
| n_taps         | 1–16      | 5       | Active taps (Euclidean k)                    |
| step_ms        | 10–250    | 60.0    | Duration of one grid step (ms)               |
| feedback       | 0–0.9     | 0.4     | Global feedback coefficient                  |
| tap_decay      | 0.3–1.0   | 0.75    | Per-tap amplitude rolloff (decay ^ tap_index)|
| rotation       | 0–31      | 0       | Pattern rotation in steps (integer)          |
| lp_cutoff      | 500–18000 | 6000    | Lowpass on feedback path (Hz)                |
| n_taps2        | 0–16      | 0       | Second layer taps (0 = off)                  |
| n_steps2       | 4–32      | 12      | Second layer grid length                     |
| layer2_mix     | 0–1       | 0.0     | Second layer blend level                     |
| mix            | 0–1       | 0.5     | Dry/wet mix                                  |

**Swift notes:**
- Reuse the existing `bjorklund` function from the sequencer module directly — no
  duplication needed. This is the main argument for implementing this effect in the
  same codebase as the sequencer.
- The circular buffer only needs to be as long as `n_steps * step_ms * sr / 1000`
  samples. At 16 steps × 60ms × 44100 = ~42336 samples — negligible memory.
- Recompute tap positions only when `n_steps`, `n_taps`, `step_ms`, or `rotation`
  change (parameter change detection). During playback the pattern is static.
- `tap_decay` models air absorption and speaker rolloff in real room echoes; setting
  it to 1.0 gives equal-amplitude taps (unnatural but useful for rhythmic effects).
- The lowpass on the feedback path (`lp_cutoff`) should use a simple one-pole IIR
  with state variable persisting across the buffer render, not a per-block reset.

---

### 2. Pitch-Shifting Delay -- Interval Stacking

**Technique:** Each feedback iteration is pitch-shifted by a fixed interval before
being mixed back. A single note played into the effect accumulates into a chord or
melodic cascade: at +7 semitones every repeat stacks perfect fifths (open, medieval);
at +4 semitones it builds major thirds; at −5 semitones it descends through a scale.
At small microtonal shifts (1–20 cents) it produces a detuned shimmer similar to a
Lexicon-style "shimmer reverb" but with discrete, audible repetitions.

Pitch shifting is implemented via a short overlap-add granular scheme — not FFT-based,
which would be too expensive for a real-time effect. Each grain is a windowed segment
of the delay buffer read at a rate proportional to `2^(semitones/12)`, crossfaded
continuously.

**Signal chain:**
1. Write input into circular delay buffer (length = `delay_ms * sr / 1000`)
2. Read pointer 1 (dry tap): reads at 1× rate → standard delay output
3. Read pointer 2 (pitch tap): reads at `ratio = 2^(shift_semitones/12)` rate
   — two crossfading read heads with Hann-windowed grains of `grain_ms` duration
4. Pitch tap output × `shift_level` is mixed back into the write pointer (feedback)
5. Optionally a second pitch-shift layer at `shift2_semitones`, mixed at `shift2_level`
6. Highpass filter on feedback path to prevent DC buildup at downward shifts
7. Amplitude envelope on the feedback tail: `feedback ^ repeat_index` natural rolloff
8. Output = dry + wet mix

**Pitch-shifting read head (granular):**
```
grain_size = grain_ms * sr / 1000   // e.g. 80ms → 3528 samples at 44100
Two read heads A and B, offset by grain_size/2 (ping-pong crossfade)
head_pos advances at ratio instead of 1.0 per sample
output = A_sample * hann(A_phase) + B_sample * hann(B_phase)
where hann(p) = 0.5 * (1 - cos(2π * p / grain_size))
```

**Parameters (12):**
| Parameter        | Range        | Default | Description                                 |
|------------------|--------------|---------|---------------------------------------------|
| delay_ms         | 10–2000      | 300.0   | Base delay time (ms)                        |
| shift_semitones  | −24–24       | 7.0     | Pitch shift per feedback iteration (st)     |
| shift_level      | 0–1          | 0.7     | Pitched tap level in feedback mix           |
| feedback         | 0–0.85       | 0.5     | Overall feedback coefficient                |
| grain_ms         | 20–120       | 60.0    | Granular read head window size (ms)         |
| shift2_semitones | −24–24       | 0.0     | Second shift layer (0 = off effectively)    |
| shift2_level     | 0–1          | 0.0     | Second shift layer blend                    |
| hp_freq          | 20–500       | 80.0    | Highpass cutoff on feedback path (Hz)       |
| lp_cutoff        | 1000–20000   | 12000   | Lowpass cutoff on feedback path (Hz)        |
| n_repeats        | 1–16         | 6       | Maximum number of feedback repeats          |
| mix              | 0–1          | 0.5     | Dry/wet mix                                 |
| stereo_spread    | 0–1          | 0.0     | Pan shifted taps L/R alternately (0=mono)   |

**Swift notes:**
- The granular pitch shifter needs only two read-head positions and a Hann window —
  no FFT. This is the same `_hann(n)` primitive defined for the Pulsar engine.
- `ratio = pow(2.0, shift_semitones / 12.0)` — compute once per param change.
- Wrap read head positions within the delay buffer using modular arithmetic.
  Both heads must stay behind the write pointer; enforce `read_pos < write_pos`.
- `n_repeats` can be enforced by counting feedback iterations in a parallel amplitude
  envelope: `env[i] = feedback ^ i` for i in 0..<n_repeats, then zero.
  Alternatively, simply let feedback coefficient control natural decay.
- At `shift_semitones = 0` this degrades gracefully to a standard feedback delay —
  useful as a sanity check during implementation.
- Shimmer mode: `shift_semitones = 12`, `feedback = 0.7`, `grain_ms = 80`,
  `delay_ms = 80` gives the characteristic shimmer reverb effect.
- `stereo_spread`: route odd repeat indices to L, even to R with `spread` amount.
  Produces a wide stereo cascade from a mono input with zero extra processing cost.

---

### 3. Per-Band Delay -- Frequency-Dispersive Echo

**Technique:** The input signal is split into frequency bands using a filterbank; each
band is independently delayed by a different amount before recombination. This models
the frequency-dependent propagation speed found in physical media (waveguides, rooms
with modal resonances, strings) and produces an effect with no hardware equivalent.
Low frequencies arrive later than highs (or vice versa), creating an "unfolding" or
"smearing" echo character. At extreme settings it sounds like a dispersion effect on
a resonant string; at subtle settings it adds a distinctive shimmer-without-pitch-shift
to percussive transients.

**Filterbank topology (Linkwitz-Riley crossovers):**
```
Band 0:  0         – xover_1    (low)
Band 1:  xover_1   – xover_2    (low-mid)
Band 2:  xover_2   – xover_3    (mid-high)
Band 3:  xover_3   – sr/2       (high)
```
All crossovers use 4th-order Linkwitz-Riley filters (two cascaded 2nd-order
Butterworth) for flat summed magnitude response. The number of active bands is
controlled by `n_bands` (2–4); unused crossover frequencies are ignored.

**Delay time mapping:**
- `delay_mode = 0` (linear): `delay[i] = delay_base + i * delay_spread`
  → each band later by a fixed increment. Low band = shortest by default.
- `delay_mode = 1` (inverse): high bands are delayed more than low bands.
  Produces a "dark smear" character opposite to mode 0.
- `delay_mode = 2` (random): each band gets an independent random delay drawn once
  at initialization within `[delay_base, delay_base + delay_spread]`.
  Recalculated when `randomize` parameter toggles.

**Signal chain:**
1. Split input into `n_bands` bands via Linkwitz-Riley filterbank
2. For each band i:
   a. Write into independent circular delay buffer (length = max delay for this band)
   b. Apply per-band delay time `delay[i]` from mapping function
   c. Apply per-band feedback `feedback * feedback_tilt^i` (tilt = high-band rolloff)
   d. Apply per-band lowpass on feedback path (optional, single pole)
3. Sum all delayed bands
4. Global output lowpass + drive
5. Dry/wet mix

**Parameters (13):**
| Parameter      | Range      | Default | Description                                    |
|----------------|------------|---------|------------------------------------------------|
| n_bands        | 2–4        | 3       | Number of frequency bands (integer)            |
| xover_1        | 100–800    | 300.0   | First crossover frequency (Hz)                 |
| xover_2        | 500–4000   | 1200.0  | Second crossover frequency (Hz)                |
| xover_3        | 2000–12000 | 5000.0  | Third crossover frequency (Hz, n_bands=4 only) |
| delay_base     | 10–1000    | 80.0    | Shortest band delay time (ms)                  |
| delay_spread   | 0–500      | 120.0   | Additional delay range across bands (ms)       |
| delay_mode     | 0–2        | 0       | Delay time mapping (0=lin, 1=inv, 2=random)    |
| feedback       | 0–0.85     | 0.45    | Base feedback coefficient                      |
| feedback_tilt  | 0.5–1.5    | 0.85    | Per-band feedback multiplier (high band)       |
| lp_feedback    | 500–18000  | 5000.0  | Lowpass on all feedback paths (Hz)             |
| drive          | 0.5–3      | 1.1     | Output saturation                              |
| mix            | 0–1        | 0.5     | Dry/wet mix                                    |
| randomize      | 0–1        | 0       | Toggle: re-draw random delays (mode 2)         |

**Swift notes:**
- Linkwitz-Riley 4th-order: implement as two cascaded biquad lowpass stages (each
  Butterworth Q = 0.7071). The highpass complement is `signal - lowpass_output`.
  Persist four biquad state pairs (two per crossover direction) across the buffer.
- Each band needs its own circular delay buffer. At 4 bands and max 1500ms total,
  peak memory = 4 × 1.5s × 44100 × 8 bytes ≈ 2.1 MB — acceptable.
- `feedback_tilt < 1.0`: high bands lose energy faster per repeat → natural damping.
  `feedback_tilt > 1.0`: high bands accumulate → bright, ringing build-up.
- `delay_mode = 2` with `delay_spread = 0` collapses to a standard multi-tap delay.
- A compelling musical use: set `n_bands = 4`, `delay_base = 20`, `delay_spread = 300`,
  `delay_mode = 0`, `feedback = 0.5` on a percussive hit. The transient unfolds across
  300ms with each frequency layer arriving separately.
- Linkwitz-Riley crossovers sum to flat magnitude but introduce phase shift. This is
  correct and desirable — the phase relationships contribute to the dispersive character.

---

### 4. Waveguide Network -- Coupled Resonator Delay

**Technique:** Digital waveguides model the propagation of waves in physical tubes,
strings, and rooms. A waveguide delay line carries a wave at a given speed; a
scattering junction connects multiple waveguides and exchanges energy between them
according to impedance ratios. Unlike reverb (which approximates a statistical
diffuse field), a waveguide network has *modes* — specific resonant frequencies
determined by the delay line lengths. The result is a ringing, metallic, deeply
resonant effect that responds differently to every input frequency.

This implementation uses a network of 4 waveguide delay lines connected in a
feedback loop via a scattering matrix. The lengths of the delay lines determine
the resonant pitches; the scattering matrix determines how energy moves between lines.

**Network topology:**
```
Input → junction J1 → WG1 ──┐
              ↑              ↓
             WG4            WG2
              ↑              ↓
              └──── WG3 ← J2 ┘  → Output tap
```
Each waveguide delay line `WGn` has:
- Length `L_n` samples (determines resonant frequency: `f_n = sr / (2 * L_n)`)
- A one-pole lowpass filter at its termination (loss filter, models absorption)
- Output tapped from one end

**Scattering at each junction (2-port):**
```
// Junction between WGn and WGm with impedances Z_n, Z_m:
reflected_n = ((Z_n - Z_m) / (Z_n + Z_m)) * incoming_n + (2*Z_m / (Z_n + Z_m)) * incoming_m
reflected_m = (2*Z_n / (Z_n + Z_m)) * incoming_n + ((Z_m - Z_n) / (Z_n + Z_m)) * incoming_m
```
In practice: with equal impedances (`Z_n = Z_m`) this simplifies to a lossless
crossover: `reflected_n = incoming_m`, `reflected_m = incoming_n`. Impedance mismatch
introduces partial reflection, creating standing waves.

**Delay line length presets (resonant pitches):**
- `preset 0` — Unison cluster: all four lines within a semitone of `base_freq`
  (lengths ≈ sr/base_freq with small integer offsets). Produces dense beating.
- `preset 1` — Fifth+octave: lengths tuned to `f`, `3f/2`, `2f`, `3f`. Clean harmonics.
- `preset 2` — Inharmonic metal: lengths at irrational ratios [1.0, 1.41, 1.73, 2.24]
  × base. Bell/cymbal-like, no harmonic convergence.
- `preset 3` — Custom: use `len_1..len_4` parameters (lengths in ms).

**Signal chain:**
1. Compute delay line lengths from `preset` and `base_freq` (or custom `len_n`)
2. Initialize 4 circular delay buffers
3. Per input sample:
   a. Inject input into junction J1, scale by `input_gain`
   b. Compute scattering at J1: exchange wave between WG1 end and WG4 end
   c. Propagate one sample through each delay line (read from tail, write to head)
   d. At far-end termination: apply loss filter, optionally invert sign (rigid termination)
   e. Compute scattering at J2: exchange between WG2 and WG3
   f. Output tap = sum of all WG outputs × `tap_weight[n]`
4. Global: highpass to remove DC, drive, dry/wet mix

**Parameters (12):**
| Parameter     | Range       | Default | Description                                         |
|---------------|-------------|---------|-----------------------------------------------------|
| base_freq     | 40–2000     | 220.0   | Fundamental resonant pitch (Hz)                     |
| preset        | 0–3         | 1       | Length ratio preset (integer)                       |
| len_1         | 1–500       | 50.0    | WG1 custom length (ms, preset=3 only)               |
| len_2         | 1–500       | 75.0    | WG2 custom length (ms, preset=3 only)               |
| len_3         | 1–500       | 100.0   | WG3 custom length (ms, preset=3 only)               |
| len_4         | 1–500       | 150.0   | WG4 custom length (ms, preset=3 only)               |
| loss          | 0.8–0.9999  | 0.995   | Loss filter coefficient (energy per round trip)     |
| impedance     | 0.1–10      | 1.0     | Junction impedance ratio WG1/WG2 (scattering mix)  |
| input_gain    | 0.1–2       | 0.8     | Input injection level                               |
| termination   | 0–1         | 0       | 0 = free end (sign flip), 1 = rigid end             |
| drive         | 0.5–3       | 1.15    | Output saturation                                   |
| mix           | 0–1         | 0.5     | Dry/wet mix                                         |

**Swift notes:**
- The loss filter at each termination is a simple one-pole lowpass:
  `y = loss * (x + prev_x) * 0.5` where `prev_x` is the previous input.
  The `loss` parameter controls both the pole position and therefore the
  high-frequency absorption rate — exactly as in a real string or tube.
- Sign inversion at termination (`termination = 0`) models an open tube end
  where the reflected pressure wave inverts. This halves the effective resonant
  frequency. Setting `termination = 1` (rigid) keeps the sign, simulating a
  closed tube or a bridge on a string.
- Fractional delay: when `base_freq` is not exactly `sr / (2 * L)`, use a
  first-order allpass interpolator as the last element of the delay line.
  Allpass coefficient: `c = (1 - frac) / (1 + frac)` where frac is the
  fractional sample offset. This gives accurate pitch tuning across all frequencies.
- `preset 2` (inharmonic): lengths at `[1.0, 1.414, 1.732, 2.236]` × `sr/base_freq`.
  These are √1, √2, √3, √5 — algebraically independent, guaranteeing no harmonic
  convergence regardless of input pitch.
- Instability risk: if `loss ≥ 1.0` with strong `input_gain`, the network will
  self-oscillate. This is intentional at high settings but clamp output to [-1, 1]
  (or use `_fold`) to prevent digital overflow.
- The waveguide network is the only effect here that *synthesizes* — with no input
  signal and `loss` near 1.0, a brief impulse will ring for seconds. This makes it
  usable as a resonator/body model inserted after a percussion engine.

---

### 5. BBD -- Bucket Brigade Device Emulation

**Technique:** Bucket Brigade Devices (Reticon SAD1024, MN3005, MN3205 etc.) are
analog shift registers — a chain of capacitors that pass charge from one to the next
on each clock pulse. Audio enters at one end and emerges at the other after N clock
cycles. The delay time is `N / (2 * f_clock)` (factor 2 because each stage needs
two clock phases). Classic hardware uses 512–4096 stages; consumer pedals (Boss DM-2,
MXR Analog Delay, Electro-Harmonix Memory Man) typically 1024–2048 stages.

BBDs produce a characteristic sonic fingerprint that is distinct from tape and digital:
- **Bandwidth compression**: the input anti-aliasing and output reconstruction filters
  track the clock frequency. Slower clock = longer delay but also narrower bandwidth.
  At maximum delay time the high end rolls off significantly.
- **Clock noise**: the clock frequency bleeds into the audio path as a faint whistle.
  Its frequency is `f_clock` (or harmonics), modulated if the delay time is swept.
- **Noise floor**: each stage adds a small amount of thermal noise; the total noise
  scales with the number of active stages (longer delay = noisier).
- **Soft saturation**: capacitor charge transfer is nonlinear at high signal levels;
  the BBD compresses gently before hard clipping.
- **Chorus/vibrato mode**: modulating the clock with a slow LFO produces the classic
  analog chorus/vibrato character (used in the Roland Juno chorus, CE-1 Chorus Ensemble).

**Physical model parameters (MN3005 / 4096-stage reference):**
```
N_stages      = 4096 (or 1024/2048 for shorter variants)
f_clock range = 1.5 kHz – 100 kHz
delay_ms      = N_stages / (2 * f_clock)   →  20ms–1365ms for MN3005
bandwidth     ≈ f_clock / 3                →  500 Hz–33 kHz tracking
```

**Signal chain:**
1. Input highpass (remove subsonic): `hp_freq = 20 Hz`, one-pole
2. Input anti-aliasing lowpass: `lp_in_cutoff = f_clock / 3.0` — tracks clock
3. Soft saturation on input (BBD input stage): `tanh(x * input_drive) / input_drive`
4. BBD shift register: circular buffer of `N_stages` samples, write on each clock tick.
   Between clock ticks, output holds the last read value (sample-and-hold character).
   Clock tick rate = `f_clock` Hz → one stage advance every `sr / f_clock` samples.
5. Clock noise injection: add `clock_noise * sin(2π * f_clock * t)` to output
6. Thermal noise floor: add gaussian noise at level `noise_floor * sqrt(n_active_stages)`
7. Output reconstruction lowpass: same cutoff as input anti-aliasing (`f_clock / 3.0`)
8. Feedback path: output → optional pre-emphasis filter → mix back to input
9. LFO modulation of `f_clock` (for chorus/vibrato): `f_clock(t) = f_clock_base * (1 + lfo_depth * sin(2π * lfo_rate * t))`
10. Dry/wet mix

**Clock frequency ↔ delay time relationship:**
```swift
// Forward: delay → clock
f_clock = Double(n_stages) / (2.0 * delay_ms / 1000.0)

// Inverse: clock → delay
delay_ms = Double(n_stages) / (2.0 * f_clock) * 1000.0
```
Expose `delay_ms` to the user; compute `f_clock` internally. This makes it intuitive
while keeping the bandwidth compression physically correct.

**Chip presets:**

| Preset | Chip      | Stages | Delay range  | Character                        |
|--------|-----------|--------|--------------|----------------------------------|
| 0      | MN3005    | 4096   | 40–1365 ms   | Long, warm; Memory Man territory |
| 1      | MN3205    | 2048   | 20–683 ms    | Slightly brighter; Boss DM-3     |
| 2      | SAD1024   | 1024   | 10–341 ms    | Noisier, grittier; early Electro-Harmonix |
| 3      | MN3007    | 1024   | 10–341 ms    | Similar to SAD1024, slightly smoother |
| 4      | Custom    | —      | user-defined | `n_stages` parameter active      |

**Parameters (14):**
| Parameter     | Range       | Default | Description                                          |
|---------------|-------------|---------|------------------------------------------------------|
| delay_ms      | 10–1365     | 200.0   | Target delay time (ms); sets f_clock internally      |
| chip_preset   | 0–4         | 0       | BBD chip character preset (integer)                  |
| n_stages      | 512–4096    | 4096    | Stage count (preset=4 / custom only)                 |
| feedback      | 0–0.9       | 0.4     | Feedback coefficient                                 |
| input_drive   | 0.5–3       | 1.2     | Input saturation drive (tanh softclip)               |
| noise_floor   | 0–0.02      | 0.003   | Thermal noise amplitude per stage                    |
| clock_noise   | 0–0.05      | 0.008   | Clock bleed amplitude                                |
| lfo_rate      | 0–10        | 0.0     | Clock modulation LFO rate (Hz; 0 = static delay)     |
| lfo_depth     | 0–0.5       | 0.0     | Clock modulation depth (0.1 = ±10% delay swing)      |
| lfo_shape     | 0–1         | 0       | LFO waveform: 0 = sine, 1 = triangle                 |
| pre_emphasis  | 0–1         | 0.3     | High-frequency boost on feedback path (0 = flat)     |
| tone          | 0–1         | 0.5     | Output tone: 0 = dark (strong anti-alias), 1 = open  |
| mix           | 0–1         | 0.5     | Dry/wet mix                                          |
| bypass_filters| 0–1         | 0       | Debug: bypass anti-aliasing filters (integer bool)   |

**Swift notes:**
- The BBD shift register is just a circular buffer of `n_stages` doubles, advanced
  one position per clock tick. A clock tick occurs every `sr / f_clock` samples —
  maintain a fractional clock accumulator to handle non-integer tick spacing:
  ```swift
  clockAccum += 1.0
  if clockAccum >= sr / f_clock {
      clockAccum -= sr / f_clock
      bbdBuffer[writePos] = currentInput
      writePos = (writePos + 1) % n_stages
  }
  output = bbdBuffer[readPos]   // readPos = (writePos + 1) % n_stages
  ```
  The held output between ticks is what gives BBD its characteristic "grainy" texture
  at slow clock speeds — it is not a bug, it is the sample-and-hold behaviour of the
  capacitor array.
- Anti-aliasing filters: implement as one-pole lowpass with coefficient updated when
  `delay_ms` changes. `f_cut = f_clock / 3.0`, `a = 1 - exp(-2π * f_cut / sr)`.
  Two separate filter instances (input and output), each with own state variable.
- `tone` parameter: blends between `f_clock / 3` (physically correct, dark at long
  delays) and a fixed 8 kHz cutoff (artificially bright). Gives the user control over
  authenticity vs. brightness without breaking the physical model.
- Clock noise: `clock_noise * sin(2π * f_clock * t)`. When `lfo_depth > 0`, `f_clock`
  is time-varying, so the clock noise sweeps in frequency — this produces the classic
  "chirp" artefact heard in chorus pedals when you wiggle the rate knob.
- `pre_emphasis` on feedback: a simple one-pole shelving boost at ~3 kHz. Models the
  treble-restoration trick used in hardware (e.g. Boss DM-2 uses a feedback EQ to
  counteract the bandwidth loss on each pass). At `pre_emphasis = 0` the feedback gets
  progressively duller with each repeat, which is authentic. At `pre_emphasis = 1` it
  stays bright — useful for slapback.
- `n_stages` maximum is 4096; allocate buffer for 4096 at init regardless of preset,
  use only the required portion. Avoids real-time allocation when switching presets.
- Chorus mode recipe: `delay_ms = 15`, `lfo_rate = 0.5`, `lfo_depth = 0.3`,
  `feedback = 0.0`, `mix = 0.5`. Vibrato: same but `mix = 1.0` (full wet).
  Memory Man slapback: `delay_ms = 120`, `feedback = 0.55`, `lfo_depth = 0`.

---

## New DSP Primitives Required

| Function | Used by | Description | Complexity |
|---|---|---|---|
| `_linkwitz_riley(sig, cutoff, sr, state)` | Per-Band | 4th-order L-R crossover pair (LP+HP) | Medium |
| `_allpass_interp(buf, pos, c)` | Waveguide | First-order allpass fractional delay | Easy |
| `_scatter(a, b, z_ratio)` | Waveguide | 2-port scattering junction | Easy |
| `_circ_write(buf, pos, val)` | All | Circular buffer write with wrap | Easy |
| `_circ_read(buf, pos, offset)` | All | Circular buffer read with wrap | Easy |
| `_grain_pitch(buf, read_pos, ratio, grain_n, hann_n)` | Pitch-shift | Two-head granular pitch read | Medium |
| `_one_pole_lp(x, state, a)` | BBD, Per-Band | Single-pole IIR lowpass, returns (y, new_state) | Easy |
| `_tanh_drive(x, drive)` | BBD | Soft saturation: `tanh(x * drive) / drive` | Easy |

### Implementation Notes

**`_linkwitz_riley`:** Two cascaded biquad lowpass filters, each with Butterworth
Q = 1/√2 ≈ 0.7071, same cutoff. Returns `(lp_output, hp_output)` where
`hp = input - lp_output` (complementary). State = four floats per crossover (two
biquads × two state vars). Must persist across render calls.

**`_allpass_interp`:** Allpass coefficient `c = (1 - d) / (1 + d)` for fractional
delay `d ∈ [0, 1)`. Output: `y[n] = c * x[n] + x[n-1] - c * y[n-1]`. One state
variable per waveguide delay line. Accurate to within 1% pitch error across 20–2000 Hz.

**`_scatter`:** Given waves `a` (travelling right) and `b` (travelling left) meeting
at a junction with impedance ratio `z = Z_a / Z_b`:
```swift
func _scatter(_ a: Double, _ b: Double, _ z: Double) -> (Double, Double) {
    let r = (z - 1) / (z + 1)
    return (r * a + (1 - r) * b,   // reflected from a
           (1 + r) * a - r * b)    // reflected from b
}
```
At `z = 1.0` this returns `(b, a)` — lossless energy exchange with no reflection.

**`_grain_pitch`:** Maintains two read head positions `h1, h2` offset by
`grain_n / 2` samples. Each advances at `ratio` samples per sample.
Output = `h1_sample * hann(h1_phase) + h2_sample * hann(h2_phase)`.
State = `(h1_pos, h2_pos, h1_phase, h2_phase)`. Wraps within delay buffer bounds.

---

## Implementation Priority

| Priority | Effect | Reason |
|----------|--------|--------|
| 1 | Euclidean Delay | Reuses existing `bjorklund` code; minimal new DSP |
| 2 | BBD | Well-understood model; clock accumulator + one-pole filters + tanh |
| 3 | Per-Band Delay | Self-contained; Linkwitz-Riley is a reusable primitive |
| 4 | Pitch-Shifting Delay | Reuses `_hann` from Pulsar; granular read head is new |
| 5 | Waveguide Network | Most complex state; build after primitives are stable |

---

## Shared Architecture Notes

All delay effects share a common pattern distinct from synthesis engines: they are
**stateful processors** — the circular buffers and filter states must persist between
render calls and cannot be reinitialized per buffer.

In Swift, implement each effect as a **class** (not a struct) with `var` state:

```swift
class EuclideanDelay: DelayEffect {
    private var buffer: [Double]
    private var writePos: Int = 0
    private var filterState: Double = 0.0
    private var tapPositions: [Int] = []

    init(maxDelayMs: Double, sr: Double) {
        let maxSamples = Int(maxDelayMs * sr / 1000) + 1
        buffer = [Double](repeating: 0, count: maxSamples)
    }

    func process(input: [Double], sr: Double, params: [String: Double]) -> [Double] {
        // ...
    }
}
```

When `delay_ms` or `n_steps` changes mid-render, do **not** reallocate the buffer —
allocate for maximum possible length at `init` and only use a portion. This avoids
real-time allocation in the audio thread.

Integer parameters (`n_bands`, `preset`, `delay_mode`, `termination`) should be
passed as `Double` and cast with `Int(params["key"] ?? default)` — same convention
as the synthesis engines.
