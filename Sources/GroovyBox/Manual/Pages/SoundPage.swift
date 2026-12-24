extension ManualPage {
    static let sound = ManualPage(id: "sound", part: .using, title: "Sound", markdown: #"""
    # Sound

    Every track makes its sound with a synthesis engine: a small synthesizer built for one kind of sound, such as a kick drum or a plucked string. Nothing is sampled. The SOUND tab shows the selected track's engine and its knobs.

    ## Choosing an engine

    The **ENGINE** menu, in the row under the editor's tabs, shows the track's engine. Open it to pick another. The menu has two sections: **Drums** for the percussion engines, and **Pitched** for the tonal engines that play notes from the [PITCH](manual:pitch) tab. Each entry has a short description. FM2 Op and FM4 Op sit together in the **FM** submenu under Pitched.

    Any track can run any engine. Switching engines keeps the track's pattern, but its knobs start again from the new engine's settings. Engine and knob changes are not in the undo history, so save a sound you like before you switch; see Saving and loading sounds, below.

    Each track starts with this engine:

    | Track | Engine |
    | --- | --- |
    | KICK | Pitch Sweep Drum |
    | SNARE | Dual Osc Noise |
    | HIHAT | Metallic Partials |
    | OPEN | Metallic Partials |
    | CLAP | Layered Transient |
    | BASS | Karplus Strong |

    You can choose another starting engine per track in [Preferences](manual:preferences); it applies to new sessions.

    ## Knobs

    The knobs are grouped by the part of the sound they shape. The group's name runs up the left side of its knobs, such as BODY or CLICK. On this page a knob is named group first: **BODY FREQ** is the FREQ knob in the BODY group. Where a group has a single knob of the same name, such as DRIVE, the name appears once.

    - **Drag** a knob up to raise it and down to lower it. The drag speed is a setting in Preferences.
    - **Double-click** a knob to set it to the middle of its range (LENGTH and VELOCITY on the TRACK tab reset to the default length and to 100). You can turn this off in Preferences.
    - **Arrow keys**: click a knob or press Tab to reach it; when it has keyboard focus, Up and Right raise it and Down and Left lower it. Hold Option for bigger steps, Shift for fine steps.
    - **Hover** over a knob for a short description, with its range where the engine gives one. Tooltips can be turned off in Preferences.

    The number under each knob, above its name, is its value. It carries its unit: Hz for frequencies, ms or s for times, % for levels and amounts, x for multipliers such as DRIVE, st for semitones; a count, such as the number of modes, is a plain number. A choice between a few options, such as a waveform, shows as a menu in place of a knob.

    When an engine has more knobs than fit, the row scrolls sideways: swipe on a trackpad, use a sideways scroll wheel, or hover over the row and click the arrow at its edge.

    The **LEVEL** knob at the far right is the track's volume, from 0 to 1.5. It is the same level as the track's level in [the mixer](manual:mixer).

    Most knobs can also be moved over time by an LFO; see [LFO routing](manual:lfo-routing). The menus, and a few knobs that set the layout of a hit (such as the number of clap layers), cannot.

    ## Tonal engines and TUNE

    Nine engines are tonal: Karplus Strong, Modal, FM2 Op, FM4 Op, Waveguide, VOSIM, Pulsar, Phase Dist and Scanned. They play a note on each step, which you set on the PITCH tab; the tab appears when the track runs one of them. See [Pitch](manual:pitch).

    Each tonal engine has a **TUNE** knob, from -12 to +12 semitones, shown as for example +7.0 st. TUNE moves all of the track's notes together. At 0.0 the track plays the notes on the PITCH tab exactly.

    The drum engines and Stochastic ignore notes. To change their pitch, use their frequency knobs.

    ## Mutate, Randomise and Back

    Three buttons right after the ENGINE menu change the sound at random:

    - **Mutate** (the wand) moves every knob a little, by up to a tenth of its travel, and now and then changes a menu. Use it to find variations of a sound you like.
    - **Randomise** (the dice) sets every knob and menu to a random value. Use it to explore an engine quickly.
    - **Back** (the clock arrow) returns to the sound from before the last Mutate or Randomise. It remembers up to 16 rolls per track. Switching the engine or loading a saved sound clears it.

    Both keep TUNE within 7 semitones of 0, and neither touches the engine, the LEVEL knob or the track's effects. Because sound changes are not in the undo history, Back is the way to step back.

    ## Saving and loading sounds

    The **SOUND** menu (it shows **Presets**) keeps a library of sounds you saved:

    - **Save Sound...** asks for a name and saves the track's engine, its knob settings and the track's effects. A name that is already in the library asks before replacing that sound.
    - Below it, saved sounds are listed in a submenu per engine. Pick one to load it onto the selected track: it replaces the track's engine, knobs and effects. The pattern and the mixer settings stay.
    - **Unavailable** lists saved sounds whose engine is not in this version of Polytope; they cannot be loaded.
    - **Show in Finder** opens the library folder, so you can back up or share sound files.

    To save the whole pattern with every track, see [Presets and sessions](manual:presets-sessions).

    ## Pitch Sweep Drum {#engine-pitchsweepdrum}

    An analog-style kick: a sine wave that drops in pitch, with a click on top and a sub tone underneath. Use it for kicks from short and punchy to long and booming, and for low toms with a higher BODY FREQ.

    - **BODY DECAY**: how long the body rings.
    - **BODY FREQ**: the pitch the body settles on, from 30 to 120 Hz.
    - **TONE FOLD**: wave folding, for a harder, more harmonic tone.
    - **CLICK DECAY**, **CLICK LEVEL**, **CLICK TONE**: the length, loudness and pitch of the click at the start of the hit.
    - **SUB LEVEL**: the level of the sub oscillator.
    - **PITCH DROP**: how far above BODY FREQ the sweep starts. Higher values give a stronger downward zap.
    - **PITCH TIME**: how quickly the pitch falls to BODY FREQ.
    - **DRIVE**: saturation, from clean to heavily distorted.
    - **ASYM**: lopsided distortion before the saturation, for a warmer, more analog edge.
    - **HP FREQ**: a high-pass filter that removes rumble below it.

    [How it works](manual:depth-engine-pitchsweepdrum)

    ## Dual Osc Noise {#engine-dualoscnoise}

    A snare drum: two tuned drum heads, a shell body and a burst of filtered noise for the snare wires. Use it for snares, from tight and dry to ringing.

    - **HEAD DECAY**: how long the heads sound.
    - **HEAD FREQ** and **HEAD FREQ2**: the pitch of the top and bottom head.
    - **HEAD RING**: from a tight, short hit (0) to a ringing, tonal head (1).
    - **HEAD WIRE**: how loud the wires are against the heads.
    - **BODY DECAY**, **BODY FREQ**, **BODY LEVEL**: the length, pitch and level of the shell's low thump.
    - **WIRE DECAY**: how long the wire rattle lasts.
    - **WIRE RING**: from plain noise (0) to a pitched wire ring (1).
    - **WIRE TONE**: the brightness of the wires.
    - **DRIVE**: saturation.
    - **FOLD AMT**: wave folding, for a grittier tone.
    - **COUPLING**: how much the two heads interact, for a more complex, less pure tone.

    [How it works](manual:depth-engine-dualoscnoise)

    ## Metallic Partials {#engine-metallicpartials}

    Hi-hats and cymbals from a set of metallic, out-of-tune partials mixed with noise. Both hi-hat tracks start with it; give OPEN a longer DECAY for an open hat.

    - **TONE PARTIALS** (menu): how many partials ring, from 3 to 10. More partials sound denser.
    - **DRIVE**: saturation.
    - **BASE FREQ**: the pitch of the lowest partial, from 1500 to 8000 Hz.
    - **DECAY**: the length of the hit, from a short tick to a long wash.
    - **INHARMONICITY**: how irregular the spacing between partials is. Higher sounds more clangy.
    - **NOISE COLOR**: the colour of the noise. Higher is darker: 0 is bright white noise, 1 a darker, softer noise.
    - **PLATE SHIMMER**: an extra plate resonance, for a shimmering cymbal tone.

    [How it works](manual:depth-engine-metallicpartials)

    ## Layered Transient {#engine-layeredtransient}

    A hand clap built in four stages: a sharp smack, several quick hits in a row, a tonal colour and a short room tail. Use it for claps from tight electronic to loose and roomy, and for snaps.

    - **SMACK LEVEL**: the level of the initial crack.
    - **BODY LAYERS**: how many hands clap, from 3 to 8.
    - **BODY LEVEL**: the level of those hits.
    - **BODY SPREAD**: the time from the first of those hits to the last, from 1 to 80 milliseconds; the hits in between are spaced evenly. Low values sound tight and electronic, high values loose.
    - **TONE DECAY**, **TONE FREQ**, **TONE LEVEL**: the length, pitch and level of the tonal colour.
    - **AIR COLOR**: the tail's noise, from dark (0) to bright (1).
    - **AIR DECAY**, **AIR LEVEL**: the length and level of the room tail.
    - **AIR START**: how late the tail comes in, from 5 to 80 milliseconds.
    - **DRIVE**: saturation.
    - **FOLD AMT**: wave folding.

    BODY LAYERS, BODY SPREAD and AIR START change the next hit, not one that is ringing.

    [How it works](manual:depth-engine-layeredtransient)

    ## Karplus Strong {#engine-karplusstrong}

    A plucked string with a sub oscillator underneath: the BASS track's engine. Tonal. Use it for plucked bass lines, from round and soft to snappy and distorted.

    - **BODY DECAY**: how long the string rings. Its harmonics fade a little sooner; the sub has its own SUB DECAY.
    - **SUB DECAY**, **SUB LEVEL**: the length and level of the sub oscillator.
    - **SUB OCTAVE** (menu): the sub plays an octave below the note (-1 OCT) or at the note (NOTE).
    - **KS BEND**: how far above the note the pitch starts, from 0 to 24 semitones, before it drops onto the note.
    - **KS BRIGHTNESS**: how bright the string is.
    - **KS LOOP DRIVE**: saturation inside the string, for a gritty, buzzing tone.
    - **KS RING**: how long the string rings.
    - **KS TUNE**: moves the notes up or down, from -12 to +12 semitones.
    - **LP CUTOFF**: a low-pass filter on the whole sound.
    - **DRIVE**: output saturation.
    - **ASYM**: lopsided distortion.
    - **BEND TIME**: how quickly the bend drops onto the note.
    - **HARMONICS**: adds the 2nd and 3rd harmonics of the note (an octave and an octave and a fifth above), for a fuller, brighter tone.

    [How it works](manual:depth-engine-karplusstrong)

    ## Modal {#engine-modal}

    A struck object: a short strike sets a group of resonances ringing. Tonal. Use it for bells, woodblocks, marimba-like notes and metallic percussion.

    - **BODY DECAY**: how long the resonances ring.
    - **BODY INHARM**: detunes the higher resonances, for a less pure, more metallic tone.
    - **BODY MODES**: how many resonances ring, from 2 to 8.
    - **BODY SPREAD**: how the resonances are spaced: 1 is harmonic, like a string; higher values sound more like metal.
    - **BODY TUNE**: moves the notes up or down, from -12 to +12 semitones.
    - **DRIVE**: saturation.
    - **HP FREQ**: a high-pass filter.
    - **STRIKE DECAY**, **STRIKE FREQ**, **STRIKE LEVEL**: the length, brightness and level of the strike noise.

    [How it works](manual:depth-engine-modal)

    ## FM2 Op {#engine-fm2op}

    Two-operator FM synthesis: one oscillator (operator 2) bends the waveform of another (operator 1), giving bright, bell-like or growling tones from simple settings. Tonal, and lighter on the computer than FM4 Op. Use it for FM bass, bells, plucks and metallic kicks.

    - **FM ALGO** (menu): how the operators connect. **1: Serial** lets operator 2 modulate operator 1; **3: Parallel** plays both side by side. **2** and **4** are the same with operator 2's feedback switched on.
    - **FM ATTACK**: how quickly the sound fades in.
    - **FM DRIVE**: output saturation.
    - **FM HP**: a high-pass filter.
    - **FM TUNE**: moves the notes up or down, from -12 to +12 semitones.
    - **OP1** and **OP2**: each operator has **DECAY** (how long it sounds), **FREQ** (its frequency as a multiple of the note, from 0.5 to 16), **LEVEL** and **WAVE** (menu: Sine, Half Sine, Abs Sine or Squared). For operator 2 in a serial algorithm, LEVEL sets how strongly it modulates operator 1.
    - **OP2 FEEDBACK**: feeds operator 2 back into itself, for a rougher, noisier tone. It works in algorithms 2 and 4.

    [How it works](manual:depth-engine-fm2op)

    ## FM4 Op {#engine-fm4op}

    Four-operator FM synthesis, in the style of classic 1980s FM synthesizers. Tonal. It covers more ground than FM2 Op, from punchy basses to bells. It starts on a punchy bass.

    - **FM ALGO** (menu): eight ways to connect the four operators, from **1: 4->3->2->1**, a chain where each operator modulates the next, to **8: 1+2+3+4**, where all four play side by side. An arrow means "modulates"; a plus means the operators are heard together.
    - **FM DRIVE**: output saturation.
    - **FM HP**: a high-pass filter.
    - **FM TUNE**: moves the notes up or down, from -12 to +12 semitones.
    - **OP1** to **OP4**: each operator has **ATTACK** and **DECAY** (how it fades in and out), **FEEDBACK** (feeds the operator back into itself, for a rougher tone), **FREQ** (its frequency as a multiple of the note, from 0.5 to 16), **LEVEL** (its volume, or how strongly it modulates) and **WAVE** (menu, eight waveforms from Sine to Abs Sine Sq).

    [How it works](manual:depth-engine-fm4op)

    ## Waveguide {#engine-waveguide}

    A physical model of a vibrating string or tube: a short burst sets a loop of delays resonating at the note. Tonal. Use it for plucks, struck and blown tones, and wild feedback sounds.

    - **WG BODY**: mixes in a body resonance at the note.
    - **WG BRIGHTNESS**: how bright the resonance is.
    - **WG DAMPING**: how long the sound sustains; higher rings longer.
    - **WG DETUNE**: unbalances the loop, for a less pure tone.
    - **WG DRIVE**: output saturation.
    - **WG EXCITE** (menu): what starts the sound: Noise Burst (plucked or struck), Impulse (a sharp click), Filtered Noise (breathy, blown) or Sine Burst (a tonal, bell-like strike).
    - **WG EXCITE TIME**: how long that burst lasts.
    - **WG HP**: a high-pass filter.
    - **WG MIX**: the balance between the resonance and the raw burst.
    - **WG NONLIN**: distortion inside the loop, for growling, unstable tones.
    - **WG POSITION**: where along the string or tube the burst goes in. Like plucking a guitar near the bridge or the middle, it changes the tone.
    - **WG SCATTER**: how much of the sound is lost on each trip round the loop, up to 30% at the top of the knob, so higher values ring shorter and thinner. Most of the effect is near the top of the knob.
    - **WG TUNE**: moves the notes up or down, from -12 to +12 semitones.

    [How it works](manual:depth-engine-waveguide)

    ## VOSIM {#engine-vosim}

    A vocal-sounding engine: bursts of short pulses at two formant frequencies give vowel-like tones. Tonal. Use it for talking basses, vowel stabs and buzzy leads.

    - **VO BODY DECAY**: how long the whole sound lasts.
    - **VO BRIGHTNESS**: sharpens the pulses, for a brighter tone.
    - **VO DENSITY**: at 1 the gaps between bursts are silent, the classic sound; lower values fill them with a soft tone.
    - **VO DRIVE**: output saturation.
    - **VO F2 LEVEL**: the level of the second formant.
    - **VO FORMANT1** and **VO FORMANT2**: the two formant frequencies. Move them to change the vowel.
    - **VO HP**: a high-pass filter.
    - **VO NOISE**: breath noise.
    - **VO PULSE DECAY**: how much the pulses fade within each burst.
    - **VO PULSES**: how many pulses each burst has, from 1 to 16.
    - **VO TUNE**: moves the notes up or down, from -12 to +12 semitones.

    [How it works](manual:depth-engine-vosim)

    ## Pulsar {#engine-pulsar}

    A short pulse of sound repeated at the note's pitch. The shorter the pulse, the brighter and buzzier the tone. Tonal. Use it for buzzy basses, formant sweeps and pulsing textures.

    - **PU BODY DECAY**: how long the whole sound lasts.
    - **PU BRIGHTNESS**: a low-pass filter on the result.
    - **PU DRIVE**: output saturation.
    - **PU DUTY**: how much of each cycle the pulse fills. Lower values are brighter.
    - **PU FORMANT**: the frequency of the tone inside each pulse.
    - **PU FORMANT MIX**: blends that tone between the note's pitch (0) and PU FORMANT (1).
    - **PU HP**: a high-pass filter.
    - **PU MASK RATE** and **PU MASKING**: a built-in wobble of the pulse width: its speed in Hz and its depth. MASKING at 0 turns it off.
    - **PU NOISE**: noise inside the pulse.
    - **PU SHAPE** (menu): the pulse's shape: Windowed Sine, Gaussian, Triangle or Square.
    - **PU TUNE**: moves the notes up or down, from -12 to +12 semitones.
    - **PU WIDTH**: makes the pulse narrower or wider, from 0.5 to 2.

    [How it works](manual:depth-engine-pulsar)

    ## Stochastic {#engine-stochastic}

    Noise built from chance: random points are drawn and joined into a waveform. It ignores notes. Use it for glitchy percussion, crackle, hiss and digital noise hits.

    - **ST BODY DECAY**: the length of the hit.
    - **ST CHAOS**: how much the range of each random point varies from one point to the next.
    - **ST CRUSH**: reduces the bit depth, for a crunchy digital sound.
    - **ST DENSITY**: how many random points per second, from 20 to 12000. Low values sound rough and grainy, high values like hiss.
    - **ST DIST** (menu): how the random values are spread: Uniform, Gaussian, Cauchy or Logistic.
    - **ST DRIVE**: output saturation.
    - **ST FOLD**: wave folding.
    - **ST HP**: a high-pass filter.
    - **ST INTERP** (menu): how the points are joined: None, Linear, Cubic, Sinusoidal, Exponential or Drunk. None gives steps; the others smooth the sound in different ways.
    - **ST RES FREQ** and **ST RESONANCE**: a resonant filter, its frequency and amount, to give the noise a pitch-like ring.
    - **ST STEP**: how far from the centre each random point can land (with ST WALK turned up, how far it can move from the last point).
    - **ST WALK**: how much each point stays near the one before.

    [How it works](manual:depth-engine-stochastic)

    ## Phase Dist {#engine-phasedist}

    Phase distortion, in the style of classic Casio CZ synthesizers: a plain wave is bent into saw, square, pulse and resonant shapes, and the bend fades over the hit, like a filter closing. Tonal. Use it for vintage digital basses, resonant plucks and bright leads.

    - **PD BODY DECAY**: how long the sound lasts.
    - **PD BRIGHTNESS**: a low-pass filter on the result.
    - **PD DETUNE**: detunes the second line, for a thicker sound.
    - **PD DIST1** and **PD DIST2**: how strongly each line's wave is bent.
    - **PD DIST DECAY**: how quickly the bend fades, from bright attack to a mellow tone.
    - **PD DRIVE**: output saturation.
    - **PD HP**: a high-pass filter.
    - **PD LINE2 LEVEL**: the level of the second line.
    - **PD RES FREQ**: the pitch of the resonant peak in the Resonance waves.
    - **PD RING**: ring modulation between the two lines, for a metallic tone.
    - **PD TUNE**: moves the notes up or down, from -12 to +12 semitones.
    - **PD WAVE1** and **PD WAVE2** (menus): the wave of each line: Sawtooth, Square, Pulse, Double Sine, Saw-Pulse, Resonance 1 to 3, Fractal or Staircase.

    [How it works](manual:depth-engine-phasedist)

    ## Scanned {#engine-scanned}

    A simulated chain of masses on springs, struck and left to move; its shape is read as a waveform at the note's pitch. The tone changes as the chain moves. Tonal. Use it for evolving, organic tones and plucks that morph as they ring.

    - **SC BODY DECAY**: how long the sound lasts.
    - **SC BRIGHTNESS**: a low-pass filter on the result.
    - **SC DAMPING**: how long the chain keeps moving; higher values keep it moving longer.
    - **SC DRIVE**: output saturation.
    - **SC HP**: a high-pass filter.
    - **SC MASSES**: how many masses the chain has, from 16 to 128.
    - **SC NONLIN**: makes the springs uneven, for a rougher, less predictable tone.
    - **SC SHAPE** (menu): the chain's starting shape: Pluck, Hammer, Noise, Sine, Square, Sawtooth, Impulse Train or Spiral.
    - **SC SIM SPEED**: how fast the chain moves, from 0.5 to 4. Faster changes the tone more quickly.
    - **SC STIFFNESS**: how stiff the springs are.
    - **SC STRIKE**: how hard the chain is struck.
    - **SC STRIKE POS**: where along the chain it is struck.
    - **SC TUNE**: moves the notes up or down, from -12 to +12 semitones.

    [How it works](manual:depth-engine-scanned)
    """#)
}
