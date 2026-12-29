# cnm13 v0.8.0 — Xray 双核心（Windows）

Windows 版内置第二个核心 Xray-core，设置「代理核心」可切换
sing-box / Xray（默认 sing-box）。XHTTP、mKCP 这类 sing-box
不支持的节点，现在切到 Xray 就能连。

## 双核心

- Xray-core 官方 v26.12.22（MPL-2.0），CI 下载校验 SHA256 后打包，
  geoip/geosite 数据随包；不内置任何节点/订阅。
- XHTTP（含 extra/mode）、mKCP（seed/header）、REALITY、
  Hysteria2（salamander 混淆）在 Xray 下可用；
  TUIC/AnyTLS 仅 sing-box。选错核心连接时明确提示切换，不装能连。
- 策略组自动选择（balancer leastPing）、链式代理、自定义分流、
  四模式、流量统计在 Xray 下对齐；系统代理/托盘/热键/账号同步保留。
- 核心选择是设备专属设置，不参与账号同步。
- 安卓暂只有 sing-box：官方安卓 Xray 包体积大且受 Android 执行
  限制，需单独构建链；安卓选 Xray 时连接会提示切回 sing-box。
- Xray 下 TUN 暂不可用；Mux/TFO/TLS Fragment 为 sing-box 专有设置。

## 验证

- 核心单测 140/140（新增 Xray 配置/解析/统计 14 项），UI 冒烟 4/4。
- 生成器输出 8 份配置（四模式/策略组/链式/自定义规则）经官方
  Xray v26.12.22 二进制 `run -test` 全部通过。
- Windows 真机与真实 XHTTP/mKCP 节点连通待用户复测。

下载：Windows zip / 安卓 arm64 / armeabi-v7a / x86_64 分架构 APK。
威软科技制作，核心 sing-box（GPL-3.0）+ Xray-core（MPL-2.0）。
