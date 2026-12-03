#!/bin/bash
#
# Build, sign (Developer ID), notarize and staple WireGuard for macOS
# with the packet tunnel shipped as a System Extension.
#
# Required environment variables:
#   DEVELOPMENT_TEAM  Apple Team ID (10 chars)
#   APP_ID_MACOS      Bundle id of the app, e.g. com.example.wireguard
# Optional:
#   APP_ID_IOS        Defaults to APP_ID_MACOS
#   NOTARY_PROFILE    notarytool keychain profile (skip notarization if empty)
#   BUILD_DIR         Defaults to ./build
#
set -euo pipefail

: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM (Apple Team ID)}"
: "${APP_ID_MACOS:?Set APP_ID_MACOS (e.g. com.example.wireguard)}"
APP_ID_IOS="${APP_ID_IOS:-$APP_ID_MACOS}"
BUILD_DIR="${BUILD_DIR:-build}"
CONFIG=Release
APP="$BUILD_DIR/Build/Products/$CONFIG/WireGuard.app"
EXT="$APP/Contents/Library/SystemExtensions/WireGuardNetworkExtension.systemextension"

echo "==> Building $APP_ID_MACOS (team $DEVELOPMENT_TEAM)"
xcodebuild \
  -project WireGuard.xcodeproj \
  -scheme WireGuardmacOS \
  -configuration "$CONFIG" \
  -derivedDataPath "$BUILD_DIR" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  APP_ID_MACOS="$APP_ID_MACOS" \
  APP_ID_IOS="$APP_ID_IOS" \
  CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_IDENTITY="Developer ID Application" \
  OTHER_CODE_SIGN_FLAGS="--timestamp --options runtime" \
  -allowProvisioningUpdates \
  build

echo "==> Verifying bundle layout"
test -d "$APP" || { echo "App not found at $APP"; exit 1; }
test -d "$EXT" || { echo "System extension not embedded at $EXT"; exit 1; }
echo "app: $APP"
echo "system extension: $EXT"

echo "==> Codesign verification"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "com.apple.developer.system-extension.install" \
  && echo "OK: app has system-extension.install entitlement" \
  || echo "WARN: app entitlement missing com.apple.developer.system-extension.install"
codesign -d --entitlements :- "$EXT" 2>/dev/null | grep -q "packet-tunnel-provider" \
  && echo "OK: extension has packet-tunnel-provider entitlement" \
  || echo "WARN: extension entitlement missing packet-tunnel-provider"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Notarizing"
  ditto -c -k --keepParent "$APP" "$BUILD_DIR/WireGuard.zip"
  xcrun notarytool submit "$BUILD_DIR/WireGuard.zip" \
    --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  spctl -a -vvv -t exec "$APP"
else
  echo "==> Skipping notarization (NOTARY_PROFILE not set)"
fi

echo "==> Done"
