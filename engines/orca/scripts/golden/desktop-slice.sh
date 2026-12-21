#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Slices the conformance fixtures with the desktop OrcaSlicer's command line, for the golden
# tests (OrcaGoldenTests; ci.yml and apple.yml). Linux x86_64 only: it runs the release's AppImage.
#
#   desktop-slice.sh <fixtures folder> <output folder>
#
# <fixtures folder> is what `swift run conformance-fixtures --extended` writes: one folder of
# STL files per fixture. Each fixture is a golden case in Tests/Golden/baselines.json, sliced
# with that case's profiles and overrides, and becomes <output folder>/<fixture id>.gcode. The
# desktop build is the one desktop.json pins, which must be the OrcaSlicer release
# engine.lock.json names. Needs curl, git, jq, and xvfb-run.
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

# The same profiles and overrides OrcaGoldenTests uses: the golden cases.
cases="$orca/Tests/Golden/baselines.json"
printer=$(jq -r .printer "$cases")
bed_type=$(jq -r '.overrides.curr_bed_type' "$cases")
if [ "$(jq -r '.overrides | keys | join(",")' "$cases")" != curr_bed_type ]; then
    echo "baselines.json overrides more than curr_bed_type for every case; teach desktop-slice.sh to pass it" >&2
    exit 1
fi

work="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/orca-desktop"
mkdir -p "$work"
if [ ! -x "$work/squashfs-root/AppRun" ]; then
    curl -fsSL -o "$work/$asset" "https://github.com/OrcaSlicer/OrcaSlicer/releases/download/$tag/$asset"
    echo "$sha  $work/$asset" | shasum -a 256 -c -
    chmod +x "$work/$asset"
    (cd "$work" && "./$asset" --appimage-extract >/dev/null)
fi
app="$work/squashfs-root/AppRun"

# Release builds keep their system profiles in a binary cache (<vendor>.opc), so the presets
# come from OrcaSlicer's source at the locked commit: the same files the engine bundles. The
# command line resolves a system preset from its vendor's manifest and folder, so both
# vendors come whole (filaments inherit from OrcaFilamentLibrary).
commit=$(jq -r .upstream.commit "$orca/engine.lock.json")
source="$work/source"
if [ "$(git -C "$source" rev-parse HEAD 2>/dev/null)" != "$commit" ]; then
    rm -rf "$source"
    git init -q "$source"
    git -C "$source" remote add origin https://github.com/OrcaSlicer/OrcaSlicer.git
    git -C "$source" sparse-checkout set --no-cone \
        /resources/profiles/Creality.json /resources/profiles/Creality/ \
        /resources/profiles/OrcaFilamentLibrary.json /resources/profiles/OrcaFilamentLibrary/
    git -C "$source" fetch -q --depth 1 --filter=blob:none origin "$commit"
    git -C "$source" checkout -q FETCH_HEAD
fi
profiles="$source/resources/profiles"
printer_file="$profiles/Creality/machine/$printer.json"
[ -f "$printer_file" ] || { echo "No preset file $printer_file at OrcaSlicer $commit" >&2; exit 1; }

status=0
for folder in "$fixtures"/*/; do
    id=$(basename "$folder")
    models=("$folder"*.stl)
    case_json=$(jq -c --arg id "$id" '.filament as $f | .cases[] | select(.id == $id) | .filament //= $f' "$cases")
    if [ -z "$case_json" ]; then
        echo "::error::$id isn't a case in baselines.json"
        status=1
        continue
    fi
    process=$(jq -r .process <<< "$case_json")
    filament=$(jq -r .filament <<< "$case_json")
    process_file="$profiles/Creality/process/$process.json"
    filament_file="$profiles/OrcaFilamentLibrary/filament/$filament.json"
    for file in "$process_file" "$filament_file"; do
        [ -f "$file" ] || { echo "No preset file $file at OrcaSlicer $commit" >&2; exit 1; }
    done
    # A case's overrides are process settings: write them into the preset itself, so the
    # command line resolves it from its vendor folder as before. Undone after each case.
    git -C "$source" checkout -q -- resources/profiles
    overrides=$(jq -c '.overrides // {}' <<< "$case_json")
    if [ "$overrides" != "{}" ]; then
        jq --argjson o "$overrides" '. + $o' "$process_file" > "$work/process.json"
        mv "$work/process.json" "$process_file"
    fi
    rm -rf "$work/out/$id"
    mkdir -p "$work/out/$id"
    echo "== $id: ${#models[@]} model(s); $process + $overrides, $filament"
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
git -C "$source" checkout -q -- resources/profiles
exit $status
