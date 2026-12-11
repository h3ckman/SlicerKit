#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Builds ViewportKit's wgpu renderer (forge D-56) at the commit viewportkit.lock.json pins
# into build/ViewportKitRenderFFI.xcframework, which Package.swift then links into
# GCodeKitUI's wgpu path. Delete it to go back to Metal only.
#
#   scripts/build-viewportkit-render.sh                         # iOS, iOS Simulator and macOS
#   scripts/build-viewportkit-render.sh --slice macos           # one slice
#   VIEWPORTKIT_DIR=../ViewportKit scripts/build-viewportkit-render.sh   # a local checkout as it is
#
# Needs rustup with the Apple targets (ViewportKit's rust-toolchain.toml picks the toolchain).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
lock="$root/viewportkit.lock.json"
read -r repository commit < <(python3 -c 'import json,sys; l=json.load(open(sys.argv[1])); print(l["repository"], l["commit"])' "$lock")

if [[ -n "${VIEWPORTKIT_DIR:-}" ]]; then
  source="$(cd "$VIEWPORTKIT_DIR" && pwd)"
  echo "ViewportKit: $source as it is (the lock pins $commit)" >&2
else
  source="$root/.build/viewportkit"
  if [[ ! -d "$source/.git" ]]; then
    git init -q "$source"
    git -C "$source" remote add origin "$repository"
  fi
  git -C "$source" fetch -q --depth 1 origin "$commit"
  git -C "$source" checkout -q --force FETCH_HEAD
  echo "ViewportKit: $commit" >&2
fi

"$source/scripts/build-render.sh" "$@" >&2
mkdir -p "$root/build"
rm -rf "$root/build/ViewportKitRenderFFI.xcframework"
cp -R "$source/rust/build/ViewportKitRenderFFI.xcframework" "$root/build/"
echo "$root/build/ViewportKitRenderFFI.xcframework"
