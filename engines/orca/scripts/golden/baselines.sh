#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Checks the Orca engine's results for the golden cases against the ones recorded in
# engines/orca/Tests/Golden/baselines.json, or re-records them (Tests/Golden/README.md).
#
#   baselines.sh [--record] [--report <folder>]
#
# Slices every case on the first available iPhone simulator with the engine Package.swift
# takes (engines/orca/build/OrcaEngineCore.xcframework when it exists, otherwise the binary
# engine.lock.json names). --record writes the results into baselines.json; review the diff and
# commit it with the change that moved them. --report keeps the measured file and the
# changes (baselines-diff.md) in <folder>. Needs Xcode and jq.
set -euo pipefail
record=0
report=""
while [ $# -gt 0 ]; do
    case "$1" in
        --record) record=1 ;;
        --report) report="$(mkdir -p "$2" && cd "$2" && pwd)"; shift ;;
        *) echo "usage: baselines.sh [--record] [--report <folder>]" >&2; exit 2 ;;
    esac
    shift
done
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
sim=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | startswith("iPhone"))][0].udid')
cd "$root"
TEST_RUNNER_SLICERKIT_BASELINES_RECORD=$record TEST_RUNNER_SLICERKIT_GOLDEN_REPORT="$report" \
    xcodebuild test -scheme SlicerKit-Package -destination "id=$sim" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    -only-testing:SlicerKitOrcaTests/OrcaBaselineTests -quiet
if [ "$record" = 1 ]; then
    git --no-pager diff --stat -- engines/orca/Tests/Golden/baselines.json
fi
