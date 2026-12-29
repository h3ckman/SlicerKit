#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build and run the shim's own tests on this Mac (shim/tests/shim_tests.cpp), one process per case.
#
#   scripts/test-shim.sh                      # as the engine is built
#   scripts/test-shim.sh --sanitize address   # with the address sanitizer, or: thread
#   scripts/test-shim.sh --case <name>        # one case
#
# A sanitizer sees the shim and what it gives the core. The core itself is prebuilt without one, so
# three kinds of report would be false alarms, and stay off:
# - address: a list that the core made longer looks too short (container overflow);
# - thread: what TBB hands from thread to thread looks like a race. So it runs only the cases where
#   no TBB thread takes part, side-by-side and reports-while-writing, unless --case names another;
# - thread: oneTBB's own list of thread limits, whose lock the sanitizer can't see (shim_tests.cpp).
# Needs the Mac's PrusaCore package, which scripts/build-engine.sh --slice macos unpacks.
set -euo pipefail
ENGINE="$(cd "$(dirname "$0")/.." && pwd)"
CORE="$ENGINE/build/prusa-core/macos"
SANITIZE=""
CASE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --sanitize) SANITIZE="$2"; shift 2 ;;
        --case) CASE="^$2\$"; shift 2 ;;
        -h|--help) sed -n '3,15p' "$0"; exit 0 ;;
        *) echo "Unknown argument: $1 (try --help)" >&2; exit 1 ;;
    esac
done
[ -d "$CORE" ] || { echo "No $CORE: run scripts/build-engine.sh --slice macos first." >&2; exit 1; }

unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS
BUILD="$ENGINE/build/tests${SANITIZE:+-$SANITIZE}"
mkdir -p "$BUILD"
{
    cmake -S "$ENGINE/shim" -B "$BUILD" -G Ninja \
        -DSK_PRUSA_TESTS=ON -DSK_PRUSA_SANITIZE="$SANITIZE" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$(plutil -extract toolchain.deployment_target.macos raw -o - "$ENGINE/engine.lock.json")" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH="$CORE" \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local"
    cmake --build "$BUILD" --parallel 6
} > "$BUILD.log" 2>&1 || { tail -c 4000 "$BUILD.log" >&2; exit 1; }
[ -n "$CASE" ] || { [ "$SANITIZE" = thread ] && CASE='^(side-by-side|reports-while-writing)$' || CASE=.; }
export ASAN_OPTIONS=detect_container_overflow=0
ctest --test-dir "$BUILD" --output-on-failure --parallel 3 -R "$CASE"
