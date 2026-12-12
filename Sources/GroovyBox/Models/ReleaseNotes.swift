import Foundation

// Release notes shown in the What's New window.
//
// Rules:
// - One entry per shipped build, newest first.
// - Write for users: say "Polytope", never internal names (module, type, branch or test names).
// - No emojis. Items may use Markdown inline styling (rendered with LocalizedStringKey).
// - Claude drafts each entry at release time and the user edits it (docs/TESTFLIGHT.md).
// - Known issues are kept as history, but only the newest shown entry's are displayed.
// - Coming next (optional): planned work, no dates or promises; only the newest shown entry's are displayed.

struct ReleaseNoteEntry: Equatable, Sendable {
    let build: BuildID
    /// "YYYY-MM-DD"
    let date: String
    let new: [String]
    let changed: [String]
    let knownIssues: [String]
    /// Planned work for testers; shown only for the newest entry.
    var comingNext: [String] = []
}

enum ReleaseNotes {
    static let all: [ReleaseNoteEntry] = [
        ReleaseNoteEntry(
            build: BuildID(version: [0, 9, 2], build: 10),
            date: "2026-12-12",
            new: [],
            changed: [
                "All effects now run in Polytope's real-time audio core: CRUSH, STUTTER, the five delays, the six reverbs and the master bus. They sound the same as before, and they are the groundwork for Polytope as an AU and VST3 plugin.",
                "Turning a delay or reverb length knob by hand no longer clicks. It now bends the sound briefly, like tape. This covers BASE and SPREAD, the Waveguide delay's FREQ, IMPED and preset, SIZE, TENSION and PREDELAY.",
            ],
            knownIssues: [
                "Recording across File > New Pattern or Init can click at the switch.",
                "Scanned with many SC MASSES, a high SC SIM SPEED and SC SHAPE Noise, on a Phase or Polyrhythm track with TIMBRE DRIFT: knob moves take about a tenth of a second to be heard.",
            ],
            comingNext: [
                "Parameter locks: a knob value per step, picked on the grid the same way as envelope hits.",
                "Envelope followers: modulation that follows a track's loudness.",
                "Polytope as an AU and VST3 plugin, with patterns played from MIDI notes.",
                "One window: the Mixer and LFO Routing inside the main window.",
                "A new groove and shuffle engine.",
                "Further out: MIDI in and out, iPad and microtonal tunings.",
            ]
        ),
        ReleaseNoteEntry(
            build: BuildID(version: [0, 9, 2], build: 9),
            date: "2026-12-09",
            new: [
                "16 patterns per session, sharing one kit of sounds, effects and mix. Queue the next one from the pattern pads and it starts right after the current pattern ends. Copy, paste and clear whole patterns; Undo follows you across them.",
                "Song mode: chain patterns into a song in a tracker-style list (pattern, repeats and mutes per row, with start and end times), play it from any row, loop it, and export it as one file or as MIDI.",
            ],
            changed: [
                "The top bar is regrouped like a studio control bar: files on the left; Record, Play, a display with PATTERN / SONG, tempo and groove, and the 16 pattern pads in the middle; windows and volume on the right. The pattern's name moves to the title row.",
                "Export and recording messages show as a small icon after Export: click it for the progress, Cancel or Reveal in Finder.",
            ],
            knownIssues: [
                "Recording across File > New Pattern or Init can click at the switch.",
                "Scanned with many SC MASSES, a high SC SIM SPEED and SC SHAPE Noise, on a Phase or Polyrhythm track with TIMBRE DRIFT: knob moves take about a tenth of a second to be heard.",
            ],
            comingNext: [
                "Parameter locks: a knob value per step, picked on the grid the same way as envelope hits.",
                "Envelope followers: modulation that follows a track's loudness.",
                "Polytope as an AU and VST3 plugin, with patterns played from MIDI notes.",
                "One window: the Mixer and LFO Routing inside the main window.",
                "A new groove and shuffle engine.",
                "Further out: MIDI in and out, iPad and microtonal tunings.",
            ]
        ),
        ReleaseNoteEntry(
            build: BuildID(version: [0, 9, 2], build: 8),
            date: "2026-11-25",
            new: [
                "About Polytope (in the Polytope menu) shows the version and build, whether it is a beta, the release date, credits and acknowledgements, with links to the manual and What's New.",
                "MONO on the TRACK tab: when it is on, a new hit on the track cuts off the track's previous hit, with the same short fade as a choke. Off, hits overlap as before. It is saved with the pattern and works in exports.",
            ],
            changed: [
                "Undo and Redo now reach the pattern while the track name popover is open, as long as you are not typing in its name field. While you type, they still undo the typing.",
            ],
            knownIssues: [
                "Recording across File > New Pattern or Init can click at the switch.",
                "Scanned with many SC MASSES, a high SC SIM SPEED and SC SHAPE Noise, on a Phase or Polyrhythm track with TIMBRE DRIFT: knob moves take about a tenth of a second to be heard.",
            ],
            comingNext: [
                "Parameter locks: a knob value per step, picked on the grid the same way as envelope hits.",
                "Envelope followers: modulation that follows a track's loudness.",
                "Polytope as an AU and VST3 plugin.",
                "One window: the Mixer and LFO Routing inside the main window.",
                "A new groove and shuffle engine.",
                "Further out: MIDI in and out, pattern chaining, iPad and microtonal tunings.",
            ]
        ),
        ReleaseNoteEntry(
            build: BuildID(version: [0, 9, 2], build: 7),
            date: "2026-11-23",
            new: [],
            changed: [
                "The LFO S&H shape runs more steadily while audio plays. Each play still draws new levels, and an export plays the same levels as the playback it renders from bar 1.",
                "Fixed a rare overshoot of the SVF 12 filter at full RES with DRIVE.",
                "The PITCH delay uses a little less CPU at its busiest moments, with the same sound.",
            ],
            knownIssues: [
                "Recording across File > New Pattern or Init can click at the switch.",
                "Scanned with many SC MASSES, a high SC SIM SPEED and SC SHAPE Noise, on a Phase or Polyrhythm track with TIMBRE DRIFT: knob moves take about a tenth of a second to be heard.",
            ],
            comingNext: [
                "Parameter locks: a knob value per step, picked on the grid the same way as envelope hits.",
                "Envelope followers: modulation that follows a track's loudness.",
                "Polytope as an AU and VST3 plugin.",
                "One window: the Mixer and LFO Routing inside the main window.",
                "A new groove and shuffle engine.",
                "Further out: MIDI in and out, pattern chaining, iPad and microtonal tunings.",
            ]
        ),
        ReleaseNoteEntry(
            build: BuildID(version: [0, 9, 2], build: 6),
            date: "2026-11-10",
            new: [],
            changed: [
                "Fixed a likely cause of a freeze when typing a tempo: clicking the BPM number, often right after TAP, could hang Polytope while the audio kept playing.",
                "The tempo field now takes typing: click the BPM number, type a tempo and press Return or Tab, or click elsewhere, to set it (40 to 300); Escape leaves it unchanged.",
                "Help > What's New now lists every 0.9 build, so you can see everything that changed in 0.9. The window that opens after an update shows what is new since your last build, and Show all of 0.9 lists the rest.",
            ],
            knownIssues: [
                "Recording across File > New Pattern or Init can click at the switch.",
                "Scanned with many SC MASSES, a high SC SIM SPEED and SC SHAPE Noise, on a Phase or Polyrhythm track with TIMBRE DRIFT: knob moves take about a tenth of a second to be heard.",
            ],
            comingNext: [
                "Parameter locks: a knob value per step, picked on the grid the same way as envelope hits.",
                "Envelope followers: modulation that follows a track's loudness.",
                "Polytope as an AU and VST3 plugin.",
                "One window: the Mixer and LFO Routing inside the main window.",
                "A new groove and shuffle engine.",
                "Further out: MIDI in and out, pattern chaining, iPad and microtonal tunings.",
            ]
        ),
        ReleaseNoteEntry(
            build: BuildID(version: [0, 9, 1], build: 5),
            date: "2026-11-06",
            new: [],
            changed: [
                "Clearer modulation on / off: the LFO switch now reads ON or OFF. An LFO that is off, or an envelope without a trigger, dims its bindings and says why (\"LFO is off\", \"No trigger: this envelope never fires\"), the sidebar shows its \"off\" or \"no trigger\" in pink while it has bindings, and a knob driven only by such sources shows a faint dashed ring instead of the moving halo.",
                "Your first binding switches the source on: an LFO that is off turns on, and an envelope that fires on None now fires on the track of the knob you bound. Switch it off again and it stays off.",
                "Clearer envelope triggers: the envelope panel's TRIGGER row is now FIRES ON and its bindings are listed under MODULATES, so what starts an envelope and what it moves no longer look like the same choice. Custom hits (formerly Selected hits) show as \"Custom hits: Hihat (1), Open (1)\" in the panel and \"Custom: Hihat, Open\" in the sidebar. The grid's E1 tags are grey and sit next to their own track's name, marked \"E1•\" for custom hits, and the mini step lane marks each custom hit with a clear bar.",
                "Picking hits for an envelope: the banner now says \"Click a step that is on to make it trigger ENV n\", and a click on a step that is off shakes it instead of doing nothing.",
                "The pitch window now marks notes in a higher or lower octave: a note outside the octave RANGE shows is drawn faded with a small up or down mark, so a C3 no longer looks like a C2.",
                "While you assign an envelope, the steps that fire it stay bright with a ring on the dimmed grid, and clicking one opens that track's SOUND tab, still assigning.",
            ],
            knownIssues: [
                "Recording across File > New Pattern or Init can click at the switch.",
                "Scanned with many SC MASSES, a high SC SIM SPEED and SC SHAPE Noise, on a Phase or Polyrhythm track with TIMBRE DRIFT: knob moves take about a tenth of a second to be heard.",
            ],
            comingNext: [
                "Parameter locks: a knob value per step, picked on the grid the same way as envelope hits.",
                "Envelope followers: modulation that follows a track's loudness.",
                "Polytope as an AU and VST3 plugin.",
                "One window: the Mixer and LFO Routing inside the main window.",
                "A new groove and shuffle engine.",
                "Further out: MIDI in and out, pattern chaining, iPad and microtonal tunings.",
            ]
        ),
        ReleaseNoteEntry(
            build: BuildID(version: [0, 9, 0], build: 4),
            date: "2026-11-06",
            new: [
                "A new sound core: every synth engine has been rewritten in C++ and now runs live in a new real-time engine instead of playing pre-rendered hits, so knobs and LFOs can move a sound while it plays. This is the first beta with it, so please listen to your favourite sounds and tell us if anything sounds different or wrong.",
                "PITCH delay, rebuilt: every echo is now exactly SHIFT semitones away and held notes no longer warble. FDBK goes up to 1.2; above 1 the readout turns pink and the shifted echoes stack into an endless, bounded wash until you turn it down.",
                "Envelopes: four trigger envelopes (ENV 1-4) next to the LFOs in the LFO Routing window (Cmd+Shift+L), with ATTACK CURVE, ATTACK, DECAY, SUSTAIN, RELEASE and GATE. Pick a track as TRIGGER, or choose Selected hits... and click the hits on the grid that should fire it; harder hits sweep further.",
                "Live recording: press Record (Cmd+R) to record exactly what you hear, knob moves and preset changes included. Takes save automatically to Music > Polytope > Recordings as 24-bit WAV or AIFF; set the folder and file names in Settings > Recording.",
                "Presets: the Presets menu in the toolbar starts from Init or a starter pattern, and Save as Preset (Option-Cmd-S) keeps your own, with an optional artist name. The SOUND menu next to ENGINE saves a single track's engine, knobs and FX and loads them onto any track.",
                "Velocity: press a step that is on, hold still for a moment, then drag up or down to set how hard it hits (1-127). Shift-click steps to hold several and set them all with the VELOCITY knob on the TRACK tab, or Shift-drag a step to hold it and move its velocity, and that of any other held steps, by the same amount. New steps start at 100, leaving room for accents.",
                "Track length: on the new TRACK tab every track gets its own length from 1 to 64 steps and either loops on its own or restarts with the longest track. Page buttons show steps 17-64, FOLLOW turns the page with the playhead, and choke groups (1, 2, 3) let sounds cut each other off.",
                "Exports run in the background: keep playing and editing while a progress bar with Cancel shows in the toolbar, then Reveal in Finder when the files are written.",
                "Polytope Manual (beta): Help > Polytope Manual (Option-Cmd-?) opens a searchable manual, and the ? buttons open it at the right chapter. Its In depth part explains how every engine, rhythm algorithm, filter, delay, reverb and master-bus stage works.",
                "New FILTER models on every track and on the master: LADDER (Moog-style, with a touch of analog mismatch) and the rough SCREAM (CLIP and DIODE), both with DRIVE.",
                "Every hit now gets its own noise variation, matched in level, so repeated hits and the two halves of a Phase or Polyrhythm track no longer sound identical.",
                "LFOs can now drive every Sound knob, every track FX knob, and level, pan and pan spread, even within a single hit. Each binding has a signed amount and can be muted, each LFO has BI / UNI polarity, and Option-drag on a knob changes its LFO amount.",
                "Faster editing: drag across steps to paint or erase, FILL, SHIFT and TRANSFORM (Invert, Reverse, Invert To) in the Manual panel, Mutate and Randomise for a track's sound or pattern, Undo / Redo, Copy and Paste Track, and File > New Pattern (Cmd+N).",
            ],
            changed: [
                "Tonal engines have a Tune knob (-12 to +12 semitones) instead of the old pitch knob, and KarplusStrong has a new pitch section. Older sessions convert and keep their sound.",
                "Presets and the last session now keep every track's FX, the master filter, crusher and stutter, and the whole master bus. Older files still open, a damaged file can no longer crash Polytope, and Open and preset loads ask first only when you have unsaved changes.",
                "Exports sound like playback (LFOs, choke and solo included), stems carry their track FX unless BYPASS FX is on, and LENGTH and TAIL (LOOP or RING OUT) are new choices. A failed export or a failed Save or Open now tells you why.",
                "BYPASS acts on the FX you are viewing, the track's or the master's, and shows stripes on the track and in the Mixer; delay and reverb tails ring out.",
                "Clicking a step that is on turns it off when you let go, so a longer press can set its velocity.",
                "Sound fixes: BBD echoes always die away, TAPE no longer colours the sound below full MIX, SPRING DRIVE keeps the level, WGUIDE rings at FREQ, the clap's tail ends smoothly, synced LFOs stay on the beat, and switching filter models no longer jumps. VALVE has a TUBE menu.",
                "Some sounds change on purpose in this beta (see the fixes above); older sessions may sound a little different.",
                "Knob moves on heavy Waveguide and Scanned sounds are heard sooner.",
                "Polytope is more stable when you edit while it plays: every change now reaches the audio safely, so edits during playback no longer risk a glitch.",
                "Knobs show their units (Hz, ms, %, st), the pointer shows a pencil or an eraser over the grid, the window title shows the pattern's name, and Help > What's New in Polytope reopens this window.",
            ],
            knownIssues: [
                "Recording across File > New Pattern or Init can click at the switch.",
                "Scanned with many SC MASSES, a high SC SIM SPEED and SC SHAPE Noise, on a Phase or Polyrhythm track with TIMBRE DRIFT: knob moves take about a tenth of a second to be heard.",
            ],
            comingNext: [
                "Parameter locks: a knob value per step, picked on the grid the same way as envelope hits.",
                "Envelope followers: modulation that follows a track's loudness.",
                "Polytope as an AU and VST3 plugin.",
                "One window: the Mixer and LFO Routing inside the main window.",
                "A new groove and shuffle engine.",
                "Further out: MIDI in and out, pattern chaining, iPad and microtonal tunings.",
            ]
        ),
    ]
}
