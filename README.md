<p align="center"><img src="assets/logo.png" alt="cnm13 logo" width="160"></p>

# cnm13

威软科技多核心代理客户端。四端一致（Windows / Android / iOS / 鸿蒙），默认亮色主题（E 卡片网格风：图标导航+状态卡+节点卡片网格），深色为 H 品牌红黑风，可切换亮色/深色/跟随系统并记住选择。
双核心：开源 [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0，默认）+
[Xray-core](https://github.com/XTLS/Xray-core)（MPL-2.0，Windows 第二核心，设置里切换），均保留署名。界面与代码为自有实现，不照搬任何现有客户端。

> 状态：v0.8.1（托盘修复：单击托盘图标恢复窗口、单实例唤醒、诊断日志；v0.8.0 Xray 双核心与此前全部功能保留）。核心单测 142/142。Windows 内置 sing-box+Xray 双子进程、Android libbox+VpnService（只有 sing-box）；后续完善路线图见 dist/ROADMAP.md。
> 鸿蒙「卓易通」兼容说明：卓易通是鸿蒙上的安卓兼容容器，可尝试装 cnm13 安卓 arm64 包；据用户反馈，容器内 VPN 大概率只覆盖容器里的安卓应用，鸿蒙原生应用不走隧道。cnm13 安卓版真机与卓易通均未实测，不要当已验证可用；鸿蒙原生应用需等鸿蒙原生版（待华为开发者账号与 VPN 权限审核）。
> 真实订阅节点连通与真机 VPN 待用户复测，不要当稳定版日常用。

## 界面预览

默认亮色为 E「卡片网格风」，深色为 H「品牌红黑风」，可切换亮色/深色/跟随系统。
下图为界面效果图（设计渲染图，非真机截图），节点为示意数据。

| 亮色（默认） | 深色 |
| --- | --- |
| ![cnm13 亮色界面效果图](docs/screenshots/ui-light-card-grid.png) | ![cnm13 深色界面效果图](docs/screenshots/ui-dark-red-black.png) |

## 功能（规划与进度）

- [x] 订阅解析：Clash YAML、sing-box JSON、通用 Base64 订阅、单条分享链接
- [x] 协议：VMess / VLESS（含 Reality）/ Shadowsocks / Trojan / Hysteria2 / TUIC / WireGuard / SOCKS / HTTP
- [x] sing-box 配置生成：四模式（全局 / 绕过大陆 / 规则 / 直连）、TUN 可选、DNS、规则集
- [x] 节点模型增删改、延迟分级与 TCP 测延迟接口
- [x] Flutter UI：E 卡片网格亮色+H 红黑深色、亮/深/跟随系统、节点卡片、连接状态、四模式切换（v0.5.0）
- [x] 鸿蒙 ArkTS 工程骨架（未编译验证）
- [x] sing-box 核心接入：Windows 内置 exe 子进程、Android libbox+VpnService（CI 构建 libbox AAR）
- [x] 连接/流量/测延迟/订阅导入接真实核心接口，失败弹窗显示原因
- [ ] 真实订阅节点连通与真机 VPN 实测（待用户测试订阅）
- [x] 策略组（urltest 自动选优/selector 手动切换）、链式代理两跳（detour）、自定义分流规则（域名/IP→直连/代理/拦截）、本地持久化
- [x] Android 分架构 APK（arm64-v8a/armeabi-v7a/x86_64 分包）
- [x] iOS NetworkExtension 骨架代码、鸿蒙 ArkTS 页面与核心对接代码（均未编译，待开发者账号/权限审核）
- [x] 订阅自动更新（备注/分组/间隔/全部更新）、节点改名/搜索/排序/去重/批量/二维码/备份恢复/诊断/测速（v0.4.0）
- [x] Windows 托盘最小化 + 全局热键（v0.6.0，Win32 原生实现零新依赖）
- [x] 账号登录 + 节点同步（v0.7.0）：weiruan.org 账号注册（邮箱验证）、
  恢复码强制保存、节点/订阅/设置多设备同步、本地加密备份 .cnm13bak
- [x] Xray 双核心（v0.8.0，Windows）：设置切换 sing-box/Xray，
  XHTTP（含 extra/mode）/mKCP（seed/header）/REALITY/Hysteria2 在 Xray 下可用；
  TUIC/AnyTLS 仅 sing-box，选错核心连接时明确提示；
  策略组（balancer leastPing）、链式（dialerProxy）、自定义分流、流量统计
  （Stats API）在 Xray 下对齐；安卓暂只有 sing-box（见下）

## 账号同步与隐私（v0.7.0）

- 零知识端到端加密：节点/订阅/设置在设备上用随机主密钥
  AES-256-GCM 加密后才上传，服务器只存密文，威软科技也看不到你的节点。
- 登录密码经 PBKDF2-HMAC-SHA256（60 万次）分离派生身份钥匙与加密钥匙；
  同步口令（密码本身）永不上传，服务器只存身份钥匙的哈希。
- 注册时生成的恢复码是找回数据的唯一凭证，必须离线保存；
  忘记密码且无恢复码，云端数据无法恢复（我们也恢复不了）。
- 设备专属设置（端口/系统代理/自启/托盘/热键）不同步；
  流量统计与选中节点不同步。注销账号即删除云端密文。
- [ ] cnm13:// 一键导入；后续路线（正式签名安装包/TUN 等）见 dist/ROADMAP.md

## 实验版（iOS 未签名 IPA / 鸿蒙 HAP）

iOS 未签名 IPA 与鸿蒙 HAP 为实验版，单独放在 `experimental`
prerelease，不覆盖正式 Latest。iOS 需 AltStore/Sideloadly
自签名安装（7 天过期），免费账号无 Network Extension 权限、
**连不上节点只能看界面**；鸿蒙 HAP 需本地 DevEco 自签名打包
（GitHub CI 无鸿蒙工具链，不出包），核心未接入前同样连不上。
步骤与风险见 [dist/experimental/README-EXPERIMENTAL.md](dist/experimental/README-EXPERIMENTAL.md)。

## 结构

```
lib/                      Flutter UI（Windows/Android/iOS 共用）
android-src/              Android VpnService+libbox 原创 Kotlin 代码（CI 注入脚手架）
packages/cnm13_core/      核心逻辑 Dart 包（解析/配置生成/测延迟，含单元测试）
harmony/                  鸿蒙 ArkTS 骨架
docs/                     架构与构建说明
assets/logo.png           Logo（红色旋形 C+13）
docs/screenshots/         界面效果图（README 预览，非真机截图）
dist/ROADMAP.md           完善路线图
```

## 开发

核心逻辑测试（只需 Dart SDK）：

```bash
cd packages/cnm13_core
dart pub get
dart test
dart run example/demo.dart
```

UI 构建需 Flutter SDK，见 [docs/BUILD.md](docs/BUILD.md)。

## 许可证与署名

客户端代码以 [GPL-3.0](LICENSE) 许可证开源（全文见仓库根目录 `LICENSE`）。
代理核心使用开源项目 [sing-box](https://github.com/SagerNet/sing-box)
（作者 SagerNet，GPL-3.0），随包分发时保留其许可证与署名。
不卖节点、不内置任何节点与订阅，不收集用户数据。

## 双核心说明（v0.8.0）

- Windows 包内置两个官方核心二进制，CI 下载时校验 SHA256 后才打包：
  sing-box v1.14.12（GPL-3.0）与 Xray-core v26.12.22（MPL-2.0，
  Xray-windows-64.zip SHA256
  `911102b2e68f91e38c44a54081657c25c586a1f4119a809b68e24c2e382a369d`，
  与官方 .dgst 核对一致），geoip/geosite 数据文件随 Xray 一起分发。
  不内置任何节点/订阅。
- 默认 sing-box；设置「代理核心」可切 Xray。XHTTP/mKCP 节点必须用
  Xray，TUIC/AnyTLS 节点必须用 sing-box，选错时连接明确报错提示切换。
- 安卓暂不支持 Xray：官方安卓包是约 35MB 可执行文件+10MB geo 数据，
  Android 10+ 禁止从应用数据目录执行二进制，需 gomobile 构建 libv2ray
  AAR 并适配 VpnService TUN fd，APK 已约 96MB，再加一个核心体积与
  构建链风险都大；本版安卓保持 sing-box，选 Xray 时连接提示切回。
- Xray 下 TUN 暂不可用（路线图第 4 项），Mux/TFO/TLS Fragment 是
  sing-box 专有设置、Xray 下忽略。核心选择是设备专属设置，不同步。

## Code signing policy

Free code signing for this project is provided by the [SignPath Foundation](https://signpath.org/), and signing is performed using [SignPath.io](https://signpath.io/).

- **Signed artifacts:** Windows builds / release binaries of cnm13 published from this repository.
- **Approver:** The repository owner (weiruankeji2025) approves each signing request; only builds from this repository's source code are signed.

### Privacy

cnm13 does not collect user data. Optional account sync uses zero-knowledge encryption: synced data is encrypted on the client before upload and cannot be read by the server.
