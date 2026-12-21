# Engine comparison history

## 2026-12-21 · Apple M4

[Recorded timings](2026-12-21-9038ee2.csv) from `9038ee2` · [Exploratory timings](2026-12-21-pilot.csv) · [Reproduction steps](../README.md)

macOS 27.0.1, AC power, Low Power Mode off. The six candidates ran serially in release builds. Each had one discarded warmup, then three repetitions of each clip. The pilot used separate invocations during setup, with some unrelated compilation. The recorded run used the complete comparison script after builds finished. Both used the same synthetic WAV files. Compare revisions using the recorded run.

| Implementation | Model and configuration |
| --- | --- |
| WhisperKit 1.0.0 | Accurate (large-v3-v20240930_626MB) and Balanced (base), each with default options or timestamp prediction disabled |
| whisper.cpp v1.9.6 | Multilingual Base with Metal, greedy sampling and no prior context |
| FluidAudio 0.18.8 | Parakeet TDT 0.6B v3 Core ML with the INT8 v2 encoder |

Accurate was already installed. Balanced used a separate temporary cache with Core ML revision `0f63a7800b00dd0226abd051b906c246e1907482` and tokenizer revision `e37978b90ca9030d5170a5c07aadb050351a65bb`. Parakeet used the revision pinned in the runner. Its pilot used a source archive and the recorded run used a shallow SwiftPM checkout of the same tag.

### File-to-text latency

Medians in milliseconds. The short Samantha and Rishi clips use the same sentence. The last column counts nonempty raw results for three seconds of digital silence. High-water RSS is rounded to MiB and includes the host.

| Candidate | Short | Rishi | Developer | Numbers | Long (36.2 s) | Peak RSS | Silence outputs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Accurate | 892.1 | 905.2 | 974.8 | 1003.1 | 3049.4 | 140 | 3/3 |
| Accurate without timestamps | 1036.3 | 1070.2 | 1150.6 | 1157.0 | 3543.0 | 149 | 3/3 |
| Balanced | 91.0 | 86.9 | 103.1 | 114.5 | 577.3 | 119 | 3/3 |
| Balanced without timestamps | 84.0 | 84.7 | 105.9 | 106.7 | 541.7 | 119 | 3/3 |
| whisper.cpp Base | 171.5 | 183.9 | 199.7 | 184.5 | 879.2 | 366 | 3/3 |
| Parakeet | 77.0 | 75.1 | 82.1 | 93.4 | 301.8 | 110 | 0/3 |

### Recognition and silence

Each candidate saw 183 reference words repeated three times. Accurate without timestamps missed four words near the 30-second boundary in each pass (12 edits / 549 words, 2.19%). All other candidates scored zero normalized edits in this small set. Punctuation, capitalization and the three expected numeric forms are normalized. These clean synthesized sentences cannot establish accuracy on conversational speech, mixed languages or real accents.

In the pilot, raw Accurate returned “Thank you.” on silence. Balanced and whisper.cpp returned a blank-audio marker. Disabling timestamps produced “you” from both WhisperKit tiers. Parakeet returned empty text. The separate digital silence fix guards the app before inference. These measurements deliberately bypass it.

### Limits

Parakeet's peak RSS varied from 629 MiB during the pilot to 110 MiB in the recorded run. Model compilation, cache state and different hosts make these figures unsuitable for choosing a winner on memory. Energy consumption, microphone startup, insertion, noisy rooms and 10–15 minute dictations remain untested. The historical 4.47-second AAC benchmark uses a different input format and measures the app's transcription engine, so use the WAV Accurate row above for speed comparisons.

### Reverse-order check and decision

The [reverse-order run](2026-12-21-9038ee2-reverse.csv) used the same binaries and matching audio hashes, starting with Parakeet and ending with Balanced defaults. Parakeet again had the lowest short and long medians (88.2 ms and 287.0 ms). Balanced defaults took 115.9 ms and 859.4 ms. Accurate took 1153.1 ms and 4139.5 ms. The normalized edit counts and silence outcomes repeated. The timing spread makes the small differences between Balanced variants less compelling.

Keep the current shipping settings. Prioritize default Balanced and Parakeet for an opt-in comparison on conversational dictation with pauses, noise and mixed-language phrases. Balanced already ships and clears the 300 ms short-file target. Parakeet warrants further testing for longer passages. Verify end-to-end latency and energy on a real Mac before changing the default.
