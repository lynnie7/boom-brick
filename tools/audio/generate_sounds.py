#!/usr/bin/env python3
"""Synthesize the Boom Brick sound effects from code (no samples).

Every sound is built from oscillators, noise, filters and envelopes with fixed
seeds, so a run always writes the same files: 16-bit mono 44.1 kHz WAV in
game/assets/sounds/. Each file is then normalized to a per-category loudness,
faded at both ends and checked (peak, DC, clicks, RMS).

Usage:
    uv run --with numpy --with pillow tools/audio/generate_sounds.py
    uv run --with numpy tools/audio/generate_sounds.py --no-preview
"""
import math
import sys
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "sounds"
PREVIEW = Path(__file__).resolve().parent / "preview_contact.png"
SR = 44100
PEAK_DB = -1.5
PEAK_LIMIT_DB = -1.0
FADE_IN = 0.0015
FADE_OUT = 0.012
EDGE_LIMIT = 0.01

# Target RMS (dBFS, measured over the loud part) per category, and the accepted range.
CATEGORIES = {
    "boom": (-11.0, (-14.0, -8.0)),
    "hit": (-15.0, (-19.0, -11.0)),
    "fx": (-18.0, (-22.0, -14.0)),
    "jingle": (-17.0, (-21.0, -13.0)),
    "soft": (-24.0, (-29.0, -19.0)),
    "ui": (-21.0, (-25.0, -17.0)),
}



def times(duration):
    return np.arange(int(duration * SR)) / SR


def silence(duration):
    return np.zeros(int(duration * SR))


def sweep(f0, f1, duration, curve="exp"):
    t = times(duration)
    x = t / max(duration, 1e-9)
    if curve == "exp":
        return f0 * (f1 / f0) ** x
    return f0 + (f1 - f0) * x


def osc(freq, duration=None, shape="sine", phase=0.0):
    if np.isscalar(freq):
        freq = np.full(int(duration * SR), float(freq))
    ph = phase + np.cumsum(freq) / SR
    frac = ph % 1.0
    if shape == "sine":
        return np.sin(2 * np.pi * ph)
    if shape == "tri":
        return 4.0 * np.abs(frac - 0.5) - 1.0
    if shape == "saw":
        return 2.0 * frac - 1.0
    if shape == "square":
        return np.where(frac < 0.5, 1.0, -1.0)
    raise ValueError(shape)


def noise(duration, seed):
    return np.random.default_rng(seed).uniform(-1.0, 1.0, int(duration * SR))


def decay(duration, tau, attack=0.002):
    t = times(duration)
    env = np.exp(-t / tau)
    if attack > 0:
        env *= np.clip(t / attack, 0.0, 1.0)
    return env


def adsr(duration, attack, hold, release):
    t = times(duration)
    env = np.clip(t / max(attack, 1e-6), 0.0, 1.0)
    tail = np.clip(1.0 - (t - attack - hold) / max(release, 1e-6), 0.0, 1.0)
    return env * np.where(t > attack + hold, tail, 1.0)


def onepole_lp(x, cutoff):
    cut = np.broadcast_to(np.asarray(cutoff, dtype=float), x.shape)
    a = 1.0 - np.exp(-2 * np.pi * cut / SR)
    y = np.empty_like(x)
    state = 0.0
    for i in range(len(x)):
        state += a[i] * (x[i] - state)
        y[i] = state
    return y


def onepole_hp(x, cutoff):
    return x - onepole_lp(x, cutoff)


def svf(x, cutoff, q=0.7, mode="bp"):
    """Chamberlin state variable filter; cutoff may change per sample."""
    cut = np.broadcast_to(np.asarray(cutoff, dtype=float), x.shape)
    f = 2.0 * np.sin(np.pi * np.minimum(cut, SR / 6.0) / SR)
    damp = 1.0 / q
    low = band = 0.0
    y = np.empty_like(x)
    for i in range(len(x)):
        low += f[i] * band
        high = x[i] - low - damp * band
        band += f[i] * high
        y[i] = band if mode == "bp" else low if mode == "lp" else high
    return y


def place(total, part, at):
    start = int(at * SR)
    end = min(len(total), start + len(part))
    if end > start:
        total[start:end] += part[: end - start]
    return total


def pad(x, duration):
    out = silence(duration)
    return place(out, x, 0.0)


def soft_clip(x, drive=1.0):
    return np.tanh(x * drive) / np.tanh(drive)


def bell(freq, duration, tau, partials=((1.0, 1.0), (2.0, 0.35), (3.0, 0.12), (4.2, 0.06)), attack=0.002):
    out = silence(duration)
    for ratio, gain in partials:
        out += gain * osc(freq * ratio, duration) * decay(duration, tau / (ratio ** 0.6), attack)
    return out


def thud(f0, f1, duration, tau):
    return osc(sweep(f0, f1, duration), shape="sine") * decay(duration, tau, 0.001)


def click(duration, seed, centre, q=1.2, tau=0.004):
    return svf(noise(duration, seed) * decay(duration, tau, 0.0003), centre, q)


def note(freq):
    names = {"C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2}
    base = names[freq[0]]
    rest = freq[1:]
    if rest.startswith("#"):
        base += 1
        rest = rest[1:]
    elif rest.startswith("b"):
        base -= 1
        rest = rest[1:]
    return 440.0 * 2 ** ((base + 12 * (int(rest) - 4)) / 12)



def bomb_place():
    d = 0.28
    body = thud(210, 95, d, 0.05)
    knock = click(d, 11, 1300, 2.5, 0.008) * 0.8
    fizz = onepole_hp(noise(d, 12), 5000) * adsr(d, 0.03, 0.05, 0.15) * 0.12
    out = body + knock
    return place(out, fizz, 0.04)


def explosion(seed, pitch, length):
    d = length
    t = times(d)
    sub = osc(sweep(95 * pitch, 34 * pitch, d), shape="sine") * decay(d, 0.22, 0.003)
    rumble = svf(noise(d, seed), sweep(2600 * pitch, 180, d), 0.8, "lp") * decay(d, 0.28, 0.004)
    crack = onepole_hp(noise(d, seed + 1), 900) * decay(d, 0.025, 0.0005)
    rng = np.random.default_rng(seed + 2)
    crackle = silence(d)
    for _ in range(26):
        at = rng.uniform(0.04, d * 0.7)
        pop = click(0.02, int(rng.integers(1 << 30)), rng.uniform(1500, 4500), 1.5, 0.003)
        place(crackle, pop * rng.uniform(0.2, 0.6) * math.exp(-at / 0.25), at)
    wobble = 1.0 + 0.15 * np.sin(2 * np.pi * 9 * t) * np.exp(-t / 0.2)
    out = 1.0 * sub + 1.1 * rumble * wobble + 0.5 * crack + 0.6 * crackle
    return soft_clip(out, 1.6)


def brick_break(seed):
    d = 0.4
    rng = np.random.default_rng(seed)
    out = thud(170, 80, d, 0.05) * 0.8
    for _ in range(9):
        at = rng.uniform(0.0, 0.14)
        out = place(out, click(0.06, int(rng.integers(1 << 30)), rng.uniform(700, 2600), 2.0, 0.012)
                    * rng.uniform(0.5, 1.0), at)
    crumble = svf(noise(d, seed + 9), 900, 0.7, "lp") * adsr(d, 0.01, 0.06, 0.2) * 0.35
    return out + crumble


def bomb_kick():
    d = 0.3
    punch = thud(260, 110, d, 0.035)
    whoosh = svf(noise(d, 21), sweep(500, 2200, d), 1.4) * adsr(d, 0.03, 0.06, 0.18) * 0.7
    return punch + whoosh


def bomb_stop():
    d = 0.18
    return thud(150, 70, d, 0.04) + click(d, 31, 900, 2.0, 0.006) * 0.6


def powerup_pickup():
    d = 0.5
    out = silence(d)
    for i, name in enumerate(["E6", "G#6", "B6", "E7"]):
        out = place(out, bell(note(name), d - i * 0.05, 0.12, ((1.0, 1.0), (2.0, 0.25), (3.0, 0.08))), i * 0.05)
    sparkle = onepole_hp(noise(d, 41), 7000) * decay(d, 0.08, 0.02) * 0.08
    return out + place(silence(d), sparkle, 0.15)


def item_pickup():
    d = 0.45
    out = silence(d)
    for i, (f0, f1) in enumerate([(note("G4"), note("D5")), (note("D5"), note("G5"))]):
        seg = 0.16
        freq = sweep(f0, f1, seg)
        tone = svf(osc(freq, shape="square"), 2400, 0.7, "lp") * 0.6 + osc(freq) * 0.5
        out = place(out, tone * adsr(seg, 0.004, 0.08, 0.07), i * 0.12)
    shine = bell(note("G6"), 0.25, 0.08) * 0.35
    return place(out, shine, 0.24)


def powerup_burn():
    d = 0.35
    sizzle = onepole_hp(noise(d, 51), 3000) * decay(d, 0.09, 0.003)
    sizzle *= 0.6 + 0.4 * np.sin(2 * np.pi * 37 * times(d))
    drop = osc(sweep(900, 260, d), shape="tri") * decay(d, 0.1, 0.005) * 0.45
    return sizzle + drop


def blowgun_puff():
    d = 0.2
    t = times(d)
    breath = svf(noise(d, 71), 1400, 1.2) * adsr(d, 0.004, 0.02, 0.12) * 0.7
    tube = osc(sweep(520, 380, d), shape="tri") * decay(d, 0.05, 0.003) * 0.5
    pop = click(d, 72, 2400, 2.0, 0.003) * 0.8
    whiz = svf(noise(d, 73), 4200 - 1800 * t / d, 3.0) * np.sin(np.pi * t / d) ** 2 * 0.35
    return breath + tube + pop + whiz


def dart_hit():
    d = 1.0
    tock = click(0.06, 81, 1800, 2.5, 0.006) + osc(sweep(900, 600, 0.06), shape="sine") * decay(0.06, 0.012, 0.001)
    out = place(silence(d), tock * 0.9, 0.0)
    w = 0.82
    t = times(w)
    freq = 760 * (1 - 0.3 * t / w) * (1 + 0.12 * np.sin(2 * np.pi * 5.5 * t))
    woo = osc(freq) + 0.25 * osc(freq * 2) + 0.12 * osc(freq * 3)
    woo *= adsr(w, 0.05, 0.45, 0.32) * (0.75 + 0.25 * np.sin(2 * np.pi * 5.5 * t + 1.0))
    return place(out, woo * 0.7, 0.08)


def mine_bury():
    d = 0.5
    out = silence(d)
    for i, at in enumerate([0.0, 0.15]):
        seg = 0.13
        grit = noise(seg, 81 + i) * (np.random.default_rng(83 + i).uniform(0, 1, int(seg * SR)) > 0.7)
        scrape = svf(grit, sweep(500, 1300, seg), 1.0) * adsr(seg, 0.01, 0.05, 0.07)
        out = place(out, scrape * 1.5 + thud(120, 80, seg, 0.03) * 0.5, at)
    arm = bell(note("A5"), 0.12, 0.03, ((1.0, 1.0), (2.0, 0.2))) * 0.3
    return place(out, arm, 0.34)


def hammer_windup():
    d = 0.5
    t = times(d)
    swing = svf(noise(d, 91), sweep(300, 1400, d), 2.0) * (t / d) ** 1.2 * adsr(d, 0.02, 0.43, 0.05)
    rise = osc(sweep(180, 520, d), shape="tri") * (t / d) * adsr(d, 0.02, 0.43, 0.05) * 0.25
    return swing + rise


def hammer_smash():
    d = 0.5
    body = thud(130, 45, d, 0.09) * 1.1
    crack = onepole_hp(noise(d, 101), 1200) * decay(d, 0.012, 0.0003) * 0.9
    ring = bell(1720, d, 0.07, ((1.0, 1.0), (2.71, 0.4))) * 0.18
    debris = svf(noise(d, 102), 1500, 0.8, "lp") * adsr(d, 0.01, 0.03, 0.2) * 0.3
    return soft_clip(body + crack + ring + debris, 1.3)


def pineapple_throw():
    d = 0.4
    t = times(d)
    whoosh = svf(noise(d, 111), 400 + 1500 * np.sin(np.pi * t / d) ** 2, 2.5) * np.sin(np.pi * t / d) ** 2
    hup = osc(sweep(300, 420, 0.08), shape="tri") * adsr(0.08, 0.005, 0.04, 0.035) * 0.35
    return whoosh * 1.2 + place(silence(d), hup, 0.0)


def tree_shake():
    d = 0.55
    t = times(d)
    shake = np.abs(np.sin(2 * np.pi * 11 * t)) ** 2
    leaves = svf(noise(d, 121), 3400, 0.9) * shake * adsr(d, 0.02, 0.18, 0.25) * 0.8
    knock = click(d, 122, 600, 2.0, 0.01) * 0.6
    plop = osc(sweep(700, 280, 0.08)) * decay(0.08, 0.025, 0.002) * 0.9
    return place(leaves + knock, plop, 0.34)


def tree_ripe():
    d = 0.45
    return bell(note("E7"), d, 0.11, ((1.0, 1.0), (2.76, 0.15))) * 0.5 + bell(note("B7"), d, 0.07) * 0.2


def player_death(seed, pitch):
    d = 0.6
    t0 = 0.34
    t = times(t0)
    contour = 520 * pitch * (1 + 0.8 * np.sin(np.pi * np.minimum(t / t0 * 1.3, 1.0))) * (1 - 0.35 * t / t0)
    voice = osc(contour, shape="saw")
    vowel = svf(voice, 900, 2.5) + 0.6 * svf(voice, 1700, 3.0) + 0.2 * svf(voice, 2600, 3.0)
    yelp = vowel * adsr(t0, 0.01, 0.22, 0.1)
    pop = thud(900, 180, 0.12, 0.03) * 0.9 + click(0.12, seed, 2500, 1.0, 0.004) * 0.5
    out = place(silence(d), yelp * 1.3, 0.0)
    out = place(out, pop, 0.3)
    poof = svf(noise(d, seed + 1), 1200, 0.8, "lp") * adsr(d, 0.005, 0.0, 0.25) * 0.25
    return place(out, poof[: int(0.3 * SR)], 0.31)


def countdown_beep():
    d = 0.22
    return bell(note("A5"), d, 0.09, ((1.0, 1.0), (2.0, 0.2), (3.0, 0.08)), 0.003)


def countdown_go():
    d = 0.55
    tone = bell(note("A6"), d, 0.2, ((1.0, 1.0), (2.0, 0.25), (3.0, 0.1)), 0.003)
    return tone + bell(note("E6"), d, 0.2, ((1.0, 0.7), (2.0, 0.2)), 0.003)


def marimba(freq, duration):
    return bell(freq, duration, 0.18, ((1.0, 1.0), (4.0, 0.25), (9.2, 0.05)), 0.002)


def brass(freq, duration, gain=1.0):
    t = times(duration)
    vib = 1 + 0.008 * np.sin(2 * np.pi * 6 * t) * np.clip(t / 0.15, 0, 1)
    tone = osc(freq * vib, shape="saw") * 0.6 + osc(freq * vib * 1.003, shape="saw") * 0.4
    env = adsr(duration, 0.02, duration - 0.08, 0.06)
    return svf(tone, 600 + 2600 * env, 0.8, "lp") * env * gain


def kill_confirm():
    d = 0.38
    out = silence(d)
    for i, name in enumerate(["C6", "G6"]):
        out = place(out, marimba(note(name), d - i * 0.07), i * 0.07)
    return out


def round_win():
    d = 1.3
    out = silence(d)
    for i, name in enumerate(["C5", "E5", "G5"]):
        out = place(out, marimba(note(name), 0.5), i * 0.09)
    for name in ["C6", "E6", "G5"]:
        out = place(out, marimba(note(name), 1.0) * 0.8, 0.27)
    return out


def round_draw():
    d = 1.0
    out = silence(d)
    for i, (f0, f1) in enumerate([(note("G4"), note("G4")), (note("F#4"), note("F4"))]):
        seg = 0.3 if i == 0 else 0.6
        freq = sweep(f0, f1, seg)
        t = times(seg)
        wah = svf(osc(freq, shape="square"), 500 + 900 * np.sin(np.pi * t / seg), 1.6, "lp")
        out = place(out, wah * adsr(seg, 0.01, seg - 0.12, 0.1), i * 0.32)
    return out


def match_win():
    d = 1.9
    out = silence(d)
    for at, name, length in [(0.0, "G4", 0.12), (0.14, "G4", 0.12), (0.28, "G4", 0.12), (0.42, "C5", 0.9)]:
        out = place(out, brass(note(name), length), at)
    for name in ["E5", "G5"]:
        out = place(out, brass(note(name), 0.9, 0.6), 0.42)
    out = place(out, marimba(note("C6"), 1.2) * 0.4, 0.42)
    sparkle = onepole_hp(noise(1.0, 131), 6500) * decay(1.0, 0.25, 0.05) * 0.08
    return place(out, sparkle, 0.45)


def hurry_up():
    d = 1.05
    out = silence(d)
    for i in range(8):
        seg = 0.12
        freq = note("B5") if i % 2 == 0 else note("F#5")
        tone = svf(osc(freq, seg, "square"), 2500, 0.7, "lp") * 0.6 + osc(freq, seg) * 0.5
        out = place(out, tone * adsr(seg, 0.005, 0.09, 0.025), i * 0.13)
    return out


def timer_tick():
    d = 0.09
    return click(d, 141, 2100, 4.0, 0.012) + osc(1500, d) * decay(d, 0.015, 0.001) * 0.5


def block_whistle():
    d = 0.2
    freq = sweep(1900, 900, d)
    tone = osc(freq) * adsr(d, 0.03, 0.12, 0.05)
    air = svf(noise(d, 151), freq, 4.0) * adsr(d, 0.03, 0.12, 0.05) * 0.3
    return tone + air


def block_land(seed, pitch):
    d = 0.3
    body = thud(110 * pitch, 48 * pitch, d, 0.06) * 1.1
    crunch = svf(noise(d, seed), 1400 * pitch, 0.8, "lp") * decay(d, 0.04, 0.001)
    rng = np.random.default_rng(seed + 1)
    grit = silence(d)
    for _ in range(5):
        grit = place(grit, click(0.03, int(rng.integers(1 << 30)), rng.uniform(1500, 3500), 2.0, 0.004)
                     * rng.uniform(0.2, 0.5), rng.uniform(0.01, 0.09))
    return soft_clip(body + crunch * 0.8 + grit, 1.2)


def ui_blip(f0, f1, d=0.07):
    tone = osc(sweep(f0, f1, d), shape="sine") + 0.2 * osc(sweep(f0, f1, d) * 2)
    return tone * adsr(d, 0.002, d * 0.3, d * 0.6) + click(d, 161, 3000, 1.5, 0.002) * 0.2


def ui_two_notes(a, b):
    d = 0.32
    out = place(silence(d), bell(note(a), 0.2, 0.06), 0.0)
    return place(out, bell(note(b), 0.22, 0.08), 0.09)


def ui_error():
    d = 0.32
    out = silence(d)
    for at in [0.0, 0.14]:
        seg = 0.11
        buzz = svf(osc(196, seg, "square"), 900, 0.7, "lp") * adsr(seg, 0.005, 0.07, 0.03)
        out = place(out, buzz, at)
    return out


def teleport():
    """Teleport pad: a bright sci-fi zip that rises, with a shimmer on top."""
    d = 0.45
    freq = sweep(300, 2400, d)
    zap = osc(freq, shape="sine") * adsr(d, 0.01, 0.2, 0.24)
    wobble = osc(freq * 1.5 + 40 * osc(30, d)) * adsr(d, 0.02, 0.15, 0.28) * 0.35
    shimmer = svf(noise(d, 7001), sweep(2000, 6000, d), 6.0) * adsr(d, 0.05, 0.15, 0.25) * 0.25
    return zap + wobble + shimmer


def meteor_fall():
    """A meteor is coming: a long falling whistle over a growing rumble, about the warning length."""
    d = 1.9
    freq = sweep(1600, 300, d)
    whistle = osc(freq) * adsr(d, 0.25, 1.4, 0.25) * 0.5
    air = svf(noise(d, 7002), freq, 3.0) * adsr(d, 0.3, 1.3, 0.3) * 0.5
    rumble = svf(noise(d, 7003), 180, 0.8, "lp") * np.linspace(0.0, 1.0, int(d * SR)) * 0.9
    return whistle + air + rumble


def meteor_hit():
    """A meteor lands: a deep boom with a crunch of torn metal."""
    d = 1.0
    sub = osc(sweep(80, 30, d)) * decay(d, 0.28, 0.002)
    body = svf(noise(d, 7004), sweep(2200, 140, d), 0.9, "lp") * decay(d, 0.2, 0.002)
    clang = bell(note("A2"), d, 0.18, ((1.0, 0.6), (2.7, 0.4), (5.1, 0.2))) * 0.5
    return soft_clip(1.2 * sub + body + clang, 1.6)


# name: (builder, category, trim dB)
def cannon(seed):
    """Pirate cannon: a deep boom with a hard crack and a short smoky tail."""
    d = 1.1
    sub = osc(sweep(70, 28, d), shape="sine") * decay(d, 0.3, 0.002)
    body = svf(noise(d, seed), sweep(1800, 120, d), 0.9, "lp") * decay(d, 0.22, 0.002)
    crack = onepole_hp(noise(d, seed + 1), 1400) * decay(d, 0.018, 0.0004)
    return soft_clip(1.2 * sub + 1.0 * body + 0.8 * crack, 1.8)


def cannon_fuse():
    """Lit fuse before a cannon shot: a fizzing hiss with crackles, about the warning length."""
    d = 1.4
    t = times(d)
    hiss = svf(noise(d, 81), 5200 + 800 * np.sin(2 * np.pi * 7 * t), 2.0) * adsr(d, 0.05, 1.1, 0.2) * 0.5
    rng = np.random.default_rng(82)
    out = hiss
    for _ in range(18):
        at = rng.uniform(0.05, d - 0.2)
        out = place(out, click(0.02, int(rng.integers(1 << 30)), rng.uniform(2500, 6000), 2.0, 0.002)
                    * rng.uniform(0.2, 0.5), at)
    return out


def keeper_whistle():
    """Zookeeper's two-note whistle: feeding time."""
    d = 0.62
    out = silence(d)
    for at, f0, f1, seg in ((0.0, 1850, 2350, 0.22), (0.26, 2350, 1700, 0.34)):
        t = times(seg)
        freq = sweep(f0, f1, seg) * (1 + 0.015 * np.sin(2 * np.pi * 9 * t))
        tone = osc(freq) * adsr(seg, 0.02, seg * 0.5, seg * 0.35)
        breath = svf(noise(seg, 91 + int(at * 10)), f0, 4.0) * adsr(seg, 0.01, seg * 0.4, seg * 0.4) * 0.12
        out = place(out, tone * 0.8 + breath, at)
    return out


def keeper_angry():
    """Zookeeper gets mad: three sharp referee whistle blasts with a pea rattle."""
    d = 0.7
    out = silence(d)
    for i, (at, seg) in enumerate(((0.0, 0.13), (0.17, 0.13), (0.34, 0.3))):
        t = times(seg)
        rattle = 1 + 0.035 * np.sign(np.sin(2 * np.pi * 38 * t))
        freq = 2900 * rattle * (1 - 0.04 * i)
        tone = osc(freq) + 0.18 * osc(freq * 2)
        breath = svf(noise(seg, 141 + i), 3000, 3.0) * 0.18
        out = place(out, (tone + breath) * adsr(seg, 0.008, seg * 0.7, 0.03), at)
    return out


def fall_asleep():
    """A monkey falls asleep: a soft falling lullaby of three bells over a quiet breath."""
    d = 1.1
    out = silence(d)
    for i, name in enumerate(["E6", "C6", "G5"]):
        out = place(out, bell(note(name), 0.6, 0.18, ((1.0, 1.0), (2.0, 0.2), (3.0, 0.05))) * (1 - 0.15 * i), i * 0.16)
    breath = svf(noise(d, 151), 1800, 0.8) * adsr(d, 0.25, 0.3, 0.5) * 0.12
    return out + breath


def banana_land():
    """A thrown power-up lands: a soft plop."""
    d = 0.22
    return thud(380, 140, d, 0.05) * 0.8 + click(d, 131, 1600, 1.6, 0.004) * 0.3


def bubble(freq, d=0.07, rise=1.7):
    """One air bubble: a short sine that slides up as it pops free."""
    return osc(sweep(freq, freq * rise, d)) * decay(d, d * 0.3, 0.002)


def bubble_stream(d, seed, count, lo, hi, start=0.0, density=None):
    """Random bubbles between start and d; density(at) in 0..1 scales each one."""
    rng = np.random.default_rng(seed)
    out = silence(d)
    for _ in range(count):
        at = rng.uniform(start, d - 0.1)
        gain = rng.uniform(0.3, 0.8) * (density(at) if density else 1.0)
        out = place(out, bubble(rng.uniform(lo, hi), rng.uniform(0.04, 0.09)) * gain, at)
    return out


def vent_start():
    """A vent turns on: a rising watery whoosh full of bubbles."""
    d = 0.9
    whoosh = svf(noise(d, 161), sweep(300, 2200, d), 1.4) * adsr(d, 0.25, 0.25, 0.4) * 0.7
    return whoosh + bubble_stream(d, 162, 26, 500, 1400, density=lambda at: min(1.0, 0.4 + at / 0.4))


def vent_rumble():
    """Warning before the vents swap: a deep gurgling rumble that swells, about the warning length."""
    d = 2.4
    t = times(d)
    swell = np.clip(t / 2.0, 0.0, 1.0) ** 1.5
    rumble = svf(noise(d, 171), 140 + 60 * np.sin(2 * np.pi * 3 * t), 1.2, "lp") * (0.3 + 0.7 * swell)
    hum = osc(55 + 6 * np.sin(2 * np.pi * 0.7 * t)) * (0.2 + 0.5 * swell) * 0.4
    gurgle = bubble_stream(d, 172, 34, 220, 600, density=lambda at: 0.25 + 0.75 * min(1.0, at / 2.0))
    return (rumble * 2.0 + hum + gurgle * 0.8) * adsr(d, 0.3, 1.8, 0.3)


def gasp():
    """Air running low: a quick comic inhaled gasp, breath through a rising vowel."""
    d = 0.42
    t = times(d)
    pitch = sweep(260, 520, d)
    voice = osc(pitch, shape="saw") * adsr(d, 0.03, 0.12, 0.2)
    vowel = svf(voice, sweep(700, 1300, d), 4.0) + 0.5 * svf(voice, 2400, 5.0)
    breath = svf(noise(d, 181), sweep(1200, 3000, d), 1.5) * adsr(d, 0.02, 0.15, 0.22) * 0.6
    return (vowel * 0.8 + breath) * (1 + 0.1 * np.sin(2 * np.pi * 18 * t))


def drown():
    """A monkey runs out of air: three falling glugs, a gulp, then bubbles rising away."""
    d = 1.2
    out = silence(d)
    for i, f in enumerate((520, 400, 300)):
        out = place(out, bubble(f, 0.12, 0.6) * 0.9, i * 0.13)
    out = place(out, thud(190, 70, 0.3, 0.08) * 0.8, 0.4)
    rise = bubble_stream(d, 191, 18, 700, 1500, start=0.5, density=lambda at: max(0.2, 1.1 - at))
    return out + rise * 0.7


SOUNDS = {
    "bomb_place": (bomb_place, "hit", 0.0),
    "explosion_1": (lambda: explosion(1001, 1.0, 1.0), "boom", 0.0),
    "explosion_2": (lambda: explosion(1002, 0.92, 1.1), "boom", 0.0),
    "explosion_3": (lambda: explosion(1003, 1.08, 0.95), "boom", 0.0),
    "brick_break_1": (lambda: brick_break(2001), "hit", -1.0),
    "brick_break_2": (lambda: brick_break(2002), "hit", -1.0),
    "bomb_kick": (bomb_kick, "hit", -1.0),
    "bomb_stop": (bomb_stop, "hit", -3.0),
    "powerup_pickup": (powerup_pickup, "jingle", 0.0),
    "item_pickup": (item_pickup, "jingle", 0.0),
    "powerup_burn": (powerup_burn, "fx", 0.0),
    "blowgun_puff": (blowgun_puff, "fx", 0.0),
    "dart_hit": (dart_hit, "jingle", 0.0),
    "mine_bury": (mine_bury, "fx", 0.0),
    "hammer_windup": (hammer_windup, "fx", -1.0),
    "hammer_smash": (hammer_smash, "hit", 1.0),
    "pineapple_throw": (pineapple_throw, "fx", 0.0),
    "tree_shake": (tree_shake, "fx", -1.0),
    "tree_ripe": (tree_ripe, "soft", 0.0),
    "player_death_1": (lambda: player_death(3001, 1.0), "hit", 0.0),
    "player_death_2": (lambda: player_death(3002, 1.12), "hit", 0.0),
    "countdown_beep": (countdown_beep, "jingle", 0.0),
    "countdown_go": (countdown_go, "jingle", 1.0),
    "kill_confirm": (kill_confirm, "jingle", -2.0),
    "round_win": (round_win, "jingle", 0.0),
    "round_draw": (round_draw, "jingle", -1.0),
    "match_win": (match_win, "jingle", 1.0),
    "hurry_up": (hurry_up, "jingle", -1.0),
    "timer_tick": (timer_tick, "soft", 0.0),
    "block_whistle": (block_whistle, "soft", 0.0),
    "cannon": (lambda: cannon(5001), "boom", 0.0),
    "cannon_fuse": (cannon_fuse, "soft", 0.0),
    "keeper_whistle": (keeper_whistle, "fx", 0.0),
    "keeper_angry": (keeper_angry, "fx", 0.0),
    "fall_asleep": (fall_asleep, "fx", 0.0),
    "banana_land": (banana_land, "hit", -3.0),
    "vent_start": (vent_start, "fx", -1.0),
    "vent_rumble": (vent_rumble, "soft", 2.0),
    "gasp": (gasp, "fx", 0.0),
    "drown": (drown, "hit", -2.0),
    "teleport": (teleport, "fx", 0.0),
    "meteor_fall": (meteor_fall, "soft", 2.0),
    "meteor_hit": (meteor_hit, "boom", 0.0),
    "block_land_1": (lambda: block_land(4001, 1.0), "fx", 0.0),
    "block_land_2": (lambda: block_land(4002, 0.9), "fx", 0.0),
    "block_land_3": (lambda: block_land(4003, 1.1), "fx", 0.0),
    "ui_click": (lambda: ui_blip(900, 1400), "ui", 0.0),
    "ui_back": (lambda: ui_blip(1100, 650), "ui", 0.0),
    "ui_slot": (lambda: ui_blip(1300, 1500, 0.05), "ui", -2.0),
    "ui_join": (lambda: ui_two_notes("E5", "A5"), "ui", 0.0),
    "ui_leave": (lambda: ui_two_notes("A5", "E5"), "ui", 0.0),
    "ui_error": (ui_error, "ui", 0.0),
}



def db(value):
    return 20 * math.log10(max(value, 1e-12))


def loud_rms(x):
    """RMS over 10 ms windows louder than -30 dB below the loudest window."""
    win = int(0.01 * SR)
    count = max(1, len(x) // win)
    frames = x[: count * win].reshape(count, win)
    rms = np.sqrt(np.mean(frames ** 2, axis=1))
    loud = rms[rms >= rms.max() * 10 ** (-30 / 20)]
    return float(np.sqrt(np.mean(loud ** 2)))


def master(x, category, trim):
    x = np.asarray(x, dtype=float)
    x = onepole_hp(x, 25.0)
    x -= np.mean(x)
    target = CATEGORIES[category][0] + trim
    x *= 10 ** (target / 20) / max(loud_rms(x), 1e-9)
    ceiling = 10 ** (PEAK_DB / 20)
    peak = np.max(np.abs(x))
    if peak > ceiling:
        knee = ceiling * 0.7
        over = np.abs(x) > knee
        x[over] = np.sign(x[over]) * (knee + (ceiling - knee) * np.tanh((np.abs(x[over]) - knee) / (ceiling - knee)))
    n_in = max(1, int(FADE_IN * SR))
    n_out = max(1, int(FADE_OUT * SR))
    x[:n_in] *= np.sin(np.linspace(0, np.pi / 2, n_in)) ** 2
    x[-n_out:] *= np.cos(np.linspace(0, np.pi / 2, n_out)) ** 2
    x[0] = 0.0
    x[-1] = 0.0
    return x


def to_pcm(x):
    return np.round(np.clip(x, -1.0, 1.0) * 32767).astype("<i2")


def write_wav(path, pcm):
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(SR)
        handle.writeframes(pcm.tobytes())


def check(name, category, trim, pcm):
    x = pcm.astype(float) / 32767
    problems = []
    peak = db(np.max(np.abs(x)))
    rms = db(loud_rms(x))
    dc = float(np.mean(x))
    edge = max(np.max(np.abs(x[:4])), np.max(np.abs(x[-16:])))
    low, high = CATEGORIES[category][1]
    duration = len(x) / SR
    if peak > PEAK_LIMIT_DB:
        problems.append("peak %.2f dB" % peak)
    if not low + trim <= rms <= high + trim:
        problems.append("rms %.1f dB" % rms)
    if abs(dc) > 0.002:
        problems.append("dc %.4f" % dc)
    if edge > EDGE_LIMIT:
        problems.append("edge %.4f" % edge)
    if not 0.04 <= duration <= 2.5:
        problems.append("duration %.2f s" % duration)
    return {"name": name, "category": category, "duration": duration, "peak": peak, "rms": rms,
            "dc": dc, "problems": problems, "samples": x}


def contact_sheet(reports):
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        print("Pillow missing: no preview (add --with pillow)")
        return
    cols, cell_w, cell_h = 3, 420, 90
    rows = math.ceil(len(reports) / cols)
    image = Image.new("RGB", (cols * cell_w, rows * cell_h), "#1E1A24")
    draw = ImageDraw.Draw(image)
    for i, report in enumerate(reports):
        ox, oy = (i % cols) * cell_w, (i // cols) * cell_h
        x = report["samples"]
        width = cell_w - 20
        per = max(1, int(2.5 * SR / width))
        mid = oy + 52
        for px in range(width):
            chunk = x[px * per: (px + 1) * per]
            if len(chunk) == 0:
                break
            top, bottom = float(chunk.max()), float(chunk.min())
            draw.line([(ox + 10 + px, mid - top * 32), (ox + 10 + px, mid - bottom * 32)], fill="#FFC94A")
        draw.line([(ox + 10, mid), (ox + cell_w - 10, mid)], fill="#4A4258")
        draw.text((ox + 10, oy + 4), "%s  %.2fs  pk %.1f  rms %.1f" % (
            report["name"], report["duration"], report["peak"], report["rms"]), fill="#FFFFFF")
    image.save(PREVIEW)
    print("preview: %s" % PREVIEW.relative_to(ROOT))


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    reports = []
    for name, (builder, category, trim) in SOUNDS.items():
        pcm = to_pcm(master(builder(), category, trim))
        write_wav(OUT / ("%s.wav" % name), pcm)
        reports.append(check(name, category, trim, pcm))
    failed = 0
    print("%-18s %-7s %6s %7s %7s  %s" % ("sound", "kind", "sec", "peak", "rms", "status"))
    for r in reports:
        status = "ok" if not r["problems"] else "FAIL " + ", ".join(r["problems"])
        failed += bool(r["problems"])
        print("%-18s %-7s %6.2f %7.1f %7.1f  %s" % (r["name"], r["category"], r["duration"], r["peak"], r["rms"],
                                                    status))
    if "--no-preview" not in sys.argv:
        contact_sheet(reports)
    print("%d sounds, %d failed" % (len(reports), failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
