#!/usr/bin/env python3
"""Generate the original Boom Brick music: composed and synthesized by code.

Run:  uv run --with numpy python tools/audio/generate_music.py
Needs ffmpeg (libvorbis or native vorbis encoder). Deterministic (fixed seeds).

Each track is rendered as a seamless loop: notes and effect tails that pass
the loop end are folded back onto the loop start, and all bus effects are
applied so the wrap is sample-exact. Output: game/assets/music/*.ogg.
Optional args: track names (menu jungle river christmas pirate zoo reef space results).

The committed *.ogg.import files set loop=true (results.ogg: loop_offset=19.0,
the start of its second loop copy). After regenerating, run
`godot --headless --path game --import` so Godot picks up the new audio.
"""
from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

SR = 44100
PAD_S = 6.0                 # extra render time for tails, folded onto loop start
TARGET_LUFS = -17.0
CEILING_DB = -1.6           # sample-peak ceiling before encoding
MAX_PARTIAL_HZ = 8000.0     # keep highs soft (also safe when pitched +12 %)
ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = ROOT / "game" / "assets" / "music"

NOTE_PC = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def midi(name: str) -> int:
    m = re.fullmatch(r"([A-G])([b#]?)(-?\d)", name)
    if not m:
        raise ValueError(name)
    pc = NOTE_PC[m.group(1)] + {"": 0, "#": 1, "b": -1}[m.group(2)]
    return 12 * (int(m.group(3)) + 1) + pc


def hz(m: float) -> float:
    return 440.0 * 2.0 ** ((m - 69) / 12.0)


def db(x: float) -> float:
    return 10.0 ** (x / 20.0)


CHORD_IV = {"": (0, 4, 7), "m": (0, 3, 7), "7": (0, 4, 7, 10), "m7": (0, 3, 7, 10),
            "maj7": (0, 4, 7, 11), "sus4": (0, 5, 7)}


def chord(name: str) -> tuple[int, tuple[int, ...]]:
    m = re.fullmatch(r"([A-G][b#]?)(maj7|m7|sus4|m|7)?", name)
    if not m:
        raise ValueError(name)
    root = midi(m.group(1) + "0") % 12
    return root, CHORD_IV[m.group(2) or ""]


def chord_track(bars: list[str]) -> list[tuple[float, str]]:
    """Bars like 'C' or 'F G' (split evenly) -> list of (start_beat, chord)."""
    out = []
    for i, bar in enumerate(bars):
        parts = bar.split()
        for j, c in enumerate(parts):
            out.append((i * 4 + j * 4 / len(parts), c))
    return out


def chord_at(track: list[tuple[float, str]], beat: float) -> str:
    cur = track[0][1]
    for b, c in track:
        if b <= beat + 1e-6:
            cur = c
        else:
            break
    return cur


def next_chord(track: list[tuple[float, str]], beat: float) -> str:
    for b, c in track:
        if b > beat + 1e-6:
            return c
    return track[0][1]


def voicing(name: str, lo: int, hi: int, prev: list[int] | None) -> list[int]:
    root, iv = chord(name)
    pcs = [(root + i) % 12 for i in iv]
    best, best_cost = None, 1e9
    for inv in range(len(pcs)):
        order = pcs[inv:] + pcs[:inv]
        for base_oct in range(lo // 12, hi // 12 + 1):
            notes, cur = [], base_oct * 12 + order[0]
            if cur < lo:
                continue
            for pc in order:
                while cur % 12 != pc:
                    cur += 1
                notes.append(cur)
                cur += 1
            if notes[-1] > hi:
                continue
            centre = sum(notes) / len(notes)
            target = (lo + hi) / 2 if prev is None else sum(prev) / len(prev)
            cost = abs(centre - target)
            if cost < best_cost:
                best, best_cost = notes, cost
    assert best is not None, (name, lo, hi)
    return best


# Melody notation: "E5/1 G5/.5 r/.5" (duration in beats, '!' = accent)
def parse(text: str, start: float = 0.0) -> list[tuple[float, int, float, float]]:
    out, t = [], start
    for tok in text.split():
        acc = tok.endswith("!")
        tok = tok.rstrip("!")
        n, d = tok.split("/")
        dur = eval(d, {}, {})  # simple fractions like 1/3 are written as .333
        if n != "r":
            out.append((t, midi(n), float(dur), 1.0 if acc else 0.85))
        t += float(dur)
    return out


def phrase(bars: list[str], start_bar: int) -> list[tuple[float, int, float, float]]:
    notes = []
    for i, bar in enumerate(bars):
        ns = parse(bar, (start_bar + i) * 4)
        total = sum(eval(tok.rstrip("!").split("/")[1], {}, {}) for tok in bar.split())
        assert abs(total - 4) < 1e-6, f"bar {start_bar + i} has {total} beats: {bar}"
        notes += ns
    return notes


def tvec(n: int) -> np.ndarray:
    return np.arange(n) / SR


def attack_ramp(x: np.ndarray, a: float) -> np.ndarray:
    n = min(len(x), max(1, int(a * SR)))
    x[:n] *= np.sin(np.linspace(0, np.pi / 2, n)) ** 2
    return x


def release_tail(x: np.ndarray, r: float) -> np.ndarray:
    n = min(len(x), max(1, int(r * SR)))
    x[-n:] *= np.linspace(1, 0, n) ** 2
    return x


def adsr(n: int, gate: int, a: float, d: float, s: float, r: float) -> np.ndarray:
    t = tvec(n)
    env = np.where(t < a, t / max(a, 1e-4), s + (1 - s) * np.exp(-(t - a) / max(d, 1e-4)))
    gate = min(gate, n)
    if gate < n:
        level = env[gate - 1] if gate > 0 else 0.0
        tr = t[gate:] - t[gate]
        env[gate:] = level * np.exp(-tr / max(r, 1e-4) * 3)
    return env


def additive(f: float, n: int, partials, rng, phase_mod: np.ndarray | None = None) -> np.ndarray:
    """partials: (ratio, amp, decay_per_s). Band-limited to MAX_PARTIAL_HZ."""
    t = tvec(n)
    out = np.zeros(n)
    base_phase = 2 * np.pi * f * t if phase_mod is None else phase_mod
    for ratio, amp, dec in partials:
        if f * ratio > MAX_PARTIAL_HZ:
            continue
        ph = rng.uniform(0, 2 * np.pi)
        out += amp * np.sin(ratio * base_phase + ph) * np.exp(-dec * t)
    return out


def shaped_noise(n: int, rng, lo: float, hi: float, order: int = 2) -> np.ndarray:
    """White noise band-limited in the frequency domain (smooth Butterworth-like)."""
    if n < 4:
        return np.zeros(n)
    spec = np.fft.rfft(rng.standard_normal(n))
    f = np.fft.rfftfreq(n, 1 / SR) + 1e-3
    hp = 1 / np.sqrt(1 + (lo / f) ** (2 * order)) if lo > 0 else 1.0
    lp = 1 / np.sqrt(1 + (f / hi) ** (2 * order))
    x = np.fft.irfft(spec * hp * lp, n)
    return x / (np.std(x) + 1e-12)


def lowpass_fft(x: np.ndarray, cutoff: float, order: int = 2) -> np.ndarray:
    n = x.shape[-1]
    f = np.fft.rfftfreq(n, 1 / SR)
    h = 1 / np.sqrt(1 + (f / cutoff) ** (2 * order))
    return np.fft.irfft(np.fft.rfft(x, axis=-1) * h, n, axis=-1)


# Instruments (all return mono float arrays, peak around 1 at vel 1)
def inst_marimba(f, dur, vel, rng):
    n = int(min(1.6, max(dur, 0.4) + 0.9) * SR)
    x = additive(f, n, [(1, 1.0, 3.2 + f / 400), (3.93, 0.32 * vel, 11), (9.2, 0.06 * vel, 24)], rng)
    click = shaped_noise(int(0.006 * SR), rng, 300, 2500) * np.exp(-tvec(int(0.006 * SR)) * 700)
    x[: len(click)] += 0.12 * vel * click
    return release_tail(attack_ramp(x, 0.002), 0.05) * vel


def inst_steelpan(f, dur, vel, rng):
    n = int(min(1.8, dur + 0.8) * SR)
    t = tvec(n)
    bend = 2 * np.pi * np.cumsum(f * (1 + 0.012 * np.exp(-t * 25))) / SR
    x = additive(f, n, [(1, 1.0, 2.2), (2.0, 0.55, 3.2), (3.0, 0.18, 5.0), (4.02, 0.09, 7.0),
                        (5.03, 0.04, 9.0)], rng, bend)
    x *= np.minimum(1, 0.9 + 0.1 * np.exp(-t * 3))
    return release_tail(attack_ramp(x, 0.006), 0.08) * vel


def inst_glock(f, dur, vel, rng):
    n = int(min(2.2, dur + 1.2) * SR)
    x = additive(f, n, [(1, 1.0, 1.9), (2.76, 0.22 * vel, 5.0), (5.40, 0.06 * vel, 9.0)], rng)
    return release_tail(attack_ramp(x, 0.0015), 0.1) * vel


def inst_celesta(f, dur, vel, rng):
    n = int(min(1.8, dur + 0.9) * SR)
    x = additive(f, n, [(1, 1.0, 2.6), (2.0, 0.18, 5.0), (3.0, 0.05, 8.0), (4.0, 0.07, 9.0)], rng)
    return release_tail(attack_ramp(x, 0.003), 0.08) * vel


def inst_pluck(f, dur, vel, rng, bright=1.0, decay=1.0):
    """Plucked string (bass, ukulele, harp): saw partials, higher ones die faster."""
    n = int((min(dur, 2.5) + 0.06) * SR)
    t = tvec(n)
    x = np.zeros(n)
    for k in range(1, 40):
        if f * k > min(MAX_PARTIAL_HZ, 4000 * bright):
            break
        x += np.sin(2 * np.pi * f * k * t + rng.uniform(0, 6.28)) / k * \
            np.exp(-t * decay * (1.2 + 2.2 * (k - 1) ** 0.9 / bright))
    gate = int(dur * SR)
    if gate < n:
        x[gate:] *= np.exp(-tvec(n - gate) * 60)
    return release_tail(attack_ramp(x, 0.002), 0.01) * vel


def inst_bass(f, dur, vel, rng):
    x = inst_pluck(f, dur, vel, rng, bright=0.35, decay=0.7)
    n = len(x)
    t = tvec(n)
    sub = np.sin(2 * np.pi * f * t) * np.exp(-t * 1.5)
    gate = int(dur * SR)
    if gate < n:
        sub[gate:] *= np.exp(-tvec(n - gate) * 60)
    return 0.6 * x + 0.55 * attack_ramp(release_tail(sub, 0.01), 0.004) * vel


def osc_phase(f, n, vib_depth=0.0, vib_rate=5.5, vib_delay=0.2):
    t = tvec(n)
    vib = vib_depth * np.clip((t - vib_delay) / 0.25, 0, 1) * np.sin(2 * np.pi * vib_rate * t)
    return 2 * np.pi * np.cumsum(f * (1 + vib)) / SR


def inst_chip(f, dur, vel, rng, duty=0.5, soft=2600.0):
    """Band-limited pulse wave, gently low-passed (toy chiptune lead)."""
    n = int((dur + 0.12) * SR)
    ph = osc_phase(f, n, 0.004)
    x = np.zeros(n)
    for k in range(1, 60):
        if f * k > MAX_PARTIAL_HZ:
            break
        a = np.sin(np.pi * k * duty) / k * np.exp(-f * k / soft)
        if abs(a) > 1e-4:
            x += a * np.sin(k * ph)
    x *= adsr(n, int(dur * SR), 0.008, 0.15, 0.6, 0.07)
    return x / 0.9 * vel


def inst_flute(f, dur, vel, rng):
    n = int((dur + 0.15) * SR)
    ph = osc_phase(f, n, 0.005, 5.0, 0.25)
    x = np.sin(ph) + 0.18 * np.sin(2 * ph) + 0.06 * np.sin(3 * ph)
    breath = shaped_noise(n, rng, 800, 3000) * 0.015
    x = (x + breath) * adsr(n, int(dur * SR), 0.04, 0.3, 0.8, 0.1)
    return x * vel


def inst_brass(f, dur, vel, rng):
    n = int((dur + 0.2) * SR)
    t = tvec(n)
    ph = osc_phase(f, n, 0.005, 5.2, 0.35)
    cut = 700 + 1900 * (1 - np.exp(-t * 14)) * (0.75 + 0.25 * np.exp(-t * 2))
    x = np.zeros(n)
    for k in range(1, 40):
        if f * k > MAX_PARTIAL_HZ:
            break
        x += np.sin(k * ph) / k * np.exp(-(f * k) / cut)
    x *= adsr(n, int(dur * SR), 0.03, 0.4, 0.75, 0.15)
    return x * vel


def inst_pad(f, dur, vel, rng):
    n = int((dur + 0.4) * SR)
    x = np.zeros(n)
    for det in (-0.004, 0.0, 0.0045):
        ph = osc_phase(f * (1 + det), n)
        ph = ph + rng.uniform(0, 6.28)
        for k in range(1, 12):
            if f * k > 2500:
                break
            x += np.sin(k * ph) / k * np.exp(-k / 4)
    x *= adsr(n, int(dur * SR), 0.25, 0.8, 0.7, 0.35)
    return x * vel / 3


INSTRUMENTS = {"marimba": inst_marimba, "steelpan": inst_steelpan, "glock": inst_glock,
               "celesta": inst_celesta, "bass": inst_bass, "chip": inst_chip,
               "chip25": lambda f, d, v, r: inst_chip(f, d, v, r, duty=0.25, soft=2200),
               "flute": inst_flute, "brass": inst_brass, "pad": inst_pad,
               "uke": lambda f, d, v, r: inst_pluck(f, d, v, r, bright=0.9, decay=1.6),
               "harp": lambda f, d, v, r: inst_pluck(f, d, v, r, bright=0.7, decay=1.0),
               "pizz": lambda f, d, v, r: inst_pluck(f, min(d, 0.25), v, r, bright=0.5, decay=4.0)}


# Drums (pre-rendered one-shots, a few seeded variants each)
def make_drums(seed: int) -> dict[str, list[np.ndarray]]:
    rng = np.random.default_rng(seed)
    kit: dict[str, list[np.ndarray]] = {}

    def add(name, fn, variants=3):
        kit[name] = [fn() for _ in range(variants)]

    def kick():
        n = int(0.38 * SR); t = tvec(n)
        ph = 2 * np.pi * np.cumsum(48 + 120 * np.exp(-t * 32)) / SR
        x = np.sin(ph) * np.exp(-t * 8.5)
        x[: int(0.003 * SR)] += shaped_noise(int(0.003 * SR), rng, 1000, 4000) * 0.15
        return attack_ramp(x, 0.0008)

    def snare():
        n = int(0.25 * SR); t = tvec(n)
        tone = np.sin(2 * np.pi * 185 * t * (1 + 0.15 * np.exp(-t * 40))) * np.exp(-t * 22)
        nz = shaped_noise(n, rng, 900, 5000) * np.exp(-t * 20)
        return attack_ramp(0.55 * tone + 0.32 * nz, 0.001)

    def clap():
        n = int(0.3 * SR); t = tvec(n)
        nz = shaped_noise(n, rng, 900, 3500)
        env = np.exp(-t * 18) * 0.6
        for off in (0.0, 0.011, 0.022):
            env += np.where(t >= off, np.exp(-(t - off) * 180), 0) * 0.7
        return attack_ramp(nz * env * 0.35, 0.0005)

    def hat(closed=True):
        n = int((0.08 if closed else 0.35) * SR); t = tvec(n)
        nz = shaped_noise(n, rng, 6500, 10000, 3)
        return attack_ramp(nz * np.exp(-t * (55 if closed else 10)) * 0.22, 0.0005)

    def shaker():
        n = int(0.09 * SR); t = tvec(n)
        nz = shaped_noise(n, rng, 4500, 9000)
        env = (1 - np.exp(-t * 120)) * np.exp(-t * 45)
        return nz * env * 0.2

    def bongo(f0, dec):
        def fn():
            n = int(0.3 * SR); t = tvec(n)
            ph = 2 * np.pi * np.cumsum(f0 * (1 + 0.25 * np.exp(-t * 60))) / SR
            x = np.sin(ph) * np.exp(-t * dec) + 0.25 * np.sin(1.52 * ph) * np.exp(-t * dec * 1.8)
            x[: int(0.004 * SR)] += shaped_noise(int(0.004 * SR), rng, 600, 3000) * 0.12
            return attack_ramp(x * 0.7, 0.0008)
        return fn

    def wood():
        n = int(0.12 * SR); t = tvec(n)
        x = (np.sin(2 * np.pi * 880 * t) + 0.4 * np.sin(2 * np.pi * 1390 * t)) * np.exp(-t * 55)
        return attack_ramp(x * 0.45, 0.0005)

    def tom(f0):
        def fn():
            n = int(0.45 * SR); t = tvec(n)
            ph = 2 * np.pi * np.cumsum(f0 * (1 + 0.4 * np.exp(-t * 25))) / SR
            x = np.sin(ph) * np.exp(-t * 9)
            x[: int(0.004 * SR)] += shaped_noise(int(0.004 * SR), rng, 500, 3000) * 0.1
            return attack_ramp(x * 0.75, 0.001)
        return fn

    def bells():
        n = int(0.32 * SR); t = tvec(n)
        x = np.zeros(n)
        for _ in range(7):  # several little jingles, slightly spread in time
            off = rng.uniform(0, 0.02)
            for _p in range(3):
                fr = rng.uniform(4200, 7600)
                x += np.where(t >= off, np.sin(2 * np.pi * fr * (t - off)) *
                              np.exp(-(t - off) * rng.uniform(18, 30)), 0)
        nz = shaped_noise(n, rng, 5000, 9000) * np.exp(-t * 35) * 0.4
        x = x / 21 + nz * 0.5
        return attack_ramp(x * 0.5, 0.001)

    def tamb():
        n = int(0.18 * SR); t = tvec(n)
        nz = shaped_noise(n, rng, 5000, 9500)
        ring = sum(np.sin(2 * np.pi * rng.uniform(5000, 7500) * t) for _ in range(4)) / 4
        return attack_ramp((nz * 0.6 + ring * 0.4) * np.exp(-t * 28) * 0.25, 0.0005)

    def timp():
        n = int(1.2 * SR); t = tvec(n)
        x = np.sin(2 * np.pi * 98 * t * (1 + 0.02 * np.exp(-t * 8))) * np.exp(-t * 3.5)
        x += 0.3 * np.sin(2 * np.pi * 98 * 1.5 * t) * np.exp(-t * 5)
        x[: int(0.01 * SR)] += shaped_noise(int(0.01 * SR), rng, 200, 2000) * 0.15
        return attack_ramp(x * 0.8, 0.002)

    def cymbal():
        n = int(2.0 * SR); t = tvec(n)
        nz = shaped_noise(n, rng, 3500, 9000, 2)
        return attack_ramp(nz * np.exp(-t * 2.2) * 0.13, 0.002)

    add("kick", kick); add("snare", snare); add("clap", clap)
    add("hat", hat, 4); add("ohat", lambda: hat(False), 2); add("shaker", shaker, 4)
    add("bongo_hi", bongo(420, 22)); add("bongo_lo", bongo(300, 18))
    add("conga_hi", bongo(260, 11)); add("conga_lo", bongo(190, 9))
    add("wood", wood, 2); add("tom_hi", tom(170), 2); add("tom_lo", tom(115), 2)
    add("bells", bells, 4); add("tamb", tamb, 3); add("timp", timp, 2); add("cymbal", cymbal, 1)
    return kit


DRUM_MIX = {  # name: (gain, pan, reverb send)
    "kick": (1.0, 0.0, 0.03), "snare": (0.6, 0.05, 0.18), "clap": (0.55, -0.05, 0.2),
    "hat": (0.45, 0.3, 0.05), "ohat": (0.35, 0.3, 0.1), "shaker": (0.5, -0.35, 0.08),
    "bongo_hi": (0.42, 0.45, 0.12), "bongo_lo": (0.45, 0.35, 0.12),
    "conga_hi": (0.45, -0.4, 0.12), "conga_lo": (0.5, -0.3, 0.12),
    "wood": (0.3, -0.5, 0.15), "tom_hi": (0.5, 0.25, 0.2), "tom_lo": (0.55, -0.2, 0.2),
    "bells": (0.42, 0.4, 0.15), "tamb": (0.4, -0.45, 0.1), "timp": (0.7, 0.0, 0.25),
    "cymbal": (0.6, 0.15, 0.3),
}


class Song:
    def __init__(self, name: str, bpm: float, bars: int, seed: int, intro_beats: float = 0.0):
        self.name, self.bpm, self.bars = name, bpm, bars
        self.intro_beats = intro_beats
        self.rng = np.random.default_rng(seed)
        self.kit = make_drums(seed + 1000)
        self.loop_start = self.s(intro_beats)
        self.total = self.s(intro_beats + bars * 4)  # sample-exact, whole bars
        n = self.total + int(PAD_S * SR)
        self.inst = np.zeros((2, n)); self.inst_rev = np.zeros((2, n)); self.inst_dly = np.zeros((2, n))
        self.drum = np.zeros((2, n)); self.drum_rev = np.zeros((2, n))
        self.kicks: list[int] = []
        self.duck_depth = 0.0

    def s(self, beat: float) -> int:
        return int(round(beat * 60.0 / self.bpm * SR))

    def beat_s(self) -> float:
        return 60.0 / self.bpm

    def _put(self, bus, rev_bus, x, pos, pan, gain, rev):
        if pos < 0:
            pos += self.total - self.loop_start  # pickup notes wrap to the loop end
        end = min(pos + len(x), bus.shape[1])
        x = x[: end - pos]
        lg, rg = np.cos((pan + 1) * np.pi / 4), np.sin((pan + 1) * np.pi / 4)
        bus[0, pos:end] += x * gain * lg * 1.414
        bus[1, pos:end] += x * gain * rg * 1.414
        if rev_bus is not None and rev > 0:
            rev_bus[0, pos:end] += x * gain * rev * lg * 1.414
            rev_bus[1, pos:end] += x * gain * rev * rg * 1.414
        return lg, rg, pos, end, x

    def note(self, instr, beat, m, dur_beats, vel=0.85, gain=1.0, pan=0.0, rev=0.2, dly=0.0,
             jitter=0.004):
        rng = self.rng
        v = float(np.clip(vel * (1 + rng.normal(0, 0.05)), 0.1, 1.1))
        x = INSTRUMENTS[instr](hz(m), dur_beats * self.beat_s(), v, rng)
        pos = self.loop_start + self.s(beat)
        if beat >= 0:
            pos = max(0, pos + int(rng.normal(0, jitter) * SR))
        lg, rg, p, e, xx = self._put(self.inst, self.inst_rev, x, pos, pan, gain, rev)
        if dly > 0:
            self.inst_dly[0, p:e] += xx * gain * dly * lg
            self.inst_dly[1, p:e] += xx * gain * dly * rg

    def notes(self, instr, seq, transpose=0, **kw):
        for beat, m, d, v in seq:
            self.note(instr, beat, m + transpose, d, v, **kw)

    def hit(self, name, beat, vel=1.0, jitter=0.0015):
        rng = self.rng
        variants = self.kit[name]
        x = variants[rng.integers(len(variants))]
        gain, pan, rev = DRUM_MIX[name]
        v = vel * (1 + rng.normal(0, 0.06))
        pos = self.loop_start + self.s(beat) + int(rng.normal(0, jitter) * SR)
        pos = max(pos, 0)
        if name == "kick" and beat >= 0:
            self.kicks.append(pos)
        self._put(self.drum, self.drum_rev, x, pos, pan, gain * v, rev)

    def bass_line(self, ct, bar0, nbars, pattern, octave_lo=28, instr="bass", gain=1.0, vel=0.9):
        for b in range(bar0, bar0 + nbars):
            for beat, spec, dur in pattern:
                at = b * 4 + beat
                c = chord_at(ct, at)
                root, iv = chord(c)
                r = octave_lo + (root - octave_lo) % 12
                if spec == "R":
                    m = r
                elif spec == "5":
                    m = r + 7
                elif spec == "O":
                    m = r + 12
                elif spec == "3":
                    m = r + iv[1]
                elif spec == "A":  # approach the next chord root from a step below/above
                    nr, _ = chord(next_chord(ct, at))
                    nr = octave_lo + (nr - octave_lo) % 12
                    m = nr - 1 if (b + beat) % 2 else nr + 2
                else:
                    raise ValueError(spec)
                self.note(instr, at, m, dur, vel, gain=gain, pan=0.0, rev=0.03, jitter=0.002)

    def comp(self, ct, bar0, nbars, pattern, instr, lo, hi, gain=0.5, pan=0.0, rev=0.25, dly=0.0,
             strum=0.012):
        prev = None
        for b in range(bar0, bar0 + nbars):
            for beat, dur, vel, up in pattern:
                at = b * 4 + beat
                v = voicing(chord_at(ct, at), lo, hi, prev)
                prev = v
                order = v[::-1] if up else v
                for i, m in enumerate(order):
                    self.note(instr, at + i * strum / self.beat_s(), m, dur, vel, gain=gain / len(v) ** 0.5,
                              pan=pan, rev=rev, dly=dly)

    def arp(self, ct, bar0, nbars, step, idx, instr, lo, hi, dur=None, gain=0.4, pan=0.0, rev=0.3,
            dly=0.0, vel=0.7):
        prev = None
        n_steps = int(4 / step)
        for b in range(bar0, bar0 + nbars):
            for k in range(n_steps):
                at = b * 4 + k * step
                v = voicing(chord_at(ct, at), lo, hi, prev)
                prev = v
                tones = v + [x + 12 for x in v]
                m = tones[idx[k % len(idx)] % len(tones)]
                acc = 1.0 if k % (n_steps // 4 or 1) == 0 else 0.8
                self.note(instr, at, m, dur or step * 1.5, vel * acc, gain=gain, pan=pan, rev=rev, dly=dly)

    def drums(self, bar0, nbars, pattern: dict[str, list], vel=1.0, every=1):
        for b in range(bar0, bar0 + nbars, every):
            for name, hits in pattern.items():
                for h in hits:
                    beat, v = (h, 1.0) if not isinstance(h, tuple) else h
                    self.hit(name, b * 4 + beat, v * vel)

    def render(self, loop: bool = True) -> np.ndarray:
        """loop=True: fold tails onto the loop start (seamless). False: linear, with tail."""
        # delay: ping-pong, dotted eighth, lowpassed
        d = self.s(0.75)
        dly_out = np.zeros_like(self.inst_dly)
        src = lowpass_fft(self.inst_dly, 3500)
        for k in range(1, 5):
            ch = (k + 1) % 2
            shifted = np.zeros(src.shape[1])
            shifted[k * d:] = (src[0] + src[1])[: src.shape[1] - k * d] * 0.5
            dly_out[ch] += shifted * 0.42 ** (k - 1)
        rev_in = self.inst_rev + self.drum_rev + dly_out * 0.3
        rev = reverb(rev_in, self.rng)
        inst = self.inst + dly_out * 0.6 + rev
        if not loop:
            return master_eq(inst + self.drum, 0)
        inst = fold(inst, self.total, self.loop_start)
        drum = fold(self.drum, self.total, self.loop_start)
        if self.duck_depth > 0 and self.kicks:
            env = np.ones(self.total)
            dn = int(0.18 * SR)
            shape = 1 - self.duck_depth * np.exp(-tvec(dn) * 22) * np.clip(tvec(dn) / 0.004, 0, 1)
            for p in self.kicks:
                end = min(p + dn, self.total)
                env[p:end] = np.minimum(env[p:end], shape[: end - p])
                if p + dn > self.total:  # wrap into the loop start
                    rest = p + dn - self.total
                    s0 = self.loop_start
                    env[s0:s0 + rest] = np.minimum(env[s0:s0 + rest], shape[dn - rest:])
            inst *= env
        mix = inst + drum
        mix = master_eq(mix, self.loop_start)
        return mix


def fold(x: np.ndarray, total: int, loop_start: int) -> np.ndarray:
    out = x[:, :total].copy()
    tail = x[:, total:]
    L = total - loop_start
    pos = 0
    while pos < tail.shape[1]:
        chunk = tail[:, pos:pos + L]
        out[:, loop_start:loop_start + chunk.shape[1]] += chunk
        pos += L
    return out


def reverb(x: np.ndarray, rng) -> np.ndarray:
    """Convolution with a synthetic stereo room (1.3 s, low-mid and highs trimmed)."""
    n_ir = int(1.6 * SR)
    t = tvec(n_ir)
    irs = []
    for ch in range(2):
        ir = rng.standard_normal(n_ir) * 10 ** (-3 * t / 1.3)
        ir[: int(0.018 * SR)] = 0  # pre-delay
        for _ in range(6):  # early reflections
            k = int(rng.uniform(0.018, 0.06) * SR)
            ir[k] += rng.uniform(-1.5, 1.5)
        spec = np.fft.rfft(ir)
        f = np.fft.rfftfreq(n_ir, 1 / SR) + 1e-3
        spec *= 1 / np.sqrt(1 + (350 / f) ** 4) / np.sqrt(1 + (f / 5000) ** 2)
        ir = np.fft.irfft(spec, n_ir)
        irs.append(ir / np.sqrt(np.sum(ir ** 2)) * 0.9)
    n = x.shape[1]
    size = 1 << int(np.ceil(np.log2(n + n_ir)))
    out = np.zeros_like(x)
    for ch in range(2):
        y = np.fft.irfft(np.fft.rfft(x[ch], size) * np.fft.rfft(irs[ch], size), size)
        out[ch] = y[:n]
    return out


def master_eq(x: np.ndarray, loop_start: int) -> np.ndarray:
    """Zero-phase circular EQ over the loop: HPF 35 Hz, dips for SFX room, soft highs."""
    n = x.shape[1]
    f = np.fft.rfftfreq(n, 1 / SR) + 1e-3

    def bell(fc, gain_db, q):
        return 10 ** (gain_db / 20 * np.exp(-(np.log2(f / fc) * q) ** 2))

    h = 1 / np.sqrt(1 + (35 / f) ** 4)
    h = h * bell(320, -1.5, 1.2) * bell(2900, -2.5, 1.0)
    h = h * 10 ** (-3.5 / 20 * (1 / (1 + (9000 / f) ** 2)))  # high shelf
    h = h / np.sqrt(1 + (f / 14000) ** 4)  # gentle top roll-off
    h[0] = 0.0  # no DC
    return np.fft.irfft(np.fft.rfft(x, axis=1) * h, n, axis=1)


def limiter(x: np.ndarray, ceiling: float, block: int = 128) -> np.ndarray:
    """Circular look-ahead peak limiter + soft safety clip (seamless on loops)."""
    n = x.shape[1]
    nb = int(np.ceil(n / block))
    pad = np.zeros((2, nb * block)); pad[:, :n] = np.abs(x)
    peak = pad.reshape(2, nb, block).max(axis=(0, 2))
    g = np.minimum(1.0, ceiling / np.maximum(peak, 1e-9))
    m = np.min(np.stack([np.roll(g, k) for k in range(-3, 4)]), axis=0)
    sm = np.mean(np.stack([np.roll(m, k) for k in range(-2, 3)]), axis=0)
    centres = np.arange(nb) * block + block / 2
    gain = np.interp(np.arange(n), np.concatenate([[centres[-1] - nb * block], centres,
                                                    [centres[0] + nb * block]]),
                     np.concatenate([[sm[-1]], sm, [sm[0]]]))
    y = x * gain
    thr = ceiling * 0.9
    a = np.abs(y)
    over = a > thr
    y[over] = np.sign(y[over]) * (thr + (ceiling - thr) * np.tanh((a[over] - thr) / (ceiling - thr)))
    return y


def song_menu() -> Song:
    s = Song("menu", 100, 24, seed=101)
    s.duck_depth = 0.12
    A = ["F", "Am7", "Bbmaj7", "C", "F", "Dm7", "Gm7", "C7"]
    B = ["Bb", "C", "Am7", "Dm7", "Gm7", "C", "Fmaj7", "C7"]
    ct = chord_track(A + B + A)
    melA = ["C5/1 F5/.5 A5/1 G5/.5 F5/1", "E5/1.5 G5/.5 C5/2", "D5/1 F5/.5 A5/1 G5/.5 F5/.5 D5/.5",
            "E5/3 r/1", "C5/1 F5/.5 A5/1 C6/.5 A5/1", "F5/1.5 E5/.5 D5/1 A4/1",
            "Bb4/.5 D5/.5 F5/.5 A5/.5 G5/1 F5/.5 D5/.5", "E5/2 r/2"]
    melB = ["D5/.5 F5/.5 Bb5/1.5 A5/.5 F5/1", "E5/.5 G5/.5 C6/1.5 Bb5/.5 G5/1",
            "A5/1 G5/.5 E5/.5 C5/1 E5/1", "D5/3 r/1", "Bb4/.5 D5/.5 G5/1 F5/.5 D5/.5 Bb4/1",
            "C5/.5 E5/.5 G5/1 Bb5/1 A5/.5 G5/.5", "A5/1.5 G5/.5 F5/1 E5/1", "G5/2 r/2"]
    melA2 = melA[:6] + ["Bb4/.5 D5/.5 F5/.5 Bb5/.5 A5/1 G5/.5 E5/.5", "F5/1 E5/1 r/2"]
    s.notes("flute", phrase(melA, 0), gain=0.42, pan=0.1, rev=0.3, dly=0.12)
    s.notes("chip", phrase(melB, 8), gain=0.2, pan=-0.1, rev=0.3, dly=0.15)
    s.notes("flute", phrase(melB, 8), transpose=-12, gain=0.16, pan=0.2, rev=0.3)
    s.notes("flute", phrase(melA2, 16), gain=0.42, pan=0.1, rev=0.3, dly=0.12)
    s.notes("glock", phrase(melA2, 16), transpose=12, gain=0.07, pan=-0.3, rev=0.35)
    s.comp(ct, 0, 24, [(0, 1.0, 0.9, False), (1.5, 0.5, 0.55, True), (2, 1.0, 0.8, False),
                       (2.5, 0.5, 0.5, True), (3.5, 0.5, 0.6, True)],
           "uke", 57, 72, gain=0.32, pan=-0.25, rev=0.25)
    s.arp(ct, 8, 8, 0.5, [0, 2, 1, 3, 2, 4, 3, 5], "celesta", 65, 79, gain=0.1, pan=0.4, rev=0.35,
          dly=0.15)
    s.bass_line(ct, 0, 24, [(0, "R", 1.25), (1.5, "5", 0.5), (2, "O", 1.0), (3, "5", 0.5),
                            (3.5, "A", 0.5)], gain=0.55)
    pat = {"kick": [0, 2.5], "wood": [(1, 0.8), (3, 0.8)], "shaker": [0.5, 1.5, 2.5, 3.5, (1, .6),
                                                                    (3, .6)]}
    s.drums(0, 24, pat, vel=0.7)
    for end in (7, 15, 23):  # gentle fills
        s.hit("conga_hi", end * 4 + 3, 0.7); s.hit("conga_lo", end * 4 + 3.5, 0.7)
    return s


def song_jungle() -> Song:
    s = Song("jungle", 128, 32, seed=202)
    s.duck_depth = 0.22
    A = ["G", "Em", "C", "D", "G", "Em", "C D", "G"]
    B = ["C", "D", "Bm", "Em", "C", "D", "Am7", "D7"]
    C = ["Em", "C", "G", "D", "Em", "C", "Am", "D"]
    ct = chord_track(A + A + B + C)
    melA = ["D5/.5 B4/.5 D5/.5 G5/.5 r/.5 F#5/.25 G5/.25 A5/.5 G5/.5",
            "E5/.5 G5/.5 B5/.75 A5/.25 G5/.5 E5/.5 r/1",
            "C5/.5 E5/.5 G5/.5 C6/.5 B5/.5 G5/.5 E5/.5 G5/.5", "A5/1.5 F#5/.5 D5/1 r/1",
            "D5/.5 B4/.5 D5/.5 G5/.5 r/.5 F#5/.25 G5/.25 B5/.5 A5/.5",
            "G5/.5 E5/.5 B4/.5 E5/.5 G5/.75 F#5/.25 E5/1",
            "E5/.5 G5/.5 C6/.5 B5/.5 A5/.5 F#5/.5 D5/.5 E5/.25 F#5/.25",
            "G5/1.5 r/.5 D5/.25 E5/.25 G5/.5 r/1"]
    melA2 = melA[:6] + ["E5/.5 G5/.5 C6/.5 E6/.5 D6/.5 C6/.25 B5/.25 A5/.5 F#5/.5",
                        "G5/.5 B5/.5 D6/1 r/2"]
    melB = ["E5/1 G5/.5 E5/.5 C5/1 r/1", "F#5/1 A5/.5 F#5/.5 D5/1 r/.5 D5/.5",
            "B4/.5 D5/.5 F#5/.5 B5/1 A5/.5 F#5/.5 D5/.5", "E5/1.5 G5/.5 B5/1 G5/1",
            "C6/1 B5/.5 G5/.5 E5/1 G5/.5 C6/.5", "A5/1 F#5/.5 A5/.5 D6/1 r/1",
            "C6/.5 B5/.5 A5/.5 G5/.5 E5/.5 G5/.5 A5/.5 C6/.5", "B5/.5 A5/.5 F#5/.5 D5/.5 C5/1 r/1"]
    melC = ["E4/.5 r/.5 G4/.5 r/.5 B4/.5 A4/.5 G4/1", "E4/.5 r/.5 G4/.5 r/.5 C5/.5 B4/.5 G4/1",
            "D4/.5 r/.5 G4/.5 r/.5 B4/.5 D5/.5 B4/1", "A4/.5 r/.5 D5/.5 r/.5 F#5/.5 E5/.5 D5/1",
            "E5/.5 r/.5 G5/.5 r/.5 B5/.5 A5/.5 G5/1", "E5/.5 r/.5 G5/.5 r/.5 C6/.5 B5/.5 G5/1",
            "A5/.5 C6/.5 E6/.5 C6/.5 A5/.5 C6/.5 E6/.5 A5/.5",
            "F#5/.25 G5/.25 A5/.25 B5/.25 C6/.25 D6/.25 C6/.25 B5/.25 A5/.5 F#5/.5 D5/1"]
    s.notes("marimba", phrase(melA, 0), gain=0.55, pan=0.15, rev=0.2)
    s.notes("marimba", phrase(melA2, 8), gain=0.55, pan=0.15, rev=0.2)
    s.notes("chip25", phrase(melA2, 8), transpose=-12, gain=0.1, pan=-0.3, rev=0.2, dly=0.15)
    s.notes("chip", phrase(melB, 16), gain=0.24, pan=-0.1, rev=0.25, dly=0.18)
    s.notes("marimba", phrase(melB, 16), transpose=-12, gain=0.3, pan=0.3, rev=0.2)
    s.notes("marimba", phrase(melC, 24), gain=0.55, pan=0.1, rev=0.25, dly=0.1)
    # counter-line: soft chord tones on the off-beats in A2 and B
    s.comp(ct, 8, 16, [(0.5, 0.35, 0.6, False), (1.5, 0.35, 0.5, False), (2.5, 0.35, 0.6, False),
                       (3.5, 0.35, 0.5, False)], "uke", 59, 74, gain=0.24, pan=-0.35, rev=0.2,
           strum=0.004)
    s.comp(ct, 0, 8, [(0.5, 0.3, 0.55, False), (2.5, 0.3, 0.55, False)], "uke", 59, 74, gain=0.2,
           pan=-0.35, rev=0.2, strum=0.004)
    s.arp(ct, 24, 8, 0.5, [0, 1, 2, 1, 3, 2, 1, 2], "marimba", 67, 81, gain=0.16, pan=-0.4, rev=0.3)
    bass = [(0, "R", 0.5), (0.75, "R", 0.25), (1.5, "5", 0.5), (2, "O", 0.5), (2.75, "R", 0.25),
            (3, "5", 0.5), (3.5, "A", 0.5)]
    s.bass_line(ct, 0, 24, bass, octave_lo=31, gain=0.62)
    s.bass_line(ct, 24, 4, [(0, "R", 1.5), (2, "5", 1.0), (3, "O", 0.5)], octave_lo=31, gain=0.55)
    s.bass_line(ct, 28, 4, bass, octave_lo=31, gain=0.6)
    groove = {"kick": [0, 1.5, 2, (3.5, .6)], "clap": [1, 3], "hat": [0.5, 1.5, 2.5, 3.5],
              "shaker": [(x * 0.25, 0.5 + 0.4 * (x % 2 == 0)) for x in range(16)],
              "bongo_hi": [(0.75, .7), (1.75, .6), (2.25, .7), (3.75, .7)],
              "bongo_lo": [(1.25, .7), (3.25, .7)]}
    s.drums(0, 24, groove, vel=0.85)
    s.drums(24, 4, {"bongo_hi": [0.5, 1.25, 2.5, 3.25, (3.75, .7)], "bongo_lo": [0, 1, 2, 3],
                    "conga_lo": [(1.5, .8), (3.5, .8)],
                    "shaker": [(x * 0.25, 0.6) for x in range(16)]}, vel=0.85)
    s.drums(28, 3, {"kick": [0, 1, 2, 3], "clap": [1, 3], "hat": [0.5, 1.5, 2.5, 3.5],
                    "bongo_hi": [0.75, 2.75], "shaker": [x * 0.5 for x in range(8)]}, vel=0.85)
    s.drums(31, 1, {"kick": [0, 1, 2], "snare": [(x * 0.25 + 2, 0.4 + 0.08 * x) for x in range(8)]},
            vel=0.85)
    for end in (7, 15, 23):  # bongo/tom fills at section ends
        for i, (nm, b) in enumerate([("tom_hi", 3), ("tom_hi", 3.25), ("tom_lo", 3.5), ("tom_lo", 3.75)]):
            s.hit(nm, end * 4 + b, 0.65 + 0.08 * i)
    return s


def song_river() -> Song:
    s = Song("river", 124, 32, seed=303)
    s.duck_depth = 0.15
    A = ["D", "G", "A", "D", "Bm", "G", "A7", "D"]
    B = ["G", "A", "F#m", "Bm", "Em7", "A", "D", "A7"]
    C = ["Bm", "G", "D", "A", "Bm", "G", "Em7", "A7"]
    ct = chord_track(A + B + A + C)
    melA = ["F#5/.75 A5/.75 F#5/.5 D5/.5 E5/.5 F#5/1", "G5/.75 B5/.75 A5/.5 G5/.5 F#5/.5 E5/1",
            "E5/.5 F#5/.5 A5/.5 C#6/1 B5/.5 A5/1", "F#5/1.5 E5/.5 D5/1 r/1",
            "D5/.75 F#5/.75 B5/.5 A5/.5 F#5/.5 D5/1", "B4/.5 D5/.5 G5/.5 B5/.5 A5/.75 G5/.25 F#5/1",
            "E5/.5 G5/.5 C#6/.5 B5/.5 A5/.5 G5/.5 E5/.5 C#5/.5", "D5/1 r/.5 A4/.5 D5/.5 F#5/.5 A5/1"]
    melA2 = melA[:6] + ["E5/.5 A5/.5 C#6/.5 E6/.5 D6/.5 C#6/.5 B5/.5 G5/.5", "A5/1.5 F#5/.5 D5/1 r/1"]
    melB = ["B5/1 A5/.5 G5/.5 D5/1.5 G5/.5", "C#6/1 B5/.5 A5/.5 E5/1.5 A5/.5",
            "A5/.5 F#5/.5 C#5/.5 F#5/.5 A5/.5 C#6/.5 B5/.5 A5/.5", "B5/2 F#5/1 D5/1",
            "G5/.75 F#5/.75 E5/.5 D5/.5 E5/.5 G5/1", "A5/.75 G5/.75 F#5/.5 E5/.5 C#5/.5 E5/1",
            "F#5/.5 A5/.5 D6/1 C#6/.5 B5/.5 A5/1", "G5/.5 F#5/.5 E5/.5 C#5/.5 A4/1 r/1"]
    melC = ["F#5/2 D5/1 B4/1", "D5/2 B4/1 G4/1", "A4/1 D5/1 F#5/2", "E5/3 r/1",
            "F#5/2 B5/1 A5/1", "G5/2 D5/1 B4/1", "E5/1 G5/1 B5/1 D6/1", "C#6/1.5 B5/.5 A5/1 r/1"]
    s.notes("steelpan", phrase(melA, 0), gain=0.5, pan=0.1, rev=0.25, dly=0.12)
    s.notes("steelpan", phrase(melB, 8), gain=0.48, pan=0.1, rev=0.25, dly=0.12)
    s.notes("steelpan", phrase(melB, 8), transpose=-12, gain=0.16, pan=-0.35, rev=0.25)
    s.notes("steelpan", phrase(melA2, 16), gain=0.5, pan=0.1, rev=0.25, dly=0.12)
    s.notes("marimba", phrase(melA2, 16), transpose=-12, gain=0.18, pan=-0.3, rev=0.2)
    s.notes("flute", phrase(melC, 24), gain=0.36, pan=-0.05, rev=0.35, dly=0.15)
    # flowing harp arpeggio throughout, softer in A
    idx = [0, 1, 2, 3, 4, 3, 2, 1]
    s.arp(ct, 0, 32, 0.5, idx, "harp", 62, 76, gain=0.2, pan=-0.35, rev=0.3, dly=0.18, vel=0.65)
    s.comp(ct, 8, 8, [(1, 0.4, 0.6, False), (2.5, 0.4, 0.55, False), (3.5, 0.3, 0.5, False)],
           "steelpan", 62, 74, gain=0.2, pan=0.4, rev=0.25, strum=0.006)
    s.comp(ct, 24, 8, [(0, 3.5, 0.5, False)], "pad", 57, 72, gain=0.18, pan=0.2, rev=0.3)
    calypso = [(0, "R", 1.0), (1.5, "R", 0.5), (2, "5", 1.0), (3, "3", 0.5), (3.5, "A", 0.5)]
    s.bass_line(ct, 0, 32, calypso, octave_lo=33, gain=0.6)
    groove = {"kick": [0, 2], "wood": [(0, .7), (1.5, .7), (3, .8)], "snare": [(1, .45), (3, .5)],
              "shaker": [(x * 0.25, 0.45 + 0.35 * (x % 2 == 0)) for x in range(16)],
              "conga_hi": [(1.5, .7), (2.5, .6), (3.5, .7)], "conga_lo": [(2, .7), (3.75, .6)]}
    s.drums(0, 24, groove, vel=0.8)
    s.drums(24, 8, {"kick": [0, 2.5], "wood": [(0, .6), (1.5, .6), (3, .7)],
                    "shaker": [(x * 0.5, 0.6) for x in range(8)],
                    "conga_hi": [(1.5, .6), (3.5, .6)], "conga_lo": [(2, .6)]}, vel=0.8)
    for end in (7, 15, 23, 31):
        for i, b in enumerate([3, 3.25, 3.5, 3.75]):
            s.hit("conga_hi" if i % 2 == 0 else "conga_lo", end * 4 + b, 0.6 + 0.08 * i)
    return s


def song_christmas() -> Song:
    s = Song("christmas", 130, 36, seed=404)
    s.duck_depth = 0.15
    A = ["C", "Am", "F", "G", "C", "E7", "F", "G7"]
    A2 = ["C", "Am", "F", "G", "C", "E7", "F G", "C"]
    B = ["F", "G", "Em", "Am", "Dm7", "G", "C", "G7"]
    T = ["F", "G", "C", "G7"]
    ct = chord_track(A + A2 + B + A + T)
    melA = ["G5/.5 E5/.5 G5/.5 C6/.5 B5/.5 G5/.5 E5/1", "A5/.5 C6/.5 A5/.5 E5/.5 G5/1 r/1",
            "F5/.5 A5/.5 C6/.5 A5/.5 G5/.5 F5/.5 E5/.5 F5/.5", "G5/1.5 D5/.5 B4/1 r/1",
            "G5/.5 E5/.5 G5/.5 C6/.5 D6/.5 C6/.5 G5/1", "G#5/.5 B5/.5 D6/.5 B5/.5 G#5/1 E5/1",
            "A5/.5 C6/.5 F6/.5 E6/.5 D6/.5 C6/.5 A5/.5 F5/.5",
            "G5/.5 A5/.25 B5/.25 D6/.5 B5/.5 G5/1 r/1"]
    melA2 = melA[:6] + ["A5/.5 C6/.5 F6/.5 E6/.5 D6/.5 B5/.5 G5/.5 B5/.5", "C6/1.5 G5/.5 E5/.5 G5/.5 C6/1"]
    melB = ["A5/1 C6/1 A5/.5 G5/.5 F5/1", "B5/1 D6/1 B5/.5 A5/.5 G5/1",
            "G5/.5 B5/.5 E6/1 D6/.5 B5/.5 G5/1", "A5/2 E5/1 r/1", "F5/.5 A5/.5 C6/.5 A5/.5 D6/1 C6/1",
            "B5/.5 A5/.5 G5/.5 F5/.5 D5/1 G5/1", "E5/.5 G5/.5 C6/.5 E6/.5 D6/.5 C6/.5 G5/1",
            "F5/.5 G5/.5 A5/.5 B5/.5 D6/1 r/1"]
    melT = ["A5/.5 G5/.5 F5/.5 A5/.5 C6/2", "B5/.5 A5/.5 G5/.5 B5/.5 D6/2", "E6/1 C6/1 G5/1 E5/1",
            "F5/.5 E5/.5 D5/.5 B4/.5 G4/.5 B4/.5 D5/.5 F5/.5"]
    # glockenspiel an octave down from written (keeps it out of the SFX band), celesta doubles
    s.notes("glock", phrase(melA, 0), transpose=-12, gain=0.42, pan=0.15, rev=0.25)
    s.notes("glock", phrase(melA2, 8), transpose=-12, gain=0.42, pan=0.15, rev=0.25)
    s.notes("celesta", phrase(melA2, 8), transpose=-12, gain=0.2, pan=-0.25, rev=0.3, dly=0.12)
    s.notes("celesta", phrase(melB, 16), transpose=-12, gain=0.45, pan=-0.05, rev=0.3, dly=0.12)
    s.notes("chip", phrase(melB, 16), transpose=-24, gain=0.1, pan=0.3, rev=0.2)
    s.notes("glock", phrase(melA, 24), transpose=-12, gain=0.4, pan=0.15, rev=0.25)
    s.notes("brass", phrase(melA, 24), transpose=-12, gain=0.12, pan=-0.2, rev=0.3)
    s.notes("glock", phrase(melT, 32), transpose=-12, gain=0.42, pan=0.15, rev=0.3, dly=0.1)
    # music-box arpeggio in B, oom-pah everywhere
    s.arp(ct, 16, 8, 0.5, [0, 2, 1, 3, 2, 4, 3, 1], "celesta", 67, 81, gain=0.12, pan=0.45, rev=0.35)
    s.comp(ct, 0, 36, [(1, 0.4, 0.7, False), (3, 0.4, 0.7, False)], "pizz", 60, 72, gain=0.3,
           pan=-0.3, rev=0.2, strum=0.004)
    s.comp(ct, 24, 12, [(0, 3.8, 0.5, False)], "pad", 60, 74, gain=0.14, pan=0.25, rev=0.35)
    s.bass_line(ct, 0, 36, [(0, "R", 0.75), (2, "5", 0.75), (3.5, "A", 0.4)], octave_lo=28,
                instr="bass", gain=0.62)
    groove = {"kick": [0, 2], "snare": [(1, .5), (3, .55)],
              "bells": [(x * 0.5, 0.55 + 0.35 * (x % 2 == 0)) for x in range(8)], "tamb": [1.5, 3.5]}
    s.drums(0, 16, groove, vel=0.8)
    s.drums(16, 8, {"kick": [0, 2], "snare": [(1, .45), (3, .5)],
                    "bells": [(x * 0.25, 0.4 + 0.4 * (x % 2 == 0)) for x in range(16)]}, vel=0.8)
    s.drums(24, 12, groove, vel=0.85)
    for end in (7, 15, 23, 31):
        s.hit("tom_hi", end * 4 + 3, 0.6); s.hit("tom_lo", end * 4 + 3.5, 0.7)
    for i in range(8):
        s.hit("snare", 35 * 4 + 2 + i * 0.25, 0.3 + 0.07 * i)
    s.hit("timp", 35 * 4 + 3.5, 0.6)
    return s


def song_pirate() -> Song:
    """Sea shanty in D minor: flute lead, plucked oom-pah, squeezebox-like brass pad."""
    s = Song("pirate", 138, 24, seed=606)
    s.duck_depth = 0.2
    A = ["Dm", "C", "Dm", "A", "Dm", "C", "Dm A", "Dm"]
    B = ["F", "C", "Dm", "A", "F", "C", "Gm A", "Dm"]
    ct = chord_track(A + A + B)
    melA = ["D5/.5 D5/.5 D5/.5 F5/.5 A5/1 F5/.5 D5/.5", "E5/.5 E5/.5 E5/.5 G5/.5 C6/1 G5/.5 E5/.5",
            "D5/.5 F5/.5 A5/.5 D6/.5 C6/.5 A5/.5 F5/.5 A5/.5", "E5/1 C#5/.5 E5/.5 A4/1 r/1",
            "D5/.5 D5/.5 D5/.5 F5/.5 A5/1 F5/.5 D5/.5", "E5/.5 G5/.5 C6/.5 G5/.5 E5/.5 C5/.5 E5/.5 G5/.5",
            "F5/.5 A5/.5 D6/.5 A5/.5 E5/.5 C#5/.5 A4/.5 C#5/.5", "D5/1.5 r/.5 D5/.5 E5/.5 F5/.5 A5/.5"]
    melB = ["A5/1 C6/.5 A5/.5 F5/1 A5/1", "G5/1 E5/.5 G5/.5 C6/2", "F5/.5 E5/.5 D5/.5 F5/.5 A5/1 D6/1",
            "C#6/1.5 A5/.5 E5/2", "A5/.5 C6/.5 F6/.5 C6/.5 A5/1 F5/1", "G5/.5 C6/.5 E6/.5 C6/.5 G5/1 E5/1",
            "D5/.5 G5/.5 A#5/.5 G5/.5 C#5/.5 E5/.5 A5/1", "D5/2 r/2"]
    s.notes("flute", phrase(melA, 0), transpose=-12, gain=0.45, pan=0.1, rev=0.25, dly=0.1)
    s.notes("flute", phrase(melA, 8), transpose=-12, gain=0.42, pan=0.1, rev=0.25, dly=0.1)
    s.notes("brass", phrase(melA, 8), transpose=-24, gain=0.14, pan=-0.25, rev=0.3)
    s.notes("flute", phrase(melB, 16), transpose=-12, gain=0.45, pan=0.05, rev=0.3, dly=0.12)
    s.notes("uke", phrase(melB, 16), transpose=-12, gain=0.18, pan=-0.3, rev=0.2)
    # oom-pah: bass on 1 and 3, plucked chords on 2 and 4; a squeezebox pad holds the chord
    s.comp(ct, 0, 24, [(1, 0.4, 0.75, False), (3, 0.4, 0.75, False)], "pizz", 57, 69, gain=0.34,
           pan=-0.25, rev=0.2, strum=0.004)
    s.comp(ct, 8, 16, [(0, 1.9, 0.45, False), (2, 1.9, 0.45, False)], "brass", 57, 69, gain=0.1,
           pan=0.3, rev=0.3)
    s.bass_line(ct, 0, 24, [(0, "R", 0.75), (2, "5", 0.75), (3.5, "A", 0.4)], octave_lo=26,
                instr="bass", gain=0.62)
    stomp = {"kick": [0, 2], "clap": [(1, .6), (3, .65)], "tamb": [(x * 0.5 + 0.5, 0.5) for x in range(0, 8, 2)],
             "wood": [(3.5, .45)]}
    s.drums(0, 8, {"kick": [0, 2], "tamb": [1, 3]}, vel=0.75)
    s.drums(8, 16, stomp, vel=0.85)
    for end in (7, 15, 23):
        s.hit("tom_hi", end * 4 + 3, 0.6); s.hit("tom_lo", end * 4 + 3.5, 0.7)
    return s


def song_zoo() -> Song:
    """Cheeky zoo stroll in F: marimba lead with chip echoes, a bouncy pizz oom-pah, bongos."""
    s = Song("zoo", 132, 24, seed=707)
    s.duck_depth = 0.2
    A = ["F", "Dm7", "Gm7", "C7", "F", "A7", "Bb C", "F"]
    B = ["Bb", "C", "Am7", "Dm7", "Gm7", "C", "F", "C7"]
    ct = chord_track(A + B + A)
    melA = ["C5/.5 F5/.5 r/.25 F5/.25 A5/.5 G5/.5 F5/.5 D5/1", "F5/.5 A5/.5 r/.25 A5/.25 D6/.5 C6/.5 A5/.5 F5/1",
            "G5/.5 Bb5/.5 D6/.5 Bb5/.5 G5/.5 F5/.25 G5/.25 A5/1", "G5/.5 E5/.5 C5/.5 E5/.5 G5/1 r/1",
            "C5/.5 F5/.5 r/.25 F5/.25 A5/.5 C6/.5 A5/.5 F5/1", "E5/.5 G5/.5 C#6/.5 E6/.5 D6/.5 C#6/.5 A5/1",
            "D6/.5 C6/.5 Bb5/.5 D6/.5 C6/.5 Bb5/.5 G5/.5 E5/.5", "F5/1 A4/.5 C5/.5 F5/1 r/1"]
    melB = ["D5/1 F5/.5 Bb5/1 A5/.5 F5/1", "E5/1 G5/.5 C6/1 Bb5/.5 G5/1",
            "C5/.5 E5/.5 A5/.5 C6/.5 B5/.5 A5/.5 E5/1", "F5/.5 A5/.5 D6/1 C6/.5 A5/.5 F5/1",
            "G5/.5 F5/.5 D5/.5 Bb4/.5 D5/.5 G5/.5 Bb5/1", "C6/.5 Bb5/.5 G5/.5 E5/.5 C5/.5 E5/.5 G5/1",
            "A5/.5 G5/.5 F5/.5 A5/.5 C6/1 F6/1", "E6/.5 D6/.5 C6/.5 Bb5/.5 G5/1 r/1"]
    s.notes("marimba", phrase(melA, 0), gain=0.55, pan=0.15, rev=0.2)
    s.notes("chip25", phrase(melA, 0), transpose=-12, gain=0.08, pan=-0.3, rev=0.2, dly=0.15)
    s.notes("marimba", phrase(melB, 8), gain=0.5, pan=0.1, rev=0.25)
    s.notes("flute", phrase(melB, 8), transpose=-12, gain=0.2, pan=-0.2, rev=0.3)
    s.notes("marimba", phrase(melA, 16), gain=0.55, pan=0.15, rev=0.2)
    s.notes("chip", phrase(melA, 16), transpose=-12, gain=0.16, pan=-0.25, rev=0.25, dly=0.15)
    s.comp(ct, 0, 24, [(1, 0.35, 0.75, False), (3, 0.35, 0.7, False)], "pizz", 57, 69, gain=0.32,
           pan=-0.25, rev=0.2, strum=0.004)
    s.arp(ct, 8, 8, 0.5, [0, 2, 1, 3, 2, 1, 3, 2], "celesta", 65, 79, gain=0.1, pan=0.4, rev=0.3)
    s.bass_line(ct, 0, 24, [(0, "R", 0.75), (2, "5", 0.75), (3.5, "A", 0.4)], octave_lo=28,
                instr="bass", gain=0.6)
    groove = {"kick": [0, 2], "clap": [(1, .5), (3, .55)], "wood": [(1.5, .6), (3.5, .5)],
              "shaker": [(x * 0.5, 0.45 + 0.3 * (x % 2 == 0)) for x in range(8)],
              "bongo_hi": [(0.75, .6), (2.75, .6)], "bongo_lo": [(1.25, .6), (3.25, .6)]}
    s.drums(0, 24, groove, vel=0.8)
    for end in (7, 15, 23):
        for i, (nm, b) in enumerate([("bongo_hi", 3), ("bongo_hi", 3.25), ("bongo_lo", 3.5), ("bongo_lo", 3.75)]):
            s.hit(nm, end * 4 + b, 0.6 + 0.08 * i)
    return s


def song_reef() -> Song:
    """Lazy underwater bob in G: celesta lead through a watery echo, bubbling harp, dreamy maj7 pad."""
    s = Song("reef", 112, 24, seed=808)
    s.duck_depth = 0.15
    A = ["Gmaj7", "Em7", "Cmaj7", "D7", "Gmaj7", "Bm7", "Cmaj7 D", "G"]
    B = ["Cmaj7", "Bm7", "Am7", "D7", "Cmaj7", "Bm7", "Am7 D7", "Gmaj7"]
    ct = chord_track(A + B + A)
    melA = ["B5/.5 D6/.5 r/.5 B5/.5 A5/.5 G5/.5 F#5/1", "G5/.5 B5/.5 r/.5 G5/.5 E5/.5 D5/.5 E5/1",
            "E5/.5 G5/.5 B5/.5 E6/.5 D6/.5 B5/.5 G5/1", "A5/1 F#5/.5 D5/.5 C6/1 r/1",
            "B5/.5 D6/.5 r/.5 B5/.5 A5/.5 G5/.5 F#5/1", "F#5/.5 A5/.5 D6/.5 F#6/.5 E6/.5 D6/.5 A5/1",
            "E6/.5 D6/.5 B5/.5 G5/.5 F#5/.5 A5/.5 D6/1", "G5/1.5 D5/.5 B4/1 r/1"]
    melB = ["E5/1 G5/.5 B5/1 A5/.5 G5/1", "F#5/1 A5/.5 D6/1 B5/.5 A5/1",
            "C6/.5 B5/.5 A5/.5 E5/.5 G5/1 A5/1", "F#5/.5 A5/.5 C6/.5 D6/.5 C6/1 r/1",
            "G5/.5 E5/.5 G5/.5 B5/.5 D6/1 B5/1", "A5/.5 F#5/.5 D5/.5 F#5/.5 A5/1 D6/1",
            "C6/.5 B5/.5 A5/.5 G5/.5 F#5/.5 A5/.5 C6/.5 D6/.5", "B5/1.5 A5/.5 G5/1 r/1"]
    s.notes("celesta", phrase(melA, 0), transpose=-12, gain=0.45, pan=0.1, rev=0.35, dly=0.2)
    s.notes("flute", phrase(melB, 8), transpose=-12, gain=0.36, pan=-0.05, rev=0.35, dly=0.15)
    s.notes("celesta", phrase(melB, 8), transpose=-24, gain=0.16, pan=0.35, rev=0.3)
    s.notes("celesta", phrase(melA, 16), transpose=-12, gain=0.42, pan=0.1, rev=0.35, dly=0.2)
    s.notes("marimba", phrase(melA, 16), transpose=-12, gain=0.2, pan=-0.3, rev=0.2)
    # bubbling harp arpeggio rising through each bar, a soft pad holding the chords
    s.arp(ct, 0, 24, 0.5, [0, 1, 2, 3, 4, 5, 4, 2], "harp", 60, 76, gain=0.16, pan=-0.35, rev=0.35,
          dly=0.2, vel=0.6)
    s.arp(ct, 8, 8, 0.25, [4, 5, 6, 7, 6, 5, 4, 5], "glock", 67, 79, gain=0.05, pan=0.45, rev=0.4)
    s.comp(ct, 0, 24, [(0, 3.8, 0.45, False)], "pad", 55, 71, gain=0.14, pan=0.2, rev=0.4)
    s.comp(ct, 0, 24, [(1.5, 0.3, 0.6, False), (3.5, 0.3, 0.55, False)], "pizz", 59, 71, gain=0.2,
           pan=-0.2, rev=0.25, strum=0.004)
    bounce = [(0, "R", 0.5), (1.5, "5", 0.5), (2, "O", 0.5), (3, "5", 0.5), (3.5, "A", 0.4)]
    s.bass_line(ct, 0, 24, bounce, octave_lo=28, instr="bass", gain=0.55)
    groove = {"kick": [0, 2.5], "wood": [(1.5, .45), (3.5, .4)],
              "shaker": [(x * 0.5, 0.35 + 0.25 * (x % 2 == 0)) for x in range(8)],
              "bongo_hi": [(1, .45), (3, .45)], "bongo_lo": [(1.75, .5), (3.75, .45)]}
    s.drums(0, 8, {"kick": [0, 2.5], "shaker": [(x * 0.5, 0.4) for x in range(8)]}, vel=0.7)
    s.drums(8, 16, groove, vel=0.75)
    for end in (7, 15, 23):
        for i, (nm, b) in enumerate([("bongo_hi", 3), ("bongo_hi", 3.25), ("bongo_lo", 3.5), ("bongo_lo", 3.75)]):
            s.hit(nm, end * 4 + b, 0.5 + 0.08 * i)
    return s


def song_space() -> Song:
    """Bouncy space cruise in A minor: a chip lead over twinkling glock arps, a wide pad and a steady pulse."""
    s = Song("space", 120, 24, seed=909)
    s.duck_depth = 0.2
    A = ["Am", "F", "C", "G", "Am", "F", "Dm7 E7", "Am"]
    B = ["F", "G", "Em7", "Am", "Dm7", "G", "Cmaj7 F", "E7"]
    ct = chord_track(A + B + A)
    melA = ["A5/.5 C6/.5 E6/.5 r/.5 D6/.5 C6/.5 A5/1", "F5/.5 A5/.5 C6/.5 r/.5 B5/.5 A5/.5 F5/1",
            "G5/.5 C6/.5 E6/1 D6/.5 C6/.5 G5/1", "B5/.5 D6/.5 G6/1 F6/.5 D6/.5 B5/1",
            "A5/.5 C6/.5 E6/.5 r/.5 G6/.5 E6/.5 C6/1", "A5/.5 C6/.5 F6/1 E6/.5 C6/.5 A5/1",
            "F5/.5 A5/.5 D6/.5 F6/.5 E6/.5 B5/.5 G#5/1", "A5/1.5 E5/.5 A4/1 r/1"]
    melB = ["C6/1 A5/.5 F5/1 A5/.5 C6/1", "D6/1 B5/.5 G5/1 B5/.5 D6/1",
            "E6/.5 D6/.5 B5/.5 G5/.5 E5/1 G5/1", "A5/.5 C6/.5 E6/.5 A6/.5 G6/1 E6/1",
            "F6/.5 E6/.5 D6/.5 A5/.5 F5/1 A5/1", "G5/.5 B5/.5 D6/.5 G6/.5 F6/1 D6/1",
            "E6/.5 D6/.5 C6/.5 B5/.5 A5/.5 C6/.5 F6/1", "E6/1 B5/.5 G#5/.5 E5/1 r/1"]
    s.notes("chip25", phrase(melA, 0), transpose=-12, gain=0.2, pan=0.1, rev=0.3, dly=0.25)
    s.notes("glock", phrase(melA, 0), gain=0.12, pan=-0.3, rev=0.35)
    s.notes("chip", phrase(melB, 8), transpose=-12, gain=0.18, pan=0.05, rev=0.3, dly=0.2)
    s.notes("celesta", phrase(melB, 8), transpose=-12, gain=0.2, pan=-0.3, rev=0.35)
    s.notes("chip25", phrase(melA, 16), transpose=-12, gain=0.2, pan=0.1, rev=0.3, dly=0.25)
    s.notes("marimba", phrase(melA, 16), transpose=-12, gain=0.18, pan=-0.3, rev=0.2)
    s.arp(ct, 0, 24, 0.25, [0, 1, 2, 3, 2, 1, 2, 3], "glock", 64, 81, gain=0.06, pan=0.45, rev=0.45,
          dly=0.25, vel=0.6)
    s.comp(ct, 0, 24, [(0, 3.8, 0.5, False)], "pad", 52, 69, gain=0.16, pan=-0.15, rev=0.45)
    pulse = [(x * 0.5, "R" if x % 4 == 0 else "O" if x % 4 == 2 else "5", 0.4) for x in range(8)]
    s.bass_line(ct, 0, 24, pulse, octave_lo=28, instr="bass", gain=0.5)
    groove = {"kick": [0, 1.5, 2], "clap": [(1, .5), (3, .55)], "hat": [(x * 0.5 + 0.25, 0.45) for x in range(8)],
              "shaker": [(x * 0.25, 0.3 + 0.25 * (x % 2 == 0)) for x in range(16)]}
    s.drums(0, 8, {"kick": [0, 2], "hat": [(x * 0.5 + 0.25, 0.4) for x in range(8)]}, vel=0.7)
    s.drums(8, 16, groove, vel=0.8)
    for end in (7, 15, 23):
        for i, b in enumerate((3, 3.25, 3.5, 3.75)):
            s.hit("tom_hi" if i < 2 else "tom_lo", end * 4 + b, 0.5 + 0.08 * i)
    return s


def song_results() -> Song:
    """Fanfare intro (6 beats = 3 s) + gentle 8-bar loop.

    File layout: intro | loop (with the fanfare tail mixed in) | loop again.
    Godot loops back to the second loop copy (loop_offset), which is a clean,
    sample-exact circular render, so the wrap is seamless.
    """
    s = Song("results", 120, 8, seed=505)
    s.duck_depth = 0.0
    ct = chord_track(["C", "Am", "F", "G", "C", "Em", "F G", "C"])
    mel = ["E5/1 G5/1 C6/1.5 B5/.5", "A5/2 E5/1 C5/1", "F5/1 A5/1 C6/1 A5/.5 F5/.5", "G5/3 r/1",
           "E5/1 G5/1 C6/1 E6/1", "D6/1.5 B5/.5 G5/2", "A5/1 C6/1 B5/1 D6/1", "C6/2 r/2"]
    s.notes("celesta", phrase(mel, 0), transpose=-12, gain=0.45, pan=0.1, rev=0.35, dly=0.12)
    s.arp(ct, 0, 8, 0.5, [0, 1, 2, 3, 2, 1, 2, 1], "marimba", 60, 74, gain=0.22, pan=-0.3, rev=0.3)
    s.bass_line(ct, 0, 8, [(0, "R", 1.5), (2, "5", 1.0), (3, "O", 0.75)], octave_lo=28, gain=0.5)
    s.comp(ct, 0, 8, [(0, 3.8, 0.5, False)], "pad", 60, 72, gain=0.12, pan=0.2, rev=0.3)
    s.drums(0, 8, {"kick": [(0, .6), (2.5, .45)], "shaker": [(x * 0.5, 0.45) for x in range(8)],
                   "wood": [(3, .5)]}, vel=0.7)

    f = Song("results_intro", 120, 0, seed=506, intro_beats=6)
    trip = 1 / 3  # triplet pickup, then a V-I cadence landing on the loop's first beat
    fan = [(-6, "C5", trip), (-6 + trip, "E5", trip), (-6 + 2 * trip, "G5", trip),
           (-5, "A5", 0.5), (-4.5, "B5", 0.5), (-4, "C6", 3.6)]
    for b, n, d in fan:
        f.note("brass", b, midi(n), d, 0.95, gain=0.5, pan=0.05, rev=0.3)
        f.note("glock", b, midi(n) - 12, d, 0.8, gain=0.18, pan=-0.2, rev=0.3)
    for b, notes_, d in [(-5, ["G3", "D4", "G4", "B4"], 1.0), (-4, ["C4", "E4", "G4", "C5"], 3.6)]:
        for n in notes_:
            f.note("brass", b, midi(n), d, 0.8, gain=0.2, pan=0.3 if n[-1] == "4" else -0.3, rev=0.3)
    f.note("bass", -5, midi("G1"), 1.0, 0.9, gain=0.6)
    f.note("bass", -4, midi("C2"), 2.0, 1.0, gain=0.65)
    for i in range(6):
        f.hit("timp", -6 + i / 3, 0.35 + 0.05 * i)
    f.hit("timp", -4, 1.0); f.hit("cymbal", -4, 0.9); f.hit("kick", -4, 0.8)
    f.hit("snare", -5, 0.6); f.hit("snare", -4.5, 0.7)
    s.intro = f
    return s


SONGS = {"menu": song_menu, "jungle": song_jungle, "river": song_river,
         "christmas": song_christmas, "pirate": song_pirate, "zoo": song_zoo,
         "reef": song_reef, "space": song_space, "results": song_results}


def write_wav(path: Path, x: np.ndarray) -> None:
    pcm = (np.clip(x, -1, 1) * 32767).round().astype("<i2").T.copy()
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def measure_lufs(path: Path) -> float:
    r = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-af", "ebur128",
                        "-f", "null", "-"], capture_output=True, text=True)
    vals = re.findall(r"I:\s+(-?[\d.]+) LUFS", r.stderr)
    if not vals:
        raise SystemExit(f"ffmpeg ebur128 printed no loudness for {path} (ffmpeg missing or failed):\n{r.stderr[-500:]}")
    return float(vals[-1])


def vorbis_args() -> list[str]:
    enc = subprocess.run(["ffmpeg", "-hide_banner", "-encoders"], capture_output=True, text=True).stdout
    if "libvorbis" in enc:
        return ["-c:a", "libvorbis", "-q:a", "4"]
    return ["-c:a", "vorbis", "-strict", "-2", "-q:a", "4"]


def build(name: str, tmp: Path) -> dict:
    song = SONGS[name]()
    mix = song.render()
    loop_start, n_bars = 0, song.bars
    intro = getattr(song, "intro", None)
    if intro is not None:  # intro | loop + intro tail | loop
        head = intro.render(loop=False)
        L = mix.shape[1]
        loop_start = intro.total + L
        full = np.zeros((2, loop_start + L))
        full[:, intro.total:loop_start] = mix
        full[:, loop_start:] = mix
        full[:, :head.shape[1]] += head
        mix = full
        n_bars = song.bars * 2
    mix -= mix.mean(axis=1, keepdims=True)
    ceiling = db(CEILING_DB)
    gain = 0.25 / max(np.sqrt(np.mean(mix ** 2)), 1e-9)
    wav = tmp / f"{name}.wav"
    for _ in range(3):  # converge on the loudness target through the limiter
        out = limiter(mix * gain, ceiling)
        write_wav(wav, out)
        lufs = measure_lufs(wav)
        if abs(lufs - TARGET_LUFS) < 0.2:
            break
        gain *= db(TARGET_LUFS - lufs)
    ogg = OUT_DIR / f"{name}.ogg"
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(wav),
                    *vorbis_args(), "-map_metadata", "-1", "-fflags", "+bitexact",
                    "-flags:a", "+bitexact", str(ogg)], check=True)
    info = {"name": name, "bpm": song.bpm, "bars": n_bars, "samples": mix.shape[1],
            "seconds": round(mix.shape[1] / SR, 3), "loop_offset_s": round(loop_start / SR, 6),
            "lufs": lufs, "peak_dbfs": round(20 * np.log10(np.abs(out).max()), 2),
            "kbytes": round(ogg.stat().st_size / 1024)}
    print(json.dumps(info))
    return info


def main() -> None:
    if not shutil.which("ffmpeg"):
        sys.exit("ffmpeg is required")
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    names = sys.argv[1:] or list(SONGS)
    with tempfile.TemporaryDirectory() as td:
        for n in names:
            build(n, Path(td))


if __name__ == "__main__":
    main()
