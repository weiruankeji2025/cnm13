<p align="center"><img src="assets/logo.png" alt="cnm13 logo" width="160"></p>

# cnm13

威软科技多核心代理客户端。四端一致（Windows / Android / iOS / 鸿蒙），默认亮色主题（E 卡片网格风：图标导航+状态卡+节点卡片网格），深色为 H 品牌红黑风，可切换亮色/深色/跟随系统并记住选择。
核心使用开源 [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0，保留署名）。界面与代码为自有实现，不照搬任何现有客户端。

> 状态：v0.6.0（Windows 托盘与全局热键：托盘右键菜单、双击恢复、关窗最小化到托盘、热键默认 Ctrl+Shift+P 开关代理可改可关；v0.5.0 界面改版与 v0.4.0 对照 v2rayN 补齐的功能全部保留）。核心单测见发布说明。Windows 内置 sing-box 子进程、Android libbox+VpnService；后续完善路线图见 dist/ROADMAP.md。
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
- [ ] cnm13:// 一键导入；后续路线（Xray 双核心/正式签名安装包/TUN/账号同步等）见 dist/ROADMAP.md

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
