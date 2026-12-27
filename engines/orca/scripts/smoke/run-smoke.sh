#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build SKOrcaSmoke.app (build-smoke.sh) and run it on a simulator made for this run and deleted
# afterwards. Prints the app's output, and fails unless the app says that every check passed: on
# a failed check, on a crash, and when no result comes.
#
#   scripts/smoke/run-smoke.sh                # the first slice uses every core
#   scripts/smoke/run-smoke.sh --threads 2    # the first slice is limited to 2 threads
#
# The first slice of a process is where Orca sets up its worker threads. A limit below the
# number of cores can hang it there (h3ckman/SlicerKit#142), and a slice before it in the same
# process hides that, so each run is a process of its own. Needs Xcode and jq.
set -euo pipefail
SMOKE="$(cd "$(dirname "$0")" && pwd)"
ENGINE="$(cd "$SMOKE/../.." && pwd)"
APP_ID=io.github.h3ckman.slicerkit.orcasmoke
LIMIT=120   # seconds; the app ends itself after 60
ARGS=(-exitWhenDone YES)
while [ $# -gt 0 ]; do
    case "$1" in
        --threads) ARGS+=(-firstSliceThreads "${2:?--threads needs a number}"); shift 2 ;;
        *) echo "usage: run-smoke.sh [--threads <n>]" >&2; exit 2 ;;
    esac
done

"$SMOKE/build-smoke.sh" ios-simulator

TYPE=$(xcrun simctl list devices available -j \
    | jq -r '[.devices[][] | select(.name | startswith("iPhone"))][0].deviceTypeIdentifier')
SIM=$(xcrun simctl create SKOrcaSmoke "$TYPE")
OUTPUT="$(mktemp -t orca-smoke)"
cleanup() {
    xcrun simctl shutdown "$SIM" >/dev/null 2>&1 || true
    xcrun simctl delete "$SIM"
    rm -f "$OUTPUT"
}
trap cleanup EXIT
xcrun simctl bootstatus "$SIM" -b >/dev/null
xcrun simctl install "$SIM" "$ENGINE/build/smoke/ios-simulator/SKOrcaSmoke.app"

# --console waits until the app ends. simctl doesn't pass on how it ended, so the app's own last
# line decides.
xcrun simctl launch --console "$SIM" "$APP_ID" "${ARGS[@]}" > "$OUTPUT" 2>&1 &
LAUNCH=$!
( sleep "$LIMIT" && kill "$LAUNCH" ) >/dev/null 2>&1 &
TIMER=$!
wait "$LAUNCH" || true
pkill -P "$TIMER" || true   # its sleep, which would outlive the timer
wait "$TIMER" 2>/dev/null || true
cat "$OUTPUT"
if grep -q '^ALL PASSED' "$OUTPUT" && ! grep -q '^ *FAIL' "$OUTPUT"; then
    echo "smoke: passed"
else
    echo "smoke: FAILED (a failed check, a crash, or no result)" >&2
    exit 1
fi
