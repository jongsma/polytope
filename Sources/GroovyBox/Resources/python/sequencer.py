"""sequencer.py v8 — with delay FX and velocity per step"""

import copy

import numpy as np

import fx
import synths

SR = 44100
STEPS = 16

GROOVE_STYLES = {
    "Straight": [0.0] * 16,
    "Swing 55%": [0.0, 0.05, 0.0, 0.05] * 4,
    "Swing 65%": [0.0, 0.12, 0.0, 0.12] * 4,
    "Shuffle": [0.0, 0.16, 0.0, 0.16] * 4,
    "Drunk": [
        v * 0.08
        for v in [0, 1, -1, 2, 0, -2, 1, -1, 0, 2, -1, 1, -2, 0, 1, -1]
    ],
    "Bossa Nova": [
        0.0,
        0.10,
        0.05,
        0.0,
        0.10,
        0.0,
        0.05,
        0.10,
        0.0,
        0.05,
        0.10,
        0.0,
        0.05,
        0.10,
        0.0,
        0.05,
    ],
}


def random_pattern(density=0.5, steps=STEPS):
    return [np.random.random() < density for _ in range(steps)]


def euclidean_pattern(pulses, steps=STEPS):
    if pulses <= 0:
        return [False] * steps
    if pulses >= steps:
        return [True] * steps
    pat, bucket = [], 0
    for _ in range(steps):
        bucket += pulses
        if bucket >= steps:
            bucket -= steps
            pat.append(True)
        else:
            pat.append(False)
    return pat


DEFAULT_PARAMS = {
    "kick": {
        "body_freq": 52.0,
        "pitch_drop": 3.8,
        "pitch_time": 0.038,
        "body_decay": 0.32,
        "click_tone": 2800.0,
        "click_decay": 0.006,
        "click_level": 0.55,
        "sub_level": 0.35,
        "drive": 2.2,
        "asym": 0.4,
        "tone_fold": 0.0,
        "hp_freq": 28.0,
    },
    "snare": {
        "head_freq": 195.0,
        "head_freq2": 312.0,
        "coupling": 0.28,
        "head_decay": 0.048,
        "wire_decay": 0.14,
        "wire_mix": 0.58,
        "wire_tone": 5800.0,
        "body_mode": 0.15,
        "drive": 1.6,
        "fold_amt": 0.2,
    },
    "hihat": {
        "decay": 0.032,
        "base_freq": 7000.0,
        "n_partials": 5,
        "inharmonicity": 0.55,
        "plate_mode": 0.08,
        "noise_color": 0.72,
        "drive": 1.6,
    },
    "openhat": {
        "decay": 0.26,
        "base_freq": 6200.0,
        "n_partials": 5,
        "inharmonicity": 0.50,
        "plate_mode": 0.06,
        "noise_color": 0.78,
        "drive": 1.3,
    },
    "clap": {
        "n_layers": 5,
        "spread_ms": 12.0,
        "layer_decay": 0.009,
        "body_decay": 0.09,
        "body_freq": 1100.0,
        "drive": 1.8,
        "fold_amt": 0.15,
    },
    "bass": {
        "pitch_bend": 1.8,
        "bend_time": 0.038,
        "ks_feedback": 0.985,
        "ks_brightness": 0.72,
        "sub_level": 0.42,
        "sub_decay": 0.45,
        "body_decay": 0.30,
        "harmonics": 0.18,
        "drive": 1.9,
        "asym": 0.35,
        "lp_cutoff": 1400.0,
    },
}

PARAM_RANGES = {
    "kick": {
        "body_freq": (30, 120),
        "pitch_drop": (1.0, 5.0),
        "pitch_time": (0.01, 0.15),
        "body_decay": (0.1, 1.2),
        "click_tone": (800, 6000),
        "click_decay": (0.002, 0.02),
        "click_level": (0.0, 1.0),
        "sub_level": (0.0, 0.8),
        "drive": (0.5, 6.0),
        "asym": (0.0, 0.8),
        "tone_fold": (0.0, 1.0),
        "hp_freq": (10, 80),
    },
    "snare": {
        "head_freq": (80, 400),
        "head_freq2": (150, 600),
        "coupling": (0.0, 0.8),
        "head_decay": (0.01, 0.2),
        "wire_decay": (0.04, 0.5),
        "wire_mix": (0.1, 0.9),
        "wire_tone": (2000, 12000),
        "body_mode": (0.0, 0.5),
        "drive": (0.5, 5.0),
        "fold_amt": (0.0, 0.8),
    },
    "hihat": {
        "decay": (0.008, 0.18),
        "base_freq": (1500, 8000),
        "n_partials": (3, 10),
        "inharmonicity": (0.0, 0.8),
        "plate_mode": (0.0, 1.0),
        "noise_color": (0.0, 1.0),
        "drive": (0.5, 4.0),
    },
    "openhat": {
        "decay": (0.05, 1.2),
        "base_freq": (1500, 8000),
        "n_partials": (3, 10),
        "inharmonicity": (0.0, 0.8),
        "plate_mode": (0.0, 1.0),
        "noise_color": (0.0, 1.0),
        "drive": (0.5, 4.0),
    },
    "clap": {
        "n_layers": (1, 8),
        "spread_ms": (0, 40),
        "layer_decay": (0.003, 0.03),
        "body_decay": (0.02, 0.35),
        "body_freq": (400, 3000),
        "drive": (0.5, 4.0),
        "fold_amt": (0.0, 0.8),
    },
    "bass": {
        "pitch_bend": (0.0, 8.0),
        "bend_time": (0.01, 0.15),
        "ks_feedback": (0.90, 0.999),
        "ks_brightness": (0.3, 1.0),
        "sub_level": (0.0, 0.8),
        "sub_decay": (0.1, 1.5),
        "body_decay": (0.1, 1.2),
        "harmonics": (0.0, 0.6),
        "drive": (0.5, 5.0),
        "asym": (0.0, 0.7),
        "lp_cutoff": (200, 4000),
    },
}

PARAM_LABELS = {
    # kick
    "body_freq": "Body Freq",
    "pitch_drop": "Pitch Drop",
    "pitch_time": "Pitch Time",
    "body_decay": "Body Decay",
    "click_tone": "Click Tone",
    "click_decay": "Click Decay",
    "click_level": "Click Level",
    "sub_level": "Sub Level",
    "drive": "Drive",
    "asym": "Asymmetry",
    "tone_fold": "Wavefold",
    "hp_freq": "HP Freq",
    # snare
    "head_freq": "Head Freq",
    "head_freq2": "Head Mode 2",
    "coupling": "Coupling",
    "head_decay": "Head Decay",
    "wire_decay": "Wire Decay",
    "wire_mix": "Wire Mix",
    "wire_tone": "Wire Tone",
    "body_mode": "Body Mode",
    "fold_amt": "Wavefold",
    # hihat/openhat
    "decay": "Decay",
    "base_freq": "Base Freq",
    "n_partials": "Partials",
    "inharmonicity": "Inharmonic",
    "plate_mode": "Plate Mode",
    "noise_color": "Noise Color",
    # clap
    "n_layers": "Layers",
    "spread_ms": "Spread ms",
    "layer_decay": "Layer Decay",
    "body_freq": "Body Freq",
    # bass
    "pitch_bend": "Pitch Bend",
    "bend_time": "Bend Time",
    "ks_feedback": "Feedback",
    "ks_brightness": "Brightness",
    "sub_decay": "Sub Decay",
    "harmonics": "Harmonics",
    "lp_cutoff": "LP Cutoff",
}

BASS_NOTES = {
    "C1": 32.70,
    "D1": 36.71,
    "E1": 41.20,
    "F1": 43.65,
    "G1": 49.00,
    "A1": 55.00,
    "B1": 61.74,
    "C2": 65.41,
    "D2": 73.42,
    "E2": 82.41,
    "F2": 87.31,
    "G2": 98.00,
    "A2": 110.0,
    "B2": 123.47,
    "C3": 130.81,
    "D3": 146.83,
    "E3": 164.81,
    "F3": 174.61,
    "G3": 196.00,
    "A3": 220.0,
    "B3": 246.94,
}
BASS_NOTE_NAMES = list(BASS_NOTES.keys())

DEFAULT_REVERB = {
    "kick_wet": 0.06,
    "snare_wet": 0.18,
    "hihat_wet": 0.12,
    "openhat_wet": 0.22,
    "clap_wet": 0.20,
    "bass_wet": 0.05,
    "rt60": 0.9,
    "pre_delay_ms": 12,
    "diffusion": 0.7,
}
REVERB_RANGES = {
    "kick_wet": (0.0, 0.5),
    "snare_wet": (0.0, 0.5),
    "hihat_wet": (0.0, 0.5),
    "openhat_wet": (0.0, 0.5),
    "clap_wet": (0.0, 0.5),
    "bass_wet": (0.0, 0.4),
    "rt60": (0.1, 4.0),
    "pre_delay_ms": (0, 60),
    "diffusion": (0.1, 1.0),
}
REVERB_LABELS = {
    "kick_wet": "Kick Wet",
    "snare_wet": "Snare Wet",
    "hihat_wet": "HiHat Wet",
    "openhat_wet": "Open Wet",
    "clap_wet": "Clap Wet",
    "bass_wet": "Bass Wet",
    "rt60": "RT60 (s)",
    "pre_delay_ms": "Pre-delay ms",
    "diffusion": "Diffusion",
}

# Rhythm delay defaults per track
DEFAULT_DELAY = {
    "kick_send": 0.0,
    "snare_send": 0.0,
    "hihat_send": 0.15,
    "openhat_send": 0.10,
    "clap_send": 0.08,
    "bass_send": 0.0,
    # delay time as fraction of 1 beat (0.25=16th, 0.5=8th, 1.0=quarter)
    "time_ratio": 0.5,
    "feedback": 0.35,
    "wet": 0.25,
}
DELAY_SEND_RANGE = (0.0, 1.0)
DELAY_PARAM_RANGES = {
    "time_ratio": (0.125, 2.0),
    "feedback": (0.0, 0.85),
    "wet": (0.0, 1.0),
}
DELAY_PARAM_LABELS = {
    "time_ratio": "Time (beats)",
    "feedback": "Feedback",
    "wet": "Wet mix",
}

# Tighter musical sub-ranges for random sound generation
# (subset of PARAM_RANGES that always sounds good)
MUSICAL_RANGES = {
    "kick": {
        "body_freq": (38, 90),
        "pitch_drop": (2.5, 4.5),
        "pitch_time": (0.02, 0.07),
        "body_decay": (0.18, 0.55),
        "click_tone": (1800, 4500),
        "click_decay": (0.003, 0.012),
        "click_level": (0.3, 0.8),
        "sub_level": (0.2, 0.6),
        "drive": (1.5, 4.0),
        "asym": (0.1, 0.6),
        "tone_fold": (0.0, 0.35),
        "hp_freq": (20, 55),
    },
    "snare": {
        "head_freq": (120, 280),
        "head_freq2": (200, 450),
        "coupling": (0.1, 0.55),
        "head_decay": (0.02, 0.10),
        "wire_decay": (0.06, 0.28),
        "wire_mix": (0.35, 0.75),
        "wire_tone": (3500, 9000),
        "body_mode": (0.05, 0.3),
        "drive": (1.0, 3.5),
        "fold_amt": (0.0, 0.4),
    },
    "hihat": {
        "decay": (0.01, 0.09),  # short — not bell-like
        "base_freq": (5000, 12000),  # higher = more hat, less bell
        "n_partials": (4, 7),
        "inharmonicity": (0.3, 0.9),  # more inharmonic = less tonal
        "plate_mode": (0.0, 0.3),  # less plate = less resonance
        "noise_color": (0.4, 0.85),  # more noise = less tonal
        "drive": (1.2, 3.0),
    },
    "openhat": {
        "decay": (0.08, 0.45),
        "base_freq": (4500, 10000),
        "n_partials": (4, 7),
        "inharmonicity": (0.3, 0.8),
        "plate_mode": (0.0, 0.25),
        "noise_color": (0.5, 0.9),
        "drive": (1.0, 2.5),
    },
    "clap": {
        "n_layers": (3, 7),
        "spread_ms": (4, 22),
        "layer_decay": (0.005, 0.018),
        "body_decay": (0.04, 0.18),
        "body_freq": (600, 2200),
        "drive": (1.2, 3.0),
        "fold_amt": (0.0, 0.4),
    },
    "bass": {
        "pitch_bend": (0.5, 4.0),
        "bend_time": (0.02, 0.09),
        "ks_feedback": (0.96, 0.998),
        "ks_brightness": (0.5, 0.92),
        "sub_level": (0.2, 0.65),
        "sub_decay": (0.2, 0.8),
        "body_decay": (0.15, 0.55),
        "harmonics": (0.05, 0.4),
        "drive": (1.2, 3.2),
        "asym": (0.1, 0.55),
        "lp_cutoff": (400, 2200),
    },
}


TRACKS = ["kick", "snare", "hihat", "openhat", "clap", "bass"]

DEFAULT_DENSITIES = {
    "kick": 0.35,
    "snare": 0.25,
    "hihat": 0.60,
    "openhat": 0.10,
    "clap": 0.20,
    "bass": 0.40,
}
EUCLIDEAN_DEFAULTS = {
    "kick": (4, 16),
    "snare": (2, 16),
    "hihat": (8, 16),
    "openhat": (1, 16),
    "clap": (2, 16),
    "bass": (5, 16),
}


# Per-track reverb character presets
# Used as the IR basis — each drum gets its own space
REVERB_PRESETS = {
    "kick": {"rt60": 0.0, "pre_delay_ms": 0, "diffusion": 0.5},  # no reverb
    "snare": {"rt60": 0.9, "pre_delay_ms": 12, "diffusion": 0.70},  # room/hall
    "hihat": {"rt60": 0.25, "pre_delay_ms": 0, "diffusion": 0.95},  # plate
    "openhat": {"rt60": 0.55, "pre_delay_ms": 2, "diffusion": 0.90},  # plate
    "clap": {"rt60": 0.65, "pre_delay_ms": 10, "diffusion": 0.75},  # room
    "bass": {"rt60": 0.0, "pre_delay_ms": 0, "diffusion": 0.5},  # no reverb
}


class Pattern:
    def __init__(self):
        self.steps = {t: [False] * STEPS for t in TRACKS}
        # 0.0-1.0 per step
        self.velocities = {t: [1.0] * STEPS for t in TRACKS}
        self.groove_offsets = [0.0] * STEPS
        self.bass_notes = ["C2"] * STEPS
        self.params = copy.deepcopy(DEFAULT_PARAMS)
        self.reverb = copy.deepcopy(DEFAULT_REVERB)
        self.delay = copy.deepcopy(DEFAULT_DELAY)
        self.gains = {t: 1.0 for t in TRACKS}
        # Per-step FX sends (override global)
        self.rev_steps = {
            t: [DEFAULT_REVERB.get(f"{t}_wet", 0.12)] * STEPS for t in TRACKS
        }
        self.dly_steps = {t: [0.0] * STEPS for t in TRACKS}
        # Reverb decay per track (how fast reverb send fades after trigger)
        self.rev_decay = {t: 0.4 for t in TRACKS}  # seconds
        # Choke groups: track → track that chokes it (set None to disable)
        self.choke = {"openhat": "hihat"}  # openhat choked by hihat
        self.choke_on = {"openhat": True}  # toggle on/off

    def randomize(self, style="random", groove="Swing 65%"):
        for track in TRACKS:
            if style == "euclidean":
                p, s = EUCLIDEAN_DEFAULTS[track]
                self.steps[track] = euclidean_pattern(p, s)
            else:
                d = float(
                    np.clip(
                        DEFAULT_DENSITIES[track]
                        + np.random.uniform(-0.15, 0.15),
                        0.05,
                        0.95,
                    )
                )
                self.steps[track] = random_pattern(d)
            self.velocities[track] = [
                float(np.clip(np.random.normal(0.8, 0.15), 0.3, 1.0))
                for _ in range(STEPS)
            ]
        self.steps["kick"][0] = True
        self.velocities["kick"][0] = 1.0
        self._rand_bass()
        self.groove_offsets = list(GROOVE_STYLES.get(groove, [0.0] * STEPS))
        # Randomize synth sounds
        for track in TRACKS:
            self.randomize_sound(track)
        # No reverb on kick and bass — keeps mix clean
        for track in ["kick", "bass"]:
            self.rev_steps[track] = [0.0] * STEPS

    def randomize_sound(self, track):
        """Randomize within musical sub-ranges for pleasant results."""
        ranges = PARAM_RANGES[track]
        musical = MUSICAL_RANGES.get(track, {})
        for param, (lo, hi) in ranges.items():
            mlo, mhi = musical.get(param, (lo, hi))
            if param in ("n_partials", "n_layers"):
                self.params[track][param] = float(
                    np.random.randint(int(mlo), int(mhi) + 1)
                )
            else:
                self.params[track][param] = float(np.random.uniform(mlo, mhi))

    def randomize_bass_pitch(self):
        self._rand_bass()

    def randomize_reverb(self):
        for k, (lo, hi) in REVERB_RANGES.items():
            if k in ("rt60", "pre_delay_ms", "diffusion"):
                self.reverb[k] = float(np.random.uniform(lo, hi))
            else:
                self.reverb[k] = float(np.random.uniform(0.0, 0.35))

    def randomize_rev_steps(self, track, lo=0.0, hi=0.4):
        """Random reverb send per step for this track."""
        self.rev_steps[track] = [
            float(np.random.uniform(lo, hi)) for _ in range(STEPS)
        ]

    def randomize_dly_steps(self, track, lo=0.0, hi=0.6):
        """Random delay send per step for this track."""
        self.dly_steps[track] = [
            float(np.random.uniform(lo, hi)) for _ in range(STEPS)
        ]

    def set_rev_steps_all(self, track, val):
        """Set all rev steps to the same value (master send)."""
        self.rev_steps[track] = [float(val)] * STEPS

    def set_dly_steps_all(self, track, val):
        """Set all dly steps to the same value (master send)."""
        self.dly_steps[track] = [float(val)] * STEPS

    def randomize_velocities(self, track, v_min=0.4, v_max=1.0):
        """Random velocity per step, only for active steps."""
        for i in range(STEPS):
            if self.steps[track][i]:
                self.velocities[track][i] = float(
                    np.random.uniform(v_min, v_max)
                )
            else:
                self.velocities[track][i] = 0.8  # neutral for inactive

    def _rand_bass(self):
        scale = BASS_NOTE_NAMES
        root = int(np.random.randint(0, len(scale) - 5))
        avail = scale[root:root + 5]
        for i in range(STEPS):
            self.bass_notes[i] = str(np.random.choice(avail))


def _apply_delay(mix, bpm, delay_params, track_dry, send):
    """Apply rhythmic delay to a mono signal and add to the mix."""
    if send < 0.001:
        return
    beat_s = 60.0 / bpm
    delay_s = beat_s * delay_params["time_ratio"]
    delay_n = int(SR * delay_s)
    feedback = delay_params["feedback"]
    wet = delay_params["wet"] * send

    n = len(mix)
    buf = np.zeros(delay_n + n, dtype=np.float32)
    buf[delay_n:delay_n + n] += track_dry

    # Feedback loop (up to 8 echoes or until below noise floor)
    echo = track_dry.copy()
    for _ in range(8):
        echo = echo * feedback
        if np.max(np.abs(echo)) < 1e-4:
            break
        start = delay_n
        end = min(start + len(echo), len(buf))
        buf[start:end] += echo[: end - start]
        delay_n += int(SR * delay_s)
        if delay_n >= n:
            break

    delayed = buf[:n]
    mix += delayed * wet


def render_pattern(pattern, bpm=120.0, track_gains=None):
    if track_gains is None:
        track_gains = {t: 1.0 for t in TRACKS}

    step_dur = 60.0 / bpm / 4
    bar_dur = step_dur * STEPS
    bar_n = int(round(SR * bar_dur))
    tail_n = int(SR * 2.0)
    work_n = bar_n + tail_n

    mix = np.zeros(work_n, dtype=np.float32)
    p = pattern.params
    d = pattern.delay

    # ── Per-track reverb IRs (each drum has own room character)
    track_ir = {}
    presets = REVERB_PRESETS
    rev_glob = pattern.reverb  # user can still tweak RT60 etc. as an offset
    for track in TRACKS:
        pre = presets[track]
        # Allow global reverb params to nudge the preset
        rt60 = max(0.0, pre["rt60"] + rev_glob.get("rt60", 0.9) * 0.15 - 0.13)
        if track in ("kick", "bass"):
            rt60 = 0.0  # never reverb on kick/bass
        if rt60 < 0.01:
            track_ir[track] = None  # no reverb for kick/bass
        else:
            track_ir[track] = fx.make_reverb_ir(
                rt60=rt60,
                pre_delay_ms=pre["pre_delay_ms"],
                diffusion=max(
                    0.1,
                    min(
                        1.0,
                        pre["diffusion"]
                        + rev_glob.get("diffusion", 0.7) * 0.1
                        - 0.07,
                    ),
                ),
            )

    # ── Per-track dry buffers (for reverb + delay processing)
    track_dry = {t: np.zeros(work_n, dtype=np.float32) for t in TRACKS}

    # ── Step offsets (with groove)
    step_offs = []
    for step in range(STEPS):
        groove_s = pattern.groove_offsets[step] * step_dur
        off = max(0, min(int((step * step_dur + groove_s) * SR), work_n - 1))
        step_offs.append(off)

    # ── Render each track/step
    for step in range(STEPS):
        off = step_offs[step]
        for track in TRACKS:
            if not pattern.steps[track][step]:
                continue
            vel = pattern.velocities[track][step]
            gain = track_gains.get(track, 1.0) * pattern.gains.get(track, 1.0)
            pp = p[track]

            if track == "kick":
                audio = synths.synth_kick(
                    body_freq=pp["body_freq"],
                    pitch_drop=pp["pitch_drop"],
                    pitch_time=pp["pitch_time"],
                    body_decay=pp["body_decay"],
                    click_tone=pp["click_tone"],
                    click_decay=pp["click_decay"],
                    click_level=pp["click_level"],
                    sub_level=pp["sub_level"],
                    drive=pp["drive"],
                    asym=pp["asym"],
                    tone_fold=pp["tone_fold"],
                    hp_freq=pp["hp_freq"],
                    velocity=vel,
                )
            elif track == "snare":
                audio = synths.synth_snare(
                    head_freq=pp["head_freq"],
                    head_freq2=pp["head_freq2"],
                    coupling=pp["coupling"],
                    head_decay=pp["head_decay"],
                    wire_decay=pp["wire_decay"],
                    wire_mix=pp["wire_mix"],
                    wire_tone=pp["wire_tone"],
                    body_mode=pp["body_mode"],
                    drive=pp["drive"],
                    fold_amt=pp["fold_amt"],
                    velocity=vel,
                )
            elif track in ("hihat", "openhat"):
                audio = synths.synth_hihat(
                    decay=pp["decay"],
                    base_freq=pp["base_freq"],
                    n_partials=max(1, int(pp["n_partials"])),
                    inharmonicity=pp["inharmonicity"],
                    plate_mode=pp["plate_mode"],
                    noise_color=pp["noise_color"],
                    drive=pp["drive"],
                    velocity=vel,
                )
            elif track == "clap":
                audio = synths.synth_clap(
                    n_layers=max(1, int(pp["n_layers"])),
                    spread_ms=pp["spread_ms"],
                    layer_decay=pp["layer_decay"],
                    body_decay=pp["body_decay"],
                    body_freq=pp["body_freq"],
                    drive=pp["drive"],
                    fold_amt=pp["fold_amt"],
                    velocity=vel,
                )
            elif track == "bass":
                hz = BASS_NOTES.get(pattern.bass_notes[step], 65.41)
                audio = synths.synth_bass(
                    note_hz=hz,
                    pitch_bend=pp["pitch_bend"],
                    bend_time=pp["bend_time"],
                    ks_feedback=pp["ks_feedback"],
                    ks_brightness=pp["ks_brightness"],
                    sub_level=pp["sub_level"],
                    sub_decay=pp["sub_decay"],
                    body_decay=pp["body_decay"],
                    harmonics=pp["harmonics"],
                    drive=pp["drive"],
                    asym=pp["asym"],
                    lp_cutoff=pp["lp_cutoff"],
                    velocity=vel,
                )
            else:
                continue

            end = min(off + len(audio), work_n)
            track_dry[track][off:end] += audio[: end - off] * gain

    # ── Choke groups: truncate choked track at choke trigger
    for choked, choker in pattern.choke.items():
        if not pattern.choke_on.get(choked, True):
            continue
        if choker not in TRACKS or choked not in TRACKS:
            continue
        fade_n = int(SR * 0.004)  # 4ms fade = natural choke
        for step in range(STEPS):
            if pattern.steps[choker][step]:
                off = step_offs[step]
                # Fade out choked track from this point
                fade_end = min(off + fade_n, work_n)
                n_fade = fade_end - off
                if n_fade > 0:
                    fade = np.linspace(1.0, 0.0, n_fade, dtype=np.float32)
                    track_dry[choked][off:fade_end] *= fade
                if fade_end < work_n:
                    track_dry[choked][fade_end:] = 0.0

    # ── Per-track reverb with per-step send decay envelopes
    for track in TRACKS:
        dry = track_dry[track]
        if np.max(np.abs(dry)) < 1e-8:
            continue

        mix += dry

        ir = track_ir[track]
        if ir is None:
            continue  # no reverb for this track
        rev_d = getattr(pattern, "rev_decay", {}).get(track, 0.4)
        rev_snd = pattern.rev_steps[track]

        # Build per-sample reverb send envelope
        # Each active step contributes an exponential decay from its send value
        send_env = np.zeros(work_n, dtype=np.float32)
        for step in range(STEPS):
            if not pattern.steps[track][step]:
                continue
            off = step_offs[step]
            send = float(rev_snd[step])
            if send < 0.001:
                continue
            # Exponential decay from this step's position
            remaining = work_n - off
            t_local = np.arange(remaining, dtype=np.float32) / SR
            envelope = send * np.exp(-t_local / max(rev_d, 0.01))
            # Take max with existing envelope (overlapping sends)
            send_env[off:] = np.maximum(send_env[off:], envelope)

        if np.max(send_env) < 0.001:
            continue

        # Apply reverb with per-sample send (modulate wet signal)
        wet_audio = fx.apply_reverb(dry, wet=1.0, ir=ir)
        # Modulate wet by envelope
        mix += wet_audio * send_env

    # ── Rhythm delay per track (per-step sends)
    for track in TRACKS:
        for step in range(STEPS):
            if not pattern.steps[track][step]:
                continue
            send = pattern.dly_steps[track][step]
            if send < 0.001:
                continue
            # Extract this step's contribution
            off = step_offs[step]
            end_s = step_offs[step + 1] if step + 1 < STEPS else bar_n
            step_sig = np.zeros(work_n, dtype=np.float32)
            end_c = min(off + int(SR * 0.3), end_s, work_n)
            step_sig[off:end_c] = track_dry[track][off:end_c]
            _apply_delay(mix, bpm, d, step_sig, send)

    # ── Soft clip with tanh (no volume pumping)
    mix = np.tanh(mix) * 0.98

    # ── Fold reverb tail back into bar
    if tail_n > 0 and bar_n > 0:
        tail = mix[bar_n:bar_n + tail_n]
        fade_n = min(tail_n, bar_n, int(SR * 0.08))
        if fade_n > 0:
            fade = np.linspace(1.0, 0.0, fade_n, dtype=np.float32)
            mix[:fade_n] += tail[:fade_n] * fade
            mix[bar_n - fade_n:bar_n] *= fade

    bar = mix[:bar_n]
    np.clip(bar, -0.98, 0.98, out=bar)
    return np.stack([bar, bar], axis=-1).astype(np.float32)


def bar_samples(bpm):
    return int(round(SR * 60.0 / bpm / 4 * STEPS))


def step_samples(bpm):
    """Number of audio samples in one step (16th note)."""
    return int(round(SR * 60.0 / bpm / 4))


def render_step(pattern, step_index, bpm, track_gains=None):
    """Render a single step to stereo float32 audio.

    Returns shape (N, 2) where N = step_samples(bpm).
    No reverb or delay — just dry synthesis for low-latency playback.
    """
    if track_gains is None:
        track_gains = {t: 1.0 for t in TRACKS}

    n = step_samples(bpm)
    buf = np.zeros(n, dtype=np.float32)
    p = pattern.params

    for track in TRACKS:
        if not pattern.steps[track][step_index]:
            continue
        vel = pattern.velocities[track][step_index]
        gain = track_gains.get(track, 1.0) * pattern.gains.get(track, 1.0)
        pp = p[track]

        if track == "kick":
            audio = synths.synth_kick(
                body_freq=pp["body_freq"], pitch_drop=pp["pitch_drop"],
                pitch_time=pp["pitch_time"], body_decay=pp["body_decay"],
                click_tone=pp["click_tone"], click_decay=pp["click_decay"],
                click_level=pp["click_level"], sub_level=pp["sub_level"],
                drive=pp["drive"], asym=pp["asym"],
                tone_fold=pp["tone_fold"], hp_freq=pp["hp_freq"],
                velocity=vel,
            )
        elif track == "snare":
            audio = synths.synth_snare(
                head_freq=pp["head_freq"], head_freq2=pp["head_freq2"],
                coupling=pp["coupling"], head_decay=pp["head_decay"],
                wire_decay=pp["wire_decay"], wire_mix=pp["wire_mix"],
                wire_tone=pp["wire_tone"], body_mode=pp["body_mode"],
                drive=pp["drive"], fold_amt=pp["fold_amt"],
                velocity=vel,
            )
        elif track in ("hihat", "openhat"):
            audio = synths.synth_hihat(
                decay=pp["decay"], base_freq=pp["base_freq"],
                n_partials=max(1, int(pp["n_partials"])),
                inharmonicity=pp["inharmonicity"],
                plate_mode=pp["plate_mode"], noise_color=pp["noise_color"],
                drive=pp["drive"], velocity=vel,
            )
        elif track == "clap":
            audio = synths.synth_clap(
                n_layers=max(1, int(pp["n_layers"])),
                spread_ms=pp["spread_ms"], layer_decay=pp["layer_decay"],
                body_decay=pp["body_decay"], body_freq=pp["body_freq"],
                drive=pp["drive"], fold_amt=pp["fold_amt"],
                velocity=vel,
            )
        elif track == "bass":
            hz = BASS_NOTES.get(pattern.bass_notes[step_index], 65.41)
            audio = synths.synth_bass(
                note_hz=hz, pitch_bend=pp["pitch_bend"],
                bend_time=pp["bend_time"], ks_feedback=pp["ks_feedback"],
                ks_brightness=pp["ks_brightness"], sub_level=pp["sub_level"],
                sub_decay=pp["sub_decay"], body_decay=pp["body_decay"],
                harmonics=pp["harmonics"], drive=pp["drive"],
                asym=pp["asym"], lp_cutoff=pp["lp_cutoff"],
                velocity=vel,
            )
        else:
            continue

        sig = audio[:n] * vel * gain
        buf[:len(sig)] += sig

    buf = np.tanh(buf) * 0.98
    return np.stack([buf, buf], axis=-1).astype(np.float32)
