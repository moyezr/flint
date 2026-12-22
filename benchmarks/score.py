"""Score a complete synthetic run without copying transcript text to the CSV."""
import csv
import hashlib
import json
import math
from pathlib import Path
import re
from statistics import median
import sys
import wave

CLIPS = ("developer", "indian", "long", "numbers", "short", "silence")
DIGITS = {"42": "forty two", "17": "seventeen", "25": "twenty five"}


def words(text):
    tokens = re.findall(r"\w+", text.casefold())
    return " ".join(DIGITS.get(token, token) for token in tokens).split()


def edits(reference, actual):
    previous = list(range(len(actual) + 1))
    for i, expected in enumerate(reference, 1):
        row = [i]
        for j, token in enumerate(actual, 1):
            row.append(min(row[-1] + 1, previous[j] + 1, previous[j - 1] + (token != expected)))
        previous = row
    return previous[-1]


def parse(log):
    samples = {}
    for line in log.splitlines():
        if not line.startswith("FLINT_RESULT "):
            continue
        sample = json.loads(line.split(" ", 1)[1])
        key = sample["id"], sample["run"]
        if key in samples or not 0 < sample["ms"] < math.inf or not 0 < sample["rss"] < math.inf:
            raise ValueError(f"Invalid or duplicate sample {key}")
        samples[key] = sample
    if samples.keys() != {(clip, n) for clip in CLIPS for n in range(1, 4)}:
        raise ValueError("Expected three trials of each of the six fixtures")
    return samples


def score(root, logs):
    candidates = [(path.stem, parse(path.read_text())) for path in logs]
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["engine", "clip", "wav_sha256", "audio_s", "median_ms", "ms1", "ms2", "ms3",
                     "peak_rss_bytes", "reference_words", "edits1", "edits2", "edits3", "nonempty"])
    for clip in CLIPS:
        wav = root / (clip + ".wav")
        with wave.open(str(wav)) as audio:
            duration = audio.getnframes() / audio.getframerate()
        digest = hashlib.sha256(wav.read_bytes()).hexdigest()
        reference = words((root / (clip + ".txt")).read_text())
        for name, samples in candidates:
            trials = [samples[clip, n] for n in range(1, 4)]
            times = [round(item["ms"], 3) for item in trials]
            errors = [edits(reference, words(item["text"])) for item in trials]
            peak = max(item["rss"] for item in samples.values())
            writer.writerow([name, clip, digest, duration, median(times), *times, peak, len(reference),
                             *errors, sum(bool(item["text"].strip()) for item in trials)])


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("Usage: python3 score.py FIXTURES ENGINE.log [ENGINE.log ...]")
    score(Path(sys.argv[1]), [Path(arg) for arg in sys.argv[2:]])
