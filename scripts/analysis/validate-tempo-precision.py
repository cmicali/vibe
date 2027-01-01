#!/usr/bin/env python3
"""Measure how exact Vibe's tempo is on long tracks, in BPM.

validate-tempo.py allows 4%, so it can't see a tempo that is 0.05 BPM off. Over
six minutes that walks the beats most of a beat. No corpus here has annotations
exact enough to show it, so this generates tracks of 5 to 8 minutes at known
tempos and scores the debug build's `scan_bpm` against them.

Ten kinds of track repeat by seed. Seven are steady: a whole BPM, a half, one
with two decimals, one a few hundredths off a whole, one with its middle broken
down, one whose beats are 8 ms loose, and a broken beat. Three change: a
player's slow wander, a ramp, and one step. A changing track is scored against
its mean tempo over its middle 40 s, which the analyzer reads.

An octave slip is scored at its own octave, since validate-tempo.py counts
those. Tune on the seeds below 1000, and report from 1000 up:

    scripts/analysis/validate-tempo-precision.py                  # 70 tracks, seeds from 0
    scripts/analysis/validate-tempo-precision.py --seed 1000      # the held-out ones

Each run generates its tracks in a temporary folder, about 35 MB each. numpy is
the only dependency.
"""
import argparse
import concurrent.futures
import importlib.util
import os
import statistics
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("validate_tempo", HERE / "validate-tempo.py")
validate_tempo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validate_tempo)

RATE = 44100
KINDS = ("whole", "fraction", "near", "breakdown", "jitter", "half", "break", "live", "ramp", "step")
CHANGING = ("live", "ramp", "step")


def drum(name, rng):
    seconds = {"kick": 0.22, "snare": 0.16, "hat": 0.04, "bass": 0.18}[name]
    t = np.arange(int(RATE * seconds)) / RATE
    if name == "kick":
        return (np.sin(2 * np.pi * (50 * t + 2 * (1 - np.exp(-40 * t)))) * np.exp(-18 * t)
                + 0.25 * rng.standard_normal(len(t)) * np.exp(-600 * t))
    if name == "snare":
        return (0.6 * rng.standard_normal(len(t)) + 0.5 * np.sin(2 * np.pi * 190 * t)) * np.exp(-25 * t)
    if name == "hat":
        return np.diff(rng.standard_normal(len(t) + 1)) * 0.5 * np.exp(-90 * t)
    return np.sin(2 * np.pi * 65 * t) * np.exp(-10 * t) * np.minimum(1, 200 * t)


def generate(seed, path):
    """Writes one track and returns its kind and its true tempo."""
    rng = np.random.default_rng(seed)
    kind = KINDS[seed % len(KINDS)]
    duration = rng.uniform(300, 480)
    if kind == "whole":
        bpm = float(rng.integers(84, 176))
    elif kind == "half":
        bpm = rng.integers(84, 175) + 0.5
    elif kind == "near":
        bpm = rng.integers(90, 175) + rng.choice([-0.05, -0.04, -0.03, 0.03, 0.04, 0.05])
    else:
        bpm = round(rng.uniform(84, 175), 2)

    beats = int(duration * 4)
    at = np.arange(beats) * 60 / bpm
    rate = np.ones(beats)  # each beat's tempo, as a share of bpm
    if kind == "live":
        for _ in range(3):
            rate += 0.0025 * np.sin(2 * np.pi * rng.uniform(1 / 120, 1 / 30) * at + rng.uniform(0, 2 * np.pi))
    elif kind == "ramp":
        rate += np.linspace(-1, 1, beats) * rng.uniform(0.01, 0.03) * rng.choice([-1, 1])
    elif kind == "step":
        rate[at >= duration * rng.choice([0.3, 0.65])] += rng.choice([-0.03, 0.02, 0.04])
    times = rng.uniform(0.05, 0.45) + np.concatenate([[0], np.cumsum(60 / (bpm * rate))[:-1]])
    times = times[times < duration - 1]
    beats = len(times)
    periods = np.append(np.diff(times), 60 / bpm)
    loose = rng.normal(0, 0.008, beats) if kind in ("jitter", "live") else np.zeros(beats)

    quiet = set()
    if kind == "breakdown" or rng.random() < 0.5:
        for _ in range(rng.integers(1, 4)):
            start = 4 * int(rng.integers(8, beats // 4 - 20))
            quiet.update(range(start, start + 4 * int(rng.integers(8, 24))))
    if kind == "breakdown":
        quiet.update(range(beats // 2 - int(rng.integers(10, 60)), beats // 2 + int(rng.integers(0, 20))))

    out = np.zeros(int(duration * RATE) + RATE)
    drums = {name: drum(name, rng) for name in ("kick", "snare", "hat", "bass")}
    broken = kind == "break" or rng.random() < 0.25
    swing = rng.choice([0, 0, 0.06])

    def put(name, seconds, gain):
        start = int(round(seconds * RATE))
        if 0 <= start < len(out) - len(drums[name]):
            out[start:start + len(drums[name])] += gain * rng.uniform(0.9, 1.1) * drums[name]

    for beat in range(beats):
        t, period, place = times[beat] + loose[beat], periods[beat], beat % 4
        if beat in quiet:
            if rng.random() < 0.3:
                put("hat", t, 0.1)
            continue
        if broken:
            if place == 0:
                put("kick", t, 0.8)
            elif place == 2:
                put("kick", t + period / 2, 0.7)
            else:
                put("snare", t, 0.6)
        else:
            put("kick", t, 0.8)
            if place % 2:
                put("snare", t, 0.35)
        put("hat", t, 0.15)
        put("hat", t + period * (0.5 + swing), 0.3)
        put("bass", t + period / 2, 0.35)
    t = np.arange(len(out)) / RATE
    out += 0.04 * sum(np.sin(2 * np.pi * f * t) for f in (220, 261.6, 329.6)) + 0.01 * rng.standard_normal(len(out))
    with wave.open(str(path), "wb") as f:
        f.setparams((1, 2, RATE, 0, "NONE", ""))
        f.writeframes((out / np.abs(out).max() * 0.85 * 32767).astype("<i2").tobytes())

    if kind in CHANGING:
        middle = times[np.abs(times - duration / 2) < 20]
        bpm = 60 / np.diff(middle).mean()
    return kind, float(bpm)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--app", type=Path, default=None, help="Vibe.app to test (default: this shell's slot)")
    p.add_argument("--seed", type=int, default=0, help="the first track's seed (default: %(default)s)")
    p.add_argument("--count", type=int, default=70, help="how many tracks (default: %(default)s)")
    p.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 4) // 2))
    args = p.parse_args()
    env = {**os.environ, "VIBE_APP": str(args.app)} if args.app else None
    binary = Path(subprocess.check_output([str(validate_tempo.REPO / "scripts/vibe-env.sh"), "--print", "VIBE_BIN"],
                                          text=True, env=env).strip())
    if not binary.is_file():
        sys.exit(f"no debug build at {binary}: run make build CONFIG=Debug")

    def run(seed, folder):
        path = Path(folder) / f"{seed}.wav"
        kind, truth = generate(seed, path)
        reply = validate_tempo.scan(binary, path)
        path.unlink()
        bpm = reply.get("bpm", 0)
        factor = min(validate_tempo.OCTAVE_FACTORS, key=lambda f: abs(bpm - truth * f))
        return seed, kind, truth, bpm, abs(bpm / factor - truth) if bpm else float("inf")

    with tempfile.TemporaryDirectory() as folder, concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        rows = list(pool.map(lambda seed: run(seed, folder), range(args.seed, args.seed + args.count)))

    for name, group in (("Steady", [r for r in rows if r[1] not in CHANGING]),
                        ("Changing", [r for r in rows if r[1] in CHANGING])):
        errors = sorted(r[4] for r in group)
        if errors:
            n = len(errors)
            print(f"{name}: {n} tracks, error median {statistics.median(errors):.4f} BPM, "
                  f"90% within {errors[int(0.9 * (n - 1))]:.4f}, worst {errors[-1]:.4f}; "
                  f"within 0.05 {sum(e <= 0.05 for e in errors) / n:.0%}, within 0.01 {sum(e <= 0.01 for e in errors) / n:.0%}")
    print("\nThe five worst:")
    for seed, kind, truth, bpm, error in sorted(rows, key=lambda r: -r[4])[:5]:
        print(f"  seed {seed:<5} {kind:<10} true {truth:8.3f}  read {bpm:8.3f}  off {error:.4f}")


if __name__ == "__main__":
    main()
