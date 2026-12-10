#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Point this checkout at another upstream release for a candidate build:
#   scripts/ci/use-upstream-version.sh v2.5.4 <commit>
# Updates engine.lock.json (upstream tag, commit) in the working tree. Without a commit,
# the same tag keeps its pinned commit and a different tag gets none (step 2 then only
# checks that the tag exists). When the release has no patch series or library list
# yet, starts from the newest existing ones, which is usually enough for a patch
# release; a series that no longer applies fails the build at step 2, and porting it
# is a human job (docs/orca-patches.md).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TAG="$1"; COMMIT="${2:-}"
cd "$ROOT"
PREFIX=$(jq -r '.upstream.tag_prefix // ""' engine.lock.json)

tmp=$(mktemp)
jq --arg tag "$TAG" --arg commit "$COMMIT" '
     (.upstream.tag == $tag) as $same
     | .upstream.commit = (if $commit != "" then $commit elif $same then .upstream.commit else null end)
     | .upstream.tag = $tag
     | .upstream.note = "candidate build"' \
   engine.lock.json > "$tmp" && mv "$tmp" engine.lock.json
echo "engine.lock.json → $TAG ${COMMIT:+($COMMIT)}"

# newest <d|f> <dir> <before> <after>: the newest "<before><tag><after>" entry in <dir>,
# compared by version with the tag prefix stripped.
newest() {
    local type="$1" dir="$2" before="$3" after="$4"
    find "$dir" -maxdepth 1 -type "$type" -name "${before}${PREFIX}*${after}" -print \
        | sed "s|^$dir/$before||; s|$after\$||" \
        | awk -v p="$PREFIX" '{ v = $0; if (p != "" && index(v, p) == 1) v = substr(v, length(p) + 1); print v "\t" $0 }' \
        | sort -V -k1,1 | tail -1 | cut -f2
}

if [ ! -d "patches/$TAG" ]; then
    FROM=$(newest d patches "" "")
    [ -n "$FROM" ] || { echo "No patch series to start from" >&2; exit 1; }
    cp -R "patches/$FROM" "patches/$TAG"
    echo "patches/$TAG ← copied from patches/$FROM (check it applies; step 2 will tell)"
fi
if [ ! -f "scripts/lib/libs-$TAG.txt" ]; then
    FROM=$(newest f scripts/lib "libs-" ".txt")
    [ -n "$FROM" ] || { echo "No library list to start from" >&2; exit 1; }
    cp "scripts/lib/libs-$FROM.txt" "scripts/lib/libs-$TAG.txt"
    echo "scripts/lib/libs-$TAG.txt ← copied from libs-$FROM.txt"
fi
