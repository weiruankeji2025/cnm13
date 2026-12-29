# 文章更新材料（weiruan.org 文章 ID 992）

标题：cnm13 多核心代理客户端 v0.8.5 — 全面审计修复：托盘/单实例/导入导出/同步状态，威软科技制作
特色图：cover-v0.8.5.png（B 终端窗口标准）

正文更新要点：
- 托盘点不动根因修复：插件 Windows 事件名对齐（MouseDown）、
  图标绝对路径，失败界面明示不藏窗口。
- 再次双击 exe 唤醒已有窗口（命名事件），失败弹窗说明。
- 新增文件导入/导出到文件；订阅拉取带 UA+超时报错。
- 同步状态侧栏常驻（待同步/已同步时间/失败原因），
  自动同步有提示，同步日志可查。
- 内存优化：图片缓存封顶、藏托盘释放工作集。
- 核心单测 165/165、UI 11/11；真机待复测。

四包直链（换 v0.8.5，无旧版残留）：
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.5/cnm13-windows-x64.zip
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.5/cnm13-android-arm64-v8a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.5/cnm13-android-armeabi-v7a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.5/cnm13-android-x86_64.apk
