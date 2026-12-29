# 文章更新材料（weiruan.org 文章 ID 992）

标题：cnm13 多核心代理客户端 v0.8.3 — 同步防丢数据 + 托盘换成熟插件，威软科技制作
特色图：cover-v0.8.3.png（B 终端窗口标准）

正文更新要点：
- 修复同步丢节点：云端旧删除墓碑无条件删本地，重新添加的
  节点被自动同步删掉变 0。墓碑只在新于本地变更时才删，
  云端缺失/空包绝不删本地，清零保险自动恢复并回传修复。
- 同步前自动备份（保留 5 份），设置页可一键恢复；
  退出账号不清本地节点。
- 托盘弃用手写 FFI，改成熟插件 tray_manager+window_manager：
  单击恢复、右键菜单、关窗藏托盘；热键保留。
- 核心单测 149/149；托盘真机待复测，未真机验证。

四包直链（换 v0.8.3，无旧版残留）：
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.3/cnm13-windows-x64.zip
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.3/cnm13-android-arm64-v8a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.3/cnm13-android-armeabi-v7a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.3/cnm13-android-x86_64.apk
