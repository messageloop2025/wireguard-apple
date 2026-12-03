#!/bin/bash
# Developer ID 签名 + 公证（非 App Store 分发）
#
# 用法：./sign-and-notarize.sh
# 前置：已用 xcodebuild CODE_SIGNING_ALLOWED=NO 构建出 BUILD_DIR/WireGuard.app
set -euo pipefail

BUILD_DIR="${BUILD_DIR:-/tmp/wgsign/Build/Products/Release}"
REPO="$(cd "$(dirname "$0")" && pwd)"
APP="$BUILD_DIR/WireGuard.app"
NE="$APP/Contents/Library/SystemExtensions/WireGuardNetworkExtension.systemextension"
HELPER="$APP/Contents/Library/LoginItems/WireGuardLoginItemHelper.app"

IDENTITY="${IDENTITY:-814EF3E9560C6992BF9DDF52C85217FD12F592E4}"   # Developer ID Application: ...(ZTQX2A3VY8)
TEAM_ID="${TEAM_ID:-ZTQX2A3VY8}"
APP_ID="${APP_ID:-com.xinantiantu.wireguard}"

PROFILE_DIR="$HOME/Library/MobileDevice/Provisioning Profiles"
PROFILE_APP="${PROFILE_APP:-$PROFILE_DIR/ed6247ea-8724-48ee-9f2e-90cbcdb5ce16.provisionprofile}"  # WireGuard Main App Developer ID
PROFILE_NE="${PROFILE_NE:-$PROFILE_DIR/47eb8c32-9796-49ff-8a47-66d35baadce1.provisionprofile}"    # WireGuard NE Developer ID

NOTARY_KEY="${NOTARY_KEY:-$HOME/DeveloperID/AuthKey_4KWRDD4932.p8}"
NOTARY_KEY_ID="${NOTARY_KEY_ID:-4KWRDD4932}"
NOTARY_ISSUER="${NOTARY_ISSUER:-99b714a8-bf35-4de2-a790-6e8bf8f9dc99}"

KEYCHAIN="${KEYCHAIN:-$HOME/DeveloperID/mint-sign.keychain}"
KEYCHAIN_PASS_FILE="${KEYCHAIN_PASS_FILE:-$HOME/DeveloperID/.keychain-pass}"

OUT_DIR="$REPO/dist"
mkdir -p "$OUT_DIR/ent"

# codesign 通过 SSH 会话访问私钥时，签名钥匙串必须已解锁并放行 codesign。
# 未解锁时表现为 errSecInternalComponent。密码只从文件读取，不回显。
unlock_signing_keychain() {
  [ -f "$KEYCHAIN" ] && [ -f "$KEYCHAIN_PASS_FILE" ] || return 0
  local pass
  pass="$(cat "$KEYCHAIN_PASS_FILE")"
  security unlock-keychain -p "$pass" "$KEYCHAIN" >/dev/null 2>&1 || true
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$KEYCHAIN" >/dev/null 2>&1 || true
  unset pass
}

expand_ent() { # src dst
  sed -e "s/\$(APP_ID_MACOS)/$APP_ID/g" -e "s/\$(DEVELOPMENT_TEAM)/$TEAM_ID/g" "$1" > "$2"
}

sign() { # path entitlements
  unlock_signing_keychain
  codesign --force --sign "$IDENTITY" --options runtime --timestamp \
           --entitlements "$2" --generate-entitlement-der "$1"
}

echo "==> 解锁签名钥匙串"
unlock_signing_keychain
security find-identity -v -p codesigning "$KEYCHAIN" | tail -2

echo "==> 展开 entitlements"
expand_ent "$REPO/Sources/WireGuardApp/UI/macOS/WireGuard.entitlements" "$OUT_DIR/ent/app.plist"
expand_ent "$REPO/Sources/WireGuardNetworkExtension/WireGuardNetworkExtension_macOS.entitlements" "$OUT_DIR/ent/ne.plist"
expand_ent "$REPO/Sources/WireGuardApp/UI/macOS/LoginItemHelper/LoginItemHelper.entitlements" "$OUT_DIR/ent/helper.plist"

echo "==> 嵌入 provisioning profile"
cp -f "$PROFILE_NE" "$NE/Contents/embedded.provisionprofile"
cp -f "$PROFILE_APP" "$APP/Contents/embedded.provisionprofile"

echo "==> 签名 system extension"
sign "$NE" "$OUT_DIR/ent/ne.plist"
echo "==> 签名 login item helper"
sign "$HELPER" "$OUT_DIR/ent/helper.plist"
echo "==> 签名主 App"
sign "$APP" "$OUT_DIR/ent/app.plist"

echo "==> 本地校验"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "--- 主 App 签名信息 ---"
codesign -dvv "$APP" 2>&1 | sed -n '1,12p'
echo "--- NE 签名信息 ---"
codesign -dvv "$NE" 2>&1 | sed -n '1,10p'

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
STAMP=$(date +%Y%m%d-%H%M%S)
ZIP="$OUT_DIR/WireGuard-$VERSION-DeveloperID-$STAMP.zip"
DITTO_ZIP="$OUT_DIR/WireGuard-$VERSION-DeveloperID-$STAMP-notarized.zip"

echo "==> 打包（公证用） $ZIP"
ditto -c -k --keepParent --sequesterRsrc "$APP" "$ZIP"

echo "==> 提交公证（notarytool，等待结果）"
xcrun notarytool submit "$ZIP" \
  --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" \
  --wait --timeout 30m

echo "==> staple"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

echo "==> Gatekeeper 评估"
spctl -a -vvv -t exec "$APP" || echo "spctl 非零（若已 staple 通常应 accepted）"

echo "==> 重新打包（含 ticket） $DITTO_ZIP"
ditto -c -k --keepParent --sequesterRsrc "$APP" "$DITTO_ZIP"

echo "==> 完成"
ls -lh "$DITTO_ZIP"
