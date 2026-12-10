#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Build GMP (GNU Multiple Precision) for the current slice.
# Uses --disable-assembly for pure-C portable build.
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_toolchain; require_sysroot

SENTINEL="$IOS_SYSROOT/lib/libgmp.a"
already_done "$SENTINEL" && exit 0

GMP_VER="$(dep_version gmp)"
GMP_SRC="$IOS_SOURCES/gmp-$GMP_VER"
GMP_URL="https://gmplib.org/download/gmp/gmp-$GMP_VER.tar.xz"

# Download & extract
if [ ! -d "$GMP_SRC" ]; then
    log_step "Downloading GMP $GMP_VER"
    cd "$IOS_SOURCES"
    curl -fL -o "gmp-$GMP_VER.tar.xz" "$GMP_URL"
    tar xJf "gmp-$GMP_VER.tar.xz"
fi

SDK_PATH=$(xcrun --sdk "$IOS_SDK" --show-sdk-path)
IOS_CC=$(xcrun --sdk "$IOS_SDK" -f clang)
IOS_CXX=$(xcrun --sdk "$IOS_SDK" -f clang++)
TARGET_TRIPLE="$IOS_TARGET_TRIPLE"
CFLAGS="-arch arm64 -target $TARGET_TRIPLE -isysroot $SDK_PATH -O2"

log_step "Configuring GMP $GMP_VER for $PLATFORM"
BUILD_DIR="$IOS_SOURCES/gmp-build-$BUILD_SUFFIX"
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

"$GMP_SRC/configure" \
    --host=aarch64-apple-darwin \
    --build="$(uname -m)-apple-darwin" \
    --prefix="$IOS_SYSROOT" \
    --enable-static \
    --disable-shared \
    --disable-assembly \
    --enable-cxx \
    --with-pic \
    CC="$IOS_CC" \
    CXX="$IOS_CXX" \
    CFLAGS="$CFLAGS" \
    CXXFLAGS="$CFLAGS" \
    CPP="$IOS_CC -E" \
    2>&1 | tee "$IOS_SOURCES/gmp_configure.log"

log_step "Building GMP"
make -j"$NCPU" 2>&1 | tee "$IOS_SOURCES/gmp_build.log"

log_step "Installing GMP"
make install 2>&1 | tee "$IOS_SOURCES/gmp_install.log"

log_ok "GMP installed → $IOS_SYSROOT/lib/libgmp.a"
