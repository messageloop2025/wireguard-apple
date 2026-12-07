# WireGuard for macOS（messageloop 分发版）

本项目基于上游 [WireGuard](https://www.wireguard.com/) 官方仓库 `wireguard-apple`（MIT）改造，**只提供 macOS 版本**。

上游的 macOS 版走 App Store 分发，官方**不提供 `.dmg` 安装包**，要自己用 Xcode 编译、自己解决签名和系统扩展，
对内部使用和二次分发很不方便。本仓库把 macOS 端改成 **Developer ID 签名 + Apple 公证 + System Extension** 的方案，
直接产出可以双击安装的 `.dmg`，同时保持源码公开，便于继续改造。

| | |
|---|---|
| 仓库 | <https://github.com/messageloop2025/wireguard-apple> |
| 下载（Releases） | <https://github.com/messageloop2025/wireguard-apple/releases/latest> |
| 默认分支 | `feature/macos-system-extension`（含 macOS 系统扩展改造） |
| Bundle ID | 主 App `com.xinantiantu.wireguard`，系统扩展 `com.xinantiantu.wireguard.network-extension` |
| 许可证 | MIT（Copyright © 2026 messageloop，保留上游 WireGuard LLC 声明） |

## 下载与安装

1. 到 [Releases](https://github.com/messageloop2025/wireguard-apple/releases/latest) 下载最新的 `WireGuard-<版本>.dmg`
   （同时提供 `-notarized.zip`，内容相同，适合脚本分发）。
2. 打开 DMG，把 `WireGuard.app` 拖到 `/Applications`。
3. 首次启动会请求安装系统扩展，点「打开系统设置」并允许；若没有弹窗，手动到
   **系统设置 → 通用 → 登录项与扩展 → 网络扩展**，把 WireGuard 打开。
4. 导入或新建隧道配置，点连接。

**系统要求：macOS 12 或更高**（工程 deployment target = 12.0）。
本包以 system extension 形式分发 packet tunnel provider，使用授权值 `packet-tunnel-provider-systemextension`。
按 Apple 官方 TN3134（Network Extension provider deployment），macOS 上该形式的最低系统版本为 **10.15**，且不限于 App Store（Developer ID 签名即可）。
目前已实测环境为 macOS 27.0.1 / Xcode 27.2（arm64）；macOS 13.x / 12.x 尚未真机验证，仅按官方最低版本与 deployment target 推断可用。

> ⚠️ 本版与 App Store 版 bundle id 相同，**两者不能共存**，安装前请先卸载旧版。

### 校验安装包

Release 说明里附有每个产物的 `sha256`，下载后可自行比对：

```bash
shasum -a 256 WireGuard-<版本>.dmg
```

### 验证签名与公证

```bash
codesign --verify --deep --strict /Applications/WireGuard.app
spctl -a -vvv -t exec /Applications/WireGuard.app      # accepted / Notarized Developer ID
xcrun stapler validate /Applications/WireGuard.app
```

## 与上游的差异

| 方面 | 上游 `wireguard-apple` | 本仓库 |
|---|---|---|
| macOS 分发 | App Store，内嵌 `.appex` | Developer ID + **System Extension**，直接发 `.dmg` |
| 签名/公证 | 由 App Store 处理 | `sign-and-notarize.sh` 全自动（hardened runtime + 时间戳 + notarytool + staple） |
| 版本号 | 手工多处改 | 唯一来源 `Sources/WireGuardApp/Config/Version.xcconfig` |
| 端点路由 | 全局 `AllowedIPs` 会把服务器端点也送进隧道 | 为解析到的端点 IP 生成排除路由（IPv4 `/32`、IPv6 `/128`），保证 UDP 从物理网卡出去 |
| 网络切换 | 不处理 | 路径变化时重新解析端点，地址集合变化才重设网络设置；断网时暂停后端 |
| Provider 配置轮询 | 无退避 | 单飞 + 5s 超时 + 指数退避 + 熔断 |
| 配置传递 | 从共享 Keychain 读 | 主 App 每次启动把当前配置通过 `startTunnel(options:)` 传给 Provider，不再依赖扩展侧 Keychain 读取 |
| 平台 | iOS + macOS | **只分发 macOS**（iOS target 仍保留在工程内，本仓库不提供 iOS 包） |

详细改造说明见 [`SYSTEM-EXTENSION.md`](SYSTEM-EXTENSION.md)；
通过 `.mobileconfig` 批量下发隧道配置见 [`MOBILECONFIG.md`](MOBILECONFIG.md)。

## 从源码构建

### 0. 环境准备

| 依赖 | 说明 |
|---|---|
| macOS + Xcode | 实测 Xcode 27.2 / macOS 27.0.1 / Apple Silicon |
| Go | `wireguard-go-bridge` 需要，实测 go1.20.14。脚本会自动尝试 `~/go-toolchain/go/bin`、`/usr/local/go/bin`、`/opt/homebrew/bin`，也可 `brew install go` |
| swiftlint | 可选，`brew install swiftlint` |

> 内存小于 16GB 的机器**不要并行**跑多个 `xcodebuild`，容易 OOM。

### 1. 克隆并配置开发者信息

```bash
git clone https://github.com/messageloop2025/wireguard-apple
cd wireguard-apple
cp Sources/WireGuardApp/Config/Developer.xcconfig.template \
   Sources/WireGuardApp/Config/Developer.xcconfig
vim Sources/WireGuardApp/Config/Developer.xcconfig    # 填 DEVELOPMENT_TEAM / APP_ID_MACOS
```

`Developer.xcconfig` 已被 `.gitignore` 忽略，包含你自己的 Team ID，**不要提交**。

### 2. 只验证能否编译（未签名，不可分发）

```bash
export PATH=$HOME/go-toolchain/go/bin:$PATH

xcodebuild -project WireGuard.xcodeproj -scheme WireGuardmacOS \
  -configuration Release -derivedDataPath /tmp/wgsign \
  CODE_SIGNING_ALLOWED=NO build

# 产物：/tmp/wgsign/Build/Products/Release/WireGuard.app
```

也可以用封装脚本：`./scripts/build-local.sh Release`
（默认 `DEVELOPMENT_TEAM=ABCDE12345`、`APP_ID=com.example.wireguard`，仅用于验证编译）。

### 3. 签名 + 公证

```bash
./sign-and-notarize.sh          # 或 make signed
```

脚本依次完成：解锁钥匙串 → 展开 entitlements → 嵌入 provisioning profile →
依次签 **系统扩展 / LoginItemHelper / 主 App** → `codesign --verify --deep --strict` →
打 zip → `notarytool submit --wait` → `stapler staple` → `spctl` 评估 → 输出到 `dist/`。

### 4. 打 DMG

`sign-and-notarize.sh` 只处理 `.app`，DMG 需要单独做：**先给 app 签名+公证+staple，再打 DMG，再签 DMG、公证 DMG、staple DMG**。

```bash
VER=1.0.21
APP=/tmp/wgsign/Build/Products/Release/WireGuard.app

rm -rf /tmp/dmg-stage && mkdir -p /tmp/dmg-stage
cp -R "$APP" /tmp/dmg-stage/
ln -s /Applications /tmp/dmg-stage/Applications
hdiutil create -volname "WireGuard" -srcfolder /tmp/dmg-stage \
  -fs HFS+ -format UDZO -ov /tmp/WireGuard-$VER.dmg

codesign --force --sign "Developer ID Application: <你的证书名>" --timestamp /tmp/WireGuard-$VER.dmg
xcrun notarytool submit /tmp/WireGuard-$VER.dmg --key <AuthKey.p8> --key-id <KEYID> --issuer <ISSUER> --wait
xcrun stapler staple /tmp/WireGuard-$VER.dmg

# DMG 的正确评估方式（直接 spctl -a 会误报 does not seem to be an app）
spctl -a -t open --context context:primary-signature -vvv /tmp/WireGuard-$VER.dmg
```

DMG 内 app 已带公证票据，离线也能通过 Gatekeeper。

### 5. 版本号（必须遵守）

唯一来源是 `Sources/WireGuardApp/Config/Version.xcconfig`：

```
VERSION_NAME = 1.0.21
VERSION_ID   = 32
```

4 个 `Info.plist` 都引用 `$(VERSION_NAME)`，不要逐个改 plist。

**每次分发内容发生变化，都必须递增 `VERSION_ID`（最好连 `VERSION_NAME` 一起）。**
同一个版本号重新打出内容不同的包，会让系统扩展的升级/替换判定异常，用户机器上可能继续运行旧扩展。

## WireGuardKit 集成

如果你只想在自己的项目里用 `WireGuardKit`：

1. 在 Xcode 中添加 Swift package，地址填本仓库：

   ```
   https://github.com/messageloop2025/wireguard-apple
   ```

2. `WireGuardKit` 依赖 `wireguard-go-bridge`，SwiftPM 无法自动构建，需要手工建一个外部构建 target：

   - File → New → Target → "Other" → "External Build System"
   - Product name 填 `WireGuardGoBridge<PLATFORM>`（`macOS` 或 `iOS`）
   - Build Tool 用默认的 `/usr/bin/make`
   - Info 标签页的 Directory 填：

     ```
     ${BUILD_DIR%Build/*}SourcePackages/checkouts/wireguard-apple/Sources/WireGuardKitGo
     ```

   - Build Settings 里把 `SDKROOT` 设为 `macosx`（macOS）或 `iphoneos`（iOS）

3. 在 Network Extension target 的 Build Phases 中，`Dependencies` 加上 `WireGuardGoBridge<PLATFORM>`，
   `Link Binary With Libraries` 加上 `WireGuardKit`。

4. 主 App target 的 `Link Binary With Libraries` 同样加上 `WireGuardKit`。

5. 仅 iOS：把 target 的 `Enable Bitcode` 设为 `No`。

同时支持 iOS 和 macOS 时，步骤 2–4 需要按平台各做一遍。

## 已知限制

- **只分发 macOS**。工程里 iOS target 仍在，但本仓库不提供 iOS 安装包，也不保证 iOS 路径可用。
- **必须从 App 界面点击连接**。用 `scutil` 或系统设置面板发起连接、以及 on-demand（按需连接）尚未验证，不要依赖。
- 端点排除路由按 IP 精确匹配，且包含域名解析出的全部候选地址；**这些端点 IP 的直连流量会绕过隧道**，这是该方案的预期副作用。
- 升级后若系统里残留旧版本扩展记录（`systemextensionsctl list` 显示 waiting to uninstall），重启一次让系统清理即可。

## 许可证

MIT License，见 [`COPYING`](COPYING)。

Copyright © 2026 messageloop。本项目包含上游 WireGuard 的代码，其版权声明
（Portions copyright © 2018-2023 WireGuard LLC）已按 MIT 要求一并保留。
