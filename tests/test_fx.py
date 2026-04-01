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
        n = len(ir)
        first_energy = np.mean(ir[:n // 10] ** 2)
        last_energy = np.mean(ir[-n // 10:] ** 2)
        assert last_energy < first_energy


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
        sig = np.zeros(SR, dtype=np.float32)
        sig[0] = 1.0
        ir = make_reverb_ir(rt60=0.5)
        result = apply_reverb(sig, wet=0.5, ir=ir)
        tail_energy = np.max(np.abs(result[SR // 4:]))
        assert tail_energy > 0.001


class TestCompress:
    def test_quiet_signal_unchanged(self):
        sig = np.sin(np.linspace(0, 100, SR)).astype(np.float32) * 0.1
        result = compress(sig, threshold=0.6)
        npt.assert_allclose(result, sig, atol=0.01)

    def test_loud_signal_reduced(self):
        sig = np.sin(np.linspace(0, 100, SR)).astype(np.float32) * 0.9
        result = compress(sig, threshold=0.3, ratio=4.0)
        assert np.max(np.abs(result)) < np.max(np.abs(sig))

    def test_output_length(self):
        sig = np.random.randn(SR).astype(np.float32)
        result = compress(sig)
        assert len(result) == len(sig)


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
