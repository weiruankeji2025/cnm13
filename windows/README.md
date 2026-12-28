# Windows 平台工程（待生成）

本目录目前只有本说明，**没有**手写的 Windows 工程，不能直接构建。

## 生成命令

在装有 Flutter SDK（>= 3.32）与 Visual Studio（勾选
“使用 C++ 的桌面开发”工作负载）的 Windows 机器上，于仓库根目录
`workspace/cnm13/` 执行前先备份手写文件（`flutter create` 可能覆盖
`lib/main.dart`、`pubspec.yaml` 等模板文件）：

```powershell
Copy-Item -Recurse lib $env:TEMP\cnm13-lib-backup
Copy-Item pubspec.yaml $env:TEMP\cnm13-pubspec-backup.yaml
flutter create --platforms=windows --project-name cnm13 --org org.weiruan .
# 对照恢复备份中的 lib/ 与 pubspec.yaml（assets、依赖以备份为准），再：
flutter pub get
flutter run -d windows
flutter build windows --release
```

## 注意事项

- TUN 模式在 Windows 上通常依赖 Wintun 驱动且需要管理员权限，
  驱动分发、提权方式（清单/UAC）与 sing-box 核心的进程模型
  待核心 API 定型后决定；第一期 UI 骨架不含驱动与提权逻辑。
- 系统代理模式需写注册表/WinINET 设置，退出时必须恢复原设置，
  接入时要做异常退出兜底，避免用户断网。
- 窗口标题/图标：标题 cnm13，图标用 `assets/logo.png` 生成 `.ico`
  后替换 `windows/runner/resources/app_icon.ico` 并真机核对。
- 发布形态（zip / MSIX / 安装包）与代码签名待定，不要把未签名
  构建当正式版分发。
- 本机当前无 Flutter SDK，以上命令未在本机执行、未验证构建。
