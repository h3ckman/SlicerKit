#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Build libexpat (XML parser used by libslic3r for config/3MF parsing)
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_toolchain; require_sysroot

SENTINEL="$IOS_SYSROOT/lib/libexpat.a"
already_done "$SENTINEL" && exit 0

log_step "Building libexpat"

SRC="$IOS_SOURCES/libexpat"
BUILD="$SRC/expat/build-$BUILD_SUFFIX"

if [ ! -d "$SRC/.git" ]; then
    git clone --depth=1 --branch "R_$(dep_version expat | tr . _)" \
        https://github.com/libexpat/libexpat.git "$SRC"
fi

cmake -S "$SRC/expat" -B "$BUILD" \
    "${CMAKE_COMMON[@]}" \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DEXPAT_BUILD_TESTS=OFF \
    -DEXPAT_BUILD_TOOLS=OFF \
    -DEXPAT_BUILD_EXAMPLES=OFF \
    -DEXPAT_SHARED_LIBS=OFF

cmake --build "$BUILD" -j"$NCPU" --target install

log_ok "libexpat installed → $IOS_SYSROOT/lib/libexpat.a"
