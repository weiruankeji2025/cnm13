<p align="center"><img src="assets/logo.png" alt="cnm13 logo" width="160"></p>

# cnm13

威软科技多核心代理客户端。四端一致（Windows / Android / iOS / 鸿蒙），默认亮色主题，可切换深色/跟随系统。
核心使用开源 [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0，保留署名）。界面与代码为自有实现，不照搬任何现有客户端。

> 状态：v0.2.3。Windows 连接自动接管系统代理（断开恢复原设置）、连接后经代理自检并显示结果。导入订阅/添加节点智能识别：订阅 URL、vmess/vless/trojan/ss/hysteria2/tuic/socks 节点链接、裸 base64 vmess、多行批量粘贴均可。无示例节点，不内置节点。Windows 内置 sing-box 子进程、Android libbox+VpnService 已接入代码，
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
- [ ] iOS NetworkExtension / 鸿蒙 VPN Kit（待开发者账号）
- [ ] 策略组、链式代理、cnm13:// 一键导入、订阅自动更新（二期/三期）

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
