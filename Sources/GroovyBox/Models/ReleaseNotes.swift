import Foundation

// Release notes shown in the What's New window.
//
// Rules:
// - One entry per shipped build, newest first.
// - Write for users: say "Polytope", never internal names (module, type, branch or test names).
// - No emojis. Items may use Markdown inline styling (rendered with LocalizedStringKey).
// - Claude drafts each entry at release time and the user edits it (docs/TESTFLIGHT.md).
// - Known issues are kept as history, but only the newest shown entry's are displayed.

struct ReleaseNoteEntry: Equatable, Sendable {
    let build: BuildID
    /// "YYYY-MM-DD"
    let date: String
    let new: [String]
    let changed: [String]
    let knownIssues: [String]
}

enum ReleaseNotes {
    static let all: [ReleaseNoteEntry] = [
        // DRAFT: user edits before Archive (docs/TESTFLIGHT.md)
        ReleaseNoteEntry(
            build: BuildID(version: [0, 8, 0], build: 3),
            date: "2026-10-31",
            new: [
                "What's New: this window. It opens once the first time you launch a new build and lists what changed since the build you last opened. Reopen it any time from Help > What's New in Polytope.",
                "Step brush: drag across steps to paint or erase, also across tracks. Clicking a step on a generated track switches it to Manual and keeps its pattern; Phase tracks edit their source pattern instead and stay as they are.",
                "FILL (4/4, 8ths, 16ths, Offbeat, Backbeat, Clear) and SHIFT < > in the Manual panel. SHIFT replaces ROTATE.",
                "Mutate, Randomise and Back next to ENGINE and RHYTHM: nudge or re-roll the selected track's sound or pattern, and step back through earlier rolls.",
                "Sound presets: the SOUND menu next to ENGINE saves a track's engine, knobs and FX, and loads them onto any track.",
                "Edit menu: Undo and Redo for pattern edits (Cmd+Z, Cmd+Shift+Z), Copy Track and Paste Track (Cmd+C, Cmd+V) and Clear Pattern (Cmd+Delete).",
                "File > New Pattern (Cmd+N) starts again from a blank pattern, after asking.",
                "Every synth engine now plays live, so an LFO can sweep a Sound knob within a single hit.",
                "LFOs can drive every Sound knob, every track FX knob, and the track level, pan and pan spread. Each binding has a signed amount, each LFO has BI / UNI polarity, and a binding can be muted without deleting it.",
                "A new LFO panel with shape buttons, knobs and a live one-bar display.",
                "A Tune knob (semitones, -12 to +12) on the tonal engines in place of the old pitch knob, and a new pitch section for KarplusStrong.",
                "New FILTER models on every track and on the master: LADDER (Moog-style) and the rough SCREAM (CLIP and DIODE voicings), with DRIVE.",
                "The window title shows the name of the loaded pattern.",
                "Choke groups: put sounds in group 1, 2 or 3 and they cut each other off.",
                "Track length: give every track its own length from 1 to 64 steps on the new TRACK tab, and let it loop on its own or restart with the longest track. Page buttons show steps 17-64, and FOLLOW turns the page with the playhead.",
            ],
            changed: [
                "CHOKE moved to the TRACK tab.",
                "Export: STEPS is now LENGTH, Longest track or Full cycle (until every track lines up again; empty tracks are ignored and the length is capped at 10 minutes, REPEAT included).",
                "FOLLOW turns the page only when the playhead crosses into a page, so a page you pick by hand stays until the next crossing. It is on by default each session.",
                "Shortening and then lengthening a generated Euclidean or Polyrhythm track does not bring back its old beat count (undo does).",
                "Presets and the last session now keep every track's FX, the MASTER filter, crusher and stutter, and the master bus (compressor, limiter, tape, transformer, valve, console). Older files still open, with defaults for what they did not save.",
                "Older sessions convert their pitch knobs to Tune and keep their sound.",
                "Synced LFOs stay locked to the beat instead of slowly drifting.",
                "Switching the filter MODEL, or switching into NOTCH, while the filter resonates no longer jumps.",
                "Choosing the Modal reverb now starts at a usable TONE instead of its lowest setting.",
                "A damaged or hand-edited preset file can no longer crash Polytope; out-of-range values are clamped on load.",
                "Knob rows that do not fit, on the Sound and FX tabs, show arrow buttons at the edges when you hover over them: click to see the rest. Trackpad scrolling still works.",
                "BYPASS now acts on the FX you are viewing: the selected track's in TRACK view, the master's in MASTER view. A bypassed track or master shows stripes and a small balloon in the FX panel, on the track name in the grid and in the Mixer, and delay and reverb tails ring out when you bypass a track. Bypass is not saved: opening a pattern or starting a new one clears it.",
                "Exports now sound like playback: LFOs on FX, level and pan, choke and solo are in the file.",
                "Stems carry their track FX unless BYPASS FX is on.",
                "New TAIL choice when exporting: LOOP for a seamless loop, RING OUT to let the echoes die away.",
                "A failed export now says so: an alert names each file that could not be saved and why, and the export window stays open so you can pick another folder.",
            ],
            knownIssues: [
                "If you close the editor while assigning an LFO, the grid stays disabled until you press Escape or the X on the banner.",
                "Both stems of a Phase or Polyrhythm track play the same noise (most audible on Stochastic).",
                "In the LFO target list, pan does nothing on Phase and Polyrhythm tracks, and pan spread does nothing on other tracks.",
            ]
        ),
    ]
}
