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
            assert wf.getsampwidth() == 2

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
