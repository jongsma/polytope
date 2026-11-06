extension ManualPage {
    static let depthModulation = ManualPage(id: "depth-modulation", part: .inDepth, title: "Modulation", markdown: #"""
    # Modulation

    How the LFOs and the envelopes move a knob in time, and why each one is fast enough for what it does.

    Controls at a glance: [LFO routing](manual:lfo-routing)

    ## LFO timing

    Polytope renders sound in audio blocks of a few hundred samples; at 512 samples a block lasts about 12 ms at 44.1 kHz. An LFO is computed once per block: its value at the end of the block, at the tempo and position the block ends on. Each knob it drives then glides from the previous block's value to the new one across the block, sample by sample, so the movement is smooth and has no steps. Knobs that pick a whole number or a note value (crush RATE and BITS, stutter LEN, a delay's TIME with SYNC on, the PITCH delay's SHIFT and the GRAIN reverb's PITCH) take the new value once per block instead, since they have no values in between.

    That is fast enough for an LFO, which repeats over a beat or more. Even at its top rate of 20 Hz a cycle spans four blocks. A synced LFO counts its position from the sequencer's own step clock, so it never drifts against the beat.

    ## Envelope timing

    An envelope has to be much faster: a drum's filter sweep or pitch drop can be over in 10 ms, less than one block. So an envelope is computed for every sample, starting on the exact sample of its trigger hit, the groove's swing included, even when that hit falls in a later block than its step.

    Knobs follow the envelope in short pieces of at most 32 samples, under a millisecond. A new piece also starts on the sample of every envelope trigger, so a hit's attack is never smeared into the piece before it. Each piece takes the envelope's level at its last sample, and the knob glides to it across the piece, so the movement is smooth and lags the envelope by less than a millisecond. While no envelope driving a sound or a filter is above zero, that sound or filter runs exactly as it does without envelopes.

    Sound knobs and the track filter follow these pieces. The other FX (crush, stutter, delay and reverb) and the Mixer's level, pan and pan spread take one value per block: the highest level the envelope reached in it, so a short hit is never missed. When an LFO and an envelope drive the same knob, their amounts add.

    ## The envelope's shape

    Each hit starts the envelope over. It runs in stages:

    1. **Attack.** From the level the envelope is at to the peak, in ATTACK. With CURVE at 0 the rise is a straight line. At FAST it is a parabola that rises quickly and flattens out at the top; at SLOW the mirror image, starting gently and rising late. Values between blend the two, and every setting rises steadily and lands on the peak exactly at the end of the attack.
    2. **Decay.** From the peak toward the sustain level along an exponential curve, the shape of a natural decay. After DECAY it is within a thousandth of the distance and snaps to the sustain level.
    3. **Sustain.** The level holds.
    4. **Release.** GATE steps after the hit, the envelope falls from wherever it is to 0 along the same kind of curve, and reaches 0 after RELEASE. If GATE ends during the attack or the decay, the release starts from that level.

    The peak is the hit's velocity: 127 is the full amount, 64 about half. A retrigger starts the new attack from the current level rather than from 0, so a fast run of hits never clicks, and two hits of different strength move smoothly from one peak to the next.

    ### GATE and the tempo

    GATE is measured in steps at the tempo the hit plays at, and counted from the hit's own sample. A change of tempo applies from the next hit; an envelope already running keeps its length. All the settings of an envelope (ATTACK, DECAY, SUSTAIN, RELEASE, CURVE and GATE) are taken at the hit, so turning a knob is heard from the next hit, never halfway through one.

    ### A knob read once per hit

    A few Sound knobs are read only when a hit starts, such as an excite time. They take the envelope's level on the hit's first sample, after any envelope that hit starts. With ATTACK at 0 that is the full peak, so a track can modulate its own excite; with a longer attack it is close to 0.

    ## The halo

    A knob's halo shows the live movement of its LFOs and envelopes. The screen redraws about 30 times a second, more slowly than a short envelope moves, so for the halo each envelope holds its highest level for a thirtieth of a second before it may fall. A 5 ms hit still lights the halo for a frame, and the halo never shows a level the sound did not reach.

    In an export, envelopes run exactly as in playback. A RING OUT export starts each filter an envelope moves on the envelope's first level, so the first hit has no sweep up from the knob's own value.
    """#)
}
