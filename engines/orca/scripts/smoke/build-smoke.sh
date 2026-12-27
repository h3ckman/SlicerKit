#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build SKOrcaSmoke.app, a tiny iOS app that slices a cube through the engine's C ABI
# (SKOrcaSmoke.swift), with build/<slice>/OrcaEngineCore.framework (scripts/build-engine.sh)
# embedded.
#
#   scripts/smoke/build-smoke.sh                 # simulator
#   scripts/smoke/build-smoke.sh ios             # device (sign it yourself to install)
#
# run-smoke.sh builds it, runs it on a simulator of its own and checks the result. By hand
# (simulator):
#   xcrun simctl install booted build/smoke/ios-simulator/SKOrcaSmoke.app
#   xcrun simctl launch --console booted io.github.h3ckman.slicerkit.orcasmoke
# It prints its checks and writes them to Documents/smoke.txt in its container.
set -euo pipefail
SMOKE="$(cd "$(dirname "$0")" && pwd)"
ENGINE="$(cd "$SMOKE/../.." && pwd)"
SLICE="${1:-ios-simulator}"
case "$SLICE" in
    ios)           SDK=iphoneos;        TRIPLE_SUFFIX="";           PLATFORM_NAME=iPhoneOS ;;
    ios-simulator) SDK=iphonesimulator; TRIPLE_SUFFIX="-simulator"; PLATFORM_NAME=iPhoneSimulator ;;
    *) echo "Unknown slice $SLICE (ios or ios-simulator)" >&2; exit 1 ;;
esac
TARGET="$(plutil -extract toolchain.deployment_target.ios raw -o - "$ENGINE/engine.lock.json")"
FRAMEWORKS="$ENGINE/build/$SLICE"
[ -d "$FRAMEWORKS/OrcaEngineCore.framework" ] || { echo "No $FRAMEWORKS/OrcaEngineCore.framework (scripts/build-engine.sh)." >&2; exit 1; }

APP="$ENGINE/build/smoke/$SLICE/SKOrcaSmoke.app"
rm -rf "$APP"; mkdir -p "$APP/Frameworks"

xcrun --sdk "$SDK" swiftc -parse-as-library -swift-version 5 -O \
    -target "arm64-apple-ios$TARGET$TRIPLE_SUFFIX" -I "$SMOKE/SKOrcaABI" -F "$FRAMEWORKS" \
    "$SMOKE/SKOrcaSmoke.swift" -o "$APP/SKOrcaSmoke" \
    -framework OrcaEngineCore -Xlinker -rpath -Xlinker @executable_path/Frameworks
cp -R "$FRAMEWORKS/OrcaEngineCore.framework" "$APP/Frameworks/"

cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.h3ckman.slicerkit.orcasmoke</string>
  <key>CFBundleName</key><string>SKOrcaSmoke</string>
  <key>CFBundleExecutable</key><string>SKOrcaSmoke</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM_NAME</string></array>
  <key>MinimumOSVersion</key><string>$TARGET</string>
  <key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
  <key>UILaunchScreen</key><dict/>
  <key>UIApplicationSceneManifest</key><dict>
    <key>UIApplicationSupportsMultipleScenes</key><true/>
  </dict>
  <key>UIFileSharingEnabled</key><true/>
</dict></plist>
PLIST

# The simulator only runs signed arm64 code; ad hoc is enough there.
if [ "$SLICE" = "ios-simulator" ]; then
    codesign --force --sign - "$APP/Frameworks/OrcaEngineCore.framework" >/dev/null
    codesign --force --sign - "$APP" >/dev/null
fi
echo "$APP ($(du -sh "$APP" | cut -f1); engine $(du -h "$APP/Frameworks/OrcaEngineCore.framework/OrcaEngineCore" | cut -f1))"
