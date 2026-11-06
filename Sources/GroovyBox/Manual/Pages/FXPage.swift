extension ManualPage {
    static let fx = ManualPage(id: "fx", part: .using, title: "Track FX", markdown: #"""
    # Track FX

    The **FX** tab holds the effects of the selected track. Every track has its own chain of five effects, always in this order: **FILTER**, **CRUSH**, **STUTTER**, **DELAY** and **REVERB**. They all start off.

    Each effect has a pill-shaped button with its name. Click it to switch the effect on; its controls then appear under it. Click it again to switch the effect off. Effect settings are saved with the pattern, and a saved sound carries the track's effects too (see [Sound](manual:sound)).

    If the row of effects is wider than the panel, move the pointer to its left or right edge and click the arrow that appears to see the rest.

    ## TRACK and MASTER

    The two buttons at the left of the FX tab choose what the tab edits:

    - **TRACK** shows the selected track's effects, in the track's colour.
    - **MASTER** shows the master bus: a filter, crush and stutter for the whole mix, followed by the dynamics and the analog stages. See [Master bus](manual:master-bus).

    With MASTER showing, the editor's "?" button opens the Master bus chapter.

    ## BYPASS

    **BYPASS**, under TRACK and MASTER, switches effects off without changing their settings, so you can compare the sound with and without them. A bypassed delay or reverb stops taking in new sound, but the echoes and tail already in it ring out. It acts on what the tab is showing:

    - In TRACK view it bypasses every effect of the selected track: filter, crush, stutter, delay and reverb.
    - In MASTER view it bypasses the master FILTER, CRUSH and STUTTER. The dynamics and the analog stages keep working.

    A bypassed set of effects is marked with red diagonal stripes and a small red balloon: a "no entry" sign for a track, an **M** for the master. The track's name in the grid and its strip in the Mixer get the same marks, and the MASTER button carries the M balloon whenever the master is bypassed. The controls stay usable while bypassed; your changes are kept and are heard once you click BYPASS again.

    Bypass is for listening only. It is not saved with the pattern: opening a pattern, starting a new one or restoring the last session at launch clears it. Loading a sound or using undo keeps it.

    ## FILTER

    Shapes the tone of the track by cutting or boosting part of its frequency range.

    - **FREQ**: the cutoff frequency, in Hz.
    - **RES**: resonance, a peak at the cutoff. At the top of its range the filter rings on its own.
    - **DRIVE**: pushes the sound harder into the filter, for grit and saturation.
    - **MODEL**: the filter's character. **SVF**, the default, is clean and precise. **LADDER** is a warm transistor ladder in the style of classic analog synths, with a round, singing resonance. **SCREAM** is rough and aggressive: its resonance clips and screams.
    - **SLOPE**: how steeply the filter cuts, 12 or 24 dB per octave. Choosing LADDER or DIODE sets it to 24, CLIP to 12; you can change it afterwards.
    - **TYPE**: **LP** (low-pass) keeps the lows, **HP** (high-pass) the highs, **BP** (band-pass) a band around the cutoff, and **NOTCH** cuts a narrow band.
    - **BASS** (LADDER and SCREAM only): at 1 the low end stays full when you turn up the resonance; at 0 it thins out, as on the vintage circuits.
    - **VOICE** (SCREAM only): **CLIP** clips the resonance hard; **DIODE** is a diode ladder.

    Changes of model, slope and type crossfade, so you can switch them while the pattern plays.

    [How it works](manual:depth-filters)

    ## CRUSH

    A bit crusher for lo-fi and digital grit.

    - **RATE**: lowers the sample rate. At 1 there is no reduction; turning it up holds each sample longer, down to about 1 kHz at 44. Higher settings add metallic, aliased tones.
    - **BITS**: the bit depth, from 16 bits down to 1. Fewer bits add noise and distortion.

    ## STUTTER

    Records a slice of the track and plays it back once straight after, then records the next slice, so every slice is heard twice, for a doubled, stuttering feel. **LEN** sets the slice length in steps, shown as a note value: one step is 1/16, four steps 1/4, and sixteen steps a whole bar, 1/1.

    ## DELAY

    Echoes of the track. Switch DELAY on, then choose a type from the menu next to its button. Switching DELAY off and straight back on, without leaving the FX tab, brings back the type you had; otherwise it comes back as EUCLID. **TIME**, **FDBK**, **FILTER**, **DRIVE** and **MIX** are shared by the types that have them, so switching type keeps their positions; only the type and the knobs that belong to one type differ.

    | Type | What it does |
    | --- | --- |
    | EUCLID | Echoes on a rhythmic grid: TAPS echoes spread as evenly as possible over STEPS slots, like a Euclidean rhythm |
    | BBD | A warm analog delay that darkens and wobbles, modelled on bucket-brigade chips; CHIP picks the chip |
    | BAND | Splits the sound into 2 to 4 frequency bands, each with its own delay time, so lows and highs echo at different moments |
    | PITCH | Each echo is shifted in pitch by SHIFT semitones, so repeats climb or fall; +7 or +12 gives a shimmer. FDBK goes up to 1.2: above 1 (the value turns pink) the shifted echoes keep stacking into an endless wash until you turn it down |
    | WGUIDE | A network of tuned resonators that rings when the track strikes it. FREQ is the pitch the ring settles on, at every IMPED, and moves the whole ring together; with Unison at a high IMPED an octave above it rings too. PRESET sets their tuning: Unison, Fifth, Metal or Custom. See [WGUIDE in depth](manual:depth-delay-wguide) |

    Every type has **MIX** (how much echo you hear) and a control for how long the echoes go on: **FDBK**, or on WGUIDE **DECAY**, a ring time in seconds. EUCLID, BBD and PITCH have a **SYNC** button next to their **TIME** knob: with SYNC on, TIME picks a note value that follows the tempo; with it off, TIME is in milliseconds.

    [How it works](manual:depth-delays)

    ## REVERB

    A sense of space around the track. Switch REVERB on, then choose a type from the menu next to its button. Switching REVERB off and straight back on, without leaving the FX tab, brings back the type you had; otherwise it comes back as FDN. Knobs with the same name share one value across types, so switching from FDN to PLATE keeps DECAY, DAMP and MIX where they were; only the type and the knobs that belong to one type differ (MODAL's TONE is its own, separate from SPRING's).

    | Type | What it does |
    | --- | --- |
    | FDN | A smooth, natural room or hall; set its SIZE, DECAY and PREDLY (the gap before the reverb starts) |
    | SPRING | The boingy reverb of guitar amps; TENS sets the spring's chirp, BOUNCE how the springs interact |
    | DIFF | A classic, slightly grainy studio reverb |
    | GRAIN | A cloud of short grains of the sound; PITCH transposes them, DENS sets how many overlap |
    | PLATE | The bright, dense reverb of a studio plate |
    | MODAL | Makes the sound ring like a struck object; MODES picks Bell, Bar, Plate, Cymbal or Custom |

    Every type has **MIX**, for how much reverb you hear, and **DECAY**, for how long it lasts. Where they appear, **DAMP** darkens the tail and **LOCUT** and **HICUT** trim its low and high end.

    [How it works](manual:depth-reverbs)

    ## Effects in the Mixer

    Each strip in the Mixer has five small buttons, **FLT**, **CRSH**, **STUT**, **DLY** and **RVB**, that switch the track's effects on and off without opening the FX tab. See [Mixer](manual:mixer).

    ## Moving effects with an LFO

    Most effect knobs on a track can be moved over time by an LFO. The menus, the SYNC buttons, the EUCLID delay's STEPS and TAPS, and the master bus cannot. See [LFO routing](manual:lfo-routing).
    """#)
}
