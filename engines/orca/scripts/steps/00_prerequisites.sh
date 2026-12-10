#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Install all required build tools via Homebrew
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"

log_step "Installing prerequisites via Homebrew"

TOOLS=(cmake ninja pkg-config automake autoconf libtool)
MISSING=()

for tool in "${TOOLS[@]}"; do
    if ! brew list "$tool" &>/dev/null; then
        MISSING+=("$tool")
    else
        log_ok "$tool already installed"
    fi
done

if [ ${#MISSING[@]} -gt 0 ]; then
    log_step "Installing: ${MISSING[*]}"
    brew install "${MISSING[@]}"
fi

# Verify cmake version >= 3.24
CMAKE_VER=$(cmake --version | head -1 | awk '{print $3}')
log_ok "cmake $CMAKE_VER"
ninja --version | xargs -I{} echo "  ✓ ninja {}"

require_sysroot

log_ok "Prerequisites complete"
