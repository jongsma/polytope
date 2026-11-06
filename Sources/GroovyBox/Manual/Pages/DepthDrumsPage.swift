extension ManualPage {
    static let depthDrums = ManualPage(id: "depth-drums", part: .inDepth, title: "Drum engines", markdown: #"""
    # Drum engines

    How the drum engines make a hit: the kick, the snare, the metallic hats and cymbals, the clap and the noise percussion. Each section explains the model behind the knobs on the Sound page.

    Three things hold for every engine on this page:

    - **Every hit is synthesised live.** Nothing is sampled or pre-rendered. Each step starts a fresh voice that computes its sound sample by sample, so an LFO on a knob changes a hit while it rings. A drum hit lasts at most half a second.
    - **Noise is seeded.** Each track cycles through 4 fixed noise seeds, one per hit (the two stems of a Phase or Polyrhythm track take different ones), and restarts them at each pass of the pattern. The seeds are matched in level, so successive hits vary a little in texture, not in loudness, and every pass sounds the same, in playback and in an export.
    - **Level comes before character.** When you change a knob, Polytope renders the hit once in the background, measures its peak just before the saturation stage and sets a gain that brings that peak to full scale. The saturator therefore always sees the same level, and **DRIVE** changes how hard it bites, not how loud the hit is. The gain is fixed for each hit, so an LFO on a level knob still changes loudness.

    The saturation stage itself blends a soft curve with a hard clip. Up to a DRIVE of 1.5 it is a pure soft curve; above that the hard clip takes over gradually, up to 70 percent at a DRIVE of about 3.6. The result is divided by the curve's own output at full scale, so full scale stays full scale:

    ```
    x = input * DRIVE
    hardness = (DRIVE - 1.5) / 3, kept between 0 and 0.7
    out = (soft(x) * (1 - hardness) + clip(x) * hardness) / (same at x = DRIVE)
    ```

    Here `soft` is the hyperbolic tangent and `clip` limits to -1 and +1. Some engines push positive and negative halves by different amounts first, which adds even harmonics, as a real amplifier does.

    ## Pitch Sweep Drum {#depth-engine-pitchsweepdrum}

    An analog-style kick: a sine wave that drops in pitch, with a click on top and a sub tone underneath. Four layers are summed: a swept body, a sub an octave below it, a short membrane texture and a click.

    ### How it works

    1. **Body.** A sine wave, with a little of its second harmonic, starts high and falls exponentially onto BODY FREQ.
    2. **Sub.** A second sine at half the body's frequency follows the same sweep, with a decay 1.4 times longer than the body's.
    3. **Membrane.** For the first 60 ms, a short plucked-string loop tuned to 1.7 times BODY FREQ adds the texture of a skin. Below about 47 Hz it is replaced by a few summed sine partials.
    4. **Click.** For the first 22 ms, a sine at CLICK TONE plus pink noise, through a broad band-pass centred near 3.8 kHz.
    5. **Shaping.** Wave folding (TONE FOLD), then the lopsided gain of ASYM, then the high-pass, then a 50 ms fade at the end of the half-second hit, then the saturation stage.

    The body's pitch over time, with `t` in seconds:

    ```
    f(t) = BODY FREQ * (1 + 2^DROP * exp(-t / TIME))
    ```

    It is held between 10 and 1200 Hz. A PITCH DROP of 2 starts the sweep at five times BODY FREQ; at 5 it starts at 33 times BODY FREQ, up against the 1200 Hz ceiling.

    ### What the knobs do

    - **BODY FREQ** (30 to 120 Hz) is the note the body settles on. The membrane is tuned from it when the hit starts.
    - **PITCH DROP** (1 to 5) sets the height of the sweep in octaves above BODY FREQ, as in the formula. **PITCH TIME** (10 to 150 ms) is the time it takes the extra pitch to fall to about 37 percent of its height.
    - **BODY DECAY** sets the body's decay; the sub follows at 1.4 times that.
    - **SUB LEVEL** sets how much of the octave-down sine is heard.
    - **CLICK TONE**, **CLICK DECAY** and **CLICK LEVEL** set the click's sine pitch, its decay and its level against the body.
    - **TONE FOLD** blends in a folded copy of the signal: peaks that pass the limit are reflected back, adding bright harmonics.
    - **ASYM** multiplies positive half-waves by up to 2.5 and negative ones by as little as 0.4, for a lopsided tone like an overdriven transistor stage.
    - **HP FREQ** (10 to 80 Hz) removes rumble below it.
    - **DRIVE** (0.5 to 11) is the saturation stage described at the top of this page.

    ### Background

    The swept sine is how the Roland TR-808 and TR-909 bass drums are usually imitated: a resonant circuit struck by a pulse, whose pitch falls slightly as the hit decays. The deep, long "808 kick" of later dance music comes from stretching that decay and widening the sweep.

    Knobs at a glance: [Pitch Sweep Drum](manual:engine-pitchsweepdrum)

    ## Dual Osc Noise {#depth-engine-dualoscnoise}

    A snare drum: two tuned drum heads, a shell body and a burst of filtered noise for the snare wires. The heads and the wires are crossfaded by one knob, so the balance stays even as you move it.

    ### How it works

    1. **Heads.** Two sines at HEAD FREQ and HEAD FREQ2 bend each other's phase by the amount of COUPLING, so each head picks up sidebands of the other, as two heads joined by the air in a drum do. The second head plays at 0.65 of the first's level.
    2. **Shell.** A sine at BODY FREQ plus a quieter one at 1.58 times it, a low thump that stops after four times BODY DECAY.
    3. **Wires.** Pink noise through a band-pass at WIRE TONE, plus a sine ringing at WIRE TONE that decays faster than the noise.
    4. **Mix.** Heads and wires are crossfaded at constant power, then summed with the shell. A fixed 55 Hz high-pass and the saturation stage, with a mild lopsided push, finish the hit.

    The crossfade, with `w` the HEAD WIRE value:

    ```
    heads * cos(w * 90 degrees) + wires * sin(w * 90 degrees)
    ```

    ### What the knobs do

    - **HEAD FREQ** (80 to 400 Hz) and **HEAD FREQ2** (150 to 600 Hz) tune the two heads. Intervals that are not simple ratios sound more like a real drum.
    - **COUPLING** (0 to 0.8) sets how strongly the heads modulate each other. Higher values add rough, inharmonic tones.
    - **HEAD DECAY** and **HEAD RING** together set how long the heads sound: the actual decay runs from 5 ms at HEAD RING 0 up to the full HEAD DECAY at HEAD RING 1.
    - **HEAD WIRE** (0.1 to 0.9) is the crossfade above: low values favour the heads, high values the wires.
    - **BODY FREQ**, **BODY DECAY** and **BODY LEVEL** tune the shell, set its decay and its level.
    - **WIRE TONE** (2 to 12 kHz) is the centre of the noise band and the pitch of the wire ring. The band is wide, about 0.8 times its centre frequency.
    - **WIRE RING** adds the pitched ring on top of the noise. **WIRE DECAY** sets how long the wires last; the ring decays at 0.4 times that.
    - **FOLD AMT** folds only the wire signal, for a grittier rattle.
    - **DRIVE** (0.5 to 5) is the saturation stage.

    ### Background

    Analog drum machines such as the TR-808 build a snare the same way: two tuned resonators for the head, plus a separately filtered noise source for the wires, mixed by a single "snappy" control.

    Knobs at a glance: [Dual Osc Noise](manual:engine-dualoscnoise)

    ## Metallic Partials {#depth-engine-metallicpartials}

    Hi-hats and cymbals from a set of metallic, out-of-tune partials mixed with noise. A metal plate does not vibrate in whole-number multiples of a fundamental, as a string does; its modes sit at irregular ratios, and that irregularity is what the ear hears as metal.

    ### How it works

    1. **Partials.** Three to ten sines start at BASE FREQ times a fixed table of plate-like ratios: 1, 1.41, 1.73, 2.08, 2.45, 2.89, 3.32, 3.74, 4.12 and 4.58. INHARMONICITY stretches them further apart. Each partial is a little quieter and decays a little faster than the one below.
    2. **Plate shimmer.** An FM tone, BASE FREQ modulated at 3.7 times BASE FREQ, adds a dense, ringing cluster.
    3. **Noise.** A blend of white and pink noise, held between 0.3 and 3.5 times BASE FREQ by a high-pass and a low-pass.
    4. **Output.** The partials and the shimmer fade several times faster than DECAY, the noise a little slower than it, so the tail of a hit is mostly noise. A high-pass at 800 Hz, or higher for a high BASE FREQ, and the saturation stage finish the hit.

    The partial frequencies, with `r[k]` the table ratio of partial `k`:

    ```
    f[k] = BASE FREQ * r[k] ^ (1 + 1.5 * INHARMONICITY)
    ```

    ### What the knobs do

    - **BASE FREQ** (1.5 to 8 kHz) moves every partial, the shimmer and the noise band together.
    - **TONE PARTIALS** (menu, 3 to 10) sets how many partials ring.
    - **INHARMONICITY** (0 to 0.8) stretches the ratios. At 0.8 the top partial moves from 4.58 to about 28 times BASE FREQ, held below the top of the audio range.
    - **DECAY** (8 ms to 1.2 s) scales every envelope at once. It also sets the length of the hit, eight times DECAY with a minimum of 35 ms, taken when the hit starts.
    - **PLATE SHIMMER** sets the depth of the FM, and so how bright and clangy the tone is. The tone itself plays at a fixed level as soon as the knob is above zero.
    - **NOISE COLOR** blends from white noise (0, brighter and harsher) to pink noise (1, softer).
    - **DRIVE** (0.5 to 4) is the saturation stage, with a slight lopsided push.

    For an open hat, give the OPEN track a longer DECAY. A choke group lets the closed hat cut off a ringing open hat, as on a real hi-hat stand.

    ### Background

    The TR-808 builds its hats and cymbals from six square-wave oscillators at unrelated pitches through band-pass filters. Metallic Partials keeps that idea, a cluster of unrelated tones, but uses sines at plate-like ratios and adds shaped noise for the wash.

    Knobs at a glance: [Metallic Partials](manual:engine-metallicpartials)

    ## Layered Transient {#depth-engine-layeredtransient}

    A hand clap built in four stages: a sharp smack, several quick hits in a row, a tonal colour and a short room tail. A real clap is not one sound: several hands, or several parts of the hands, meet a few milliseconds apart, and the room answers. Each stage models one of those parts.

    ### How it works

    1. **Smack** (first 5 ms). White noise through a band-pass at 2 kHz plus a click at 1.8 kHz, gone within a few milliseconds.
    2. **Body layers.** BODY LAYERS bursts of mostly pink noise, each 50 ms long and decaying fast. The first starts at 4 ms; the rest are spaced evenly so the last starts BODY SPREAD milliseconds after the first. Each layer has its own band-pass, from 600 Hz for the first up to 1440 Hz for the eighth, and each is a little louder than the one before.
    3. **Tone** (first 60 ms). Pink noise through two band-passes in a row at TONE FREQ, a band of colour centred on that frequency.
    4. **Air.** From AIR START on, a blend of pink and white noise through a 1.2 kHz high-pass, plus a faint 3.2 kHz ring, fading in over 3 ms and decaying by AIR DECAY. The tail runs for five times AIR DECAY, at least 300 ms, or until the hit ends.
    5. **Output.** Optional wave folding, a 120 Hz high-pass, and the saturation stage with a lopsided push.

    The start of body layer `n`, counting from 0, for `L` layers:

    ```
    start[n] = 4 ms + BODY SPREAD * n / (L - 1)
    ```

    ### What the knobs do

    - **SMACK LEVEL** sets the level of the initial crack.
    - **BODY LAYERS** (3 to 8), **BODY SPREAD** (1 to 80 ms) and **BODY LEVEL** set how many hits, how far apart the first and last are, and how loud they are. Small spreads blend into one tight electronic clap; wide spreads separate into a loose group of hands.
    - **TONE FREQ** (800 to 3000 Hz), **TONE DECAY** and **TONE LEVEL** set the colour's pitch, decay and level.
    - **AIR START** (5 to 80 ms), **AIR DECAY**, **AIR LEVEL** and **AIR COLOR** set when the tail begins, how long it lasts, how loud it is, and its noise from dark pink (0) to bright white (1).
    - **FOLD AMT** blends in a folded copy for a harder edge.
    - **DRIVE** (0.5 to 6) is the saturation stage.

    BODY LAYERS, BODY SPREAD and AIR START set the layout of the clap. They are read when a hit starts, so they change the next hit, not one already ringing, and an LFO cannot move them.

    ### Background

    The TR-808 clap uses the same trick: a band-passed noise burst whose envelope is restarted several times in quick succession, followed by a longer, softer tail that acts as a tiny room.

    Knobs at a glance: [Layered Transient](manual:engine-layeredtransient)

    ## Stochastic {#depth-engine-stochastic}

    Noise built from chance: random points are drawn and joined into a waveform. Change how the points are drawn and how they are joined, and the same engine moves from soft hiss to harsh digital crackle.

    ### How it works

    1. **Points.** ST DENSITY points per second are drawn, evenly spaced in time. Each value comes from the ST DIST distribution and is held between -1 and +1.
    2. **Walk.** ST WALK builds each new point on the previous one, so the waveform wanders like a random walk instead of starting afresh at every point.
    3. **Joining.** ST INTERP draws the waveform between neighbouring points.
    4. **Shaping.** The decay envelope, then the bit crusher, the resonant band-pass, wave folding, the high-pass and the saturation stage, in that order.

    ### What the knobs do

    - **ST DENSITY** (20 to 12000 points per second). With few points you hear each one as a rough grain; with many the result blurs into hiss.
    - **ST DIST** (menu) sets the shape of the chance: **Uniform**, every value equally likely, even and flat; **Gaussian**, most values near zero, softer and more natural; **Cauchy**, mostly small values with rare large spikes, for crackle; **Logistic**, between Gaussian and Cauchy, gritty.
    - **ST STEP** (0.1 to 2) scales how large each draw can be. **ST CHAOS** randomises that scale itself from point to point by up to its own amount, so the roughness keeps changing.
    - **ST WALK** (0 to 1): at 0 every point is an independent draw; above 0 each point is a step away from the last, and the walk takes over more as the knob rises.
    - **ST INTERP** (menu): **None** holds each value until the next, a stepped, digital sound. **Linear** draws straight lines. **Cubic** draws a smooth curve through four neighbouring points. **Sinusoidal** eases in and out of each point. **Exponential** stays near a point and jumps late to the next, which sounds spiky. **Drunk** draws straight lines with a random wobble that is largest just after each point and gone by the next.
    - **ST BODY DECAY** sets the hit's decay.
    - **ST CRUSH** rounds the signal to fewer levels: about 250 just above 0, down to 7 at the top. At 0 it is off.
    - **ST RESONANCE** and **ST RES FREQ** blend in a band-pass at ST RES FREQ that grows narrower as ST RESONANCE rises, giving the noise a pitch.
    - **ST FOLD** blends in a folded copy. **ST HP** removes low rumble. **ST DRIVE** (0.5 to 11) is the saturation stage.

    ### Background

    Iannis Xenakis set out his stochastic music, music organised by the laws of probability, in *Formalized Music* (1971). His later GENDYN program (dynamic stochastic synthesis, used for the piece GENDY3 in 1991) builds a waveform from breakpoints whose heights and spacings take random walks. Stochastic is a simpler cousin: its points are evenly spaced, and only their heights are left to chance.

    Knobs at a glance: [Stochastic](manual:engine-stochastic)
    """#)
}
