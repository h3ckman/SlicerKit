#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build SlicerKitOrca's engine, OrcaEngineCore, from the OrcaSlicer fork in engine.lock.json.
#
#   scripts/build-engine.sh                          # both slices + the XCFramework
#   scripts/build-engine.sh --slice ios-simulator    # one slice
#   scripts/build-engine.sh --source <fork checkout> # use an existing checkout
#   scripts/build-engine.sh --skip-deps              # dependencies already built (CI cache)
#
# Per slice: the fork's build_release_ios.sh builds Orca's dependencies, then CMake builds
# shim/CMakeLists.txt, which includes Orca's build and links libslic3r into
# OrcaEngineCore.framework, with the bundled profiles from the same checkout inside
# (scripts/export-profiles.sh). Then the frameworks become build/OrcaEngineCore.xcframework
# (scripts/package-xcframework.sh). Needs Xcode, CMake, Ninja, and autoconf,
# automake and libtool (brew install cmake ninja autoconf automake libtool).
set -euo pipefail
ENGINE="$(cd "$(dirname "$0")/.." && pwd)"   # engines/orca
LOCK="$ENGINE/engine.lock.json"
lock() { plutil -extract "$1" raw -o - "$LOCK"; }

SLICES=(ios ios-simulator)
SOURCE=""
SKIP_DEPS=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --slice)
            case "${2:-}" in
                ios|ios-simulator) SLICES=("$2") ;;
                *) echo "Unknown slice '${2:-}' (ios or ios-simulator)" >&2; exit 1 ;;
            esac
            shift 2 ;;
        --source) SOURCE="$2"; shift 2 ;;
        --skip-deps) SKIP_DEPS=1; shift ;;
        -h|--help) sed -n '3,15p' "$0"; exit 0 ;;
        *) echo "Unknown argument: $1 (try --help)" >&2; exit 1 ;;
    esac
done

TAG="$(lock upstream.tag)"
FORK_REPO="$(lock fork.repo)"
FORK_BRANCH="$(lock fork.branch)"
FORK_COMMIT="$(lock fork.commit)"
IOS_TARGET="$(lock toolchain.deployment_target.ios)"
# Dependencies and Orca's sources take several GB, so they live outside the repo. CI points
# SK_DEPS_ROOT at the runner's work area.
SK_DEPS_ROOT="${SK_DEPS_ROOT:-$HOME/Development/SlicerKit-deps/orcaslicer}"

# The fork, at the locked commit unless a checkout is given.
if [ -z "$SOURCE" ]; then
    SOURCE="$SK_DEPS_ROOT/sources/OrcaSlicer-fork"
    if [ ! -d "$SOURCE/.git" ]; then
        git clone --filter=blob:none --branch "$FORK_BRANCH" "https://github.com/$FORK_REPO.git" "$SOURCE"
    fi
    git -C "$SOURCE" fetch --quiet origin "$FORK_BRANCH"
    git -C "$SOURCE" -c advice.detachedHead=false checkout --quiet "$FORK_COMMIT"
fi
SOURCE="$(cd "$SOURCE" && pwd)"
if [ "$(git -C "$SOURCE" rev-parse HEAD)" != "$FORK_COMMIT" ] || [ -n "$(git -C "$SOURCE" status --porcelain)" ]; then
    echo "warning: $SOURCE isn't the locked commit ${FORK_COMMIT:0:10} (or has local changes); this build won't match engine.lock.json." >&2
fi

# Flags in the environment are for the Mac (Homebrew often sets LDFLAGS and CPPFLAGS).
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS
START=$SECONDS
bash "$ENGINE/scripts/export-profiles.sh" "$SOURCE"

for slice in "${SLICES[@]}"; do
    case "$slice" in
        ios)           platform=device;    sysroot=iphoneos ;;
        ios-simulator) platform=simulator; sysroot=iphonesimulator ;;
    esac
    prefix="$SK_DEPS_ROOT/fork-$TAG/$platform/deps/OrcaSlicer_dep/usr/local"
    build="$ENGINE/build/$slice"

    if [ "$SKIP_DEPS" -eq 0 ]; then
        echo "── $slice: Orca's dependencies (the fork's build_release_ios.sh)"
        "$SOURCE/build_release_ios.sh" -d -p "$platform" -t "$IOS_TARGET" -o "$SK_DEPS_ROOT/fork-$TAG"
    fi
    [ -d "$prefix" ] || { echo "No dependencies in $prefix." >&2; exit 1; }

    echo "── $slice: OrcaEngineCore.framework"
    cmake -S "$ENGINE/shim" -B "$build" -G Ninja \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_SYSROOT="$sysroot" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_TARGET" \
        -DCMAKE_BUILD_TYPE=Release \
        -DORCA_SOURCE="$SOURCE" \
        -DSK_RESOURCES_DIR="$ENGINE/build/OrcaResources" \
        -DCMAKE_PREFIX_PATH="$prefix" \
        -DCMAKE_FIND_ROOT_PATH="$prefix" \
        -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH \
        -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
        -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local"
    cmake --build "$build" --target OrcaEngineCore
done

if [ ${#SLICES[@]} -gt 1 ]; then
    bash "$ENGINE/scripts/package-xcframework.sh"
fi
echo "Done in $(( (SECONDS - START) / 60 )) min."
