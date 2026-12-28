# cnm13 第一期进度

## 工具链实测（2026-12-29）
- 本机原有：Node 24、Python 3.12、git、clang、cmake；无 Flutter/Dart/Java/Android SDK/Go。
- 已装 Dart SDK 3.14.5 到 workspace/tools/dart-sdk（轻量，实测可用）。
- Flutter + Android SDK 为重型 SDK，本机未装，Windows/Android 包本期未构建，如实记录。

## 里程碑
- [x] 骨架：Flutter UI 工程结构 + 鸿蒙 ArkTS 骨架 + docs 架构/构建
- [x] 核心逻辑：packages/cnm13_core（节点模型、分享链接/订阅/Clash/sing-box 解析、sing-box 配置生成四模式、测延迟接口）
- [x] 核心测试：dart test 22/22 通过；dart analyze 无问题；example/demo.dart 实跑输出配置 JSON
- [x] UI：亮色默认+主题切换、节点列表、连接状态、四模式（骨架，未构建验证）
- [ ] 构建：Windows/Android 包未构建（缺 Flutter/Android SDK）；iOS/鸿蒙未编译（缺 Xcode/DevEco 与开发者账号）
- [ ] 核心接入：sing-box 各端未接入，未真机连通实测

## 下一步
1. 装 Flutter SDK 或用 GitHub Actions 构建 Windows/Android 包
2. 接入 sing-box 核心（Windows 子进程先行，Android libbox+VpnService）
3. 用户提供测试订阅后真机测通
4. 确认后再同步 GitHub + weiruan.org 文章

## 2026-12-29 全部干进展
- [x] sing-box 子进程接口：packages/cnm13_core/lib/src/core_process.dart（定位/版本/配置校验/启停/日志），核心测试增至 24/24 通过，dart analyze 无问题。未内置 sing-box 二进制，未真机测通。
- [x] GitHub Actions 双构建 workflow：.github/workflows/build.yml（核心单测 + Android APK + Windows zip），YAML 自查通过，未在 Actions 实跑。
- [x] 专属封面 dist/cover.png（1200x630 目视自查）、文章稿 dist/article.md、LICENSE GPL-3.0、README logo/署名、.gitignore。
- [ ] 本机 Flutter 构建：克隆的 Flutter SDK 内容触发执行风险检查，已停止且未运行/未使用该 SDK，Android APK 未在本机出包；Windows exe 本机 Linux 不能构建。待用户确认是否继续使用该 SDK，或推送 GitHub 后走 Actions 出包。
- [ ] GitHub 建仓推送与 weiruan.org 发文：需浏览器登录操作（gh 未登录），交回主代理走浏览器；源码包见 dist/cnm13-source.zip。
