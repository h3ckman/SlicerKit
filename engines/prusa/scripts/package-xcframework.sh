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

rm -rf "$XCFW" "$ZIP" "$ZIP.sha256"
xcodebuild -create-xcframework "${ARGS[@]}" -output "$XCFW"
# xcodebuild can print an error and still exit 0, so check the result.
[ -f "$XCFW/Info.plist" ] || { echo "The XCFramework was not created." >&2; exit 1; }

if [ -n "${SK_SIGN_IDENTITY:-}" ]; then
    # Xcode verifies signed XCFrameworks and alerts when the signer changes.
    codesign --timestamp -v --sign "$SK_SIGN_IDENTITY" "$XCFW"
fi

(cd "$BUILD" && ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent \
    PrusaEngineCore.xcframework PrusaEngineCore.xcframework.zip)
# Everyone can read a published engine, so no file in it may name a folder of the Mac that built it
# (its path has the account's name). And the zip has no side files (._name), which hold a file's
# macOS attributes: SwiftPM leaves them in the framework, whose signature is broken then.
# grep exits with 1 when it finds nothing.
CHECKOUT="$(cd "$BUILD/../../.." && pwd)"
named="$(grep -rlaF -e "/Users/" -e "$CHECKOUT/" "$XCFW")" || [ $? -eq 1 ]
entries="$(unzip -Z1 "$ZIP")" || { echo "The zip can't be read, so it can't be checked." >&2; rm -f "$ZIP"; exit 1; }
side_files="$(grep -cE '(^|/)\._' <<< "$entries")" || [ $? -eq 1 ]
[ -z "$named" ] || printf 'These files name a folder of this Mac:\n%s\n' "$named" >&2
[ "$side_files" -eq 0 ] || echo "The zip has $side_files side files (._name), and should have none." >&2
if [ -n "$named" ] || [ "$side_files" -ne 0 ]; then
    rm "$ZIP"
    exit 1
fi

# SwiftPM's binaryTarget checksum is the SHA-256 of the zip.
CHECKSUM=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
echo "$CHECKSUM" > "$ZIP.sha256"

echo "XCFramework: $XCFW ($(du -sh "$XCFW" | cut -f1))"
echo "Zip:         $ZIP ($(du -h "$ZIP" | cut -f1))"
echo "Checksum:    $CHECKSUM"
