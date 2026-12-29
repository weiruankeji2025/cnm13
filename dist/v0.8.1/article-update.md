# 文章更新材料（weiruan.org 文章 ID 992）

标题：cnm13 多核心代理客户端 v0.8.1 — 托盘点不开修复，威软科技制作
特色图：cover-v0.8.1.png（B 终端窗口标准）

正文更新要点：
- 修复 Windows 关窗进托盘后点不开：旧版只认双击，Win11 隐藏
  图标溢出区首击收起面板、双击传不到应用；改为单击即恢复。
- 主窗口句柄缓存+枚举兜底、恢复验可见性重试；再次双击 exe
  唤醒已有窗口（单实例）；诊断日志 %TEMP%\cnm13-tray.log。
- 安卓无改动；Xray 双核心/账号同步/托盘热键全部保留。
- 核心单测 142/142；Windows 真机待复测。

四包直链（换 v0.8.1，无旧版残留）：
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.1/cnm13-windows-x64.zip
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.1/cnm13-android-arm64-v8a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.1/cnm13-android-armeabi-v7a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.1/cnm13-android-x86_64.apk
