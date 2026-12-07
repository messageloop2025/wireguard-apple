# macOS 系统扩展（System Extension）改造说明

本分支 `feature/macos-system-extension` 把 macOS 端的 Network Extension 从
**App Store 内嵌 appex** 改成了 **Developer ID 分发的 System Extension**，
这样应用可以脱离 App Store、直接用 Developer ID 签名 + 公证后分发。

> iOS 部分未改动，仍按原方式构建。
>
> 仓库：<https://github.com/messageloop2025/wireguard-apple>（分支 `feature/macos-system-extension`）
> Bundle ID：主 App `com.xinantiantu.wireguard`，系统扩展 `com.xinantiantu.wireguard.network-extension`
> App Group：`group.com.xinantiantu.wireguard`

## 一、改了什么

| 文件 | 改动 |
|---|---|
| `WireGuard.xcodeproj/project.pbxproj` | `WireGuardNetworkExtensionmacOS` 的 `productType` 改为 `com.apple.product-type.system-extension`；`CFBundlePackageType` 设为 `SYSX`；嵌入位置改为 `Contents/Library/SystemExtensions`；产物目录名在打包时由脚本按 CFBundleIdentifier 改成 `com.xinantiantu.wireguard.network-extension.systemextension` |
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
     - **App Groups**（`group.com.example.wireguard`，**不带 Team 前缀**；本仓库实际为 `group.com.xinantiantu.wireguard`）
   - 扩展（`com.example.wireguard.network-extension`）
     - **Network Extensions** → 勾选 **Packet Tunnel**
     - **App Groups**（同上）
3. 两个 App ID 各生成一个 **Developer ID** Provisioning Profile
   （Xcode 自动签名会自动拉取，前提是账号已在 Xcode 登录）。
   Developer ID profile 的 Network Extension 授权值是
   `packet-tunnel-provider-systemextension`，因此两个 target 的 entitlements 都必须写这个值，
   否则签名会报 “Provisioning profile doesn't include the ... entitlement”。
4. 系统要求：**macOS 12 及以上**（工程 deployment target = 12.0）。按 Apple 官方 TN3134，
   macOS 上 system extension 形式的 packet tunnel provider 最低系统版本为 **10.15**，
   `packet-tunnel-provider-systemextension` 正是该形式在 Developer ID 签名下使用的授权值。
   **不需要**为兼容 12/13 改回 `packet-tunnel-provider`（那是 App Store app extension 形式的值）。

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

本仓库实际发版用的是 `./sign-and-notarize.sh`：证书与 App Store Connect API key 都放在 `~/DeveloperID/`，
不依赖 `notarytool store-credentials` 的 profile。两种方式效果一致。

脚本会：
- 用 `Developer ID Application` 签名（hardened runtime + timestamp）
- 按 glob 校验 `Contents/Library/SystemExtensions/*.systemextension` 存在，且目录名等于该扩展的 `CFBundleIdentifier`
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

- **系统版本**：Apple TN3134 给出 macOS system extension 形式 packet tunnel 的最低版本为 10.15，
  且不受 App Store 限制（Developer ID + profile 即可）。本仓库 deployment target = 12.0，故实际最低 macOS 12。
  实测环境为 macOS 27.0.1 / Xcode 27.2；macOS 12.x / 13.x 尚未真机验证。
- **不能与 App Store 版共存**：两者 bundle id 相同，会互相顶掉。先卸载旧版。
- **系统扩展必须正确签名**：未签名 / ad-hoc 签名的扩展无法加载。本机调试可执行
  `systemextensionsctl developer on` 开启开发者模式（仍建议用开发证书签名）。
- **升级**：更换 App 版本时扩展版本号必须变化，`SystemExtensionManager` 会用 `.replace` 替换旧扩展。
- **首次批准可能耗时**：`ensureActivated` 最多等 300 秒，超时只记日志，不阻塞 UI；
  用户批准后隧道即可连接。
- **App Group**：`FileManager.appGroupId` / Keychain 共享依赖 `group.<bundleid>`（**不带 Team 前缀**，本仓库为 `group.com.xinantiantu.wireguard`），
  该 group 必须同时出现在两个 App ID 的 capabilities 与 profile 中，否则隧道配置读写会失败。
- **系统扩展目录名**：打包后 `.systemextension` 目录名必须等于扩展自身的 `CFBundleIdentifier`，改名由 `sign-and-notarize.sh` 自动完成
  （xcodebuild 产物仍叫 `WireGuardNetworkExtension.systemextension`）。
- **开机自启**：`LoginItemHelper` 仍保留 sandbox 与 App Group；主 App 取消 sandbox 后
  `SMLoginItemSetEnabled` 依旧可用，若异常可改用 `SMAppService`。
- **回退**：`git checkout master -- .` 可恢复 App Store 版结构。

## 六、验证状态（2026-12-05 更新）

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

### 系统扩展必须同时满足的 5 个条件（逐条踩过的坑）

主 App 有 `networkextension` 授权只是第一步。扩展装不上时，导入配置会报
`NEVPNError.configurationReadWriteFailed`（这是结果不是原因），用
`log show --last 3m --predicate 'process == "sysextd" OR process == "WireGuard"'` 看真实原因。

| # | 必备条件 | 缺失时的 sysextd 报错 |
|---|---|---|
| 1 | `.systemextension` 目录名 == 扩展自身 `CFBundleIdentifier` | `Code=4 Extension not found in App bundle` |
| 2 | 扩展 Info.plist 含 `NSSystemExtensionUsageDescription`（主 App 也要有） | `Code=9 ... require the presence of the 'NSSystemExtensionUsageDescription' property` |
| 3 | 扩展 Info.plist 含 `NetworkExtension` 字典（`NEMachServiceName` + `NEProviderClasses[com.apple.networkextension.packet-tunnel]`） | `NetworkExtensionErrorDomain Code=6 invalid NEMachServiceName` |
| 4 | `NEMachServiceName` 前缀必须是 App Group（`group.<bundleid>.network-extension`），不能用 TeamID 前缀 | “必须以 App 群组之一作为前缀” |
| 5 | `CFBundlePackageType` 必须是 `SYSX`（appex 的 `XPC!` 不行） | 目录名修好后仍匹配不到 |

另外 App 必须已公证 + staple，否则报 `Code=8 code signature invalid`。
成功标志：`systemextensionsctl list` 显示 `[activated waiting for user]`（已通过签名/公证/类别校验，只差用户在
「系统设置 → 通用 → 登录项与扩展 → 网络扩展」点允许）；完全生效为 `[activated enabled]`，命令行无法代替这一步。

### 已在真机走通的部分（2026-12-05）

1.0.17 / 1.0.21 已在 macOS 27.0.1 + Xcode 27.2 + Apple Silicon 上完整验证：

- Developer ID 真实签名（hardened runtime + timestamp），`codesign --verify --deep --strict` 通过；
- `notarytool` 公证 Accepted，app 与 DMG 均 `stapler validate` 通过；
- `spctl`：app 为 `accepted / Notarized Developer ID`；DMG 用 `-t open --context context:primary-signature` 评估为 accepted；
- 安装后系统扩展状态为 `[activated enabled]`，隧道可建立、可握手。

仍属已知限制、未完全验证：`scutil` / 系统设置面板发起连接、on-demand（按需连接）、系统重启后自动恢复。
