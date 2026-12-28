#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build SlicerKitPrusa's engine, PrusaEngineCore, on PrusaSlicer's core from the fork in
# engine.lock.json.
#
#   scripts/build-engine.sh                    # iPhone, simulator, Mac + the XCFramework
#   scripts/build-engine.sh --slice macos      # one slice (ios, ios-simulator or macos)
#   scripts/build-engine.sh --core <folder>    # PrusaCore packages of your own, one folder per slice
#   scripts/build-engine.sh --jobs 6           # compilers at once, over all slices (default 9)
#
# Per slice, the core (libslic3r, the profile reader and their dependencies, as the PrusaCore
# CMake package) comes from the fork's release named in engine.lock.json (fork.core), checked
# against its SHA-256. Then CMake builds shim/CMakeLists.txt into
# build/<slice>/PrusaEngineCore.framework, and scripts/package-xcframework.sh makes
# build/PrusaEngineCore.xcframework. The slices build side by side.
# Needs CMake and Ninja (Homebrew). To build the core itself, see PrusaCore's build_core.sh.
set -euo pipefail
ENGINE="$(cd "$(dirname "$0")/.." && pwd)"   # engines/prusa
BUILD="$ENGINE/build"                        # everything the build makes (git-ignored)
LOCK="$ENGINE/engine.lock.json"
lock() { plutil -extract "$1" raw -o - "$LOCK"; }

ALL=(ios ios-simulator macos)
SLICES=("${ALL[@]}")
CORE=""
JOBS=9
while [[ $# -gt 0 ]]; do
    case "$1" in
        --slice)
            case "${2:-}" in
                ios|ios-simulator|macos) SLICES=("$2") ;;
                *) echo "Unknown slice '${2:-}' (${ALL[*]})" >&2; exit 1 ;;
            esac
            shift 2 ;;
        --core) CORE="$(cd "$2" && pwd)"; shift 2 ;;
        --jobs) JOBS="$2"; shift 2 ;;
        -h|--help) sed -n '3,17p' "$0"; exit 0 ;;
        *) echo "Unknown argument: $1 (try --help)" >&2; exit 1 ;;
    esac
done

# The core from the fork's release: download, check, unpack once. Prints its folder.
core() {   # core <slice>
    if [ -n "$CORE" ]; then
        echo "$CORE/$1"
        return
    fi
    local url sha archive prefix
    url="$(lock "fork.core.$1.url")"
    sha="$(lock "fork.core.$1.sha256")"
    archive="$BUILD/prusa-core/$(basename "$url")"
    prefix="$BUILD/prusa-core/$1"
    if [ "$(cat "$prefix/.sha256" 2>/dev/null)" != "$sha" ]; then
        mkdir -p "$BUILD/prusa-core"
        if [ ! -f "$archive" ] || [ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" != "$sha" ]; then
            curl -fL --retry 3 -o "$archive" "$url"
        fi
        if [ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" != "$sha" ]; then
            echo "$archive doesn't match the SHA-256 in engine.lock.json." >&2
            return 1
        fi
        # Each step by itself: set -e doesn't reach into "$(core …)". The folder gets its name last,
        # so that a half-unpacked core is never taken for a whole one.
        rm -rf "$prefix" "$prefix.part" && mkdir -p "$prefix.part" || return 1
        tar -C "$prefix.part" -xJf "$archive" || return 1
        echo "$sha" > "$prefix.part/.sha256" && mv "$prefix.part" "$prefix" || return 1
    fi
    echo "$prefix"
}

build() {   # build <slice> <jobs>
    local prefix platform=()
    prefix="$(core "$1")"
    case "$1" in
        ios)           platform=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos
                                 -DCMAKE_OSX_DEPLOYMENT_TARGET="$(lock toolchain.deployment_target.ios)") ;;
        ios-simulator) platform=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator
                                 -DCMAKE_OSX_DEPLOYMENT_TARGET="$(lock toolchain.deployment_target.ios)") ;;
        macos)         platform=(-DCMAKE_OSX_SYSROOT=macosx
                                 -DCMAKE_OSX_DEPLOYMENT_TARGET="$(lock toolchain.deployment_target.macos)") ;;
    esac
    # --fresh: the package can change between runs, and a reused cache would keep the old paths.
    cmake --fresh -S "$ENGINE/shim" -B "$BUILD/$1" -G Ninja "${platform[@]}" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH="$prefix" \
        -DCMAKE_FIND_ROOT_PATH="$prefix" \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local"
    cmake --build "$BUILD/$1" --parallel "$2"
}

# Flags in the environment are for the Mac (Homebrew often sets LDFLAGS and CPPFLAGS).
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS
START=$SECONDS
mkdir -p "$BUILD"

each=$(( JOBS / ${#SLICES[@]} )); [ "$each" -ge 1 ] || each=1
pids=()
for slice in "${SLICES[@]}"; do
    build "$slice" "$each" > "$BUILD/$slice.log" 2>&1 &
    pids+=($!)
done
failed=""
for i in "${!SLICES[@]}"; do
    if wait "${pids[$i]}"; then
        echo "── ${SLICES[$i]}: built"
    else
        failed=1
        echo "── ${SLICES[$i]}: failed. The end of $BUILD/${SLICES[$i]}.log:" >&2
        tail -c 3000 "$BUILD/${SLICES[$i]}.log" >&2
    fi
done
[ -z "$failed" ] || exit 1

if [ ${#SLICES[@]} -gt 1 ]; then
    bash "$ENGINE/scripts/package-xcframework.sh"
fi
echo "Done in $(( SECONDS - START )) s."
