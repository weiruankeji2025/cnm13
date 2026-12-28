# Android 平台工程（待生成）

本目录目前只有本说明，**没有**手写的 Android 工程，不能直接构建。

## 生成命令

在装有 Flutter SDK（>= 3.32）与 Android SDK 的机器上，于仓库根目录
`workspace/cnm13/` 执行前先备份手写文件（`flutter create` 可能覆盖
`lib/main.dart`、`pubspec.yaml` 等模板文件）：

```bash
cp -r lib /tmp/cnm13-lib-backup && cp pubspec.yaml /tmp/cnm13-pubspec-backup.yaml
flutter create --platforms=android --project-name cnm13 --org org.weiruan .
# 对照恢复备份中的 lib/ 与 pubspec.yaml（assets、依赖以备份为准），再：
flutter pub get
flutter run            # 真机/模拟器调试
flutter build apk --release
```

## 注意事项

- 包名建议 `org.weiruan.cnm13`（生成后核对 `android/app/build.gradle*`
  的 `applicationId` 与 `AndroidManifest.xml`，改名要在接核心前定死）。
- VPN/TUN 需 `VpnService` + 前台服务权限与通知，sing-box 核心以
  AAR/JNI 或子进程方式接入的方案待核心 API 定型后决定；
  第一期 UI 骨架不含任何 VPN 权限声明，不要据此宣称可代理。
- Release 签名 keystore 不要提交进仓库；上架/分发前再定签名与
  `versionCode/versionName` 策略。
- 应用图标：用 `assets/logo.png`（红色旋形 C+13）生成各密度
  mipmap，生成后真机核对不要裁切。
- 本机当前无 Flutter SDK，以上命令未在本机执行、未验证构建。
