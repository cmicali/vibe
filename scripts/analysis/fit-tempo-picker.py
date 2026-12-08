#!/usr/bin/env python3
"""Refit the tempo analyzer's picker weights, kPickerWeights in vibe-libs'
audio/Analysis/AudioBPMAnalyzer.mm, from annotated corpora.

The analyzer scores each phase-comb candidate as a weighted sum of the
features VibePickerFeatures computes, and picks the highest. The fit is a
softmax over each track's candidates. A candidate within 4% of the annotation
is a right answer.

1. Collect each corpus once with a Debug build (`make build CONFIG=Debug`).
   Its scan_bpm reply carries every candidate's features. Any layout
   validate-tempo.py reads works:

       scripts/analysis/fit-tempo-picker.py collect ~/projects/gtzan-dataset gtzan.json

2. Fit and score:

       scripts/analysis/fit-tempo-picker.py fit --group-weight hiphop=6 gs.json gtzan.json groove.json ...

   The shipped weights train on GTZAN's hip-hop six times over, which fixes
   boom-bap read at double for a little dance music.

   It scores each corpus with weights fitted on the others, then prints the
   weights fitted on all of them as the C array to paste. Accuracy here is
   scored on each candidate's coarse period, before the analyzer's fine pass.

   A beta build's tempo report or tempo pick log (.jsonl) is a corpus too. A
   line's label is the tempo the user picked, else the file's BPM tag. Lines
   with neither are skipped. Its group is "report".

numpy is the only dependency.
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
spec = importlib.util.spec_from_file_location("validate_tempo", HERE / "validate-tempo.py")
validate_tempo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validate_tempo)

TOLERANCE = 0.04
L2 = 0.01


def debug_binary():
    binary = Path(subprocess.check_output([str(validate_tempo.REPO / "scripts/vibe-env.sh"), "--print", "VIBE_BIN"],
                                          text=True).strip())
    if not binary.is_file():
        sys.exit(f"no debug build at {binary}: run make build CONFIG=Debug")
    return binary


def collect(args):
    binary = debug_binary()
    items, _ = validate_tempo.load_dataset(args.dataset, "v2")

    def run(item):
        audio, reference, group = item
        with audio.open("rb") as f:
            proc = subprocess.run([str(binary), "--debug-cmd", "scan_bpm", "-"], stdin=f,
                                  capture_output=True, timeout=300)
        try:
            cands = json.loads(proc.stdout).get("candidates", [])
        except ValueError:
            cands = []
        return {"file": audio.name, "group": group, "reference": reference, "candidates": cands}

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        rows = list(pool.map(run, items))
    if not any(r["candidates"] for r in rows):
        sys.exit("no candidates in any scan_bpm reply: is this a Debug build of this branch?")
    args.out.write_text(json.dumps(rows))
    print(f"{len(rows)} tracks, {sum(1 for r in rows if r['candidates'])} with candidates -> {args.out}")


def rows_of(path):
    """A collected corpus, or a beta build's tempo report or pick log."""
    text = Path(path).read_text()
    if not path.endswith(".jsonl"):
        return json.loads(text)
    rows = []
    for line in text.splitlines():
        r = json.loads(line) if line.strip() else {}
        reference = r.get("chosen") or r.get("taggedBPM") or 0
        if reference > 0:
            rows.append({"file": r.get("file"), "group": "report", "reference": reference,
                         "candidates": r.get("candidates") or []})
    return rows


def tracks_of(path, group_weights=None):
    """The scored tracks, and the tracks to train on: a track of a weighted
    group is repeated that many times there."""
    scored, training = [], []
    for r in rows_of(str(path)):
        c = np.array(r["candidates"]) if r["candidates"] else None
        if c is None:
            scored.append(None)
            continue
        hit = np.abs(c[:, 0] - r["reference"]) <= TOLERANCE * r["reference"]
        scored.append((c[:, 1:], hit))
        training += [(c[:, 1:], hit)] * (group_weights or {}).get(r["group"], 1)
    return scored, training


def train(tracks, iters=1500, lr=0.05):
    # Each feature is centered within its track, which never moves a pick, and
    # scaled by its spread across candidates. Scaled by its spread across
    # tracks, the envelope sum would mostly measure loudness, and the L2 term
    # would weigh it wrongly.
    tracks = [t for t in tracks if t is not None and t[1].any()]
    centered = [X - X.mean(0) for X, _ in tracks]
    sd = np.vstack(centered).std(0) + 1e-9
    Xs = [X / sd for X in centered]
    w = np.zeros(len(sd))
    m, v = np.zeros_like(w), np.zeros_like(w)
    for it in range(1, iters + 1):
        g = L2 * w
        for X, (_, hit) in zip(Xs, tracks):
            z = X @ w
            p = np.exp(z - z.max())
            p /= p.sum()
            q = hit * p
            q /= q.sum()
            g += (X.T @ (p - q)) / len(tracks)
        m = 0.9 * m + 0.1 * g
        v = 0.999 * v + 0.001 * g * g
        w -= lr * (m / (1 - 0.9 ** it)) / (np.sqrt(v / (1 - 0.999 ** it)) + 1e-8)
    return w / sd  # the weights on raw features; a per-track constant never moves the pick


def accuracy(tracks, weights):
    right = sum(bool(t[1][int(np.argmax(t[0] @ weights))]) for t in tracks if t is not None)
    return right / len(tracks)


def fit(args):
    group_weights = {g: int(n) for g, n in (w.split("=") for w in args.group_weight)}
    loaded = {Path(p).stem: tracks_of(p, group_weights) for p in args.features}
    corpora = {name: scored for name, (scored, _) in loaded.items()}
    if len(corpora) > 1:
        print(f"{'held out':<14}{'tracks':>8}{'Accuracy1':>11}")
        for held in corpora:
            weights = train([t for name, (_, ts) in loaded.items() if name != held for t in ts])
            print(f"{held:<14}{len(corpora[held]):>8}{accuracy(corpora[held], weights):>11.1%}")
    weights = train([t for _, ts in loaded.values() for t in ts])
    print("\nFitted on all of them:")
    for name, ts in corpora.items():
        print(f"  {name:<12}{accuracy(ts, weights):.1%}")
    print("\nstatic const double kPickerWeights[kPickerFeatureCount] = {")
    for i in range(0, len(weights), 7):
        print("    " + " ".join(f"{x:.6f}," for x in weights[i:i + 7]))
    print("};")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    c = sub.add_parser("collect", help="collect each candidate's features for one corpus")
    c.add_argument("dataset", type=Path)
    c.add_argument("out", type=Path)
    f = sub.add_parser("fit", help="fit and score the weights over collected corpora")
    f.add_argument("features", nargs="+", help="collected corpora (.json), tempo reports or pick logs (.jsonl)")
    f.add_argument("--group-weight", action="append", default=[], metavar="GROUP=N",
                   help="train on each track of GROUP N times, such as hiphop=6 for GTZAN's hip-hop")
    args = parser.parse_args()
    collect(args) if args.command == "collect" else fit(args)


if __name__ == "__main__":
    main()
