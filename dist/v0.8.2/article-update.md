# 文章更新材料（weiruan.org 文章 ID 992）

标题：cnm13 多核心代理客户端 v0.8.2 — 账号同步 405 + 托盘点不开修复，威软科技制作
特色图：cover-v0.8.2.png（B 终端窗口标准）

正文更新要点：
- 修复已登录点「立即同步」报 405：同步上传 PUT/注销 DELETE
  打到站点根路径被 nginx 拦截，接口改走 /index.php/wp-json/。
- 服务端不用改、账号不用重注册，升级后直接同步。
- 修复管理员运行时托盘单击/双击/右键无反应（UIPI 拦截回调，已放行）。
- Xray 双核心、零知识加密同步全部保留。
- 核心单测 143/143；真机同步与托盘待复测。

四包直链（换 v0.8.2，无旧版残留）：
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.2/cnm13-windows-x64.zip
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.2/cnm13-android-arm64-v8a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.2/cnm13-android-armeabi-v7a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.2/cnm13-android-x86_64.apk
