#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build SlicerKitOrca's engine, OrcaEngineCore, on OrcaSlicer's core from the fork in
# engine.lock.json.
#
#   scripts/build-engine.sh                          # both slices + the XCFramework
#   scripts/build-engine.sh --slice ios-simulator    # one slice
#   scripts/build-engine.sh --source <fork checkout> # build Orca's core from a checkout
#
# Per slice, the Orca core (libslic3r and its dependencies, as the OrcaCore CMake package)
# comes from the fork's published release named in engine.lock.json (fork.core), checked
# against its SHA-256. With --source, or before the lock names a release, the fork's own
# build_core.sh builds it (about 15 minutes per slice the first time). Then CMake
# builds shim/CMakeLists.txt into build/<slice>/OrcaEngineCore.framework, and
# scripts/package-xcframework.sh makes build/OrcaEngineCore.xcframework.
# Building from source needs CMake, Ninja, autoconf, automake and libtool (Homebrew).
set -euo pipefail
ENGINE="$(cd "$(dirname "$0")/.." && pwd)"   # engines/orca
BUILD="$ENGINE/build"                        # everything the build makes (git-ignored)
LOCK="$ENGINE/engine.lock.json"
lock() { plutil -extract "$1" raw -o - "$LOCK" 2>/dev/null || true; }

SLICES=(ios ios-simulator)
SOURCE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --slice)
            case "${2:-}" in
                ios|ios-simulator) SLICES=("$2") ;;
                *) echo "Unknown slice '${2:-}' (ios or ios-simulator)" >&2; exit 1 ;;
            esac
            shift 2 ;;
        --source) SOURCE="$(cd "$2" && pwd)"; shift 2 ;;
        -h|--help) sed -n '3,16p' "$0"; exit 0 ;;
        *) echo "Unknown argument: $1 (try --help)" >&2; exit 1 ;;
    esac
done

IOS_TARGET="$(lock toolchain.deployment_target.ios)"
FORK_COMMIT="$(lock fork.commit)"
RELEASE="$(lock fork.core.release)"
[ "$RELEASE" = "null" ] && RELEASE=""

# Orca's core from source: the given checkout, or the fork at the locked commit.
build_core() {   # build_core <device|simulator>
    if [ -z "$SOURCE" ]; then
        SOURCE="$BUILD/orca-src"
        if [ ! -d "$SOURCE/.git" ]; then
            git clone --filter=blob:none --branch "$(lock fork.branch)" \
                "https://github.com/$(lock fork.repo).git" "$SOURCE"
        fi
        git -C "$SOURCE" fetch --quiet origin "$(lock fork.branch)"
        git -C "$SOURCE" -c advice.detachedHead=false checkout --quiet "$FORK_COMMIT"
    elif [ "$(git -C "$SOURCE" rev-parse HEAD)" != "$FORK_COMMIT" ] || [ -n "$(git -C "$SOURCE" status --porcelain)" ]; then
        echo "warning: $SOURCE isn't the locked fork commit ${FORK_COMMIT:0:10} (or has local changes)." >&2
    fi
    # build/ sits inside SlicerKit's git work tree. Orca's dependency build asks git whether
    # its build folder is in a work tree and then computes patch paths as if that tree were
    # Orca's own, which breaks the OCCT patch (h3ckman/OrcaCore#7). The ceiling stops git
    # from looking above build/, so the dependencies build as if outside any checkout (as
    # the fork's own CI does).
    GIT_CEILING_DIRECTORIES="$BUILD${GIT_CEILING_DIRECTORIES:+:$GIT_CEILING_DIRECTORIES}" \
        "$SOURCE/build_core.sh" -P ios -p "$1" -t "$IOS_TARGET" -o "$BUILD/orca"
    PREFIX="$BUILD/orca/$1/deps/OrcaSlicer_dep/usr/local"
}

# Orca's core from the fork's release: download, check, unpack once.
download_core() {   # download_core <slice>
    local url sha archive
    url="$(lock "fork.core.$1.url")"
    sha="$(lock "fork.core.$1.sha256")"
    archive="$BUILD/orca-core/$(basename "$url")"
    PREFIX="$BUILD/orca-core/$1"
    if [ "$(cat "$PREFIX/.sha256" 2>/dev/null)" = "$sha" ]; then
        return
    fi
    mkdir -p "$BUILD/orca-core"
    curl -fL --retry 3 -o "$archive" "$url"
    if [ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" != "$sha" ]; then
        echo "$archive doesn't match the SHA-256 in engine.lock.json." >&2
        exit 1
    fi
    rm -rf "$PREFIX"; mkdir -p "$PREFIX"
    tar -C "$PREFIX" -xJf "$archive"
    echo "$sha" > "$PREFIX/.sha256"
}

# Flags in the environment are for the Mac (Homebrew often sets LDFLAGS and CPPFLAGS).
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS
START=$SECONDS

for slice in "${SLICES[@]}"; do
    case "$slice" in
        ios)           platform=device;    sysroot=iphoneos ;;
        ios-simulator) platform=simulator; sysroot=iphonesimulator ;;
    esac
    if [ -n "$SOURCE" ] || [ -z "$RELEASE" ]; then
        echo "── $slice: Orca's core from source"
        build_core "$platform"
    else
        echo "── $slice: Orca's core from $RELEASE"
        download_core "$slice"
    fi

    echo "── $slice: OrcaEngineCore.framework"
    # --fresh: the prefix can change between runs (source or release), and a reused cache
    # would keep the old prefix's library paths.
    cmake --fresh -S "$ENGINE/shim" -B "$BUILD/$slice" -G Ninja \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_SYSROOT="$sysroot" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_TARGET" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH="$PREFIX" \
        -DCMAKE_FIND_ROOT_PATH="$PREFIX" \
        -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH \
        -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
        -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local"
    cmake --build "$BUILD/$slice"
done

if [ ${#SLICES[@]} -gt 1 ]; then
    bash "$ENGINE/scripts/package-xcframework.sh"
fi
echo "Done in $(( (SECONDS - START) / 60 )) min."
