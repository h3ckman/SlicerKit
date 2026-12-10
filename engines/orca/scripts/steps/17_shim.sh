#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKitOrca engine build step (new in SlicerKit).
# Compile the shim that implements SlicerKit's engine ABI (abi/sk_engine.h) on top
# of libslic3r, from shim/*.cpp, with exactly libslic3r's defines and header paths,
# into build/slices/<slice>/libsk_shim.a. The engine's version and provenance come
# from engine.lock.json, so info_json always matches the build.
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require_sysroot

SHIM_SRC="$PROJECT_ROOT/shim"
OUT="$SK_OUT/shim"
shopt -s nullglob
SOURCES=("$SHIM_SRC"/*.cpp)
if [ ${#SOURCES[@]} -eq 0 ]; then
    log_warn "No shim/*.cpp yet — the merged library will contain the engine without the SlicerKit ABI."
    exit 0
fi
if [ ! -f "$ORCA_PREFIX/lib/libslic3r.a" ]; then
    log_error "libslic3r for $ORCA_TAG isn't built for $SK_SLICE yet (step 16)."
    exit 1
fi

log_step "Compiling the ABI shim (${#SOURCES[@]} files)"
rm -rf "$OUT"; mkdir -p "$OUT"
SDK_PATH=$(xcrun --sdk "$IOS_SDK" --show-sdk-path)
CLANGPP=$(xcrun --sdk "$IOS_SDK" -f clang++)

# Every define and include path libslic3r's public headers expect. A mismatch in
# the Boost ABI defines crashes inside Boost.Log/Filesystem at runtime.
DEFINES=(
    -DSLIC3R_IOS -DBOOST_AC_USE_PTHREADS -DBOOST_SP_USE_PTHREADS
    -DUSE_TBB -DTBB_USE_CAPTURED_EXCEPTION=0
    -DLIBNEST2D_GEOMETRIES_libslic3r -DLIBNEST2D_OPTIMIZER_nlopt
    -DLIBNEST2D_STATIC -DLIBNEST2D_THREADING_tbb
    -DSK_ORCA_TAG="\"$ORCA_TAG\""
    -DSK_ORCA_COMMIT="\"$(lock_value upstream.commit)\""
    -DSK_ORCA_REVISION="$(lock_value binary.revision)"
)
INCLUDES=(
    -I"$PROJECT_ROOT/shim/include"
    -I"$SK_REPO_ROOT/abi"
    -I"$ORCA_PREFIX/include"
    -I"$ORCA_PREFIX/include/libslic3r"
    -I"$ORCA_PREFIX/include/orca_deps"
    -I"$ORCA_PREFIX/include/orca_deps/admesh"
    -I"$ORCA_PREFIX/include/orca_deps/clipper"
    -I"$ORCA_PREFIX/include/orca_deps/clipper2/Clipper2Lib/include"
    -I"$ORCA_PREFIX/include/orca_deps/glu-libtess/include"
    -I"$ORCA_PREFIX/include/orca_deps/libigl"
    -I"$ORCA_PREFIX/include/orca_deps/libnest2d/include"
    -I"$ORCA_PREFIX/include/orca_deps/miniz"
    -I"$ORCA_PREFIX/include/orca_deps/semver"
    -I"$ORCA_PREFIX/include/eigen3"
    -idirafter "$IOS_SYSROOT/include"
)

for src in "${SOURCES[@]}"; do
    obj="$OUT/$(basename "${src%.cpp}").o"
    "$CLANGPP" -c "$src" -o "$obj" \
        -arch arm64 -target "$IOS_TARGET_TRIPLE" -isysroot "$SDK_PATH" \
        -std=c++17 -stdlib=libc++ -O2 -fvisibility=hidden -fPIC \
        -Wno-missing-template-arg-list-after-template-kw -Wno-deprecated-declarations \
        "${DEFINES[@]}" "${INCLUDES[@]}"
    log_ok "$(basename "$src")"
done

libtool -static -no_warning_for_no_symbols -o "$SK_OUT/libsk_shim.a" "$OUT"/*.o
log_ok "ABI shim → $SK_OUT/libsk_shim.a"
