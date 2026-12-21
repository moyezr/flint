# Local transcription benchmark

Prepare a model in Flint on an Apple Silicon Mac with Xcode installed. Quit other inference workloads, then run from `app/` with a consistent power mode.

```sh
Scripts/benchmark-transcription.sh             # Accurate
Scripts/benchmark-transcription.sh balanced    # or fast, if already prepared
```

The script generates one sentence with the local Samantha voice at 180 words per minute, converts it to 44.1 kHz AAC, and deletes the temporary audio on exit. It runs only the release benchmark test, with isolated settings and the selected tier's existing model and tokenizer files in Flint's default cache. A missing model or tokenizer fails the run. WhisperKit can try to fetch a replacement for a corrupt tokenizer, so disconnect from the network for strictly offline comparisons.

Compare the lines starting with `Flint benchmark` across commits on the same Mac and macOS version.

- `dictionary_sentences` measures the median of 101 built-in vocabulary passes over one or 100 synthetic sentences, with no personal vocabulary. Each pass checks the exact output.
- `preparation` times the first model preparation in a fresh test process. Core ML may reuse compiled assets across processes. Keep first-install timings separate.
- Run 0 times the first transcription after preparation. Runs 1–9 provide the warm median and maximum. Times include loading and converting the audio file through Flint's transcription engine. They exclude shortcut handling, capture, dictionary, cleanup, and insertion.
- `matches` counts outputs matching the reference word for word, ignoring case and punctuation. Mismatches are reported for comparison and do not fail the test. Repeating one synthetic sentence checks consistency. Assess recognition quality separately with representative speech.

Record the commit, Mac chip, OS version, model, power mode, audio duration, preparation time, first transcription, warm median and maximum, and match count. Repeat several times before interpreting small differences.
