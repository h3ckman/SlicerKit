#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Build Boost for the current slice (arm64).
# This is the hardest step — budget 20-40 min on first run.
# Uses Boost's b2 build system with a hand-written user-config.jam.
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_sysroot

BOOST_VERSION="$(dep_version boost)"
# Orca finds Boost through BoostConfig (CMP0167), which needs a CMake config for
# every component it asks for, locale and nowide included. Sentinel on locale's
# config, so a sysroot built before locale was added rebuilds Boost.
SENTINEL="$IOS_SYSROOT/lib/cmake/boost_locale-$BOOST_VERSION/boost_locale-config.cmake"
already_done "$SENTINEL" && exit 0

log_step "Building Boost for $SK_SLICE"

BOOST_TARBALL_NAME="boost_${BOOST_VERSION//./_}"
SRC="$IOS_SOURCES/boost"
BUILD_DIR="$SRC/build-$BUILD_SUFFIX"

# Download if not present
if [ ! -d "$SRC" ]; then
    mkdir -p "$IOS_SOURCES"
    URL="https://archives.boost.io/release/${BOOST_VERSION}/source/${BOOST_TARBALL_NAME}.tar.gz"
    TARBALL="/tmp/${BOOST_TARBALL_NAME}.tar.gz"
    log_step "Downloading Boost ${BOOST_VERSION}..."
    curl -fL --progress-bar -o "$TARBALL" "$URL"
    tar -xzf "$TARBALL" -C "$IOS_SOURCES"
    mv "$IOS_SOURCES/${BOOST_TARBALL_NAME}" "$SRC"
    rm -f "$TARBALL"
fi

cd "$SRC"

# Build the b2 tool for the HOST (not cross-compiled)
if [ ! -f "./b2" ]; then
    log_step "Bootstrapping Boost b2 build tool"
    ./bootstrap.sh --with-toolset=clang
fi

# Determine SDK path and toolchain at runtime
SDK_PATH=$(xcrun --sdk "$IOS_SDK" --show-sdk-path)
CLANGPP=$(xcrun --find clang++)

# Write user-config.jam for cross-compilation
# The toolset version must be a valid Boost identifier: the slice name with
# hyphens replaced (clang-ios, clang-ios_simulator).
BOOST_TOOLSET_VERSION="${BUILD_SUFFIX//-/_}"
cat > user-config.jam << EOF
using clang : ${BOOST_TOOLSET_VERSION}
    : "${CLANGPP}"
    : <cflags>"-arch arm64 -target ${IOS_TARGET_TRIPLE} -isysroot ${SDK_PATH} -fembed-bitcode-marker"
      <cxxflags>"-arch arm64 -target ${IOS_TARGET_TRIPLE} -isysroot ${SDK_PATH} -fembed-bitcode-marker -std=c++17"
      <linkflags>"-arch arm64 -target ${IOS_TARGET_TRIPLE} -isysroot ${SDK_PATH}"
      <compileflags>"-DBOOST_AC_USE_PTHREADS -DBOOST_SP_USE_PTHREADS"
    ;
EOF

log_step "Building Boost libraries (this takes a while)..."
./b2 \
    --user-config=user-config.jam \
    --build-dir="$BUILD_DIR" \
    toolset="clang-${BOOST_TOOLSET_VERSION}" \
    target-os=iphone \
    architecture=arm \
    address-model=64 \
    link=static \
    threading=multi \
    runtime-link=static \
    variant=release \
    --with-atomic \
    --with-chrono \
    --with-date_time \
    --with-filesystem \
    --with-iostreams \
    --with-locale \
    --with-log \
    --with-nowide \
    --with-program_options \
    --with-regex \
    --with-system \
    --with-thread \
    boost.locale.icu=off \
    -sNO_BZIP2=1 \
    -sNO_ZSTD=1 \
    -sZLIB_INCLUDE="$IOS_SYSROOT/include" \
    -sZLIB_LIBPATH="$IOS_SYSROOT/lib" \
    -j"$NCPU" \
    --prefix="$IOS_SYSROOT" \
    install \
    2>&1 | tee "$IOS_SOURCES/boost_build.log" | grep -E '(error:|warning:|Building|Install|FAILED)' || true

# Check result: every component Orca's find_package(Boost …) asks for
MISSING=()
for c in system filesystem thread log log_setup locale regex chrono atomic date_time iostreams program_options nowide; do
    [ -f "$IOS_SYSROOT/lib/cmake/boost_$c-$BOOST_VERSION/boost_$c-config.cmake" ] || MISSING+=("$c")
done
if [ ${#MISSING[@]} -eq 0 ]; then
    log_ok "Boost installed → $IOS_SYSROOT/lib (with CMake configs)"
else
    log_error "Boost components missing a CMake config: ${MISSING[*]}"
    log_error "Boost build failed. Check $IOS_SOURCES/boost_build.log"
    log_warn "Tip: If Boost.Log fails, try removing --with-log and rebuild libslic3r without log support"
    exit 1
fi
