#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Builds Sampo3D's wgpu renderer (forge D-56) from source, at the release Package.swift depends
# on, and points this package's sampo-3d dependency at that checkout (`swift package edit`), so
# GCodeKitUI's wgpu path links the local build instead of the release's binary. CI's parity
# runs use it (docs/ci.md). `swift package unedit sampo-3d` goes back to the release.
#
#   scripts/build-sampo3d-render.sh                              # iOS, iOS Simulator and macOS
#   scripts/build-sampo3d-render.sh --slice macos                # repeatable: ios, ios-simulator, macos
#   SAMPO3D_DIR=../sampo-3d scripts/build-sampo3d-render.sh      # a local checkout as it is
#
# Needs rustup with the Apple targets (sampo-3d's rust/rust-toolchain.toml picks the toolchain).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
version="$(sed -n 's|.*"https://github.com/h3ckman/sampo-3d", exact: "\([^"]*\)").*|\1|p' "$root/Package.swift")"
if [[ -z "$version" ]]; then
  echo "Package.swift names no exact sampo-3d version (.package(url: \"https://github.com/h3ckman/sampo-3d\", exact: …))" >&2
  exit 1
fi

if [[ -n "${SAMPO3D_DIR:-}" ]]; then
  source="$(cd "$SAMPO3D_DIR" && pwd -P)"
  echo "Sampo3D: $source as it is (Package.swift depends on $version)" >&2
else
  source="$root/.build/sampo-3d-source"
  rm -rf "$source"
  git clone -q --depth 1 --branch "$version" https://github.com/h3ckman/sampo-3d "$source"
  echo "Sampo3D: $version" >&2
fi
# A folder that isn't its own repository would send git to the one around it.
if [[ "$(git -C "$source" rev-parse --show-toplevel)" != "$source" ]]; then
  echo "$source is not a sampo-3d checkout of its own" >&2
  exit 1
fi

"$source/scripts/build-ffi.sh" "$@" >&2

# An earlier run's edit (Packages/sampo-3d, SwiftPM's link to it) may point elsewhere: start
# from the release, then edit.
if [[ -e "$root/Packages/sampo-3d" || -L "$root/Packages/sampo-3d" ]]; then
  swift package --package-path "$root" unedit --force sampo-3d >&2
fi
swift package --package-path "$root" edit sampo-3d --path "$source" >&2
echo "$source/rust/build/Sampo3DFFI.xcframework"
