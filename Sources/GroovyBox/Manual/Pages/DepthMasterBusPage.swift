extension ManualPage {
    static let depthMasterBus = ManualPage(id: "depth-master-bus", part: .inDepth, title: "The master-bus chain", markdown: #"""
    # The master-bus chain

    How the master bus processes the mix, stage by stage, in the order the signal passes through them.

    The six tracks are added together and the sum runs through one fixed chain:

    ```
    FILTER, CRUSH, STUTTER -> COMP -> TAPE -> SAT -> VALVE -> BUS -> LIM -> final clip
    ```

    The master **FILTER** works like a track's, see [Filter models](manual:depth-filters); CRUSH and STUTTER work as on a track. The order after them follows a studio's signal flow and cannot be changed. The compressor comes first, so it reacts to the mix itself, not to distortion added later. The four analog stages then add colour, each one feeding the next as hardware in series would. The limiter comes last, so nothing after it can push the level back over its ceiling; only the final clip follows, as a last safety net.

    The four analog stages start switched off. Switching a stage on starts it clean: its filters, envelopes and magnetic memory are cleared, so nothing left from a loud passage before it was switched off bleeds back in. Each analog stage blends its result with its input through its own **MIX**: `out = dry * (1 - MIX) + wet * MIX`.

    Controls at a glance: [Master bus](manual:master-bus)

    ## Compressor {#depth-master-comp}

    The compressor evens out the level of the mix and glues it together. It turns the whole mix down whenever it gets louder than THRESH, both channels by the same amount so the stereo image stays put. On a drum bus this pulls the hits and the tails closer together, and a slow ATTACK lets the front of each hit through, which adds punch.

    ### How it works

    1. **Detector.** For every sample the compressor takes the louder of the left and right channels and follows it with an envelope that rises at the ATTACK speed and falls at the RELEASE speed.
    2. **Gain computer.** Above THRESH, the level is turned down by a fixed share of the excess, shown below. The knee is hard: below THRESH nothing happens at all.
    3. **Makeup.** MAKEUP turns the compressed signal back up.
    4. **Parallel mix.** MIX blends the compressed signal with an untouched copy of the mix taken before the compressor: `out = dry * (1 - MIX) + compressed * MIX`. This is parallel, or New York, compression: below 100 percent the dry copy keeps the hits' attack while the compressed copy fills in the body.

    ```
    reduction (dB) = (level - THRESH) * (1 - 1 / RATIO)
    ```

    At RATIO 4 a peak 8 dB over the threshold is turned down by 6 dB, so it comes out 2 dB over.

    **Auto release.** With RELEASE at 0, a second, slower envelope runs beside the first. It rises 30 times slower than ATTACK and falls over `200 ms * RATIO / 4`; the compressor follows whichever of the two is higher. A single hit lets go after about 50 ms, but a dense passage charges the slow envelope and holds the compression longer, as program-dependent compressors do.

    ### What the knobs do

    - **THRESH** (-40 to 0 dB, default -12) and **RATIO** (1:1 to 20:1, default 4:1): when and how hard.
    - **ATTACK** (0.1 to 30 ms, default 3): the envelope's rise time. Below about 1 ms the compressor catches the hits themselves; slower settings let their front through.
    - **RELEASE** (0 to 1200 ms): the fall time, or automatic at 0, the default.
    - **MAKEUP** (0 to 20 dB) and **MIX** (default 100 percent).
    - The **GR** meter shows the largest reduction in each audio block.

    ### Background

    Solid State Logic's 4000-series consoles, around 1980, put a stereo compressor across the mix bus; its gentle ratios, auto release and "glue" made bus compression a standard part of mixing.

    ## Tape {#depth-master-tape}

    The sound of recording to tape: soft saturation, a low-end bump, slight pitch wobble and hiss. TAPE models the three things a tape machine does to sound: magnetic saturation, the playback head's bump in the low end and the transport's speed wobble, plus the hiss of the tape itself.

    ### How it works

    1. **Hysteresis.** After a 20 Hz high-pass, the mix times DRIVE becomes the magnetising field. The tape's magnetisation follows an S-shaped curve set by SAT A, but it lags behind the field, by an amount set by SAT K, and depends on whether the field is rising or falling. This memory, hysteresis, is what sets tape apart from a plain waveshaper: rises and falls saturate differently.
    2. **Head bump.** A bell boost of HEAD dB, with a Q of 1, at 60, 120 or 240 Hz for 7.5, 15 and 30 inches per second.
    3. **Wow and flutter.** The signal is read from a short memory whose read point moves. Wow is one slow sine (1, 0.6 or 0.4 Hz by SPEED); flutter is three faster sines at incommensurate rates, from 10 to 15 Hz upwards, plus a little random scrape jitter. Flutter grows up to double on loud hits, as a real transport slows under a sudden load. Faster speeds wobble less: 70 percent of the depth at 15 ips, half at 30 ips.
    4. **Hiss.** Pink noise at the NOISE level.
    5. **Output.** A 30 Hz high-pass, a fixed makeup gain set for typical drum mixes, and a clamp at plus and minus 0.98.

    The dry signal is delayed by the same 255 samples (about 5.8 ms) as the tape path, so with MIX below 100 percent the blend lines up and does not comb. TAPE bypass is not delayed.

    ### What the knobs do

    - **DRIVE** (0.5 to 4, default 1.5): how hard the tape is hit. The saturation is level-dependent: a loud kick loses more than quiet material.
    - **SPEED** (menu: 7.5, 15, 30): moves the head bump and the wobble rates.
    - **SAT A** (0.1 to 2) is the width of the S curve: low values saturate early and hard, high values late and soft. **SAT K** (0.1 to 5) is the width of the hysteresis loop, how stubborn the tape is.
    - **HEAD** (0 to 8 dB, default 3).
    - **WOW** (0 to 0.02) and **FLUT** (0 to 0.01) are peak speed deviations before the speed scaling: 0.003, the WOW default, is 0.3 percent.
    - **NOISE** (0 to 0.05) and **MIX** (default 85 percent).

    ### Background

    D. C. Jiles and D. L. Atherton, "Theory of Ferromagnetic Hysteresis", *Journal of Magnetism and Magnetic Materials*, 1986. Its use for tape is described in Jatin Chowdhury, "Real-time Physical Modelling for Analog Tape Machines", DAFx 2019.

    ## Transformer (SAT) {#depth-master-sat}

    A transformer, as found in the inputs and outputs of studio gear: thickness and warmth in the lows. A transformer's iron core saturates on magnetic flux, and flux is the running sum of the voltage over time. A low note swings in one direction for longer than a high note, so it builds up more flux at the same level: the core saturates on the bass first and leaves the highs clean.

    ### How it works

    1. **High-pass.** The mix times DRIVE passes the HP high-pass.
    2. **Flux.** The signal is summed over time into flux. For a sine, flux is `level / (2 * pi * frequency)`, so 50 Hz builds up ten times the flux of 500 Hz.
    3. **Core.** The flux passes a soft, symmetric saturation curve, which adds odd harmonics, plus an even term set by HARM that adds a second harmonic. The flux slowly leaks away at the LEAK rate.
    4. **Back to voltage.** The flux's change from sample to sample is the output, undoing step 2 for anything the core did not touch.
    5. **Sheen.** A band-pass at the core's own resonance, 6 kHz wide, adds RESO's shimmer, faded in only on loud passages.
    6. **Level.** The output is divided by DRIVE, so DRIVE changes how much the core saturates, not how loud the stage is.

    ### What the knobs do

    - **DRIVE** (0.5 to 4, default 1.8) and **AMOUNT** (0 to 1, default 0.4): how hard the core is pushed and how strongly it bends.
    - **CORE** picks the iron: **Neve** (saturation x1, resonance 9 kHz, strong second harmonic), **API** (x0.7, 12 kHz, cleaner), **Vintage** (x1.4, 7 kHz, the most colour), **Custom** (x1, 10 kHz, neutral).
    - **HP** (10 to 120 Hz, default 30).
    - **RESO** (0 to 0.3) and **HARM** (0 to 1): sheen and second harmonic.
    - **LEAK** (0 to 0.05) makes the flux forget, a gentle high-pass on what reaches the output: about 7 Hz at the default, 0.001, and 360 Hz at 0.05, which thins the bass.
    - **MIX** (default 70 percent).

    ### Background

    Faraday's law of induction ties a core's flux to the integral of the voltage across its winding, which is why transformers, from the input stages of Neve and API consoles to the output of a bus, colour the low end first.

    ## Valve {#depth-master-valve}

    A valve amplifier: rich harmonics and a soft, sagging response when pushed. VALVE models a push-pull pair of triodes, 12AX7 by default: two valves, each amplifying one direction of the waveform, both always conducting.

    ### How it works

    1. **Coupling.** A 20 Hz high-pass, the input capacitor.
    2. **Triode curve.** A triode's current grows with the 3/2 power of its voltage. The two halves are biased at slightly different points, as a real pair never matches perfectly, which adds a second harmonic to the curve's odd ones (the formula is below). The curve is scaled so quiet signals pass at the same level whatever DRIVE and BIAS are, and it runs at four times the sample rate, so its harmonics do not fold back as aliases. A soft `tanh` stage follows, so loud passages compress rather than grow.
    3. **Sag.** A follower watches the output; its level, rising at SAG ATK and falling at SAG REL, turns the stage down by `1 / (1 + 3 * SAG^2 * level)`. Like a power supply drooping under load, it swells on attack and then settles.
    4. **Even and output.** EVEN adds `EVEN * out^2`, a pure second harmonic; a 30 Hz high-pass removes the offset it makes; OUT sets the level, and a clamp at plus and minus 0.98 catches the rest.
    5. **Mix.** The dry signal is delayed by 31 samples to line up with the oversampled path, so MIX blends without comb filtering.

    The curve, with `v` the input times DRIVE:

    ```
    out = (v + qp)^1.5 - (qn - v)^1.5, minus its value at silence
    qp = q * (1 + m),  qn = q * (1 - m),  q = 2^((BIAS - 0.5) * 5)
    ```

    `m` is the mismatch of the valve pair, set by TUBE: 0.45 for 12AX7, 0.30 for 12AU7, 0.35 for EF86, 0.55 for 6SL7 and 0.20 for Custom.

    When `v` swings past `-qp` or `qn`, one half cuts off and the curve flattens.

    ### What the knobs do

    - **DRIVE** (0.5 to 6, default 2): how far into the curve the signal swings.
    - **TUBE** (menu, default 12AX7) picks the valve pair, which sets the gain and the matching: **12AX7** (gain 100, the studio standard, clear second harmonic), **12AU7** (gain 20, open and cleanest), **EF86** (gain 200, sensitive, saturates first), **6SL7** (gain 70, loosest matching, the most second harmonic) and **Custom** (gain 100 with tight matching). The choice is saved with the pattern.
    - **BIAS** (0.3 to 0.8, default 0.5) sets the operating point `q`, from 0.5 to 2.83. Lower BIAS reaches cutoff sooner and saturates more.
    - **SAG** (0 to 1, default 0.3), **SAG ATK** (1 to 50 ms, default 10) and **SAG REL** (50 to 1000 ms, default 250).
    - **EVEN** (0 to 1, default 0).
    - **OUT** (0.1 to 2, default 0.7). At 0.7 the stage is level with its input.
    - **MIX** (default 60 percent).

    ### Background

    The 3/2 power law of the vacuum diode was derived by Clement D. Child, 1911, and Irving Langmuir, 1913; triode transfer curves follow it closely, and their gentle, second-harmonic-rich bend is the sound of valve gear.

    ## Console bus (BUS) {#depth-master-console}

    The summing bus of an analog mixing console: subtle glue, density and air. A mix through a large console passes dozens of channel strips and a summing amplifier. Each adds a little that is inaudible on its own; together they give the "analog glue". BUS models the sum of them, scaled by how many channels you imagine, CH.

    ### How it works

    1. **Slew.** Capacitor-coupled stages cannot move instantly. The signal may change by at most a set amount per sample: `0.009 / (1 - SLEW) * 32 / CH` of full scale, reached through a soft knee from 60 percent of it. Smaller steps pass untouched, so only the sharpest transients are rounded.
    2. **Density.** The stage's own output, low-passed at 120 Hz, is fed back into its input at `DENS * 10 * CH / 32`, which thickens the low end: at full DENS and 32 channels, about +1.4 dB at 60 Hz.
    3. **Summing amplifier.** A `tanh` curve, its gain set by DRIVE and offset by ASYM, then scaled so quiet signals keep their level. The offset makes the curve lopsided, which adds a second harmonic that grows with level and vanishes on quiet passages.
    4. **Air.** A high shelf of AIR DB from AIR FQ upwards.
    5. **Output.** A soft guard against extreme peaks and a 5 Hz high-pass that removes the offset ASYM leaves.

    ### What the knobs do

    - **SLEW** (0.85 to 1, default 0.97). At 0.97 a sample may move 0.3 of full scale, which only hot high frequencies reach; at 0.85, 0.06, which audibly softens the top. At 1 the stage is off.
    - **CH** (8 to 64, default 32) scales SLEW and DENS together.
    - **DRIVE** (1 to 1.3, default 1.06): from about 1 percent distortion at 1 to about 4 percent at 1.3, measured on a loud test tone.
    - **ASYM** (0 to 0.3, default 0.08) and **DENS** (0 to 0.02, default 0.005).
    - **AIR FQ** (8 to 20 kHz, default 14) and **AIR DB** (-3 to +6 dB, default +1.5).
    - **MIX** (default 100 percent).

    ## Limiter {#depth-master-limiter}

    The limiter stops the mix from going over a ceiling. It is always on, even with DYNAMICS switched off, because it is the chain's safety ceiling. A limiter is a compressor with an infinite ratio and a very fast attack: whatever is pushed into it, the output stays at or below CEILING.

    ### How it works

    1. **Drive.** The mix is turned up by DRIVE.
    2. **Detector.** The louder of the two channels is followed with a 0.1 ms attack and a 50 ms release.
    3. **Gain.** Below the ceiling nothing happens; above it the level is pulled down to the ceiling exactly. A 3 dB soft knee around the ceiling eases the change.
    4. **Brickwall.** The envelope takes a sample or a few to catch the very first edge of a hit, so a final clamp at the ceiling cuts those few samples. They last well under a millisecond and are not heard as distortion.

    CEILING and DRIVE glide to new values over about 5 ms, so turning them never clicks.

    ### What the knobs do

    - **DRIVE** (0 to 12 dB, default 0): more drive means more limiting and a louder, denser mix; the GR meter shows how much.
    - **CEILING** (-3 to 0 dB): the most the limiter lets out. A new pattern starts at the safety-clip ceiling from [Preferences](manual:preferences), -0.3 dB unless you changed it. At 0 dB, the smoothing in a converter can still produce peaks a few tenths of a dB over between samples, which is why a slightly lower ceiling is safer.

    ## The final clip

    After the limiter, a final clipper keeps the output from going over full scale. Every sample passes a soft saturation curve:

    ```
    out = 0.98 * tanh(x)
    ```

    Quiet signals pass almost unchanged, 0.98 times, about -0.2 dB. Louder ones bend more and more, so the output never reaches full scale: at most 0.98, about -0.2 dB. The curve works on every level, not only on overs, so a mix at the limiter's ceiling is softened too: a peak at the default ceiling of -0.3 dB leaves the clip at about 0.73, about -2.7 dB. The clip runs in exports too, so a file sounds the same as playback.
    """#)
}
