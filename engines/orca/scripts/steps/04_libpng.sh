#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Build libpng (depends on zlib)
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_toolchain; require_sysroot

SENTINEL="$IOS_SYSROOT/lib/libpng.a"
already_done "$SENTINEL" && exit 0

log_step "Building libpng"

SRC="$IOS_SOURCES/libpng"
BUILD="$SRC/build-$BUILD_SUFFIX"

if [ ! -d "$SRC/.git" ]; then
    git clone --depth=1 --branch "v$(dep_version libpng)" https://github.com/pnggroup/libpng.git "$SRC"
fi

cmake -S "$SRC" -B "$BUILD" \
    "${CMAKE_COMMON[@]}" \
    -DCMAKE_PREFIX_PATH="$IOS_SYSROOT" \
    -DPNG_TESTS=OFF \
    -DPNG_SHARED=OFF \
    -DPNG_STATIC=ON \
    -DPNG_FRAMEWORK=OFF \
    -DZLIB_ROOT="$IOS_SYSROOT"

cmake --build "$BUILD" -j"$NCPU" --target install

log_ok "libpng installed → $IOS_SYSROOT/lib/libpng.a"
