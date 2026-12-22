#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-accurate}" in
    fast|balanced|accurate|parakeet) export FLINT_BENCHMARK_TIER="${1:-accurate}" ;;
    *) echo "Usage: $0 [fast|balanced|accurate|parakeet]" >&2; exit 2 ;;
esac

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export FLINT_BENCHMARK_AUDIO="$scratch/sample.m4a"
export FLINT_BENCHMARK_REFERENCE="Please send me the updated project timeline before our meeting on Friday morning."
say -v Samantha -r 180 -o "$scratch/sample.aiff" "$FLINT_BENCHMARK_REFERENCE"
afconvert -f m4af -d aac@44100 "$scratch/sample.aiff" "$FLINT_BENCHMARK_AUDIO"

sysctl -n machdep.cpu.brand_string
sw_vers -productVersion
swift test -c release --filter TranscriptionBenchmarkTests
