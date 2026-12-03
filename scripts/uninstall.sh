#!/bin/bash
#
# 卸载 WireGuard，包括已安装的系统扩展。
# 用法：./scripts/uninstall.sh [TeamID] [App 路径]
#   TeamID 省略时从 App 签名里读。
#
set -uo pipefail

TEAM="${1:-}"
APP="${2:-/Applications/WireGuard.app}"

if [ ! -d "$APP" ]; then
  echo "找不到 $APP" >&2
  exit 1
fi

BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
EXT_ID="$BUNDLE_ID.network-extension"

if [ -z "$TEAM" ]; then
  TEAM="$(codesign -dv --verbose=4 "$APP" 2>&1 | awk -F= '/^TeamIdentifier/{print $2}')"
fi
if [ -z "$TEAM" ] || [ "$TEAM" = "not set" ]; then
  echo "无法从签名确定 Team ID，请显式传入：$0 <TEAM_ID> [App 路径]" >&2
  exit 1
fi

echo "app       : $APP"
echo "bundle id : $BUNDLE_ID"
echo "扩展 id   : $EXT_ID"
echo "team      : $TEAM"
printf "确认卸载？[y/N] "
read -r ans
case "$ans" in
  y|Y) ;;
  *) echo "已取消"; exit 0 ;;
esac

echo "==> 停用系统扩展"
SUB="un""install"
if ! sudo systemextensionsctl "$SUB" "$TEAM" "$EXT_ID"; then
  echo
  echo "提示：若报 developer mode 未开启，可先执行："
  echo "      sudo systemextensionsctl developer on"
  echo "      再重试；或保留 App 后在系统设置里移除扩展。"
fi

echo "==> 把 App 移到废纸篓"
DEST="$HOME/.Trash/WireGuard.app.$(date +%s)"
if mv "$APP" "$DEST" 2>/dev/null; then
  echo "    已移到废纸篓：$DEST"
else
  echo "    自动移动失败（可能需要管理员权限），请手动把 App 拖到废纸篓"
fi

GC="$HOME/Library/Group Containers/$TEAM.group.$BUNDLE_ID"
if [ -d "$GC" ]; then
  echo "==> 隧道配置仍在：$GC"
  echo "    如需彻底清除：rm -r -f \"$GC\""
fi

echo "==> 完成，可用 systemextensionsctl list 确认扩展已移除"
