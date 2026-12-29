# cnm13 iOS 端 — NetworkExtension 骨架（未构建、未分发）

> **状态实话：只有骨架代码，不能编译出可安装的 App，更不能上架。**
> 缺三样硬东西，缺一不可：
>
> 1. **Apple 付费开发者账号**（个人/组织均可开发调试；按 App Store
>    审核指南 5.4，VPN 类 App 上架须由**组织**账号主体提供）。
>    免费 Personal Team 签不了 `packet-tunnel-provider` 能力。
> 2. **NetworkExtension 能力与描述文件**：App 与扩展两个 App ID
>    都要在开发者后台开启 Network Extensions（Packet Tunnel）+
>    App Groups，重新生成 provisioning profile 后 Xcode 才能签名。
>    这一步本质是权限审核口径，未获批/未配置时
>    `saveToPreferences` 直接失败，骨架代码会如实报错。
> 3. **libbox xcframework**：sing-box 核心（GPL-3.0）需在 macOS 上
>    用 gomobile 构建为 `Libbox.xcframework` 并嵌入 PacketTunnel
>    扩展。未嵌入前扩展启动明确报「核心尚未嵌入」，不假装连通。
>
> 本机无 macOS / Xcode / Flutter iOS 工具链，以下代码**未经编译、
> 未真机验证**。不要声称 iOS 版已完成或可下载。

## 目录

```
ios/
├── README.md
├── Shared/
│   └── TunnelConstants.swift        共享常量（Bundle ID/App Group/通道名/TUN 地址）
│                                    两个 target 都要编译
├── Runner/                          App 侧（只加 Runner target）
│   ├── TunnelManager.swift          NETunnelProviderManager 启停/状态
│   ├── CoreChannel.swift            MethodChannel org.weiruan.cnm13/core
│   ├── Runner.entitlements          能力声明对照件
│   └── InfoPlistAdditions.plist     Info.plist 说明（VPN 无必填新增键）
└── PacketTunnel/                    扩展侧（只加 PacketTunnel target）
    ├── PacketTunnelProvider.swift   NEPacketTunnelProvider 入口
    ├── CoreEngine.swift             sing-box 核心边界（现为报错占位）
    ├── PacketTunnel.entitlements    能力声明对照件
    └── Info.plist                   扩展 Info.plist 对照件（NSExtension 两项）
```

注意：这里**没有** `.xcodeproj`。工程骨架仍由 `flutter create`
生成，再把上表文件加入对应 target；不要把本目录当完整工程打开。

## 与 Dart / 安卓的约定（不新造协议）

MethodChannel 名 `org.weiruan.cnm13/core`，方法与参数与安卓
`MainActivity.kt` 完全一致：

| 方法 | 参数 | 返回 | 失败 |
| --- | --- | --- | --- |
| `start` | `{config: sing-box JSON 字符串, nodeName: String}` | `null` | FlutterError，码 `BAD_CONFIG` / `VPN_DENIED` / `TUNNEL_*` |
| `stop` | 无 | `null`（未配置时幂等成功） | FlutterError |
| `status` | 无 | `{running: Bool, error: String?}` | — |

配置传递与安卓不同（平台差异）：安卓经 Intent extra 直传
VpnService；iOS 的 App 与扩展是两个进程，配置写 App Group 共享
容器 `group.org.weiruan.cnm13/config.json`，扩展启动时读取。
`providerConfiguration` 只放节点显示名，配置本体（含节点凭据）
不进系统 VPN 配置存储、不打日志。

**Dart 侧待改一处（不在本次范围）**：`lib/ui/core_bridge.dart`
的 `connect()`/`disconnect()` 目前只在 `Platform.isAndroid` 时走
通道，iOS 直接抛「核心尚未接入」。原生侧备好后，把 iOS 与 Android
并到同一通道分支即可，通道名/参数/错误码都已对齐。

## 从骨架到能跑的步骤（需 macOS）

1. 备齐付费开发者账号；在开发者后台建两个 App ID：
   `org.weiruan.cnm13` 与 `org.weiruan.cnm13.PacketTunnel`，
   都开启 Network Extensions + App Groups（建
   `group.org.weiruan.cnm13` 并关联两个 App ID）。
2. 仓库根目录生成 iOS 脚手架（先备份手写文件，防模板覆盖）：

   ```bash
   cp -r lib /tmp/cnm13-lib-backup && cp pubspec.yaml /tmp/cnm13-pubspec-backup.yaml
   flutter create --platforms=ios --project-name cnm13 --org org.weiruan .
   # 对照恢复 lib/ 与 pubspec.yaml（assets、依赖以备份为准）
   flutter pub get
   open ios/Runner.xcworkspace
   ```

   ⚠️ `flutter create` 会往 `ios/` 写生成文件，可能覆盖本目录的
   `Runner/` 同名文件；生成前先把本目录骨架文件另存一份，
   生成后逐个 diff 再放回，不要盲覆盖。
3. Xcode 里：Runner target 的 Bundle ID 定死
   `org.weiruan.cnm13`，开启 Network Extensions（Packet Tunnel）
   + App Groups 能力，entitlements 与 `Runner/Runner.entitlements`
   对照；新建 Network Extension target 命名 `PacketTunnel`
   （Bundle ID `org.weiruan.cnm13.PacketTunnel`），同样开两项能力，
   entitlements/Info.plist 与 `PacketTunnel/` 下对照件核对。
4. 把骨架 Swift 文件加入对应 target（见目录表）；
   `Shared/TunnelConstants.swift` 两个 target 都勾。
   AppDelegate 里注册通道（`CoreChannel.swift` 文件头有代码片段）。
5. 构建 libbox xcframework（sing-box 官方源码、锁定与安卓/Windows
   相同的版本 tag；命令以该版本 Makefile 的 iOS 目标为准，
   骨架阶段未实测，不要照抄网上的旧命令）：

   ```bash
   # macOS + Xcode + Go + gomobile 环境下，在 sing-box 源码目录：
   make lib_ios   # 产物 Libbox.xcframework（目标名以 Makefile 为准）
   ```

   把 xcframework 嵌入 **PacketTunnel** target（Embed & Sign），
   按 `CoreEngine.swift` 文件头的清单写 `LibboxCoreEngine`
   替换占位实现；注意扩展进程内存上限约 50MB（jetsam），
   需给 sing-box 设内存限制并真机压测。
6. 真机调试（模拟器验不了 Packet Tunnel）：首次连接系统弹
   「添加 VPN 配置」授权；验连接、断开、切网、锁屏重连、
   流量统计（Clash API 127.0.0.1:9090，配置已带）。
7. 图标：用 `assets/logo.png` 生成 AppIcon 各尺寸（iOS 图标
   不能带透明通道，需铺白底），真机核对。

## 未验证清单

- [ ] 全部 Swift 代码未经 Xcode 编译（语法/API 以编译器为准修）
- [ ] `NEVPNError` 映射、授权弹窗拒绝路径未真机验证
- [ ] libbox xcframework 未构建，`CoreEngine` 仍是报错占位
- [ ] IPv6 隧道设置未做（骨架只声明 IPv4，防泄漏待接核心时补）
- [ ] 扩展内存上限、切网/锁屏行为未压测
- [ ] Dart 侧 iOS 通道分支未改（见上，`lib/` 不在本次范围）
- [ ] 上架审核（组织账号、VPN 说明、隐私标签）未启动

许可证：核心 sing-box 为 GPL-3.0，iOS 分发须保留署名并按
GPL-3.0 提供对应源码（见 `../docs/ARCHITECTURE.md`）。
