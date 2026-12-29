标题：cnm13 多核心代理客户端 v0.3.2 — 紧急修复重启丢节点，威软科技制作

正文进度段替换为：
v0.3.2 已发布（紧急修复）：修复 Windows 上关闭软件重开后节点丢失的问题——旧版保存时改名覆盖已存在的状态文件在 Windows 上必然失败，导致添加的节点没落盘。本版改 Windows 安全替换、保存排队、每次变更立即落盘，并能自动找回旧版遗留文件里未落盘的节点/设置，升级后首次打开会自动恢复并提示。含 v0.3.1 性能优化与 v0.3.0 策略组/链式代理/自定义分流/持久化/Android 分架构 APK。Windows 与 Android（arm64-v8a 推荐）下载见 GitHub Release v0.3.2。核心单测 74/74、跨进程重启恢复 e2e 通过；Windows 真机复测待确认，非稳定版；iOS/鸿蒙待开发者账号。

特色图：cover-v0.3.2.png（B 终端窗口标准，1200×675）
下载链接（发布后填 Release 直链）：
- Windows：https://github.com/weiruankeji2025/cnm13/releases/download/v0.3.2/cnm13-windows-x64.zip
- Android arm64-v8a：https://github.com/weiruankeji2025/cnm13/releases/download/v0.3.2/cnm13-android-arm64-v8a.apk
- Android armeabi-v7a：https://github.com/weiruankeji2025/cnm13/releases/download/v0.3.2/cnm13-android-armeabi-v7a.apk
- Android x86_64：https://github.com/weiruankeji2025/cnm13/releases/download/v0.3.2/cnm13-android-x86_64.apk
