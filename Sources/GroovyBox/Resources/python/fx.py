"""
fx.py — Effects: Reverb (Freeverb-style IR), compressor, mixer
"""

import numpy as np
from scipy.signal import fftconvolve, butter, sosfilt

SR = 44100


# ─────────────────────────────────────────────
#  Reverb IR (Freeverb inspired)
# ─────────────────────────────────────────────

def make_reverb_ir(rt60=0.8, pre_delay_ms=12, diffusion=0.7, seed=42):
    """
    Synthetic room IR using filtered exponential noise.
    Similar approach to Freeverb's parallel comb + allpass network.
    """
    rng = np.random.default_rng(seed)
    length = int(SR * rt60)
    pre_delay = int(SR * pre_delay_ms / 1000)

    # Exponential noise decay
    t = np.arange(length)
    noise = rng.standard_normal(length)

    # Multiple comb-filter delays for diffusion
    comb_delays_ms = [29.7, 37.1, 41.1, 43.7, 47.1, 53.3, 59.9, 67.1]
    ir = np.zeros(length + pre_delay)

    for delay_ms in comb_delays_ms:
        delay_n = int(SR * delay_ms / 1000)
        comb = np.zeros(length)
        comb[::delay_n] = rng.standard_normal(length // delay_n + 1)[:length // delay_n + 1][
            :len(comb[::delay_n])
        ]
        comb *= np.exp(-6.9 * t / length) * diffusion
        ir[pre_delay: pre_delay + length] += comb

    # Lowpass to simulate air absorption
    # Pad noise to match ir length (ir = length + pre_delay)
    noise_padded = np.zeros(length + pre_delay)
    noise_padded[pre_delay:] = noise * np.exp(-6.9 * t / length) * 0.3
    nyq = SR / 2
    sos = butter(1, 4000 / nyq, btype="low", output="sos")
    ir = sosfilt(sos, ir + noise_padded)

    ir /= np.max(np.abs(ir)) + 1e-9
    return ir.astype(np.float32)


# Pre-build a default IR
_DEFAULT_IR = None


def get_default_ir():
    global _DEFAULT_IR
    if _DEFAULT_IR is None:
        _DEFAULT_IR = make_reverb_ir(rt60=0.9)
    return _DEFAULT_IR


def apply_reverb(signal, wet=0.25, ir=None):
    """Convolve signal with IR and return wet/dry mix."""
    if wet == 0:
        return signal
    if ir is None:
        ir = get_default_ir()
    reverbed = fftconvolve(signal, ir)[: len(signal)]
    reverbed = reverbed.astype(np.float32)
    return signal * (1.0 - wet) + reverbed * wet


# ─────────────────────────────────────────────
#  Simple bus compressor
# ─────────────────────────────────────────────

def compress(signal, threshold=0.6, ratio=4.0, attack_ms=5, release_ms=50):
    """Peak-following soft-knee compressor."""
    attack = np.exp(-1.0 / (SR * attack_ms / 1000))
    release = np.exp(-1.0 / (SR * release_ms / 1000))
    gain_db = 0.0
    out = np.empty_like(signal)
    env = 0.0

    for i, x in enumerate(signal):
        level = abs(x)
        if level > env:
            env = attack * env + (1 - attack) * level
        else:
            env = release * env + (1 - release) * level

        if env > threshold:
            gain_db = threshold + (env - threshold) / ratio
            gain = gain_db / (env + 1e-9)
        else:
            gain = 1.0
        out[i] = x * gain

    return out


def mix_channels(channels: dict, sr=SR) -> np.ndarray:
    """
    Mix a dict of {name: (audio_array, gain)} into a single stereo array.
    Returns shape (N, 2) float32.
    """
    if not channels:
        return np.zeros((SR, 2), dtype=np.float32)

    max_len = max(len(a) for a, _ in channels.values())
    mix = np.zeros(max_len, dtype=np.float32)

    for name, (audio, gain) in channels.items():
        if len(audio) < max_len:
            audio = np.pad(audio, (0, max_len - len(audio)))
        mix += audio * gain

    # Stereo
    stereo = np.stack([mix, mix], axis=-1)
    return stereo.astype(np.float32)
