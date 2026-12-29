# cnm13 第一期进度

## 2026-12-29 v0.8.1 托盘点不开修复（真机反馈）
- 用户 v0.7.0 真机：关窗进托盘后点不开、任务栏无图标。根因判断：
  旧版只认 WM_LBUTTONDBLCLK，Win11 隐藏图标溢出区首击收起面板、
  双击传不到应用；且主窗口每次现找、无日志无法定位。
- 修复：NIM_SETVERSION v4 + 单击/NIN_SELECT 恢复、句柄缓存验活+
  EnumWindows 兜底、置顶切换+可见性验后重试、单实例互斥体唤醒、
  诊断日志 %TEMP%\cnm13-tray.log。核心层事件映射纯逻辑可单测。
- 验证：核心单测 142/142、UI 冒烟 4/4、analyze 仅原有提示。
- 未测：Windows 真机单击恢复/右键菜单/单实例唤醒（待用户复测，
  不行发回 cnm13-tray.log）。

## 2026-12-29 v0.8.0 Xray 双核心（路线图第 2 项）
- Windows 内置 Xray-core 官方 v26.12.22（SHA256 与官方 .dgst 核对），
  设置切换核心（默认 sing-box，设备专属不同步）；XHTTP/mKCP/REALITY/
  Hysteria2 在 Xray 下可用，TUIC/AnyTLS 仅 sing-box，选错明确提示。
- 核心层 xray_config.dart（flat settings/balancer/dialerProxy/Stats API）
  + XrayProcess；节点模型加 extra/transportMode/seed 并解析分享链接。
- 安卓评估结论：官方安卓包 35MB 可执行文件+10MB geo，W^X 限制需
  libv2ray gomobile 链，APK 已 96MB，本版 Windows 先行、安卓提示切回。
- 验证：核心单测 140/140；8 份生成配置经官方 Xray 二进制 run -test
  全过；XrayProcess 启动/统计查询本机实测通。
- 未测：Windows 真机 Xray 连接/系统代理/托盘热键下切换核心、
  真实 XHTTP/mKCP 节点连通。

## 2026-12-29 v0.7.0 账号登录与节点同步（路线图第 7 项，用户拍板插队）
- 拍板：开放注册+邮箱验证+限流、恢复码强制、节点/订阅/设置同步。
- 核心层 sync_crypto.dart（SHA-256/PBKDF2/AES-256-GCM 纯 Dart，
  FIPS/RFC/NIST 向量锁定）+ sync.dart（打包/条目合并/墓碑/乐观锁
  重试/REST 客户端/.cnm13bak 加密备份）；UI lib/ui/account_sync.dart
  （注册恢复码强制确认/验证/登录/找回/立即同步，PBKDF2 走 isolate）。
- 服务器插件 1.0.0 在 workspace/cnm13-account/（设置页/Turnstile
  预留/恢复码找回/原子乐观锁/prelogin 取 salt）。
- 验证：核心单测 126/126（新增同步 15 项）、UI 冒烟 4/4、
  analyze 无错误（仅原有 material 弃用提示）。
- 未测：真实 WP 接口联调、验证码邮件送达、真机多设备同步、
  Turnstile 开启时 App 注册（暂拦并提示）。

## 2026-12-29 v0.6.0 Windows 托盘与全局热键（完善路线图第 1 项）
- 路线图 dist/ROADMAP.md：1托盘热键 2 Xray双核心 3正式签名+安装包 4 TUN 5真机测速优化(等反馈) 6 iOS/鸿蒙(卡账号) 7账号同步(设计 dist/ACCOUNT-SYNC-DESIGN.md，零知识加密，待拍板)。
- 托盘/热键 Win32 原生实现（lib/ui/tray_hotkey.dart，dart:ffi+独立 isolate 消息循环，零新依赖）：右键菜单显示/隐藏/连接断开/模式切换/退出、双击恢复、关窗最小化到托盘(设置可关，托盘失败自动走退出)、全局热键默认 Ctrl+Shift+P(设置可改可关，冲突报错保留旧热键)、Explorer 重启恢复图标。核心层纯逻辑 packages/cnm13_core/lib/src/desktop.dart。
- README 新增界面预览（docs/screenshots/ 效果图，非真机截图）。
- 验证：核心单测 111/111（新增托盘/热键 11 项）、UI 冒烟 4/4、Flutter analyze 无错误（仅原有 material 弃用提示）、CI 脚手架模拟组装通过（窗口类名/标题与托盘查找逻辑核对一致）。
- 未测：Windows 真机托盘/热键/关窗行为、安卓真机（本版安卓无改动）。

## 2026-12-29 v0.3.0 后续期推进（不等真机订阅）
- APK 瘦身：CI 改 --split-per-abi 分架构（arm64-v8a/armeabi-v7a/x86_64 三包分别上传，校验每包只含本 ABI .so），libbox AAR 裁掉无用 x86 32 位。arm64 包预计约通用包 1/3 量级（估算，真实体积等 CI 产物实测）。
- 高级功能：策略组（urltest 自动测延迟选优/selector 手动切换）、链式代理两跳（detour，WireGuard 链式明确校验报错）、自定义分流规则（域名后缀/关键字/IP CIDR→直连/代理/拦截）、节点/订阅/主题/模式/TUN/策略/链式/规则本地 JSON 持久化（Android filesDir 通道已补 Kotlin 实现）。占位页全部换真实页。
- iOS：NetworkExtension 骨架（PacketTunnelProvider/TunnelManager/MethodChannel 与安卓同约定/entitlements），Dart 侧 iOS 已并入通道分支；缺 Apple 开发者账号+NE 权限+libbox xcframework，未编译无包。
- 鸿蒙：ArkTS 页面补齐（节点/导入/四模式/主题/持久化，无假节点）、订阅解析/拉取/配置生成对齐 sing-box 1.14、VpnExtensionAbility 骨架；缺华为开发者账号+VPN 权限审核+DevEco，未编译无包。纯逻辑等价测试 31/31。
- 验证：核心单测 48/48、analyze 无问题；sing-box 1.14.12 check 8/8（四模式×链式开关+策略组+自定义规则）；Flutter analyze 无错误+widget 冒烟 2/2（/tmp 副本）。
- 未测：真实订阅连通、真机 VPN、链式/urltest 真实流量、分包 APK 真机安装与真实体积、iOS/鸿蒙编译。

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

## 2026-12-29 v0.3.2 紧急修复持久化（用户实测关掉重开节点不在了）
- 根因：旧 AppStateStore.save() 写 state.json.tmp 后 rename 覆盖 state.json；Windows 上 Dart File.rename（MoveFile 无 REPLACE_EXISTING）目标已存在必抛错，第一次保存后之后每次保存全失败，新数据只留在 .tmp 且 load() 不读 .tmp。先切主题/模式等触发过保存后添加的节点永远落不了盘。Linux 单测 rename 可覆盖，故旧测试全绿未测出。
- 修复：保存串行排队+调用瞬间快照+唯一临时文件；替换走 Windows 安全路径（旧文件改名备份→临时文件就位→删备份，失败改回，占用重试）；最终失败把内容留在固定 .tmp 供下次启动恢复并抛错；load() 自动采用旧版遗留 .tmp（用户 v0.3.1 丢的节点大概率可找回）并迁移，legacyPaths 旧位置迁移（Android 临时目录回退等）；主题保存失败改可见提示（原静默吞）；切后台/退出前兜底落盘；恢复成功界面提示。
- 验证：核心单测 74/74（新增 persistence_test 8 项：模拟重启全字段、重复覆盖、并发 20 保存、遗留 .tmp 恢复、损坏恢复、旧位置迁移、保存失败抛错、删除不复活）；跨进程 e2e（tool/persistence_e2e.dart save/load 两进程）通过。Windows 真机待用户复测（本机 Linux 无法复现 Windows rename 失败本身）。

## 2026-12-29 v0.3.1 性能优化（用户实测速度慢+系统卡）
- 核心配置：log warn、DNS 分流（国内域名本地解析/其余远程DoH）、prefer_ipv4、乐观DNS缓存+store_dns、sniff action、tcp_fast_open、规则集7天更新、urltest idle_timeout、cache.db 可写目录；multiplex 可选默认关。附带修 Reality 无 fp 缺 uTLS 拒启动。
- UI：全页每秒重绘改局部刷新、流量改 /traffic 流式零轮询、测延迟限并发8、子进程日志限流、ProxyOverride 补 127.*、HttpClient 复用。
- 验证：核心单测 66/66、sing-box check 11/11、本地 VMess e2e 吞吐新旧均 ~1.2-1.6GB/s（回环饱和无差异）；Windows 真机速度/卡顿待用户复测。

## 2026-12-29 v0.4.0 对照 v2rayN 大补齐（用户要求复刻+改善，改名并入）
- 起因：用户实测 v0.3.2 节点不能改名，随后要求把 v2rayN 功能复刻一遍并改善。先做对照清单 dist/v0.4.0/FEATURE-CHECKLIST.md（约130项），能做的全部实现，做不到的写清原因。
- 改名：自定义名覆盖层 customNodeNames（key=连接参数稳定哈希 stableKey），手动/订阅节点统一，订阅刷新整批换 id 不覆盖，空名拒绝、重名允许提示、恢复原名、取消不改；入口铅笔按钮+长按+⋮菜单，全处展示名。
- 节点：搜索/排序（延迟/名称/协议，收藏置顶）/去重/多选批量删与导出/复制分享链接/二维码（qr_flutter）/编辑链接/编辑字段表单/手动填写/剪贴板导入/单节点延迟/真连接延迟（Clash API）/下载测速。
- 订阅：备注/分组/自动更新间隔（启动到期自动刷）/全部更新/上次更新时间；SIP008 解析。
- 设置：混合端口/局域网/嗅探/UDP（路由拦截）/远程+本地 DNS/策略/系统代理自动·PAC（本地托管）·关闭/Mux/TFO/TLS Fragment/日志级别/开机自启（注册表）/检查更新/Geo 规则集清缓存重下；日志页、核心配置查看复制、一键诊断（端口/系统代理/出口IP对比/DNS）、备份恢复、累计流量（总量+单节点）。
- 协议：新增 AnyTLS、HTTPUpgrade 传输（sing-box 1.14.12 check 实测通过）；XHTTP/mKCP 明确报错不支持；顺带修 socks/http 用户名导入被丢弃。
- 未做：托盘最小化/全局热键（tray/window/hotkey 插件链新增约28个依赖且 Windows 构建未验证，不硬塞半成品）、Xray 双核心（v0.5 评估）、Windows 摄像头扫码、进程规则、FakeIP 等，见对照清单。
- 验证：核心单测 94/94（新增20：改名重启/刷新不覆盖/搜索排序去重/分享链接往返/订阅设置备份流量/PAC/配置新选项/AnyTLS/HTTPUpgrade/SIP008）；dart analyze 核心无问题，UI 仅本机新版 Flutter 的 material 弃用 info（既有）；Windows/Android 真机、卓易通均未实测。

## 2026-12-29 v0.5.0 界面改版（用户选 E+H）
- 用户反馈界面不好看，两轮 8 版效果图后选定：E 卡片网格做默认亮色、H 品牌红黑做深色。
- 落地：theme.dart 重写（E 浅灰绿底/白卡/墨绿主色，H 纯黑/品牌红）；home_page 左侧图标导航栏（窄屏底部导航）、顶部连接/下载/上传三状态卡、模式胶囊+系统代理状态+TUN、节点 SliverGrid.builder 卡片网格（国家徽章/协议/延迟/收藏/改名/⋮菜单/选中描边/使用中）；亮/深/跟随系统保留记住，默认亮色。
- 国家徽章 core.nodeBadge 纯函数（地区名/城市/国旗/两位代码识别，认不出回退协议缩写不乱猜）+单测 6 项，核心单测 100/100。
- 界面冒烟 4/4（1200×800/390×780 × 亮/深，假节点）；冒烟抓到并修复状态卡 Row 在滚动区 stretch 无限高、节点卡高度溢出 8px 两处真问题。Flutter analyze 无错误。
- v0.4.0 功能入口逐项 grep 核对全在；流量流式/局部刷新/持久化未动。
- 未测：Windows/Android 真机新界面、卓易通；iOS/鸿蒙待开发者账号。
