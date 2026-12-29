# cnm13 实验版：iOS 未签名 IPA + 鸿蒙 HAP

> **先说清：这是实验版，不是正式版。**
> iOS 未签名 IPA 自签名装上也**连不上节点**（免费账号无
> Network Extension 权限），只能看界面、导入订阅。
> 鸿蒙 HAP 自签名后 VPN 有机会真跑，但核心 .so 未接入前
> 同样连不上（连接会明确报错，不假装成功）。
> 正式版仍以 Release 的 Latest（Windows/Android）为准。

## iOS 未签名 IPA

### 怎么来

GitHub Actions 手动触发 `ios-unsigned` workflow（macos runner，
`flutter build ios --no-codesign`），产物
`cnm13-ios-unsigned.ipa` 在 workflow artifact，或勾选
`publish_prerelease` 发到单独的 `experimental` prerelease
（不覆盖正式 Latest）。

包内含 Runner App + PacketTunnel 扩展骨架，但**没有 libbox
核心**：官方 sing-box 无预编译 xcframework 发布资产，CI 不下
假核心；扩展启动会明确报「核心尚未嵌入」。正式版需在 macOS
本地用 sing-box 源码 `make lib_ios`（目标名以该版本 Makefile
为准）构建 `Libbox.xcframework` 嵌入 PacketTunnel target，
并按 `ios/PacketTunnel/CoreEngine.swift` 清单接核心。

### 自签名安装（AltStore / Sideloadly）

1. 电脑装 AltServer（AltStore）或 Sideloadly，手机装 AltStore
   或用数据线连电脑。
2. 用自己的 Apple ID 签名安装 IPA；手机「设置 → 通用 →
   VPN 与设备管理」信任开发者。
3. **7 天过期**：免费 Apple ID 签名 7 天失效，需重新签名
   （AltStore 同 WiFi 可自动续签）。
4. **硬伤**：免费账号签不了 `packet-tunnel-provider` 能力，
   自签名工具会剥掉 Network Extension entitlement，
   点连接必然失败——这是苹果权限规则，不是包坏了。
   真能用必须付费开发者账号（$99/年）+ 后台开启
   Network Extensions/App Groups + libbox 嵌入。
5. 风险：只从本仓库 Release 下载 IPA；第三方重签包可能被
   植入，不要装来历不明的「已签名版」。自签名要输 Apple ID
   密码，只在 AltStore/Sideloadly 官方工具里输。

## 鸿蒙 HAP（本地 DevEco 自签名打包）

GitHub 官方 runner 无鸿蒙 SDK/DevEco，华为无官方 CI 镜像，
**HAP 无法在 GitHub Actions 打包**，仓库里只有
`ohos-source-check` 源码完整性检查，不冒充出包。

本地步骤：

1. 注册华为开发者账号并实名认证（个人免费）。
2. 电脑装 DevEco Studio（含鸿蒙 SDK），打开仓库 `harmony/`
   目录，按 IDE 提示对齐 SDK 版本、修 ArkTS 编译错误。
3. DevEco 里配置自动签名：`File → Project Structure →
   Signing Configs` 勾选 Automatically generate signature，
   用实名账号生成调试证书/Profile（约 180 天有效，过期在
   DevEco 里重新生成续签）。
4. 鸿蒙真机开开发者模式、USB 调试，连接电脑点 Run，
   或 `Build → Build Hap(s)/APP(s)` 打包 HAP 后安装；
   产物 HAP 可手动上传到 `experimental` prerelease 附件。
5. VPN 说明：扩展声明 type `vpn` 已在 `module.json5`；
   自签名调试安装时系统会弹 VPN 授权。但 sing-box 鸿蒙
   `.so` 未交叉编译、`VpnCore.startTunnel` 仍是报错占位，
   **现在装上连不上节点**，只能验界面/导入/主题。
   核心接入与上架 VPN 资质审核见 `harmony/README.md`。
6. 风险：调试证书/Profile 只绑自己账号设备，不要把签名
   文件传 GitHub；HAP 只从本仓库下载。

## 未验证项（如实）

- iOS workflow 与 `add_packet_tunnel.rb` 未经 macOS 实跑，
  首次 CI 可能要在 AppDelegate 锚点/target 注入处按日志修。
- 全部 Swift/ArkTS 代码未经 Xcode/DevEco 编译、未真机验证。
- libbox xcframework、sing-box 鸿蒙 .so 均未构建，连接功能
  两端都还不能用。
