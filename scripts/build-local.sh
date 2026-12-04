#!/bin/bash
#
# 本地未签名构建：只用来验证代码能编译、跑 UI 调试。
# 产物没有签名，不能直接安装运行；要安装请用 scripts/build-developer-id.sh。
#
# 用法：./scripts/build-local.sh [Debug|Release]
#
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-Debug}"
DD="${BUILD_DIR:-build-local}"
TEAM="${DEVELOPMENT_TEAM:-ABCDE12345}"
APP_ID="${APP_ID_MACOS:-com.example.wireguard}"

# wireguard-go 需要 Go 工具链
if ! command -v go >/dev/null 2>&1; then
  for c in "$HOME/go-toolchain/go/bin" /usr/local/go/bin /opt/homebrew/bin; do
    if [ -x "$c/go" ]; then export PATH="$c:$PATH"; break; fi
  done
fi
if ! command -v go >/dev/null 2>&1; then
  echo "错误：找不到 go。wireguard-go 需要 Go 工具链（brew install go）。" >&2
  exit 1
fi

echo "==> 构建 WireGuardmacOS（$CONFIG，未签名）"
xcodebuild \
  -project WireGuard.xcodeproj \
  -scheme WireGuardmacOS \
  -configuration "$CONFIG" \
  -derivedDataPath "$DD" \
  DEVELOPMENT_TEAM="$TEAM" \
  APP_ID_MACOS="$APP_ID" \
  APP_ID_IOS="${APP_ID_IOS:-$APP_ID}" \
  CODE_SIGNING_ALLOWED=NO \
  build

APP="$DD/Build/Products/$CONFIG/WireGuard.app"
EXT="$(/bin/ls -d "$APP"/Contents/Library/SystemExtensions/*.systemextension 2>/dev/null | head -1)"
echo
echo "产物：$APP"
if [ -d "$EXT" ]; then
  echo "系统扩展：$EXT"
else
  echo "错误：产物里没有系统扩展" >&2
  exit 1
fi
echo "提示：未签名，仅用于编译验证。安装请运行 ./scripts/build-developer-id.sh"
