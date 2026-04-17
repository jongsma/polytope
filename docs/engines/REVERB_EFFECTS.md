# Reverb Effects -- Swift Implementation Spec

Reference document for implementing reverb effects in Swift.
Companion to `DELAY_EFFECTS.md` and `NEW_SYNTH_ENGINES.md`. All effects follow the
same interface pattern as delay effects:

```swift
protocol ReverbEffect {
    func process(input: [Double], sr: Double, params: [String: Double]) -> [Double]
    var defaultParams: [String: Double] { get }
    var name: String { get }
}
```

Input is a mono signal array. Output is the wet+dry mix at the same length.
All existing DSP primitives (`_lp`, `_hp`, `_bp`, `_norm`, `_fold`, `_asymm`) and
delay primitives (`_one_pole_lp`, `_allpass_interp`, `_circ_write`, `_circ_read`)
are assumed available. New primitives are described in the final section.

Reverb effects are stateful processors. Implement each as a **class** (not a struct)
with persistent buffer and filter state — the same pattern as the delay effects.

---

## Effects

### 1. FDN -- Feedback Delay Network

**Technique:** The mathematical core of modern algorithmic reverb (Jot 1992, following
Schroeder/Moorer). N delay lines are connected in a feedback loop through a mixing matrix.
The matrix determines how energy flows between lines on each feedback pass; if the matrix
is unitary (energy-preserving), the reverb is lossless and must be damped explicitly. A
Hadamard matrix of order N is the canonical choice: it is unitary, maximally mixing, and
trivially computable as a butterfly operation identical to the Fast Hadamard Transform.

The character of the reverb is determined almost entirely by the delay line lengths and
the loss filter on each line. Lengths chosen as mutually prime integers produce dense,
non-resonant tails. Lengths tuned to harmonic ratios produce pitched, metallic decay.
This is the same network used in Lexicon, Eventide, and most DAW algorithmic reverbs.

**Hadamard mixing (N=8, one butterfly pass per sample):**
```
// Input vector x[0..7], output y[0..7]
// Stage 1: add/subtract pairs
for i in stride(from: 0, to: 8, by: 2) {
    y[i]   = x[i] + x[i+1]
    y[i+1] = x[i] - x[i+1]
}
// Stage 2, 3: repeat with stride 4, 8
// Scale by 1/sqrt(N) for energy preservation
```

**Delay line lengths (mutually prime, scaled by room_size):**
```
base lengths (samples at 44100 Hz):
  [1559, 1481, 1367, 1249, 1171, 1049, 983, 877]
actual length = base[i] * room_size (clamped to buffer max)
```
These primes were chosen to avoid common factors below 100, ensuring echo density
grows smoothly rather than clustering at predictable intervals.

**Signal chain:**
1. Pre-delay: short delay before reverb onset (`predelay_ms`)
2. Input diffusion: two allpass stages to smear transients before FDN entry
3. FDN loop (per sample):
   a. Read current tail of each delay line → vector `x[0..N-1]`
   b. Apply loss filter to each: one-pole lowpass, attenuates highs per round trip
   c. Multiply by Hadamard matrix → vector `y[0..N-1]`
   d. Add input signal (injected into all lines or subset)
   e. Write `y[i]` into head of each delay line
4. Output tap: sum of all delay line reads (or subset for stereo)
5. Stereo decorrelation: two taps from different lines, offset by `width`
6. Global highpass (DC removal) + output lowpass (tone)
7. Dry/wet mix

**Parameters (13):**
| Parameter     | Range       | Default | Description                                      |
|---------------|-------------|---------|--------------------------------------------------|
| room_size     | 0.1–3.0     | 1.0     | Scale factor on all delay line lengths           |
| predelay_ms   | 0–100       | 12.0    | Pre-delay before reverb onset (ms)               |
| decay_time    | 0.1–20      | 2.5     | RT60 target (seconds at 1 kHz)                   |
| damping       | 0–1         | 0.4     | High-frequency loss per round trip (0=bright)    |
| diffusion     | 0–1         | 0.65    | Input diffusion allpass coefficient              |
| modulation    | 0–1         | 0.15    | Delay line length modulation depth (chorus)      |
| mod_rate      | 0–5         | 0.5     | Modulation LFO rate (Hz)                         |
| low_cut       | 20–500      | 80.0    | Highpass on output (Hz)                          |
| high_cut      | 1000–20000  | 8000.0  | Lowpass on output (Hz)                           |
| width         | 0–1         | 0.8     | Stereo decorrelation amount                      |
| n_lines       | 4–8         | 8       | Number of delay lines (4 or 8; integer)          |
| input_mode    | 0–1         | 0       | 0 = inject all lines, 1 = inject first line only |
| mix           | 0–1         | 0.3     | Dry/wet mix                                      |

**Swift notes:**
- Loss filter coefficient per line: `g = exp(-6.908 * delay_length_s / decay_time)`.
  This is the standard RT60 formula: 6.908 = 60 dB / (20 * log10(e)). Apply it to
  the one-pole lowpass `loss` parameter for each line independently so the low end
  decays slower than the high end naturally.
- `n_lines = 4`: use the first four primes from the table and a 4×4 Hadamard matrix
  (two butterfly stages instead of three). Cheaper and sufficient for short rooms.
- Modulation: vary each delay line length by ±`modulation` samples using a per-line
  LFO at slightly different phases (offset by `2π * i / N`). This eliminates metallic
  resonances at the cost of mild pitch modulation — the same trick used in all
  hardware reverbs. Implement as fractional delay using `_allpass_interp`.
- `input_mode = 1` (single line injection) gives a more pronounced early-echo pattern
  before the tail densifies. Closer to a plate model character.
- Stereo: route even-indexed line outputs to L, odd-indexed to R, blended by `width`.
  At `width = 0`: mono sum. At `width = 1`: maximally decorrelated.
- The FDN is the most general reverb here. Other reverbs in this document are
  specializations or alternatives for specific sonic characters.

---

### 2. Spring Reverb -- Coiled Spring Physical Model

**Technique:** A physical spring reverb (Hammond organ tank, guitar amp spring, AKG
BX series) propagates audio through a coiled metal spring. The spring's dispersion
relation is non-linear: high frequencies travel faster than low frequencies, producing
the characteristic "chirp" on transients — a descending glide of frequencies that
arrives tail-first. Additionally the spring resonates at its fundamental and harmonics,
creating a pitched, boingy character absent from all other reverb types.

The dispersion is modeled by an allpass ladder filter: each allpass stage adds a
frequency-dependent phase shift that approximates the spring's dispersion curve. More
stages = more accurate dispersion = more pronounced chirp. The spring resonance is
modeled as a comb filter tuned to the spring's mechanical resonant frequency.

**Dispersion model:**
A first-order allpass has transfer function `H(z) = (c + z⁻¹) / (1 + c * z⁻¹)`.
Its group delay is `τ(ω) = (1 - c²) / (1 + c² + 2c * cos(ω))` — maximum at DC,
minimum at Nyquist for `c > 0`. Cascading K such stages multiplies the group delay
difference; K=8–16 gives audible spring-like dispersion.

The allpass coefficient `c` relates to the "crossover frequency" where group delay
is at its midpoint: `c = (1 - π * f_cross / sr) / (1 + π * f_cross / sr)`.

**Signal chain:**
1. Pre-delay (`predelay_ms`) — models physical distance to spring
2. Input into delay line of `spring_length_ms` (models wave travel time)
3. At delay output: cascade of K allpass stages (dispersion)
4. Comb filter feedback at `resonant_freq` (spring resonance)
5. Second dispersion chain at different coefficient (models real double-helix springs)
6. Low-pass loss filter: high frequencies dissipate faster in metal
7. Feedback back into delay line input × `feedback`
8. LFO modulation of spring length (wobble on tremolo/vibrato arm)
9. Dry/wet mix

**Parameters (12):**
| Parameter       | Range      | Default | Description                                       |
|-----------------|------------|---------|---------------------------------------------------|
| spring_length_ms| 10–100     | 35.0    | Physical spring travel time (ms)                  |
| dispersion      | 0–1        | 0.7     | Allpass dispersion amount (sets c coefficient)    |
| n_stages        | 2–16       | 8       | Number of allpass dispersion stages               |
| resonant_freq   | 40–400     | 80.0    | Spring mechanical resonance (Hz)                  |
| resonance_amt   | 0–0.9      | 0.5     | Resonance feedback strength                       |
| feedback        | 0–0.9      | 0.55    | Main feedback (decay)                             |
| damping         | 0–1        | 0.5     | High-frequency loss (0=bright, 1=dark)            |
| dual_spring     | 0–1        | 1       | Second dispersion chain (0=off, integer bool)     |
| wobble_rate     | 0–5        | 0.3     | LFO modulation of spring length (Hz)              |
| wobble_depth    | 0–0.5      | 0.05    | LFO depth on spring length                        |
| low_cut         | 20–200     | 40.0    | Highpass to remove DC buildup (Hz)                |
| mix             | 0–1        | 0.4     | Dry/wet mix                                       |

**Swift notes:**
- Allpass ladder state: K state variables `s[0..K-1]`, one per stage. Per sample:
  ```swift
  var x = input
  for k in 0..<K {
      let y = c * x + s[k]
      s[k] = x - c * y
      x = y
  }
  ```
  This is the standard direct form II allpass. All state persists across buffer calls.
- `dispersion` parameter maps to `f_cross`: `f_cross = sr * 0.5 * (1 - dispersion)`.
  At `dispersion = 0`: `f_cross = sr/2` → c ≈ 0, no dispersion. At `dispersion = 1`:
  `f_cross → 0` → c → 1, maximum low-pass group delay peak.
- `dual_spring`: run a second allpass ladder at a slightly different coefficient
  (`c2 = c * 0.92`) and mix at 0.7 level. Real Accutronics tanks have two or three
  springs with slightly different characteristics; the beating between them adds width.
- Comb filter for resonance: delay of `sr / resonant_freq` samples, feedback of
  `resonance_amt`. This is the same `_comb` primitive from the stochastic engine.
- This is the only reverb here with a recognizable "voice" — even at low mix levels
  the chirp is audible. Most useful on drums, percussive synth hits, guitar sounds.

---

### 3. Diffusion Reverb -- Schroeder Allpass / Comb Network

**Technique:** The original Schroeder (1962) and Moorer (1979) reverb algorithms.
A network of comb filters (which create pitched resonances at their delay lengths)
is fed through a cascade of allpass filters (which diffuse the echoes into a smooth
tail). Computationally cheap, tonally distinctive, and historically significant —
essentially every hardware reverb from 1980–1995 is a variation of this topology.
The characteristic coloration (audible resonances from the comb filters) is a bug in
physical room modeling but a feature in musical use.

**Schroeder topology:**
```
Input ──┬──► Comb 1 ──┐
        ├──► Comb 2 ──┤
        ├──► Comb 3 ──┤  sum ──► AP1 ──► AP2 ──► AP3 ──► Output
        ├──► Comb 4 ──┤
        └──► Comb 5 ──┘
```
All comb filters run in parallel; their outputs sum. The allpass cascade then
diffuses the summed output into a smoother tail. Moorer added an early-reflection
tap before the comb bank and a loss filter in each comb feedback loop.

**Comb filter delays (mutually prime, at 44100 Hz):**
```
[1687, 1601, 2053, 2251, 1949]  ×  room_scale
```
**Allpass delays and coefficients:**
```
AP1: 347 samples, g = 0.7
AP2: 113 samples, g = 0.7
AP3: 41  samples, g = 0.7
```
These values are Schroeder's original numbers; they produce a recognizable vintage
character. Scaling them up (via `room_scale`) gives a larger, denser space.

**Signal chain:**
1. Early reflections tap: `n_early` sparsely placed taps at short delays (< 80ms),
   amplitudes decaying by `early_decay ^ tap_index`
2. Pre-delay into comb bank
3. N parallel comb filters with loss filter in feedback: `g * _one_pole_lp(x, ...)`
4. Sum comb outputs
5. Cascade of 3 allpass filters
6. Output lowpass + highpass (tone shaping)
7. Sum early reflections + diffuse tail
8. Dry/wet mix

**Parameters (12):**
| Parameter     | Range      | Default | Description                                     |
|---------------|------------|---------|--------------------------------------------------|
| room_scale    | 0.2–3.0    | 1.0     | Scale all delay lengths                          |
| predelay_ms   | 0–50       | 8.0     | Pre-delay before comb bank (ms)                  |
| feedback      | 0–0.98     | 0.82    | Comb filter feedback gain (controls decay time)  |
| damping       | 0–1        | 0.35    | Loss filter depth per comb pass                  |
| n_combs       | 2–5        | 5       | Number of parallel comb filters                  |
| diffusion     | 0–1        | 0.7     | Allpass coefficient g (all 3 stages)             |
| n_early       | 0–12       | 7       | Number of early reflection taps (0 = off)        |
| early_decay   | 0.3–1.0    | 0.6     | Early reflection amplitude rolloff per tap       |
| early_spread  | 5–80       | 40.0    | Time span of early reflections (ms)              |
| low_cut       | 20–300     | 60.0    | Highpass on output (Hz)                          |
| high_cut      | 2000–20000 | 7000.0  | Lowpass on output (Hz)                           |
| mix           | 0–1        | 0.25    | Dry/wet mix                                      |

**Swift notes:**
- Comb filter with loss: `y = delay_out; feedback_val = g * lp(y)` where `g` is
  the feedback gain and `lp` is a one-pole lowpass tracking `damping`. The lowpass
  state must persist across buffer calls inside each comb instance.
- `feedback` controls decay time: `RT60 ≈ -60 / (20 * log10(feedback) * sr / delay_length)`.
  At `feedback = 0.82` and average delay 1800 samples at 44100 Hz, RT60 ≈ 2.1s.
- Early reflections: use a single longer delay buffer (80ms × sr samples). Read
  `n_early` taps at positions distributed over `early_spread` ms. Positions should
  be fixed (e.g. prime fractions of the spread) not random — randomize them once at
  `init`, then hold. Real room early reflections are static for a given position.
- This reverb sounds most "vintage" and colored of the set. The comb resonances are
  audible on sustained notes. For clean, neutral reverb use FDN instead. For
  deliberately lo-fi, vintage, or character-heavy reverb this is the right choice.
- At `n_combs = 2` and `room_scale = 0.3` with high `feedback` this produces an
  audible metallic resonance useful as a snare or tom body effect.

---

### 4. Granular Reverb -- Time-Scattered Grain Cloud

**Technique:** The input signal is continuously chopped into short overlapping grains
which are then re-scattered randomly across a longer time window before being
recombined. Unlike FDN or Schroeder reverbs (which are deterministic networks),
granular reverb is stochastic: no two passes through the same input produce the same
exact output. The character is smeared, washy, and pitched depending on grain size
and randomization. Large grains (> 100ms) with small scatter produce a smooth reverb
tail; small grains (< 20ms) with large scatter produce a characteristic "shimmer-sand"
texture. Pitch randomization per grain produces a chorus-like pitch spread.

**Grain parameters:**
- `grain_size_ms`: duration of each grain, Hann-windowed
- `scatter_ms`: time window over which grains are randomly placed (reverb "tail length")
- `density`: average number of grains active simultaneously (controls overlap)
- `pitch_spread`: each grain reads at a slightly different rate drawn from
  `N(1.0, pitch_spread)` — gives a de-tuned shimmer without a fixed interval

**Signal chain:**
1. Circular input buffer of `scatter_ms` duration — continuously records input
2. Grain scheduler: Poisson process at average rate `density / grain_size_ms`
   triggers new grain onsets. Each grain:
   a. Start position: random within `[read_pos - scatter_ms, read_pos]`
   b. Duration: `grain_size_ms` (can jitter ±`size_jitter`)
   c. Pitch rate: `1.0 + N(0, pitch_spread)` (1.0 = no pitch shift)
   d. Amplitude: `1 / density` (normalized so total output amplitude ≈ constant)
   e. Pan: uniform random in `[-width, +width]` (stereo)
3. Sum all active grains (windowed with Hann, overlapping)
4. Feedback: mix grain cloud output back into input buffer at `feedback` level
5. Output lowpass (tone) + drive
6. Dry/wet mix

**Grain pool implementation:**
Maintain a fixed-size grain pool (max `max_grains = 32`). Each grain is a small
struct: `{startSample, currentOffset, rate, amplitude, windowSize}`. On each audio
sample, advance active grains; retire completed ones; schedule new ones according to
Poisson rate. This is O(max_grains) per sample — at 32 grains and 44100 Hz, trivial.

**Parameters (12):**
| Parameter     | Range      | Default | Description                                       |
|---------------|------------|---------|---------------------------------------------------|
| scatter_ms    | 50–4000    | 800.0   | Reverb tail / scatter window length (ms)          |
| grain_size_ms | 10–200     | 60.0    | Individual grain duration (ms)                    |
| size_jitter   | 0–0.5      | 0.2     | Random variation on grain size (fraction)         |
| density       | 1–32       | 8       | Average simultaneous grain count (integer)        |
| pitch_spread  | 0–0.05     | 0.005   | Pitch rate standard deviation per grain           |
| feedback      | 0–0.8      | 0.3     | Grain cloud feedback into input buffer            |
| width         | 0–1        | 0.6     | Stereo random pan spread                          |
| freeze        | 0–1        | 0       | Freeze: stop recording to input buffer (bool)     |
| low_cut       | 20–500     | 80.0    | Highpass on output (Hz)                           |
| high_cut      | 1000–20000 | 9000.0  | Lowpass on output (Hz)                            |
| drive         | 0.5–3      | 1.1     | Output saturation                                 |
| mix           | 0–1        | 0.35    | Dry/wet mix                                       |

**Swift notes:**
- Grain struct in Swift:
  ```swift
  struct Grain {
      var bufferOffset: Int      // start position in circular input buffer
      var sampleOffset: Double   // current read position within grain (fractional)
      var rate: Double           // playback rate (1.0 ± pitch_spread)
      var windowSize: Int        // Hann window length in samples
      var amplitude: Double
      var panL: Double           // stereo pan coefficient
      var panR: Double
  }
  var grainPool: [Grain] = Array(repeating: Grain(), count: 32)
  ```
- Poisson grain scheduling: maintain a fractional accumulator of expected grains
  per sample (`grains_per_sample = density / (grain_size_ms * sr / 1000)`). Each
  sample, add this value; when it exceeds a threshold drawn from `Exponential(1)`,
  spawn a grain. In practice: draw a random `u ∈ [0,1]`, spawn if
  `u < grains_per_sample`. Simple and accurate for moderate densities.
- `freeze = 1`: stops updating the input circular buffer; grains continue reading
  from the frozen content. This produces the "infinite reverb" effect — a cloud
  of a moment in time, circulating forever. Toggle with a button in the UI.
- Pitch-shifted grain reading: advance `sampleOffset` by `rate` per audio sample,
  use linear interpolation into the circular buffer at fractional positions.
- At `grain_size_ms = 10`, `scatter_ms = 50`, `pitch_spread = 0`: this degrades
  toward a standard reverb tail (useful sanity check). At `grain_size_ms = 200`,
  `scatter_ms = 3000`, `pitch_spread = 0.02`: characteristic "heaven gate" shimmer.

---

### 5. Plate Reverb -- 2D Wave Equation on Metal

**Technique:** A plate reverb (EMT 140, AKG BX-20) suspends a large thin steel plate
under tension and excites it with a transducer. The plate's wave equation produces a
specific dispersion relation: unlike a spring (strongly dispersive), a plate is
*mildly* dispersive, giving a dense, smooth, relatively colorless diffuse tail with
a characteristic bright metallic onset. The plate reverb became the studio standard
for vocals and drums from the 1960s through the 1980s precisely because it is dense
without the resonances of a spring or the coloration of a Schroeder comb network.

The physical plate is approximated by a 2D waveguide mesh — a grid of bidirectional
delay elements. For efficiency, this is further reduced to a 1D approximation using
a dense FDN where the delay lengths are computed from the plate's aspect ratio and
wave speed, and the mixing matrix is a Householder reflection matrix (a different
unitary matrix from Hadamard, which produces a slightly different diffusion character).

**Householder mixing matrix (N=8):**
```
H = I - (2/N) * u * uᵀ  where u = [1, 1, ..., 1]ᵀ
// Per sample: y = x - (2/N) * sum(x) * [1, 1, ..., 1]
// i.e.: mean-subtract with scaling factor.
sum_x = x.reduce(0, +)
y[i] = x[i] - (2.0 / Double(N)) * sum_x
```
This is cheaper than Hadamard (one sum + N subtractions vs N log N butterflies)
and produces a flatter, more diffuse character suitable for the plate model.

**Delay line lengths for plate (aspect ratio 2:1, EMT 140 reference):**
```
base = [1021, 1129, 1213, 1327, 1447, 1559, 1663, 1789]  // at 44100 Hz
// Plate wave speed determines overall scale; use plate_size to scale all lengths.
```

**Signal chain:**
1. Predelay (very short, `predelay_ms` typically 5–20ms for plates)
2. Input diffusion: one allpass pair (shorter than FDN, plates are naturally diffuse)
3. Plate FDN loop (Householder mixing, 8 lines):
   a. Apply dispersive allpass per line (2 stages each, light dispersion)
   b. Apply loss filter: two-pole lowpass (models steel high-freq damping — steeper
      than one-pole, more characteristic of real plate behaviour)
   c. Householder mix
   d. Inject input
4. Stereo output taps: two adjacent lines for L/R
5. Output tone: shelf EQ (plates have characteristic 3–6 kHz brightness)
6. Dry/wet mix

**Parameters (11):**
| Parameter     | Range      | Default | Description                                       |
|---------------|------------|---------|---------------------------------------------------|
| plate_size    | 0.3–2.0    | 1.0     | Physical plate scale (scales delay lengths)       |
| predelay_ms   | 0–30       | 8.0     | Pre-delay (ms)                                    |
| decay_time    | 0.3–10     | 3.0     | RT60 at 1 kHz (s)                                 |
| damping       | 0–1        | 0.3     | High-frequency damping (0=bright, 1=dark)         |
| dispersion    | 0–1        | 0.2     | Allpass dispersive character per line             |
| diffusion     | 0–1        | 0.6     | Input diffusion allpass coefficient               |
| brightness    | -1–1       | 0.3     | Output shelf EQ: +1=boosted highs, -1=rolled off  |
| modulation    | 0–0.5      | 0.08    | Delay line modulation depth (reduces metallic res)|
| mod_rate      | 0.1–3      | 0.7     | Modulation LFO rate (Hz)                          |
| width         | 0–1        | 0.85    | Stereo width                                      |
| mix           | 0–1        | 0.3     | Dry/wet mix                                       |

**Swift notes:**
- The Householder mix is cheaper than Hadamard: one `sum` across N elements, then
  subtract `(2/N) * sum` from each element. At N=8: 8 multiplications vs 24 for
  Hadamard. Perceptible difference in character justifies having both algorithms.
- Two-pole loss filter: cascade two one-pole lowpass stages per delay line, same
  state management as one-pole but applied twice. Cutoff tracks `damping` parameter:
  `f_cut = sr/2 * (1 - damping)^2`. The squaring gives finer control in the upper
  range where ear sensitivity is highest.
- `brightness` shelf EQ: `output = signal + brightness * hp_signal` where
  `hp_signal = _hp(signal, 3000, sr)`. Simple but effective; real EMT 140 had a
  physical damper pad that worked similarly.
- `dispersion = 0.2` default is intentionally low — plates have much less dispersion
  than springs. Increasing it produces a hybrid plate-spring character.
- At `decay_time > 6` and `modulation = 0`, metallic resonances become audible.
  `modulation > 0` suppresses them by making the delay lengths time-varying. The
  EMT 140 had a physical damper for this reason; modulation is the digital equivalent.

---

### 6. Modal Reverb -- Resonant Mode Bank

**Technique:** Models a resonant space as a bank of damped sinusoidal resonators,
each corresponding to an acoustic mode (room resonance, body resonance, or chamber
frequency). Every mode oscillates at a specific frequency with a specific decay time;
the input signal excites all modes simultaneously, and the output is the sum of their
decays. This is mathematically dual to the Modal synthesis engine: where that engine
uses modes to model struck objects, here the same resonator bank models the acoustic
*space* rather than the source. The overlap is intentional — a short, resonant room
is acoustically indistinguishable from a large, resonant object.

Because modes are decoupled, the reverb is perfectly parallelizable and has no
feedback stability concerns. The density and character of the tail is entirely
determined by the mode frequency distribution and decay times.

**Mode frequency distributions:**
- `preset 0` — Small room: modes drawn from `f_n = n * c / 2L` (Schroeder formula),
  where `c = 343 m/s`, `L = room_length_m`. Spaced, identifiable low modes
  plus a denser high-mode region. Floor/ceiling/wall modes included.
- `preset 1` — Hall: larger `L`, lower mode density, long decay for all modes.
  Characteristic cathedral/concert hall bloom.
- `preset 2` — Metal box / chamber: inharmonic mode spacing using geometric series.
  Metallic, non-room character; similar to a snare wire or drum shell.
- `preset 3` — Tuned resonators: modes locked to a harmonic series at `base_freq`.
  Produces pitched reverb — input is colored toward the chosen fundamental.
  Useful for tonal instruments where the room should reinforce the key.
- `preset 4` — Custom: `freq_1..freq_8` and `decay_1..decay_8` are user-specified.

**Per-mode resonator (second-order IIR, matched z-transform of a damped sine):**
```
// For mode at frequency f_k with decay τ_k:
pole_radius  = exp(-π * bw_k / sr)     // bw_k = 1 / τ_k
pole_angle   = 2π * f_k / sr
a1 = -2 * pole_radius * cos(pole_angle)
a2 = pole_radius²
b0 = 1.0    // input coefficient (scale to normalize peak gain if desired)

// Per sample update:
y = b0 * x - a1 * s1 - a2 * s2
s2 = s1;  s1 = y
```
This is a direct form II resonator with two state variables per mode. Trivially
parallelizable; no mixing matrices or delay buffer management.

**Signal chain:**
1. Optional pre-filter (shape input spectrum going into modes)
2. N mode resonators in parallel, each receives the full input sample
3. Sum all mode outputs, scaled by `1 / sqrt(n_modes)` for normalization
4. Optional output allpass diffusion (smooth the sparse low-mode region)
5. Tone filter + dry/wet mix

**Parameters (12):**
| Parameter     | Range      | Default | Description                                       |
|---------------|------------|---------|---------------------------------------------------|
| preset        | 0–4        | 0       | Mode distribution preset (integer)                |
| room_length_m | 1–30       | 8.0     | Room length for mode spacing (presets 0–1)        |
| base_freq     | 20–500     | 55.0    | Fundamental for tuned/harmonic presets (Hz)       |
| n_modes       | 4–64       | 32      | Number of active resonators                       |
| decay_scale   | 0.1–5      | 1.0     | Global decay time multiplier                      |
| decay_spread  | 0–1        | 0.4     | Per-mode decay variation (0=all equal)            |
| freq_jitter   | 0–0.05     | 0.01    | Random per-mode frequency offset (fraction)       |
| damping       | 0–1        | 0.3     | High-mode rolloff (reduces high mode amplitudes)  |
| diffusion     | 0–1        | 0.4     | Output allpass diffusion coefficient              |
| low_cut       | 20–500     | 60.0    | Highpass on output (Hz)                           |
| high_cut      | 1000–20000 | 8000.0  | Lowpass on output (Hz)                            |
| mix           | 0–1        | 0.3     | Dry/wet mix                                       |

**Swift notes:**
- Resonator bandwidth `bw_k = 1 / τ_k` where `τ_k = decay_scale * base_decay[k]`.
  `base_decay[k]` from preset tables (lower modes decay slower in real rooms:
  `base_decay[k] ∝ 1 / f_k^0.5` is a reasonable approximation for preset 0).
- `decay_spread`: perturb each `τ_k` by `τ_k * (1 + uniform(-decay_spread, decay_spread))`.
  Without spread all modes start and end together → unnatural. With spread the tail
  becomes irregular and realistic.
- `freq_jitter`: similarly perturb `f_k` slightly. Prevents harmonic modes from
  building up periodically at exact multiples. Critical for preset 3 (tuned modes)
  to avoid obvious periodicity.
- `damping`: reduce amplitude of mode k by `damping^(k / n_modes)`. High-index modes
  (high frequencies) are progressively quieter, matching physical absorption.
- This engine shares the resonator kernel exactly with the Modal synthesis engine
  (`SynthEngine` #4). Both use the same second-order IIR. Factor the resonator loop
  into a shared utility function `_modal_resonators(input:, freqs:, decays:, sr:)`
  to avoid duplication — the synth engine excites with an impulse, this one excites
  with a continuous input signal.
- At `preset = 3` (tuned), `base_freq = 55` (A1), `n_modes = 16`, `decay_scale = 4`:
  a bass guitar note will bloom into a sustained pitched halo. Works as a primitive
  resonator-based harmonizer effect as well as a reverb.
- `n_modes = 64` at 44100 Hz: 64 × 2 multiplications + 2 state updates per sample
  = 256 multiply-accumulates. Easily handled by Accelerate (`vDSP_biquad`).
  Group all resonator states into a contiguous array and batch-process with
  `vDSP_biquadm` for maximum throughput.

---

## New DSP Primitives Required

Primitives not present in the current delay or synthesis codebase that these reverb
engines require:

| Function | Used by | Description | Complexity |
|---|---|---|---|
| `_hadamard(x: inout [Double])` | FDN | In-place Hadamard transform (N must be power of 2) | Easy |
| `_householder(x: inout [Double])` | Plate | In-place Householder mix: `x[i] -= (2/N)*sum` | Easy |
| `_allpass_cascade(x, stages, c, state)` | Spring, Plate | K allpass stages in series, persistent state | Easy |
| `_resonator(x, f, bw, sr, state)` | Modal | Second-order resonator, returns (y, new_state) | Easy |
| `_grain_read(buf, offset, rate, window_n)` | Granular | Single Hann-windowed grain read at fractional rate | Medium |
| `_poisson_trigger(accum, rate_per_sample)` | Granular | Probabilistic event trigger, returns (triggered, new_accum) | Easy |
| `_shelf_eq(x, freq, gain_db, sr, state)` | Plate | High-shelf EQ as biquad, persistent state | Easy |

### Implementation Notes

**`_hadamard`:** Butterfly in-place, exactly like FFT butterfly but with only additions.
N must be a power of 2. For N=8: 3 butterfly stages × 4 pairs = 24 add/sub operations.
Scale output by `1/sqrt(N)` for energy preservation. This is a standard operation;
look up the "Fast Walsh-Hadamard Transform" for the exact butterfly pattern.

**`_householder`:** Two lines of code:
```swift
func _householder(_ x: inout [Double]) {
    let n = x.count
    let s = x.reduce(0, +) * (2.0 / Double(n))
    for i in 0..<n { x[i] -= s }
}
```
At N=8: 9 operations total (1 sum + 8 subtracts). The simplest unitary mix.

**`_allpass_cascade`:** K iterations of the standard first-order allpass with a
persistent state array `[Double]` of length K. The state array must be a reference
type (or `inout`) to persist across calls. This is a straightforward extension of
the single-stage allpass already used in the waveguide effect.

**`_resonator`:** Second-order IIR resonator in direct form II. State = two doubles
`(s1, s2)`. Coefficients computed from `f` (Hz) and `bw` (Hz bandwidth). Returns
`(y, s1_new, s2_new)`. The biquad coefficients follow the standard matched z-transform
derivation; see the Spring Reverb notes above for the formula.

**`_grain_read`:** Read one sample from a circular buffer at a fractional position,
windowed by a Hann envelope. Requires the grain's current phase within its window
(for the Hann weight) and its current buffer position (for the sample value).
Uses `_interp_linear` from the Scanned engine for the fractional read.
Returns `(sample * hann_weight, advanced_position, advanced_phase)`.

**`_poisson_trigger`:** Maintains a float accumulator. Each call adds
`rate_per_sample`; draws a uniform random `u`; if `accum > -log(u)`, returns
`(true, accum - (-log(u)))`. Correct implementation of a Poisson point process
in discrete time. At low rates this simplifies to `return (Float.random() < rate_per_sample, ...)`.

---

## Relationship to Existing Engines

Several reverb effects reuse primitives or share structure with previously defined
synthesis engines and delay effects:

| Reverb | Shares with | What is reused |
|--------|-------------|----------------|
| FDN | Waveguide Network (delay) | `_allpass_interp`, `_circ_write/read` |
| Spring | Stochastic Engine (synth) | `_comb` primitive |
| Granular | Pulsar Engine (synth) | `_hann` window, grain scheduling pattern |
| Modal | Modal Engine (synth) | Resonator IIR kernel, preset frequency tables |
| Plate | FDN reverb | Delay line management, modulation pattern |
| Diffusion | All comb-based effects | `_one_pole_lp`, circular buffer |

The most valuable cross-connection is the **Modal Engine ↔ Modal Reverb** pair:
the same resonator IIR can model either a struck source (synth) or a resonant space
(reverb). A percussion sound from the Modal synth engine fed through the Modal reverb
at `preset = 3` (tuned modes) creates a matched source-space pair — both the sound
and the room are tuned to the same fundamental. This is not achievable with any other
reverb topology.

---

## Implementation Priority

| Priority | Reverb | Reason |
|---|---|---|
| 1 | Diffusion (Schroeder) | Simplest structure; shares existing comb/allpass primitives |
| 2 | Modal | Reuses Modal synth resonator; immediately useful on percussion |
| 3 | FDN | Foundation for modern reverb; Hadamard is one new primitive |
| 4 | Plate | Extends FDN with Householder mix + dispersion; low incremental cost |
| 5 | Spring | New allpass cascade primitive; distinctive character worth the effort |
| 6 | Granular | Most complex scheduler; implement after grain primitives proven in Pulsar |

---

## Shared Architecture Notes

All reverb effects share the same stateful class pattern as delay effects:

```swift
class FDNReverb: ReverbEffect {
    private var delayLines: [[Double]]      // N delay line buffers
    private var writePositions: [Int]       // one write pointer per line
    private var lossStates: [Double]        // one-pole state per line
    private var diffuseState: (Double, Double) = (0, 0)  // input allpass states
    private var modPhase: Double = 0.0      // LFO phase for modulation

    init(sr: Double) {
        // Allocate for maximum room_size = 3.0
        let maxLength = Int(1789 * 3.0) + 64  // largest prime × max scale + headroom
        delayLines = Array(repeating: [Double](repeating: 0, count: maxLength),
                           count: 8)
        writePositions = [Int](repeating: 0, count: 8)
        lossStates = [Double](repeating: 0, count: 8)
    }

    func process(input: [Double], sr: Double, params: [String: Double]) -> [Double] {
        // ...
    }
}
```

When parameters change mid-render (e.g. `room_size` changes): do **not** reallocate
buffers. Allocate at `init` for maximum parameter values and use only a portion.
For parameters that change delay line lengths (room_size, spring_length_ms), allow
the change to take effect gradually — the new length will be correct after one full
delay line cycle, which is inaudible in practice.

Parameter convention: all integer parameters (`preset`, `n_lines`, `n_modes`,
`n_combs`, `freeze`, `dual_spring`) are passed as `Double` and cast with
`Int(params["key"] ?? defaultValue)` — same convention as all other engines.

**Stereo output:** All six reverb effects output a stereo signal internally. The
`process` function returns a mono-compatible signal (L+R summed) unless the calling
code requests stereo via a separate `processStereo` variant. For the step sequencer,
a mono output is sufficient; add `processStereo` when a stereo mixer layer is added.
