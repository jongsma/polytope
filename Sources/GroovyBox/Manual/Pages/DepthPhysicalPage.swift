extension ManualPage {
    static let depthPhysical = ManualPage(id: "depth-physical", part: .inDepth, title: "Physical models", markdown: #"""
    # Physical models

    How the physical-model engines work: strings, struck objects and chains of masses on springs. Each section explains the model behind the knobs on the Sound page.

    A physical model does not build a waveform directly. It simulates something that vibrates, a string, a bar or a chain of masses, sets it moving and listens to it. The knobs are physical properties: stiffness, damping, where it is struck. That is why these engines respond so naturally, and why some settings run away or fall silent, as real objects do.

    All four engines are tonal. Each plays the step's note from the PITCH tab, shifted by its **TUNE** knob, in semitones:

    ```
    pitch = note * 2^(TUNE / 12)
    ```

    TUNE runs from -12 to +12, so +12 is an octave up. A step with no note plays C2, about 65.4 Hz. A note lasts at most one second. As on the drum engines, every hit is synthesised live, its noise comes from 4 level-matched seeds that each track cycles through, restarting at each pattern pass, and its level is calibrated before the saturation stage, here separately for every note, so low and high notes come out at the same level and DRIVE changes character, not loudness. See [Drum engines](manual:depth-drums) for the saturation stage itself.

    ## Karplus Strong {#depth-engine-karplusstrong}

    A plucked string with a sub oscillator underneath. A burst of noise circulates in a delay line one cycle of the note long, losing a little treble on every pass, and settles into a decaying, pitched tone, as a plucked string does.

    ### How it works

    1. **Pluck.** Up to 384 samples of fading noise fill the line.
    2. **String loop.** Each sample read from the line is smoothed by a one-pole filter and a low-pass, scaled by the loop gain, passed through the loop drive and written back. The line's length sets the pitch.
    3. **Bend.** The pitch starts above the note and falls onto it, moving the string, the harmonics and the sub together.
    4. **Harmonics and sub.** Sines at two and three times the pitch, and a sub sine, are added.
    5. **Output.** A low-pass at LP CUTOFF, a fixed 22 Hz high-pass, and the saturation stage with ASYM.

    Notes below 80 Hz (below E2 at a TUNE of 0) use four decaying sine partials in place of the string, following the same knobs.

    The pitch over time and the loop gain per pass, with `p` the current pitch:

    ```
    p(t) = note * 2^((BEND / 12) * exp(-t / BEND TIME))
    loop gain = 10^(-3 / (RING * p))
    ```

    After `RING * p` passes, which is RING seconds, the string has fallen by 60 dB, before the losses of the brightness filters.

    ### What the knobs do

    - **KS RING** (0.05 to 8 s) is the time the string takes to fall by 60 dB, on every note, low or high.
    - **KS BRIGHTNESS** (0.3 to 1) sets the one-pole filter and the loop low-pass. Lower values lose more treble per pass, so the tone darkens as it rings.
    - **KS LOOP DRIVE** saturates the string inside the loop, adding buzz that grows with the level. The curve is shaped so that its slope is never steeper than 1: with `k = 1 + 4 * LOOP DRIVE` and `b = 0.25 * LOOP DRIVE`, it is `(tanh(k * x + b) - tanh(b)) / k`. With a slope of at most 1 the drive never adds gain to the loop, so the string cannot feed itself into an endless tone: KS RING alone decides how long it lasts.
    - **KS BEND** (0 to 24 semitones) and **BEND TIME** (10 to 100 ms) set the height and speed of the opening drop.
    - **HARMONICS** (0 to 0.5) adds the second and third harmonics, which decay at 0.65 times BODY DECAY.
    - **SUB LEVEL**, **SUB DECAY** and **SUB OCTAVE** set the sub's level, decay and octave.
    - **BODY DECAY** (an envelope on the string), **LP CUTOFF** (200 to 8000 Hz), **DRIVE** (0.5 to 6) and **ASYM** shape the output. KS TUNE moves the notes.

    ### Background

    Kevin Karplus and Alex Strong, "Digital Synthesis of Plucked-String and Drum Timbres", *Computer Music Journal*, 1983. In the same issue, David Jaffe and Julius O. Smith, "Extensions of the Karplus-Strong Plucked-String Algorithm", added fine tuning, brightness and decay-time control, ideas this engine also uses.

    Knobs at a glance: [Karplus Strong](manual:engine-karplusstrong)

    ## Modal {#depth-engine-modal}

    A struck object: a short strike sets a group of resonances ringing. Any object that rings, a bell, a bar or a wooden block, can be described by its modes: the frequencies it likes to vibrate at, each with its own level and decay. Modal synthesis adds those modes up directly.

    ### How it works

    1. **Strike** (first 30 ms). White noise through a band-pass at STRIKE FREQ, decaying by STRIKE DECAY. It is the contact sound of the mallet.
    2. **Modes.** Two to eight sines, mode `k` at the frequency below, at level `1 / k`, so higher modes are quieter, and with a decay that shortens as `k` rises.
    3. **Output.** The strike and the modes are summed, then the high-pass and the saturation stage.

    The strike and the modes both start on the step; the strike is laid over the modes rather than driving them, which keeps every mode's level exact. Mode `k`, counting from 1:

    ```
    f[k] = pitch * k^SPREAD + INHARM * k^2 * pitch
    decay[k] = BODY DECAY / (1 + 0.3 * (k - 1))
    ```

    ### What the knobs do

    - **BODY MODES** (2 to 8) sets how many modes ring. It sets the layout of the hit, so it changes the next note, not one already ringing, and an LFO cannot move it.
    - **BODY SPREAD** (1 to 3) spaces the modes. At 1 they are whole-number multiples of the pitch, like a string or a pipe. Higher values spread them apart, towards bars and bells.
    - **BODY INHARM** (0 to 0.1) pushes the higher modes sharp, more for each mode up. A little stretches the series upwards, as the stiffness of a heavy string does; more sounds metallic.
    - **BODY DECAY** (30 ms to 1 s) sets how long the modes ring. The body stops after five times BODY DECAY.
    - **STRIKE FREQ** (100 Hz to 12 kHz), **STRIKE DECAY** and **STRIKE LEVEL**: a soft mallet is low and short, a hard one high and bright.
    - **HP FREQ** (20 to 800 Hz) and **DRIVE** (0.5 to 11) shape the output. BODY TUNE moves the notes.

    ### Background

    Modal synthesis grew out of the analysis of vibrating structures in engineering. Jean-Marie Adrien set it out for music in "The Missing Link: Modal Synthesis", in *Representations of Musical Signals* (MIT Press, 1991).

    Knobs at a glance: [Modal](manual:engine-modal)

    ## Waveguide {#depth-engine-waveguide}

    A physical model of a vibrating string or tube: a short burst sets a loop of delays resonating at the note. It is the most detailed model in Polytope, with the most ways to shape both the start of the sound and how it rings.

    ### How it works

    A digital waveguide models a wave travelling along a string or tube and reflecting at its ends: a delay line one cycle of the note long, and a junction where the wave loses energy and treble before going round again.

    ```
    burst -> delay line (one cycle) -> low-pass -> damping
       ^                                              |
       +--- clip -- nonlinearity -- scatter loss <----+
    ```

    1. **Burst.** WG EXCITE chooses the burst, WG EXCITE TIME its length (0.5 to 100 ms). It fades out linearly and is written into the loop at WG POSITION.
    2. **Loop.** Each pass runs through a one-pole low-pass, a gain, a scattering loss and, with WG NONLIN up, a soft saturator and a darkening filter. A clip at 0.95 keeps even an unstable loop bounded.
    3. **Body.** A band-pass at the note, blended in by WG BODY.
    4. **Output.** WG MIX balances the loop against the raw burst, then the high-pass and the saturation stage.

    With damping `D`, a loop at pitch `f` falls by 60 dB in about `6.9 / (f * -ln(D))` seconds, less the low-pass losses: at 0.98 and 220 Hz, about 1.5 s.

    ### What the knobs do

    - **WG EXCITE** (menu): **Noise Burst**, white noise, a pluck or strike; **Impulse**, a single full spike followed by quieter noise, a sharp click; **Filtered Noise**, pink noise band-passed around the note, breathy and blown; **Sine Burst**, a sine at the note, a soft tonal strike.
    - **WG POSITION** (0.01 to 0.99) sets where in the loop the burst is written. Like WG EXCITE TIME, it is read when a note starts. It shifts the ringing loop against the raw burst, and changes how a burst longer than one cycle overlaps itself, a little like plucking a string at a different point.
    - **WG BRIGHTNESS** (0.05 to 1): lower values lose more treble on every pass, a duller string.
    - **WG DAMPING** (0.8 to 0.9999) is the loop gain per pass, the main sustain control.
    - **WG SCATTER** (0 to 1) removes up to 30 percent per pass, on a cubic curve, so most of its effect is in the top half of its travel.
    - **WG NONLIN** (0 to 1) blends in up to 30 percent of a soft saturator and closes a low-pass in the loop, for growling, unstable tones.
    - **WG DETUNE** (0 to 0.1) lengthens the loop by up to 5 percent, so the ring sits up to about 0.8 semitone flat of the body filter, which stays on the note.
    - **WG BODY**, **WG MIX**, **WG HP** (10 to 800 Hz) and **WG DRIVE** (0.5 to 11) shape the output. WG TUNE moves the notes.

    ### Background

    Julius O. Smith developed the digital waveguide at Stanford's CCRMA and summarised it in "Physical Modeling Using Digital Waveguides", *Computer Music Journal*, 1992.

    Knobs at a glance: [Waveguide](manual:engine-waveguide)

    ## Scanned {#depth-engine-scanned}

    A simulated chain of masses on springs, struck and left to move; its shape is read as a waveform at the note's pitch. The pitch comes from how fast the shape is read, and the tone from the shape itself, so the timbre keeps changing while the chain moves, at a rate you set independently of the note.

    ### How it works

    1. **Strike.** The chain, 16 to 128 masses with both ends fixed, is given its starting shape (SC SHAPE), scaled by SC STRIKE.
    2. **Physics.** Every 8 samples at an SC SIM SPEED of 1, each mass is pulled towards its two neighbours by the springs; its velocity is damped and its position updated. Positions are held between -2 and +2.
    3. **Scan.** Once per cycle of the note, the chain is read from end to end, smoothly between masses, as one cycle of a waveform.
    4. **Output.** A 3 ms fade-in, the SC BODY DECAY envelope, the brightness low-pass, the high-pass and the saturation stage.

    The force on mass `m` at position `x[m]`:

    ```
    force = STIFFNESS * (x[m-1] + x[m+1] - 2 * x[m]) - 4 * NONLIN * x[m]^3
    ```

    ### What the knobs do

    - **SC SHAPE** (menu): **Pluck** displaces one mass; **Hammer** a bell-shaped group; **Noise** every mass at random; **Sine** sets a smooth arch, half a sine; **Square** sets one half up and the other down; **Sawtooth** a straight ramp; **Impulse Train** places evenly spaced spikes; **Spiral** is a sine that grows along the chain.
    - **SC STRIKE** and **SC STRIKE POS** set how hard and where the chain is struck. The position matters for Pluck and Hammer. Both are read when a note starts.
    - **SC MASSES** (16 to 128) sets the chain's size. More masses give finer detail and more harmonics. It changes the next note, and an LFO cannot move it.
    - **SC STIFFNESS** (0.01 to 1): stiffer springs carry waves faster, so the shape changes more quickly and smooths out sooner.
    - **SC DAMPING** (0.99 to 0.9999) is the share of velocity each mass keeps per step; higher values keep the chain moving longer.
    - **SC NONLIN** (0 to 0.5) adds a force that grows with the cube of the displacement, so large movements behave differently from small ones.
    - **SC SIM SPEED** (0.5 to 4) runs the physics faster or slower against the scan, from a slow morph to a fast one.
    - **SC BODY DECAY**, **SC BRIGHTNESS**, **SC HP** (20 to 400 Hz) and **SC DRIVE** (0.5 to 11) shape the output. SC TUNE moves the notes.

    ### Background

    Bill Verplank, Max Mathews and Robert Shaw introduced scanned synthesis in "Scanned Synthesis", *Proceedings of the International Computer Music Conference*, 2000. Their idea was to separate two rates: the slow motion of a physical shape, which a performer can feel and shape, and the fast scan that turns it into pitch.

    Knobs at a glance: [Scanned](manual:engine-scanned)
    """#)
}
