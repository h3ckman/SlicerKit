#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step (new in SlicerKit; not from the archived recipe).
# Build Assimp, which OrcaSlicer 2.5.x links into libslic3r (glTF, OBJ and FBX
# import). Skipped when engine.lock.json pins no assimp version (OrcaSlicer 2.4.x).
# Options follow OrcaSlicer 2.5.3's deps/Assimp/Assimp.cmake. Untested until the
# 2.5.x port (SlicerKit roadmap M0).
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_toolchain; require_sysroot

if [ -z "$(lock_value deps.assimp)" ]; then
    log_ok "Assimp not needed for $ORCA_TAG — skipping"
    exit 0
fi

ASSIMP_VER="$(dep_version assimp)"
SENTINEL="$ORCA_PREFIX/lib/libassimp.a"
already_done "$SENTINEL" && exit 0

SRC="$IOS_SOURCES/assimp-$ASSIMP_VER"
BUILD="$SRC/build-$BUILD_SUFFIX"
if [ ! -d "$SRC/.git" ]; then
    git clone --depth=1 --branch "v$ASSIMP_VER" https://github.com/assimp/assimp.git "$SRC"
fi
reset_stale_cmake_build "$BUILD"

log_step "Building Assimp $ASSIMP_VER"
# Our own zlib, not Assimp's bundled copy (too old for current Apple SDKs).
cmake -S "$SRC" -B "$BUILD" \
    "${CMAKE_COMMON[@]}" \
    -DCMAKE_INSTALL_PREFIX="$ORCA_PREFIX" \
    -DCMAKE_PREFIX_PATH="$IOS_SYSROOT" \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DASSIMP_BUILD_USE_CCACHE=OFF \
    -DASSIMP_BUILD_TESTS=OFF \
    -DASSIMP_BUILD_SAMPLES=OFF \
    -DASSIMP_BUILD_ASSIMP_TOOLS=OFF \
    -DASSIMP_INSTALL_PDB=OFF \
    -DASSIMP_NO_EXPORT=ON \
    -DASSIMP_BUILD_ALL_IMPORTERS_BY_DEFAULT=OFF \
    -DASSIMP_BUILD_GLTF_IMPORTER=ON \
    -DASSIMP_BUILD_OBJ_IMPORTER=ON \
    -DASSIMP_BUILD_FBX_IMPORTER=ON \
    -DASSIMP_BUILD_ZLIB=OFF \
    -DZLIB_ROOT="$IOS_SYSROOT" \
    -DASSIMP_WARNINGS_AS_ERRORS=OFF

cmake --build "$BUILD" -j"$NCPU" --target install

if [ -f "$SENTINEL" ]; then
    log_ok "Assimp installed → $SENTINEL"
else
    log_error "libassimp.a not found after install; check $BUILD"
    exit 1
fi
