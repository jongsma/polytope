# Testing — Groovy Box

## Setup

Install all dependencies including pytest:

```bash
pip install -r requirements.txt
```

## Running Tests

### Full test suite

```bash
pytest tests/ -v
```

### Individual test files

```bash
pytest tests/test_synths.py -v
pytest tests/test_sequencer.py -v
pytest tests/test_fx.py -v
pytest tests/test_save_menu.py -v
pytest tests/test_audio_engine.py -v
```

### Run a specific test class or function

```bash
pytest tests/test_synths.py::TestSynthKick -v
pytest tests/test_synths.py::TestSynthKick::test_output_length -v
```

### Filter tests by keyword

```bash
pytest tests/ -k "kick" -v
pytest tests/ -k "midi" -v
```

## Test Coverage

The test suite covers all pure-logic modules:

| Module | Test file | What's tested |
|--------|-----------|---------------|
| `synths.py` | `test_synths.py` | All 5 synth engines, filters, envelopes, noise, distortion |
| `sequencer.py` | `test_sequencer.py` | Pattern generation, Pattern class, render pipeline, delay |
| `fx.py` | `test_fx.py` | Reverb IR generation, convolution, compressor, stereo mixer |
| `save_menu.py` | `test_save_menu.py` | MIDI variable-length encoding, note events, file writing |
| `audio_engine.py` | `test_audio_engine.py` | WAV file writing (16-bit, dithered) |

GUI modules (`gui.py`, `seq_canvas.py`, `matrix_editor.py`, `knob_panel.py`, `param_panel.py`, `piano_grid.py`) are tightly coupled to tkinter and are not unit-tested.

## Writing New Tests

Tests follow a module-per-file structure. When adding tests:

1. Add tests to the corresponding `test_<module>.py` file
2. Use shared fixtures from `conftest.py` when appropriate
3. Test for: correct output shape/length, dtype, no NaN/Inf, normalization bounds, parameter sensitivity
