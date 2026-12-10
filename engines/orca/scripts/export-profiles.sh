#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Stage the profiles OrcaEngineCore.framework bundles from an OrcaSlicer checkout in
# build/OrcaResources: the data files libslic3r reads while slicing
# (info/, flush/) and whole vendor bundles, so every inherits chain resolves.
#
#   scripts/export-profiles.sh <orca checkout>                        # Creality + OrcaFilamentLibrary
#   scripts/export-profiles.sh <orca checkout> Creality Prusa Voron   # these vendors (+ OrcaFilamentLibrary)
#
# scripts/build-engine.sh runs it with the fork it builds, and the framework build copies
# the folder into the framework, so a release carries the engine and its data together.
set -euo pipefail
ENGINE="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${1:?usage: export-profiles.sh <orca checkout> [vendor ...]}"
shift
SRC="$SOURCE/resources"
DEST="$ENGINE/build/OrcaResources"
[ -d "$SRC/profiles" ] || { echo "No profiles in $SRC" >&2; exit 1; }

VENDORS=("$@")
[ ${#VENDORS[@]} -eq 0 ] && VENDORS=(Creality)
VENDORS+=(OrcaFilamentLibrary)   # other vendors' filaments inherit from it

rm -rf "$DEST"
mkdir -p "$DEST/profiles"
cp -R "$SRC/info" "$SRC/flush" "$DEST/"
plutil -extract upstream.tag raw -o "$DEST/VERSION" "$ENGINE/engine.lock.json"
for vendor in "${VENDORS[@]}"; do
    [ -f "$SRC/profiles/$vendor.json" ] || { echo "No vendor bundle named $vendor in $SRC/profiles" >&2; exit 1; }
    cp "$SRC/profiles/$vendor.json" "$DEST/profiles/"
    # Only the JSON: bed models, textures and cover images are desktop UI assets.
    rsync -a --include='*/' --include='*.json' --exclude='*' --prune-empty-dirs \
        "$SRC/profiles/$vendor/" "$DEST/profiles/$vendor/"
done
echo "Profiles: ${VENDORS[*]} → $DEST ($(du -sh "$DEST" | cut -f1), $(find "$DEST/profiles" -name '*.json' | wc -l | tr -d ' ') files)"
