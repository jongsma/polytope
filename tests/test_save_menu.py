import struct
import numpy as np
from gui.save_menu import _var_len, _midi_note, _write_midi, build_drum_midi_events, build_bass_midi_events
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
        assert _var_len(16383) == bytes([0xFF, 0x7F])

    def test_480(self):
        assert _var_len(480) == bytes([0x83, 0x60])


class TestMidiNote:
    def test_note_on_channel_9(self):
        result = _midi_note(0, 36, 100, channel=9, on=True)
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
        first_event = result[0]
        assert 0x90 in first_event


class TestWriteMidi:
    def test_creates_valid_midi_file(self, tmp_path):
        path = str(tmp_path / "test.mid")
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
            assert data.count(b"MTrk") == 2

    def test_correct_track_count(self, tmp_path):
        path = str(tmp_path / "test.mid")
        events_a = [_midi_note(0, 36, 100, on=True)]
        events_b = [_midi_note(0, 38, 100, on=True)]
        _write_midi(path, [events_a, events_b], bpm=120)
        with open(path, "rb") as f:
            data = f.read()
            assert data.count(b"MTrk") == 3