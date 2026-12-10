#!/usr/bin/env python3
"""Validate the beat grid against a corpus of beats people marked.

Runs the debug build's `scan_grid` verb over a corpus's audio and scores each
file's grid against its marked beats. The verb answers three grids: at the
tempo analyzer's tempo, at half of it, and at double it. An app shows the one
whose tempo matches the tempo it shows, so this scores the one within 4% of
the marked beats' tempo. A file with none of the three that close counts as
an octave miss and is scored no further. Tempo accuracy itself is
validate-tempo.py's job.

What it prints for each corpus:

  F-measure      the share of marked and grid beats that pair up within 70 ms,
                 over the marked span. It keeps the first 5 s, which the
                 field's usual score drops, so it is not quite comparable
  Phase          whether the grid's beats land on the marked beats, a quarter
                 of a beat off, or half a beat off. A file is on the beat when
                 the median distance of its beats from the grid's is within
                 an eighth of a beat
  Bias           the median offset of the files on the beat, in ms. A tapped
                 beat lands late or early by habit, so a corpus has a bias
  Spread         per file, the median distance of each beat from that file's
                 own median offset, in ms: how tight the grid is
  Drift          per file, how far the offset moves from the first quarter of
                 the marked beats to the last, in ms
  Bar            on the files on the beat, by the marked bar's length, the
                 share where most of the marked bars start on the grid's.
                 A bar counts only where the beat is right. A grid's bar is
                 also scored apart where its barConfidence is 0.5 or more,
                 the line a screen shows it from

--halves prints each summary again for two halves of the corpus, fixed by a
hash of each file's name: "fit", where a constant may be fitted, and "score",
where it is scored. A change that fits a constant on the corpora reports both.

A tapped beat is good to about 10 to 20 ms, so the bias, the spread, and the
drift are coarse on the tapped corpora. Groove's beats come from the click its
drummers played to, so its numbers are exact.

    scripts/analysis/validate-beats.py --dataset ~/projects/gtzan-dataset --limit 20
    scripts/analysis/validate-beats.py --dataset ~/projects/groove-dataset --jobs 4 --csv out.csv

The corpora are those of validate-tempo.py, each with its beats:

  GTZAN     genres/ beside gtzan_tempo_beat/beats/
  Ballroom  BallroomData/ beside annotations-master.zip, from
            https://github.com/CPJKU/BallroomAnnotations
  BRID      audio/ beside Annotations/beats/
  Candombe  audio/ beside candombe_annotations/with_bar_number/
  Groove    groove/info.csv: the 4/4 grooves, each beat on the click from 0
"""

import argparse
import bisect
import concurrent.futures
import csv
import hashlib
import json
import os
import random
import statistics
import subprocess
import sys
import zipfile
from pathlib import Path

# A grid matches the marked tempo within this share, as tempo accuracy does.
TEMPO_TOLERANCE = 0.04
# The field's beat-tracking window.
F_WINDOW = 0.070

REPO = Path(__file__).resolve().parents[2]


def parse_args():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--dataset", type=Path, required=True, help="a corpus folder, as above")
    p.add_argument("--app", type=Path, default=None,
                   help="Vibe.app to test (default: $VIBE_APP, or this shell's slot, scripts/vibe-env.sh)")
    p.add_argument("--limit", type=int, default=0, help="score only the first N files (0 = all)")
    p.add_argument("--sample", type=int, default=0, help="score a random sample of N files")
    p.add_argument("--seed", type=int, default=1234, help="sample seed (default: %(default)s)")
    p.add_argument("--jobs", type=int, default=4, help="parallel scans (default: %(default)s)")
    p.add_argument("--csv", type=Path, default=None, help="write per-file results here")
    p.add_argument("--per-file", action="store_true", help="print a row per file")
    p.add_argument("--halves", action="store_true", help="print the summary for the fit and score halves too")
    return p.parse_args()


def half_of(name: str) -> str:
    """The file's half, fixed by its name, so every run splits a corpus alike."""
    return "fit" if hashlib.md5(name.encode()).digest()[0] % 2 == 0 else "score"


# MARK: - The corpora. Each item is (audio, beats, group), and beats is a list
# of (time, place in the bar from 1, or 0 when the corpus marks no bars).

def read_beats(text: str, bar_dot_beat=False):
    """Candombe writes each beat's place as bar.beat, as 12.3. The others write the beat."""
    beats = []
    for line in text.splitlines():
        fields = line.replace(",", " ").split()
        if not fields:
            continue
        place = 0
        if len(fields) > 1:
            place = int(fields[1].split(".")[1]) if bar_dot_beat else int(float(fields[1]))
        beats.append((float(fields[0]), place))
    return beats


def load_gtzan(dataset: Path):
    items = []
    beat_dir = dataset / "gtzan_tempo_beat/beats"
    for audio in sorted((dataset / "genres").glob("*/*.wav")):
        genre, index = audio.stem.split(".")
        marked = beat_dir / f"gtzan_{genre}_{index}.beats"
        if marked.is_file():
            items.append((audio, read_beats(marked.read_text()), genre))
    return items


def load_ballroom(dataset: Path):
    items = []
    with zipfile.ZipFile(dataset / "annotations-master.zip") as z:
        marked = {Path(n).stem: n for n in z.namelist() if n.endswith(".beats")}
        for audio in sorted((dataset / "BallroomData").glob("*/*.wav")):
            if audio.stem in marked:
                items.append((audio, read_beats(z.read(marked[audio.stem]).decode()), audio.parent.name))
    return items


def load_brid(dataset: Path):
    items = []
    for audio in sorted((dataset / "audio").glob("*.wav")):
        marked = dataset / "Annotations/beats" / (audio.stem + ".beats")
        if marked.is_file():
            # The style is the name's last part, as SA for samba.
            items.append((audio, read_beats(marked.read_text()), audio.stem.rsplit("-", 1)[-1]))
    return items


def load_candombe(dataset: Path):
    items = []
    for audio in sorted((dataset / "audio").glob("*.flac")):
        marked = dataset / "candombe_annotations/with_bar_number" / (audio.stem + ".csv")
        if marked.is_file():
            items.append((audio, read_beats(marked.read_text(), bar_dot_beat=True), "candombe"))
    return items


def load_groove(dataset: Path):
    items = []
    with (dataset / "groove/info.csv").open() as f:
        for r in csv.DictReader(f):
            if (r["beat_type"] != "beat" or r["time_signature"] != "4-4" or not r["audio_filename"]
                    or float(r["duration"]) < 8):
                continue
            period = 60.0 / float(r["bpm"])
            count = int(float(r["duration"]) / period)
            beats = [(k * period, k % 4 + 1) for k in range(count)]
            items.append((dataset / "groove" / r["audio_filename"], beats, r["style"].split("/")[0]))
    return items


def load_dataset(dataset: Path):
    if (dataset / "groove/info.csv").is_file():
        return "Groove", load_groove(dataset)
    if (dataset / "genres").is_dir():
        return "GTZAN", load_gtzan(dataset)
    if (dataset / "BallroomData").is_dir():
        return "Ballroom", load_ballroom(dataset)
    if (dataset / "Annotations/beats").is_dir():
        return "BRID", load_brid(dataset)
    if (dataset / "candombe_annotations").is_dir():
        return "Candombe", load_candombe(dataset)
    sys.exit(f"no corpus this script knows at {dataset}")


# MARK: - The scan

def scan(binary: Path, audio: Path):
    """One scan_grid run. The audio rides stdin, since the client is sandboxed."""
    try:
        with audio.open("rb") as f:
            proc = subprocess.run([str(binary), "--debug-cmd", "scan_grid", "-"],
                                  stdin=f, capture_output=True, timeout=300)
    except subprocess.TimeoutExpired:
        return {"error": "timed out"}
    if proc.returncode != 0 and not proc.stdout.strip():
        return {"error": proc.stderr.decode(errors="replace").strip() or f"exit {proc.returncode}"}
    try:
        return json.loads(proc.stdout.decode(errors="replace"))
    except json.JSONDecodeError:
        return {"error": "unparseable reply: " + proc.stdout.decode(errors="replace")[:120]}


# MARK: - A grid, read as AudioBeatGrid reads its property list

class Grid:
    def __init__(self, plist):
        self.anchors = sorted(plist["anchors"], key=lambda a: a["beat"])
        self.tempo = plist["finalTempo"]
        self.confidence = plist["confidence"]
        self.bar_confidence = plist["barConfidence"]

    def period_from(self, i):
        if i + 1 >= len(self.anchors):
            return 60.0 / self.tempo
        a, b = self.anchors[i], self.anchors[i + 1]
        return (b["time"] - a["time"]) / (b["beat"] - a["beat"])

    def anchor_for(self, key, value):
        """The last anchor at or before the value, or the first one."""
        values = [a[key] for a in self.anchors]
        return max(0, bisect.bisect_right(values, value) - 1)

    def beat_at(self, time):
        i = self.anchor_for("time", time)
        a = self.anchors[i]
        return a["beat"] + (time - a["time"]) / self.period_from(i)

    def time_of(self, beat):
        i = self.anchor_for("beat", beat)
        a = self.anchors[i]
        return a["time"] + (beat - a["beat"]) * self.period_from(i)

    def bar_beat(self, beat):
        a = self.anchors[self.anchor_for("beat", beat)]
        return (beat - a["beat"] + a["barBeat"]) % a["beatsPerBar"]


# MARK: - Scoring

def marked_tempo(times):
    """The least-squares tempo through the marked beats."""
    n = len(times)
    mean_k, mean_t = (n - 1) / 2, sum(times) / n
    skk = sum((k - mean_k) ** 2 for k in range(n))
    skt = sum((k - mean_k) * (t - mean_t) for k, t in enumerate(times))
    return 60.0 * skk / skt


def f_measure(marked, estimated):
    """Each marked beat pairs with at most one grid beat within the window."""
    if not marked or not estimated:
        return 0.0
    hits = 0
    used = set()
    for t in marked:
        i = bisect.bisect_left(estimated, t - F_WINDOW)
        while i < len(estimated) and estimated[i] <= t + F_WINDOW:
            if i not in used:
                used.add(i)
                hits += 1
                break
            i += 1
    precision, recall = hits / len(estimated), hits / len(marked)
    return 0.0 if hits == 0 else 2 * precision * recall / (precision + recall)


def score(beats, reply):
    times = [t for t, _ in beats]
    if len(times) < 8:
        return {"error": "fewer than 8 marked beats"}
    tempo = marked_tempo(times)
    grids = [Grid(g) for g in reply.get("grids", [])]
    row = {"marked_bpm": tempo, "bpm": float(reply.get("bpm", 0))}
    matching = [g for g in grids if abs(g.tempo - tempo) <= TEMPO_TOLERANCE * tempo]
    if not matching:
        row["phase"] = "no grid" if not grids else "octave"
        return row
    grid = matching[0]
    period = 60.0 / grid.tempo
    row["grid_bpm"] = grid.tempo
    row["confidence"] = grid.confidence

    # Each marked beat's offset from the nearest grid beat, as a share of a beat.
    shares = []
    for t in times:
        b = grid.beat_at(t)
        shares.append(b - round(b))
    # The phase is read on the circle, so a file split around half a beat reads as half.
    middle = statistics.median(abs(s) for s in shares)
    if middle < 0.125:
        row["phase"] = "on"
    elif middle < 0.375:
        row["phase"] = "quarter"
    else:
        row["phase"] = "half"

    first, last = times[0] - F_WINDOW, times[-1] + F_WINDOW
    estimated = []
    k = int(grid.beat_at(first)) - 1
    while True:
        t = grid.time_of(k)
        if t > last:
            break
        if t >= first:
            estimated.append(t)
        k += 1
    row["f"] = f_measure(times, estimated)

    if row["phase"] == "on":
        offsets = [s * period * 1000 for s in shares]
        row["offset_ms"] = statistics.median(offsets)
        row["spread_ms"] = statistics.median(abs(o - row["offset_ms"]) for o in offsets)
        q = max(1, len(offsets) // 4)
        row["drift_ms"] = statistics.median(offsets[-q:]) - statistics.median(offsets[:q])
        meter = max(p for _, p in beats)
        downbeats = [t for t, p in beats if p == 1]
        if meter > 1 and downbeats:
            right = sum(1 for t in downbeats if grid.bar_beat(round(grid.beat_at(t))) == 0)
            row["meter"] = meter
            row["bar_right"] = right / len(downbeats) > 0.5
            row["bar_confidence"] = grid.bar_confidence
    return row


def binary_path(app):
    env = {**os.environ, "VIBE_APP": str(app)} if app else None
    binary = Path(subprocess.check_output([str(REPO / "scripts/vibe-env.sh"), "--print", "VIBE_BIN"],
                                          text=True, env=env).strip())
    if not binary.is_file():
        sys.exit(f"no debug build at {binary} — run: make build CONFIG=Debug")
    return binary


def pct(n, d):
    return f"{n:>4}/{d}  {n / d:6.1%}" if d else "   -"


def summarize(rows, kind, by_group=True):
    scored = [r for r in rows if not r.get("error")]
    n = len(scored)
    if not n:
        return
    print(f"{kind}: {n} files scored")
    for phase in ("on", "quarter", "half", "octave", "no grid"):
        count = sum(1 for r in scored if r.get("phase") == phase)
        if count:
            print(f"  {phase:<26}{pct(count, n)}")
    with_grid = [r for r in scored if "f" in r]
    if with_grid:
        print(f"  F-measure, median          {statistics.median(r['f'] for r in with_grid):.3f}"
              f"  (mean {statistics.mean(r['f'] for r in with_grid):.3f})")
    on = [r for r in scored if r.get("phase") == "on"]
    if on:
        bias = statistics.median(r["offset_ms"] for r in on)
        print(f"  Bias, median offset        {bias:+.1f} ms")
        within = lambda limit: sum(1 for r in on if abs(r["offset_ms"] - bias) <= limit)
        print(f"  Within 5 ms of the bias    {pct(within(5), len(on))}")
        print(f"  Within 10 ms of the bias   {pct(within(10), len(on))}")
        print(f"  Spread, median             {statistics.median(r['spread_ms'] for r in on):.1f} ms")
        print(f"  Drift, median |drift|      {statistics.median(abs(r['drift_ms']) for r in on):.1f} ms")
        for meter in sorted({r["meter"] for r in on if "meter" in r}):
            barred = [r for r in on if r.get("meter") == meter]
            print(f"  Bar right, {meter} beats a bar   {pct(sum(r['bar_right'] for r in barred), len(barred))}")
            sure = [r for r in barred if r["bar_confidence"] >= 0.5]
            if sure:
                print(f"    shown, confidence 0.5+   {pct(sum(r['bar_right'] for r in sure), len(sure))}"
                      f"  of {len(sure) / len(barred):.0%} of them")
    if not by_group:
        return
    groups = {}
    for r in scored:
        groups.setdefault(r["group"], []).append(r)
    if len(groups) > 1:
        print(f"\n  {'group':<16}{'files':>6}{'on':>8}{'half':>8}{'F':>8}")
        for group, g in sorted(groups.items()):
            on_share = sum(1 for r in g if r.get("phase") == "on") / len(g)
            half_share = sum(1 for r in g if r.get("phase") == "half") / len(g)
            fs = [r["f"] for r in g if "f" in r]
            print(f"  {group:<16}{len(g):>6}{on_share:>8.1%}{half_share:>8.1%}"
                  f"{(statistics.median(fs) if fs else 0):>8.3f}")


def main():
    args = parse_args()
    binary = binary_path(args.app)
    kind, items = load_dataset(args.dataset)
    if not items:
        sys.exit("no audio with marked beats found — is the audio unpacked?")
    if args.sample:
        items = sorted(random.Random(args.seed).sample(items, min(args.sample, len(items))))
    if args.limit:
        items = items[:args.limit]
    print(f"dataset: {args.dataset} ({kind}, {len(items)} files)")
    print(f"binary:  {binary}")
    print(f"jobs:    {args.jobs}\n", flush=True)

    rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futures = {pool.submit(scan, binary, audio): (audio, beats, group) for audio, beats, group in items}
        for done, future in enumerate(concurrent.futures.as_completed(futures), 1):
            audio, beats, group = futures[future]
            reply = future.result()
            row = {"error": reply.get("error", "unknown")} if not reply.get("ok") else score(beats, reply)
            row.update({"file": audio.name, "group": group})
            rows.append(row)
            if done % 50 == 0:
                print(f"  ... {done}/{len(items)}", file=sys.stderr, flush=True)
    rows.sort(key=lambda r: r["file"])

    if args.per_file:
        print(f"{'file':<40}{'marked':>8}{'grid':>9}{'phase':>9}{'F':>7}{'offset':>9}")
        for r in rows:
            if r.get("error"):
                print(f"{r['file'][:39]:<40}  ERROR {r['error'][:40]}")
                continue
            print(f"{r['file'][:39]:<40}{r['marked_bpm']:>8.2f}{r.get('grid_bpm', 0):>9.3f}"
                  f"{r['phase']:>9}{r.get('f', 0):>7.3f}{r.get('offset_ms', float('nan')):>9.1f}")
        print()
    summarize(rows, kind)
    if args.halves:
        for half in ("fit", "score"):
            print()
            summarize([r for r in rows if half_of(r["file"]) == half], f"The {half} half", by_group=False)
    failed = [r for r in rows if r.get("error")]
    if failed:
        print(f"\n{len(failed)} file(s) failed; first: {failed[0]['file']} — {failed[0]['error'][:100]}")
    if args.csv:
        fields = ["file", "group", "marked_bpm", "bpm", "grid_bpm", "confidence", "phase", "f", "offset_ms",
                  "spread_ms", "drift_ms", "meter", "bar_right", "bar_confidence", "error"]
        with args.csv.open("w", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
            writer.writeheader()
            writer.writerows(rows)
        print(f"\nwrote {args.csv}")


if __name__ == "__main__":
    main()
