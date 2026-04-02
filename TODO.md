# TODO

## High Priority

- [ ] Add pattern save/load — all work is lost when the app closes
- [x] Split `gui.py` (63 KB) into smaller modules (transport, editor panels, sidebar, etc.)
- [x] Fix thread safety — shared `pattern` state between render thread and GUI needs explicit locks

## Medium Priority

- [ ] Add a button to clear the Canvas

- [x] Add unit tests for synthesis engines and sequencer logic
- [ ] Add type hints to function signatures for readability
- [x] Centralize hardcoded colors/fonts into a theme config

- [ ] More bars then one

- [ ] Drumfill function

- [ ] probability function step seq

- [ ] 32 & 64 steps per loop

- [ ] binary app

- [ ] DJ/drum FX — filter sweep, bit crusher, stutter, reverb tail fade

## Low Priority

- [ ] Add docstrings to core modules
- [ ] Make FFT buffer size user-configurable (currently fixed at 1024)
