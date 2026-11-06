extension ManualPage {
    static let depthFilters = ManualPage(id: "depth-filters", part: .inDepth, title: "Filter models", markdown: #"""
    # Filter models

    How the three filter models differ, and what each one does to the sound. The same filter is on every track and on the master bus.

    A filter boosts or cuts frequencies around a cutoff. Every model reads the same five controls, but builds its response from a different circuit, so the same settings sound different on each:

    - **FREQ** (20 Hz to 20 kHz) is the cutoff. The knob is exponential, so each turn of the same size moves the cutoff by the same musical interval. The filter stops at about 19.8 kHz, just under half the sample rate.
    - **RES** (0.5 to 20) feeds the filter's output back into itself, raising a peak at FREQ. On every model the top of the range self-oscillates: the filter rings on its own, a sine-like tone at FREQ, even with no input.
    - **DRIVE** (0 to 1) pushes the sound into a saturator in front of the filter, shared by all three models. It is a soft curve with a slight lean to one side, so it adds even and odd harmonics. Its gain runs from 1 to 32 times, and its level is trimmed so a full-scale hit keeps its peak: DRIVE changes the character, not the volume. At 0 it is close to clean.
    - **SLOPE** is how steeply the filter cuts beyond FREQ: 12 dB per octave (two poles) or 24 dB per octave (four poles).
    - **TYPE**: **LP** keeps what is below FREQ, **HP** what is above, **BP** a band around it, and **NOTCH** removes a narrow band at FREQ.

    The drive stage, and with it every model, runs at twice the sample rate, which keeps the distortion of the saturators from folding back as harsh, unrelated tones. A trace of noise at -120 dBFS enters before the filter, so a self-oscillating filter starts ringing even from silence.

    **Why sweeps do not crackle.** FREQ, RES, DRIVE and BASS glide from their old value to the new one across every audio block, and the filter recomputes its coefficients on every sample, FREQ along an exponential curve. A fast knob turn or an LFO on FREQ is a smooth glide, without the zipper noise of a filter that jumps once per block.

    **Why switching does not click.** A change of MODEL, VOICE, SLOPE or TYPE crossfades over 192 samples, about 4 ms, with a smooth S-shaped curve. During the fade the old filter keeps running and fades out under the new one, and a second change during a fade starts from wherever the mix is, without a jump. Above RES 10 the incoming filter is started with part of the outgoing filter's ring, all of it from RES 16.5, so a filter that is singing keeps singing across the switch. A SLOPE or TYPE change within the ladder, CLIP or DIODE never restarts it: one running filter provides every slope and type.

    FREQ, RES, DRIVE and BASS can be moved by an LFO; MODEL, SLOPE, TYPE and VOICE cannot.

    Controls at a glance: [Track FX](manual:fx)

    ## SVF {#depth-filter-svf}

    The default model: clean and precise. A state-variable filter computes the low-pass, band-pass and high-pass outputs of one resonant circuit at the same time, so every TYPE comes from the same two integrators and they track each other exactly.

    ### How it works

    1. **Two integrators in a loop.** The input, minus the band-pass output scaled by the damping, minus the low-pass output, gives the high-pass. Integrating it gives the band-pass, and integrating that gives the low-pass.
    2. **Damping.** RES sets how little the band-pass is fed back: less damping, a taller peak. Up to RES 10, RES is the filter's Q, so the gain at FREQ equals RES (a RES of 4 is a peak of about 12 dB).
    3. **Self-oscillation.** From RES 10 to 20 the damping keeps falling, past zero to slightly negative, so the loop gains energy and rings on its own.
    4. **Level-dependent damping.** The damping rises with the level in the loop. Quiet signals see the textbook filter; loud resonance is compressed, and the self-oscillation settles at a steady level, about -12 dBFS at RES 20, instead of growing without limit. It also rounds the ring with odd harmonics.
    5. **Outputs.** LP, HP and BP are taken from the loop. BP is scaled so its peak stays at 0 dB at every RES; NOTCH is the low-pass plus the high-pass.

    The damping, from the RES knob:

    ```
    RES 0.5 to 10:  damping = 1 / (2 * RES)
    RES 10 to 20:   damping = 0.05 - 0.006 * (RES - 10)
    ```

    At RES 20 that is -0.01, just below zero.

    ### What the knobs do

    - **FREQ** and **RES** act as above. RES 0.707 is the flattest response with no peak; the default, 2, adds a gentle bump.
    - **DRIVE** saturates before the filter. With high RES, loud material compresses the peak, so DRIVE and RES trade off against each other.
    - **SLOPE 24** runs two state-variable filters in series: first a plain one with no peak (Q 0.707), then the resonant one. Its Q is raised by the square root of 2 up to RES 10, so the pair has the same gain at FREQ as SLOPE 12 and RES feels the same on both. Because the resonant stage comes last, nothing filters its ring: SVF 24 self-oscillates at the same level and pitch as SVF 12.
    - **TYPE** picks an output of the loop, as above.

    ### Background

    Hal Chamberlin described the digital state-variable filter in *Musical Applications of Microprocessors* (1980). Polytope uses the trapezoidal form, which solves the loop in each sample without the one-sample delay of Chamberlin's version, so it stays in tune and stable right up to the top of the range: Andrew Simper, "Linear Trapezoidal Integrated SVF" (Cytomic technical paper, 2013), and Vadim Zavalishin, *The Art of VA Filter Design* (2012, revised 2020).

    ## LADDER {#depth-filter-ladder}

    A warm transistor ladder in the style of classic analog synths, with a round, singing resonance. Four simple low-pass stages are chained, and the output of the last is fed back, inverted, to the input. At FREQ the four stages together turn the phase half a cycle, so there the inverted feedback adds up instead of cancelling, and a peak forms.

    ### How it works

    1. **Input.** The drive stage's output, with the BASS shelf (below), minus the feedback, enters the first stage.
    2. **Four stages.** Each stage is a one-pole low-pass, -6 dB per octave, at FREQ. Each saturates, both at its input and, more gently, at its output. The output part moves the stages' poles with level, so a loud hit briefly lowers the cutoff and the resonance: the ladder closes a little when struck, which gives its creamy, rounded attack.
    3. **Feedback.** The fourth stage's output, times the feedback amount `k`, is subtracted from the input. The saturation at the input bounds the loop, so the self-oscillation stays at a steady level.
    4. **Taps.** Every TYPE and SLOPE is a mix of the stage outputs, as below, then a fixed +1.6 dB output gain and an 8 Hz high-pass that removes DC.

    RES sets `k`. It reaches 4, the point where the ladder sustains itself, at RES 16.5, and 5 at RES 20. Below 16.5, `k` is chosen so the peak above the passband grows evenly in decibels: about -3, 7, 12 and 23 dB at RES 0.5, 5, 10 and 15. Above 16.5 it rises steeply at first, so the ladder sings clearly from RES 17. The types, with `u` the first stage's input and `p1` to `p4` the four stage outputs:

    ```
    LP 24 = p4                      LP 12 = p2
    BP 24 = p2 - 2*p3 + p4          BP 12 = p1 - p2
    HP 24 = u - 4*p1 + 6*p2 - 4*p3 + p4
    HP 12 = u - 2*p1 + p2
    ```

    NOTCH is a similar mix of all five, shaped to match the SVF notch.

    ### What the knobs do

    - **RES** above 15 also **breathes**: a follower on the incoming sound (5 ms attack, 300 ms release) lowers the feedback by up to 15 percent at RES 20, so each hit ducks the ring and it swells back over the beat, as a real ladder's loop gain sags under load.
    - **DRIVE** also lowers the stages' headroom, from 1.2 at DRIVE 0 to 0.8 at DRIVE 1, so the ladder itself saturates harder.
    - **BASS** (0 to 1, default 1). The feedback also cancels part of the low end, so more resonance means less bass. BASS adds a low shelf at half of FREQ to the loop input. At 1 the low end stays full at every RES; at 0 it thins as on the vintage circuit, by about 8 dB near the top of the range. BASS acts on LP and on the low side of NOTCH; HP and BP have no low end to keep.
    - **SLOPE** and **TYPE** pick taps of the same running ladder, so changing them never restarts the ring.

    Two smaller touches add warmth. The four stage outputs are slightly lopsided, alternately up and down, which adds a little second harmonic to the passband and the ring. And the ring's pitch sags a few cents as the stages warm under it: a ring that blooms after a hit starts slightly sharp and settles over about a second. Like real parts, each track's ladder, and the master's, has its own small, fixed mismatch between its stages, slightly different left and right, so two tracks on the same settings never sound quite identical. The mismatch also keeps NOTCH from cancelling quite as deeply as a perfect circuit would.

    ### Background

    Robert Moog presented his transistor ladder at the Audio Engineering Society convention in 1965 and patented it (US patent 3,475,623, granted 1969); it became the filter of the Minimoog. The digital model with saturation at every stage follows Antti Huovilainen, "Non-linear Digital Implementation of the Moog Ladder Filter", DAFx 2004.

    ## SCREAM {#depth-filter-scream}

    A rough and aggressive filter: its resonance clips and screams. SCREAM has two voices, picked with **VOICE**. Both put a hard-edged saturator inside the resonance, so as RES rises the peak does not just get louder, it distorts, with a rasp the ladder does not have.

    ### CLIP

    CLIP follows the Sallen-Key filter of the Korg MS-20, natively 12 dB per octave. Two one-pole low-pass stages are chained. The output is amplified by the feedback amount, passed through a diode clipper and a one-pole high-pass, and fed back into the second stage.

    1. **Forward saturator.** Before the filter a soft clipper with uneven knees (+1.5 and -2.5) distorts the whole signal a little, with even and odd harmonics.
    2. **Resonance.** The feedback through the high-pass makes the peak at FREQ. A quarter of the feedback skips the clipper and the high-pass and is subtracted directly; it lowers the passband as RES rises, which thins the bass.
    3. **Clipper.** The diode clipper in the feedback has uneven knees too, +1.25 and -1.9, so it clips the two halves of the wave differently. That gives the scream its strong second harmonic. The clipper changes only the damping, not the frequency, so the scream stays in tune while it clips.
    4. **Taps.** LP is the output, and HP, BP and NOTCH are mixes of the two stages and the input. **SLOPE 24** passes each type through a second, clean two-pole filter at FREQ with no peak, which filters the scream's harmonics.

    The clipper's knees open as FREQ nears the top of the audio band, which keeps a high scream from folding back as harsh tones. **BASS** on CLIP raises the LP input by exactly what that direct feedback takes away.

    ### DIODE

    DIODE is a four-stage diode ladder, natively 24 dB per octave. Unlike the transistor ladder, its stages are not buffered: each feeds the next and is loaded by it, so the poles pull on each other, the slope near FREQ is gentler and the sound looser and squelchier. The coupled stages respond as:

    ```
    L(s) = s^4 + 7*s^3 + 15*s^2 + 10*s + 1
    ```

    With feedback `k` the loop self-oscillates when `k` reaches the size of `L` at its resonance, `901 / 49`, about 18.4.

    1. **Three saturators.** One on the input overdrives the passband even at low RES. The stages' diodes saturate, which would detune the scream; a pitch trim keeps it in tune. One on the loop's input bounds the scream.
    2. **BASS** is the ladder's low shelf, here at a quarter of FREQ.
    3. **Taps.** LP 24 is the last stage. The other types and the 12 dB slopes are other mixes of the same stages. Near the top of RES, HP and NOTCH keep little of their passband: mostly the scream is left.
    4. **Top of RES.** From RES 17, a compressor and a clipper fade in on the output, fully in at RES 20. The compressor listens to the incoming sound, not the scream (threshold -12 dBFS, ratio 10:1, 6 dB soft knee, attack 1 ms, release 180 ms, +3 dB make-up), so every drum hit ducks the scream and it swells back between hits: a pumping scream. The clipper after it (knees 0.6 and 0.9) adds distortion.

    ### What the knobs do

    - **VOICE** picks CLIP or DIODE. Picking one jumps SLOPE to its native slope, 12 for CLIP, 24 for DIODE.
    - **RES** has its own curve per voice, chosen like the ladder's so the peak grows evenly in decibels, reaching self-oscillation at RES 16.5. Both voices sing from about RES 17, louder than the ladder: around -7 dBFS for CLIP 12 and -9 dBFS for DIODE at RES 20.
    - **BASS** (0 to 1): at 1 the low end stays full; at 0 it thins, by a few dB on CLIP and about 8 dB on DIODE near the top of RES.

    SCREAM has no ceiling of its own. A hot SCREAM track can go over full scale before the master bus, where the limiter catches it.

    ### Background

    R. P. Sallen and E. L. Key, "A Practical Method of Designing RC Active Filters", *IRE Transactions on Circuit Theory*, 1955. The Korg MS-20 (1978) used a Sallen-Key filter with diodes in its feedback, the source of its famous scream. Diode ladders are found in the EMS VCS3 and Synthi (from 1969), whose coupled stages DIODE follows, and in the Roland TB-303 (1981).
    """#)
}
