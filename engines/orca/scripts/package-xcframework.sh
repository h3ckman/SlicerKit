#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Package the merged per-slice libraries as build/OrcaEngineCore.xcframework,
# zip it for a GitHub release, and print the SwiftPM checksum.
#
#   scripts/package-xcframework.sh            # every slice built so far
#   SK_SIGN_IDENTITY="Apple Distribution: …"  # optional: sign the XCFramework
#
# Package.swift uses build/OrcaEngineCore.xcframework automatically when it exists.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
XCFW="$BUILD/OrcaEngineCore.xcframework"
ZIP="$BUILD/OrcaEngineCore.xcframework.zip"
HEADERS="$ROOT/shim/include"

ARGS=()
for slice in ios ios-simulator macos; do
    lib="$BUILD/slices/$slice/libOrcaEngineCore.a"
    [ -f "$lib" ] || continue
    ARGS+=(-library "$lib")
    if [ -d "$HEADERS" ] && [ -n "$(ls -A "$HEADERS")" ]; then
        ARGS+=(-headers "$HEADERS")
    fi
    echo "  + $slice"
done
if [ ${#ARGS[@]} -eq 0 ]; then
    echo "No merged libraries in $BUILD/slices/*/ — run scripts/build-core.sh first." >&2
    exit 1
fi
[ -d "$HEADERS" ] && [ -n "$(ls -A "$HEADERS")" ] || echo "  ⚠ shim/include is empty: the XCFramework carries no entry header or module map yet."

rm -rf "$XCFW" "$ZIP"
xcodebuild -create-xcframework "${ARGS[@]}" -output "$XCFW"
# xcodebuild can print an error and still exit 0, so check the result.
[ -f "$XCFW/Info.plist" ] || { echo "XCFramework was not created" >&2; exit 1; }

if [ -n "${SK_SIGN_IDENTITY:-}" ]; then
    # Xcode verifies signed XCFrameworks and alerts when the signer changes.
    codesign --timestamp -v --sign "$SK_SIGN_IDENTITY" "$XCFW"
fi

(cd "$BUILD" && ditto -c -k --keepParent OrcaEngineCore.xcframework OrcaEngineCore.xcframework.zip)
# SwiftPM's binaryTarget checksum is the SHA-256 of the zip.
CHECKSUM=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
echo "$CHECKSUM" > "$ZIP.sha256"

echo "XCFramework: $XCFW ($(du -sh "$XCFW" | cut -f1))"
echo "Zip:         $ZIP ($(du -h "$ZIP" | cut -f1))"
echo "Checksum:    $CHECKSUM"
