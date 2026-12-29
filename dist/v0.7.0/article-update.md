# 文章更新材料（weiruan.org 文章 ID 992）

标题：cnm13 多核心代理客户端 v0.7.0 — 账号登录与节点同步（零知识加密），威软科技制作
特色图：cover-v0.7.0.png（B 终端窗口标准）

正文更新要点：
- 设置页「账号与同步」：注册（邮箱验证）/登录/退出/立即同步；
  节点/订阅/设置多设备同步，本地变更自动同步、离线留队列。
- 零知识加密：PBKDF2 60 万次 + AES-256-GCM，服务器只存密文，
  同步口令永不上传；恢复码强制保存，忘密码可重置、无恢复码不可恢复。
- 本地加密备份 .cnm13bak 导出/导入。
- v0.6.0 托盘热键与此前功能全保留；核心单测 126/126。

四包直链（换 v0.7.0，无旧版残留）：
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.7.0/cnm13-windows-x64.zip
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.7.0/cnm13-android-arm64-v8a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.7.0/cnm13-android-armeabi-v7a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.7.0/cnm13-android-x86_64.apk
