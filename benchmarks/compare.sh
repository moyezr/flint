#!/bin/bash
# Run prepared candidates serially. Keep synthetic transcripts in temporary files only.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export FLINT_FIXTURES="$scratch/fixtures"
benchmarks/fixtures/generate.sh "$FLINT_FIXTURES"
models="$HOME/Library/Application Support/Flint/Models"
(
    cd app
    unset FLINT_FIXTURES
    swift test -c release --filter WhisperDecodingBenchmarkTests >&2
)
for tier in balanced accurate; do
    export FLINT_TIER="$tier"
    if [[ "$tier" == balanced ]]; then
        export FLINT_MODELS="${BALANCED_MODELS:-$models}"
    else
        export FLINT_MODELS="$models"
    fi
    for variant in default optimized; do
        echo "WhisperKit $tier $variant" >&2
        export FLINT_VARIANT="$variant"
        (cd app && swift test -c release --skip-build --filter WhisperDecodingBenchmarkTests) \
            > "$scratch/$tier-$variant.log" || { tail -20 "$scratch/$tier-$variant.log" >&2; exit 1; }
    done
done
if [[ -n "${WHISPER_CPP:-}" ]]; then
    "$WHISPER_CPP" "${GGML_BASE:?Set GGML_BASE to ggml-base.bin}" > "$scratch/whisper-cpp.log"
fi
if [[ -n "${PARAKEET_BIN:-}" ]]; then
    (cd benchmarks/parakeet && "$PARAKEET_BIN") > "$scratch/parakeet.log"
fi
python3 benchmarks/score.py "$FLINT_FIXTURES" "$scratch"/*.log
