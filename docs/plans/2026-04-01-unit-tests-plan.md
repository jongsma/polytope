# Unit Test Suite Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Create a comprehensive pytest test suite covering all pure-logic modules in Groovy Box for refactoring safety and correctness validation.

**Architecture:** One test file per source module in a `tests/` directory. Shared fixtures in `conftest.py`. pytest as test runner. No GUI or audio I/O testing.

**Tech Stack:** pytest, numpy, numpy.testing, scipy

---

## File Structure

```
tests/
├── conftest.py          # Shared fixtures: Pattern, sample rate, BPM, helpers
├── test_synths.py       # synth_kick/snare/hihat/clap/bass + primitives
├── test_sequencer.py    # Pattern class, random/euclidean, render_pattern, _apply_delay
├── test_fx.py           # make_reverb_ir, apply_reverb, compress, mix_channels
├── test_save_menu.py    # _var_len, _midi_note, _write_midi, build_*_midi_events
└── test_audio_engine.py # write_wav_file
docs/
└── testing.md           # Test infrastructure documentation
```

Also modifies: `requirements.txt` (add pytest)

---

### Task 1: Project setup — pytest dependency and test directory

**Files:**
- Modify: `requirements.txt`
- Create: `tests/__init__.py`
- Create: `tests/conftest.py`

- [ ] **Step 1: Add pytest to requirements.txt**

Add a "Testing" section at the end of `requirements.txt`:

```
# Testing
pytest>=7.0.0
```

- [ ] **Step 2: Create tests directory with __init__.py**

Create an empty `tests/__init__.py`:

```python
```

- [ ] **Step 3: Create conftest.py with shared fixtures**

```python
import pytest
import numpy as np
from sequencer import Pattern, TRACKS, STEPS, SR, bar_samples


@pytest.fixture
def sample_rate():
    return 44100


@pytest.fixture
def bpm():
    return 120.0


@pytest.fixture
def default_pattern():
    """A Pattern with default state (no randomization)."""
    return Pattern()


@pytest.fixture
def active_pattern():
    """A Pattern with at least one hit per track for rendering tests."""
    p = Pattern()
    for track in TRACKS:
        p.steps[track][0] = True
        p.velocities[track][0] = 0.8
    return p


@pytest.fixture
def one_bar_samples(bpm):
    return bar_samples(bpm)
```

- [ ] **Step 4: Run pytest to verify setup**

Run: `pytest tests/ -v`
Expected: "no tests ran" with exit code 5 (no tests collected), no import errors.

- [ ] **Step 5: Commit**

```bash
git add requirements.txt tests/__init__.py tests/conftest.py
git commit -m "test: add pytest dependency and test infrastructure"
```

---

### Task 2: test_synths.py — primitive helper functions

**Files:**
- Create: `tests/test_synths.py`

- [ ] **Step 1: Write tests for _norm**

```python
import numpy as np
import numpy.testing as npt
from synths import _norm, _env_exp, _pink, _lp, _hp, _bp, _asymm, _fold, _ks_fast, SR


class TestNorm:
    def test_normalizes_to_unit_range(self):
        sig = np.array([0.0, 2.0, -3.0, 1.0], dtype=np.float32)
        result = _norm(sig)
        assert np.max(np.abs(result)) <= 1.0 + 1e-6

    def test_preserves_shape(self):
        sig = np.random.randn(1000).astype(np.float32) * 5
        result = _norm(sig)
        assert result.shape == sig.shape

    def test_silent_signal_unchanged(self):
        sig = np.zeros(100, dtype=np.float32)
        result = _norm(sig)
        npt.assert_array_equal(result, sig)

    def test_output_dtype_float32(self):
        sig = np.array([1.0, -2.0], dtype=np.float64)
        result = _norm(sig)
        assert result.dtype == np.float32
```

- [ ] **Step 2: Write tests for _env_exp**

```python
class TestEnvExp:
    def test_starts_at_one(self):
        env = _env_exp(1000, decay=0.1)
        assert abs(env[0] - 1.0) < 1e-5

    def test_decays_over_time(self):
        env = _env_exp(SR, decay=0.1)
        assert env[-1] < env[0]

    def test_shorter_decay_falls_faster(self):
        fast = _env_exp(SR, decay=0.05)
        slow = _env_exp(SR, decay=0.5)
        # At the midpoint, fast decay should be lower
        mid = SR // 2
        assert fast[mid] < slow[mid]

    def test_output_length(self):
        n = 2048
        env = _env_exp(n, decay=0.2)
        assert len(env) == n

    def test_output_dtype_float32(self):
        env = _env_exp(100, decay=0.1)
        assert env.dtype == np.float32
```

- [ ] **Step 3: Write tests for _pink**

```python
class TestPink:
    def test_output_length(self):
        n = 4096
        result = _pink(n)
        assert len(result) == n

    def test_output_dtype_float32(self):
        result = _pink(1000)
        assert result.dtype == np.float32

    def test_no_nan_or_inf(self):
        result = _pink(4096)
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))

    def test_roughly_zero_mean(self):
        result = _pink(44100)
        assert abs(np.mean(result)) < 0.5
```

- [ ] **Step 4: Write tests for filters (_lp, _hp, _bp)**

```python
class TestFilters:
    def test_lp_attenuates_high_frequencies(self):
        """Low-pass at 1000 Hz should attenuate a 5000 Hz sine."""
        t = np.arange(SR, dtype=np.float32) / SR
        high_sine = np.sin(2 * np.pi * 5000 * t).astype(np.float32)
        filtered = _lp(high_sine, cutoff=1000)
        # RMS of filtered should be much lower than original
        assert np.std(filtered) < np.std(high_sine) * 0.3

    def test_hp_attenuates_low_frequencies(self):
        """High-pass at 5000 Hz should attenuate a 100 Hz sine."""
        t = np.arange(SR, dtype=np.float32) / SR
        low_sine = np.sin(2 * np.pi * 100 * t).astype(np.float32)
        filtered = _hp(low_sine, cutoff=5000)
        assert np.std(filtered) < np.std(low_sine) * 0.3

    def test_bp_passes_center_frequency(self):
        """Band-pass 900-1100 Hz should pass a 1000 Hz sine."""
        t = np.arange(SR, dtype=np.float32) / SR
        sine_1k = np.sin(2 * np.pi * 1000 * t).astype(np.float32)
        filtered = _bp(sine_1k, lo=900, hi=1100)
        # Should retain most energy
        assert np.std(filtered) > np.std(sine_1k) * 0.5

    def test_bp_rejects_out_of_band(self):
        """Band-pass 900-1100 Hz should reject a 5000 Hz sine."""
        t = np.arange(SR, dtype=np.float32) / SR
        sine_5k = np.sin(2 * np.pi * 5000 * t).astype(np.float32)
        filtered = _bp(sine_5k, lo=900, hi=1100)
        assert np.std(filtered) < np.std(sine_5k) * 0.3

    def test_filter_output_dtype(self):
        sig = np.random.randn(1000).astype(np.float32)
        assert _lp(sig, 2000).dtype == np.float32
        assert _hp(sig, 200).dtype == np.float32
        assert _bp(sig, 200, 2000).dtype == np.float32
```

- [ ] **Step 5: Write tests for _asymm and _fold**

```python
class TestAsymm:
    def test_output_shape_preserved(self):
        sig = np.random.randn(1000).astype(np.float32)
        result = _asymm(sig, drive=2.0, asym=0.3)
        assert result.shape == sig.shape

    def test_output_dtype_float32(self):
        sig = np.random.randn(100).astype(np.float32)
        assert _asymm(sig).dtype == np.float32

    def test_no_nan_or_inf(self):
        sig = np.random.randn(1000).astype(np.float32) * 10
        result = _asymm(sig, drive=5.0, asym=0.8)
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))


class TestFold:
    def test_output_bounded(self):
        sig = np.array([0.0, 0.5, 1.0, 1.5, 2.0, -1.5], dtype=np.float32)
        result = _fold(sig, drive=1.5)
        assert np.max(np.abs(result)) <= 2.01

    def test_output_dtype_float32(self):
        sig = np.random.randn(100).astype(np.float32)
        assert _fold(sig).dtype == np.float32
```

- [ ] **Step 6: Write tests for _ks_fast**

```python
class TestKsFast:
    def test_output_length(self):
        n = 22050
        result = _ks_fast(440.0, n)
        assert len(result) == n

    def test_sub_bass_additive_path(self):
        """Frequencies below 80 Hz use additive synthesis."""
        result = _ks_fast(40.0, SR)
        assert len(result) == SR
        assert not np.any(np.isnan(result))

    def test_high_freq_ks_path(self):
        """Frequencies above 80 Hz use Karplus-Strong IIR."""
        result = _ks_fast(440.0, SR)
        assert len(result) == SR
        assert not np.any(np.isnan(result))

    def test_no_nan_or_inf(self):
        for freq in [30.0, 80.0, 200.0, 1000.0]:
            result = _ks_fast(freq, SR // 2)
            assert not np.any(np.isnan(result)), f"NaN at freq={freq}"
            assert not np.any(np.isinf(result)), f"Inf at freq={freq}"
```

- [ ] **Step 7: Run tests**

Run: `pytest tests/test_synths.py -v`
Expected: All tests pass.

- [ ] **Step 8: Commit**

```bash
git add tests/test_synths.py
git commit -m "test: add tests for synth primitive helpers"
```

---

### Task 3: test_synths.py — synthesis engines

**Files:**
- Modify: `tests/test_synths.py`

- [ ] **Step 1: Write tests for synth_kick**

Append to `tests/test_synths.py`:

```python
from synths import synth_kick, synth_snare, synth_hihat, synth_clap, synth_bass


class TestSynthKick:
    def test_output_length(self):
        result = synth_kick(duration=0.55)
        expected_len = int(SR * 0.55)
        assert len(result) == expected_len

    def test_normalized(self):
        result = synth_kick()
        assert np.max(np.abs(result)) <= 1.0 + 1e-5

    def test_no_nan_or_inf(self):
        result = synth_kick()
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))

    def test_dtype_float32(self):
        result = synth_kick()
        assert result.dtype == np.float32

    def test_velocity_scales_output(self):
        loud = synth_kick(velocity=1.0)
        quiet = synth_kick(velocity=0.3)
        assert np.max(np.abs(quiet)) < np.max(np.abs(loud))

    def test_different_params_different_output(self):
        a = synth_kick(body_freq=40.0)
        b = synth_kick(body_freq=100.0)
        assert not np.array_equal(a, b)
```

- [ ] **Step 2: Write tests for synth_snare**

```python
class TestSynthSnare:
    def test_output_length(self):
        result = synth_snare(duration=0.32)
        assert len(result) == int(SR * 0.32)

    def test_normalized(self):
        result = synth_snare()
        assert np.max(np.abs(result)) <= 1.0 + 1e-5

    def test_no_nan_or_inf(self):
        result = synth_snare()
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))

    def test_dtype_float32(self):
        assert synth_snare().dtype == np.float32

    def test_velocity_scales_output(self):
        loud = synth_snare(velocity=1.0)
        quiet = synth_snare(velocity=0.3)
        assert np.max(np.abs(quiet)) < np.max(np.abs(loud))
```

- [ ] **Step 3: Write tests for synth_hihat**

```python
class TestSynthHihat:
    def test_output_no_nan(self):
        result = synth_hihat()
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))

    def test_normalized(self):
        result = synth_hihat()
        assert np.max(np.abs(result)) <= 1.0 + 1e-5

    def test_dtype_float32(self):
        assert synth_hihat().dtype == np.float32

    def test_short_decay_shorter_output(self):
        short = synth_hihat(decay=0.01)
        long = synth_hihat(decay=0.15)
        assert len(short) < len(long)

    def test_velocity_scales_output(self):
        loud = synth_hihat(velocity=1.0)
        quiet = synth_hihat(velocity=0.3)
        assert np.max(np.abs(quiet)) < np.max(np.abs(loud))
```

- [ ] **Step 4: Write tests for synth_clap**

```python
class TestSynthClap:
    def test_output_length(self):
        result = synth_clap(duration=0.28)
        assert len(result) == int(SR * 0.28)

    def test_normalized(self):
        result = synth_clap()
        assert np.max(np.abs(result)) <= 1.0 + 1e-5

    def test_no_nan_or_inf(self):
        result = synth_clap()
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))

    def test_dtype_float32(self):
        assert synth_clap().dtype == np.float32

    def test_more_layers_different_output(self):
        a = synth_clap(n_layers=2)
        b = synth_clap(n_layers=7)
        assert not np.array_equal(a, b)
```

- [ ] **Step 5: Write tests for synth_bass**

```python
class TestSynthBass:
    def test_output_length(self):
        result = synth_bass(duration=0.55)
        assert len(result) == int(SR * 0.55)

    def test_normalized(self):
        result = synth_bass()
        assert np.max(np.abs(result)) <= 1.0 + 1e-5

    def test_no_nan_or_inf(self):
        result = synth_bass()
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))

    def test_dtype_float32(self):
        assert synth_bass().dtype == np.float32

    def test_different_notes_different_output(self):
        a = synth_bass(note_hz=65.41)
        b = synth_bass(note_hz=130.81)
        assert not np.array_equal(a, b)

    def test_velocity_scales_output(self):
        loud = synth_bass(velocity=1.0)
        quiet = synth_bass(velocity=0.3)
        assert np.max(np.abs(quiet)) < np.max(np.abs(loud))
```

- [ ] **Step 6: Run tests**

Run: `pytest tests/test_synths.py -v`
Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
git add tests/test_synths.py
git commit -m "test: add tests for all synthesis engines"
```

---

### Task 4: test_sequencer.py — pattern generation and Pattern class

**Files:**
- Create: `tests/test_sequencer.py`

- [ ] **Step 1: Write tests for random_pattern and euclidean_pattern**

```python
import numpy as np
from sequencer import (
    random_pattern, euclidean_pattern, Pattern, TRACKS, STEPS, SR,
    bar_samples, render_pattern, _apply_delay, DEFAULT_PARAMS, PARAM_RANGES,
    MUSICAL_RANGES, BASS_NOTE_NAMES,
)


class TestRandomPattern:
    def test_returns_list_of_booleans(self):
        pat = random_pattern(density=0.5)
        assert len(pat) == STEPS
        assert all(isinstance(x, (bool, np.bool_)) for x in pat)

    def test_custom_step_count(self):
        pat = random_pattern(density=0.5, steps=8)
        assert len(pat) == 8

    def test_zero_density_all_false(self):
        pat = random_pattern(density=0.0)
        assert not any(pat)

    def test_full_density_all_true(self):
        pat = random_pattern(density=1.0)
        assert all(pat)


class TestEuclideanPattern:
    def test_known_pattern_3_8(self):
        pat = euclidean_pattern(3, 8)
        assert sum(pat) == 3
        assert len(pat) == 8

    def test_known_pattern_4_16(self):
        pat = euclidean_pattern(4, 16)
        assert sum(pat) == 4
        assert len(pat) == 16
        # Pulses should be evenly spaced
        indices = [i for i, v in enumerate(pat) if v]
        gaps = [indices[i+1] - indices[i] for i in range(len(indices)-1)]
        assert all(g == 4 for g in gaps)

    def test_zero_pulses_all_false(self):
        pat = euclidean_pattern(0, 16)
        assert not any(pat)

    def test_full_pulses_all_true(self):
        pat = euclidean_pattern(16, 16)
        assert all(pat)

    def test_more_pulses_than_steps(self):
        pat = euclidean_pattern(20, 16)
        assert all(pat)
        assert len(pat) == 16
```

- [ ] **Step 2: Write tests for Pattern class**

```python
class TestPattern:
    def test_default_initialization(self):
        p = Pattern()
        for track in TRACKS:
            assert len(p.steps[track]) == STEPS
            assert all(s is False for s in p.steps[track])
            assert len(p.velocities[track]) == STEPS
            assert all(v == 1.0 for v in p.velocities[track])
        assert len(p.bass_notes) == STEPS
        assert all(n == "C2" for n in p.bass_notes)

    def test_randomize_activates_steps(self):
        p = Pattern()
        p.randomize()
        # At minimum kick step 0 is always True
        assert p.steps["kick"][0] is True
        assert p.velocities["kick"][0] == 1.0

    def test_randomize_sound_stays_in_range(self):
        p = Pattern()
        p.randomize_sound("kick")
        for param, (lo, hi) in PARAM_RANGES["kick"].items():
            val = p.params["kick"][param]
            assert lo <= val <= hi, f"kick.{param}={val} outside [{lo},{hi}]"

    def test_randomize_sound_uses_musical_ranges(self):
        """Values should fall within MUSICAL_RANGES, which is a subset of PARAM_RANGES."""
        p = Pattern()
        # Run many times to check range statistically
        for _ in range(50):
            p.randomize_sound("snare")
            for param in MUSICAL_RANGES["snare"]:
                mlo, mhi = MUSICAL_RANGES["snare"][param]
                val = p.params["snare"][param]
                assert mlo <= val <= mhi, f"snare.{param}={val} outside musical [{mlo},{mhi}]"

    def test_set_rev_steps_all(self):
        p = Pattern()
        p.set_rev_steps_all("kick", 0.25)
        assert all(v == 0.25 for v in p.rev_steps["kick"])

    def test_set_dly_steps_all(self):
        p = Pattern()
        p.set_dly_steps_all("snare", 0.5)
        assert all(v == 0.5 for v in p.dly_steps["snare"])

    def test_randomize_velocities_only_active_steps(self):
        p = Pattern()
        p.steps["kick"] = [True, False] * (STEPS // 2)
        p.randomize_velocities("kick", v_min=0.4, v_max=1.0)
        for i in range(STEPS):
            if p.steps["kick"][i]:
                assert 0.4 <= p.velocities["kick"][i] <= 1.0
            else:
                assert p.velocities["kick"][i] == 0.8

    def test_randomize_bass_pitch_valid_notes(self):
        p = Pattern()
        p.randomize_bass_pitch()
        for note in p.bass_notes:
            assert note in BASS_NOTE_NAMES
```

- [ ] **Step 3: Run tests**

Run: `pytest tests/test_sequencer.py -v`
Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
git add tests/test_sequencer.py
git commit -m "test: add tests for pattern generation and Pattern class"
```

---

### Task 5: test_sequencer.py — render_pattern, _apply_delay, bar_samples

**Files:**
- Modify: `tests/test_sequencer.py`

- [ ] **Step 1: Write tests for bar_samples**

Append to `tests/test_sequencer.py`:

```python
class TestBarSamples:
    def test_120_bpm(self):
        # At 120 BPM: beat=0.5s, step=0.125s, bar=16*0.125=2.0s
        expected = int(round(SR * 2.0))
        assert bar_samples(120.0) == expected

    def test_60_bpm(self):
        # At 60 BPM: beat=1.0s, step=0.25s, bar=16*0.25=4.0s
        expected = int(round(SR * 4.0))
        assert bar_samples(60.0) == expected
```

- [ ] **Step 2: Write tests for _apply_delay**

```python
class TestApplyDelay:
    def test_zero_send_no_change(self):
        mix = np.zeros(SR, dtype=np.float32)
        dry = np.ones(SR, dtype=np.float32) * 0.5
        delay_params = {"time_ratio": 0.5, "feedback": 0.35, "wet": 0.25}
        mix_before = mix.copy()
        _apply_delay(mix, 120.0, delay_params, dry, send=0.0)
        np.testing.assert_array_equal(mix, mix_before)

    def test_nonzero_send_adds_signal(self):
        n = SR * 2
        mix = np.zeros(n, dtype=np.float32)
        dry = np.zeros(n, dtype=np.float32)
        dry[:SR // 4] = 0.5  # short impulse
        delay_params = {"time_ratio": 0.5, "feedback": 0.35, "wet": 0.25}
        _apply_delay(mix, 120.0, delay_params, dry, send=1.0)
        # Mix should have non-zero content after the delay time
        delay_samples = int(SR * 0.5 * 60.0 / 120.0)
        assert np.max(np.abs(mix[delay_samples:])) > 0

    def test_feedback_decays(self):
        n = SR * 4
        mix = np.zeros(n, dtype=np.float32)
        dry = np.zeros(n, dtype=np.float32)
        dry[:1000] = 1.0
        delay_params = {"time_ratio": 0.5, "feedback": 0.5, "wet": 1.0}
        _apply_delay(mix, 120.0, delay_params, dry, send=1.0)
        # Energy should decrease over time (feedback < 1)
        quarter = n // 4
        first_quarter = np.max(np.abs(mix[:quarter]))
        last_quarter = np.max(np.abs(mix[3 * quarter:]))
        assert last_quarter < first_quarter
```

- [ ] **Step 3: Write tests for render_pattern**

```python
class TestRenderPattern:
    def test_output_shape(self, active_pattern, bpm):
        result = render_pattern(active_pattern, bpm=bpm)
        expected_len = bar_samples(bpm)
        assert result.shape == (expected_len, 2)

    def test_output_dtype(self, active_pattern, bpm):
        result = render_pattern(active_pattern, bpm=bpm)
        assert result.dtype == np.float32

    def test_stereo_channels_equal(self, active_pattern, bpm):
        """Output is mono duplicated to stereo, so channels should be equal."""
        result = render_pattern(active_pattern, bpm=bpm)
        np.testing.assert_array_equal(result[:, 0], result[:, 1])

    def test_no_nan_or_inf(self, active_pattern, bpm):
        result = render_pattern(active_pattern, bpm=bpm)
        assert not np.any(np.isnan(result))
        assert not np.any(np.isinf(result))

    def test_output_clipped(self, active_pattern, bpm):
        result = render_pattern(active_pattern, bpm=bpm)
        assert np.max(np.abs(result)) <= 0.98 + 1e-5

    def test_silent_pattern_near_silent(self, default_pattern, bpm):
        """A pattern with no active steps should produce near-silence."""
        result = render_pattern(default_pattern, bpm=bpm)
        assert np.max(np.abs(result)) < 0.01
```

- [ ] **Step 4: Run tests**

Run: `pytest tests/test_sequencer.py -v`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add tests/test_sequencer.py
git commit -m "test: add tests for render_pattern, _apply_delay, bar_samples"
```

---

### Task 6: test_fx.py

**Files:**
- Create: `tests/test_fx.py`

- [ ] **Step 1: Write tests for make_reverb_ir**

```python
import numpy as np
import numpy.testing as npt
from fx import make_reverb_ir, apply_reverb, compress, mix_channels, SR


class TestMakeReverbIR:
    def test_output_length(self):
        ir = make_reverb_ir(rt60=0.8, pre_delay_ms=12)
        expected_len = int(SR * 0.8) + int(SR * 12 / 1000)
        assert len(ir) == expected_len

    def test_deterministic_with_same_seed(self):
        ir1 = make_reverb_ir(rt60=0.5, seed=42)
        ir2 = make_reverb_ir(rt60=0.5, seed=42)
        npt.assert_array_equal(ir1, ir2)

    def test_different_seed_different_output(self):
        ir1 = make_reverb_ir(rt60=0.5, seed=42)
        ir2 = make_reverb_ir(rt60=0.5, seed=99)
        assert not np.array_equal(ir1, ir2)

    def test_normalized(self):
        ir = make_reverb_ir(rt60=1.0)
        assert np.max(np.abs(ir)) <= 1.0 + 1e-5

    def test_dtype_float32(self):
        ir = make_reverb_ir()
        assert ir.dtype == np.float32

    def test_decays_toward_zero(self):
        ir = make_reverb_ir(rt60=1.0, pre_delay_ms=0)
        # Last 10% should have lower energy than first 10%
        n = len(ir)
        first_energy = np.mean(ir[:n // 10] ** 2)
        last_energy = np.mean(ir[-n // 10:] ** 2)
        assert last_energy < first_energy
```

- [ ] **Step 2: Write tests for apply_reverb**

```python
class TestApplyReverb:
    def test_zero_wet_returns_original(self):
        sig = np.random.randn(SR).astype(np.float32)
        result = apply_reverb(sig, wet=0.0)
        npt.assert_array_equal(result, sig)

    def test_output_length_matches_input(self):
        sig = np.random.randn(SR).astype(np.float32)
        ir = make_reverb_ir(rt60=0.5)
        result = apply_reverb(sig, wet=0.3, ir=ir)
        assert len(result) == len(sig)

    def test_output_dtype_float32(self):
        sig = np.random.randn(SR).astype(np.float32)
        ir = make_reverb_ir(rt60=0.5)
        result = apply_reverb(sig, wet=0.3, ir=ir)
        assert result.dtype == np.float32

    def test_wet_adds_reverb_tail(self):
        """A short impulse with reverb should have energy after the impulse."""
        sig = np.zeros(SR, dtype=np.float32)
        sig[0] = 1.0  # impulse
        ir = make_reverb_ir(rt60=0.5)
        result = apply_reverb(sig, wet=0.5, ir=ir)
        # Tail should have some energy
        tail_energy = np.max(np.abs(result[SR // 4:]))
        assert tail_energy > 0.001
```

- [ ] **Step 3: Write tests for compress**

```python
class TestCompress:
    def test_quiet_signal_unchanged(self):
        """Signal below threshold should be essentially unchanged."""
        sig = np.sin(np.linspace(0, 100, SR)).astype(np.float32) * 0.1
        result = compress(sig, threshold=0.6)
        npt.assert_allclose(result, sig, atol=0.01)

    def test_loud_signal_reduced(self):
        """Signal above threshold should have reduced peak."""
        sig = np.sin(np.linspace(0, 100, SR)).astype(np.float32) * 0.9
        result = compress(sig, threshold=0.3, ratio=4.0)
        assert np.max(np.abs(result)) < np.max(np.abs(sig))

    def test_output_length(self):
        sig = np.random.randn(SR).astype(np.float32)
        result = compress(sig)
        assert len(result) == len(sig)
```

- [ ] **Step 4: Write tests for mix_channels**

```python
class TestMixChannels:
    def test_empty_returns_silence(self):
        result = mix_channels({})
        assert result.shape == (SR, 2)
        npt.assert_array_equal(result, np.zeros((SR, 2), dtype=np.float32))

    def test_single_channel(self):
        audio = np.ones(1000, dtype=np.float32) * 0.5
        result = mix_channels({"a": (audio, 1.0)})
        assert result.shape == (1000, 2)
        npt.assert_allclose(result[:, 0], audio)
        npt.assert_allclose(result[:, 1], audio)

    def test_gain_applied(self):
        audio = np.ones(1000, dtype=np.float32)
        result = mix_channels({"a": (audio, 0.5)})
        npt.assert_allclose(result[:, 0], 0.5, atol=1e-6)

    def test_multiple_channels_summed(self):
        a = np.ones(1000, dtype=np.float32) * 0.3
        b = np.ones(1000, dtype=np.float32) * 0.2
        result = mix_channels({"a": (a, 1.0), "b": (b, 1.0)})
        npt.assert_allclose(result[:, 0], 0.5, atol=1e-6)

    def test_stereo_output_dtype(self):
        audio = np.ones(100, dtype=np.float32)
        result = mix_channels({"a": (audio, 1.0)})
        assert result.dtype == np.float32
```

- [ ] **Step 5: Run tests**

Run: `pytest tests/test_fx.py -v`
Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add tests/test_fx.py
git commit -m "test: add tests for fx module (reverb, compressor, mixer)"
```

---

### Task 7: test_save_menu.py — MIDI functions

**Files:**
- Create: `tests/test_save_menu.py`

- [ ] **Step 1: Write tests for _var_len**

```python
import struct
import numpy as np
from save_menu import _var_len, _midi_note, _write_midi, build_drum_midi_events, build_bass_midi_events
from sequencer import Pattern, STEPS, TRACKS


class TestVarLen:
    def test_zero(self):
        assert _var_len(0) == bytes([0x00])

    def test_127(self):
        assert _var_len(127) == bytes([0x7F])

    def test_128(self):
        assert _var_len(128) == bytes([0x81, 0x00])

    def test_255(self):
        assert _var_len(255) == bytes([0x81, 0x7F])

    def test_16383(self):
        # 16383 = 0x3FFF -> 0xFF, 0x7F
        assert _var_len(16383) == bytes([0xFF, 0x7F])

    def test_480(self):
        # 480 = 0x01E0 -> 0x83, 0x60
        assert _var_len(480) == bytes([0x83, 0x60])
```

- [ ] **Step 2: Write tests for _midi_note**

```python
class TestMidiNote:
    def test_note_on_channel_9(self):
        result = _midi_note(0, 36, 100, channel=9, on=True)
        # Delta=0 (1 byte) + status 0x99 + note 36 + vel 100
        assert result == bytes([0x00, 0x99, 36, 100])

    def test_note_off_channel_9(self):
        result = _midi_note(0, 36, 0, channel=9, on=False)
        assert result == bytes([0x00, 0x89, 36, 0])

    def test_note_on_channel_0(self):
        result = _midi_note(0, 60, 80, channel=0, on=True)
        assert result == bytes([0x00, 0x90, 60, 80])

    def test_nonzero_delta(self):
        result = _midi_note(120, 36, 100, channel=9, on=True)
        expected_delta = _var_len(120)
        assert result[:len(expected_delta)] == expected_delta
        assert result[len(expected_delta):] == bytes([0x99, 36, 100])
```

- [ ] **Step 3: Write tests for build_drum_midi_events**

```python
class TestBuildDrumMidiEvents:
    def test_returns_dict_of_tracks(self):
        p = Pattern()
        p.steps["kick"][0] = True
        result = build_drum_midi_events(p, bpm=120)
        assert "kick" in result
        assert isinstance(result["kick"], list)

    def test_no_events_for_empty_pattern(self):
        p = Pattern()
        result = build_drum_midi_events(p, bpm=120)
        for track, events in result.items():
            assert len(events) == 0

    def test_single_track_filter(self):
        p = Pattern()
        p.steps["kick"][0] = True
        p.steps["snare"][0] = True
        result = build_drum_midi_events(p, bpm=120, track="kick")
        assert "kick" in result
        assert "snare" not in result

    def test_events_generated_for_active_steps(self):
        p = Pattern()
        p.steps["kick"][0] = True
        p.steps["kick"][4] = True
        result = build_drum_midi_events(p, bpm=120)
        # 4 bars * 2 active steps * 2 events (on+off) = 16 events
        assert len(result["kick"]) == 16

    def test_bass_excluded_from_drums(self):
        p = Pattern()
        p.steps["bass"][0] = True
        result = build_drum_midi_events(p, bpm=120)
        assert "bass" not in result
```

- [ ] **Step 4: Write tests for build_bass_midi_events**

```python
class TestBuildBassMidiEvents:
    def test_returns_list(self):
        p = Pattern()
        p.steps["bass"][0] = True
        result = build_bass_midi_events(p, bpm=120)
        assert isinstance(result, list)

    def test_no_events_for_empty_pattern(self):
        p = Pattern()
        result = build_bass_midi_events(p, bpm=120)
        assert len(result) == 0

    def test_events_generated_for_active_steps(self):
        p = Pattern()
        p.steps["bass"][0] = True
        result = build_bass_midi_events(p, bpm=120)
        # 4 bars * 1 step * 2 events (on+off) = 8
        assert len(result) == 8

    def test_uses_channel_0(self):
        p = Pattern()
        p.steps["bass"][0] = True
        p.bass_notes[0] = "C2"
        result = build_bass_midi_events(p, bpm=120)
        # First event: delta + note_on on channel 0 (0x90)
        # Check that 0x90 appears in the first event bytes
        first_event = result[0]
        assert 0x90 in first_event
```

- [ ] **Step 5: Write tests for _write_midi**

```python
class TestWriteMidi:
    def test_creates_valid_midi_file(self, tmp_path):
        path = str(tmp_path / "test.mid")
        # Create a simple event: note on, then note off
        events = [
            _midi_note(0, 60, 100, channel=0, on=True),
            _midi_note(480, 60, 0, channel=0, on=False),
        ]
        _write_midi(path, [events], bpm=120)

        with open(path, "rb") as f:
            header = f.read(4)
            assert header == b"MThd"

    def test_file_contains_tempo_track(self, tmp_path):
        path = str(tmp_path / "test.mid")
        _write_midi(path, [[]], bpm=120)

        with open(path, "rb") as f:
            data = f.read()
            # Should contain MThd and at least 2 MTrk (tempo + 1 track)
            assert data.count(b"MTrk") == 2

    def test_correct_track_count(self, tmp_path):
        path = str(tmp_path / "test.mid")
        events_a = [_midi_note(0, 36, 100, on=True)]
        events_b = [_midi_note(0, 38, 100, on=True)]
        _write_midi(path, [events_a, events_b], bpm=120)

        with open(path, "rb") as f:
            data = f.read()
            # MThd + 1 tempo + 2 data tracks = 3 MTrk
            assert data.count(b"MTrk") == 3
```

- [ ] **Step 6: Run tests**

Run: `pytest tests/test_save_menu.py -v`
Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
git add tests/test_save_menu.py
git commit -m "test: add tests for MIDI export functions"
```

---

### Task 8: test_audio_engine.py

**Files:**
- Create: `tests/test_audio_engine.py`

- [ ] **Step 1: Write tests for write_wav_file**

```python
import wave
import numpy as np
from audio_engine import write_wav_file, SR


class TestWriteWavFile:
    def test_creates_file(self, tmp_path):
        path = str(tmp_path / "test.wav")
        audio = np.zeros((SR, 2), dtype=np.float32)
        write_wav_file(audio, path)
        assert (tmp_path / "test.wav").exists()

    def test_correct_sample_rate(self, tmp_path):
        path = str(tmp_path / "test.wav")
        audio = np.zeros((SR, 2), dtype=np.float32)
        write_wav_file(audio, path)
        with wave.open(path, "rb") as wf:
            assert wf.getframerate() == SR

    def test_correct_channels(self, tmp_path):
        path = str(tmp_path / "test.wav")
        audio = np.zeros((SR, 2), dtype=np.float32)
        write_wav_file(audio, path)
        with wave.open(path, "rb") as wf:
            assert wf.getnchannels() == 2

    def test_correct_sample_width(self, tmp_path):
        path = str(tmp_path / "test.wav")
        audio = np.zeros((SR, 2), dtype=np.float32)
        write_wav_file(audio, path)
        with wave.open(path, "rb") as wf:
            assert wf.getsampwidth() == 2  # 16-bit

    def test_correct_frame_count(self, tmp_path):
        path = str(tmp_path / "test.wav")
        n_frames = 22050
        audio = np.zeros((n_frames, 2), dtype=np.float32)
        write_wav_file(audio, path)
        with wave.open(path, "rb") as wf:
            assert wf.getnframes() == n_frames

    def test_custom_sample_rate(self, tmp_path):
        path = str(tmp_path / "test.wav")
        audio = np.zeros((1000, 2), dtype=np.float32)
        write_wav_file(audio, path, sr=48000)
        with wave.open(path, "rb") as wf:
            assert wf.getframerate() == 48000

    def test_nonsilent_audio_produces_nonzero_bytes(self, tmp_path):
        path = str(tmp_path / "test.wav")
        audio = np.ones((1000, 2), dtype=np.float32) * 0.5
        write_wav_file(audio, path)
        with wave.open(path, "rb") as wf:
            frames = wf.readframes(wf.getnframes())
            data = np.frombuffer(frames, dtype=np.int16)
            assert np.max(np.abs(data)) > 0
```

- [ ] **Step 2: Run tests**

Run: `pytest tests/test_audio_engine.py -v`
Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
git add tests/test_audio_engine.py
git commit -m "test: add tests for audio engine WAV writing"
```

---

### Task 9: Testing documentation

**Files:**
- Create: `docs/testing.md`

- [ ] **Step 1: Write testing documentation**

```markdown
# Testing — Groovy Box

## Setup

Install test dependencies:

```bash
pip install -r requirements.txt
```

pytest is included in `requirements.txt`.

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
```

- [ ] **Step 2: Commit**

```bash
git add docs/testing.md
git commit -m "docs: add testing documentation"
```

---

### Task 10: Final verification

- [ ] **Step 1: Run the full test suite**

Run: `pytest tests/ -v`
Expected: All tests pass with no errors.

- [ ] **Step 2: Verify test count**

Expected: ~70+ tests across 5 test files.
