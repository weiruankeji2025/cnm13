# iOS 平台工程（待生成）

本目录目前只有本说明，**没有**手写的 iOS 工程，不能直接构建。

## 生成命令

iOS 构建必须在 macOS + Xcode 环境。于仓库根目录 `workspace/cnm13/`
执行前先备份手写文件（`flutter create` 可能覆盖 `lib/main.dart`、
`pubspec.yaml` 等模板文件）：

```bash
cp -r lib /tmp/cnm13-lib-backup && cp pubspec.yaml /tmp/cnm13-pubspec-backup.yaml
flutter create --platforms=ios --project-name cnm13 --org org.weiruan .
# 对照恢复备份中的 lib/ 与 pubspec.yaml（assets、依赖以备份为准），再：
flutter pub get
open ios/Runner.xcworkspace   # 配置签名 Team / Bundle ID
flutter run                    # 真机调试（VPN 功能模拟器不可验）
```

## 注意事项

- Bundle ID 建议 `org.weiruan.cnm13`，生成后在 Xcode 中定死再接核心。
- VPN/TUN 需 Network Extension（Packet Tunnel Provider）能力与
  对应 entitlement、App Group，sing-box 核心需以 xcframework
  形式嵌入扩展进程；这涉及付费开发者账号与审核口径，
  待核心 API 与上架策略定型后决定。第一期 UI 骨架不含扩展工程。
- 应用图标：用 `assets/logo.png` 生成 AppIcon 各尺寸（注意 iOS
  图标不能带透明通道，需铺白底），生成后真机核对。
- 本机当前无 Flutter SDK / Xcode，以上命令未在本机执行、未验证构建。
