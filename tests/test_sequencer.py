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
