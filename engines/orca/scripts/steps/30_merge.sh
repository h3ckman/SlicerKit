#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SlicerKit engine build step (new in SlicerKit).
# Merge libslic3r, every static library it needs, and the ABI shim into one
# libOrcaEngineCore.a for this slice, so apps link a single binary.
# The library list for each Orca tag is scripts/lib/libs-<tag>.txt.
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"

LIST="$PROJECT_ROOT/scripts/lib/libs-$ORCA_TAG.txt"
if [ ! -f "$LIST" ]; then
    log_error "No library list for $ORCA_TAG ($LIST). Write it while porting (docs/orca-patches.md)."
    exit 1
fi

log_step "Merging static libraries for $ORCA_TAG"
LIBS=()
MISSING=0
while IFS= read -r line; do
    line="${line%%#*}"; line="${line//[[:space:]]/}"
    [ -z "$line" ] && continue
    case "$line" in
        orca:*)    path="$ORCA_PREFIX/lib/${line#orca:}" ;;
        sysroot:*) path="$IOS_SYSROOT/lib/${line#sysroot:}" ;;
        *) log_error "Bad entry in $LIST: $line"; exit 1 ;;
    esac
    if [ -f "$path" ]; then
        LIBS+=("$path")
    else
        log_error "Missing: $path"
        MISSING=1
    fi
done < "$LIST"
[ "$MISSING" -eq 0 ] || exit 1

if [ -f "$SK_OUT/libsk_shim.a" ]; then
    LIBS=("$SK_OUT/libsk_shim.a" "${LIBS[@]}")
else
    log_warn "No ABI shim library yet (step 17); merging the engine alone."
fi

mkdir -p "$SK_OUT"
libtool -static -no_warning_for_no_symbols -o "$SK_OUT/libOrcaEngineCore.a.tmp" "${LIBS[@]}"
mv "$SK_OUT/libOrcaEngineCore.a.tmp" "$SK_OUT/libOrcaEngineCore.a"

MEMBERS=$(ar -t "$SK_OUT/libOrcaEngineCore.a" | wc -l | tr -d ' ')
SIZE=$(du -h "$SK_OUT/libOrcaEngineCore.a" | cut -f1)
log_ok "${#LIBS[@]} libraries → $SK_OUT/libOrcaEngineCore.a ($MEMBERS objects, $SIZE)"
