#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Download the leetal/ios-cmake toolchain file, pinned to the tag in engine.lock.json
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"

TOOLCHAIN_FILE="$IOS_TOOLCHAIN"
TOOLCHAIN_DIR="$(dirname "$TOOLCHAIN_FILE")"
TOOLCHAIN_URL="https://raw.githubusercontent.com/leetal/ios-cmake/$IOS_CMAKE_VERSION/ios.toolchain.cmake"

log_step "Setting up iOS CMake toolchain"

if [ -f "$TOOLCHAIN_FILE" ] && [ "$(cat "$TOOLCHAIN_DIR/VERSION" 2>/dev/null)" = "$IOS_CMAKE_VERSION" ]; then
    log_ok "Toolchain $IOS_CMAKE_VERSION already present at $TOOLCHAIN_FILE"
    exit 0
fi

mkdir -p "$TOOLCHAIN_DIR"
curl -fL --progress-bar -o "$TOOLCHAIN_FILE" "$TOOLCHAIN_URL"
echo "$IOS_CMAKE_VERSION" > "$TOOLCHAIN_DIR/VERSION"
log_ok "Toolchain $IOS_CMAKE_VERSION downloaded to $TOOLCHAIN_FILE"
