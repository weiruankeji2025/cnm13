# cnm13 第一期进度

## 2026-12-29 v0.2.3 系统代理接管+自检（紧急修复）
- 用户实测 v0.2.2 Windows：节点导入成功、显示已连接 127.0.0.1:2080、延迟 180ms，但流量 0、浏览器超时。根因：只起本地代理未设系统代理，TUN 关闭时浏览器不走 2080。
- 修复：Windows 连接成功自动写注册表 Internet Settings 接管系统代理 127.0.0.1:2080（原设置落盘备份、WinInet 通知刷新），断开/退出恢复原设置，崩溃遗留下次启动凭备份恢复；界面连接卡显示系统代理状态。
- 连接后自检：经本地代理请求 generate_204 验证真通，失败弹窗+状态行显示原因（节点不通/系统代理未生效/本地端口未监听），不再只报已连接。
- VMess 字段补齐：scy 原样透传（未知回退 auto）、type 解析保留、空 host/path 不生成空头、h2->http transport、quic transport、kcp 明确报错。
- 验证：核心单测 35/35（新增 vmess 3 项），analyze 无问题；本地双 sing-box VMess e2e（tool/e2e_vmess.sh）http/socks 代理均 200，绕过大陆配置 check 过；系统代理解析单测过。Windows 注册表实机未测（本机 Linux），待用户 Windows 复测。

## 2026-12-29 v0.2.2 导入智能识别
- 用户实测：裸 base64 vmess 内容（无 vmess:// 前缀）粘进导入订阅框被拒。已修：核心层 classifyImportInput 智能识别——http/https 单链接=订阅拉取；vmess/vless/trojan/ss/hysteria2/tuic/socks 链接、裸 base64 vmess、裸 vmess JSON、多行链接=直接解析添加；识别不了才报错并列支持格式。
- 导入订阅与添加节点两弹窗共用同一校验，提示文案写全协议含 vmess；订阅导入节点链接时追加不覆盖、只有订阅 URL 才替换并记录。
- 版本 0.2.2+4，核心单测 32/32（新增裸 base64/多行/订阅 URL/未知 4 项），核心 analyze 无问题。真实节点连通/真机仍待测。

## 2026-12-29 v0.2.1 删除示例节点
- 用户实测批评 v0.2.0 打开有示例节点+假延迟。已彻底删除 Flutter 与鸿蒙端示例节点、假延迟、自动选择假策略组，lib/ 与 harmony/entry 无 example.com。
- 首次打开节点为空：空状态引导「导入订阅 / 添加节点链接」，说明不内置不卖节点需自备；无节点时连接按钮与测延迟禁用。
- 添加节点改为粘贴分享链接真实解析；其他占位文案改真实空状态。流量未连接显示 —，连接后核心实时统计。
- 版本 0.2.1+3，核心测试 28/28，analyze 无问题，dart format 过。真实订阅/真机仍待测。

## 工具链实测（2026-12-29）
- 本机原有：Node 24、Python 3.12、git、clang、cmake；无 Flutter/Dart/Java/Android SDK/Go。
- 已装 Dart SDK 3.14.5 到 workspace/tools/dart-sdk（轻量，实测可用）。
- Flutter + Android SDK 为重型 SDK，本机未装，Windows/Android 包本期未构建，如实记录。

## 里程碑
- [x] 骨架：Flutter UI 工程结构 + 鸿蒙 ArkTS 骨架 + docs 架构/构建
- [x] 核心逻辑：packages/cnm13_core（节点模型、分享链接/订阅/Clash/sing-box 解析、sing-box 配置生成四模式、测延迟接口）
- [x] 核心测试：dart test 22/22 通过；dart analyze 无问题；example/demo.dart 实跑输出配置 JSON
- [x] UI：亮色默认+主题切换、节点列表、连接状态、四模式（骨架，未构建验证）
- [ ] 构建：Windows/Android 包未构建（缺 Flutter/Android SDK）；iOS/鸿蒙未编译（缺 Xcode/DevEco 与开发者账号）
- [ ] 核心接入：sing-box 各端未接入，未真机连通实测

## 下一步
1. 装 Flutter SDK 或用 GitHub Actions 构建 Windows/Android 包
2. 接入 sing-box 核心（Windows 子进程先行，Android libbox+VpnService）
3. 用户提供测试订阅后真机测通
4. 确认后再同步 GitHub + weiruan.org 文章

## 2026-12-29 全部干进展
- [x] sing-box 子进程接口：packages/cnm13_core/lib/src/core_process.dart（定位/版本/配置校验/启停/日志），核心测试增至 24/24 通过，dart analyze 无问题。未内置 sing-box 二进制，未真机测通。
- [x] GitHub Actions 双构建 workflow：.github/workflows/build.yml（核心单测 + Android APK + Windows zip），YAML 自查通过，未在 Actions 实跑。
- [x] 专属封面 dist/cover.png（1200x630 目视自查）、文章稿 dist/article.md、LICENSE GPL-3.0、README logo/署名、.gitignore。
- [ ] 本机 Flutter 构建：克隆的 Flutter SDK 内容触发执行风险检查，已停止且未运行/未使用该 SDK，Android APK 未在本机出包；Windows exe 本机 Linux 不能构建。待用户确认是否继续使用该 SDK，或推送 GitHub 后走 Actions 出包。
- [ ] GitHub 建仓推送与 weiruan.org 发文：需浏览器登录操作（gh 未登录），交回主代理走浏览器；源码包见 dist/cnm13-source.zip。

## 2026-12-29 v0.2.0 接 sing-box 核心
- [x] 下载官方 sing-box v1.14.12（Linux/Windows amd64），SHA256 与官方 release digest 一致；Linux 版实跑 version 正常。
- [x] 本机链路实测：cnm13_core 生成 direct/chain(SOCKS 节点)/全协议示例配置，`sing-box check` 全过；双实例 mixed->SOCKS 节点->本地 HTTP，SOCKS5 与 HTTP 代理均 200；Clash API /version /traffic /connections 正常。脚本 packages/cnm13_core/tool/e2e_local.dart + e2e_local.sh。
- [x] 实测发现并修复：①缺 route.default_domain_resolver 核心拒绝启动；②WireGuard 旧 outbound 格式被拒，改 endpoints；③节点 tag 截断碰撞 duplicate tag，改全 id；④全局/直连带远程规则集导致启动依赖代理下载，改按模式带；⑤download_detour 弃用改 http_client。
- [x] 核心单测 28/28（新增 1.14 兼容回归 4 项），dart analyze 无问题。
- [x] UI 真实接口：RealCoreBridge（桌面子进程启停/校验/Clash API 就绪确认、安卓 MethodChannel、订阅真实拉取解析、真实 TCP 测延迟、流量实时统计、失败弹窗）。示例节点不可连接。
- [x] Windows CI：下载官方 sing-box windows 包、校验 SHA256、内置 exe+dll+LICENSE 进 zip。
- [x] Android 代码：android-src/ 原创 Kotlin（MainActivity VPN 授权 + Cnm13VpnService libbox PlatformInterface 全方法 + TUN fd + protect + 默认网络监控 + 接口枚举），CI 从官方 v1.14.12 构建 libbox AAR（Go 1.26.12/NDK 28）并 javap 核签名后注入构建。注入脚本 patch_android.py 已用假脚手架验证幂等。
- [ ] Actions 双构建实跑结果（待主代理浏览器推送后看）；Kotlin 签名以 CI javap/编译结果为准，失败需按日志修。
- [ ] 真实订阅节点连通、安卓真机 VPN、Windows 真机连接（待用户测试订阅/真机）；本机沙箱外网出口受限，example.com 经代理未通不作配置结论。
- [ ] iOS/鸿蒙仍待开发者账号。
