# Polytope

[![CI](https://github.com/jongsma/polytope/actions/workflows/ci.yml/badge.svg)](https://github.com/jongsma/polytope/actions/workflows/ci.yml)

Polytope is a drum machine and synthesizer for the Mac. Every sound is synthesized while you play: there are no samples and no loops.

## What it does

- **14 synth engines**, from an analog-style kick to plucked strings, FM and Xenakis-style noise. Any engine runs on any of the six tracks.
- **8 rhythm algorithms** that write patterns for you, such as Euclidean, Aksak and Cellular Automaton. Or click the steps yourself.
- **16 patterns per session**, and a song mode to chain them.
- **4 LFOs and 4 trigger envelopes** that move almost any knob.
- **Effects per track:** filter, crusher, stutter, 5 delays and 6 reverbs, plus a master bus with tape, valve and a limiter.
- **Live recording**, and export to WAV or AIFF (the mix, or one file per track) and MIDI.
- **A searchable manual** inside the app.

## Get started

You need macOS 14 or newer to run Polytope, and [Xcode](https://developer.apple.com/xcode/) 26 or newer to build it. Open Xcode once after installing it. There are no other dependencies.

```bash
git clone https://github.com/jongsma/polytope.git
cd polytope
swift run       # builds and starts the app; the first build takes a while
swift test      # optional: runs the test suite
```

## First steps

1. Press Space to start. You hear nothing until you add steps.
2. Click steps 1, 5, 9 and 13 in the KICK row, then drag across the HIHAT row to paint a run of steps.
3. Click the name KICK to open the editor, choose SOUND and turn a knob.
4. In the row under the tabs, pick another engine from the ENGINE menu, or let an algorithm from the RHYTHM menu rewrite the track's steps.
5. Open the manual with Help > Polytope Manual (Option-Cmd-?).

## Naming

The app is called Polytope; the code still carries its old name, GroovyBox. [Which name goes where](CONTRIBUTING.md#naming) is in the contributing guide.

## More

- [Contributing](CONTRIBUTING.md): workflow, code style, folder map
- [Architecture](docs/architecture.md): how the audio engine works
- [Synth engines](docs/engines/SYNTH_ENGINES.md) and [rhythm algorithms](docs/engines/RHYTHM_ALGORITHMS.md)
- [Track effects](docs/engines/TRACK_FX.md), [master bus](docs/engines/MASTER_BUS_EFFECTS.md) and [modulation](docs/engines/MODULATION.md)
- [Testing](docs/testing.md) and [UI guidelines](docs/UI_GUIDELINES.md)
- [Roadmap](ROADMAP.md): what is planned, a copy of the [GitHub issues](https://github.com/jongsma/polytope/issues)
- [Mirror on Codeberg](https://codeberg.org/jongsma/polytope), read-only

## License

GNU General Public License v3 -- see [LICENSE](LICENSE). Copyright (c) 2026 Klaas-Jan Jongsma and Tonie van der Loon. Third-party notices: [NOTICE](NOTICE).

## Credits

Made by **Klaas-Jan Jongsma** and **Tonie van der Loon**.

Started as a Swift port of [Groovy Box](https://codeberg.org/tonefreak/groovy-box) (ToneFreak Digital, MIT); since rewritten.
