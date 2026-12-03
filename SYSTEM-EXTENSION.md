# macOS 系统扩展（System Extension）改造说明

本分支 `feature/macos-system-extension` 把 macOS 端的 Network Extension 从
**App Store 内嵌 appex** 改成了 **Developer ID 分发的 System Extension**，
这样应用可以脱离 App Store、直接用 Developer ID 签名 + 公证后分发。

> iOS 部分未改动，仍按原方式构建。

## 一、改了什么

| 文件 | 改动 |
|---|---|
| `WireGuard.xcodeproj/project.pbxproj` | `WireGuardNetworkExtensionmacOS` 的 `productType` 改为 `com.apple.product-type.system-extension`；产物改为 `WireGuardNetworkExtension.systemextension`；嵌入位置改为 `Contents/Library/SystemExtensions`；新增 `SystemExtensionManager.swift` 到 app target |
| `Sources/WireGuardApp/Tunnel/SystemExtensionManager.swift` | 新增：通过 `OSSystemExtensionRequest` 安装/激活系统扩展，处理用户批准、替换旧版本、已安装等情况 |
| `Sources/WireGuardApp/UI/macOS/AppDelegate.swift` | 启动时先激活系统扩展，再创建 `TunnelsManager` |
| `Sources/WireGuardApp/UI/macOS/WireGuard.entitlements` | 去掉 App Sandbox；新增 `com.apple.developer.system-extension.install` |
| `Sources/WireGuardNetworkExtension/WireGuardNetworkExtension_macOS.entitlements` | 去掉 App Sandbox 及沙盒专用的 network client/server；保留 `packet-tunnel-provider` 与 App Group |
| `scripts/build-developer-id.sh` | 新增：Developer ID 构建、校验、公证、staple 一条龙脚本 |

主 App 的 `providerBundleIdentifier` 仍是 `<APP_ID_MACOS>.network-extension`，
与系统扩展的 bundle id 一致，所以 `TunnelsManager` 的原有逻辑不需要改。

## 二、前置条件（必须由 Apple 开发者账号侧完成）

1. **Apple Developer Program** 会员，并创建 **Developer ID Application** 证书。
2. 在 [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list) 创建/配置两个 App ID：
   - 主 App（如 `com.example.wireguard`）
     - Capability：**Network Extensions** → 勾选 **Packet Tunnel**（主 App 要管理 VPN 配置）
     - Capability：**System Extension**（`com.apple.developer.system-extension.install`）
     - Capability：**App Groups**（`TEAMID.group.com.example.wireguard`）
   - 扩展（`com.example.wireguard.network-extension`）
     - Capability：**Network Extensions** → 勾选 **Packet Tunnel**
       （System Extension 形式对应 entitlement 值 `packet-tunnel-provider-systemextension`）
     - Capability：**App Groups**（同上）
3. 为上述两个 App ID 各生成一个 **Developer ID** Provisioning Profile
   （Xcode 自动签名会自动拉取，前提是账号已在 Xcode 登录）。
4. 系统要求：**macOS 12 及以上**（工程 deployment target 为 12.0）。

## 三、构建与分发

```bash
export DEVELOPMENT_TEAM=ABCDE12345          # 你的 Team ID
export APP_ID_MACOS=com.example.wireguard   # 主 App bundle id
export NOTARY_PROFILE=wg-notary             # 可选，notarytool 凭据 profile

# 首次公证前先存凭据：
# xcrun notarytool store-credentials wg-notary \
#   --apple-id you@example.com --team-id $DEVELOPMENT_TEAM --password <app-specific-password>

./scripts/build-developer-id.sh
```

脚本会：
- 用 `Developer ID Application` 签名（hardened runtime + timestamp）
- 校验 `Contents/Library/SystemExtensions/WireGuardNetworkExtension.systemextension` 是否存在
- 校验 App / 扩展的 entitlement
- 设置 `NOTARY_PROFILE` 时自动公证并 `stapler staple`

## 四、安装与验证

1. 把 `WireGuard.app` 拖入 `/Applications`，首次打开。
2. 系统会提示批准系统扩展：**系统设置 → 通用 → 登录项与扩展**（或“隐私与安全性”）中允许。
3. 命令行检查：

```bash
systemextensionsctl list | grep wireguard
# 期望：[activated enabled]  ABCDE12345  com.example.wireguard.network-extension (1.0/…)
```

4. 卸载扩展（重装/排障用）：

```bash
systemextensionsctl uninstall ABCDE12345 com.example.wireguard.network-extension
```

## 五、注意事项

- **不能与 App Store 版共存**：两者 bundle id 相同，会互相顶掉。先卸载旧版。
- **系统扩展必须正确签名**：未签名 / ad-hoc 签名的扩展无法加载。本机调试可执行
  `systemextensionsctl developer on` 开启开发者模式（仍建议用开发证书签名）。
- **升级**：更换 App 版本时扩展版本号必须变化，`SystemExtensionManager` 会用 `.replace` 替换旧扩展；
  版本相同时系统可能直接返回“已安装”，代码已把 `alreadyInstalled` 视为成功。
- **App Group**：`FileManager.appGroupId` / Keychain 共享依赖 `TEAMID.group.<bundleid>`，
  该 group 必须同时出现在两个 App ID 的 capabilities 与 profile 中，否则隧道配置读写会失败。
- **回退**：如需恢复 App Store 版，执行 `git checkout master -- .`（或在 master 上重新拉取）。

## 六、验证状态（2026-12-03）

在本机（Xcode 27.2 / macOS 27.2 SDK / arm64 / Apple Silicon）已实测：

- `xcodebuild -scheme WireGuardmacOS -configuration Debug CODE_SIGNING_ALLOWED=NO build` → **BUILD SUCCEEDED**
- 产物结构正确：
  - `WireGuard.app/Contents/Library/SystemExtensions/WireGuardNetworkExtension.systemextension`
  - 扩展 `Info.plist` 中 `NSExtensionPointIdentifier = com.apple.networkextension.packet-tunnel`、
    `NSExtensionPrincipalClass = WireGuardNetworkExtension.PacketTunnelProvider`
  - 已不再有 `Contents/PlugIns/*.appex`

构建过程中顺带做了两处新 SDK 兼容修复（否则编译/链接不过）：

1. `Sources/WireGuardKitC/WireGuardKitC.h` 增加 `#include <sys/types.h>`（新 SDK 不再隐式提供 `u_int32_t` 等类型）。
2. `WireGuardNetworkExtensionmacOS` 的 Debug/Release 配置增加
   `OTHER_LDFLAGS = ("$(inherited)", "-e", "_NSExtensionMain")`
   （system extension 产物不会自动带 appex 的 `_NSExtensionMain` 入口）。

依赖说明：`WireGuardGoBridgemacOS` 需要 Go 编译 `libwg-go.a`。本次用 Go 1.20.14 验证通过；
构建时把 Go 加入 `PATH`（例如 `export PATH=$HOME/go-toolchain/go/bin:$PATH`）。

**尚未验证**（需要 Apple 开发者账号与证书，本机无）：
Developer ID 真实签名、公证（notarization）、以及安装后系统实际加载扩展。
