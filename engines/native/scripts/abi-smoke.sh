#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds the engine's dynamic library, compiles a C program against abi/sk_engine.h, and slices
# the reference vase through the C ABI. Checks the table's layout against the real header.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${TMPDIR:-/tmp}/sk-native-abi-smoke"
mkdir -p "$work"

cargo build --release --manifest-path "$here/Cargo.toml" -p sk-native-ffi -p sk-native-cli
lib="$here/target/release"
"$lib/sk-native" fixture vase -o "$work/vase.stl"

cc -std=c11 -Wall -Wextra -Werror \
  -I "$repo/abi" -I "$here/crates/sk-native-ffi/include" \
  "$here/crates/sk-native-ffi/tests/c/abi_smoke.c" \
  -L "$lib" -lsk_native_engine -Wl,-rpath,"$lib" \
  -o "$work/abi_smoke"
"$work/abi_smoke" "$here/profiles" "$work/vase.stl" "$work/vase.gcode"
"$lib/sk-native" check "$work/vase.gcode" \
  --profile "$here/profiles/creality-ender3pro-klipper.json" \
  --profile "$here/profiles/process-0.20mm-vase.json" \
  --profile "$here/profiles/filament-generic-pla.json"

# Exactly one exported symbol.
if [[ "$(uname)" == "Darwin" ]]; then
  exported="$(nm -gU "$lib/libsk_native_engine.dylib" | awk '{print $3}')"
else
  exported="$(nm -D --defined-only "$lib/libsk_native_engine.so" | awk '{print $3}' | grep -v '^_\?rust_')"
fi
echo "exported: $exported"
[[ "$(echo "$exported" | grep -c sk_native_engine)" == 1 ]]
[[ "$(echo "$exported" | grep -vc '^_\?sk_native_engine$' || true)" == 0 ]] || { echo "unexpected exports"; exit 1; }
echo "abi smoke: passed"
