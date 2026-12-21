#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Only label a run with a commit when the native source and benchmark match it.
check_source() {
    if [[ -n "$(git status --porcelain -- Sources Tests Scripts Package.swift Package.resolved)" ]]; then
        echo "Commit native source and benchmark changes before recording." >&2
        exit 1
    fi
}

check_source
revision=$(git rev-parse HEAD)
log=$(mktemp)
trap 'rm -f "$log"' EXIT
supply=$(pmset -g batt | awk -F"'" 'NR == 1 {print $2}')
low_power=$(pmset -g | awk '$1 == "lowpowermode" { print $2 }')
Scripts/benchmark-transcription.sh "$@" | tee "$log"
check_source
[[ "$revision" == "$(git rev-parse HEAD)" ]] || exit 1

metadata="$(date -u +%FT%TZ),$revision,$(sysctl -n machdep.cpu.brand_string),$(sw_vers -productVersion),$supply,${low_power:-unknown}"
awk -v metadata="$metadata" -f Scripts/benchmark-row.awk "$log" >> benchmark-history.csv
echo "Recorded release benchmark in app/benchmark-history.csv"
