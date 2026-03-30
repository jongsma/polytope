# 🥁 GROOVY BOX — Random Drum Machine

Een stochastische drum computer in Python met synthesizer-engines
geïnspireerd op Uhhyou Web Synthesizers.

## Installatie

```bash
pip install customtkinter numpy scipy sounddevice soundfile
```

of via requirements:

```bash
pip install -r requirements.txt
```

## Starten

```bash
python main.py
```

## Voices

| Track    | Synthesemethode                              | Gebaseerd op         |
|----------|----------------------------------------------|----------------------|
| KICK     | Sinusoïde + pitch sweep + click transient    | SingenBD3            |
| SNARE    | Gekoppelde oscillatoren + bandpass noise     | CoupledSnare         |
| HIHAT    | Inharmonische FM partials + metallic noise   | ClangCymbal          |
| OPEN HAT | Dezelfde als hihat, langere decay            | WaveCymbal2          |
| CLAP     | 3x noise burst met offset                   | Bonus voice           |
| BASS     | Pitch-bend sinus + sub + warmth harmonic    | SingenBD3 (laag)     |

Reverb: synthetische Freeverb-stijl IR via FFT convolutie.

## Controls

- **RANDOMIZE** — Genereer een nieuw random/euclid pattern
- **▶ PLAY / ■ STOP** — Start/stop live afspelen
- **BPM slider** — 60–200 BPM
- **GROOVE** — Straight / Swing 55% / Swing 65% / Shuffle / Drunk / Bossa Nova
- **PATTERN STYLE** — Random (kans-gebaseerd) of Euclidean (Bjorklund)
- **REVERB** — Wet/dry mix van de convolutie reverb
- **TRACK LEVELS** — Gain per voice
- **💾 SAVE WAV** — Exporteer 4 bars als 24-bit WAV

## Structuur

```
groovy_box/
├── main.py        — entry point
├── gui.py         — customtkinter GUI
├── synths.py      — alle drum synthesizers
├── fx.py          — reverb IR + compressor
├── sequencer.py   — 16-step sequencer + groove engine
└── requirements.txt
```

## Tips

- Euclidean patterns klinken vaak grooviger dan volledig random
- "Drunk" groove geeft een jazzachtige feel
- Lage reverb (0.1–0.2) werkt het best voor drums
- Verlaag de BASS gain als de mix te vol klinkt
