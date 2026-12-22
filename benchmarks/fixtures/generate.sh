#!/bin/bash
set -euo pipefail

if [[ $# != 1 || -z "$1" ]]; then
    echo "Usage: $0 EMPTY_OUTPUT_DIRECTORY" >&2
    exit 2
fi
mkdir -p "$1"
if [[ -n "$(ls -A "$1")" ]]; then
    echo "Choose an empty directory so all candidates use the same fresh fixtures." >&2
    exit 1
fi
output=$(cd "$1" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

speak() {
    local id=$1 voice=$2 text=$3
    printf '%s\n' "$text" > "$scratch/$id.txt"
    say -v "$voice" -r 180 -o "$scratch/$id.aiff" "$text"
    afconvert -f WAVE -d LEI16@16000 -c 1 "$scratch/$id.aiff" "$scratch/$id.wav"
}

short="Please send me the updated project timeline before our meeting on Friday morning."
speak short Samantha "$short"
speak indian Rishi "$short"
speak developer Samantha "Open the GitHub issue and check the TypeScript client before we deploy the Docker image to Kubernetes."
speak numbers Samantha "We shipped forty two orders on Monday and another seventeen on Tuesday. We have twenty five left in the warehouse."
speak long Samantha "When we planned the new library, the first thing we did was ask our neighbors how they would use it. Some wanted quiet desks near the windows where they could study before work. Others wanted a space for children to read together after school. We drew several floor plans and tested them with paper models. After a week of discussion, the team moved the reading room upstairs and added a small garden by the entrance. Now we need to review the cost of the furniture, confirm the delivery schedule, and share the revised plan with the building committee before the next public meeting. Please send the final drawings to the project manager by Friday so everyone has time to prepare."

python3 - "$scratch" <<'PY'
from pathlib import Path
import sys
import wave

folder = Path(sys.argv[1])
(folder / "silence.txt").write_text("")
with wave.open(str(folder / "silence.wav"), "wb") as audio:
    audio.setparams((1, 2, 16000, 0, "NONE", ""))
    audio.writeframes(bytes(3 * 16000 * 2))

for path in sorted(folder.glob("*.wav")):
    with wave.open(str(path), "rb") as audio:
        if audio.getparams()[:3] != (1, 2, 16000):
            sys.exit(f"Expected 16 kHz mono PCM16 in {path.name}")
        frames = audio.getnframes()
        data = audio.readframes(frames)
        if not frames or len(data) != 2 * frames or any(data) != (path.stem != "silence"):
            sys.exit(f"Invalid audio in {path.name}")
        if path.stem == "long" and frames <= 30 * 16000:
            sys.exit("Long fixture must cross the 30 second boundary")
PY
mv "$scratch"/*.wav "$scratch"/*.txt "$output/"
