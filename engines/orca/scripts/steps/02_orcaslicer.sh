#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
#
# Clone OrcaSlicer at $ORCA_TAG and apply the patch series in patches/<tag>/
# (files NNNN-*.patch, in order) plus the shims in patches/<tag>/shims/.
# Idempotent: a series that is already applied is skipped.
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"

if [ ! -d "$ORCA_PATCHES" ]; then
    log_error "No patch series for $ORCA_TAG at $ORCA_PATCHES."
    log_error "Porting the iOS patches is a manual step: see docs/orca-patches.md."
    exit 1
fi

if [ ! -d "$ORCA_SRC/.git" ]; then
    log_step "Cloning OrcaSlicer $ORCA_TAG"
    mkdir -p "$IOS_SOURCES"
    git clone --depth=1 --branch "$ORCA_TAG" "$ORCA_REPO_URL" "$ORCA_SRC"
else
    log_ok "OrcaSlicer $ORCA_TAG already cloned at $ORCA_SRC"
fi

# The patches only match one release; refuse to build anything else.
HEAD_COMMIT=$(git -C "$ORCA_SRC" rev-parse HEAD)
if [ "$HEAD_COMMIT" != "$(git -C "$ORCA_SRC" rev-parse "$ORCA_TAG^{commit}" 2>/dev/null)" ]; then
    log_error "OrcaSlicer at $ORCA_SRC is not checked out at $ORCA_TAG."
    exit 1
fi
EXPECTED_COMMIT="$(lock_value upstream.commit)"
if [ -n "$EXPECTED_COMMIT" ] && [ "$HEAD_COMMIT" != "$EXPECTED_COMMIT" ]; then
    log_error "$ORCA_TAG resolves to $HEAD_COMMIT, but engine.lock.json expects $EXPECTED_COMMIT."
    log_error "A moved tag needs a human look before anything is built from it."
    exit 1
fi

cd "$ORCA_SRC"
shopt -s nullglob
PATCHES=("$ORCA_PATCHES"/[0-9][0-9][0-9][0-9]-*.patch)
if [ ${#PATCHES[@]} -eq 0 ]; then
    log_error "$ORCA_PATCHES holds no NNNN-*.patch files."
    exit 1
fi
for patch in "${PATCHES[@]}"; do
    name=$(basename "$patch")
    if git apply --check "$patch" &>/dev/null; then
        git apply "$patch"
        log_ok "Applied $name"
    elif git apply --reverse --check "$patch" &>/dev/null; then
        log_ok "$name already applied — skipping"
    else
        log_error "$name doesn't apply to $ORCA_TAG (and isn't already applied)."
        log_error "Inspect with: git -C $ORCA_SRC apply --reject $patch"
        exit 1
    fi
done

# Shims are new files, so they're copied rather than kept inside a diff.
if [ -d "$ORCA_PATCHES/shims" ]; then
    mkdir -p src/libslic3r/ios_shims
    cp -R "$ORCA_PATCHES/shims/." src/libslic3r/ios_shims/
    log_ok "Shims copied into src/libslic3r/ios_shims"
fi

log_ok "OrcaSlicer $ORCA_TAG ready at $ORCA_SRC"
