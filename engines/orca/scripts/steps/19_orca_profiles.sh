#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step.
# Adapted from PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice,
# commit 8090dbd, AGPL-3.0). Modified for SlicerKit on 2026-12-09; changes are
# listed in scripts/README.md. Licensed AGPL-3.0, like the original.
# Copy OrcaSlicer's vendor profiles (printer / process / filament JSON) and the
# data files libslic3r reads while slicing (info/, flush/) into build/profiles/<tag>,
# the input for scripts/export-profiles.sh (which picks the bundled subset).
#
# Re-run after changing ORCA_TAG. Only the JSON is copied: bed models,
# textures and cover images are desktop-UI assets. The output is generated
# (≈12,000 files) and git-ignored.
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"

SRC="$ORCA_SRC/resources"
DEST="$PROJECT_ROOT/build/profiles/$ORCA_TAG"

if [ ! -d "$SRC/profiles" ]; then
    log_error "$SRC/profiles not found. Run 02_orcaslicer.sh first."
    exit 1
fi

log_step "Copying OrcaSlicer profiles ($ORCA_TAG)"
rm -rf "$DEST"
mkdir -p "$DEST"
rsync -a --include='*/' --include='*.json' --exclude='*' --prune-empty-dirs "$SRC/profiles" "$DEST/"
cp -R "$SRC/info" "$SRC/flush" "$DEST/"
echo "$ORCA_TAG" > "$DEST/VERSION"
log_ok "$(find "$DEST/profiles" -maxdepth 1 -name '*.json' | wc -l | tr -d ' ') vendors → $DEST"

# The subset SlicerKitOrca bundles (Sources/SlicerKitOrca/OrcaResources).
bash "$PROJECT_ROOT/scripts/export-profiles.sh"
