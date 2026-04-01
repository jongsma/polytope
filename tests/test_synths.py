import numpy as np
import numpy.testing as npt
from synths import _norm, _env_exp, _pink, _lp, _hp, _bp, _asymm, _fold, _ks_fast, SR
from synths import synth_kick, synth_snare, synth_hihat, synth_clap, synth_bass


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
        mid = SR // 2
        assert fast[mid] < slow[mid]

    def test_output_length(self):
        n = 2048
        env = _env_exp(n, decay=0.2)
        assert len(env) == n

    def test_output_dtype_float32(self):
        env = _env_exp(100, decay=0.1)
        assert env.dtype == np.float32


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


class TestFilters:
    def test_lp_attenuates_high_frequencies(self):
        t = np.arange(SR, dtype=np.float32) / SR
        high_sine = np.sin(2 * np.pi * 5000 * t).astype(np.float32)
        filtered = _lp(high_sine, cutoff=1000)
        assert np.std(filtered) < np.std(high_sine) * 0.3

    def test_hp_attenuates_low_frequencies(self):
        t = np.arange(SR, dtype=np.float32) / SR
        low_sine = np.sin(2 * np.pi * 100 * t).astype(np.float32)
        filtered = _hp(low_sine, cutoff=5000)
        assert np.std(filtered) < np.std(low_sine) * 0.3

    def test_bp_passes_center_frequency(self):
        t = np.arange(SR, dtype=np.float32) / SR
        sine_1k = np.sin(2 * np.pi * 1000 * t).astype(np.float32)
        filtered = _bp(sine_1k, lo=900, hi=1100)
        assert np.std(filtered) > np.std(sine_1k) * 0.5

    def test_bp_rejects_out_of_band(self):
        t = np.arange(SR, dtype=np.float32) / SR
        sine_5k = np.sin(2 * np.pi * 5000 * t).astype(np.float32)
        filtered = _bp(sine_5k, lo=900, hi=1100)
        assert np.std(filtered) < np.std(sine_5k) * 0.3

    def test_filter_output_dtype(self):
        sig = np.random.randn(1000).astype(np.float32)
        assert _lp(sig, 2000).dtype == np.float32
        assert _hp(sig, 200).dtype == np.float32
        assert _bp(sig, 200, 2000).dtype == np.float32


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


class TestKsFast:
    def test_output_length(self):
        n = 22050
        result = _ks_fast(440.0, n)
        assert len(result) == n

    def test_sub_bass_additive_path(self):
        result = _ks_fast(40.0, SR)
        assert len(result) == SR
        assert not np.any(np.isnan(result))

    def test_high_freq_ks_path(self):
        result = _ks_fast(440.0, SR)
        assert len(result) == SR
        assert not np.any(np.isnan(result))

    def test_no_nan_or_inf(self):
        for freq in [30.0, 80.0, 200.0, 1000.0]:
            result = _ks_fast(freq, SR // 2)
            assert not np.any(np.isnan(result)), f"NaN at freq={freq}"
            assert not np.any(np.isinf(result)), f"Inf at freq={freq}"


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
