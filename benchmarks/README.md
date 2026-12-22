# Local speech engine comparison

These runners are opt-in. Only WhisperKit ships in Flint. The comparison calls the raw engines directly, bypassing Flint's silence guard, dictionary, cleanup and insertion. See the [app benchmark](../app/TRANSCRIPTION_BENCHMARK.md) for the separate AAC workflow.

## Run on Apple Silicon

Use a Mac with Xcode, Python 3 and the Samantha and Rishi system voices. Prepare Accurate and Balanced in Flint first. The harness reads cached models without changing the active tier. Set `BALANCED_MODELS` to a separate cache root with the same layout if using a standalone Balanced download. Close other inference workloads and keep power settings fixed.

From the repository root, choose a fresh result filename for each revision.

```sh
python3 -B -m unittest discover -s benchmarks
benchmarks/compare.sh > "/tmp/flint-$(git rev-parse --short HEAD).csv"
```

To include Parakeet, [prepare its separate package](parakeet/README.md) and export `PARAKEET_BIN="$PWD/benchmarks/parakeet/.build/release/ParakeetBench"` from the repository root. To include whisper.cpp, follow the steps below and export both paths. Run the same comparison command after setting the variables. The script generates the same clips for every engine, runs one process at a time and deletes its temporary audio and raw logs on exit. Use only synthetic inputs. The CSV contains measurements and audio hashes. Keep model weights, private recordings, transcripts and compiler output out of Git.

### Optional whisper.cpp setup

With CMake and Git available, run from the repository root. This downloads a separate multilingual Base model. Retain the temporary directory while comparing engines.

```sh
d=$(mktemp -d)
git clone --depth 1 --branch v1.9.6 https://github.com/ggml-org/whisper.cpp.git "$d/cpp"
cmake -S "$d/cpp" -B "$d/build" -DCMAKE_BUILD_TYPE=Release -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF
cmake --build "$d/build" -j4
swiftc -O -I "$d/cpp/ggml/include" -import-objc-header "$d/cpp/include/whisper.h" benchmarks/WhisperCpp.swift -L "$d/build/bin" -lwhisper -Xlinker -rpath -Xlinker "$d/build/bin" -o "$d/whisper-cpp"
export WHISPER_CPP="$d/whisper-cpp" GGML_BASE="$d/ggml-base.bin"
curl -fL https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin -o "$GGML_BASE"
echo "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe  $GGML_BASE" | shasum -a 256 -c -
```

## Interpret the CSV

- Each runner loads one model, discards a short warmup, then transcribes six mono 16 kHz PCM16 WAVs in sorted order for three rounds. Timings start before reading each file and end at raw text. They exclude preparation, recording and delivery.
- WhisperKit runs default settings and a variant labeled `optimized` that disables timestamp prediction. The name denotes an experiment. The standalone whisper.cpp runner uses greedy decoding with no retained text context. Parakeet resets decoder state per clip.
- Edits are word-level insertions, deletions and substitutions after case folding, punctuation splitting and expansion of the three expected digit forms. Sum edits across speech trials and divide by three times the reference word total for aggregate word error rate. Evaluate silence separately via the count of nonempty responses. A nonempty marker counts as output.
- Peak RSS is the process high-water mark in bytes across all clips, repeated on each row. The XCTest and standalone hosts differ. RSS excludes some accelerator allocations and cannot establish app memory or energy savings.
- Check WAV hashes before comparing revisions. Record the commit, chip, OS, power mode, model identifiers and deviations alongside each CSV. Synthetic voices and one passage over 30 seconds cannot establish human accent accuracy or long-session reliability.
