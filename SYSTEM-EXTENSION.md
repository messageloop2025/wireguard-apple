# macOS 系统扩展（System Extension）改造说明

本分支 `feature/macos-system-extension` 把 macOS 端的 Network Extension 从
**App Store 内嵌 appex** 改成了 **Developer ID 分发的 System Extension**，
这样应用可以脱离 App Store、直接用 Developer ID 签名 + 公证后分发。

> iOS 部分未改动，仍按原方式构建。

## 一、改了什么

| 文件 | 改动 |
|---|---|
| `WireGuard.xcodeproj/project.pbxproj` | `WireGuardNetworkExtensionmacOS` 的 `productType` 改为 `com.apple.product-type.system-extension`；产物改为 `WireGuardNetworkExtension.systemextension`；嵌入位置改为 `Contents/Library/SystemExtensions` |
| `Sources/WireGuardApp/Tunnel/SystemExtensionManager.swift` | 新增：通过 `OSSystemExtensionRequest` 安装/激活系统扩展，处理用户批准、替换旧版本、请求被取代、超时 |
| `Sources/WireGuardApp/UI/macOS/AppDelegate.swift` | 启动时**并行**激活系统扩展与创建 `TunnelsManager`（不再阻塞 UI） |
| `Sources/WireGuardApp/UI/macOS/WireGuard.entitlements` | 去掉 App Sandbox；新增 `com.apple.developer.system-extension.install`；NE 值改为 `packet-tunnel-provider-systemextension` |
| `Sources/WireGuardNetworkExtension/WireGuardNetworkExtension_macOS.entitlements` | 去掉 App Sandbox；NE 值改为 `packet-tunnel-provider-systemextension`；保留 App Group |
| `scripts/build-developer-id.sh` | 构建 + Developer ID 签名 + 校验 + 公证 + staple |
| `scripts/build-local.sh` | 本地未签名构建（只验证编译） |
| `scripts/verify-install.sh` | 安装后自检（结构/签名/entitlements/Gatekeeper/扩展状态） |
| `scripts/uninstall.sh` | 停用系统扩展并把 App 移到废纸篓 |
| `Makefile` | `make debug / release / signed / verify / uninstall` |

主 App 的 `providerBundleIdentifier` 仍是 `<APP_ID_MACOS>.network-extension`，
与系统扩展的 bundle id 一致，所以 `TunnelsManager` 的原有逻辑不需要改。

## 二、前置条件（必须由 Apple 开发者账号侧完成）

1. **Apple Developer Program** 会员，并创建 **Developer ID Application** 证书。
2. 在 [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list) 创建/配置两个 App ID：
   - 主 App（如 `com.example.wireguard`）
     - **Network Extensions** → 勾选 **Packet Tunnel**
     - **System Extension**（`com.apple.developer.system-extension.install`）
     - **App Groups**（`TEAMID.group.com.example.wireguard`）
   - 扩展（`com.example.wireguard.network-extension`）
     - **Network Extensions** → 勾选 **Packet Tunnel**
     - **App Groups**（同上）
3. 两个 App ID 各生成一个 **Developer ID** Provisioning Profile
   （Xcode 自动签名会自动拉取，前提是账号已在 Xcode 登录）。
   Developer ID profile 的 Network Extension 授权值是
   `packet-tunnel-provider-systemextension`，因此两个 target 的 entitlements 都必须写这个值，
   否则签名会报 “Provisioning profile doesn't include the ... entitlement”。
4. 系统要求：**macOS 12 及以上**（工程 deployment target 为 12.0）。

## 三、构建与分发

本地先确认能编译（不需要证书）：

```bash
./scripts/build-local.sh Debug      # 或 make debug
./scripts/build-local.sh Release    # 或 make release
```

正式签名 + 公证：

```bash
export DEVELOPMENT_TEAM=ABCDE12345          # 你的 Team ID
export APP_ID_MACOS=com.example.wireguard   # 主 App bundle id
export NOTARY_PROFILE=wg-notary             # 可选，notarytool 凭据 profile

# 首次公证前先存凭据：
# xcrun notarytool store-credentials wg-notary \
#   --apple-id you@example.com --team-id $DEVELOPMENT_TEAM --password <app-specific-password>

./scripts/build-developer-id.sh             # 或 make signed
```

脚本会：
- 用 `Developer ID Application` 签名（hardened runtime + timestamp）
- 校验 `Contents/Library/SystemExtensions/WireGuardNetworkExtension.systemextension` 存在
- 校验 App / 扩展的 TeamIdentifier 一致、entitlements 正确
- 设置 `NOTARY_PROFILE` 时自动公证、staple、`spctl` 评估
- 输出 `dist/WireGuard-Release.zip`

## 四、安装与验证

1. 把 `WireGuard.app` 拖入 `/Applications`，首次打开。
2. 首次启动会请求安装系统扩展，需在 **系统设置 → 通用 → 登录项与扩展** 允许。
3. 自检：

```bash
./scripts/verify-install.sh                 # 或 make verify
systemextensionsctl list | grep -i wireguard
# 期望：[activated enabled]  ABCDE12345  com.example.wireguard.network-extension (1.0/…)
```

4. 卸载：

```bash
./scripts/uninstall.sh                      # 或 make uninstall
```

## 五、注意事项

- **系统版本**：`packet-tunnel-provider-systemextension` 这个 entitlement 值是 macOS 14 起才被识别的。
  若必须支持 macOS 12/13，请把两个 entitlements 的值改回 `packet-tunnel-provider`，
  并在开发者后台按旧方式配置 Network Extensions capability（此时建议把 deployment target 提到 14.0）。
- **不能与 App Store 版共存**：两者 bundle id 相同，会互相顶掉。先卸载旧版。
- **系统扩展必须正确签名**：未签名 / ad-hoc 签名的扩展无法加载。本机调试可执行
  `systemextensionsctl developer on` 开启开发者模式（仍建议用开发证书签名）。
- **升级**：更换 App 版本时扩展版本号必须变化，`SystemExtensionManager` 会用 `.replace` 替换旧扩展。
- **首次批准可能耗时**：`ensureActivated` 最多等 300 秒，超时只记日志，不阻塞 UI；
  用户批准后隧道即可连接。
- **App Group**：`FileManager.appGroupId` / Keychain 共享依赖 `TEAMID.group.<bundleid>`，
  该 group 必须同时出现在两个 App ID 的 capabilities 与 profile 中，否则隧道配置读写会失败。
- **开机自启**：`LoginItemHelper` 仍保留 sandbox 与 App Group；主 App 取消 sandbox 后
  `SMLoginItemSetEnabled` 依旧可用，若异常可改用 `SMAppService`。
- **回退**：`git checkout master -- .` 可恢复 App Store 版结构。

## 六、验证状态（2026-12-03）

本机（Xcode 27.2 / macOS 27.2 SDK / arm64 / Apple Silicon）已实测：

- Debug：`xcodebuild -scheme WireGuardmacOS -configuration Debug CODE_SIGNING_ALLOWED=NO build` → **BUILD SUCCEEDED**
- Release：同参数 `-configuration Release` → **BUILD SUCCEEDED**
- 产物结构正确：
  - `WireGuard.app/Contents/Library/SystemExtensions/WireGuardNetworkExtension.systemextension`
  - 扩展 `Info.plist`：`NSExtensionPointIdentifier = com.apple.networkextension.packet-tunnel`、
    `NSExtensionPrincipalClass = WireGuardNetworkExtension.PacketTunnelProvider`
  - 不再有 `Contents/PlugIns/*.appex`

为适配新 SDK / system extension 做的两处修复：

1. `Sources/WireGuardKitC/WireGuardKitC.h` 增加 `#include <sys/types.h>`（新 SDK 不再隐式提供 `u_int32_t` 等类型）。
2. `WireGuardNetworkExtensionmacOS` 的 Debug/Release 增加
   `OTHER_LDFLAGS = ("$(inherited)", "-e", "_NSExtensionMain")`
   （system extension 不会自动带 appex 的 `_NSExtensionMain` 入口）。

依赖说明：`WireGuardGoBridgemacOS` 需要 Go 编译 `libwg-go.a`。本次用 Go 1.20.14 验证通过；
`build-local.sh` / `build-developer-id.sh` 会自动尝试 `~/go-toolchain/go/bin`、`/usr/local/go/bin`、`/opt/homebrew/bin`。

**尚未验证**（需要 Apple 开发者账号与证书，本机无）：
Developer ID 真实签名、公证（notarization）、安装后系统实际加载扩展。
