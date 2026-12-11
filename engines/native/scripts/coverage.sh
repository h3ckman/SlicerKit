#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Measures line coverage with cargo-llvm-cov and enforces docs/native-engine.md › Testing:
# 100% of lines in the G-code writer and the guard, 95% of lines overall.
set -euo pipefail
cd "$(dirname "$0")/.."
cargo llvm-cov --workspace --fail-under-lines 95 --show-missing-lines | tee "${TMPDIR:-/tmp}/sk-native-coverage.txt"
missing="$(grep -E '/(sk-native/src/gcode\.rs|sk-gcode/src/check\.rs):' "${TMPDIR:-/tmp}/sk-native-coverage.txt" || true)"
if [[ -n "$missing" ]]; then
  echo "The G-code writer and the guard must be fully covered; missing lines:"
  echo "$missing"
  exit 1
fi
echo "coverage: passed"
