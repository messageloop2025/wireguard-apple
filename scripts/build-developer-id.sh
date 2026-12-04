#!/bin/bash
#
# 构建 + Developer ID 签名 + 公证 + staple WireGuard（packet tunnel 以 System Extension 形式分发）。
#
# 必填环境变量：
#   DEVELOPMENT_TEAM  Apple Team ID（10 位）
#   APP_ID_MACOS      主 App bundle id，例如 com.example.wireguard
# 可选：
#   APP_ID_IOS        默认等于 APP_ID_MACOS
#   NOTARY_PROFILE    notarytool 的 keychain profile 名；为空则跳过公证
#   BUILD_DIR         默认 ./build
#   SKIP_NOTARIZE     设为 1 时跳过公证
#
set -euo pipefail
cd "$(dirname "$0")/.."

: "${DEVELOPMENT_TEAM:?请设置 DEVELOPMENT_TEAM（Apple Team ID）}"
: "${APP_ID_MACOS:?请设置 APP_ID_MACOS（例如 com.example.wireguard）}"
APP_ID_IOS="${APP_ID_IOS:-$APP_ID_MACOS}"
BUILD_DIR="${BUILD_DIR:-build}"
CONFIG=Release
APP="$BUILD_DIR/Build/Products/$CONFIG/WireGuard.app"
EXT="$(/bin/ls -d "$APP"/Contents/Library/SystemExtensions/*.systemextension 2>/dev/null | head -1)"

if ! command -v go >/dev/null 2>&1; then
  for c in "$HOME/go-toolchain/go/bin" /usr/local/go/bin /opt/homebrew/bin; do
    if [ -x "$c/go" ]; then export PATH="$c:$PATH"; break; fi
  done
fi
command -v go >/dev/null 2>&1 || { echo "错误：找不到 go" >&2; exit 1; }

echo "==> 构建 $APP_ID_MACOS（team $DEVELOPMENT_TEAM，$CONFIG）"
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

echo "==> 校验 Bundle 结构"
[ -d "$APP" ] || { echo "错误：没有生成 $APP" >&2; exit 1; }
[ -d "$EXT" ] || { echo "错误：系统扩展未嵌入 $EXT" >&2; exit 1; }

echo "==> 校验签名"
codesign --verify --deep --strict --verbose=2 "$APP"

APP_TEAM="$(codesign -dv --verbose=4 "$APP" 2>&1 | awk -F= '/^TeamIdentifier/{print $2}')"
EXT_TEAM="$(codesign -dv --verbose=4 "$EXT" 2>&1 | awk -F= '/^TeamIdentifier/{print $2}')"
echo "    app team : ${APP_TEAM:-none}"
echo "    ext team : ${EXT_TEAM:-none}"
[ "$APP_TEAM" = "$DEVELOPMENT_TEAM" ] || { echo "错误：app 签名 team 不符" >&2; exit 1; }
[ "$EXT_TEAM" = "$DEVELOPMENT_TEAM" ] || { echo "错误：扩展签名 team 不符" >&2; exit 1; }

echo "==> 校验 entitlements"
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "system-extension.install" \
  && echo "    [ok] app: system-extension.install" \
  || { echo "错误：app 缺 system-extension.install" >&2; exit 1; }
codesign -d --entitlements :- "$EXT" 2>/dev/null | grep -q "packet-tunnel-provider-systemextension" \
  && echo "    [ok] ext: packet-tunnel-provider-systemextension" \
  || { echo "错误：扩展缺 Network Extension entitlement" >&2; exit 1; }

# ---- 公证 ----
if [ "${SKIP_NOTARIZE:-0}" = "1" ] || [ -z "${NOTARY_PROFILE:-}" ]; then
  echo "==> 跳过公证（NOTARY_PROFILE 未设置或 SKIP_NOTARIZE=1）"
else
  echo "==> 打包并公证"
  mkdir -p dist
  ZIP="dist/WireGuard-$CONFIG.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl -a -vvv -t exec "$APP"
fi

# ---- 分发产物 ----
mkdir -p dist
DIST_ZIP="dist/WireGuard-$CONFIG.zip"
ditto -c -k --keepParent "$APP" "$DIST_ZIP"

echo
echo "==> 完成"
echo "    app : $APP"
echo "    zip : $DIST_ZIP"
echo "    首次安装后需在「系统设置 → 通用 → 登录项与扩展」批准扩展"
