# Synthesis Engines -- As-Built Reference

> **As-built sync: 2026-11-07.** Audited against the Swift engines
> (`Sources/GroovyBox/SynthEngines/`), the C++ voices and slot tables
> (`Sources/GroovyDSP/`) and the setup publisher. The former proposal list
> `NEW_SYNTH_ENGINES.md` is retired; what was still true is folded in here
> (see "Considered and dropped" at the end).

Polytope has fifteen synthesis engines. Fourteen are in the engine picker
(`SynthEngines.all`); QuindarTone is hidden (`SynthEngines.hidden`) and only
a track renamed CAPCOM selects it. Every engine plays live in the C++ core
(GroovyDSP): each hit is a voice in the streaming pool, so a Sound knob
bound to an LFO moves inside a ringing hit. Each engine also has a Swift
implementation of the `SynthEngine` protocol, which owns the param names,
ranges, defaults, menus and readout units, and which stays the seeded
reference the fidelity tests compare the C++ voice against.

```swift
protocol SynthEngine {
    var name: String { get }                 // the key for every engine table
    var subtitle: String { get }             // picker subtitle
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }
    var paramUnits: [String: ParamUnit] { get }
    var discreteParams: [String: [String]] { get }   // menus; default [:]
    var paramHelp: [String: String] { get }          // default [:]
    var isTonal: Bool { get }                        // default false
    var group: String? { get }                       // picker group ("FM"); default nil
    var streamKind: Int32 { get }                    // GDSP_ENGINE_*; 0 = silent
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float]
}
// Extension: render(sampleCount:sampleRate:params:) forwards a random seed
// (the app). Tests use the seeded render (`SeededRenderTests` guards it).
```

| Engine (`name`) | Subtitle | `GDSP_ENGINE_*` | Tonal | Default on |
|---|---|---|---|---|
| PitchSweepDrum | Analog kick | 2 | no | kick |
| DualOscNoise | Snare wire | 3 | no | snare |
| MetallicPartials | Cymbal | 4 | no | hihat, openhat |
| LayeredTransient | Hand clap | 5 | no | clap |
| Stochastic | Xenakis probability | 13 | no | |
| QuindarTone (hidden) | Apollo comm tone | 15 | no | CAPCOM rename |
| KarplusStrong | Plucked string | 6 | yes | bass |
| Modal | Struck resonance | 7 | yes | |
| FM2Op | 2-op FM synth | 8 | yes | |
| FM4Op | 4-op FM synth | 9 | yes | |
| Waveguide | Bidirectional delay | 1 | yes | |
| VOSIM | Vocal formant | 11 | yes | |
| Pulsar | Periodic burst | 12 | yes | |
| PhaseDist | CZ-style phase dist | 10 | yes | |
| Scanned | Mass-spring network | 14 | yes | |

Engine ids are append-only (`include/GroovyDSP.h`). The default tracks are
`SynthEngines.defaultEngines`.

**Reading the tables.** Range and default come from the Swift
`paramRanges` / `defaultParams`; the C++ slot tables (`<Engine>.h`) carry
the same ranges and clamp every slot to them (NaN becomes the lower bound).
"Readout" is the knob's `ParamUnit`: Hz; s (shown in ms below 999.5 ms,
"1.00s" above); % (0-1 shown as a percentage); %% (the same with two
decimals, for damping knobs near 1); x (a ratio or drive, "2.50x"); st
(semitones, "13.0 st"); ms (milliseconds); Tune (signed semitones, "+7.0 st", "0.0 st"); count
(whole number); number (plain); menu (the menu label). Menu params are
stored as Doubles and truncated with `Int()`. Knobs whose key contains
`decay`, `time`, `pitch` or `freq`, and `ks_ring`, use a squared knob curve
(fine control at the low end); the rest are linear (`ParamCurve`).

---

## Percussion engines

Percussion engines ignore the step's note and have no Tune knob. A hit is
half a second (`sr / 2` samples), calibrated once per track.

### PitchSweepDrum -- analog kick

**Technique:** a pitch-dropping sine body with a sub an octave below it, a
short Karplus-Strong membrane burst and a noisy click transient, then
optional fold and asymmetric bias before the output stage.

**Signal chain:**
1. Body: sine (plus 0.12 of its second harmonic) on the sweep
   `f(t) = body_freq * 2^pitch_drop * exp(-t / pitch_time) + body_freq`,
   clamped to 10-1200 Hz, with an exponential decay of `body_decay`.
2. Sub: sine at half the sweep frequency, `sub_level`, decay `1.4 * body_decay`.
3. Membrane: 60 ms Karplus-Strong burst at `1.7 * body_freq` (feedback
   0.88, pink-noise excitation, 35 ms decay, level 0.16).
4. Click: 22 ms sine at `click_tone` with decay `click_decay`, plus 0.35
   of pink noise, through a fixed band-pass at 3.8 kHz (6.4 kHz wide),
   times `click_level`.
5. Sum, then wave fold blended by `tone_fold` (fold drive `1 + 2.5 * tone_fold`).
6. Asymmetric bias (`asym`): positive half times `1 + 1.5 asym`, negative
   half times `1 - 0.6 asym`.
7. High-pass at `hp_freq` (double state), 50 ms raised-cosine fade at the
   end of the hit, normalise, saturation (`drive`, symmetric).

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| body_freq | 30-120 | 52 | Hz | Sweep end frequency (the body pitch) |
| pitch_drop | 1-5 | 2.0 | x | Sweep depth: start is `body_freq * (1 + 2^pitch_drop)` |
| pitch_time | 0.01-0.15 | 0.038 | s | Sweep time constant |
| body_decay | 0.05-0.5 | 0.1625 | s | Body decay (sub uses 1.4x) |
| click_tone | 800-6000 | 2800 | Hz | Click sine frequency |
| click_decay | 0.002-0.02 | 0.006 | s | Click decay |
| click_level | 0-1 | 0.55 | % | Click level |
| sub_level | 0-0.8 | 0.35 | % | Sub level |
| drive | 0.5-11 | 2.2 | x | Output saturation drive |
| asym | 0-1 | 0 | % | Pre-saturation asymmetric bias |
| tone_fold | 0-1 | 0 | % | Wave-fold blend |
| hp_freq | 10-80 | 28 | Hz | Output high-pass |

**Streamed:** every param is an LFO target. `body_freq` is split: the
membrane pitch and mode are fixed at trigger from the base value, the live
value drives the sweep. The click and membrane pink peaks come from
`prepare`. The output high-pass runs with double state on both sides
(`HighpassD` / `highpassDouble`), because a float recursion near z = 1 at low
`hp_freq` makes input-dependent noise.

---

### DualOscNoise -- snare

**Technique:** two phase-coupled sine modes for the two drum heads, a shell
body thump, and band-passed pink noise with a tonal ring for the wires.
Head and wire are mixed with an equal-power crossfade.

**Signal chain:**
1. Heads: `sin(phi1 + coupling * sin(phi2)) + 0.65 * sin(phi2 + coupling * sin(phi1))`
   at `head_freq` / `head_freq2`, with decay `0.005 + (head_decay - 0.005) * head_ring`,
   times `cos(head_wire * pi / 2)`.
2. Shell body: sines at `body_freq` and `1.58 * body_freq` (0.4), decay
   `body_decay`, level `2 * body_level`, cut at `4 * body_decay`.
3. Wires: pink noise through a band-pass at `wire_tone` (0.8 x wire_tone
   wide), plus a sine at `wire_tone` scaled by `wire_ring` with decay
   `0.4 * wire_decay`; the sum decays with `wire_decay` and is scaled by
   `sin(head_wire * pi / 2)`.
4. Wire fold blended by `fold_amt` (fold drive `1.5 + 4 * fold_amt`); the
   fold acts on the wires only.
5. Sum heads, body and wires; high-pass at 55 Hz, normalise, saturation
   (`drive`, asymmetry 0.2), then x1.4.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| head_freq | 80-400 | 177 | Hz | Top head frequency |
| head_freq2 | 150-600 | 286 | Hz | Bottom head frequency |
| coupling | 0-0.8 | 0.16 | % | Phase coupling between the heads |
| head_decay | 0.01-0.2 | 0.016 | s | Head decay at full ring |
| head_ring | 0-1 | 0.20 | % | Head ring: 0 = 5 ms, 1 = `head_decay` |
| wire_decay | 0.04-0.5 | 0.08 | s | Wire decay |
| head_wire | 0.1-0.9 | 0.30 | % | Head / wire equal-power balance (higher = more wire) |
| wire_tone | 2000-12000 | 4500 | Hz | Wire band-pass centre and ring pitch |
| wire_ring | 0-1 | 0.18 | % | Tonal wire ring level |
| body_level | 0-1 | 0.40 | % | Shell body level |
| body_freq | 60-250 | 120 | Hz | Shell body frequency |
| body_decay | 0.01-0.12 | 0.035 | s | Shell body decay |
| drive | 0.5-5 | 1.4 | x | Output saturation drive |
| fold_amt | 0-0.8 | 0.16 | % | Wire wave-fold blend |

**Streamed:** every param is an LFO target. `body_decay` is split: the body
cut (`4 x body_decay`) comes from the base value at trigger, the live value
drives the body envelope; once it is modulated the body fades into its cut
(latched cut fade). The wire pink peak comes from `prepare`.

---

### MetallicPartials -- hi-hat and open hat

**Technique:** up to ten sine partials on circular-plate (Bessel zero)
ratios, stretched by an inharmonicity power, with an FM plate shimmer and a
filtered white / pink noise layer.

**Signal chain:**
1. Partials p = 1..`tone_partials` on the ratios 1.000, 1.413, 1.732, 2.078,
   2.449, 2.887, 3.317, 3.742, 4.123, 4.583, each raised to
   `1 + 1.5 * inharmonicity`, times `base_freq` (clamped to 20 Hz .. 0.48 sr);
   level `0.45 / p^0.4`, decay `0.35 * decay / (1 + 0.12 (p - 1))`.
2. Plate shimmer (above 0.01): a carrier at `base_freq` phase-modulated by
   `3.7 * base_freq` with index `3 * plate_shimmer`, decay `decay`, level 0.85.
3. The tonal sum takes a further envelope of `0.28 * decay`.
4. Noise: white x `(1 - noise_color)` plus pink x `noise_color`,
   high-passed at `0.3 * base_freq`, low-passed at `min(3.5 * base_freq, 0.46 sr)`,
   decay `1.15 * decay`, level 0.9.
5. Sum (the sound lasts `max(8 * decay, 35 ms)`), high-pass at
   `max(800, 0.22 * base_freq)`, normalise, saturation (`drive`, asymmetry 0.12).

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| decay | 0.008-1.2 | 0.038 | s | Master decay (all envelopes scale from it) |
| base_freq | 1500-8000 | 7000 | Hz | Lowest partial |
| tone_partials | 3-10 | 5 | menu | Number of partials |
| inharmonicity | 0-0.8 | 0.55 | % | Stretch of the partial ratios |
| plate_shimmer | 0-1 | 0.08 | % | FM plate shimmer depth |
| noise_color | 0-1 | 0.72 | % | Noise blend, white (0) to pink (1) |
| drive | 0.5-4 | 1.6 | x | Output saturation drive |

**Streamed:** every continuous param is an LFO target; `tone_partials` is a
menu read at trigger. `decay` is split: the hit length comes from the base
value at trigger, the live value drives the partial, plate, tonal and noise
envelopes; once modulated, the tonal and noise sum fades into the hit end
(latched cut fade). The pink peak comes from `prepare`. Chokes follow the
track choke groups (the hats share one by default); a choked voice fades
over 180 samples.

---

### LayeredTransient -- clap

**Technique:** four stages model a hand clap: a smack transient, staggered
noise layers (the 808-style multi-hit), a tonal colour band and an airy room
tail. Defaults to a punchy 808 clap; `body_spread` goes from tight
electronic to loose acoustic.

**Signal chain:**
1. Smack (5 ms): white noise band-passed at 2 kHz (3 kHz wide) plus a
   1.8 kHz click sine (its own 1 ms decay at 0.6), the sum then taking the 3 ms envelope, level `1.8 * smack_level`.
2. Body: `body_layers` layers starting at 4 ms, the last one `body_spread`
   ms after the first. Each layer is 0.7 pink + 0.3 white noise through a
   band-pass at `600 + 120 * layer` Hz (2.5 kHz wide), 18 ms decay, 50 ms
   long, fading out over its last 10 ms (raised cosine, 0 on its last
   sample); level `2 * body_level * (1 + 0.12 * layer)`.
3. Tone (60 ms): pink noise through a band-pass at `tone_freq` (1.2 x
   tone_freq wide), run twice, decay `tone_decay`, level `2.5 * tone_level`.
4. Air from `air_start` ms: white x `air_color` + pink x `(1 - air_color)`,
   high-passed at 1.2 kHz, plus a 3.2 kHz ring (0.15, decay `0.7 * air_decay`),
   decay `air_decay`, 3 ms fade-in, length `max(0.3 s, 5 * air_decay)`.
5. Wave fold blended by `fold_amt` (fold drive 2), high-pass at 120 Hz,
   normalise, saturation (`drive`, asymmetry 0.25).

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| smack_level | 0-1 | 0.8 | % | Smack level |
| body_layers | 3-8 | 4 | count | Number of staggered layers |
| body_spread | 1-80 | 8 | ms | Time from the first layer to the last |
| body_level | 0-1 | 0.7 | % | Body layers level |
| tone_freq | 800-3000 | 1200 | Hz | Tone band centre |
| tone_decay | 0.01-0.12 | 0.04 | s | Tone decay |
| tone_level | 0-1 | 0.5 | % | Tone level |
| air_start | 5-80 | 30 | ms | Air tail onset |
| air_decay | 0.03-0.35 | 0.09 | s | Air tail decay |
| air_color | 0-1 | 0.6 | % | Air noise colour, 0 pink (dark) to 1 white (bright) |
| air_level | 0-1 | 0.3 | % | Air tail level |
| drive | 0.5-6 | 2.0 | x | Output saturation drive |
| fold_amt | 0-0.8 | 0.1 | % | Wave-fold blend |

**Streamed:** every param is an LFO target except the structural
`body_layers`, `body_spread` and `air_start`, which set the layout of the
clap at trigger and are not offered as targets (an old binding to them is
inactive). `air_decay` is split: the air length comes from the base value
at trigger, the live value drives the air and ring envelopes. The tone stops
at a fixed 60 ms. Once `tone_decay` or `air_decay` is modulated, that stage
fades into its cut (latched cut fade). The 10 ms layer fade is in both the
C++ voice (`LTLayout::fade`) and the Swift reference; measured when it went
in, an isolated layer's last 1 ms dropped from -18.7 dB to -44.8 dB of its
loudest 1 ms and the whole-hit RMS moved -0.019 dB. `prepare` supplies the
pink peaks of each layer, the tone and the air, and the end state of the
tone band-pass's first pass.

---

### Stochastic -- Xenakis probability synthesis

**Technique:** control points drawn from a probability distribution at a
set density, joined by one of six interpolation modes, then crushed,
resonated and folded. Ranges from soft noise to harsh digital crackle.

**Signal chain:**
1. Control points every `sr / st_density` samples. Each point's step is
   `st_step * (1 + st_chaos * r)` (r uniform in -1..1); the distribution
   draw is pulled towards the previous point by `st_walk` and clamped to -1..1.
2. Interpolate between points (mode `st_interp`), times an exponential decay
   of `st_body_decay`.
3. Bit crush above 0.01: quantise to `max(2, 256 * (1 - 0.97 st_crush))` levels.
4. Resonance above 0.01: band-pass at `st_res_freq` with Q `0.5 + 10 st_resonance`,
   mixed as `dry * (1 - r) + 3 * band * r`.
5. Wave fold blended by `st_fold` (fold drive `1 + 4 st_fold`), high-pass at
   `st_hp`, normalise, saturation (`st_drive`, symmetric).

| # | Distribution | Character |
|---|---|---|
| 0 | Uniform | Flat, even: wind, hiss |
| 1 | Gaussian | Bell curve: natural, organic |
| 2 | Cauchy | Heavy tails: crackle, spikes |
| 3 | Logistic | Gritty, textured |

| # | Interpolation | Character |
|---|---|---|
| 0 | None | Sample and hold: digital, harsh |
| 1 | Linear | Angular, gritty |
| 2 | Cubic | Catmull-Rom: smooth, flowing |
| 3 | Sinusoidal | Cosine ease: wobbly, liquid |
| 4 | Exponential | Cubic ease-in (`frac^3`): percussive, spiky |
| 5 | Drunk | Linear plus a fading random wobble: chaotic |

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| st_density | 20-12000 | 2000 | Hz | Control points per second |
| st_dist | 0-3 | 1 | menu | Distribution |
| st_interp | 0-5 | 1 | menu | Interpolation mode |
| st_walk | 0-1 | 0.3 | % | Random-walk constraint |
| st_step | 0.1-2 | 0.6 | x | Step size |
| st_resonance | 0-1 | 0 | % | Resonant band-pass amount |
| st_res_freq | 100-8000 | 1000 | Hz | Resonance centre |
| st_body_decay | 0.02-1 | 0.15 | s | Amplitude decay |
| st_chaos | 0-1 | 0.3 | % | Per-point step randomisation |
| st_crush | 0-1 | 0 | % | Bit reduction |
| st_drive | 0.5-11 | 1.5 | x | Output saturation drive |
| st_hp | 20-800 | 40 | Hz | Output high-pass |
| st_fold | 0-1 | 0 | % | Wave-fold blend |

**Streamed:** every continuous param is an LFO target; `st_dist` and
`st_interp` are held per hit. Control points are generated lazily into a
four-point ring, two points ahead of playback, from stream 0 (chaos, then
the distribution draw, per point); the Drunk wobble draws from stream 1.
The voice re-reads the samples-per-point from the live `st_density` at each
segment boundary, so a density LFO changes the point rate from the next
point on without a jump; once it differs from its trigger value, the
end-of-hit clamp on the point index is lifted. `st_walk`, `st_step` and
`st_chaos` act when a point is generated; the rest act per sample. The
band-pass runs on every sample and is mixed in while the live resonance is
above 0.01, so its state stays continuous under an LFO. The output
high-pass runs with double state on both sides.

---

### QuindarTone -- Apollo comm tone (hidden)

**Technique:** a pure sine burst with coloured noise, mains hum, transistor
distortion and telephone-band filtering: the NASA ground-to-capsule tones.
Inspired by the AJH Synth Lunar Module. Not in the picker: renaming a track
CAPCOM selects it (`PatternView.setDisplayName`), and a saved CAPCOM track
reloads with it (`SynthEngines.named`).

**Background:** during the Apollo program, NASA used two short tones to mark the beginning and end of ground-to-capsule transmissions. The 2525 Hz "intro" tone signaled the start, and the 2475 Hz "outro" tone signaled the end. Named after the Quindar company that built the equipment, these tones became one of the most recognizable sounds of the space age. They continued into the early Space Shuttle missions before being phased out, then made a comeback when SpaceX re-introduced them for Dragon Crew Capsule communications and NASA adopted them again for the Orion capsule on Artemis missions. The engine recreates them -- not because a drum machine needs comm tones, but because some sounds are too iconic not to synthesize.

**Signal chain:**
1. Sine at `tone_freq` for `tone_duration`, 2 ms linear attack and release,
   level `tone_level`.
2. Noise during the tone (above 0.001): white x `noise_color` + pink x
   `(1 - noise_color)`, 2 ms attack, level `noise_level`.
3. Hum during the tone (above 0.001): sine at `hum_freq`, level `hum_level`.
4. Distortion above 0.01: `tanh(x * d) / tanh(d)` with `d = 1 + 4 distort`.
5. High-pass at `bw_lf_cut`, low-pass at `bw_hf_cut`, normalise. No output
   saturation stage.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| tone_freq | 2475-2525 | 2525 | Hz | Tone (2525 intro, 2475 outro) |
| tone_duration | 0.05-0.5 | 0.25 | s | Tone length |
| tone_level | 0-1 | 0.35 | % | Tone level |
| noise_level | 0-0.6 | 0.15 | % | Noise level |
| noise_color | 0-1 | 0.4 | % | Noise colour, 0 pink to 1 white |
| bw_lf_cut | 100-1000 | 300 | Hz | Band-limit high-pass |
| bw_hf_cut | 1500-8000 | 3400 | Hz | Band-limit low-pass |
| distort | 0-1 | 0.1 | % | Transistor distortion |
| hum_level | 0-0.3 | 0.05 | % | Mains hum level |
| hum_freq | 50-60 | 60 | Hz | Mains frequency (50 EU, 60 US) |

**Streamed:** `tone_duration` is structural (not a target): read at trigger,
it sets the tone length and the pink-noise normalisation peak, which
`prepare` puts in `aux[0]`. Every other param is an LFO target. White noise
is stream 0 and pink stream 1, both drawn on every tone sample and added
only while the live `noise_level` is above 0.001. Tone and hum run on double
phase accumulators; the filters are float biquads re-tuned every 16 samples.
Worst fidelity against the seeded Swift render measured -71.09 dB RMS.

---

## Tonal engines

Tonal engines play the step's note (C1-B3; on the bass track it is set in
the pitch editor) offset by their Tune knob, and can go on any track. A hit
is one second (`sr` samples). See "Tune" under the shared notes.

### KarplusStrong -- plucked string

**Technique:** a Karplus-Strong string from 80 Hz up and a four-partial
additive voice below, both on a bent pitch that drops from up to two octaves
above the note onto it, with harmonics and a sub. The Swift engine is a
sample-for-sample port of the C++ voice (`KarplusVoice`).

**Signal chain:**
1. Pitch `p(t) = note * 2^(tune/12) * 2^((ks_bend / 12) * exp(-t / bend_time))`,
   clamped to 20-4000 Hz. It moves everything below: string length, partials,
   harmonics and sub.
2. Voice, chosen at trigger from the tuned trigger pitch:
   - 80 Hz and up (E2-B3 at Tune 0): a pink-noise burst in a delay line
     (fractional, slewed by at most 0.5 samples per sample), averaged by
     `ks_brightness`, through a loop low-pass at `0.45 * ks_brightness * sr`,
     times the loop gain `10^(-3 / (ks_ring * p))` (60 dB in `ks_ring`
     seconds), through the slope-1 in-loop drive
     `(tanh(g x + b) - tanh(b)) / g`, `g = 1 + 4 ks_loop_drive`,
     `b = 0.25 ks_loop_drive`. The loop runs for 0.8 s, then the last sample
     tails off exponentially.
   - Below 80 Hz (C1-D2): partials k = 1..4 at levels 1, 0.35, 0.18, 0.08,
     each times `ks_brightness^(k-1)`, decaying 60 dB in `ks_ring / sqrt(k)`,
     summed, saturated by `tanh(g(x+b)) - tanh(b)` (the same drive, but not the loop's `(tanh(gx+b)-tanh(b))/g`; unnormalised), plus 4% pink noise.
3. The voice takes the body envelope (`body_decay`).
4. Harmonics: `0.5 sin(2 phase) + 0.25 sin(3 phase)`, decay `0.65 * body_decay`,
   level `harmonics`.
5. Sub: sine an octave below the pitch or at it (`sub_octave`), decay
   `sub_decay`, level `sub_level`.
6. Sum, low-pass at `lp_cutoff`, high-pass at 22 Hz (double state),
   normalise, saturation (`drive`, asymmetry `asym`).

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| ks_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| ks_bend | 0-24 | 13 | st | Bend start, semitones above the note |
| bend_time | 0.01-0.1 | 0.038 | s | Bend time constant |
| ks_ring | 0.05-8 | 4.0 | s | Ring: 60 dB decay time of string and partials |
| ks_brightness | 0.3-1 | 0.72 | % | Loop low-pass; tilts the additive partials |
| ks_loop_drive | 0-1 | 0.15 | % | In-loop / additive saturation |
| sub_level | 0-0.8 | 0.42 | % | Sub level |
| sub_decay | 0.1-1 | 0.45 | s | Sub decay |
| sub_octave | 0-1 | 0 | menu | "-1 OCT" or "NOTE" |
| body_decay | 0.1-0.8 | 0.30 | s | Body envelope (harmonics use 0.65x) |
| harmonics | 0-0.5 | 0.18 | % | 2nd and 3rd harmonic level |
| drive | 0.5-6 | 1.9 | x | Output saturation drive |
| asym | 0-0.8 | 0.35 | % | Output saturation asymmetry |
| lp_cutoff | 200-8000 | 1400 | Hz | Output low-pass |

**Streamed:** every continuous param is an LFO target; `sub_octave` is a
menu read at trigger. The string-or-additive choice is made once at trigger
and kept for the hit. Because the in-loop drive has slope at most 1, Ring
(times the loop filter) alone decides whether the string sustains, at any
Loop Drive. `prepare` supplies the pink peak of noise stream 0 over the hit
(`aux[0]`). The additive phase is a `double` accumulator.

---

### Modal -- struck object resonance

**Technique:** a band-passed noise strike and a bank of decaying sine modes
on a controllable harmonic-to-metallic series: bells, woodblocks, bars and
pitched percussion.

**Signal chain:**
1. Strike (30 ms, above 0.001): white noise through a band-pass at
   `strike_freq` (0.8 x wide), decay `strike_decay`, level `strike_level`.
2. Modes n = 1..`body_modes` at `f * n^body_spread + body_inharm * n^2 * f`
   (f = the tuned note; clamped to 0.45 sr), level `1 / n`, decay
   `body_decay / (1 + 0.3 (n - 1))`, lasting `5 * body_decay`.
3. High-pass at `hp_freq` (double state), normalise, saturation (`drive`, symmetric).

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| strike_freq | 100-12000 | 440 | Hz | Strike band centre |
| strike_decay | 0.001-0.2 | 0.008 | s | Strike decay |
| strike_level | 0-1 | 0.7 | % | Strike level |
| body_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| body_decay | 0.03-1.0 | 0.15 | s | Mode decay (higher modes faster) |
| body_modes | 2-8 | 4 | count | Number of modes |
| body_spread | 1.0-3.0 | 1.4 | number | Mode exponent (1 harmonic, above 1 metallic) |
| body_inharm | 0-0.1 | 0.02 | % | Quadratic inharmonicity |
| drive | 0.5-11 | 1.5 | x | Output saturation drive |
| hp_freq | 20-800 | 40 | Hz | Output high-pass |

**Streamed:** every param is an LFO target except the structural
`body_modes` (read at trigger). `body_decay` is split: the body length
(`5 x body_decay`) comes from the base value at trigger, the live value
drives the mode envelopes. The strike stops at a fixed 30 ms. Once
`body_decay` or `strike_decay` is modulated, that stage fades into its cut
(latched cut fade). The strike always runs and is added while the live
`strike_level` is above 0.001, so an LFO can raise a strike from a base of
0. Mode sines use a `double` phase accumulator (bit-exact with the Swift
`sin(Float(i) * w)` while the pitch is constant).

---

### FM2Op -- 2-operator FM

**Technique:** Yamaha-style FM with four routings and a TX81Z waveform
subset; Op2 can feed back on itself. Shares the "FM" picker group with FM4Op
(the cheaper of the two, kept for older iPads).

| # | Menu label | Routing |
|---|---|---|
| 1 | 1: Serial | Op2 -> Op1 |
| 2 | 2: Serial+FB | Op2 (self-feedback) -> Op1 |
| 3 | 3: Parallel | Op1 + Op2 |
| 4 | 4: Parallel+FB | Op1 + Op2 (self-feedback) |

| # | Waveform | Formula |
|---|---|---|
| 0 | Sine | `sin` |
| 1 | Half Sine | `max(0, sin)` |
| 2 | Abs Sine | `abs(sin)` |
| 3 | Squared | `sin^2` |

**Signal chain:** both operators share one attack ramp (`fm_attack`); each
has its own exponential decay. Modulation and feedback are in radians
(`out * level * 2 pi`; feedback `prev * op2_feedback * 2 pi`, algorithms 2
and 4 only). Output: high-pass at `fm_hp` (double state), normalise,
saturation (`fm_drive`, symmetric), x0.45.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| fm_algo | 1-4 | 1 | menu | Algorithm |
| fm_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| fm_attack | 0.001-0.05 | 0.003 | s | Attack ramp (both operators) |
| fm_drive | 0.5-11 | 1.5 | x | Output saturation drive |
| fm_hp | 20-400 | 30 | Hz | Output high-pass |
| op1_freq | 0.5-16 | 1.0 | x | Op1 frequency ratio |
| op1_wave | 0-3 | 0 | menu | Op1 waveform |
| op1_level | 0-1 | 1.0 | % | Op1 level |
| op1_decay | 0.01-2 | 0.3 | s | Op1 decay |
| op2_freq | 0.5-16 | 2.0 | x | Op2 frequency ratio |
| op2_wave | 0-3 | 0 | menu | Op2 waveform |
| op2_level | 0-1 | 0.8 | % | Op2 level / modulation depth |
| op2_decay | 0.01-2 | 0.2 | s | Op2 decay |
| op2_feedback | 0-1 | 0 | % | Op2 self-feedback |

**Streamed:** every continuous param is an LFO target. `fm_algo`,
`op1_wave` and `op2_wave` are held per hit (out-of-range values clamp to the
nearest valid one). Operator decays are `ExactDecay` (bit-exact until a
decay LFO moves, then a latched envelope with no level jump). An
`fm_attack` LFO acts only during the attack (`AttackRamp`) and never
re-attacks. Full-depth Op2 feedback is chaotic, so the operator loop mirrors
the Swift float phase arithmetic sample for sample.

---

### FM4Op -- 4-operator FM

**Technique:** TX81Z-inspired 4-op FM with per-operator ratio, waveform,
attack-decay envelope and self-feedback, and eight static routings.
Operators run in order 4 -> 1 each sample, so every source is ready before
it is used.

| # | Menu label | Edges | Carriers | Sound |
|---|---|---|---|---|
| 1 | 4->3->2->1 | 4->3, 3->2, 2->1 | 1 | Linear chain: brightest, brassy / lead |
| 2 | (4,3)->2->1 | 4->2, 3->2, 2->1 | 1 | Two mods into Op2, then chain |
| 3 | 4->3->1, 2->1 | 4->3, 3->1, 2->1 | 1 | Dual mod path: thick |
| 4 | 4->3, 2->1 | 4->3, 2->1 | 1, 3 | Two pairs: DX7 EP gesture |
| 5 | 4->1, 3->1, 2->1 | 4->1, 3->1, 2->1 | 1 | Triple mod, one carrier: dense |
| 6 | 4->3, +1+2+3 | 4->3 | 1, 2, 3 | One mod, three carriers |
| 7 | 3->2, +1+2+4 | 3->2 | 1, 2, 4 | Mid mod, three carriers |
| 8 | 1+2+3+4 | none | 1, 2, 3, 4 | Full additive: bell, organ |

| # | Waveform | Formula |
|---|---|---|
| 0 | Sine | `sin` |
| 1 | Half Sine | `max(0, sin)` |
| 2 | Abs Sine | `abs(sin)` |
| 3 | Squared | `sin^2` |
| 4 | Quarter Sine | `max(0, sin(2 phase))` |
| 5 | Alt Sine | `sin(2 phase)` in the first half cycle, 0 in the second |
| 6 | Half Sine Sq | `max(0, sin)^2` |
| 7 | Abs Sine Sq | `abs(sin)^2`, the same wave as Squared |

Indices 0-3 match FM2Op.

**Signal chain:** each operator's phase input is its phase plus its own
previous output times `feedback * 2 pi` plus each incoming source's output
times that source's `level * 2 pi`. Carriers sum at their own level.
Output: high-pass at `fm_hp` (double state), normalise, saturation
(`fm_drive`, symmetric), x0.45.

| Parameter | Range | Default (op1 / op2 / op3 / op4) | Readout | Description |
|---|---|---|---|---|
| fm_algo | 1-8 | 1 | menu | Algorithm |
| fm_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| fm_drive | 0.5-11 | 2.0 | x | Output saturation drive |
| fm_hp | 20-400 | 30 | Hz | Output high-pass |
| op{1..4}_freq | 0.5-16 | 1.0 / 1.0 / 3.0 / 7.0 | x | Frequency ratio |
| op{1..4}_wave | 0-7 | 0 | menu | Waveform |
| op{1..4}_level | 0-1 | 1.0 / 0.85 / 0.6 / 0.4 | % | Output / modulation level |
| op{1..4}_attack | 0.001-0.5 | 0.002 / 0.001 / 0.001 / 0.001 | s | Attack ramp |
| op{1..4}_decay | 0.01-2 | 0.5 / 0.18 / 0.08 / 0.04 | s | Exponential decay |
| op{1..4}_feedback | 0-1 | 0 / 0 / 0 / 0.5 | % | Self-feedback |

Default patch: algorithm 1 with cascading decays and Op4 feedback at 0.5, a
"Solid Bass" style sound: a metallic attack click decaying into a clean
fundamental.

**Streamed:** every continuous param is an LFO target. `fm_algo` and the
four wave menus are held per hit (out-of-range values clamp). Operator
decays are `ExactDecay`; an `op{n}_attack` LFO acts only during that
operator's attack (`AttackRamp`). The operator loop mirrors the Swift float
phase arithmetic sample for sample, because full-depth feedback is chaotic.

---

### Waveguide -- delay-line loop

**Technique:** a forward delay line one cycle of the note long, closed into
a loop through a one-pole low-pass, a damping gain and a one-sample backward
stage, with a selectable exciter, scattering loss and a nonlinear feedback
path. Covers plucked strings, blown pipes and distorted feedback textures.
The quality benchmark for new engines.

| # | Exciter | Character |
|---|---|---|
| 0 | Noise Burst | Plucked / struck, broadband |
| 1 | Impulse | A unit spike plus a decaying noise tail: sharp, metallic |
| 2 | Filtered Noise | Pink noise band-passed at the pitch: breathy, pipe-like |
| 3 | Sine Burst | Sine at the pitch: tonal strike, bell-like |

**Signal chain:**
1. Exciter of `wg_excite_time` seconds with a linear fade, added into the
   line at `wg_position`.
2. Loop: read the line, one-pole low-pass (`wg_brightness`, 1 = open), times
   `wg_damping`, through the one-sample backward stage, minus a scatter
   loss of `0.3 * wg_scatter^3`, then (above 0.001) a blend of up to 30%
   `tanh(1.5 x)` by `wg_nonlin` followed by a darkening one-pole
   (`1 - 0.6 wg_nonlin`), clipped to +-0.95 and written back.
3. Body band-pass at the pitch (0.5 x wide) blended by `wg_body`; wet / dry
   against the raw exciter by `wg_mix`.
4. High-pass at `wg_hp`, normalise, saturation (`wg_drive`, symmetric), x0.5.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| wg_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| wg_excite | 0-3 | 0 | menu | Exciter type |
| wg_excite_time | 0.0005-0.1 | 0.005 | s | Exciter length |
| wg_brightness | 0.05-1 | 0.7 | % | Loop low-pass (1 = bright) |
| wg_damping | 0.8-0.9999 | 0.98 | %% | Loop gain (sustain) |
| wg_scatter | 0-1 | 0.1 | % | Scattering loss per pass |
| wg_nonlin | 0-1 | 0 | % | Feedback nonlinearity and darkening |
| wg_detune | 0-0.1 | 0 | % | Forward / backward length asymmetry |
| wg_position | 0.01-0.99 | 0.5 | % | Exciter injection point |
| wg_body | 0-1 | 0.2 | % | Body resonance blend |
| wg_drive | 0.5-11 | 1.5 | x | Output saturation drive |
| wg_hp | 10-800 | 30 | Hz | Output high-pass |
| wg_mix | 0-1 | 0.8 | % | Wet / dry against the exciter |

**Streamed:** every continuous param is an LFO target. `wg_excite_time` and
`wg_position` shape the exciter, so they are trigger-time targets: the LFO
is sampled at each trigger and changes the next hit, not a ringing one. The
body band-pass and high-pass are recomputed every 16 samples; brightness,
damping, scatter, nonlin, body, drive, hp and mix ramp per sample; pitch and
detune glide the delay length by at most 0.5 samples per sample. An
unmodulated voice uses the Swift reference's truncated integer length; once
pitch or detune is modulated, it keeps the exact fractional length until it
ends, so an LFO passing through 0 does not blip the pitch. The noise
exciters use the hashed SplitMix64 `Rng` with the hit's bank seed. Unlike
the other engines, the Swift `WaveguideEngine.render` is not seeded (its
noise exciters use the system random source), so the fidelity tests compare
the Sine Burst exciter sample for sample (RMS error at most -60 dB) and the
noise exciters by envelope and peak (`WaveguideStreamFidelityTests`).

---

### VOSIM -- vocal formant pulses

**Technique:** Werner Kaegi's Voice Simulation. Each pitch period starts a
burst of squared-sine pulses at a formant frequency; a second formant burst
runs alongside, and the rest of the period is silent or filled. Two formants
give vowel-like sounds.

**Signal chain:**
1. Each pitch period: `vo_pulses` pulses of `sin^2` at `vo_formant1`, each
   at most `period / vo_pulses` long; pulse p has amplitude
   `vo_pulse_decay^(2p)`. A second burst at `vo_formant2` starts at the same
   point, scaled by `vo_f2_level`.
2. Brightness above 0.01 raises each pulse to the power `1 + 3 vo_brightness`.
3. Noise above 0.001: `vo_noise` times the pulse amplitude, added under the
   pulses (formant 1 from stream 0, formant 2 from stream 1).
4. Gap fill when `vo_density` is below 0.99: the rest of the period gets a
   sine at `vo_formant1` at level `0.3 (1 - vo_density)`.
5. Everything takes the body envelope (`vo_body_decay`); high-pass at
   `vo_hp` (double state), normalise, saturation (`vo_drive`, symmetric), x0.5.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| vo_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| vo_formant1 | 200-5000 | 800 | Hz | First formant |
| vo_formant2 | 150-8000 | 1200 | Hz | Second formant |
| vo_f2_level | 0-1 | 0.4 | % | Second formant level |
| vo_pulses | 1-16 | 4 | count | Pulses per burst |
| vo_pulse_decay | 0.1-1 | 0.7 | % | Decay across the pulses of a burst |
| vo_brightness | 0-1 | 0.5 | % | Pulse sharpening |
| vo_body_decay | 0.05-1 | 0.25 | s | Amplitude decay |
| vo_noise | 0-0.5 | 0.05 | % | Breath noise |
| vo_drive | 0.5-11 | 1.5 | x | Output saturation drive |
| vo_hp | 20-400 | 40 | Hz | Output high-pass |
| vo_density | 0-1 | 0.9 | % | 1 = silent gap; lower fills the gap with a formant-1 sine |

**Streamed:** every param is an LFO target (no structural params, no menus).
The burst layout latches once per pitch period: when the period counter
returns to 0 the voice latches the period (from the tuned pitch), both pulse
lengths, the pulse count and the gap-fill length from the smoothed live
values. So a Tune or formant LFO moves in whole-sample period steps (about
2.5 cents at C2, 10 cents at C4) and `vo_pulses` steps through whole counts.
The other params act per sample. Pulses are computed in closed form from
their index in the period.

---

### Pulsar -- periodic burst synthesis

**Technique:** Curtis Roads' pulsar synthesis. A short windowed sine (the
pulsaret) repeats at the pitch rate and fills only part of each period (the
duty cycle). As the duty shrinks the spectrum widens; the window shape and
the oscillator frequency set the timbre.

| # | Window (`pu_shape`) | Character |
|---|---|---|
| 0 | Windowed Sine (half-sine, `sin(pi s / len)`) | Smooth, vocal |
| 1 | Gaussian (`exp(-4 x^2)`) | Soft, round |
| 2 | Triangle | Brighter, edgy |
| 3 | Square (flat) | Harsh |

**Signal chain:**
1. Each pitch period: duty `clamp(pu_duty * mask, 0.02, 1)` with
   `mask = 1 - 0.5 pu_masking (1 + sin(2 pi pu_mask_rate t))`; the pulsaret
   is `period * duty * pu_width` samples, at most one period.
2. Pulsaret = window x sine at `pitch * (1 - pu_formant_mix) + pu_formant * pu_formant_mix`
   (the mix blends the frequency, not two signals), plus noise x window x
   `pu_noise` (above 0.001).
3. Body envelope (`pu_body_decay`), low-pass at `500 + 0.4 sr * pu_brightness`,
   high-pass at `pu_hp` (double state), normalise, saturation (`pu_drive`,
   symmetric), x0.5.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| pu_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| pu_duty | 0.05-1 | 0.4 | % | Duty cycle |
| pu_shape | 0-3 | 0 | menu | Pulsaret window |
| pu_formant | 200-8000 | 1000 | Hz | Formant oscillator frequency |
| pu_formant_mix | 0-1 | 0.5 | % | Oscillator frequency, pitch (0) to formant (1) |
| pu_masking | 0-1 | 0 | % | Duty masking depth |
| pu_mask_rate | 0.5-20 | 3 | Hz | Masking rate |
| pu_body_decay | 0.05-1 | 0.3 | s | Amplitude decay |
| pu_brightness | 0-1 | 0.6 | % | Output low-pass |
| pu_noise | 0-0.5 | 0.03 | % | Noise in the pulsaret |
| pu_drive | 0.5-11 | 1.5 | x | Output saturation drive |
| pu_hp | 20-400 | 30 | Hz | Output high-pass |
| pu_width | 0.5-2 | 1.0 | x | Pulsaret length multiplier |

**Streamed:** every continuous param is an LFO target; `pu_shape` is held
per hit (out-of-range values clamp). The pulsaret layout latches once per
pitch period (period, masked duty, width, formant, formant mix, masking
depth and rate, pulsaret length), so LFOs on these step at the period rate.
`pu_body_decay`, `pu_brightness`, `pu_noise`, `pu_drive` and `pu_hp` act per
sample. Window and oscillator are computed in closed form; noise draws from
stream 0. The brightness low-pass is a float biquad on both sides.

---

### PhaseDist -- CZ-style phase distortion

**Technique:** Casio CZ-inspired. A cosine is evaluated at a warped phase;
the warp morphs it from a pure cosine towards saw, square, pulse or resonant
shapes, and a distortion envelope sweeps from bright to mellow. Two lines,
the second detuned, with a ring / cross-mod blend.

| # | Waveform | Character |
|---|---|---|
| 0 | Sawtooth | Bright, buzzy |
| 1 | Square | Hollow, woody |
| 2 | Pulse | Thin, nasal |
| 3 | Double Sine | Octave-up, bell-like |
| 4 | Saw-Pulse | Complex, reedy |
| 5 | Resonance 1 | Formant peak (sine window) |
| 6 | Resonance 2 | Sharper (sine^2 window) |
| 7 | Resonance 3 | Extreme (sine^4 window) |
| 8 | Fractal | Folded phase: glitchy |
| 9 | Staircase | Quantised phase: lo-fi |

**Signal chain:**
1. Line 1 at the pitch, line 2 at `pitch * (1 + pd_detune)`; each computes
   `cos(2 pi warp(phase))` with distortion `pd_dist1` / `pd_dist2` times the
   distortion envelope (`pd_dist_decay`). Waves 5-7 use `pd_res_freq`.
2. Mix: `clean = line1 + pd_line2_level * line2`, crossfaded by `pd_ring`
   into `tanh(2 line1 line2 + 0.5 tanh(line1 (1 + 3 pd_ring line2)))`.
3. Body envelope (`pd_body_decay`) and a fixed 3 ms attack ramp.
4. Low-pass at `200 + 0.4 sr * pd_brightness`, high-pass at `pd_hp`
   (double state), normalise, saturation (`pd_drive`, symmetric), x0.5.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| pd_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| pd_wave1 | 0-9 | 0 | menu | Line 1 waveform |
| pd_dist1 | 0-1 | 0.5 | % | Line 1 distortion |
| pd_dist_decay | 0.01-2 | 0.3 | s | Distortion envelope decay |
| pd_wave2 | 0-9 | 3 | menu | Line 2 waveform |
| pd_dist2 | 0-1 | 0.3 | % | Line 2 distortion |
| pd_detune | 0-0.05 | 0.005 | % | Line 2 detune (fraction of the pitch, upwards) |
| pd_line2_level | 0-1 | 0.3 | % | Line 2 level |
| pd_ring | 0-1 | 0 | % | Ring / cross-mod blend |
| pd_body_decay | 0.05-2 | 0.4 | s | Amplitude decay |
| pd_brightness | 0-1 | 0.7 | % | Output low-pass |
| pd_drive | 0.5-11 | 1.5 | x | Output saturation drive |
| pd_hp | 20-400 | 30 | Hz | Output high-pass |
| pd_res_freq | 0.5-8 | 2.0 | x | Resonance multiplier (waves 5-7) |

**Streamed:** every continuous param is an LFO target. The wave menus are
held per hit (out-of-range values clamp). The body and distortion envelopes
are `ExactDecay`. Staircase and Fractal step through shapes as the
distortion moves, so a `pd_dist1` / `pd_dist2` / `pd_dist_decay` LFO on those
waves steps audibly. The brightness low-pass is a float biquad on both sides.

---

### Scanned -- mass-spring network

**Technique:** Verplank / Mathews scanned synthesis. A chain of masses on
springs is set moving by an initial shape; the chain's displacement is read
as a wavetable at the pitch rate, so the waveform evolves as the physics runs.

| # | Initial shape | Displacement |
|---|---|---|
| 0 | Pluck | One mass at the strike position |
| 1 | Hammer | Gaussian group around the strike position |
| 2 | Noise | Random per mass (stream 0) |
| 3 | Sine | Half-sine bump over the chain |
| 4 | Square | First half up, second half down |
| 5 | Sawtooth | Linear ramp |
| 6 | Impulse Train | Alternating spikes every `masses / 6` |
| 7 | Spiral | Two sine cycles with linearly growing amplitude |

**Signal chain:**
1. Chain of `sc_masses` masses, both ends pinned at 0, set to the shape
   scaled by `sc_strike`.
2. Physics step every `max(1, Int(8 / sc_sim_speed))` samples: spring force
   `sc_stiffness * (left + right - 2 x)` minus `4 sc_nonlin x^3`; velocity
   `(v + f dt) * sc_damping`; position clipped to +-2; `dt = min(0.8 / sqrt(stiffness), 1)`.
3. Scan: linear interpolation across the chain at the pitch rate, times the
   body envelope (`sc_body_decay`) and a fixed 3 ms attack ramp.
4. Low-pass at `200 + 0.4 sr * sc_brightness`, high-pass at `sc_hp` (double
   state), normalise, saturation (`sc_drive`, symmetric), x0.5.

| Parameter | Range | Default | Readout | Description |
|---|---|---|---|---|
| sc_tune | -12 to 12 | 0 | Tune | Tune around the step's note |
| sc_shape | 0-7 | 0 | menu | Initial shape |
| sc_masses | 16-128 | 32 | count | Number of masses |
| sc_stiffness | 0.01-1 | 0.3 | % | Spring constant |
| sc_damping | 0.99-0.9999 | 0.998 | %% | Velocity retention per step |
| sc_strike | 0-1 | 0.8 | % | Initial displacement |
| sc_strike_pos | 0.01-0.99 | 0.25 | % | Strike position on the chain |
| sc_nonlin | 0-0.5 | 0 | % | Cubic spring nonlinearity |
| sc_body_decay | 0.05-2 | 0.5 | s | Amplitude decay |
| sc_brightness | 0-1 | 0.7 | % | Output low-pass |
| sc_drive | 0.5-11 | 1.5 | x | Output saturation drive |
| sc_hp | 20-400 | 30 | Hz | Output high-pass |
| sc_sim_speed | 0.5-4 | 1.0 | x | Physics rate |

**Streamed:** every continuous param is an LFO target except the structural
`sc_masses` (read at trigger). `sc_shape` is held per hit. `sc_strike` and
`sc_strike_pos` only shape the initial displacement, so they are
trigger-time targets. The rest act inside a hit; the voice reloads the
physics interval from the live `sc_sim_speed` at each step. The physics step
is the same two scalar loops on both sides (forces, then velocities and
positions with the clip), so the chain is bit-exact with the Swift render
unmodulated. The brightness low-pass is a float biquad.

---

## Shared notes

### Output stage and normalise-before-saturation

Every engine ends with normalise, then saturation (QuindarTone has no
saturation stage). In the Swift reference, `normalize` divides by the
buffer's peak. In the C++ voice that step is a fixed per-voice calibration
gain (below), so a knob drag changes character, not level, and never
rescales a ringing voice. `asymmetricSaturation(drive:asymmetry:)` drives
the positive half by `drive (1 + asym)` and the negative half by
`drive (1 - asym)`, blends `tanh` with a hard clip as drive rises above 1.5
(at most 70% hard clip from drive 3.6), and divides by the small-signal gain
so drive adds character, not volume. Some engines then trim the level (x0.5
or x0.45, or x1.4 on DualOscNoise) to line up with the rest of the kit.

### Streaming, hits and calibration

- **Hit length.** One second (`sr`) on tonal engines, half a second on
  percussion (`gdsp::hitLength`). The pool fades every voice linearly over
  the last 64 samples before its maximum length, and ends a voice early
  after 50 ms below -90 dBFS.
- **Calibration.** The calibration gain is `1 / peak` of the unity-gain
  pre-saturation hit with base params (no LFO), over the whole hit (peaks at
  or below 0.0001 give gain 1; `gdsp_calibrate_seeded`). Percussion
  calibrates once per track (one gain for every note slot); tonal engines
  once per note, for all 21 notes (C1-B3, `Const.bassNoteNames`).
- **Two-phase publishing.** A knob change on a tonal track publishes twice
  (`StreamedSetupPublisher.invalidate`): first a setup that calibrates only
  the notes the track plays plus the reference note C2 (other notes copy the
  nearest calibrated gain, the lower one on a tie), then all 21. Percussion
  publishes once. A per-track generation counter abandons a superseded
  calibration between note renders and between the seeds of the seed-scale
  step.
- **Scanned seed-scale reuse.** Scanned's phase 1 reuses the seed scales of
  the track's last setup whose scales were computed fresh (cached per track,
  keyed by engine, drift and menus; `StreamedEngines.reusesSeedScales`), so
  it renders only the reference note and the playing notes; phase 2
  recomputes them, so the final setup equals a one-shot calibration. Reuse is
  limited to shapes that draw nothing from the seed (every shape except
  Noise), where every scale is exactly 1. The Noise exciter's scales move
  with the knobs (measured up to 2.9 dB across `sc_brightness` and 21.6 dB
  across `sc_nonlin`), so it always recalibrates. Measured release
  knob-drag latency to the first publish when this went in
  (`calibrationLatency`, asserted at 50 ms): Waveguide 12.5 ms (26.8 ms with
  drift); Scanned at 128 masses and sim speed 4 with drift, 16.6 ms for one
  playing note and 44.1 ms for four; the same Scanned setting with the
  Noise exciter about 95 ms and 125 ms then (see below for today's).
  An approximate phase-1 Noise scale was tried (fix batch 0.9.2 (7)) and
  none held 0.5 dB in phase 1 (the pre-saturation ratio misses by 3.0 dB on
  `sc_nonlin`; short windows did worse or saved little). Since 2026-12-13
  (plan `docs/plans/2026-12-12-scanned-noise-latency-plan.md`) the Noise
  phase 1 publishes coarse scales on purpose
  (`StreamedEngines.coarsensSeedScales`): the pre-saturation RMS ratio, the
  first guess of the scale step, without its refinement renders, and with
  drift the base and drifted halves calibrate on two threads. Phase 2
  computes the exact scales, so the final setup still equals a one-shot
  calibration; coarse scales are never cached. Each voice latches its gain
  and seed scale at trigger, so the phase-2 publish changes no sounding hit,
  only the hits after it (`phaseTwoNeverStepsASoundingVoice`). Coarse error
  against exact, worst over the Noise grid of each continuous knob
  (defaults and heavy, drift 0.15): 3.02 dB on `sc_nonlin`, 0.99 dB on
  `sc_drive`, under 0.5 dB on the rest (`coarseScalesBounded`). Release
  drag-to-first-publish, Scanned heavy drift Noise: 19.8 ms at one playing note and
  37.3 ms at four (median of three runs, worst of 9 each)
  (asserted at 50 / 70 ms; was 90 / 116 ms).
- **Chokes and MONO.** Pass 1 queues chokes as events at the hit's sample
  (`StreamingVoices.addChoke`); a choked voice fades over 180 samples
  (`kChokeFade`) from that sample, and a voice that has not sounded yet in
  the block is cut outright unless the choke spares same-step hits. A choke
  group's hit chokes the other members. MONO (`TrackState.mono`, TRACK tab)
  is a self-choke: it is queued right before the track's own trigger, so the
  new hit (both stems of a two-stem step) plays and the track's previous hit
  fades from the new hit's sample. The self-choke uses one slot of the
  shared event queue (`hitCapacity`, one short of `GDSP_MAX_EVENTS`); MONO
  off queues nothing, so the render is unchanged. Grooves delay a step by
  less than one step, so hits keep their order and MONO cuts the hit that
  sounds earlier when the later-sounding hit starts.
- **`prepare` and aux.** A few Swift steps look at a whole buffer:
  `pinkNoise` normalises each pink buffer by its own peak, and
  LayeredTransient runs its tone band-pass twice. A per-engine `prepare`
  computes those constants off the audio thread for each published setup
  (base and drifted params, and each seed) into the setup's 16-float `aux`.

### Per-hit noise

- **Seed bank.** Each track has 4 seeds, `0x5EED + 4 * track + k`
  (`gdsp_bank_seed`, `StreamedEngines.bankSeed`; the track is its index in
  `Const.tracks`). The pool keeps a per-track hit counter and each trigger
  takes `k = counter++ % 4`, so successive hits, and a same-step stem A /
  stem B pair, play different noise. The counters reset with the pool
  (`gdsp_reset`, at transport start) and at every master-pattern pass start
  (`GDSP_EVENT_PASS`, queued before that step's triggers), so a loop export
  equals playback pass for pass; the noise variation repeats each pass.
- **Streams.** Each noise source draws from its own numbered stream of the
  seed (`streamRng(seed, k)` in C++, `VoiceRng.stream(seed, k)` in Swift,
  bit-identical). Track 0's first hit (seed `0x5EED`,
  `StreamedEngines.calibrationSeed`) is the hit the seeded Swift reference
  renders; with no LFO bound, the streamed hit matches it within -60 dB RMS
  error (Waveguide's noise exciters excepted, see Waveguide).
- **Per-seed level matching.** Gains are calibrated with seed 0 of the
  track's bank. Each seed k > 0 gets its own aux (`auxSeeds`) and a level
  scale (`seedScale`) that gives it the post-saturation output RMS of seed 0
  at the reference note (C2 on tonal engines): first the pre-saturation RMS
  ratio, then, when that misses by more than 0.05 dB, one multiplicative and
  one log-space secant step. Engines without noise keep scale 1. The scale
  multiplies the fixed per-voice gain, so normalisation stays ahead of
  saturation. Measured worst spread of four successive hits against the
  first, every engine at C1 / C2 / C3 / B3: 0.228 dB (Waveguide, B3).

### Notes, sample rate and velocity

- **Note sanitising.** A tonal note is sanitised at trigger, calibration and
  `gdsp_render_hit` (`gdsp::sanitizeNoteHz`): NaN or <= 0 plays the fallback
  C2 (65.41 Hz), anything else is clamped to 8-8000 Hz. The note table spans
  32.7-246.9 Hz, so real notes pass unchanged.
- **Sample-rate caps.** Voice storage is sized for `gdsp::kMaxSampleRate`
  (96 kHz). Each Waveguide voice derives its power-of-two line length (4096
  at 44.1 kHz) and each PitchSweepDrum voice its membrane delay cap
  (`int(sr / 80) + 2`) from the sample rate at trigger; above 96 kHz lengths
  are clamped to the storage, never overrun.
- **Velocity.** A step's velocity scales its hit once, at trigger
  (`gdsp::velocityGain`, `DSPCore.h`), on a decibel-linear curve over 24 dB:
  with `n = max(v * 127, 1)` the gain is `10^(-24 (127 - n) / 126 / 20)`.
  Full velocity is exactly 1.0, 64 is -12 dB, 1 is -24 dB and 0 is silent.
  `gdsp_velocity_gain` exposes it for tests.

### Tune

Every tonal engine has a Tune knob: `wg_tune`, `ks_tune`, `body_tune`
(Modal), `fm_tune` (FM2Op and FM4Op), `pd_tune`, `vo_tune`, `pu_tune`,
`sc_tune`. Range -12 to 12 semitones, default 0, readout signed ("+7.0 st",
"0.0 st"; `TuneFormat`). The sounding pitch is the step's note times
`2^(tune / 12)`. The engine table's `tuneSlot` holds semitones and the pool
converts it to Hz (`gdsp::tunedHz`) before a voice renders, so voices read
Hz at that slot index. A trigger with no note plays C2 for pitch and
calibrated gain. An LFO on Tune gives vibrato at small depths and sweeps at
large ones. Old `*_pitch`, Modal `body_freq` and KarplusStrong `note_hz`
values are dropped on load and their LFO bindings move to Tune
(`ParamMigration`, engine-aware because `body_freq` is also a PitchSweepDrum
and DualOscNoise key). TimbreDrift skips the Tune keys, and the Sound
randomiser rolls Tune within -7 to +7 (`SoundRandomiser.tuneRollRange`).

### LFO targets

Each engine's C++ slot table (`SlotInfo`) marks its LFO targets. Menus are
not slots and are never targets; a menu is held per hit, so a ringing hit
keeps its algorithm, waves or shape. A structural param (`target = false`:
LayeredTransient `body_layers` / `body_spread` / `air_start`, Modal
`body_modes`, Scanned `sc_masses`, QuindarTone `tone_duration`) sets the
layout of a hit at trigger and is not offered as a target. A trigger-time
target (`atTrigger`: Waveguide `wg_excite_time` / `wg_position`, Scanned
`sc_strike` / `sc_strike_pos`) takes the LFO value at trigger, so it changes
each new hit, not a ringing one. A param with a structural and a live part
takes the structural part from the base value at trigger and modulates only
the live part (each engine lists its own). A row of LFO offsets applies only
to voices of the engine its slots were resolved for (`offsetEngines`).

### Latched cut fades

Where a structural cut stops a stage whose live decay an LFO can lengthen
(DualOscNoise body, MetallicPartials hit end, LayeredTransient tone and air,
Modal body and strike), the voice fades that stage into the cut over its
last 64 samples (`CutFade`). The fade latches only once that decay has been
modulated in the hit, so unmodulated hits stay bit-identical to the Swift
render; modulated hits lose at most 1.5 ms before the cut instead of
clicking.

### DSP primitives

C++ voices (`Sources/GroovyDSP/DSPCore.h`):

| Primitive | Use |
|---|---|
| `DecayEnv` | Exponential decay with a live rate |
| `ExactDecay` | Bit-exact `expf` decay until a live decay change, then a latched `DecayEnv` (no level jump) |
| `AttackRamp` | Live attack slope that never re-attacks |
| `Smoother` | Per-sample ramp of a block's live slot values |
| `Pink` | Paul Kellet pink filter with the Swift coefficients |
| `Biquad` | Float biquad (low-pass, high-pass, band-pass) |
| `HighpassD` | Output high-pass with double state |
| `CutFade` | Latched 64-sample fade into a structural cut |
| `Rng`, `streamRng` | Hashed SplitMix64 and its numbered streams |

C++ note helpers (`Sources/GroovyDSP/EngineTable.h`):

| Function | Use |
|---|---|
| `tunedHz` | Tune (semitones) to Hz |
| `sanitizeNoteHz` | Note clamp (NaN or <= 0 plays the fallback) |

Swift reference engines (`Sources/GroovyBox/DSP/`):

| Function | File | Description |
|---|---|---|
| `BiquadFilter.lowpass` / `highpass` / `bandpass` | DSPFilters.swift | Biquad filters; `processInPlace`, `updateCoefficients(from:)` |
| `highpassDouble` | DSPFilters.swift | Double-state output high-pass (mirrors `HighpassD`) |
| `expDecayEnvelope(into:)`, `expDecayEnvelopeScalar`, `attackRampScalar` | DSPEnvelope.swift | Decay envelopes and the attack ramp the C++ mirrors |
| `whiteNoise`, `pinkNoise` | DSPNoise.swift | Seeded noise (`VoiceRng`); pink is Paul Kellet, normalised to its own peak |
| `asymmetricSaturation` | DSPSaturation.swift | tanh / hard-clip blend with asymmetry (above) |
| `waveFold` | DSPSaturation.swift | Fold back above +-1 (input clipped to +-2) |
| `karplusStrong` | DSPKarplus.swift | KS burst (PitchSweepDrum membrane) |
| `normalize` | DSPUtils.swift | Divide by peak (no-op at or below 0.0001) |

### Adding an engine

Registration steps are in `CONTRIBUTING.md`. Keep normalise before
saturation; key every engine table by the engine's `name`; keep the C++ slot
table, `paramRanges` and `ParamCurve.knobCurve(for:)` in step (each
engine's stream tests check keys, ranges and curves); A/B the result
against Waveguide.

### Considered and dropped

**Subtractive** (saw / square oscillators, a detuned second oscillator and
noise into a resonant low-pass with filter and amplitude ADSRs) was proposed
with FM, Phase Distortion, Modal, Pulsar, Scanned, VOSIM and Stochastic, and
dropped as too conventional for Polytope's engine set. The other seven
shipped. The
proposals' ADSR envelopes did not ship either: the engines use attack ramps
and exponential decays, since sustain and release only matter for held notes.
