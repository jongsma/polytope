extension ManualPage {
    static let masterBus = ManualPage(id: "master-bus", part: .using, title: "Master bus", markdown: #"""
    # Master bus

    The master bus processes the whole mix after the six tracks are added together. Open it from the **FX** tab: click **MASTER** at the left of the tab. Click **TRACK** to go back to the selected track's effects.

    Everything on the master bus is saved with the pattern. The master's controls are drawn in the app's accent colour rather than a track colour.

    ## Signal flow

    The mix passes through the master bus in a fixed order:

    1. **FILTER**, **CRUSH** and **STUTTER**, the same three effects a track has.
    2. The compressor (**COMP**, in the DYNAMICS section).
    3. **TAPE**, a tape machine.
    4. **SAT**, a transformer.
    5. **VALVE**, a valve (tube) amplifier.
    6. **BUS**, a mixing console's summing bus.
    7. The limiter (**LIM**, in the DYNAMICS section).

    The order follows a real studio chain: the compressor tames the peaks first, the analog stages then add colour, and the limiter comes last as a safety ceiling. After the limiter, a final clipper (a tanh curve) keeps the output from going over full scale. It works at every level, not only on loud peaks, so it also turns the limited mix down: at the default ceiling of -0.3 dB, peaks come out near -2.7 dBFS.

    The four analog stages start switched off; their buttons read **TAPE OFF**, **SAT OFF**, **VALVE OFF** and **BUS OFF**. Click one to switch it on and show its knobs. If the row is wider than the panel, move the pointer to its edge and click the arrow that appears.

    [How it works](manual:depth-master-bus)

    ## FILTER, CRUSH and STUTTER

    These work exactly like the track effects of the same names (see [Track FX](manual:fx)), but on the whole mix. Use the master filter for sweeps and breakdowns across all tracks at once.

    **BYPASS**, in MASTER view, bypasses these three only; the dynamics and the analog stages keep working. The master's knobs cannot be moved by an LFO: while you assign an LFO, the FX tab switches back to TRACK view.

    ## DYNAMICS

    The **DYNAMICS** button switches the compressor on and off; it starts on. While it is off, the compressor's knobs and its GR meter are hidden; the limiter's knobs and meter stay, and the limiter keeps working and protecting the output.

    The compressor (**COMP**) evens out the level of the mix and glues it together:

    - **THRESH**: the level, in dB, above which it starts to turn the mix down.
    - **RATIO**: how hard it turns it down, from 1:1 (not at all) to 20:1.
    - **ATTACK**: how quickly it reacts, in milliseconds. Slower settings let the start of each hit through, for more punch.
    - **RELEASE**: how quickly it lets go, in milliseconds. At 0 it is automatic and follows the music.
    - **MAKEUP**: turns the result back up, in dB.
    - **MIX**: blends the compressed mix with the original. Below 100% you get parallel compression: dense but with the hits still punchy.

    The limiter (**LIM**) stops the mix from going over a ceiling:

    - **DRIVE**: pushes the mix into the limiter, in dB, for a louder result.
    - **CEILING**: the highest level the mix may reach, from -3 to 0 dB. A new session starts at the safety-clip ceiling set in [Preferences](manual:preferences).

    The two **GR** meters show how much the compressor and the limiter are turning the mix down right now. The lights fill from the top: the first in the accent colour for gentle reduction, then orange, then red for a lot.

    ## TAPE

    The sound of recording to tape: soft saturation, a low-end bump, slight pitch wobble and hiss.

    - **DRIVE**: how hard the tape is driven. More gives more saturation.
    - **SPEED**: the tape speed, 7.5, 15 or 30 inches per second.
    - **SAT A** and **SAT K**: the shape of the saturation, from soft to hard.
    - **HEAD**: the low-mid bump of the playback head, in dB.
    - **WOW** and **FLUT**: slow pitch drift and fast pitch flutter.
    - **NOISE**: tape hiss.
    - **MIX**: how much of the tape sound you hear.

    ## SAT

    A transformer, as found in the inputs and outputs of studio gear: thickness and warmth in the lows.

    - **DRIVE**: how hard the transformer is driven.
    - **CORE**: the character of the transformer: Neve, API, Vintage or Custom.
    - **AMOUNT**: how strongly it saturates.
    - **HP**: removes the lowest frequencies, in Hz, as real transformers do.
    - **RESO**: a little resonance of the transformer itself.
    - **HARM**: adds even harmonics, for warmth.
    - **LEAK**: thins the bass at high settings.
    - **MIX**: how much of the transformer sound you hear.

    ## VALVE

    A valve amplifier: rich harmonics and a soft, sagging response when pushed.

    - **DRIVE**: how hard the valve is driven.
    - **TUBE**: the valve type: 12AX7, 12AU7, EF86, 6SL7 or Custom. They differ in gain and in how well the pair is matched.
    - **BIAS**: the valve's operating point. Lower values saturate more.
    - **SAG**, **SAG ATK** and **SAG REL**: how much the amplifier's power supply sags under loud passages, and how fast it sags and recovers. Sag acts as a soft, musical compression.
    - **EVEN**: boosts the even harmonics.
    - **OUT**: the output level of the stage.
    - **MIX**: how much of the valve sound you hear.

    ## BUS

    The summing bus of an analog mixing console: subtle glue, density and air.

    - **SLEW**: softens the sharpest transients. At 1 it is transparent.
    - **CH**: how many console channels it imitates; more channels give more of the effect.
    - **DRIVE**: saturation of the summing stage.
    - **ASYM**: adds a second harmonic on loud passages.
    - **DENS**: thickens the low end.
    - **AIR FQ** and **AIR DB**: a high shelf for presence, its frequency in Hz and its gain in dB.
    - **MIX**: how much of the console sound you hear.
    """#)
}
