<p align="center"><img src="assets/logo.png" alt="cnm13 logo" width="160"></p>

# cnm13

威软科技多核心代理客户端。四端一致（Windows / Android / iOS / 鸿蒙），默认亮色主题，可切换深色/跟随系统。
核心使用开源 [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0，保留署名）。界面与代码为自有实现，不照搬任何现有客户端。

> 状态：第一期开发中。核心逻辑已可测试；UI 为骨架；Windows/Android 安装包尚未构建（本机无 Flutter/Android SDK），不要当作可用版下载。

## 功能（规划与进度）

- [x] 订阅解析：Clash YAML、sing-box JSON、通用 Base64 订阅、单条分享链接
- [x] 协议：VMess / VLESS（含 Reality）/ Shadowsocks / Trojan / Hysteria2 / TUIC / WireGuard / SOCKS / HTTP
- [x] sing-box 配置生成：四模式（全局 / 绕过大陆 / 规则 / 直连）、TUN 可选、DNS、规则集
- [x] 节点模型增删改、延迟分级与 TCP 测延迟接口
- [x] Flutter UI 骨架：亮/深/跟随系统主题、节点列表、连接状态、四模式切换
- [x] 鸿蒙 ArkTS 工程骨架（未编译验证）
- [ ] sing-box 核心各端接入（Windows exe / Android libbox+VpnService / iOS NetworkExtension / 鸿蒙 VPN Kit）
- [ ] Windows exe / Android APK 构建与真机实测
- [ ] 策略组、链式代理、cnm13:// 一键导入、订阅自动更新（二期/三期）

## 结构

```
lib/                      Flutter UI（Windows/Android/iOS 共用）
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
