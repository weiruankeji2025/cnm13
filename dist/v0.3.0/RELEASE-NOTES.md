# cnm13 v0.3.0

威软科技多核心代理客户端，核心 sing-box v1.14.12（GPL-3.0，保留署名）。

## 本版变化（后续期推进）
- Android 瘦身：改分架构 APK，arm64-v8a 单独包（另有 armeabi-v7a / x86_64），不再是 280MB 全架构包；请按手机架构下载，绝大多数手机选 arm64-v8a。
- 策略组：自动选择（测延迟选最快，sing-box urltest）/ 手动切换（selector）。
- 链式代理：两跳配置（入口节点 → 出口节点，detour 实现；WireGuard 节点暂不支持链式，会明确报错）。
- 自定义分流规则：域名后缀/关键字/IP CIDR → 直连/代理/拦截，可增删启停。
- 持久化：节点、订阅、主题、模式、TUN、策略组、链式、规则重启不丢。
- iOS NetworkExtension 与鸿蒙 ArkTS 代码骨架补齐（缺开发者账号/权限审核，本版仍无 iOS/鸿蒙安装包）。
- 核心单测 48/48；sing-box 配置校验 8/8。

## 下载
- Android：cnm13-android-arm64-v8a.apk（推荐）/ cnm13-android-armeabi-v7a.apk / cnm13-android-x86_64.apk
- Windows：cnm13-windows-x64.zip（解压运行，含 sing-box.exe）

未测：真实订阅节点连通、真机连接、链式真实流量，待测试订阅复测；本版仍非稳定版。
不卖节点、不内置订阅、不收集数据。GPL-3.0。
