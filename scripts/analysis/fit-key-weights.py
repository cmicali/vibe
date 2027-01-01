#!/usr/bin/env python3
"""Refit the key analyzer's note weights, kNoteWeights and kMinorBias in
vibe-libs' audio/Analysis/AudioKeyAnalyzer.mm, from annotated corpora.

A key scores its profile correlation plus a weight for each of 72 notes, by
mode, octave, and interval above the tonic. The fit is a softmax over the 24
keys, with an L2 penalty on the weights. One set of weights serves all twelve
tonics, so a track teaches every key of its mode.

1. Collect each corpus with a Debug build (`make build CONFIG=Debug`), from any
   layout validate-key.py reads:

       scripts/analysis/fit-key-weights.py collect ~/projects/giantsteps-key-dataset gs.json
       scripts/analysis/fit-key-weights.py collect ~/projects/gtzan-dataset gtzan.json

2. Fit and score:

       scripts/analysis/fit-key-weights.py fit gs.json gtzan.json

   It fits on half of each corpus, by a hash of each file's name, and counts
   each corpus alike, with a few plain chords beside them. It prints both halves' scores, and the C array to paste.

Fit on both corpora. Weights from GiantSteps alone lose points on GTZAN, and
the other way around. numpy is the only dependency.
"""
import argparse
import concurrent.futures
import importlib.util
import json
import subprocess
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("validate_key", HERE / "validate-key.py")
validate_key = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validate_key)

L2 = 0.01
# The share of the fit plain chords take. Music never puts all its energy in a
# few notes, so weights fitted on music alone misread a third of bare triads.
CHORD_SHARE = 0.1
OCTAVES = 6
# How far a corpus's two modes count alike, from 0 to 1. Both corpora lean minor,
# and at 0 the weights learn that and lose major keys.
MODE_BALANCE = 0.5
MIN_CORRELATION = 0.55  # the analyzer's gate
PROFILES = np.array([[6.6, 2.0, 3.5, 2.3, 4.6, 4.0, 2.5, 5.2, 2.4, 3.7, 2.3, 3.4],
                     [6.5, 2.7, 3.5, 5.4, 2.6, 3.5, 2.5, 5.2, 4.0, 2.7, 4.3, 3.2]])


def collect(args):
    binary = Path(subprocess.check_output([str(validate_key.REPO / "scripts/vibe-env.sh"), "--print", "VIBE_BIN"],
                                          text=True).strip())
    if not binary.is_file():
        sys.exit(f"no debug build at {binary}: run make build CONFIG=Debug")
    items, _ = validate_key.load_dataset(args.dataset)
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        replies = list(pool.map(lambda item: validate_key.scan(binary, item[0]), items))
    rows = [{"file": audio.name, "reference": reference, "notes": reply["notes"]}
            for (audio, reference), reply in zip(items, replies) if sum(reply.get("notes", [])) > 0]
    args.out.write_text(json.dumps(rows))
    print(f"{len(rows)} of {len(items)} tracks -> {args.out}")


def features(rows):
    """Each track's 24 keys, as 144 note levels, the correlation, and the mode."""
    notes = np.array([r["notes"] for r in rows]).reshape(len(rows), OCTAVES, 12)
    raw = notes.sum(1)
    chroma = raw + 0.5 * np.roll(raw, -7, 1) + 0.25 * np.roll(raw, -4, 1)
    chroma -= chroma.mean(1, keepdims=True)
    chroma /= np.linalg.norm(chroma, axis=1, keepdims=True) + 1e-30
    profiles = PROFILES - PROFILES.mean(1, keepdims=True)
    profiles /= np.linalg.norm(profiles, axis=1, keepdims=True)
    levels = np.sqrt(notes / notes.mean((1, 2), keepdims=True))
    levels -= levels.mean(2, keepdims=True)
    X = np.zeros((len(rows), 24, 146))
    for tonic in range(12):
        for minor in range(2):
            key = tonic + 12 * minor
            X[:, key, 72 * minor:72 * minor + 72] = np.roll(levels, -tonic, 2).reshape(len(rows), 72)
            X[:, key, 144] = np.roll(chroma, -tonic, 1) @ profiles[minor]
            X[:, key, 145] = minor
    return X


def plain_chords():
    """Bare triads over their root, in all 24 keys, four registers, and three
    timbres, as the note energies the analyzer would give."""
    rows = []
    for register in range(0, 48, 12):
        for harmonics in (1, 2, 6):
            for key in range(24):
                notes = np.full(OCTAVES * 12, 1e-3)
                root = register + (key % 12 - 9) % 12  # from A1
                for note in (max(root - 12, root % 12), root, root + (3 if key >= 12 else 4), root + 7):
                    for harmonic in range(1, harmonics + 1):
                        place = note + 12 * np.log2(harmonic)
                        nearest = int(round(place))
                        cents = abs(place - nearest) * 100
                        if nearest < len(notes) and cents <= 35:
                            notes[nearest // 12 * 12 + (nearest + 9) % 12] += (1 - cents / 50) / harmonic
                rows.append({"notes": notes, "reference": key})
    return rows


def fit_weights(X, keys, share):
    """Newton's method on a convex loss."""
    w = np.zeros(X.shape[2])
    penalty = np.r_[np.full(144, 2 * L2), 1e-9, 1e-9]
    for _ in range(30):
        z = X @ w
        p = np.exp(z - z.max(1, keepdims=True))
        p /= p.sum(1, keepdims=True)
        mean = np.einsum("nk,nkf->nf", p, X)
        gradient = share @ (mean - X[np.arange(len(X)), keys]) + penalty * w
        flat = (X * np.sqrt(p * share[:, None])[:, :, None]).reshape(-1, X.shape[2])
        hessian = flat.T @ flat - (mean * share[:, None]).T @ mean + np.diag(penalty)
        step = np.linalg.solve(hessian, gradient)
        w -= step * min(1, 5 / np.abs(step).max())
        if np.abs(step).max() < 1e-8:
            break
    return w


def fit(args):
    X, keys, share, corpora = [], [], [], {}
    for path in args.notes:
        rows = json.loads(path.read_text())
        half = np.array([validate_key.half_of(r["file"]) == "fit" for r in rows])
        reference = np.array([r["reference"] for r in rows])
        corpora[path.stem] = (features(rows), reference, half)
        X.append(corpora[path.stem][0][half])
        keys.append(reference[half])
        minor = keys[-1] >= 12
        each = np.where(minor, 1 / minor.mean(), 1 / (1 - minor.mean())) ** MODE_BALANCE
        share.append(each / each.sum() * (1 - CHORD_SHARE) / len(args.notes))
    chords = plain_chords()
    X.append(features(chords))
    keys.append(np.array([c["reference"] for c in chords]))
    share.append(np.full(len(chords), CHORD_SHARE / len(chords)))
    w = fit_weights(np.concatenate(X), np.concatenate(keys), np.concatenate(share))
    print(f"{'corpus':<24}{'half':<7}{'files':>6}{'weighted':>10}{'exact':>8}{'major':>8}{'minor':>8}")
    for name, (x, reference, half) in corpora.items():
        found = np.where(x[:, :, 144].max(1) >= MIN_CORRELATION, (x @ w).argmax(1), validate_key.NONE)
        scores = np.array([validate_key.score(int(k), int(r))[0] for k, r in zip(found, reference)])
        for label, mask in (("fit", half), ("score", ~half)):
            print(f"{name:<24}{label:<7}{mask.sum():>6}{scores[mask].mean():>10.1%}{(scores[mask] == 1).mean():>8.1%}"
                  f"{scores[mask & (reference < 12)].mean():>8.1%}{scores[mask & (reference >= 12)].mean():>8.1%}")
    w /= w[144]  # the correlation weighs 1
    weights = w[:144].reshape(2, OCTAVES, 12)
    print("\nstatic const double kNoteWeights[2][kOctaves][12] = {")
    for mode in weights - weights.mean(2, keepdims=True):
        print("    {")
        for octave in mode:
            print("        {" + ", ".join(f"{x:.4f}" for x in octave) + "},")
        print("    },")
    print(f"}};\nstatic const double kMinorBias = {w[145]:.4f};")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    c = sub.add_parser("collect", help="collect each track's note energies for one corpus")
    c.add_argument("dataset", type=Path)
    c.add_argument("out", type=Path)
    f = sub.add_parser("fit", help="fit and score the weights over collected corpora")
    f.add_argument("notes", nargs="+", type=Path, help="collected corpora (.json)")
    args = parser.parse_args()
    collect(args) if args.command == "collect" else fit(args)


if __name__ == "__main__":
    main()
