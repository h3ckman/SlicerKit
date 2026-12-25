#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The SlicerKit version in the source (SlicerKitInfo.version), which every slice records.
#   scripts/release-version.sh read [<file>]             prints it
#   scripts/release-version.sh write <X.Y.Z> [<file>]    sets it
# <file> is Sources/SlicerKit/SlicerKit.swift unless named. The Release workflow writes the version
# it publishes, then reads it back from the release commit (docs/ci.md).
set -euo pipefail

usage() { echo "usage: $0 read [<file>] | write <X.Y.Z> [<file>]" >&2; exit 2; }
default="$(cd "$(dirname "$0")/.." && pwd)/Sources/SlicerKit/SlicerKit.swift"
line='^( *package static let version = ")([^"]*)(")$'

read_version() {
    local versions
    versions="$(sed -nE "s/$line/\\2/p" "$1")"
    if [ -z "$versions" ] || [ "$(printf '%s\n' "$versions" | wc -l)" -ne 1 ]; then
        echo "error: $1 needs exactly one line: package static let version = \"X.Y.Z\"" >&2
        return 1
    fi
    printf '%s\n' "$versions"
}

case "${1:-}" in
    read)
        [ $# -le 2 ] || usage
        read_version "${2:-$default}"
        ;;
    write)
        [ $# -ge 2 ] && [ $# -le 3 ] || usage
        version="$2" file="${3:-$default}"
        [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: '$version' isn't MAJOR.MINOR.PATCH" >&2; exit 1; }
        read_version "$file" >/dev/null
        edited="$(mktemp)"
        trap 'rm -f "$edited"' EXIT
        sed -E "s/$line/\\1$version\\3/" "$file" > "$edited"
        cat "$edited" > "$file"
        ;;
    *) usage ;;
esac
