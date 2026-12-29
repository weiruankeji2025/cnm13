标题：cnm13 多核心代理客户端 v0.6.0 — Windows 托盘与全局热键，威软科技制作

正文进度段替换为：
v0.6.0 已发布（完善路线图第 1 项）：Windows 新增托盘与全局热键——托盘右键菜单可显示/隐藏窗口、连接/断开、切换代理模式（全局/绕过大陆/规则/直连，当前模式打勾）、退出；双击托盘图标恢复窗口；关闭窗口默认最小化到托盘继续运行（设置可关，首次有气泡提示，托盘初始化失败时关窗自动走正常退出不藏窗口）；全局热键默认 Ctrl+Shift+P 在任意窗口一键开关代理，设置可改（支持 Ctrl/Alt/Shift/Win 组合与字母/数字/F1-F12 等）可关，与其他程序冲突时报错提示并保留旧热键不崩溃。托盘为 Win32 API 原生实现、零新依赖。v0.5.0 界面（E 卡片网格亮色+H 红黑深色）与全部功能保留：节点改名（重启与订阅刷新都不丢）、搜索/排序/去重/多选批量/收藏/二维码/编辑、订阅备注分组自动更新、真连接延迟、PAC、DNS、日志、诊断、备份恢复、开机自启、检查更新、策略组/链式/分流。GitHub README 已新增界面预览图（效果图，非真机截图）。后续路线：Xray 双核心、正式签名+Windows 安装包、TUN 模式、真机测速优化、iOS/鸿蒙（卡开发者账号）、账号登录同步节点（零知识端到端加密设计已出，待拍板）。鸿蒙「卓易通」可尝试装安卓 arm64 包，但据用户反馈容器内 VPN 大概率只覆盖容器里的安卓应用、鸿蒙原生应用不走隧道，且 cnm13 安卓版真机与卓易通均未实测，不要当已验证可用。Windows 与 Android（arm64-v8a 推荐）下载见 GitHub Release v0.6.0。核心单测 111/111、界面冒烟 4/4；Windows 托盘/热键真机复测待确认，非稳定版；iOS/鸿蒙待开发者账号。

特色图：cover-v0.6.0.png（B 终端窗口标准，1200×675，含托盘菜单与热键元素）
下载链接：
- Windows：https://github.com/weiruankeji2025/cnm13/releases/download/v0.6.0/cnm13-windows-x64.zip
- Android arm64-v8a：https://github.com/weiruankeji2025/cnm13/releases/download/v0.6.0/cnm13-android-arm64-v8a.apk
- Android armeabi-v7a：https://github.com/weiruankeji2025/cnm13/releases/download/v0.6.0/cnm13-android-armeabi-v7a.apk
- Android x86_64：https://github.com/weiruankeji2025/cnm13/releases/download/v0.6.0/cnm13-android-x86_64.apk
