#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Smoke test for the Android build (CI): each ABI's libsk_gcode_render.so exports the
# header's API, Android entry point included, and a C program links against it with the
# NDK's clang. Running it needs a device or an emulator with Vulkan.
#
#   scripts/android-smoke.sh <jniLibs folder from cargo ndk -o>
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
crate="$here/crates/sk-gcode-render"
libs="$1"
ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:?set ANDROID_NDK_HOME or ANDROID_NDK_ROOT}}"
bin="$(echo "$ndk"/toolchains/llvm/prebuilt/*/bin)"
declared="$(grep -oE '\bskgr_[a-z_]+\(' "$crate/include/sk_gcode_render.h" | tr -d '(' | sort -u | grep -v metal_layer)"

for abi in arm64-v8a x86_64; do
  so="$libs/$abi/libsk_gcode_render.so"
  exported="$("$bin/llvm-nm" -D --defined-only "$so" | awk '{print $3}' | grep '^skgr_' | sort -u)"
  missing="$(comm -13 <(echo "$exported") <(echo "$declared"))"
  [[ -z "$missing" ]] || { echo "$abi: in the header but not exported: $missing"; exit 1; }
  case "$abi" in arm64-v8a) triple=aarch64-linux-android26 ;; x86_64) triple=x86_64-linux-android26 ;; esac
  "$bin/clang" --target="$triple" -std=c11 -Wall -Wextra -Werror -I "$crate/include" \
    "$crate/tests/c/android_link.c" -L "$libs/$abi" -lsk_gcode_render -o "${TMPDIR:-/tmp}/android_link_$abi"
  echo "$abi: $(echo "$exported" | wc -l | tr -d ' ') functions exported, $(du -h "$so" | cut -f1); links"
done
