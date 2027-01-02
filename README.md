<p align="center"><img src="assets/logo.png" alt="cnm13 logo" width="160"></p>

# cnm13

威软科技多核心代理客户端。Windows / Android / 鸿蒙三端（iOS 未签名实验版另见 Release）。v1.1.0 起界面为 M 混搭版（桌面 Clash 风侧栏+深色状态大卡+节点卡网格、安卓大圆钮主页、节点页分组列表，红/蓝/绿配色大圆角）；主题可切换：M 混搭·浅色 / M 混搭·深色 / C 玻璃拟态蓝紫 / D 圆润活泼 + 跟随系统（亮=M浅、深=M深），记住选择并随账号同步，旧主题设置原样兼容。
双核心：开源 [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0，默认）+
[Xray-core](https://github.com/XTLS/Xray-core)（MPL-2.0，Windows 第二核心，设置里切换），均保留署名。界面与代码为自有实现，不照搬任何现有客户端。

> 状态：**v1.1.10**（2027-01-02，guo 真机测 v1.1.9 其他通、微信仍当前网络不可用，国内直连全链路修复。未真机验证，等 guo 复测；v1.1.9 guo 真机测 v1.1.8 微信被阻断、GitHub/NodeSeek 连不上，增量修复：TUN stack 改 mixed、MTU 9000、恢复 platform.http_proxy 带国内 bypass。未真机验证，等 guo 复测；v1.1.8 guo 真机测 v1.1.7 微信还是反复断网，增量修复：绕过大陆/规则模式 TUN 排除微信包名 com.tencent.mm 系统层直连、安卓移除 platform.http_proxy、reject/QUIC block 只保留全局模式。未真机验证，等 guo 复测；v1.1.7 guo 真机测 v1.1.6 连接通但对大陆连接有干扰、微信反复拉取朋友圈看不到图、后台连接不稳定，增量修复：安卓 TUN 改 IPv4-only 防微信 HTTPDNS IPv6 进 TUN 反复重试、QUIC/DoT/STUN reject 移到国内直连之后不再杀国内 QUIC、系统 HTTP 代理加国内 bypass_domain；Activity dispose 不再误拆 VPN、设置页加电池优化豁免入口、Doze idle 时核心 pause/wake、后台停 Dart 定时器探活。未真机验证，等 guo 复测；v1.1.6 guo 增量修复对齐官方 SFA/sing-box：去 setUnderlyingNetworks、默认接口同步预置上报、getInterfaces 全字段、findConnectionOwner、platform.http_proxy、stack 钉 system、sniff/DNS hijack、QUIC/DoT/STUN reject、tun 不写 dns_mode/dns_address；v1.1.5 guo 真机测 v1.1.4 真连通 187ms、刚打开 github 后一秒断增量修复：默认接口通知风暴去重、安卓探活失败只提示不自动拆 VPN、selector 先回读一致不 PUT、安卓 DNS ipv4_only、onLost 先找替补接口、selector/urltest 不打断存量连接；v1.1.4 两节点不通修复：头号根因 getInterfaces 未填 flags、核心可用接口列表恒空致 auto_detect_interface 出站绑定不到接口，现填 IFF_UP|IFF_RUNNING 且只暴露有 INTERNET 的物理接口；另加核心日志回传诊断页、连接后 selector 强制指向所选节点并回读校验、安卓日志至少 info、DoH 显式 SNI/Host、裸 TCP 剥离 ALPN h2、trojan/Reality 强制 TLS、SS plugin 解析与 outbound、Clash/VMess/sing-box 解析补字段、策略组选中失效回退全局选中；v1.1.3 安卓全链路审查修复；v1.1.2 TUN 默认路由/DNS 兜底；v1.1.1 规则集内置；v1.1.0 M 混搭版 UI + 安卓闪退修复），下载链接见下。安卓闪退根因：Android 14+ 前台服务 specialUse 类型缺 FOREGROUND_SERVICE_SPECIAL_USE 权限且 startForeground 未带类型，点连接抛 SecurityException 崩进程；v1.1.0 已补权限/类型并全路径兜底报错（对照 sing-box 官方安卓客户端与 Google ToyVpn 声明），待真机复测。在 v1.0.0 正式版（四主题可切换、真延迟测试、稳定性修复、托盘双击隐藏、TUN 模式、Windows 安装包、个人中心、Xray 双核心、零知识账号同步）基础上，v1.0.1 修托盘保活、v1.0.2 加系统代理恢复保障、v1.0.3 全端换 cnm13 专有红色 C 形标志图标（Windows/安卓已随包发布，鸿蒙/fastlane/iOS 图标文件已同步更新）。Windows 内置 sing-box+Xray 双子进程、Android libbox+VpnService（只有 sing-box）。
> 真机验证现状（如实）：托盘**单击弹出已由作者真机确认正常**；托盘双击隐藏、关窗进托盘保活、四主题真机效果、真延迟数值、QUIC 阻断后稳定性、TUN、安装包真实安装、新图标显示、系统代理恢复（强杀后重开/连着卸载/一键恢复）**均待真机复测，招募帮测**，反馈请提 GitHub Issue。
> 鸿蒙「卓易通」兼容说明：卓易通是鸿蒙上的安卓兼容容器，可尝试装 cnm13 安卓 arm64 包；据用户反馈，容器内 VPN 大概率只覆盖容器里的安卓应用，鸿蒙原生应用不走隧道。cnm13 安卓版真机与卓易通均未实测，不要当已验证可用；鸿蒙原生应用需等鸿蒙原生版（待华为开发者账号与 VPN 权限审核）。
> 帮测反馈欢迎提 Issue；测通或出问题都请说明系统版本、核心（sing-box/Xray）、模式（系统代理/TUN）。

## 界面预览（M 混搭版，v1.1.0）

桌面端侧栏+深色状态大卡（真实流量曲线）+节点卡延迟弧环；安卓主页深蓝星空大圆钮+常用节点卡；节点页分组列表。效果图在 `ui-m-hybrid/`（桌面/安卓/节点页深浅各一，代码渲染示意、非真机截图）。
主题在设置页/主页/顶栏菜单可切换：M 混搭·浅色 / M 混搭·深色 / C 玻璃拟态 / D 圆润活泼 + 跟随系统，记住选择并随账号同步。

| A 现代极简 | B 深色专业 |
| --- | --- |
| ![A 现代极简](docs/screenshots/design-A.png) | ![B 深色专业](docs/screenshots/design-B.png) |
| **C 玻璃拟态** | **D 圆润活泼** |
| ![C 玻璃拟态](docs/screenshots/design-C.png) | ![D 圆润活泼](docs/screenshots/design-D.png) |

## 下载（最新版 v1.1.10）

- 最新发布页：https://github.com/weiruankeji2025/cnm13/releases/latest
- v1.1.10 发布页：https://github.com/weiruankeji2025/cnm13/releases/tag/v1.1.10
- Windows 安装包：https://github.com/weiruankeji2025/cnm13/releases/download/v1.1.10/cnm13-setup-v1.1.10.exe
- Windows 绿色包：https://github.com/weiruankeji2025/cnm13/releases/download/v1.1.10/cnm13-windows-x64.zip
- Android arm64：https://github.com/weiruankeji2025/cnm13/releases/download/v1.1.10/cnm13-android-arm64-v8a.apk （另有 armeabi-v7a / x86_64）

> **未签名说明**：SignPath Foundation 免费签名申请已于 2026-12-30 被拒
> （理由：项目公开信任/可见度信号不足，待知名度提升后可重申），
> 因此安装包暂未签名。Windows SmartScreen 拦截时点「更多信息 → 仍要运行」；
> 安装包附 .sha256 校验文件可核对完整性。

## 真延迟测试与稳定性（v1.0.0）

- **真延迟**：单节点/「测全部真延迟」（限并发 4）经各节点代理请求
  generate_204（gstatic / cp.cloudflare，借鉴 v2rayN 真连接延迟）计时；
  节点卡分开显示「真 X ms / TCP Y ms」，真延迟测不到标「真 —」并回退
  TCP 握手测延迟（不冒充真通），真延迟持久化保存。
- **稳定性修复**（治「显示已连接、自检通、浏览器空白」假连接）：
  默认阻断 QUIC（UDP/443，sing-box+Xray 双核心，用户自定义分流规则优先），
  强制浏览器回退 TCP 走代理——系统代理不承载 UDP，Chrome HTTP/3 绕代理
  直连是空白主因；TCP Fast Open 默认关（中间盒丢带数据 SYN 致假连接）；
  每 20 秒经代理探活，连接卡显示真连通/不稳定/假连接，连续失败 3 次
  自动重连核心，仍失败提示切节点，不再静默假连接。

## v1.0.3 新图标 / v1.0.2 代理恢复 / v1.0.1 托盘保活

- **新图标（v1.0.3）**：Windows exe/桌面快捷方式/托盘/安装包、
  安卓桌面图标（含自适应图标）全部换为 cnm13 专有红色 C 形标志
  （`assets/logo.png` / `assets/logo.ico`）。此前 CI `flutter create`
  生成脚手架后默认 Flutter 图标未被覆盖，是我们的疏忽，本版已修。
- **系统代理恢复保障（v1.0.2，合并进 v1.0.3）**：连接时 cnm13 接管
  Windows 系统代理（IE 代理），火绒等安全软件报「IE 代理配置错误」
  属正常接管、不要点其修复（会取消代理）；断开/退出无条件恢复原
  代理设置，恢复失败重试一次、仍失败弹窗明示，设置页有
  「一键恢复系统代理」按钮。接管事务化（写注册表失败立即回滚）、
  残留匹配任意 127.0.0.1 端口、PAC 只认自家 `/proxy.pac`、
  备份损坏时关闭死端口代理保上网；卸载时自动按备份恢复系统代理，
  不删 `%APPDATA%\cnm13` 用户数据。强杀/崩溃后重新打开 cnm13
  会自动恢复残留代理。
- **托盘保活（v1.0.1）**：修复关窗进托盘后浏览器失效
  （ERR_CONNECTION_RESET）。根因是藏托盘时 EmptyWorkingSet 把
  Dart VM 工作集整页出，探活被拖超时误判假连接、自动重连拆掉
  好连接；现藏托盘只 hide（同 Clash Verge/v2rayN），隐藏期间
  探活失败不触发自动重连，窗口恢复时清零探活立即复探并复核
  系统代理、被清掉自动补回。

## 托盘 / TUN / 安装包

- 托盘：单击弹出（作者真机已确认）、500ms 内第二次点击判定双击隐藏到托盘
  （待复测）、右键菜单、单实例唤醒、全局热键 Ctrl+Shift+P 开关代理；
  关窗进托盘保活（v1.0.1，只 hide 不 trim 工作集，隐藏期探活失败
  不拆连接，待复测：连接后关窗等 2 分钟浏览器应持续可用）。
- TUN 模式（sing-box，需管理员提权）：auto_route 全流量 + DNS 劫持防泄漏，
  与系统代理互斥，失败回滚停核心撤路由恢复代理；Xray+TUN 拦截提示。
  **未真机验证**，招募帮测（UAC 提权/全流量/DNS/断开恢复/共存）。
- Windows 安装包（Inno Setup，含静默装卸 CI 冒烟）：**真实安装未真机验证**，
  未签名见上。

## 功能（规划与进度）

- [x] 订阅解析：Clash YAML、sing-box JSON、通用 Base64 订阅、单条分享链接
- [x] 协议：VMess / VLESS（含 Reality）/ Shadowsocks / Trojan / Hysteria2 / TUIC / WireGuard / SOCKS / HTTP
- [x] sing-box 配置生成：四模式（全局 / 绕过大陆 / 规则 / 直连）、TUN 可选、DNS、规则集
- [x] 节点模型增删改、延迟分级、TCP 测延迟 + 真延迟测试（v1.0.0，经代理 generate_204，真/TCP 双延迟分开显示）
- [x] Flutter UI：四主题 A 现代极简/B 深色专业/C 玻璃拟态/D 圆润活泼+跟随系统可切换（v1.0.0）、节点卡片、连接状态、四模式切换
- [x] 鸿蒙 ArkTS 工程骨架（未编译验证）
- [x] sing-box 核心接入：Windows 内置 exe 子进程、Android libbox+VpnService（CI 构建 libbox AAR）
- [x] 连接/流量/测延迟/订阅导入接真实核心接口，失败弹窗显示原因
- [x] 托盘保活（v1.0.1）：藏托盘只 hide、隐藏期探活不重连、恢复复探+复核系统代理
- [x] 系统代理恢复保障（v1.0.2）：退出无条件恢复/一键恢复/事务化回滚/卸载自动恢复
- [x] 专有图标（v1.0.3）：Windows exe/快捷方式/托盘/安装包、安卓桌面（含自适应）红色 C 形标志
- [ ] 真机复测：托盘双击隐藏/托盘保活/四主题/真延迟/QUIC 稳定性/TUN/安装包/新图标/代理恢复（招募帮测中）
- [x] 策略组（urltest 自动选优/selector 手动切换）、链式代理两跳（detour）、自定义分流规则（域名/IP→直连/代理/拦截）、本地持久化
- [x] Android 分架构 APK（arm64-v8a/armeabi-v7a/x86_64 分包）
- [x] iOS NetworkExtension 骨架代码、鸿蒙 ArkTS 页面与核心对接代码（均未编译，待开发者账号/权限审核）
- [x] 订阅自动更新（备注/分组/间隔/全部更新）、节点改名/搜索/排序/去重/批量/二维码/备份恢复/诊断/测速（v0.4.0）
- [x] Windows 托盘最小化 + 全局热键（v0.6.0，Win32 原生实现零新依赖）
- [x] 账号登录 + 节点同步（v0.7.0）：weiruan.org 账号注册（邮箱验证）、
  恢复码强制保存、节点/订阅/设置多设备同步、本地加密备份 .cnm13bak
- [x] Xray 双核心（v0.8.0，Windows）：设置切换 sing-box/Xray，
  XHTTP（含 extra/mode）/mKCP（seed/header）/REALITY/Hysteria2 在 Xray 下可用；
  TUIC/AnyTLS 仅 sing-box，选错核心连接时明确提示；
  策略组（balancer leastPing）、链式（dialerProxy）、自定义分流、流量统计
  （Stats API）在 Xray 下对齐；安卓暂只有 sing-box（见下）

## 账号同步与隐私（v0.7.0）

- 零知识端到端加密：节点/订阅/设置在设备上用随机主密钥
  AES-256-GCM 加密后才上传，服务器只存密文，威软科技也看不到你的节点。
- 登录密码经 PBKDF2-HMAC-SHA256（60 万次）分离派生身份钥匙与加密钥匙；
  同步口令（密码本身）永不上传，服务器只存身份钥匙的哈希。
- 注册时生成的恢复码是找回数据的唯一凭证，必须离线保存；
  忘记密码且无恢复码，云端数据无法恢复（我们也恢复不了）。
- 设备专属设置（端口/系统代理/自启/托盘/热键）不同步；
  流量统计与选中节点不同步。注销账号即删除云端密文。
- [ ] cnm13:// 一键导入；后续路线（正式签名安装包/TUN 等）见 dist/ROADMAP.md

## 实验版（iOS 未签名 IPA / 鸿蒙 HAP）

iOS 未签名 IPA 与鸿蒙 HAP 为实验版，单独放在 `experimental`
prerelease，不覆盖正式 Latest。iOS 需 AltStore/Sideloadly
自签名安装（7 天过期），免费账号无 Network Extension 权限、
**连不上节点只能看界面**；鸿蒙 HAP 需本地 DevEco 自签名打包
（GitHub CI 无鸿蒙工具链，不出包），核心未接入前同样连不上。
步骤与风险见 [dist/experimental/README-EXPERIMENTAL.md](dist/experimental/README-EXPERIMENTAL.md)。

## 结构

```
lib/                      Flutter UI（Windows/Android/iOS 共用）
android-src/              Android VpnService+libbox 原创 Kotlin 代码（CI 注入脚手架）
packages/cnm13_core/      核心逻辑 Dart 包（解析/配置生成/测延迟，含单元测试）
harmony/                  鸿蒙 ArkTS 骨架
docs/                     架构与构建说明
assets/logo.png           Logo（红色 C 形标志）
docs/screenshots/         界面效果图（README 预览，非真机截图）
dist/ROADMAP.md           完善路线图
```

## 开发

核心逻辑测试（只需 Dart SDK）：

```bash
cd packages/cnm13_core
dart pub get
dart test
dart run example/demo.dart
```

UI 构建需 Flutter SDK，见 [docs/BUILD.md](docs/BUILD.md)。

## 许可证与署名

客户端代码以 [GPL-3.0](LICENSE) 许可证开源（全文见仓库根目录 `LICENSE`）。
代理核心使用开源项目 [sing-box](https://github.com/SagerNet/sing-box)
（作者 SagerNet，GPL-3.0），随包分发时保留其许可证与署名。
不卖节点、不内置任何节点与订阅，不收集用户数据。

## 双核心说明（v0.8.0）

- Windows 包内置两个官方核心二进制，CI 下载时校验 SHA256 后才打包：
  sing-box v1.14.12（GPL-3.0）与 Xray-core v26.12.22（MPL-2.0，
  Xray-windows-64.zip SHA256
  `911102b2e68f91e38c44a54081657c25c586a1f4119a809b68e24c2e382a369d`，
  与官方 .dgst 核对一致），geoip/geosite 数据文件随 Xray 一起分发。
  不内置任何节点/订阅。
- 默认 sing-box；设置「代理核心」可切 Xray。XHTTP/mKCP 节点必须用
  Xray，TUIC/AnyTLS 节点必须用 sing-box，选错时连接明确报错提示切换。
- 安卓暂不支持 Xray：官方安卓包是约 35MB 可执行文件+10MB geo 数据，
  Android 10+ 禁止从应用数据目录执行二进制，需 gomobile 构建 libv2ray
  AAR 并适配 VpnService TUN fd，APK 已约 96MB，再加一个核心体积与
  构建链风险都大；本版安卓保持 sing-box，选 Xray 时连接提示切回。
- Xray 下 TUN 暂不可用（路线图第 4 项），Mux/TFO/TLS Fragment 是
  sing-box 专有设置、Xray 下忽略。核心选择是设备专属设置，不同步。
