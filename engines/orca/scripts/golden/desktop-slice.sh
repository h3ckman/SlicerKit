#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Slices the conformance fixtures with the desktop OrcaSlicer's command line, for the golden
# tests (OrcaGoldenTests, orca-golden.yml). Linux x86_64 only: it runs the release's AppImage.
#
#   desktop-slice.sh <fixtures folder> <output folder>
#
# <fixtures folder> is what `swift run conformance-fixtures` writes: one folder of STL files
# per fixture. Each fixture becomes <output folder>/<fixture id>.gcode. The desktop build is
# the one desktop.json pins, which must be the OrcaSlicer release engine.lock.json names.
# Needs curl, jq, and xvfb-run.
set -euo pipefail
fixtures="$(cd "$1" && pwd)"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"
orca="$(cd "$here/../.." && pwd)"

tag=$(jq -r .tag "$here/desktop.json")
asset=$(jq -r .asset "$here/desktop.json")
sha=$(jq -r .sha256 "$here/desktop.json")
locked=$(jq -r .upstream.tag "$orca/engine.lock.json")
if [ "$tag" != "$locked" ]; then
    echo "desktop.json pins OrcaSlicer $tag, but engine.lock.json builds $locked; update desktop.json" >&2
    exit 1
fi

# The same profiles OrcaGoldenTests chooses, and the same override.
printer="Creality Ender-3 Pro 0.4 nozzle"
process="0.20mm Standard @Creality Ender3 Pro 0.4"
filament="Generic PLA @System"
bed_type="Textured PEI Plate"

work="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/orca-desktop"
mkdir -p "$work"
if [ ! -x "$work/squashfs-root/AppRun" ]; then
    curl -fsSL -o "$work/$asset" "https://github.com/OrcaSlicer/OrcaSlicer/releases/download/$tag/$asset"
    echo "$sha  $work/$asset" | shasum -a 256 -c -
    chmod +x "$work/$asset"
    (cd "$work" && "./$asset" --appimage-extract >/dev/null)
fi
app="$work/squashfs-root/AppRun"

# Release builds pack each vendor's profiles into <vendor>.opc (a ZIP package); a source
# tree has them as folders. Unpack the two vendors these presets come from.
packed="$work/profiles"
rm -rf "$packed"
mkdir -p "$packed"
for vendor in Creality OrcaFilamentLibrary; do
    archive=$(find "$work/squashfs-root" -name "$vendor.opc" | head -n 1)
    if [ -n "$archive" ]; then
        python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$archive" "$packed/$vendor"
    fi
done

# A preset's file by its "name".
profile() {
    local found
    found=$(grep -rlE --include='*.json' "\"name\": *\"$1\"" "$packed" "$work/squashfs-root" 2>/dev/null | head -n 1)
    if [ -z "$found" ]; then
        echo "No profile named \"$1\" in the AppImage. Unpacked vendor files:" >&2
        find "$packed" -maxdepth 3 2>/dev/null | head -n 40 >&2
        return 1
    fi
    echo "$found"
}
printer_file=$(profile "$printer")
process_file=$(profile "$process")
filament_file=$(profile "$filament")
echo "Profiles: $printer_file, $process_file, $filament_file"

status=0
for folder in "$fixtures"/*/; do
    id=$(basename "$folder")
    models=("$folder"*.stl)
    rm -rf "$work/out/$id"
    mkdir -p "$work/out/$id"
    echo "== $id: ${#models[@]} model(s)"
    if xvfb-run -a "$app" --slice 0 --arrange 1 --orient 0 \
        --load-settings "$printer_file;$process_file" \
        --load-filaments "$filament_file" \
        --curr-bed-type "$bed_type" \
        --outputdir "$work/out/$id" "${models[@]}" > "$work/out/$id.log" 2>&1 \
        && [ -f "$work/out/$id/plate_1.gcode" ]; then
        cp "$work/out/$id/plate_1.gcode" "$out/$id.gcode"
        echo "   $(wc -l < "$out/$id.gcode") lines"
    else
        echo "::error::The desktop app didn't slice $id"
        tail -40 "$work/out/$id.log"
        status=1
    fi
done
exit $status
