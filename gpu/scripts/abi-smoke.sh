#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Builds the renderer's library for this machine, compiles a C program against
# include/sk_gcode_render.h, checks the layouts, and draws an offscreen frame when there's
# a GPU. Also checks that the dynamic library exports only the skgr_ API.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
crate="$here/crates/sk-gcode-render"
work="${TMPDIR:-/tmp}/sk-gcode-render-abi-smoke"
mkdir -p "$work"

cargo build --release --locked --manifest-path "$here/Cargo.toml" -p sk-gcode-render
lib="$here/target/release"

cc -std=c11 -Wall -Wextra -Werror -I "$crate/include" "$crate/tests/c/abi_smoke.c" \
  -L "$lib" -lsk_gcode_render -Wl,-rpath,"$lib" -o "$work/abi_smoke"
"$work/abi_smoke"

if [[ "$(uname)" == "Darwin" ]]; then
  exported="$(nm -gU "$lib/libsk_gcode_render.dylib" | awk '{print $3}' | sed 's/^_//')"
else
  exported="$(nm -D --defined-only "$lib/libsk_gcode_render.so" | awk '{print $3}')"
fi
declared="$(grep -oE '\bskgr_[a-z_]+\(' "$crate/include/sk_gcode_render.h" | tr -d '(' | sort -u)"
platform_only='skgr_target_create_(metal_layer|android_window)'
unexpected="$(comm -23 <(echo "$exported" | grep -v '^$' | sort -u) <(echo "$declared"))"
missing="$(comm -13 <(echo "$exported" | sort -u) <(echo "$declared") | grep -vE "$platform_only" || true)"
[[ -z "$unexpected" ]] || { echo "exported but not in the header: $unexpected"; exit 1; }
[[ -z "$missing" ]] || { echo "in the header but not exported: $missing"; exit 1; }
echo "abi smoke: $(echo "$exported" | grep -c skgr_) functions exported, all declared"
