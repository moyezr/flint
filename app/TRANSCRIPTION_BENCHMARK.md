# Local transcription benchmark

For raw engine comparisons, see the [six-clip WAV benchmark](../benchmarks/README.md) and [recorded results](../benchmarks/results/README.md). Keep those results separate from the AAC history below.

Prepare a model in Flint on an Apple Silicon Mac with Xcode installed. Quit other inference workloads, then run from `app/` with a consistent power mode.

```sh
Scripts/benchmark-transcription.sh             # Accurate
Scripts/benchmark-transcription.sh balanced    # or fast, if already prepared
Scripts/benchmark-transcription.sh parakeet    # experimental, Apple Silicon only
FLINT_VERIFY_SWITCH=1 Scripts/benchmark-transcription.sh parakeet
```

With both Accurate and Parakeet installed, `FLINT_VERIFY_SWITCH=1` adds a Parakeet → Accurate → Parakeet round trip after the timed trials. It checks the reference words after each switch in the same process. It uses isolated settings. To test a separate copy of the model cache, set `FLINT_BENCHMARK_MODELS` to its absolute root (the parent of `models/` and `parakeet-tdt-0.6b-v3/`).

The script generates one sentence with the local Samantha voice at 180 words per minute, converts it to 44.1 kHz AAC, and deletes the temporary audio on exit. It runs only the release benchmark test, with isolated settings and the selected tier's existing files in the chosen cache. Parakeet uses its local vocabulary and compiled model bundles. A missing model or tokenizer fails the run. WhisperKit can try to fetch a replacement for a corrupt tokenizer, so disconnect from the network for strictly offline comparisons.

Compare the lines starting with `Flint benchmark` across commits on the same Mac and macOS version.

- `dictionary_sentences` measures the median of 101 built-in vocabulary passes over one or 100 synthetic sentences, with no personal vocabulary. Each pass checks the exact output.
- `preparation` times the first model preparation in a fresh test process. Core ML may reuse compiled assets across processes. Keep first-install timings separate.
- Run 0 times the first transcription after preparation. Runs 1–9 provide the warm median and maximum. Times include loading and converting the audio file through Flint's transcription engine. They exclude shortcut handling, capture, dictionary, cleanup, and insertion.
- `matches` counts outputs matching the reference word for word, ignoring case and punctuation. Mismatches are reported for comparison and do not fail the test. Repeating one synthetic sentence checks consistency. Assess recognition quality separately with representative speech.

Record the commit, Mac chip, OS version, model, power mode, audio duration, preparation time, first transcription, warm median and maximum, and match count. Repeat several times before interpreting small differences.

## Performance history

The [append-only CSV](benchmark-history.csv) stores one row per release run. From `app/`, run the following on a committed checkpoint to add three samples.

```sh
for run in 1 2 3; do Scripts/record-benchmark.sh accurate || break; done
```

The recorder checks the native source and benchmark for uncommitted changes and appends only after a successful test with complete measurements. Review and commit the new rows with an interpretation here. Fields ending in `_s` use seconds. `first_s` is run 0, followed by the nine warm samples. `low_power` is 0 for off and 1 for on. The first two exploratory rows have unknown power settings and are excluded from the comparison below.

Use the same chip, OS, power settings, model, audio and workload across revisions. Compare the median of the three run medians and check their ranges and match counts. Keep cold compilation separate. If timings overlap, repeat with alternating revisions before claiming an improvement. Record regressions and inconclusive results too. Keep personal speech and transcripts out of this file.

### 2026-12-21 · Dictionary and model cache

Apple M4, macOS 27.0.1, AC power, Low Power Mode off, Accurate, 4.468 seconds of synthetic audio. The local release app at `bdca656` was idle during both groups. We ran the updated code three times, then the baseline three times in fresh test processes. Each group contained 30 transcriptions. The table shows medians across the three runs.

| Measurement | Baseline dc42f7a | Updated bdca656 |
| --- | ---: | ---: |
| Dictionary, 1 sentence | 6.538 ms | 0.027 ms |
| Dictionary, 100 sentences | 8.970 ms | 1.265 ms |
| Preparation with compiled assets | 1,357 ms | 1,269 ms |
| First transcription | 967 ms | 977 ms |
| Warm transcription | 837.4 ms | 837.9 ms |
| Range of warm medians | 837.1–839.4 ms | 831.0–854.2 ms |
| Normalized matches | 30/30 | 30/30 |

The dictionary saved about 6.5 ms on the short input and 7.7 ms on the longer one. Preparation and transcription varied across runs with no clear improvement. Repeating a single sentence provides a consistency check only. Peak memory after tier changes, energy, physical shortcut response and release-to-insertion latency remain unmeasured.

A separate recorder verification at `f67fd4e` matched 10/10 with a warm median of 834.9 ms. It uses the same runtime and is excluded from the three-run comparison.

### 2026-12-21 · Skip digital silence

At `9e659d3` the app decodes the audio once and skips inference if all samples are zero. Three fresh Accurate processes on the same M4 with AC power and Low Power Mode off produced warm medians of 823.6, 817.6 and 817.5 ms. The synthetic sentence matched 30/30. The earlier `bdca656` median was 837.9 ms. These runs were separated in time, so the difference is insufficient evidence of a speech speedup. The benefit is avoiding inference and invented output for digital silence. Quiet rooms with background noise still need microphone testing.

### 2026-12-21 UTC · Experimental Parakeet through Flint

At `debd9fb`, each engine ran in three fresh release test processes on the same Apple M4 with macOS 27.0.1, AC power and Low Power Mode off. Each tier occupied each position in the order once. All used isolated copies of the installed files, the same 4.468-second synthetic AAC sentence and Flint’s real model selection, audio decoding and transcription path. Each process performed one first and nine warm transcriptions.

| Model | Median first after preparation | Median of warm medians | Warm median range | Slowest warm sample | Matches |
| --- | ---: | ---: | ---: | ---: | ---: |
| WhisperKit Accurate | 941.4 ms | 844.3 ms | 840.4–866.2 ms | 887.7 ms | 30/30 |
| WhisperKit Balanced | 162.3 ms | 87.6 ms | 86.0–90.6 ms | 93.7 ms | 30/30 |
| Parakeet TDT v3 INT8 v2 | 121.9 ms | 50.6 ms | 49.9–58.0 ms | 104.9 ms | 30/30 |

Parakeet saved about 794 ms versus Accurate and 37 ms versus Balanced at the warm median. Its slowest warm sample was 11 ms slower than Balanced’s. A separate switch test verified the same reference words after Parakeet → Accurate → Parakeet without restarting.

Preparation was excluded from the table. Parakeet took 13.26 seconds to prepare during the separate switch check, then 0.40–0.59 seconds during the recorded comparison. Core ML compilation state differed across engines, so these are not comparable first-install times.

This result supports keeping Parakeet available for testing. Repeating one sentence cannot establish accuracy on human speech. Measure microphone and editor latency, energy, memory and long-form quality separately before considering a default change.

## Mixed English clips on Apple M4

At `a9bffdc`, a separate release XCTest used the same Mac and power settings as above, with Flint open. See [individual measurements](benchmark-mixed-clips.csv). This is a different workload from the single-sentence history. Only the complete run is included. Two attempts stopped at Accurate preparation because its temporary cache was incomplete. The restored model bundle matched the installed copy.

- Generate each of the four reference sentences in the CSV with macOS `say` using Karen at 170, Rishi at 190 and Samantha at 240 words per minute. Include the three numbered FluidAudio SlidingWindow WAV fixtures and WhisperKit’s JFK test clip. Convert all 16 to AAC with `afconvert -f m4af -d aac@44100`.
- Use isolated defaults and local model copies. In one process, prepare Parakeet, Balanced, then Accurate, warming each with `0-Karen` before three passes in filename order. Time only `TranscriptionEngine.transcribe(audioFileURL:)`. Take each clip’s median, then the median of those 16 values. Fixed order and model caching limit precision.
- Score the first pass on the 12 synthetic clips only. Count word insertions, deletions and substitutions after lowercasing and splitting on non-alphanumeric characters. Report both raw and built-in dictionary results. The four other clips contribute latency only. Blank scores mean unscored.

| Model | Median warm time | Raw errors / 168 words | After dictionary | Exact sentences |
| --- | ---: | ---: | ---: | ---: |
| Parakeet | 51.7 ms | 1 | 1 | 11/12 |
| WhisperKit Balanced | 94.4 ms | 12 | 12 | 6/12 |
| WhisperKit Accurate | 845.6 ms | 1 | 1 | 11/12 |

Parakeet saved about 794 ms at the median versus Accurate and won 15 of 16 clips. Balanced won the 16.9-second diff explanation at 170 ms versus 203 ms for Parakeet. Both recognized GitHub and Kubernetes across all three voices. Their single errors occurred on different voices saying “bug”. Parakeet heard “butt” for Samantha and Accurate heard “bud” for Rishi. Balanced struggled with pull requests and Kubernetes. Repeats produced identical raw text for each model and clip.

Try Parakeet first for responsive English dictation. Four distinct scripted sentences cannot establish equivalent accuracy on spontaneous speech. Keep Accurate available and compare on representative microphone recordings before changing the default. These timings exclude preparation, cleanup and insertion.
