#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Checks the engine's golden cases on this Mac, or records them (Tests/Golden/README.md).
#
#   baselines.sh [--record] [--desktop <folder of desktop-slice.py's files>]
#
# --record writes the engine's results into Tests/Golden/cases.json, --desktop what the desktop
# app's files measure into Tests/Golden/desktop/. Review the diff, and commit it with the change
# that moved it. Needs the engine: scripts/build-engine.sh, or the one engine.lock.json names.
set -euo pipefail
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
record=0
desktop=""
while [ $# -gt 0 ]; do
    case "$1" in
        --record) record=1 ;;
        --desktop) desktop="$(cd "$2" && pwd)"; shift ;;
        *) echo "usage: baselines.sh [--record] [--desktop <folder>]" >&2; exit 2 ;;
    esac
    shift
done
SLICERKIT_BASELINES_RECORD=$record SLICERKIT_GOLDEN_DIR="$desktop" \
    swift test --package-path "$root" --quiet --filter PrusaGoldenTests
git -C "$root" --no-pager diff --stat -- engines/prusa/Tests/Golden
