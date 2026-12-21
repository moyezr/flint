# Local transcription benchmark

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
