extension ManualPage {
    static let depthOscillators = ManualPage(id: "depth-oscillators", part: .inDepth, title: "Oscillator engines", markdown: #"""
    # Oscillator engines

    How the oscillator engines shape their tone: frequency modulation, phase distortion, vowel-like pulses and pulse trains. Each section explains the model behind the knobs on the Sound page.

    These engines start from simple periodic waves, sines and pulses, and build rich tones by bending them: one wave speeds up and slows down another, a wave is read with a warped clock, or short pulses are spaced out at the note's pitch. The brightness comes mostly from the shape of the wave, not from a filter.

    All five engines are tonal. Each plays the step's note from the PITCH tab, shifted by its **TUNE** knob, in semitones:

    ```
    pitch = note * 2^(TUNE / 12)
    ```

    TUNE runs from -12 to +12. A step with no note plays C2, about 65.4 Hz. A note lasts at most one second. Every hit is synthesised live, and its level is calibrated separately for every note before the saturation stage, so **DRIVE** changes character, not loudness. See [Drum engines](manual:depth-drums) for the saturation stage itself. The decays on this page are exponential: after one DECAY time a level has fallen to about 37 percent, after three to about 5 percent.

    ## FM2 Op {#depth-engine-fm2op}

    Two-operator FM synthesis: one oscillator bends the waveform of another, giving bright, bell-like or growling tones. An operator is an oscillator with its own envelope. When one operator, the modulator, pushes the phase of another, the carrier, back and forth at audio rate, the carrier's sine grows new frequencies, called sidebands, on both sides of its own.

    ### How it works

    1. **Operators.** Each runs at the pitch times its **FREQ** ratio, reads its **WAVE**, and fades in over FM ATTACK, then decays over its own DECAY.
    2. **Routing.** In the serial algorithms operator 2 modulates operator 1, and only operator 1 is heard. In the parallel algorithms both are heard side by side, with no modulation.
    3. **Feedback.** In algorithms 2 and 4, operator 2's last output is added to its own phase.
    4. **Output.** A high-pass at FM HP, then the saturation stage.

    In the serial algorithms, with `m` the modulator's output (its wave times its envelope):

    ```
    out = wave(carrier phase + 2 * pi * OP2 LEVEL * m)
    sidebands at: carrier freq + k * modulator freq, for k = ..., -2, -1, 0, 1, 2, ...
    ```

    **The ratio** sets where the sidebands fall. With whole-number ratios, such as 1 and 2, they land on harmonics of one pitch and the tone is clearly pitched. With other ratios, such as 1 and 1.41, they land between the harmonics and the tone turns metallic or bell-like.

    **The modulation index** sets how many sidebands are loud: `2 * pi * OP2 LEVEL` times the modulator's envelope, up to about 6.3. Roughly, index plus one pairs of sidebands are strong, so OP2 LEVEL brightens the tone, and the modulator's decay works like a filter envelope: the tone mellows as operator 2 fades. A short OP2 DECAY with a long OP1 DECAY gives the classic FM pluck.

    ### What the knobs do

    - **FM ALGO** (menu): **1: Serial**, **2: Serial+FB**, **3: Parallel**, **4: Parallel+FB**.
    - **OP1 FREQ** and **OP2 FREQ** (0.5 to 16) are the ratios to the pitch.
    - **OP2 LEVEL** (0 to 1) is the modulation depth in the serial algorithms and operator 2's volume in the parallel ones. **OP1 LEVEL** is operator 1's volume.
    - **OP1 DECAY** and **OP2 DECAY** (10 ms to 2 s); **FM ATTACK** (1 to 50 ms) is one linear fade-in shared by both.
    - **OP1 WAVE** and **OP2 WAVE** (menu): **Sine**; **Half Sine**, the positive half of a sine with the rest silent; **Abs Sine**, the negative half flipped up, which sounds an octave higher; **Squared**, the sine squared, a smooth wave also an octave up.
    - **OP2 FEEDBACK** (0 to 1) adds up to the same depth of self-modulation. Low values add harmonics towards a saw-like tone; high values turn chaotic and noisy.
    - **FM HP** (20 to 400 Hz) and **FM DRIVE** (0.5 to 11) shape the output. FM TUNE moves the notes.

    ### Background

    John Chowning discovered audio-rate FM at Stanford and published it as "The Synthesis of Complex Audio Spectra by Means of Frequency Modulation", *Journal of the Audio Engineering Society*, 1973. Yamaha licensed it for the DX7 (1983). FM2 Op is kept beside FM4 Op as the lighter choice: two operators are lighter on the computer than four, which matters on older machines and with many tracks.

    Knobs at a glance: [FM2 Op](manual:engine-fm2op)

    ## FM4 Op {#depth-engine-fm4op}

    Four-operator FM synthesis, in the style of classic 1980s FM synthesizers. Everything said about ratio and modulation index under [FM2 Op](manual:depth-engine-fm2op) holds here, for every pair of operators joined by an arrow. With four operators, modulators can be chained, so the sidebands multiply, or stacked on one carrier.

    ### How it works

    1. **Operators.** Each of the four runs at the pitch times its FREQ ratio, reads its WAVE, and has its own ATTACK, DECAY and FEEDBACK.
    2. **Routing.** FM ALGO picks one of eight fixed layouts. Every sample, the operators are computed from 4 down to 1, so a modulator is always ready before the operator it modulates.
    3. **Carriers.** The operators that are heard are summed, each at its LEVEL.
    4. **Output.** A high-pass at FM HP, then the saturation stage.

    The eight algorithms, with an arrow meaning "modulates":

    | Algorithm | Modulation | Heard | Character |
    | --- | --- | --- | --- |
    | 1 | 4 -> 3 -> 2 -> 1 | 1 | a single chain, the brightest; basses and leads |
    | 2 | 4 and 3 -> 2 -> 1 | 1 | two modulators summed into 2, then a chain |
    | 3 | 4 -> 3 -> 1, and 2 -> 1 | 1 | two paths into one carrier |
    | 4 | 4 -> 3, and 2 -> 1 | 1 and 3 | two independent FM pairs |
    | 5 | 4, 3 and 2 -> 1 | 1 | three modulators on one carrier; dense |
    | 6 | 4 -> 3 | 1, 2 and 3 | one FM pair plus two plain operators |
    | 7 | 3 -> 2 | 1, 2 and 4 | one FM pair plus two plain operators |
    | 8 | none | all four | additive: four waves summed, organ-like |

    ### What the knobs do

    - **FM ALGO** (menu) picks the layout above. A note keeps the layout it started with.
    - **OP1** to **OP4 LEVEL** (0 to 1): a heard operator's volume, or a modulator's depth, as OP2 LEVEL in FM2 Op.
    - **FREQ** (0.5 to 16) is each operator's ratio.
    - **ATTACK** (1 to 500 ms) and **DECAY** (10 ms to 2 s), per operator. The default patch decays each modulator faster than the one below it, so the hit opens with a bright click and settles onto a clean fundamental.
    - **FEEDBACK** (0 to 1): every operator can modulate itself, in every algorithm.
    - **WAVE** (menu): the four FM2 Op waves, plus **Quarter Sine**, the positive humps of a sine at twice the speed; **Alt Sine**, a full sine cycle at twice the speed, then silence for the second half; **Half Sine Sq**, Half Sine squared, softer; and **Abs Sine Sq**, Abs Sine squared, which comes out the same as Squared.
    - **FM HP** (20 to 400 Hz) and **FM DRIVE** (0.5 to 11) shape the output. FM TUNE moves the notes.

    ### Background

    The four-operator layout follows Yamaha's smaller FM synthesizers of the 1980s, and the eight waveforms follow the Yamaha TX81Z (1987), which added non-sine waves to FM. For the theory, see Chowning (1973), above, and John Chowning and David Bristow, *FM Theory and Applications: By Musicians for Musicians* (Yamaha, 1986).

    Knobs at a glance: [FM4 Op](manual:engine-fm4op)

    ## Phase Dist {#depth-engine-phasedist}

    Phase distortion, in the style of classic Casio CZ synthesizers: a plain wave is bent into saw, square, pulse and resonant shapes. An oscillator keeps a phase that runs from 0 to 1 once per cycle and looks up a cosine with it. Phase distortion warps that phase first: running it fast through part of the cycle and slowly through the rest bends the cosine into a new shape.

    ### How it works

    1. **Two lines.** Line 1 runs at the pitch; line 2 at the pitch raised by PD DETUNE. Each warps its phase with its own wave and amount.
    2. **Distortion envelope.** Both amounts fall from PD DIST1 and PD DIST2 towards zero over PD DIST DECAY, so every note starts bright and relaxes to a pure cosine, like a filter closing.
    3. **Mix.** Line 2 is added at PD LINE2 LEVEL, and PD RING blends in a ring-modulated version of the two.
    4. **Output.** A 3 ms fade-in, the PD BODY DECAY envelope, the brightness low-pass, the high-pass and the saturation stage.

    For the Sawtooth wave, with `p` the phase and `d` the current amount:

    ```
    out = cos(2 * pi * warp(p))
    warp(p) = p * (1 + d)                              for p below 0.5
            = (1 + d) / 2 + (p - 0.5) * (1 - d)        from 0.5 on
    ```

    At an amount of 0 the warp does nothing and you hear a cosine. As it rises, the first half of the cycle races and the second half crawls, and the wave leans into a saw.

    ### What the knobs do

    - **PD WAVE1** and **PD WAVE2** (menus): **Sawtooth**, as above; **Square**, the phase bent by a sine, a hollow, woody tone; **Pulse**, the phase run up to 8 times faster and wrapped, a thin, sync-like sound; **Double Sine**, bent twice per cycle, a bell-like tone; **Saw-Pulse**, saw in the first half, pulse in the second; **Resonance 1** to **3**, a fast phase shaped by a hump that rises and falls over the cycle, giving a ringing peak, narrower from 1 to 3; **Fractal**, the phase folded back on itself up to five times; **Staircase**, the phase held in 3 to 33 steps, a stepped, lo-fi wave.
    - **PD DIST1** and **PD DIST2** (0 to 1) are each line's starting amount. **PD DIST DECAY** (10 ms to 2 s) is how quickly both fall.
    - **PD RES FREQ** (0.5 to 8) sets how fast the phase runs in the Resonance waves: higher values move the peak up.
    - **PD DETUNE** (0 to 0.05) raises line 2 by up to 5 percent, a little under a semitone, so the lines beat against each other.
    - **PD LINE2 LEVEL** (0 to 1) is line 2's level in the clean mix.
    - **PD RING** (0 to 1) crossfades from the clean mix to a saturated blend of the two lines multiplied together and line 1 modulated by line 2, for metallic, clangorous tones.
    - **PD BRIGHTNESS** (0 to 1) opens the low-pass from 200 Hz upwards. **PD BODY DECAY** (50 ms to 2 s), **PD HP** (20 to 400 Hz) and **PD DRIVE** (0.5 to 11) shape the output. PD TUNE moves the notes.

    ### Background

    Casio introduced phase distortion with the CZ-101 in 1984 and used it across the CZ series.

    Knobs at a glance: [Phase Dist](manual:engine-phasedist)

    ## VOSIM {#depth-engine-vosim}

    A vocal-sounding engine: bursts of short pulses at two formant frequencies give vowel-like tones. VOSIM, short for voice simulation, builds each cycle of the note from a few narrow humps followed by a gap. The spacing of the bursts gives the pitch; the width of the humps gives a resonance, a formant, the way the shape of the mouth gives a vowel. Two formants are enough to suggest ah, ee and oo.

    ### How it works

    1. **Period.** Every cycle of the note starts a new burst. The cycle length, the formants and the pulse count are read at the start of each cycle.
    2. **Pulses.** Each formant plays VO PULSES humps, one after another, each one cycle of its formant long. They are fitted into the note's cycle, so at high notes the humps shrink and the formant rises with the pitch.
    3. **Decay.** Each pulse in a burst is quieter than the one before.
    4. **Gap.** The rest of the cycle is silent, or, with VO DENSITY below 1, filled with a soft sine at formant 1.
    5. **Output.** The VO BODY DECAY envelope, the high-pass and the saturation stage.

    Pulse `k` of a burst, counting from 0, with `s` running across one pulse of width `w = 1 / FORMANT`:

    ```
    pulse = sin^2(pi * s / w) * PULSE DECAY^(2 * k)
    ```

    ### What the knobs do

    - **VO FORMANT1** (200 to 5000 Hz) and **VO FORMANT2** (150 to 8000 Hz) are the two resonances. Formant 1 plays at full level, formant 2 at **VO F2 LEVEL** (0 to 1). Roughly: a low first and low second formant gives oo, a low first and high second gives ee, and a high first with the second just above it gives ah, close to the default 800 and 1200 Hz.
    - **VO PULSES** (1 to 16): more pulses per burst give a stronger, narrower formant; a single pulse gives a broad, buzzy tone.
    - **VO PULSE DECAY** (0.1 to 1): at 1 every pulse is equal; lower values fade the burst quickly, which widens the formant.
    - **VO BRIGHTNESS** (0 to 1) raises each hump to a power of up to 4, making it narrower and the tone brighter.
    - **VO DENSITY** (0 to 1): at 1 the gaps are silent, the classic sound; lower values fill them, up to 0.3 of full level, with a sine at formant 1.
    - **VO NOISE** (0 to 0.5) adds noise inside the pulses, scaled like them, for breath.
    - **VO BODY DECAY** (50 ms to 1 s), **VO HP** (20 to 400 Hz) and **VO DRIVE** (0.5 to 11) shape the output. VO TUNE moves the notes.

    ### Background

    Werner Kaegi and Stan Tempelaars, "VOSIM: A New Sound Synthesis System", *Journal of the Audio Engineering Society*, 1978, developed at the Institute of Sonology in Utrecht to model speech and sung vowels with very little computing.

    Knobs at a glance: [VOSIM](manual:engine-vosim)

    ## Pulsar {#depth-engine-pulsar}

    A short pulse of sound repeated at the note's pitch. The shorter the pulse, the brighter and buzzier the tone. Each pulse, called a pulsaret, is a brief burst of a sine inside a window, followed by silence until the next cycle. The repetition rate gives the pitch; the sine inside the pulse gives a formant; the share of the cycle the pulse fills sets how wide that formant is.

    ### How it works

    1. **Period.** Every cycle of the note, the pulse length, the inside frequency and the masking are read.
    2. **Pulsaret.** For the first part of the cycle, a sine multiplied by the PU SHAPE window, plus noise. Its sine starts afresh with every pulse.
    3. **Silence** for the rest of the cycle.
    4. **Output.** The PU BODY DECAY envelope, the brightness low-pass, the high-pass and the saturation stage.

    ```
    pulse length = cycle * DUTY * WIDTH, at most one cycle
    inside freq = pitch * (1 - FORMANT MIX) + FORMANT * FORMANT MIX
    duty with masking = DUTY * (1 - MASKING / 2 * (1 + sin(2 * pi * MASK RATE * t)))
    ```

    A shorter pulse spreads energy over more harmonics, so the tone gets brighter and buzzier as DUTY falls. With FORMANT MIX at 1 the sine inside sits at PU FORMANT whatever the note, so it acts like a fixed resonance that the note plays through.

    ### What the knobs do

    - **PU DUTY** (0.05 to 1) and **PU WIDTH** (0.5 to 2) multiply to give the pulse length. At a DUTY of 1 and a WIDTH of 1, the pulse fills the cycle.
    - **PU SHAPE** (menu): **Windowed Sine**, half a sine, smooth; **Gaussian**, a bell curve, softer still; **Triangle**, brighter; **Square**, no window at all, the hard edges give the most harmonics.
    - **PU FORMANT** (200 to 8000 Hz) and **PU FORMANT MIX** (0 to 1) set the inside sine, between the pitch and PU FORMANT.
    - **PU MASKING** (0 to 1) and **PU MASK RATE** (0.5 to 20 Hz) narrow the pulse in a slow sine wobble, a moving brightness. At full depth the pulse shrinks to 2 percent of the cycle, times WIDTH, at the bottom of each wobble.
    - **PU NOISE** (0 to 0.5) adds noise inside the window.
    - **PU BRIGHTNESS** (0 to 1) opens the low-pass from 500 Hz upwards. **PU BODY DECAY** (50 ms to 1 s), **PU HP** (20 to 400 Hz) and **PU DRIVE** (0.5 to 11) shape the output. PU TUNE moves the notes.

    ### Background

    Curtis Roads, *Microsound* (MIT Press, 2001), describes pulsar synthesis, which he developed in the 1990s from older pulse techniques such as VOSIM. In his version, masking removes individual pulses from the train; in Polytope, masking narrows the pulses instead.

    Knobs at a glance: [Pulsar](manual:engine-pulsar)
    """#)
}
