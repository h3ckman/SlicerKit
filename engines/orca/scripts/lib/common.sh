#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Shared settings for SlicerKit's engine build. Every step sources this file.
# Adapted from PalmSlice's scripts/common.sh by Adam Dickin
# (https://github.com/adickin/PalmSlice, commit 8090dbd, AGPL-3.0). Modified for
# SlicerKit on 2026-12-09: paths relative to this repo, one sysroot per slice under
# SK_DEPS_ROOT, versions read from engine.lock.json. Licensed AGPL-3.0.
# 2026-12-09 (later): moved to the SlicerKitOrca repo; engine-scoped deps root;
# lock schema 2 (upstream/binary keys).

set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
    echo "SlicerKit's engine build needs macOS with Xcode." >&2
    exit 1
fi

# ── Paths ────────────────────────────────────────────────────────────────────
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"   # engines/orca
SK_REPO_ROOT="$(cd "$PROJECT_ROOT/../.." && pwd)"                     # the SlicerKit repo (abi/ lives here)
export SK_REPO_ROOT
export PROJECT_ROOT
export SK_LOCK="$PROJECT_ROOT/engine.lock.json"

# ── engine.lock.json ─────────────────────────────────────────────────────────
# lock_value a.b.c → the value at that path, or "" when missing or null.
lock_value() {
    python3 -I - "$SK_LOCK" "$1" <<'PY'
import json, sys
value = json.load(open(sys.argv[1]))
for key in sys.argv[2].split("."):
    value = value.get(key) if isinstance(value, dict) else None
print("" if value is None else value)
PY
}
# dep_version name → the pinned version of a dependency; fails if it isn't pinned.
dep_version() {
    local v
    v="$(lock_value "deps.$1")"
    if [ -z "$v" ]; then
        echo "engine.lock.json pins no version for deps.$1" >&2
        exit 1
    fi
    echo "$v"
}

SK_ENGINE_ID="$(lock_value engine.id)"
export SK_ENGINE_ID
# Dependencies and sources take several GB, so they live outside the repo, one tree
# per engine (engines may pin different versions of the same library).
# CI points SK_DEPS_ROOT at the runner's work area.
export SK_DEPS_ROOT="${SK_DEPS_ROOT:-$HOME/Development/SlicerKit-deps/$SK_ENGINE_ID}"
export IOS_SOURCES="$SK_DEPS_ROOT/sources"
export IOS_TOOLCHAIN="$SK_DEPS_ROOT/toolchain/ios.toolchain.cmake"

ORCA_TAG="${ORCA_TAG:-$(lock_value upstream.tag)}"
export ORCA_TAG
ORCA_REPO_URL="https://github.com/$(lock_value upstream.repo).git"
export ORCA_REPO_URL
export ORCA_SRC="$IOS_SOURCES/OrcaSlicer-$ORCA_TAG"
export ORCA_PATCHES="$PROJECT_ROOT/patches/$ORCA_TAG"
IOS_CMAKE_VERSION="$(lock_value toolchain.ios_cmake)"
export IOS_CMAKE_VERSION

# ── Slice ────────────────────────────────────────────────────────────────────
# SK_SLICE picks the platform: ios (device), ios-simulator, or macos (planned).
# PLATFORM, the ios-cmake name, is still accepted.
SK_SLICE="${SK_SLICE:-}"
if [ -z "$SK_SLICE" ]; then
    case "${PLATFORM:-SIMULATORARM64}" in
        OS64)           SK_SLICE=ios ;;
        SIMULATORARM64) SK_SLICE=ios-simulator ;;
        MAC_ARM64)      SK_SLICE=macos ;;
        *) echo "Unknown PLATFORM=${PLATFORM}" >&2; exit 1 ;;
    esac
fi
case "$SK_SLICE" in
    ios)
        PLATFORM=OS64; IOS_SDK=iphoneos
        DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-$(lock_value toolchain.deployment_target.ios)}"
        IOS_TARGET_TRIPLE="arm64-apple-ios${DEPLOYMENT_TARGET}" ;;
    ios-simulator)
        PLATFORM=SIMULATORARM64; IOS_SDK=iphonesimulator
        DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-$(lock_value toolchain.deployment_target.ios)}"
        IOS_TARGET_TRIPLE="arm64-apple-ios${DEPLOYMENT_TARGET}-simulator" ;;
    macos)
        PLATFORM=MAC_ARM64; IOS_SDK=macosx
        DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-$(lock_value toolchain.deployment_target.macos)}"
        IOS_TARGET_TRIPLE="arm64-apple-macos${DEPLOYMENT_TARGET}" ;;
    *) echo "Unknown SK_SLICE=$SK_SLICE (use ios, ios-simulator or macos)" >&2; exit 1 ;;
esac
export SK_SLICE PLATFORM IOS_SDK DEPLOYMENT_TARGET IOS_TARGET_TRIPLE
export BUILD_SUFFIX="$SK_SLICE"
export IOS_SYSROOT="$SK_DEPS_ROOT/sysroot-$SK_SLICE"   # shared deps (Boost, TBB, CGAL, GMP, ...)
export ORCA_PREFIX="$IOS_SYSROOT/orca-$ORCA_TAG"       # libslic3r + deps only it needs, per tag
export SK_OUT="$PROJECT_ROOT/build/slices/$SK_SLICE"   # merged libOrcaEngineCore.a for this slice
NCPU=$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN)
export NCPU

CMAKE_COMMON=(
  -G Ninja
  -DCMAKE_TOOLCHAIN_FILE="$IOS_TOOLCHAIN"
  -DPLATFORM="$PLATFORM"
  -DDEPLOYMENT_TARGET="$DEPLOYMENT_TARGET"
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="$IOS_SYSROOT"
  -DBUILD_SHARED_LIBS=OFF
)
export CMAKE_COMMON

# ── Logging ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log_step()  { echo -e "\n${BLUE}══▶${NC} [$SK_SLICE] $*"; }
log_ok()    { echo -e "${GREEN}  ✓${NC} $*"; }
log_warn()  { echo -e "${YELLOW}  ⚠${NC} $*"; }
log_error() { echo -e "${RED}  ✗${NC} $*"; }

# ── Guards ───────────────────────────────────────────────────────────────────
require_toolchain() {
    if [ ! -f "$IOS_TOOLCHAIN" ]; then
        log_error "Toolchain not found. Run step 1 (01_toolchain.sh) first."
        exit 1
    fi
}

require_sysroot() {
    mkdir -p "$IOS_SYSROOT" "$IOS_SOURCES"
}

# Delete a CMake build dir whose cached SDK no longer exists (e.g. after an
# Xcode update). A stale cache makes clang silently target Mac Catalyst.
reset_stale_cmake_build() {
    local build_dir="$1"
    local cache="$build_dir/CMakeCache.txt"
    [ -f "$cache" ] || return 0
    local sdk
    sdk=$(sed -n 's/^CMAKE_OSX_SYSROOT_INT:INTERNAL=//p' "$cache")
    if [ -n "$sdk" ] && [ ! -d "$sdk" ]; then
        log_warn "Cached SDK $sdk is gone — wiping $build_dir"
        rm -rf "$build_dir"
    fi
}

# Skip a step whose output (the sentinel file) already exists.
already_done() {
    local sentinel="$1"
    if [ -f "$sentinel" ]; then
        log_ok "Already built — skipping. (delete $sentinel to rebuild)"
        return 0
    fi
    return 1
}
