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
