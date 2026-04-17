# Unit Test Suite Design — Groovy Box

## Goal

Create a comprehensive pytest-based test suite covering all pure-logic modules in Groovy Box. The tests serve two purposes:

1. **Safety net for refactoring** — catch regressions when restructuring code (e.g. splitting gui.py)
2. **Correctness validation** — verify DSP/synthesis math produces correct output

## Scope

### In scope (pure logic, no GUI dependencies)

| Module | Test file | What we test |
|--------|-----------|--------------|
| synths.py | test_synths.py | All 5 synth engines + filter/envelope helpers |
| sequencer.py | test_sequencer.py | Pattern class, random/euclidean generation, rendering, delay |
| fx.py | test_fx.py | Reverb IR, convolution, compressor, stereo mixer |
| save_menu.py | test_save_menu.py | MIDI encoding, event building, file writing |
| audio_engine.py | test_audio_engine.py | write_wav_file (with tmp_path) |

### Out of scope (GUI-bound, not unit-testable)

gui.py, seq_canvas.py, matrix_editor.py, knob_panel.py, param_panel.py, piano_grid.py, main.py

## Structure

```
tests/
├── conftest.py          # Shared fixtures (Pattern, sample rate, BPM)
├── test_synths.py       # All 5 synth engines + helper functions
├── test_sequencer.py    # Pattern class, random/euclidean generation, rendering
├── test_fx.py           # Reverb IR, convolution, compressor, mixer
├── test_save_menu.py    # MIDI encoding, event building, file writing
└── test_audio_engine.py # write_wav_file (mocked I/O)
```

## Test Details

### test_synths.py

For each of `synth_kick`, `synth_snare`, `synth_hihat`, `synth_clap`, `synth_bass`:
- Output is a numpy array of correct length
- Output is normalized (peak <= 1.0)
- No NaN or Inf values
- Output changes when key parameters change (e.g. different pitch, decay)

Helper function tests:
- `_lp`, `_hp`, `_bp` — filter frequency response correctness
- `_env_exp` — exponential decay shape verification
- `_pink` — pink noise spectral characteristics
- `_norm` — normalization to [-1, 1]

### test_sequencer.py

- `random_pattern()` — correct length, boolean content, density roughly matches requested
- `euclidean_pattern()` — verified against known patterns (e.g. 3 pulses in 8 steps = `[1,0,0,1,0,0,1,0]`)
- `Pattern` class — initialization defaults, `randomize()` produces valid state, `randomize_sound()` stays within parameter ranges
- `render_pattern()` — output shape matches expected sample count, stereo output, no NaN
- `_apply_delay()` — output length preserved, feedback decay over time

### test_fx.py

- `make_reverb_ir()` — correct length for given RT60, decays to near-zero, deterministic with same seed
- `apply_reverb()` — dry signal preserved at wet=0, output length correct
- `compress()` — loud signal reduced, quiet signal unchanged, attack/release behavior
- `mix_channels()` — correct stereo summing, channel count

### test_save_menu.py

- `_var_len()` — known MIDI variable-length encodings (0 -> `[0]`, 127 -> `[127]`, 128 -> `[0x81, 0x00]`)
- `_midi_note()` — correct event bytes for note on/off
- `build_drum_midi_events()` — events generated for active steps, correct channel (10)
- `build_bass_midi_events()` — correct note mapping from pattern pitches
- `_write_midi()` — produces valid MIDI file header (write to temp file, verify bytes)

### test_audio_engine.py

- `write_wav_file()` — creates valid WAV file at given path, correct sample rate, correct bit depth (uses pytest `tmp_path` fixture)

## Shared Fixtures (conftest.py)

- `sample_rate` — 44100
- `bpm` — 120
- `default_pattern` — a `Pattern()` instance with known state for deterministic tests
- `one_bar_samples` — precomputed sample count for one bar at 120 BPM

## Framework & Dependencies

- **pytest** added to `requirements.txt`
- **numpy.testing** for array comparisons
- No additional test dependencies needed (scipy already in requirements)

## Performance

Full audio renders are acceptable — correctness over speed. No slow-test markers needed.

## Documentation

A `docs/testing.md` file will describe:
- How to install test dependencies
- How to run the full suite
- How to run individual test files
- Project test philosophy and coverage goals