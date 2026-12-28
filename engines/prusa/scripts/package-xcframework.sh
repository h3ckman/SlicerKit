#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Package the per-slice frameworks (build/<slice>/PrusaEngineCore.framework, from
# scripts/build-engine.sh) as build/PrusaEngineCore.xcframework, zip it for a GitHub
# release, and print the SwiftPM checksum.
#
#   SK_SIGN_IDENTITY="Apple Distribution: …"  # optional: sign the XCFramework
#
# Package.swift uses build/PrusaEngineCore.xcframework automatically when it exists.
set -euo pipefail
BUILD="$(cd "$(dirname "$0")/.." && pwd)/build"
XCFW="$BUILD/PrusaEngineCore.xcframework"
ZIP="$XCFW.zip"

ARGS=()
for slice in ios ios-simulator macos; do
    framework="$BUILD/$slice/PrusaEngineCore.framework"
    if [ ! -f "$framework/PrusaEngineCore" ]; then
        echo "No $framework; build it first (scripts/build-engine.sh)." >&2
        exit 1
    fi
    ARGS+=(-framework "$framework")
    # The symbols build-engine.sh stripped from the binary, for crash reports.
    if [ -d "$BUILD/$slice/PrusaEngineCore.framework.dSYM" ]; then
        ARGS+=(-debug-symbols "$BUILD/$slice/PrusaEngineCore.framework.dSYM")
    fi
done

rm -rf "$XCFW" "$ZIP"
xcodebuild -create-xcframework "${ARGS[@]}" -output "$XCFW"
# xcodebuild can print an error and still exit 0, so check the result.
[ -f "$XCFW/Info.plist" ] || { echo "The XCFramework was not created." >&2; exit 1; }

if [ -n "${SK_SIGN_IDENTITY:-}" ]; then
    # Xcode verifies signed XCFrameworks and alerts when the signer changes.
    codesign --timestamp -v --sign "$SK_SIGN_IDENTITY" "$XCFW"
fi

(cd "$BUILD" && ditto -c -k --keepParent PrusaEngineCore.xcframework PrusaEngineCore.xcframework.zip)
# SwiftPM's binaryTarget checksum is the SHA-256 of the zip.
CHECKSUM=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
echo "$CHECKSUM" > "$ZIP.sha256"

echo "XCFramework: $XCFW ($(du -sh "$XCFW" | cut -f1))"
echo "Zip:         $ZIP ($(du -h "$ZIP" | cut -f1))"
echo "Checksum:    $CHECKSUM"
