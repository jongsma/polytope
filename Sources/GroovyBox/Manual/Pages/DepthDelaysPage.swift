extension ManualPage {
    static let depthDelays = ManualPage(id: "depth-delays", part: .inDepth, title: "Delays", markdown: #"""
    # Delays

    How the five delay types make their echoes. Pick a type from the menu next to the DELAY button on the FX tab.

    Every delay writes the track's sound into a memory and reads it back later. Three ideas are shared by all five types:

    - **Feedback** (**FDBK**) sends part of the delayed sound back into the memory, so each echo makes another, quieter one. A feedback of 0.5 halves the level on every pass: about 6 dB per echo. Every type except PITCH keeps the feedback below 1, so the echoes die away; at FDBK 0.9 the repeats last a long time, but they always die away. PITCH goes up to 1.2 on purpose: above 1 its echoes never die away (see below). WGUIDE has no FDBK: its **DECAY** is a ring time in seconds, from 0.1 to 10, and the feedback in each line is set from it, so the ring falls 60 dB in DECAY seconds whatever its pitch.
    - **MIX** (0 to 100 percent) blends the dry sound with the echoes: `out = dry * (1 - MIX) + wet * MIX`. At 50 percent you hear both at half level; at 100 percent only the echoes.
    - **SYNC**, on EUCLID, BBD and PITCH, turns **TIME** into a note value that follows the tempo: 1/32, 1/16, 1/8, 1/4, 1/2, 1 bar, 2, 4 and 8 bars, with triplet (T) and dotted (D) versions from 1/16 to 1/2. The knob shows the value and its length in milliseconds, `60000 / BPM` per quarter note. With SYNC off, TIME is in milliseconds.

    TIME, FDBK, FILTER, DRIVE and MIX are shared by the types that have them, so switching type keeps their positions. When an LFO moves a delay time, the read position glides at most half a sample per sample, so the echoes bend in pitch, between an octave down and about a fifth up, like tape, instead of clicking. Turning BASE, SPREAD, FREQ or IMPED by hand, or picking another Waveguide preset, glides the same way: a short tape-like bend, no click. Press Play or load a sound and the delay starts right on the set lengths. Bypassing a track closes the delay's input over 5 ms but lets the echoes already in it ring out.

    Controls at a glance: [Track FX](manual:fx)

    ## EUCLID {#depth-delay-euclid}

    Echoes on a rhythmic grid: TAPS echoes spread as evenly as possible over STEPS slots, like a Euclidean rhythm. It is a multi-tap delay whose taps fall on a Euclidean pattern, so a single hit comes back as a little rhythm of its own.

    ### How it works

    1. **Grid.** The grid has STEPS slots, each TIME long. The Euclidean rule spreads TAPS hits over it, the same rule as the Euclidean rhythm generator.
    2. **Taps.** Each hit is an echo at its slot's distance. The hit on slot 0 is placed at the far end of the grid instead, as the last echo, so TAPS taps always give TAPS echoes.
    3. **Levels.** The first echo is the loudest, and each later one is DECAY times the one before. The sum is scaled so the echoes come out at about the dry level, whatever the tap count.
    4. **Feedback.** The sum of all taps passes the FILTER low-pass and is fed back, so the whole pattern repeats, darker each time. FDBK is divided by the sum of the tap levels, so the pattern as a whole never grows.

    With STEPS 8 and TAPS 3, the pattern is `x..x..x.` and a hit comes back after 3, 6 and 8 steps:

    ```
    slot:   1 2 3 4 5 6 7 8
    echo:   . . x . . x . x
    ```

    ### What the knobs do

    - **STEPS** (4 to 32) and **TAPS** (1 to 16) set the pattern. A change crossfades to the new pattern over 512 samples, about 12 ms.
    - **TIME** (10 to 250 ms, or a note value with SYNC) is the length of one slot, not of the whole grid. The memory holds 8 seconds; a longer grid is squeezed to fit.
    - **FDBK** (0 to 0.9) is how much of the pattern repeats.
    - **DECAY** (0.3 to 1) is the level step from one echo to the next. At 1 all echoes are equal.
    - **FILTER** (500 Hz to 18 kHz) is a low-pass on the feedback only. The first pass of echoes is unfiltered; each repeat gets darker.

    ### Background

    Godfried Toussaint, "The Euclidean Algorithm Generates Traditional Musical Rhythms" (Proceedings of BRIDGES, 2005). The even spreading follows E. Bjorklund's algorithm for timing systems at the Spallation Neutron Source (2003). See [Rhythm algorithms](manual:depth-rhythm-euclidean).

    ## BBD {#depth-delay-bbd}

    A warm analog delay that darkens and wobbles, modelled on bucket-brigade chips. A bucket-brigade chip is a chain of capacitors, the buckets. On every clock tick each bucket passes its charge on, so a sample comes out after as many ticks as there are stages. A longer delay needs a slower clock, which carries fewer high frequencies: the echoes darken as they get longer.

    ### How it works

    1. **Anti-alias filter.** Three one-pole low-passes, -18 dB per octave, remove what the clock cannot carry.
    2. **Bucket chain.** The chain runs at a clock rate of `stages / TIME`. On each tick the input, plus FDBK times the bucket leaving the chain, goes through the saturator into the first bucket.
    3. **Reconstruction filter.** Three more one-poles, at the same cutoff, smooth the stepped output.
    4. **Wobble.** A sine LFO speeds the clock up and down, bending the delay time; the right channel's runs a quarter cycle ahead, which widens the echoes.

    Both filters share one cutoff, set by the clock and TONE:

    ```
    clock  = stages / TIME
    cutoff = clock / 3 + (500 Hz + 7500 Hz * TONE - clock / 3) * TONE
    ```

    **TONE** (0 to 1) blends between them: at 0 the cutoff follows the clock alone, at 1 it is 8 kHz.

    ### What the knobs do

    - **CHIP** picks the chain: **MN3005** has 4096 stages, **MN3205** 2048, **SAD1024** and **PT2399** 1024. At the same TIME, fewer stages mean a slower clock and a darker echo: at 200 ms the clock is about 20.5 kHz on MN3005 and 5.1 kHz on SAD1024. Changing CHIP empties the chain.
    - **TIME**: 10 to 1365 ms, or a note value with SYNC.
    - **FDBK** (0 to 0.9) feeds the output back through the saturator, so loud repeats get grittier. The saturator never has more than unit gain inside the loop, so every repeat is quieter than the one before at every DRIVE, and the repeats die away at any FDBK below 1. At FDBK 0.9 and TIME 250 ms they fall below -60 dB within 30 seconds, even at DRIVE 3.
    - **DRIVE** (0.5 to 3) pushes the saturator, a soft `tanh` curve, harder: inside the loop the curve is `tanh(DRIVE * x) / DRIVE`, with gain 1 for small signals. A fixed gain of `DRIVE / ((DRIVE + tanh(DRIVE)) / 2)` is applied once to the finished echo, outside the loop, so the first echo keeps its level and DRIVE changes grit, not volume. **PT2399** clips hard instead, at +1 and -1.2, and removes the resulting offset with a 5 Hz high-pass.
    - **LFO RT** (0 to 10 Hz) and **LFO DP** (0 to 0.5) set the wobble. A depth of 0.1 swings the clock by 10 percent either way.

    ### Background

    F. L. J. Sangster and K. Teer of Philips described the bucket brigade in "Bucket-Brigade Electronics: New Possibilities for Delay, Time-Axis Conversion, and Scanning", *IEEE Journal of Solid-State Circuits*, 1969. Reticon's SAD1024 and Panasonic's MN3005 and MN3205 went into the analog delay pedals of the 1970s and 1980s. The PT2399 is in fact a digital echo chip, here modelled as a short chain with its hard clipping.

    ## BAND {#depth-delay-band}

    Splits the sound into 2 to 4 frequency bands, each with its own delay time, so lows and highs echo at different moments. A hit comes back smeared across time, the bass first and the treble after it, as a fanned-out, unfolding echo.

    ### How it works

    1. **Split.** Crossovers at fixed frequencies divide the sound: 1200 Hz for 2 bands; 400 and 3000 Hz for 3; 300, 1200 and 5000 Hz for 4. Each crossover takes the lows with two Butterworth low-passes in a row and keeps the rest as the input minus those lows, so the bands always add back up to the original.
    2. **One delay per band.** Band `i`, counting from 0 at the lowest, waits its own time. Its echo passes the FILTER low-pass and is fed back into the same band.
    3. **Sum.** The bands' echoes are added and mixed with the dry sound.

    For `n` bands:

    ```
    time[i]     = BASE + SPREAD * i / (n - 1)
    feedback[i] = min(FDBK * TILT^i, 0.78)
    ```

    With the defaults, 3 bands, BASE 80 ms and SPREAD 120 ms, the lows echo after 80 ms, the mids after 140 ms and the highs after 200 ms.

    ### What the knobs do

    - **BANDS** (menu: 2, 3, 4). Changing it rebuilds the bands and clears their echoes.
    - **BASE** (10 to 1000 ms) is the lowest band's time.
    - **SPREAD** (0 to 500 ms) is how much later the highest band comes. At 0 all bands echo together, a plain delay.
    - **FDBK** (0 to 0.85) is the lowest band's feedback.
    - **TILT** (0.5 to 1.5) multiplies the feedback once per band up. Below 1 the high bands die first, so the repeats darken; above 1 the highs ring longer. Each band's feedback is capped at 0.78.
    - **FILTER** (500 Hz to 18 kHz) is a low-pass on every band's feedback.

    ## PITCH {#depth-delay-pitch}

    Each echo is shifted in pitch, so repeats climb or fall. The first echo is shifted by SHIFT and every pass through the feedback shifts again, so echo `n` sits `n * SHIFT` semitones away: at +7 the echoes stack fifths, at +12 they climb in octaves, the shimmer sound.

    ### How it works

    1. **Write.** The input, plus the filtered feedback, goes into a memory of up to 2 seconds.
    2. **Two read heads.** Each head reads faster or slower than real time, at `2^(SHIFT / 12)` samples per sample, which raises or lowers the pitch by exactly SHIFT. Reading at another speed, a head drifts away from TIME, so after one grain it is replaced by a new one that starts where TIME puts it.
    3. **Crossfade.** The two heads overlap by half a grain: one fades out while the other fades in, and their levels always add up to one. Each new grain starts at the spot where its waveform lines up best with the one fading out, so held notes stay in tune and steady instead of warbling. Their sum is the echo.
    4. **Feedback.** The echo passes the FILTER low-pass and is written back, to be shifted again. Up to FDBK 1 every pass loses a little, so the echoes die away.
    5. **Runaway.** Above FDBK 1 the feedback gets extra gain to make up for what each pass loses (at 1.2 it is 1.8 times), so the echoes keep stacking into an endless wash that lasts until you turn FDBK down. FDBK sets how loud the wash settles: just above 1 it is a soft sustain, at 1.2 it is close to the limit. At large shifts such as +7 the wash needs FDBK near 1.2 to keep going; lower settings still fade, only slowly. A soft limiter in the feedback path keeps the wash bounded: it leaves the feedback untouched up to half of full scale and never lets it past 0.6, and it only comes in when the feedback is above 0.95, so lower settings sound exactly as before. A gentle 20 Hz high-pass in the loop above 1 stops the wash from piling up rumble.

    At very short TIME the grains get shorter, so the echoes stay on time. At SHIFT 0 the heads read at normal speed and PITCH is a plain delay.

    ### What the knobs do

    - **TIME** (10 to 2000 ms, or a note value with SYNC) is the delay before each echo. At the shortest settings the grains shorten to keep the echoes on time.
    - **SHIFT** (menu, -24 to +24 semitones, default +7) is the shift per echo.
    - **FDBK** (0 to 1.2) sets how many shifted echoes you hear. High values with +12 give long, rising shimmer. Above 1 the value turns pink: the echoes no longer die away. An LFO bound to FDBK on a pattern made before this range grew now swings about 1.4 times further, and can push it past 1.
    - **GRAIN** (20 to 120 ms) is the grain length. Longer grains are smoother on held notes; shorter grains are tighter on drums.
    - **FILTER** (1 kHz to 20 kHz) is a low-pass on the feedback. Rising echoes get brighter with every pass, so a lower FILTER keeps a shimmer from turning shrill.

    ### Background

    Splicing pitch shifters of this kind go back to the Eventide H910 Harmonizer (1975). The shimmer sound, pitch-shifted feedback building up in octaves, grew from the same idea.

    ## WGUIDE {#depth-delay-wguide}

    A network of tuned resonators, tuned by the FREQ knob. Four short delay lines, each one cycle of a pitch long, feed back into themselves and each other. Like strings or tubes they ring when the input strikes them, giving the track a tuned, metallic or glassy halo.

    ### How it works

    1. **Lines.** Each line is one period long at FREQ times a ratio from PRESET.
    2. **Junctions.** The lines are joined in two pairs. At each junction part of a wave crosses into the other line and part reflects back, set by IMPED. The junction moves energy but never adds or removes it.
    3. **Damping.** In each line a 12 kHz low-pass softens the highs, and a gain makes the ring fall 60 dB in DECAY seconds.
    4. **Stereo.** Left plays into and listens to lines 1 and 2, right lines 3 and 4; the pairs are 1 with 4 and 2 with 3, so the ring spreads across both sides.

    The junction, with `a` and `b` the waves arriving from the two lines:

    ```
    r = (IMPED - 1) / (IMPED + 1)
    out a = r * a + sqrt(1 - r^2) * b
    out b = sqrt(1 - r^2) * a - r * b
    ```

    At IMPED 1 the lines swap their waves completely, so a wave runs through both in turn and a pair rings at `1 / (1 / f1 + 1 / f2)`, below either line's own pitch. Raising IMPED reflects more of each wave into its own line, and the lines' own pitches come forward. Polytope compensates for this: at every IMPED the line lengths are scaled so that the first pair rings at FREQ and the second pair at FREQ times the preset's ratio for it (1.5 on Fifth). On Fifth at FREQ 440 Hz the strongest rings are near 440 and 660 Hz at IMPED 1, 2 and 4, to within 1 percent. FREQ always moves the whole ring together. Because IMPED moves the line lengths, a knob turn glides them, as FREQ does, and so does an LFO; the ring stays at FREQ. With Unison at high IMPED the ring also has a mode an octave up: at IMPED 4 it is about 5.5 dB louder than the FREQ peak.

    ### What the knobs do

    - **FREQ** (40 to 2000 Hz) sets the line lengths. Moving it bends the ringing pitch instead of cutting the tail.
    - **PRESET** picks the ratios: **Unison** 1, 1.003, 0.997, 1.006, a beating cluster; **Fifth** 1, 1.5, 2, 3, harmonic; **Metal** 1 and the square roots of 2, 3 and 5, bell-like; **Custom** 1, 1.003, 1.5, 2.001.
    - **DECAY** (0.1 to 10 s) is how long the ring lasts, the same at every IMPED, because the junctions lose nothing.
    - **IMPED** (1 to 4): coupling and tone, as above.
    - **DRIVE** (0.5 to 3) saturates the output with `tanh(DRIVE * x) / DRIVE`, which keeps quiet rings at the same level, so DRIVE changes character, not volume.

    ### Background

    Julius O. Smith III, "Physical Modeling Using Digital Waveguides", *Computer Music Journal*, 1992. The scattering junction goes back to John Kelly and Carol Lochbaum's vocal-tract model, "Speech Synthesis" (1962). The [Waveguide](manual:depth-engine-waveguide) engine uses waveguides too.
    """#)
}
