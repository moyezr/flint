# Parakeet comparison

This standalone Swift 6.2 package targets Apple Silicon on macOS 14+. It does not add dependencies to Flint. Run from this directory.

```sh
swift build -c release
.build/release/ParakeetBench --prepare
FLINT_FIXTURES=/absolute/path/to/synthetic/fixtures .build/release/ParakeetBench
```

Preparation downloads the [Parakeet TDT 0.6B v3 Core ML model](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/tree/7dd20fe6b1797d35f5e3307e8b1732d9a178edfe) under `.build/parakeet-tdt-0.6b-v3` (about 613 MiB). The benchmark uses FluidAudio 0.18.8 with the per-channel INT8 encoder (`.int8V2`) and disables model networking during timed runs. Removing the package's `.build` directory clears the local benchmark models and compiled package.

Use only generated fixtures. The runner emits raw recognition text so the comparison script can score it. It loads the models, warms up on `short.wav`, then transcribes all `.wav` files in filename order three times, resetting the decoder for each clip. Timings include reading the file and decoding speech. RSS is the process high-water mark in bytes, including model loading and earlier trials.
