#!/bin/bash
#
# 安装后自检：bundle 结构、签名、entitlements、Gatekeeper、系统扩展状态。
# 用法：./scripts/verify-install.sh [App 路径]   默认 /Applications/WireGuard.app
#
set -uo pipefail
APP="${1:-/Applications/WireGuard.app}"
EXT_PATH="$(/bin/ls -d "$APP"/Contents/Library/SystemExtensions/*.systemextension 2>/dev/null | head -1)"
FAIL=0

echo "== 1. Bundle 结构"
if [ -d "$APP" ]; then echo "  [ok] $APP"; else echo "  [!!] 找不到 $APP"; exit 1; fi
if [ -d "$EXT_PATH" ]; then echo "  [ok] 已嵌入系统扩展"; else echo "  [!!] 缺少系统扩展"; FAIL=1; fi
if ls "$APP"/Contents/PlugIns/*.appex >/dev/null 2>&1; then
  echo "  [!!] 仍有旧的 Contents/PlugIns/*.appex"; FAIL=1
else
  echo "  [ok] 没有旧的 appex"
fi

echo "== 2. 签名"
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/  /'
codesign --verify --deep --strict "$APP" >/dev/null 2>&1 \
  && echo "  [ok] codesign 校验通过" || { echo "  [!!] codesign 校验失败"; FAIL=1; }

APP_TEAM="$(codesign -dv --verbose=4 "$APP" 2>&1 | awk -F= '/^TeamIdentifier/{print $2}')"
EXT_TEAM="$(codesign -dv --verbose=4 "$EXT_PATH" 2>&1 | awk -F= '/^TeamIdentifier/{print $2}')"
echo "  app TeamIdentifier : ${APP_TEAM:-<无>}"
echo "  ext TeamIdentifier : ${EXT_TEAM:-<无>}"
if [ -n "$APP_TEAM" ] && [ "$APP_TEAM" != "not set" ] && [ "$APP_TEAM" = "$EXT_TEAM" ]; then
  echo "  [ok] 两者 TeamIdentifier 一致"
else
  echo "  [!!] TeamIdentifier 缺失或不一致"; FAIL=1
fi

echo "== 3. Entitlements"
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "system-extension.install" \
  && echo "  [ok] app 有 system-extension.install" \
  || { echo "  [!!] app 缺 system-extension.install"; FAIL=1; }
codesign -d --entitlements :- "$EXT_PATH" 2>/dev/null | grep -q "packet-tunnel-provider-systemextension" \
  && echo "  [ok] 扩展有 packet-tunnel-provider-systemextension" \
  || { echo "  [!!] 扩展缺 Network Extension entitlement"; FAIL=1; }

echo "== 4. Gatekeeper"
spctl -a -vvv -t exec "$APP" 2>&1 | sed 's/^/  /'

echo "== 5. 系统扩展状态"
if systemextensionsctl list 2>/dev/null | grep -qi "wireguard"; then
  systemextensionsctl list 2>/dev/null | grep -i "wireguard" | sed 's/^/  /'
  echo "  （需为 [activated enabled]）"
else
  echo "  [!!] 未看到 WireGuard 系统扩展；请打开一次 App 并在系统设置中批准"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "检查通过"
else
  echo "存在失败项（见上）"
  exit 1
fi
