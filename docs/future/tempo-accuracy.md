# Future: improving tempo detection accuracy

**Status: In progress.** `AudioBPMAnalyzer` scores **Accuracy1 85.0%, Accuracy2 92.3%** over the 652 scorable files of the GiantSteps tempo dataset (annotations v2). It scores **Accuracy1 60.9%, Accuracy2 81.7%** over the 998 scorable files of GTZAN, and **Accuracy1 64.5%, Accuracy2 84.5%** over 375 Groove takes. The prior center is 140 BPM and the grid exponent is 0.6. Re-measure both before acting, with `scripts/analysis/validate-tempo.py --jobs 8` and `--dataset ~/projects/gtzan-dataset`. How the analyzer works is `vibe-libs/audio/Analysis/AGENTS.md`.

## Where the error is

**GiantSteps alone hid the problem.** It is electronic dance music, almost all of it between 120 and 175 BPM. The constants were fitted to it. GTZAN spans ten genres. On GTZAN, slow tracks read at their double (issue #487):

| True tempo | GTZAN tracks | Accuracy1 at exponent 0.5 | Read at double |
| --- | --- | --- | --- |
| 60–79 BPM | 99 | 2% | 68% |
| 80–99 BPM | 199 | 32% | 44% |
| 100–119 BPM | 247 | 77% | 5% |
| 120–159 BPM | 289 | 93–95% | 0% |

At exponent 0.5, GTZAN's hip-hop scored 53% and read 37 tracks in 100 at double. Exponent 0.6 brought that to 65% and 24 in 100.

**The picker is the bottleneck, not the candidates.** The true tempo is among the phase comb's candidates for 96.6% of GiantSteps and 85.6% of GTZAN. It is there for 95% of GTZAN's hip-hop. A perfect choice among today's candidates would gain 11 points on GiantSteps and 27 on GTZAN. GTZAN's classical and jazz have ceilings of 62% and 70%. Their tempo is often unsteady or outside 60–200 BPM, so they are not worth chasing.

GiantSteps at exponent 0.5 failed 97 files: 49 octave errors (47 double, 2 half), 36 metrical but not octave (21 of them exactly 3:4 or 4:3), and 12 with no tempo. Broken beats did worst: drum-and-bass 81.9%, dubstep 77.6%, electronica 65.4%, and glitch-hop 58.8%. Four-to-the-floor genres scored 93–100%.

## Already tried, so not tried again

**Retuning the constants is at its frontier.** A joint sweep over the prior's center (80 to 160), its spread (40 to 240), and the exponent (0.3 to 0.8), with both a linear and a log-scale prior, gave a front. Exponent 0.6 was the one free step on it. Every other point trades GiantSteps for GTZAN. A center of 130 and exponent 0.45 reaches 75% on hip-hop for 1.7 GiantSteps points. Hip-hop levels off near 80%, and each point past that costs GiantSteps several.

**Candidate coverage is not the bottleneck.** Adding 3/4 and 4/3 to the relatives `finish` synthesizes changed nothing (85.1% to 85.0%) and cost 6% more CPU.

**A multi-band phase comb is too small a gain.** Five flux envelopes, with edges at 150, 500, 2500, and 6000 Hz, rescored each candidate. The in-between beats of a true slow tempo carried about as much energy as those of a true fast one, in every band. Hats are not what doubles a slow track. A weighted band score, tuned on half of each corpus and scored on the other half, gained about two GTZAN points over retuning alone. That does not pay for a second envelope and its constants.

## Next: a learned picker

The candidates already hold the answer, so the work is a better choice among them. Learn that choice from features of each candidate, and keep the phase comb that proposes them.

- **Features the phase comb lacks.** Onset energy at the beat positions cannot settle 2:1, in any band. Try where the in-between onsets land against the exact half-beat, which shows swing. Try how well the accent pattern repeats every bar at each reading. Try onset density, and the low band's own periodicity.
- **A small model.** Logistic regression or a shallow tree, with coefficients compiled into the analyzer. No Core ML and no third-party weights.
- **More than two corpora.** Train and test on separate corpora, so the model does not fit two datasets' quirks. The validator also reads Ballroom and the Groove MIDI Dataset's drum takes. SMC's host is down. Hainsworth is on request. ACM Mirum, Harmonix, and LMD Tempo publish labels without audio. Extended Ballroom's audio links are dead.
- **Cost.** BPM detection runs on iOS too. Measure with `make bench-components` and the `timing` object of `scan_bpm`.

**A first prototype is promising.** It was a per-track softmax of a linear score over ten rhythm features and three tempo terms. On Groove, today's analyzer scores 64.5%. Its hip-hop scores 30%, and 60% of it reads at double. With GiantSteps, GTZAN, and Groove all in training, five-fold cross-validation scored 86.5% on GiantSteps, 66.7% on GTZAN, and 75.2% on Groove. GTZAN's hip-hop rose from 65% to 88%.

**A style missing from training costs accuracy.** With GiantSteps held out of training, it scored 78.4% there, below today's 85.0%. Off-beat hats taught by hip-hop and funk read as half time in four-on-the-floor music. Fixing the tempo terms or adding band sums did not change that. So a shipped model trains on every corpus there is, and each corpus is scored held out before it ships.

**A full learned tempo model** stays a later option. It needs a spectrogram front end, a training pipeline, and weights whose license fits the App Store. Several published tempo models are research-only. `THIRD-PARTY-NOTICES.md` and vibe-libs' rules for `third_party/` apply to weights as much as to source.

## Not worth doing

**Do not tune `kMinConfidence` against these datasets.** Every scored track has a real tempo, so neither corpus can measure the cost of a looser gate. The gate protects ambient, speech and rubato material, which the datasets lack. Tuning it needs negative examples.
