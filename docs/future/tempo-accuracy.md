# Future: improving tempo detection accuracy

**Status: In progress.** `AudioBPMAnalyzer` picks among its candidates with a learned picker, fitted on seven corpora. How the analyzer works, its weights, and its baseline on each corpus are in `vibe-libs/audio/Analysis/AGENTS.md`. Re-measure before acting, with `scripts/analysis/validate-tempo.py --jobs 8 --dataset <corpus>`.

## Where the error was

**GiantSteps alone hid the problem.** It is electronic dance music, almost all of it between 120 and 175 BPM. The old prior and grid exponent were fitted to it. GTZAN spans ten genres. On GTZAN, slow tracks read at their double (issue #487):

| True tempo | GTZAN tracks | Accuracy1 at exponent 0.5 | Read at double |
| --- | --- | --- | --- |
| 60–79 BPM | 99 | 2% | 68% |
| 80–99 BPM | 199 | 32% | 44% |
| 100–119 BPM | 247 | 77% | 5% |
| 120–159 BPM | 289 | 93–95% | 0% |

**The choice among the candidates was the bottleneck.** The true tempo is among the phase comb's candidates for 96.6% of GiantSteps and 85.6% of GTZAN. It is there for 95% of GTZAN's hip-hop.

## What was done

**Exponent 0.6** was the one free step on the constants' frontier. GTZAN's hip-hop went from 53% to 65%. GiantSteps lost one track.

**The learned picker** replaced the prior and the exponent. It is a softmax over each track's candidates, linear in 19 features of each candidate's grid. Held out, it gained on five corpora of seven:

| Corpus | Files | Before | Held out | Fitted on all |
| --- | --- | --- | --- | --- |
| GiantSteps | 652 | 85.0% | 84.8% | 87.0% |
| GTZAN | 998 | 60.9% | 68.1% | 68.9% |
| Groove | 375 | 64.5% | 77.1% | 78.9% |
| Ballroom | 698 | 59.3% | 63.0% | 63.2% |
| BRID | 93 | 67.7% | 93.5% | 94.6% |
| GuitarSet | 360 | 58.3% | 66.9% | 69.2% |
| Candombe | 35 | 97.1% | 91.4% | 91.4% |

"Held out" is each corpus scored by weights fitted on the other six. Accuracy1 is a tempo within 4% of the annotation. The cost is +0.04% of the tempo pass's retired instructions.

**A comb peak at the range's edge no longer refuses the track.** It falls back to the strongest local maximum. That gained 1.4 points across the corpora. Groove and GuitarSet lost the most to it.

**The envelope's hop is 512 samples**, half the FFTs of the 256 hop before it. With the weights refitted, it scored 16 tracks better over the seven corpora. BRID lost 7 of its 93. The tempo pass costs half the instructions it did.

**The analyzer ranks every tempo it weighed** (`finishRanked`). The mac's Tempo menu offers them, after the automatic tempo's half and double.

**A long track's tempo is fitted over the whole track.** Accuracy1 allows 4%, so it never showed that the 40 s window left tempos a few hundredths of a BPM off. `scripts/analysis/validate-tempo-precision.py` measures it on generated tracks. Within 0.01 BPM went from 33% to 96% on steady tracks, held out, and from 29% to 83% on 190 real tracks with a BPM tag. Accuracy1 and Accuracy2 did not change on any corpus.

**The fit counts hip-hop six times** (`--group-weight hiphop=6`). That is GTZAN's hip-hop tracks and Groove's hip-hop drum tracks. Counted once, boom-bap near 90 BPM read at double. A private check scored 226 '90s hip-hop and R&B tracks against songbpm.com, with the file's tag standing in where songbpm was an octave off. The fit never saw them. Accuracy1 rose from 78.8% to 86.3%. Held out, GiantSteps lost 0.7 points and Ballroom 1.2. songbpm.com doubles many tracks itself, so check its answer against the tag before scoring against it.

**The genre tag moves an octave slip** (vibe-libs' `AudioBPMAnalyzer tempo:atOctaveForGenre:`, which `AudioTrack.detectedBPM` calls). Hip-hop and R&B above 150 BPM are halved. Drum and bass below 120, and house, techno, and trance below 95, are doubled. Scored on GiantSteps' Beatport genres, GTZAN's genre folders, and the '90s folder's free-text tags, Accuracy1 went from 85.6% to 87.1%, 70.9% to 71.2%, and 86.3% to 89.4%. It broke 6 GiantSteps tracks, each annotated at half-time, and fixed 16. Making each genre's tempo fall inside a range broke more than it fixed: GiantSteps marks some drum and bass at 87, and GTZAN's hip-hop reaches 134.

## Refitting the weights

`scripts/analysis/fit-tempo-picker.py` refits them. Its docstring has the steps. A Debug build's `scan_bpm` reply carries each candidate's features. The script collects them per corpus, and then it fits and scores them. The features are defined only in the analyzer, so the script never has to match them.

The corpora live under `~/projects/`. None is vendored. validate-tempo.py reads GiantSteps, GTZAN, Ballroom, and the Groove MIDI Dataset as published. Three more are read in GiantSteps' layout, an `audio/` folder and `annotations_v2/tempo/<name>.bpm` files:

- **BRID**, from Zenodo record 14051323. It is Brazilian percussion. 93 mixtures have beat annotations.
- **Candombe**, from Zenodo record 6533068. It is Uruguayan percussion, 35 recordings.
- **GuitarSet**, from Zenodo record 3371780. It is solo guitar, 360 excerpts. Its tempo is in each JAMS file's `tempo` annotation.

For BRID and Candombe, the tempo is the median beat interval over the middle 40 seconds, the window the analyzer scores.

These are not available: SMC's host is down, Hainsworth is on request, and Extended Ballroom's audio links are dead. ACM Mirum, Harmonix, LMD Tempo, and GiantSteps MTG publish labels without audio.

**Beta testers' libraries are a corpus too.** A beta build's tempo report and its pick log (`Vibe/Mac/App/AGENTS.md`) carry each track's candidates and features, so the script fits them with no audio. A pick log line is labelled by the user's pick. A report line is labelled by the file's BPM tag, which is less reliable. Each line names the track, so a label can also come from a public tempo database.

## Already tried, so not tried again

- **Retuning the constants** is at its frontier. Every point past exponent 0.6 traded GiantSteps for GTZAN.
- **More candidates.** Adding 3/4 and 4/3 to the relatives changed nothing and cost 6% more CPU.
- **A multi-band phase comb**, five flux envelopes with edges at 150, 500, 2500, and 6000 Hz. It gained about two GTZAN points over retuning. Given to the picker as ten more features, it gained nothing held out.
- **Candidates from a second onset function**, the complex spectral difference. The candidates then held 92.3% of Ballroom's tempos, but the picker, fitted again, did not choose them. Held-out Accuracy1 stayed at 72.9% over all seven corpora, and GiantSteps lost 0.5.
- **Weighting each corpus equally** in the fit. GiantSteps lost 7 points held out. It is the only dance music corpus.
- **A picker with one hidden layer** of 8 units. It scored 4 points worse held out.
- **Every feature times tempo.** It gained less than the four kept.
- **A kick test** below 110 Hz, on each grid's beats and half-beats. Held out, it gained 12 tracks of 3,212 and lost 3 on GTZAN. That does not pay for a second envelope and three thresholds.

## What is left

**Both the choice and the candidates cost accuracy.** The true tempo is now among the candidates for 89.1% of GTZAN and 86.4% of Ballroom, and the picker finds 70.9% and 64.0%. So on both, more tracks are lost in the choice. GTZAN's classical and jazz are often unsteady or outside 60–200 BPM. Ballroom's misses are mostly quicksteps above 200 BPM and waltzes in 3/4.

**A tempo range past 200 BPM** would reach the quicksteps. It would also offer every fast track its double, so it needs the picker refitted and scored on all seven corpora.

**Beat This!'s small model is the strongest option measured.** It is CPJKU's beat tracker (ISMIR 2024), 2.1 million parameters in 8.1 MB. It was scored on the three corpora it was not trained on. It trained on Ballroom, Groove, GuitarSet, and Candombe, so its scores there say nothing.

| Corpus | Vibe, Accuracy1 and 2 | Beat This! small | Vibe, beat F-measure | Beat This! small |
| --- | --- | --- | --- | --- |
| GTZAN | 70.9%, 88.7% | 81.2%, 94.2% | 0.731 | 0.882 |
| GiantSteps | 85.6%, 94.6% | 88.2%, 95.2% | | |
| BRID | 91.4%, 97.8% | 77.4%, 97.8% | 0.769 | 0.867 |

The F-measure is of the first grid Vibe offers. The best of its three scores 0.808 and 0.806. A four-minute track takes the model 4.7 s on one CPU core and 0.3 s on the GPU of an M1 Max, in PyTorch. Vibe's tempo and key passes together take about 0.04 s. Its code and weights are MIT, but its README warns that some training audio is fully copyrighted or under limited Creative Commons licenses. That needs an answer before it ships. Its beats sit on a 20 ms grid, so the tempo would still need the whole-track fit.

**A full learned tempo model** stays a later option. It needs a spectrogram front end, a training pipeline, and weights whose license fits the App Store. Several published tempo models are research-only. `THIRD-PARTY-NOTICES.md` and vibe-libs' rules for `third_party/` apply to weights as much as to source.

## Not worth doing

**Do not tune `kMinConfidence` against these datasets.** Every scored track has a real tempo, so no corpus here can measure the cost of a looser gate. The gate protects ambient, speech, and rubato material, which the datasets lack. Lowering it to 1.15 or to nothing gained 0.1 points.
