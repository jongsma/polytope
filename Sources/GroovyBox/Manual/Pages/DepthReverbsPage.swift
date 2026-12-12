extension ManualPage {
    static let depthReverbs = ManualPage(id: "depth-reverbs", part: .inDepth, title: "Reverbs", markdown: #"""
    # Reverbs

    How the six reverb types build a sense of space. Pick a type from the menu next to the REVERB button on the FX tab.

    A room answers a hit with a few early echoes off the nearest walls, then thousands of later ones that blur into a smooth, fading tail. A reverb imitates that with short delay lines that feed back into each other, so each echo makes several more. The six types differ in how they build and colour that tail: FDN, DIFF and PLATE are networks of delays, SPRING imitates a spring tank, GRAIN scatters pieces of the sound and MODAL tunes it to a struck object. Five knobs mean the same thing wherever they appear:

    - **MIX** (0 to 100 percent) blends the dry track with the reverb: `out = dry * (1 - MIX) + wet * MIX`. The default, 30 percent, keeps the dry sound in front.
    - **DECAY** is the reverb time: the seconds it takes the tail to fall by 60 dB, to about one thousandth of its level. Every pass through a delay line loses just enough level for that: `gain per pass = 0.001 ^ (line length in seconds / DECAY)`, so a longer line loses more per pass and all lines fade together. GRAIN treats DECAY as a feedback amount instead, and MODAL as the ring time of its lowest mode.
    - **DAMP** (0 to 100 percent) puts a low-pass filter inside the feedback, so high frequencies lose a little more on every pass and the tail grows darker as it fades, as air and soft walls do in a real room. Its range differs per type and is given below; on MODAL it tilts the modes instead.
    - **LOCUT** (20 to 500 Hz) and **HICUT** (1 to 20 kHz) are gentle filters, 6 dB per octave, on the reverb's output only. LOCUT keeps the tail from muddying the bass; HICUT takes off fizz. Neither touches the dry sound.

    Knobs with the same name share one value across types, so switching from FDN to PLATE keeps DECAY, DAMP and MIX where they were; only MODAL's TONE is its own. Switching type starts the new reverb empty: the old tail stops. When an LFO moves SIZE, PREDLY or TENS on the delay-line types, the delay lengths glide, at most half a sample per sample, so the tail bends in pitch instead of clicking. Turning these knobs by hand glides the same way: a short tape-like bend, no click. A big turn down can make the tail swell for a moment as it rises in pitch. Press Play or load a sound and the reverb starts right on the set lengths. Bypassing a track closes the reverb's input over 5 ms and lets the tail ring out.

    Controls at a glance: [Track FX](manual:fx)

    ## FDN {#depth-reverb-fdn}

    A smooth, natural room or hall. A feedback delay network is a set of delay lines whose outputs are mixed and fed back into all of them, so every echo spreads into every line. It is the plainest and most even of the six types, with no metallic ring of its own.

    ### How it works

    1. **Pre-delay.** The track, summed to mono, waits PREDLY milliseconds, the gap between a sound and its first reflection.
    2. **Diffusion.** Two short allpass filters, 3.2 and 2.4 ms long, smear the hit into a soft burst before it enters the network.
    3. **Eight lines.** Eight delay lines, 20 to 35 ms long at SIZE 1, take the burst. Their lengths have no common factor, so their echoes never line up into a pitched buzz.
    4. **Loss.** Each line's output passes the DAMP low-pass and its DECAY gain.
    5. **Mixing.** An 8 by 8 Hadamard matrix mixes the eight outputs, every line feeding every line with a plus or minus sign, scaled by `1 / sqrt(8)` so the mix neither adds nor removes energy. The result, plus the input, goes back into the lines.
    6. **Output.** The left channel listens to lines 1 and 3, the right to lines 5 and 7, each a third of the way along, so the two sides are uncorrelated and the tail is wide. LOCUT and HICUT follow.

    ### What the knobs do

    - **SIZE** (0.1 to 3) scales all eight lines, from a small box to a hall with lines over 100 ms. Larger rooms space the echoes further apart.
    - **PREDLY** (0 to 100 ms, default 12): a longer gap keeps the dry hit clear of the reverb.
    - **DECAY** (0.1 to 20 s).
    - **DAMP**: the low-pass in each line runs from about 15.5 kHz at 0 to 740 Hz at 100 percent; the default, 40 percent, is about 5.4 kHz.
    - **DIFF** (default 65 percent) sets the input allpasses. At 0 the first echoes are heard as separate taps; higher values blur them into a wash.
    - **LOCUT** (default 80 Hz), **HICUT** (default 8 kHz) and **MIX**.

    ### Background

    Jean-Marc Jot and Antoine Chaigne, "Digital Delay Networks for Designing Artificial Reverberators", 90th AES Convention, 1991. Michael Gerzon had proposed feeding delay lines back through an energy-preserving matrix in "Synthetic Stereo Reverberation", *Studio Sound*, 1971.

    ## SPRING {#depth-reverb-spring}

    The boingy reverb of guitar amps. In a spring tank a transducer shakes one end of a few coiled springs and a pickup listens at the other. A spring carries high frequencies faster than low ones, so a hit arrives smeared into a falling chirp, then bounces back and forth along the coil.

    ### How it works

    1. **Driver.** The track, summed to mono, goes through a soft `tanh` saturator, like an overdriven reverb driver, then a high-pass at about 145 Hz: spring drivers carry little bass.
    2. **Three springs.** Each spring is a chain of four allpass filters, 2 to 6 ms each at their base length, with a gain of 0.7. An allpass passes every frequency at full level but delays them by different amounts, which smears a click into a dispersed, chirpy burst.
    3. **Loss.** Each spring's output passes the DAMP low-pass and is fed back into its own input, scaled so the loop falls about 60 dB in DECAY seconds.
    4. **Coupling.** Before going back, the three springs' signals are rotated into each other by an angle set by BOUNCE. The rotation moves energy without adding or removing any, so BOUNCE never changes the tail's length.
    5. **Output.** Left hears springs 1 and 2, right hears springs 2 and 3, as in a three-spring tank. TONE follows.

    ### What the knobs do

    - **TENS** (0 to 1) scales the allpass lengths from half to twice their base length. Higher values give a slower, lower, more spread-out boing; lower values a tight, quick splash.
    - **DECAY** (0.5 to 8 s).
    - **BOUNCE** (0 to 1): at 0 the springs ring on their own; at 1 the rotation is a full third of a turn, so each spring's sound passes on to the next on every trip, a busier, more tangled tail.
    - **TONE** (0 to 1) blends a low-pass and a high-pass at a corner that rises from 500 Hz to 6.5 kHz: dark at 0, thin and splashy at 1.
    - **DAMP**: the low-pass runs from about 5.9 kHz at 0 to 360 Hz at 100 percent; 3.1 kHz at the default.
    - **DRIVE** (0.5 to 3) is how hard the driver is pushed. It is level-compensated at a -12 dBFS input, with the default 1.2 as the reference, so DRIVE changes the character of the reverb, not its loudness: a sine at that level stays within about 0.3 dB from DRIVE 0.5 to 3. Hotter inputs at low DRIVE come out up to about 1 dB louder.

    ### Background

    Spring reverbs were first built for Hammond organs, then for guitar amplifiers. Their dispersion is studied in Stefan Bilbao and Julian Parker, "A Virtual Model of Spring Reverberation", *IEEE Transactions on Audio, Speech, and Language Processing*, 2010, and in Vesa Välimäki, Julian Parker and Jonathan Abel, "Parametric Spring Reverberation Effect", *Journal of the Audio Engineering Society*, 2010. SPRING borrows the idea, allpass chains as dispersion, not their full models.

    ## DIFF {#depth-reverb-diff}

    A classic, slightly grainy studio reverb, built the way the first digital reverbs were: parallel comb filters for the decay, allpass filters to thicken it. Its tail has a faint metallic colour, the sound of early digital reverb units.

    ### How it works

    1. **Combs.** The mono input feeds four comb filters in parallel. A comb is a delay line, 36 to 51 ms here, that feeds back into itself through the DAMP low-pass and its DECAY gain, so each one makes a train of fading echoes. The four lengths have no common factor, so their echoes interleave.
    2. **Movement.** A slow 0.3 Hz sine moves each comb's length by up to 4 samples, each comb a quarter cycle apart from the next, which blurs the combs' pitched ring.
    3. **Allpasses.** The combs' sum passes two allpass filters in series, 7 and 9 ms, which multiply the echoes into a denser wash.
    4. **Stereo.** The difference between combs 1 and 3 and combs 2 and 4 goes through a third allpass and is added to the left and taken from the right. Summed to mono, the two sides give back the plain reverb exactly.
    5. **Output.** LOCUT and HICUT on each side.

    ### What the knobs do

    - **SIZE** (0.2 to 2) scales every comb and allpass.
    - **DECAY** (0.3 to 8 s).
    - **DIFF** sets the allpasses' gain, from 0 to 0.6. At 0 they only delay the combs' echo trains, a clear, fluttery tail; at 100 percent the tail is smooth.
    - **DAMP**: about 7.4 kHz at the default, 1.6 kHz at 100 percent; at 0 the low-pass is almost fully open.
    - **MOD** (0 to 1) is the depth of the slow movement, up to 4 samples. More MOD takes away the metallic ring at the cost of a slight chorus.
    - **LOCUT**, **HICUT** and **MIX**.

    ### Background

    Manfred R. Schroeder, "Natural Sounding Artificial Reverberation", *Journal of the Audio Engineering Society*, 1962, introduced parallel combs and series allpasses. James A. Moorer, "About This Reverberation Business", *Computer Music Journal*, 1979, added the low-pass inside each comb that DAMP controls.

    ## GRAIN {#depth-reverb-grain}

    A cloud of short grains of the sound. GRAIN keeps the last 10 seconds of the track in memory and keeps playing back short, faded pieces, the grains, from random moments in the recent past.

    ### How it works

    1. **Record.** The track, in stereo, is written into the memory, plus the cloud's own output from a moment ago.
    2. **Spawn.** At a steady rate a new grain starts at a random point up to SIZE seconds back. Each grain is GRAIN milliseconds long and faded in and out with a smooth bell-shaped window, so it starts and ends without a click. Up to 16 grains play at once.
    3. **Pitch.** Each grain reads at `2^(PITCH / 12)` times normal speed. Each grain also gets its own small random detune, up to 4 percent of the PITCH interval either way, which makes a pitched cloud shimmer.
    4. **Sum.** The grains are added and scaled by one over the square root of their number, so DENS changes texture, not level.
    5. **Feedback.** The cloud, through a 20 Hz high-pass, is written back into the memory, so later grains pick up earlier grains. With PITCH set, every pass shifts again: at +12 the cloud climbs in octaves.

    ### What the knobs do

    - **SIZE** (0.1 to 4 s) is how far back a grain may start: small values stay close to the dry sound.
    - **DENS** (0 to 1) sets how many grains overlap, from about 1 to 8: a new grain every GRAIN divided by `1 + 7 * DENS`.
    - **GRAIN** (20 to 500 ms, default 120): short grains give a granular, stuttering cloud; long ones a smooth wash.
    - **DECAY** (0.5 to 10) sets the feedback, from 0.2 to 0.85; 0.34 at the default of 2.5. Here it is a feedback amount, not a measured time.
    - **PITCH** (-12 to +12 semitones).
    - **SPRD** (0 to 1) widens the cloud: each grain's right channel starts up to half of SPRD times SIZE away from its left, and each grain is panned at random, anywhere from hard left to hard right at SPRD 1. At 0 the cloud is mono.
    - **MIX**.

    ### Background

    Dennis Gabor described sound as made of acoustic quanta in "Acoustical Quanta and the Theory of Hearing", *Nature*, 1947. Curtis Roads, *Microsound* (MIT Press, 2001), is the standard book on granular synthesis.

    ## PLATE {#depth-reverb-plate}

    The bright, dense reverb of a studio plate: a large, thin steel sheet hung in a frame, shaken by a driver and picked up by contact microphones. Its tail builds up dense almost at once and stays bright. PLATE is built on a well-known figure-eight tank design.

    ### How it works

    1. **Diffusion.** The mono input passes four allpass filters in series, 2.4 to 8.6 ms long, which turn a hit into a dense burst.
    2. **Tank.** Two halves, left and right, each a 91 ms delay line at SIZE 1, then the DAMP low-pass, then a long allpass (41 ms on the left, 60 ms on the right). Each half's output feeds the other half's input, so the sound circles a figure eight through both. The loop gain is set so the tank falls 60 dB in DECAY seconds.
    3. **Movement.** A 0.8 Hz sine moves the two delay lines' lengths by up to 8 samples, in opposite directions, which keeps the tank from ringing at fixed pitches.
    4. **Output.** Each side takes its own half's output plus half of the other half's delay line, read a third of the way along. LOCUT follows.

    ### What the knobs do

    - **SIZE** (0.3 to 2) scales every delay, the plate's size.
    - **DECAY** (0.3 to 10 s).
    - **DAMP**: about 8.7 kHz at the default, 2 kHz at 100 percent; at 0 almost fully open, the brightest of the six.
    - **DIFF** sets the gain of all six allpasses, input and tank, from 0 to 0.625. Lower values let separate echoes through; higher values give the smooth plate wash.
    - **MOD** (0 to 1) is the movement's depth, up to 8 samples.
    - **LOCUT** and **MIX**. PLATE has no HICUT: a plate is meant to be bright; use DAMP to darken it.

    ### Background

    EMT built the first commercial plate, the EMT 140, in 1957. The tank follows Jon Dattorro, "Effect Design, Part 1: Reverberator and Other Filters", *Journal of the Audio Engineering Society*, 1997, which published a plate-style reverb in the style of Griesinger's Lexicon designs; the four input allpasses use its lengths.

    ## MODAL {#depth-reverb-modal}

    Makes the sound ring like a struck object. A struck bell or bar vibrates in a handful of modes, each a pure tone at its own frequency, ringing down at its own rate. MODAL is a bank of tuned resonators, with no delay lines; the track strikes them all at once.

    ### How it works

    1. **Resonators.** Each mode is a band-pass filter tuned to `TONE * ratio`, with the ratios from MODES.
    2. **Decay per mode.** Mode `k`, counting from 1 at the lowest, rings for `DECAY / k` seconds, so higher modes die first, as in real objects. The filter's sharpness follows: `Q = pi * f * time / 6.908`.
    3. **Level per mode.** Each mode's level is set so a hit rings out at about the same loudness whatever the DECAY, within limits, and the sum is scaled by one over the square root of the number of modes.
    4. **Output.** The sum passes the DRIVE saturator and then a soft limiter with a ceiling of 0.92, so a sustained note parked on a resonance cannot pile up past full scale. Left and right have their own resonators, so the track's stereo image stays.

    ### What the knobs do

    - **DECAY** (0.3 to 10 s) is the ring time of the lowest mode.
    - **DAMP** tilts the bank: mode `k` is turned down by `(1 - 0.85 * DAMP) ^ (k - 1)`. At 0 all modes are equal; at 100 percent only the lowest rings clearly. DAMP changes brightness, not ring time.
    - **TONE** (20 to 4000 Hz, default 200) is the pitch of the object. It is a separate knob from SPRING's TONE.
    - **MODES**: **Bell**, ratios 1, 2.76, 5.40, 8.93, 13.34, 18.64, the modes of a free metal bar, as in tubular bells; **Bar**, the same ratios an octave lower; **Plate**, 1, 1.41, 1.73, 2.08, 2.45, 2.88, closely packed; **Cymbal**, 12 dense modes from 1 to 4.77; **Custom**, the harmonic series 1 to 6, a plain pitched ring.
    - **INHRM** (0 to 1) stretches the modes apart: mode `k` is raised by `1 + 0.02 * INHRM * (k - 1)^2`. At 1 the sixth mode sits 50 percent higher, which turns a harmonic ring clangorous.
    - **DRIVE** (0.5 to 3) saturates with `tanh(DRIVE * x) / tanh(DRIVE)`, which keeps a full-scale ring at full scale but lifts quiet rings, by about 3 dB at the default 1.2 and 10 dB at 3, so DRIVE adds grit and a louder tail.
    - **MIX**.

    ### Background

    Jean-Marie Adrien, "The Missing Link: Modal Synthesis", in *Representations of Musical Signals* (MIT Press, 1991). The [Modal](manual:depth-engine-modal) engine works the same way.
    """#)
}
