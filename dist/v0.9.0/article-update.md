# 文章更新材料（weiruan.org 文章 ID 992）

标题：cnm13 多核心代理客户端 v0.9.0 — TUN 模式 + Windows 安装包，招募真机测试，威软科技制作
特色图：cover-v0.9.0.png（B 终端窗口专属封面，已目视自查）

正文更新要点：
- 新增 TUN 模式（sing-box，auto_route/strict_route 防 DNS 泄漏，
  与系统代理互斥，需管理员，失败自动回滚撤路由恢复代理）。
- 新增 Windows 安装包 cnm13-setup-v0.9.0.exe（+sha256），
  升级/卸载不碰 %APPDATA%\cnm13 数据；未签名，SmartScreen 点
  「更多信息→仍要运行」。
- 如实标注：TUN/安装包/托盘修复未真机验证，招募帮测，
  反馈提 GitHub Issue。核心单测 173/173、UI 11/11、CI 全绿。

下载直链（换 v0.9.0，无旧版残留）：
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.9.0/cnm13-setup-v0.9.0.exe
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.9.0/cnm13-windows-x64.zip
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.9.0/cnm13-android-arm64-v8a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.9.0/cnm13-android-armeabi-v7a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.9.0/cnm13-android-x86_64.apk
