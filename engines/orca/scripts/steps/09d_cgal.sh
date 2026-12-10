#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Install CGAL headers + a CMake config for the current slice.
# CGAL is header-only; GMP + MPFR provide exact arithmetic at link time.
#
# The version comes from engine.lock.json: OrcaSlicer 2.4.x needs CGAL 5.6
# (CGAL 6 renamed AABB_traits and changed property_map()); 2.5.x requires 6.2.
# Only one CGAL fits in a sysroot, so a different required version reinstalls it.
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_sysroot

SENTINEL="$IOS_SYSROOT/include/CGAL/version.h"
CGAL_VER="$(dep_version cgal)"
if [ -f "$SENTINEL" ]; then
    INSTALLED=$(sed -n 's/^#define CGAL_VERSION \([0-9][0-9.]*\).*/\1/p' "$SENTINEL" | head -1)
    if [ "$INSTALLED" != "$CGAL_VER" ]; then
        log_warn "CGAL $INSTALLED installed, $CGAL_VER required: reinstalling"
        rm -rf "$IOS_SYSROOT/include/CGAL" "$IOS_SYSROOT/lib/cmake/CGAL"
    fi
fi
already_done "$SENTINEL" && exit 0

if [ ! -f "$IOS_SYSROOT/lib/libgmp.a" ]; then
    log_error "GMP not found. Run 09b_gmp.sh first."
    exit 1
fi
if [ ! -f "$IOS_SYSROOT/lib/libmpfr.a" ]; then
    log_error "MPFR not found. Run 09c_mpfr.sh first."
    exit 1
fi

CGAL_SRC="$IOS_SOURCES/cgal-${CGAL_VER}-src"
CGAL_ZIP="$IOS_SOURCES/cgal-${CGAL_VER}.zip"

log_step "Downloading CGAL $CGAL_VER source"
if [ ! -d "$CGAL_SRC" ]; then
    if [ ! -f "$CGAL_ZIP" ]; then
        # -f: fail on HTTP errors instead of saving the error page as the zip;
        # download to a temp name so an interrupted download isn't mistaken for a finished one.
        curl -fL \
            "https://github.com/CGAL/cgal/releases/download/v${CGAL_VER}/CGAL-${CGAL_VER}.zip" \
            -o "$CGAL_ZIP.part"
        mv "$CGAL_ZIP.part" "$CGAL_ZIP"
    fi
    log_step "Extracting CGAL $CGAL_VER"
    cd "$IOS_SOURCES"
    unzip -q "$CGAL_ZIP"
    mv "CGAL-${CGAL_VER}" "$CGAL_SRC"
fi

log_step "Installing CGAL $CGAL_VER headers to sysroot"
mkdir -p "$IOS_SYSROOT/include"

# CGAL 5.6 stores headers in per-component include/CGAL/ dirs.
# Merge them all into a single $IOS_SYSROOT/include/CGAL/.
mkdir -p "$IOS_SYSROOT/include/CGAL"
find "$CGAL_SRC" -type d -name "CGAL" | while read -r srcdir; do
    # Skip build dirs and doc/doxygen stub dirs — those contain fake headers
    # that would overwrite the real implementation headers.
    [[ "$srcdir" == *build* ]] && continue
    [[ "$srcdir" == */doc/* ]] && continue
    [[ "$srcdir" == */test/* ]] && continue
    [[ "$srcdir" == */examples/* ]] && continue
    # Use cp -n (no-overwrite) so the first (real) header wins
    cp -Rn "$srcdir/." "$IOS_SYSROOT/include/CGAL/" 2>/dev/null || true
done

# Write a hand-crafted CMake package config so that find_package(CGAL) works
# and points at our sysroot GMP/MPFR instead of the host's.
mkdir -p "$IOS_SYSROOT/lib/cmake/CGAL"

cat > "$IOS_SYSROOT/lib/cmake/CGAL/CGALConfig.cmake" << 'ENDCMAKE'
# Minimal CGALConfig.cmake for iOS cross-compilation.
# CGAL 5.6.2 is header-only; GMP + MPFR are in the sysroot as static libs.

cmake_minimum_required(VERSION 3.10)

set(CGAL_FOUND TRUE)
set(CGAL_VERSION "5.6.2")
set(CGAL_VERSION_MAJOR 5)
set(CGAL_VERSION_MINOR 6)
set(CGAL_VERSION_PATCH 2)

# Locate this file's directory to derive the sysroot prefix
get_filename_component(_CGAL_CONFIG_DIR "${CMAKE_CURRENT_LIST_FILE}" PATH)
get_filename_component(_CGAL_PREFIX "${_CGAL_CONFIG_DIR}/../../.." ABSOLUTE)

if(NOT TARGET CGAL::CGAL)
    add_library(CGAL::CGAL INTERFACE IMPORTED)
    set_target_properties(CGAL::CGAL PROPERTIES
        INTERFACE_INCLUDE_DIRECTORIES "${_CGAL_PREFIX}/include"
        INTERFACE_LINK_LIBRARIES "${_CGAL_PREFIX}/lib/libmpfr.a;${_CGAL_PREFIX}/lib/libgmpxx.a;${_CGAL_PREFIX}/lib/libgmp.a"
        INTERFACE_COMPILE_DEFINITIONS "CGAL_USE_GMP;CGAL_USE_MPFR"
    )
endif()

# Some PrusaSlicer cmake code checks for these variables
set(CGAL_INCLUDE_DIRS "${_CGAL_PREFIX}/include")
set(CGAL_LIBRARIES "${_CGAL_PREFIX}/lib/libmpfr.a;${_CGAL_PREFIX}/lib/libgmpxx.a;${_CGAL_PREFIX}/lib/libgmp.a")
set(CGAL_LIBRARY_DIRS "${_CGAL_PREFIX}/lib")

# Provide the alias some code expects
if(NOT TARGET CGAL)
    add_library(CGAL ALIAS CGAL::CGAL)
endif()
ENDCMAKE

cat > "$IOS_SYSROOT/lib/cmake/CGAL/CGALConfigVersion.cmake" << 'ENDVER'
set(PACKAGE_VERSION "5.6.2")
if(PACKAGE_FIND_VERSION VERSION_LESS_EQUAL PACKAGE_VERSION)
    set(PACKAGE_VERSION_COMPATIBLE TRUE)
    if(PACKAGE_FIND_VERSION VERSION_EQUAL PACKAGE_VERSION)
        set(PACKAGE_VERSION_EXACT TRUE)
    endif()
else()
    set(PACKAGE_VERSION_COMPATIBLE FALSE)
endif()
ENDVER

# The config files above are written for 5.6.2; stamp in the version actually installed.
IFS=. read -r CGAL_MAJOR CGAL_MINOR CGAL_PATCH <<< "$CGAL_VER"
perl -pi -e "s/5\.6\.2/$CGAL_VER/g; s/(CGAL_VERSION_MAJOR) 5/\$1 $CGAL_MAJOR/; s/(CGAL_VERSION_MINOR) 6/\$1 $CGAL_MINOR/; s/(CGAL_VERSION_PATCH) 2/\$1 ${CGAL_PATCH:-0}/" \
    "$IOS_SYSROOT/lib/cmake/CGAL/CGALConfig.cmake" "$IOS_SYSROOT/lib/cmake/CGAL/CGALConfigVersion.cmake"

log_ok "CGAL $CGAL_VER installed"
log_ok "  Headers → $IOS_SYSROOT/include/CGAL/"
log_ok "  Config  → $IOS_SYSROOT/lib/cmake/CGAL/"
