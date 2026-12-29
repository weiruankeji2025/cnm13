# 文章更新材料（weiruan.org 文章 ID 992）

标题：cnm13 多核心代理客户端 v0.8.0 — Xray 双核心（Windows），威软科技制作
特色图：cover-v0.8.0.png（B 终端窗口标准）

正文更新要点：
- Windows 内置 Xray-core 官方 v26.12.22，设置「代理核心」切换
  sing-box/Xray，默认 sing-box；CI 校验 SHA256 后打包，不内置节点。
- XHTTP（含 extra/mode）/mKCP（seed/header）/REALITY/Hysteria2
  在 Xray 下可用；TUIC/AnyTLS 仅 sing-box，选错核心明确提示切换。
- 策略组/链式/自定义分流/流量统计 Xray 下对齐；托盘热键/账号同步保留。
- 安卓暂只有 sing-box（体积与 Android 执行限制），选 Xray 提示切回。
- 核心单测 140/140；8 份生成配置经官方 Xray 二进制校验通过。

四包直链（换 v0.8.0，无旧版残留）：
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.0/cnm13-windows-x64.zip
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.0/cnm13-android-arm64-v8a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.0/cnm13-android-armeabi-v7a.apk
- https://github.com/weiruankeji2025/cnm13/releases/download/v0.8.0/cnm13-android-x86_64.apk
