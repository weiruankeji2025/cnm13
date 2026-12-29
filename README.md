<p align="center"><img src="assets/logo.png" alt="cnm13 logo" width="160"></p>

# cnm13

威软科技多核心代理客户端。四端一致（Windows / Android / iOS / 鸿蒙），默认亮色主题，可切换深色/跟随系统。
核心使用开源 [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0，保留署名）。界面与代码为自有实现，不照搬任何现有客户端。

> 状态：v0.3.2（紧急修复 Windows 持久化：v0.3.1 在 Windows 上第二次保存起 rename 覆盖已存在状态文件必失败，添加的节点重启即丢；本版改 Windows 安全替换+并发排队+旧版遗留文件自动找回，含 v0.3.1 性能优化与 v0.3.0 全部功能）。策略组（自动测延迟选优/手动切换）、链式代理两跳、自定义分流规则、节点/订阅/主题持久化；Android 改分架构 APK（arm64-v8a 单独包，大幅小于此前 280MB 全架构包，真实体积以 CI 产物为准）。导入智能识别、无示例节点、不内置节点。Windows 内置 sing-box 子进程、Android libbox+VpnService 已接入代码，iOS NetworkExtension 与鸿蒙 ArkTS 代码骨架已补齐但缺开发者账号/权限审核无法编译分发，
> 本机已用官方 sing-box 1.14.12 实测配置校验与本地链路转发（见 PROGRESS.md）；
> 真实订阅节点连通与真机 VPN 待用户测试订阅/真机复测，不要当稳定版日常用。

## 功能（规划与进度）

- [x] 订阅解析：Clash YAML、sing-box JSON、通用 Base64 订阅、单条分享链接
- [x] 协议：VMess / VLESS（含 Reality）/ Shadowsocks / Trojan / Hysteria2 / TUIC / WireGuard / SOCKS / HTTP
- [x] sing-box 配置生成：四模式（全局 / 绕过大陆 / 规则 / 直连）、TUN 可选、DNS、规则集
- [x] 节点模型增删改、延迟分级与 TCP 测延迟接口
- [x] Flutter UI 骨架：亮/深/跟随系统主题、节点列表、连接状态、四模式切换
- [x] 鸿蒙 ArkTS 工程骨架（未编译验证）
- [x] sing-box 核心接入：Windows 内置 exe 子进程、Android libbox+VpnService（CI 构建 libbox AAR）
- [x] 连接/流量/测延迟/订阅导入接真实核心接口，失败弹窗显示原因
- [ ] 真实订阅节点连通与真机 VPN 实测（待用户测试订阅）
- [x] 策略组（urltest 自动选优/selector 手动切换）、链式代理两跳（detour）、自定义分流规则（域名/IP→直连/代理/拦截）、本地持久化
- [x] Android 分架构 APK（arm64-v8a/armeabi-v7a/x86_64 分包）
- [x] iOS NetworkExtension 骨架代码、鸿蒙 ArkTS 页面与核心对接代码（均未编译，待开发者账号/权限审核）
- [ ] cnm13:// 一键导入、订阅自动更新

## 结构

```
lib/                      Flutter UI（Windows/Android/iOS 共用）
android-src/              Android VpnService+libbox 原创 Kotlin 代码（CI 注入脚手架）
packages/cnm13_core/      核心逻辑 Dart 包（解析/配置生成/测延迟，含单元测试）
harmony/                  鸿蒙 ArkTS 骨架
docs/                     架构与构建说明
assets/logo.png           Logo（红色旋形 C+13）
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
