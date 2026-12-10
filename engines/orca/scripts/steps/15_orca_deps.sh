#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Build the libraries only OrcaSlicer's libslic3r needs: Eigen (headers), NLopt,
# libnoise, draco and libjpeg-turbo. Versions come from engine.lock.json and follow
# OrcaSlicer's own deps/ recipes. Everything installs into $ORCA_PREFIX (per tag).
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_toolchain; require_sysroot

SENTINEL="$ORCA_PREFIX/lib/libjpeg.a"
already_done "$SENTINEL" && exit 0
mkdir -p "$ORCA_PREFIX"

ORCA_CMAKE=("${CMAKE_COMMON[@]}" -DCMAKE_INSTALL_PREFIX="$ORCA_PREFIX"
            -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_PREFIX_PATH="$ORCA_PREFIX;$IOS_SYSROOT")

# fetch <name> <url>  → unpacked source dir in $IOS_SOURCES/orca-deps/<name>
fetch() {
    local name="$1" url="$2" dir="$IOS_SOURCES/orca-deps-$ORCA_TAG/$1"
    if [ ! -d "$dir" ]; then
        local base="$IOS_SOURCES/orca-deps-$ORCA_TAG"
        mkdir -p "$base/tmp-$name"
        curl -fsSL "$url" -o "$base/$name.archive"
        case "$url" in
            *.zip) unzip -q "$base/$name.archive" -d "$base/tmp-$name" ;;
            *)     tar -xf "$base/$name.archive" -C "$base/tmp-$name" ;;
        esac
        mv "$base/tmp-$name"/* "$dir"
        rm -rf "$base/tmp-$name" "$base/$name.archive"
    fi
    echo "$dir"
}

# build <name> <src> [cmake args...]
build() {
    local name="$1" src="$2"; shift 2
    local build_dir="$IOS_SOURCES/orca-deps-$ORCA_TAG/build-$name-$BUILD_SUFFIX"
    log_step "Building $name"
    rm -rf "$build_dir"
    cmake -S "$src" -B "$build_dir" "${ORCA_CMAKE[@]}" "$@" > "$build_dir.log" 2>&1 \
        || { tail -30 "$build_dir.log"; exit 1; }
    cmake --build "$build_dir" -j"$NCPU" --target install >> "$build_dir.log" 2>&1 \
        || { grep -E 'error|FAILED' "$build_dir.log" | head -30; exit 1; }
    log_ok "$name → $ORCA_PREFIX"
}

V=$(dep_version eigen)
EIGEN=$(fetch eigen "https://gitlab.com/libeigen/eigen/-/archive/$V/eigen-$V.zip")
build eigen "$EIGEN" -DBUILD_TESTING=OFF -DEIGEN_BUILD_DOC=OFF -DEIGEN_BUILD_PKGCONFIG=OFF \
    -DEIGEN_BUILD_BLAS=OFF -DEIGEN_BUILD_LAPACK=OFF

V=$(dep_version nlopt)
NLOPT=$(fetch nlopt "https://github.com/stevengj/nlopt/archive/v$V.tar.gz")
build nlopt "$NLOPT" -DNLOPT_PYTHON=OFF -DNLOPT_OCTAVE=OFF -DNLOPT_MATLAB=OFF \
    -DNLOPT_GUILE=OFF -DNLOPT_SWIG=OFF -DNLOPT_TESTS=OFF

V=$(dep_version libnoise)
NOISE=$(fetch libnoise "https://github.com/SoftFever/Orca-deps-libnoise/archive/refs/tags/$V.zip")
build libnoise "$NOISE"

V=$(dep_version draco)
DRACO=$(fetch draco "https://github.com/google/draco/archive/refs/tags/$V.zip")
build draco "$DRACO" -DDRACO_TRANSCODER_SUPPORTED=OFF -DDRACO_JS_GLUE=OFF

# No SIMD: libjpeg-turbo's NEON asm needs gas-preprocessor quirks on iOS and
# JPEG is only used for thumbnails.
V=$(dep_version libjpeg-turbo)
JPEG=$(fetch jpeg "https://github.com/libjpeg-turbo/libjpeg-turbo/archive/refs/tags/$V.zip")
build jpeg "$JPEG" -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_SIMD=OFF -DWITH_TURBOJPEG=OFF \
    -DWITH_JPEG8=ON

log_ok "Orca deps installed in $ORCA_PREFIX"
