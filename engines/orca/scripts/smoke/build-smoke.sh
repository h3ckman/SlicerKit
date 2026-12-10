#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Build SKOrcaSmoke.app, a tiny iOS app that slices a cube through the engine's C ABI
# (SKOrcaSmoke.swift), against build/slices/<slice>/libOrcaEngineCore.a.
#
#   scripts/smoke/build-smoke.sh                 # simulator slice
#   scripts/smoke/build-smoke.sh ios             # device slice (sign it yourself to install)
#
# Then install and launch it (simulator):
#   xcrun simctl install booted build/smoke/ios-simulator/SKOrcaSmoke.app
#   xcrun simctl launch --console booted io.github.h3ckman.slicerkit.orcasmoke
# It prints its checks and writes them to Documents/smoke.txt in its container.
# Bundles the Creality and OrcaFilamentLibrary profiles from build/profiles (step 19).
set -euo pipefail
SMOKE="$(cd "$(dirname "$0")" && pwd)"
SK_SLICE="${1:-ios-simulator}"
# shellcheck source=../lib/common.sh
source "$SMOKE/../lib/common.sh"

LIB="$SK_OUT/libOrcaEngineCore.a"
PROFILES="$PROJECT_ROOT/build/profiles/$ORCA_TAG"
[ -f "$LIB" ] || { log_error "No $LIB yet (build-core.sh, steps 17 and 18)."; exit 1; }
[ -d "$PROFILES/profiles" ] || { log_error "No profiles in $PROFILES (build-core.sh, step 19)."; exit 1; }

APP="$PROJECT_ROOT/build/smoke/$SK_SLICE/SKOrcaSmoke.app"
rm -rf "$APP"; mkdir -p "$APP/OrcaResources/profiles"
case "$SK_SLICE" in ios) PLATFORM_NAME=iPhoneOS ;; *) PLATFORM_NAME=iPhoneSimulator ;; esac

log_step "Compiling SKOrcaSmoke"
xcrun --sdk "$IOS_SDK" swiftc -parse-as-library -swift-version 5 -O \
    -target "$IOS_TARGET_TRIPLE" -I "$SMOKE/SKOrcaABI" \
    "$SMOKE/SKOrcaSmoke.swift" -o "$APP/SKOrcaSmoke" \
    "$LIB" -lc++ -liconv -framework Foundation -framework CoreFoundation -framework ModelIO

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
  <key>MinimumOSVersion</key><string>$DEPLOYMENT_TARGET</string>
  <key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
  <key>UILaunchScreen</key><dict/>
  <key>UIApplicationSceneManifest</key><dict>
    <key>UIApplicationSupportsMultipleScenes</key><true/>
  </dict>
  <key>UIFileSharingEnabled</key><true/>
</dict></plist>
PLIST

cp -R "$PROFILES/info" "$PROFILES/flush" "$APP/OrcaResources/"
for vendor in Creality OrcaFilamentLibrary; do
    cp "$PROFILES/profiles/$vendor.json" "$APP/OrcaResources/profiles/"
    cp -R "$PROFILES/profiles/$vendor" "$APP/OrcaResources/profiles/"
done
# The simulator only runs signed arm64 apps; ad hoc is enough there.
[ "$SK_SLICE" = "ios-simulator" ] && codesign --force --sign - "$APP" >/dev/null
log_ok "$APP ($(du -sh "$APP" | cut -f1); executable $(du -h "$APP/SKOrcaSmoke" | cut -f1))"
