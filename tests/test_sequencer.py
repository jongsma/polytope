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
        assert p.steps["kick"][0] is True
        assert p.velocities["kick"][0] == 1.0

    def test_randomize_sound_stays_in_range(self):
        p = Pattern()
        p.randomize_sound("kick")
        for param, (lo, hi) in PARAM_RANGES["kick"].items():
            val = p.params["kick"][param]
            assert lo <= val <= hi, f"kick.{param}={val} outside [{lo},{hi}]"

    def test_randomize_sound_uses_musical_ranges(self):
        p = Pattern()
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


class TestBarSamples:
    def test_120_bpm(self):
        expected = int(round(SR * 2.0))
        assert bar_samples(120.0) == expected

    def test_60_bpm(self):
        expected = int(round(SR * 4.0))
        assert bar_samples(60.0) == expected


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
        dry[:SR // 4] = 0.5
        delay_params = {"time_ratio": 0.5, "feedback": 0.35, "wet": 0.25}
        _apply_delay(mix, 120.0, delay_params, dry, send=1.0)
        delay_samples = int(SR * 0.5 * 60.0 / 120.0)
        assert np.max(np.abs(mix[delay_samples:])) > 0

    def test_feedback_decays(self):
        n = SR * 4
        mix = np.zeros(n, dtype=np.float32)
        dry = np.zeros(n, dtype=np.float32)
        dry[:1000] = 1.0
        delay_params = {"time_ratio": 0.5, "feedback": 0.5, "wet": 1.0}
        _apply_delay(mix, 120.0, delay_params, dry, send=1.0)
        quarter = n // 4
        first_quarter = np.max(np.abs(mix[:quarter]))
        last_quarter = np.max(np.abs(mix[3 * quarter:]))
        assert last_quarter < first_quarter


class TestRenderPattern:
    def test_output_shape(self, active_pattern, bpm):
        result = render_pattern(active_pattern, bpm=bpm)
        expected_len = bar_samples(bpm)
        assert result.shape == (expected_len, 2)

    def test_output_dtype(self, active_pattern, bpm):
        result = render_pattern(active_pattern, bpm=bpm)
        assert result.dtype == np.float32

    def test_stereo_channels_equal(self, active_pattern, bpm):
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
        result = render_pattern(default_pattern, bpm=bpm)
        assert np.max(np.abs(result)) < 0.01


class TestPatternDeepcopy:
    def test_deepcopy_is_independent(self):
        """Mutations to a deepcopy must not affect the original."""
        import copy
        original = Pattern()
        original.steps["kick"][0] = True
        original.params["kick"]["body_freq"] = 52.0

        snap = copy.deepcopy(original)

        # Mutate the copy
        snap.steps["kick"][0] = False
        snap.params["kick"]["body_freq"] = 999.0

        # Original is unchanged
        assert original.steps["kick"][0] is True
        assert original.params["kick"]["body_freq"] == 52.0
