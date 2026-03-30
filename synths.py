"""
synths.py v3 — Fast + physical character
Karplus-Strong replaced with scipy lfilter (vectorized, 100× faster).
Pink noise via vectorized filter.
"""

import numpy as np
from scipy.signal import butter, sosfilt, lfilter

SR = 44100


# ═══════════════════════════════════════════════════════════
#  Primitives
# ═══════════════════════════════════════════════════════════

def _lp(sig, cutoff, order=2):
    nyq = SR/2; c = np.clip(cutoff, 10, nyq*0.99)
    sos = butter(order, c/nyq, btype='low', output='sos')
    return sosfilt(sos, sig).astype(np.float32)

def _hp(sig, cutoff, order=2):
    nyq = SR/2; c = np.clip(cutoff, 10, nyq*0.99)
    sos = butter(order, c/nyq, btype='high', output='sos')
    return sosfilt(sos, sig).astype(np.float32)

def _bp(sig, lo, hi, order=2):
    nyq = SR/2
    lo = np.clip(lo, 10, nyq*0.98); hi = np.clip(hi, lo+10, nyq*0.99)
    sos = butter(order, [lo/nyq, hi/nyq], btype='band', output='sos')
    return sosfilt(sos, sig).astype(np.float32)

def _norm(sig):
    p = np.max(np.abs(sig))
    return (sig / (p + 1e-9)).astype(np.float32) if p > 1e-9 else sig.astype(np.float32)

def _env_exp(n, decay):
    t = np.arange(n, dtype=np.float32) / SR
    return np.exp(-t / max(decay, 1e-4)).astype(np.float32)

def _pink(n):
    """Vectorized pink noise via IIR approximation (Paul Kellet)."""
    w = np.random.randn(n).astype(np.float64)
    # 3-pole IIR pink noise filter
    b = np.array([0.049922035, -0.095993537, 0.050612699, -0.004408786])
    a = np.array([1.0, -2.494956002, 2.017265875, -0.522189400])
    pink = lfilter(b, a, w)
    return (pink / (np.std(pink) + 1e-9)).astype(np.float32)

def _asymm(sig, drive=2.0, asym=0.3):
    d = max(drive, 0.01)
    p = np.tanh(sig * d * (1 + asym))
    n = np.tanh(sig * d * (1 - asym))
    return (np.where(sig >= 0, p, n) / (np.tanh(d) + 1e-9)).astype(np.float32)

def _fold(sig, drive=1.5):
    s = np.clip(sig * drive, -2, 2)
    return np.where(np.abs(s)<=1, s,
           np.where(s>1, 2-s, -2-s)).astype(np.float32)

def _ks_fast(freq, n, feedback=0.99, brightness=0.75, stretch=0.5):
    """
    Adaptive Karplus-Strong:
    - Low freq (<80Hz): additive synthesis + texture (instant)
    - Higher freq: IIR lfilter on truncated signal (fast)
    """
    freq = max(freq, 10.0)
    if freq < 80:
        # Additive for sub-bass (lfilter with long delay is slow)
        t = np.arange(n, dtype=np.float32) / SR
        sig = np.sin(2*np.pi*freq*t)
        sig += np.sin(4*np.pi*freq*t) * 0.35
        sig += np.sin(6*np.pi*freq*t) * 0.18
        sig += np.sin(8*np.pi*freq*t) * 0.08
        # Subtle noisy texture
        noise = np.random.randn(n).astype(np.float32) * 0.04
        b = np.array([0.049922035,-0.095993537,0.050612699,-0.004408786])
        a = np.array([1.0,-2.494956002,2.017265875,-0.522189400])
        noise = lfilter(b, a, noise.astype(np.float64)).astype(np.float32)
        return sig * feedback + noise
    else:
        delay = max(2, int(SR / freq))
        alpha = brightness
        # Limit KS computation to 0.25s max, then extrapolate decay
        kn = min(n, int(SR * 0.25))
        a_iir = np.zeros(delay+2, dtype=np.float64)
        a_iir[0] = 1.0
        a_iir[delay]   = -feedback * alpha
        a_iir[delay+1] = -feedback * (1-alpha)
        if stretch < 0.5:
            a_iir[delay] *= (1 - 2*(0.5-stretch))
        excite = np.zeros(kn, dtype=np.float64)
        burst = min(delay, kn, 384)
        excite[:burst] = np.random.randn(burst) * np.exp(-np.arange(burst)/burst*3)
        out = lfilter([1.0], a_iir, excite).astype(np.float32)
        if kn < n:
            tail_len = n - kn
            last = out[-1] if len(out) > 0 else 0.0
            tail = last * np.exp(-np.arange(tail_len, dtype=np.float32)/tail_len*5)
            out  = np.concatenate([out, tail])
        return out[:n]


# ═══════════════════════════════════════════════════════════
#  KICK
# ═══════════════════════════════════════════════════════════

def synth_kick(
    duration    = 0.55,
    body_freq   = 52.0,
    pitch_drop  = 3.8,
    pitch_time  = 0.038,
    body_decay  = 0.32,
    click_tone  = 2800.0,
    click_decay = 0.006,
    click_level = 0.55,
    sub_level   = 0.35,
    drive       = 2.2,
    asym        = 0.4,
    tone_fold   = 0.0,
    hp_freq     = 28.0,
    # FM + analog layer (new)
    fm_ratio    = 2.1,      # FM modulator ratio (inharmonic = analog feel)
    fm_depth    = 0.35,     # FM modulation depth
    fm_decay    = 0.018,    # FM envelope decay
    analog_mix  = 0.35,     # blend of FM/analog layer into body
    analog_noise= 0.08,     # subtle noise in analog layer
    velocity    = 1.0,
):
    """
    Enhanced kick: physical membrane + FM analog oscillator.
    The FM layer adds the warmth and movement of vintage analog drum machines.
    analog_mix controls how much FM character blends with the waveguide body.
    """
    n = int(SR * duration)
    t = np.arange(n, dtype=np.float32) / SR

    # ── Pitch envelope
    freq = body_freq * (2**pitch_drop) * np.exp(-t/max(pitch_time,1e-4)) + body_freq
    freq = np.clip(freq, 10, 1200)
    phase = 2*np.pi * np.cumsum(freq) / SR

    # ── Body oscillator (physical membrane model)
    body  = (np.sin(phase) + 0.12*np.sin(2*phase+0.3)) * _env_exp(n, body_decay)
    sub   = np.sin(2*np.pi*np.cumsum(freq*0.5)/SR) * sub_level * _env_exp(n, body_decay*1.4)

    # ── Karplus-Strong membrane texture
    wg_n  = min(n, int(SR*0.06))
    wg    = _ks_fast(body_freq*1.7, wg_n, feedback=0.88, brightness=0.7, stretch=0.65)
    wg    = np.pad(wg, (0, n-wg_n)) * _env_exp(n, 0.035) * 0.16

    # ── FM / Analog layer (NEW)
    # Modulator: inharmonic ratio creates the "analog" warmth
    mod_freq  = freq * fm_ratio
    mod_phase = 2*np.pi * np.cumsum(mod_freq) / SR
    fm_env    = np.exp(-t / max(fm_decay, 1e-4)).astype(np.float32)
    # FM modulation applied to carrier
    fm_mod    = np.sin(mod_phase) * fm_depth * fm_env * body_freq * 0.08
    fm_carrier_phase = phase + fm_mod
    fm_layer  = np.sin(fm_carrier_phase) * _env_exp(n, body_decay * 0.85)
    # Subtle analog noise (op-amp leakage character)
    if analog_noise > 0.001:
        noise = _pink(n) * analog_noise * _env_exp(n, body_decay * 0.5)
        fm_layer = fm_layer + noise

    # ── Transient click
    cl_n  = min(n, int(SR*0.022))
    cl_t  = np.arange(cl_n, dtype=np.float32)/SR
    click = np.sin(2*np.pi*click_tone*cl_t) * np.exp(-cl_t/max(click_decay,1e-4))
    click += _pink(cl_n)*0.35
    click  = _bp(click, 600, 7000)
    click  = np.pad(click, (0, n-cl_n)) * click_level

    # ── Mix: physical body + FM analog + click
    # analog_mix fades between pure membrane and FM-colored sound
    body_mixed = body * (1.0 - analog_mix) + fm_layer * analog_mix
    sig = body_mixed + sub + wg + click

    # ── Character processing
    if tone_fold > 0.01:
        sig = sig*(1-tone_fold) + _fold(sig, 1+tone_fold*2.5)*tone_fold
    sig = _asymm(sig, drive=drive, asym=asym)
    sig = _hp(sig, hp_freq)
    return (_norm(sig) * velocity).astype(np.float32)

def synth_snare(
    # ── Physical membrane (existing)
    duration    = 0.32,
    head_freq   = 195.0,    # primary membrane mode
    head_freq2  = 312.0,    # second membrane mode
    coupling    = 0.28,     # phase coupling between modes
    head_decay  = 0.048,    # membrane decay
    wire_decay  = 0.14,     # snare wire decay
    wire_mix    = 0.58,     # wire vs membrane balance
    wire_tone   = 5800.0,   # wire resonance freq
    body_mode   = 0.15,     # shell body level
    drive       = 1.6,      # distortion
    fold_amt    = 0.2,      # wavefold on wire
    # ── FM / Analog layer (new)
    fm_ratio    = 1.41,     # FM modulator ratio (inharmonic)
    fm_depth    = 0.4,      # FM modulation depth
    fm_decay    = 0.025,    # FM envelope decay
    analog_mix  = 0.3,      # FM layer blend into head
    # ── Cross-modulation: AM/RM between old and new osc
    am_depth    = 0.0,      # amplitude modulation depth (0=off)
    rm_depth    = 0.0,      # ring modulation depth (0=off)
    velocity    = 1.0,
):
    """
    Enhanced snare: physical membrane + FM analog layer.
    FM adds vintage analog drum machine character.
    AM/RM cross-modulates old and new oscillator for metallic/digital tones.
    """
    n = int(SR * duration)
    t = np.arange(n, dtype=np.float32) / SR

    # ── Original membrane oscillators ──
    phi1  = 2*np.pi * head_freq  * t
    phi2  = 2*np.pi * head_freq2 * t
    mode1 = np.sin(phi1 + coupling*np.sin(phi2))
    mode2 = np.sin(phi2 + coupling*np.sin(phi1)) * 0.65
    head  = (mode1 + mode2) * _env_exp(n, head_decay)

    # ── FM / Analog oscillator ──
    mod_freq   = head_freq * fm_ratio
    fm_env     = np.exp(-t / max(fm_decay, 1e-4)).astype(np.float32)
    fm_mod     = np.sin(2*np.pi*mod_freq*t) * fm_depth * fm_env * head_freq * 0.06
    fm_carrier = np.sin(phi1 + fm_mod) * _env_exp(n, head_decay * 1.1)

    # ── AM/RM cross-modulation ──
    # AM: amplitude of head modulates fm_carrier (classic "ring snare")
    # RM: full ring mod = AM with no DC offset
    if am_depth > 0.001:
        am_env  = (1.0 + am_depth * head) / (1.0 + am_depth)
        fm_carrier = fm_carrier * am_env
    if rm_depth > 0.001:
        # Ring mod: multiply both signals
        rm_sig = head * fm_carrier * rm_depth
        fm_carrier = fm_carrier * (1-rm_depth) + rm_sig

    # ── Mix head + FM ──
    head_mixed = head * (1.0 - analog_mix) * (1.0 - wire_mix)                + fm_carrier * analog_mix * (1.0 - wire_mix)

    # ── Shell body ──
    b_n  = min(n, int(SR*0.05))
    body = np.sin(2*np.pi*78*t[:b_n]) * np.exp(-t[:b_n]/0.016) * body_mode
    body = np.pad(body, (0, n-b_n))

    # ── Wire: pink noise + ring resonance ──
    wire_noise = _pink(n)
    wire_noise = _bp(wire_noise,
                     max(300, wire_tone*0.25),
                     min(SR*0.45, wire_tone*2.8))
    wire_ring  = np.sin(2*np.pi*wire_tone*t) * _env_exp(n, 0.007) * 0.28
    wire       = (wire_noise + wire_ring) * _env_exp(n, wire_decay) * wire_mix
    if fold_amt > 0.01:
        wire = wire*(1-fold_amt) + _fold(wire, 1.5)*fold_amt

    sig = head_mixed + body + wire
    sig = _asymm(sig, drive=drive, asym=0.2)
    sig = _hp(sig, 55)
    return (_norm(sig) * velocity).astype(np.float32)


# ═══════════════════════════════════════════════════════════
#  HIHAT
# ═══════════════════════════════════════════════════════════

def synth_hihat(
    decay=0.038, base_freq=7000.0, n_partials=5, inharmonicity=0.55,
    plate_mode=0.08, noise_color=0.72, drive=1.6, velocity=1.0,
):
    """
    Hat: noise-dominant. Partials provide metallic attack texture only.
    High base_freq + strong inharmonicity = NOT a bell.
    """
    duration = max(decay * 8, 0.035)
    n = int(SR * duration)
    t = np.arange(n, dtype=np.float32) / SR

    # Inharmonic metallic partials — very fast decay, low amplitude
    ratios = [1.000, 1.413, 1.732, 2.078, 2.449,
              2.887, 3.317, 3.742, 4.123, 4.583]
    n_partials = max(1, min(int(n_partials), len(ratios)))

    tonal = np.zeros(n, np.float32)
    for i, ratio in enumerate(ratios[:n_partials]):
        f   = float(np.clip(base_freq * ratio * (1 + inharmonicity*(ratio-1)*0.18),
                            20, SR*0.48))
        amp = 0.45 / (i+1)**1.3        # steep rolloff
        pd  = decay * 0.35 / (1 + i*0.55)  # ultra-short per partial
        tonal += amp * np.sin(2*np.pi*f*t) * np.exp(-t / max(pd, 1e-4))

    # Minimal plate FM (shimmer, not resonance)
    if plate_mode > 0.01:
        fm     = np.sin(2*np.pi * base_freq * 3.7 * t) * plate_mode * 0.4
        tonal += np.sin(2*np.pi*base_freq*t + fm) * _env_exp(n, decay*0.25) * 0.12

    # Noise — dominant sound carrier
    white = np.random.randn(n).astype(np.float32)
    pink  = _pink(n)
    noise = white*(1-noise_color) + pink*noise_color
    noise = _hp(noise, base_freq * 0.3)
    noise = _lp(noise, float(min(SR*0.46, base_freq * 3.5)))
    noise *= _env_exp(n, decay * 1.15) * 0.9   # noise outlasts tonal

    tonal *= _env_exp(n, decay * 0.28)          # tonal dies fast

    sig = tonal + noise
    sig = _asymm(sig, drive=drive, asym=0.12)
    sig = _hp(sig, float(max(800, base_freq * 0.22)))
    return (_norm(sig) * velocity).astype(np.float32)


def synth_clap(
    duration=0.28, n_layers=5, spread_ms=12.0, layer_decay=0.009,
    body_decay=0.09, body_freq=1100.0, drive=1.8, fold_amt=0.15,
    velocity=1.0,
):
    n = int(SR*duration)
    t = np.arange(n, dtype=np.float32)/SR
    sig = np.zeros(n, np.float32)
    n_layers = max(1, min(int(n_layers), 8))

    for i in range(n_layers):
        off = int(SR*spread_ms*i/1000)
        l_n = min(int(SR*0.032), n-off)
        if l_n <= 0: break
        tl  = np.arange(l_n, dtype=np.float32)/SR
        noise = _pink(l_n)*0.65 + np.random.randn(l_n).astype(np.float32)*0.35
        noise = _bp(noise, 500, 13000)
        tone  = np.sin(2*np.pi*body_freq*(1+i*0.06)*tl)*0.22
        layer = (noise+tone)*np.exp(-tl/max(layer_decay,1e-4))
        sig[off:off+l_n] += layer/(1+i*0.38)

    sig *= np.exp(-t/max(body_decay,1e-4))
    if fold_amt > 0.01:
        sig = sig*(1-fold_amt)+_fold(sig,2.0)*fold_amt
    sig = _asymm(sig, drive=drive, asym=0.25)
    sig = _hp(sig, 180)
    return (_norm(sig)*velocity).astype(np.float32)


# ═══════════════════════════════════════════════════════════
#  BASS
# ═══════════════════════════════════════════════════════════

def synth_bass(
    note_hz=65.41, duration=0.55, pitch_bend=1.8, bend_time=0.038,
    ks_feedback=0.985, ks_brightness=0.72, sub_level=0.42,
    sub_decay=0.45, body_decay=0.30, harmonics=0.18,
    drive=1.9, asym=0.35, lp_cutoff=1400.0, velocity=1.0,
):
    n = int(SR*duration)
    t = np.arange(n, dtype=np.float32)/SR

    bend = note_hz*(2**(pitch_bend/12))*np.exp(-t/max(bend_time,1e-4))
    freq = np.clip(note_hz+bend, 20, 800)

    ks  = _ks_fast(note_hz, n, feedback=ks_feedback,
                   brightness=ks_brightness, stretch=0.55)
    ks *= _env_exp(n, body_decay)

    phase = 2*np.pi*np.cumsum(freq)/SR
    harm  = (np.sin(2*phase)*0.5+np.sin(3*phase)*0.25)*harmonics*_env_exp(n, body_decay*0.65)
    sub   = np.sin(2*np.pi*np.cumsum(freq*0.5)/SR)*sub_level*_env_exp(n, sub_decay)

    sig = ks+harm+sub
    sig = _asymm(sig, drive=drive, asym=asym)
    sig = _lp(sig, lp_cutoff)
    sig = _hp(sig, 22)
    return (_norm(sig)*velocity).astype(np.float32)


BASS_NOTES = {
    "C1":32.70,"D1":36.71,"E1":41.20,"F1":43.65,"G1":49.00,"A1":55.00,"B1":61.74,
    "C2":65.41,"D2":73.42,"E2":82.41,"F2":87.31,"G2":98.00,"A2":110.0,"B2":123.47,
    "C3":130.81,"D3":146.83,"E3":164.81,"F3":174.61,"G3":196.00,"A3":220.0,"B3":246.94,
}
