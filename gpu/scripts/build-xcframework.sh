#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Builds the G-code renderer's static library for Apple platforms and packages it as
# build/SKGCodeRender.xcframework, which Package.swift picks up for GCodeKitUI's wgpu
# renderer. CI runs it (gpu.yml); locally it needs rustup's Apple targets, or Homebrew's
# Rust for the host's macOS slice alone (--slice macos --macos-archs aarch64).
#
#   scripts/build-xcframework.sh                     # iOS, iOS Simulator, macOS
#   scripts/build-xcframework.sh --slice macos       # one slice (repeatable)
#   scripts/build-xcframework.sh --macos-archs aarch64
#
# Deployment targets follow Package.swift: iOS 17, macOS 14. The iOS Simulator slice is
# arm64 only, like the engines'.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
build="$here/build"
name=SKGCodeRender
crate=sk-gcode-render
export IPHONEOS_DEPLOYMENT_TARGET=17.0
export MACOSX_DEPLOYMENT_TARGET=14.0

slices=()
macos_archs=(aarch64 x86_64)
while [[ $# -gt 0 ]]; do
  case "$1" in
    --slice)
      case "${2:-}" in
        ios|ios-simulator|macos) slices+=("$2") ;;
        *) echo "Unknown slice '${2:-}' (ios, ios-simulator or macos)" >&2; exit 1 ;;
      esac
      shift 2 ;;
    --macos-archs) read -r -a macos_archs <<< "${2//,/ }"; shift 2 ;;
    -h|--help) sed -n '3,15p' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1 (try --help)" >&2; exit 1 ;;
  esac
done
[[ ${#slices[@]} -gt 0 ]] || slices=(ios ios-simulator macos)

# One static library per Rust target, in release with LTO.
library() {   # library <rust target> -> path
  cargo rustc --release --locked --manifest-path "$here/Cargo.toml" -p "$crate" --lib \
    --crate-type staticlib --target "$1" >&2
  echo "$here/target/$1/release/libsk_gcode_render.a"
}

headers="$build/headers"
rm -rf "$headers" "$build/$name.xcframework"
mkdir -p "$headers"
cp "$here/crates/$crate/include/sk_gcode_render.h" "$headers/"
cat > "$headers/module.modulemap" <<MAP
module $name {
    header "sk_gcode_render.h"
    export *
}
MAP

args=()
for slice in "${slices[@]}"; do
  out="$build/$slice"
  mkdir -p "$out"
  case "$slice" in
    ios) cp "$(library aarch64-apple-ios)" "$out/lib$name.a" ;;
    ios-simulator) cp "$(library aarch64-apple-ios-sim)" "$out/lib$name.a" ;;
    macos)
      parts=()
      for arch in "${macos_archs[@]}"; do parts+=("$(library "$arch-apple-darwin")"); done
      lipo -create "${parts[@]}" -output "$out/lib$name.a" ;;
  esac
  args+=(-library "$out/lib$name.a" -headers "$headers")
done

xcodebuild -create-xcframework "${args[@]}" -output "$build/$name.xcframework" >/dev/null
echo "$build/$name.xcframework:"
for slice in "${slices[@]}"; do
  printf '  %-14s %s\n' "$slice" "$(du -h "$build/$slice/lib$name.a" | cut -f1)"
done
