#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Pick the profiles SlicerKitOrca bundles out of OrcaSlicer's library (build/profiles/<tag>,
# step 19) into Sources/SlicerKitOrca/OrcaResources: the data files libslic3r reads while
# slicing (info/, flush/) and whole vendor bundles, so every inherits chain resolves.
#
#   scripts/export-profiles.sh                         # Creality + OrcaFilamentLibrary
#   scripts/export-profiles.sh Creality Prusa Voron    # these vendors (+ OrcaFilamentLibrary)
#
# The output is generated and git-ignored, like the engine binary it goes with. Whether
# the curated subset is committed or shipped with the binary release is open (roadmap M1).
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

SRC="$PROJECT_ROOT/build/profiles/$ORCA_TAG"
DEST="$PROJECT_ROOT/Sources/SlicerKitOrca/OrcaResources"
[ -d "$SRC/profiles" ] || { log_error "No profiles in $SRC (build-core.sh, step 19)."; exit 1; }

VENDORS=("$@")
[ ${#VENDORS[@]} -eq 0 ] && VENDORS=(Creality)
VENDORS+=(OrcaFilamentLibrary)   # other vendors' filaments inherit from it

log_step "Bundling profiles: ${VENDORS[*]}"
rm -rf "$DEST"
mkdir -p "$DEST/profiles"
cp -R "$SRC/info" "$SRC/flush" "$SRC/VERSION" "$DEST/"
for vendor in "${VENDORS[@]}"; do
    if [ ! -f "$SRC/profiles/$vendor.json" ]; then
        log_error "No vendor bundle named $vendor in $SRC/profiles"
        exit 1
    fi
    cp "$SRC/profiles/$vendor.json" "$DEST/profiles/"
    cp -R "$SRC/profiles/$vendor" "$DEST/profiles/"
done
log_ok "$DEST ($(du -sh "$DEST" | cut -f1), $(find "$DEST/profiles" -name '*.json' | wc -l | tr -d ' ') files)"
