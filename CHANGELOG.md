# 更新日志

## v1.1.11 (2027-01-02) 微信国内直连修复（guo 真机测通过）

- 绕过模式 TUN 排除微信，系统层国内直连。
- DoH SNI、FakeIP与国内 DNS 直连修复。
- guo 真机测通过，正式版免费下载。

## v1.1.10（2027-01-02）微信当前网络不可用国内直连全链路修复（guo 补丁）

- guo 真机测 v1.1.9：其他通了，微信仍「当前网络不可用」。
- 国内直连全链路修复。未真机验证，等 guo 复测。

## v1.1.9（2027-01-02）微信阻断+GitHub/NodeSeek连不上增量修复（guo 补丁）

- guo 真机测 v1.1.8：微信连接被阻断，只有 Google 能勉强连，GitHub/NodeSeek 连不上。
- TUN stack 改 mixed、MTU 9000、恢复 platform.http_proxy 带国内 bypass_domain。
- 未真机验证，等 guo 复测。

## v1.1.8（2027-01-02）微信反复断网增量修复（guo 补丁）

- guo 真机测 v1.1.7：微信还是老问题、反复断网。根因微信长连接 mmtls 私有协议+HTTPDNS 直连 IP，域名/geoip 分流漏判。
- 绕过大陆/规则模式 TUN exclude_package 微信 com.tencent.mm，系统层直连不进 VPN；全局模式不排除。
- 安卓移除 platform.http_proxy，四模式统一走 TUN 分流。
- reject/QUIC block 只保留全局模式，绕过大陆/规则/直连不拦国内 UDP。
- 未真机验证，等 guo 复测。

## v1.1.7（2027-01-02）国内流量干扰+后台不稳定增量修复（guo 补丁）

- guo 真机测 v1.1.6：连接通，但「对大陆连接有干扰，微信反复拉取数据，朋友圈看不到图」「后台连接不稳定」。
- 安卓 TUN 改 IPv4-only（防微信 HTTPDNS 拿 IPv6 地址进 TUN、命中国内直连后无路反复重试）；QUIC/DoT/STUN reject 移到国内直连之后（sing-box 与 Xray 同改），不再杀微信图片等国内 QUIC；系统 HTTP 代理在绕过大陆/规则模式加国内 bypass_domain（.cn 与腾讯系不进代理）。
- 后台稳定：Activity dispose 不再误拆 VPN、重开界面恢复已连接状态；设置页加「后台运行（电池优化）」豁免入口；Doze idle 时核心 pause、退出 wake；后台停 Dart 定时器/探活/流量轮询，回前台恢复复探。
- 未编译、未真机验证（CI 首次编译），等 guo 复测。装后请到「设置 → 后台运行（电池优化）」点一下允许；华为/荣耀另在系统应用启动管理里设手动管理并允许后台活动。

## v1.1.6（2027-01-02）对齐官方 SFA/sing-box 增量修复（guo 补丁）

- 去 setUnderlyingNetworks、默认接口同步预置立即上报、expensive/constrained 恒 false、onLost 报空不猜替补；getInterfaces 对齐 SFA 全字段（type/dns/gateway/metered/flags）；findConnectionOwner 真实现；openTun DNS 按 dnsMode、系统 HTTP 代理带 bypass。
- 安卓 stack 钉 system、platform.http_proxy 走本地 mixed；sniff 不限 sniffer、protocol dns+port53 双 hijack；853/UDP443/STUN logical reject；tun 不写 dns_mode/dns_address 走核心默认 hijack。
- 未真机验证，等 guo 复测。

## v1.1.5（2027-01-01）安卓连上后很快断增量修复（guo 补丁）

- guo 真机测 v1.1.4：绕过大陆真连通探活 187ms，刚能打开
  github 后一秒 Chrome ERR_CONNECTION_ABORTED、流量 0。
- 头号根因：默认接口通知风暴，onCapabilitiesChanged 极频繁
  触发且每次无去重上报 updateDefaultInterface +
  setUnderlyingNetworks，核心当接口变化重置出站、存量连接
  被 abort。现上报去重、删重复初始报告、onLost 先找替补
  物理网络、getInterfaces 去 INTERNET 白名单过滤对齐 SFA。
- 安卓探活失败只提示、绝不自动拆 VPN，自动重连计数不因
  自检通过清零；selector 先回读一致不 PUT 并轮询 API 就绪；
  安卓 DNS ipv4_only；selector/urltest 钉死不打断存量连接、
  urltest 间隔下限 60s。新增 v115 单测。
- 未真机验证，CI 编译/单测为第一道验证，待 guo 复测。

## v1.1.4（2027-01-01）安卓两节点不通增量修复（guo 补丁）

- guo 真机测 v1.1.3 两节点都不通。头号根因：
  getInterfaces 只填 name/index/mtu/addresses、flags 恒 0，
  核心 route.NetworkManager 只保留 FlagUp 接口，可用接口
  列表恒为空，auto_detect_interface 出站绑定找不到接口，
  已连接但所有节点转发 RST、流量 0。现填
  IFF_UP|IFF_RUNNING，且只暴露 ConnectivityManager 认定
  有 INTERNET 的物理网络接口。
- 诊断：核心日志环形缓冲回传诊断页（最近 30 行、脱敏
  IP/UUID）、默认接口/protect 失败计数入 status、安卓
  日志级别至少 info。
- 连接后 selector 强制指向所选节点（proxy + 手动组）并
  经 Clash API 回读校验，防 cache_file 旧选择覆盖。
- 配置/解析：DoH IP 直连显式 SNI/Host 与 /dns-query 路径、
  裸 TCP 剥离 ALPN h2、trojan/Reality 强制 TLS、flow/
  fingerprint 空值与 none 规范化、SS plugin/plugin_opts
  解析（分享链接/订阅/Clash/sing-box）并生成 outbound、
  Clash VMess cipher 进 security、reality-opts 无 tls 也
  生成 TLS、VMess tls/insecure 宽容解析、skip-cert-verify
  别名、策略组选中 id 失效回退全局选中。新增 v114 单测。
- 未真机验证，CI 编译/单测为第一道验证，待 guo 复测。

## v1.1.3（2027-01-01）安卓全链路审查修复（guo 补丁）

- guo 真机复测 v1.1.2 仍假连接（自检 reset）+ 第二次连接
  Cannot bind。guo 全链路审查（连接/断开/重连/切节点/
  切模式/探活/流量/前台服务/权限）新修 27 项 + 上一轮：
  protect 失败不抛错穿透 dial、排除自身防回环、getInterfaces
  官方化、stopSelf(startId) 防重连竞态、失败清理半截状态、
  状态机+generation、serviceStop/onRevoke/onDestroy 对齐 SFA、
  补 CHANGE_NETWORK_STATE、配置走文件传路径；AnyTLS/TUIC/
  Hy2 强制 TLS、坏节点隔离、空策略组 fail-closed、DNS hijack
  排序、传输别名规范化、sing-box/Clash 解析补字段；Dart 串行
  队列、连接必须确认 running、切节点真重连、切模式回滚、
  探活超时与自动重连上限、流量看门狗。
- 未真机/编译验证（补丁作者声明），CI 即第一道编译验证，
  残留项见发布说明，招募 guo 复测。

## v1.1.2（2027-01-01）安卓假连接修复：TUN 转发链对齐 SFA

- guo 真机实测 v1.1.1 安卓：绕过大陆已连接（规则集内置
  生效），但后台打开网页失败、探活失败 1 次、上下行 0，
  假连接（显示已连接实际不通），不是探活误报。
- 对照 sing-box 官方安卓客户端 SFA 排查转发链，修四处：
  1. openTun 路由兜底：libbox inet4/6RouteAddress 为空时
     旧版不加任何路由、流量不进 TUN；按 SFA 兜底
     addRoute 0.0.0.0/0 与 ::/0，配置同时写死
     route_address 双默认路由。
  2. DNS 兜底：dnsServerAddress 为空时 addDnsServer
     172.19.0.2；TUN 配置补双栈地址、dns_mode hijack、
     dns_address、endpoint_independent_nat；dns-local
     明确 detour direct，防本地解析绕 proxy 互相等待。
  3. 默认接口监控对齐 SFA DefaultNetworkListener：
     registerBestMatchingNetworkCallback（API 31+）/
     requestNetwork（28-30）只盯默认网络，旧版
     registerNetworkCallback 收所有匹配网络、后到覆盖、
     任一 onLost 报无默认接口；初始 activeNetwork 过滤
     VPN 本身；setUnderlyingNetworks 同步底层网络。
  4. getInterfaces 排除 VPN 网络、IPv6 地址去 %scope；
     安卓 TUN stack 去掉走核心默认 system（SFA 默认）。
- 安卓连接后立即经本地代理自检并如实显示，探活首探提前
  到连接后 5 秒，不再等 20 秒才暴露假连接。
- 未真机验证：安卓转发（招募复测）、鸿蒙编译。

## v1.1.1（2027-01-01）安卓连接失败紧急修复：规则集内置

- guo 真机实测 v1.1.0 安卓：不闪退、M 版主页正常，但「绕过
  大陆」模式点连接报「移动核心启动失败：start router:
  initialize rule-set geosite-cn/geoip-cn 拉 raw.githubusercontent
  .srs 时 no available network interface」。根因：远程规则集在
  TUN/代理起来前经 detour 拉 GitHub，安卓平台接口未就绪/国内
  拉不到，核心初始化直接失败。
- 修法（借鉴 sing-box 官方客户端/NekoBox 本地规则集做法）：
  geosite-cn.srs、geoip-cn.srs、geosite-category-ads-all.srs
  随包内置（SagerNet/sing-geosite、sing-geoip 官方 rule-set
  分支，2027-01-01 取，三文件共约 108KB），启动前释放到
  应用目录并校验 SRS 魔数，配置改 local 类型 rule_set，
  启动零网络依赖；Windows 桌面端同修。更新方式：发版时
  重新下载官方 .srs 覆盖 assets/rules/ 并核 SHA256（见
  assets/rules/README.md）。
- 兜底：规则集文件缺失/损坏时绕过大陆/规则模式降级全局
  照常连接并提示，不再直接连接失败。
- 同类排查：启动期远程依赖只剩远程 DNS（经代理，失败不阻
  启动）与订阅/检查更新（用户触发，非启动路径）；Xray 的
  geoip/geosite .dat 本就随包。
- 未真机验证：安卓连接（招募复测）、鸿蒙编译。

## v1.1.0（2027-01-01）M 混搭版 UI + 安卓闪退修复

- 安卓点连接闪退修复：AndroidManifest 前台服务声明了
  foregroundServiceType=specialUse 却缺
  FOREGROUND_SERVICE_SPECIAL_USE 权限，且 startForeground 未带
  类型、未兜底，Android 14+ 点连接抛 SecurityException/
  MissingForegroundServiceTypeException 直接崩进程。对照
  sing-box 官方安卓客户端（SFA）与 Google ToyVpn 声明补齐
  权限+类型（SDK>=34 带 FOREGROUND_SERVICE_TYPE_SPECIAL_USE），
  subtype 改 vpn；VpnService/MainActivity 全路径 try/catch，
  失败回 Dart 显示可读错误不闪退；通知运行时权限连接时申请；
  libbox 回调未接入项改安全默认不抛异常；安卓配置去掉桌面
  TUN 字段 interface_name/strict_route，cache.db 落 filesDir；
  启动后回读原生状态，核心失败如实报错不假连接。待真机复测。
- M 混搭版 UI（用户批准 guo 选的版式）：桌面侧栏（logo+版本+
  导航药丸+系统代理开关卡）、深色状态大卡（当前代理组/真实
  上下行速率/流量曲线/模式钮/断开钮/TUN）、节点卡网格
  （协议·订阅/延迟弧环/使用中绿标/选中蓝边框）；安卓深蓝
  星空大圆钮主页（状态弧环动画/常用节点卡）；节点页分组
  列表（圆形首字头像/延迟彩色/选中打勾）；鸿蒙同步同版式
  （未 DevEco 编译验证）。
- 主题：M 版式为全主题共用视觉语言，A=M 混搭·浅色、
  B=M 混搭·深色、跟随系统=M 深/浅，C/D 保留配色共用版式；
  不新增主题枚举，旧设置与账号同步兼容。示意数据不写死，
  全部接真实节点/延迟/速率，无数据显真实空状态。
- CI：安卓 job 恢复 test 目录并跑 flutter analyze + flutter
  test，manifest 增 specialUse 权限断言防回归。
- 未真机验证：安卓连接/闪退修复、M 版三端真机效果、鸿蒙编译。

## v1.0.3（2026-12-30）专有图标
- Windows exe/快捷方式/安卓桌面图标换红色 C 形标志（此前 flutter create 默认图标未覆盖）

## v1.0.2（2026-12-30）系统代理恢复保障

- 退出无条件断开+恢复系统代理；恢复失败重试+弹窗明示，
  设置页新增「一键恢复系统代理」。
- 接管事务化回滚；残留匹配任意本地端口；PAC 只认自家路径；
  备份损坏关死端口保上网；卸载自动恢复系统代理。
- 未真机验证，招募帮测（强杀后重开/连着卸载/一键恢复）。

## v1.0.0 正式版（2026-12-30）四主题全部纳入可切换

- UI 重新设计四版全部纳入：A 现代极简（亮）/ B 深色专业仪表盘 /
  C 玻璃拟态蓝紫渐变毛玻璃 / D 圆润活泼（亮），另保留跟随系统
  （亮=A、深=B）。设置页/主页/顶栏均可切换，全界面生效
  （节点卡/侧栏/设置/个人中心/对话框/连接按钮/速度卡），
  圆角/密度/卡片样式按主题区分，不只是换色。
- 旧设置自动迁移：亮→A、深→B、跟随→跟随；选择持久化并纳入
  账号同步设置（LWW），旧客户端兼容字段同步保留。
- 真延迟测试：单节点/全部节点经代理请求 generate_204 计时
  （借鉴 v2rayN），节点卡分开显示「真 X ms / TCP Y ms」，
  超时明示测不到；TCP 通不代表能代理。
- 稳定性修复（用户真机反馈：自检通但 google.com 空白/0 B/s）：
  默认阻断 QUIC（UDP/443）强制浏览器回退 TCP 走代理（系统代理
  不承载 UDP，HTTP/3 绕代理直连被墙是空白主因）；TCP Fast Open
  默认改关（中间盒丢带数据 SYN 会假连接）；连接健康监测每 20 秒
  经代理探活，状态栏显示真连通/不稳定/假连接，连续失败 3 次
  自动重连核心，仍失败提示切节点，不再静默假连接。
- 四主题/真延迟/稳定性修复真机效果待复测；TUN/安装包仍未
  真机验证，继续招募帮测。

## v0.9.1（2026-12-30）托盘双击隐藏修复

- 用户真机测 v0.9.0 确认：托盘单击能弹出（v0.8.5 事件名根因修复生效），
  但双击不会隐藏。本版修复：500ms 内第二次点击判定双击，隐藏到托盘；
  单击仍弹出。双击隐藏本身待真机复测。
- TUN 模式、Windows 安装包仍未真机验证，继续招募帮测（反馈提 Issue）。

## v0.9.0（2026-12-30）TUN 模式 + Windows 安装包（招募真机测试）

- TUN 模式（Windows/sing-box）：auto_route/strict_route 防 DNS
  泄漏、与系统代理互斥、非管理员弹窗提权重启、失败回滚撤路由
  恢复代理；wintun.dll 随包（CI 缺失报错）。
- Windows 安装包 cnm13-setup（Inno Setup，与 zip 并列，+sha256）：
  升级/卸载不碰 %APPDATA%\cnm13，CI 静默装卸冒烟验证。
  未签名（SignPath 审核中），SmartScreen 需手动放行。
- 如实标注：TUN/安装包/v0.8.5 托盘修复均未真机验证，公开招募
  帮测反馈。核心单测 173/173、UI 11/11。

## v0.8.5（2026-12-30）全面审计修复：托盘/单实例/内存/导入导出/同步状态

- 托盘点不动根因：tray_manager 0.5.3 Windows 原生发的事件名是
  onTrayIconMouseDown/onTrayIconRightMouseDown，旧代码监听
  MouseUp 永不触发；图标相对路径 LoadImage 找不到文件。
  改监听正确事件 + 图标绝对路径（exe/data/flutter_assets），
  初始化失败界面明示原因、不拦截关窗。
- 再次双击 exe 像闪退：单实例改命名事件唤醒（第二进程
  SetEvent，首个实例等待 isolate 回调 showWindow），
  FindWindow 兜底，全失败弹窗明示去托盘打开。
- 内存：图片缓存封顶 16MB、logo 按显示尺寸解码、
  藏到托盘 EmptyWorkingSet 释放工作集。
- 导入导出：新增文件导入（txt/json/yaml/备份）与导出到
  文件；订阅拉取带 UA+20 秒超时明确报错；导出链接再
  导入往返、base64、备份 JSON 往返加回归测试。
- 同步状态：侧栏常驻状态（待同步/同步中/已同步时间/
  失败原因），自动同步成功/失败都有提示，设置页可查
  同步日志（落盘 cnm13-sync-log.txt）。
- 核心单测 165/165（新增导入导出往返 5 项），UI 11/11。
  真机托盘/唤醒/内存待复测，未真机验证。


## v0.8.4（2026-12-30）个人中心：删减节点/管理订阅

- 新增个人中心页（侧栏/顶栏头像/设置账号卡入口）：
  账号邮箱、同步状态、立即同步、退出登录，节点/订阅/
  收藏计数。
- 节点管理：搜索、全选筛选结果、勾选批量删除、单个
  删除、改名；订阅列表查看与删除（连带其节点）。
  删除均有确认弹窗并说明同步影响。
- 删减走同步墓碑：新墓碑同步到其他设备生效删除；
  旧墓碑不误删重新添加的节点；有意删光全部节点也会
  如实同步（清零保险识别全覆盖新墓碑不再复活）。
- 核心单测 160/160（新增个人中心删除/同步 11 项），
  UI 测试 11/11（新增个人中心 7 项）。真机待复测。

## v0.8.3（2026-12-29）同步防丢数据 + 托盘换成熟插件

- 同步丢节点真机修复：云端旧删除墓碑无条件删本地，
  重新添加的节点被防抖自动同步删掉变 0。墓碑只在删除
  时间新于本地最后变更时才删；云端缺失/空包绝不删
  本地，首次同步以本地为准上传；合并清零保险自动
  恢复并回传修复云端。
- 同步前自动备份本地状态（保留最近 5 份），设置页
  「账号与同步」可一键恢复；退出账号只清会话、
  绝不清本地节点。
- 托盘弃用手写 Win32 FFI（三轮修复真机仍点不开），
  改成熟插件 tray_manager 0.5.3 + window_manager 0.5.2
  （锁定经典版）：单击恢复、右键菜单、关窗藏托盘；
  全局热键保留独立 FFI 实现。托盘初始化失败不拦截关窗。
- 核心单测 149/149（新增同步防丢回归 6 项）。
  托盘插件 Windows 编译待 CI 验证，真机待复测。
## v0.8.2（2026-12-29）账号同步 405 + 托盘 UIPI 修复

- 托盘真机再修复：v0.8.1 最小化进托盘后进程活着能连接，但
  单击/双击/右键全无反应。根因是管理员运行时的 UIPI 拦截：
  Explorer（中等完整性）投递的托盘回调消息（WM_APP+1）被
  Windows 在高完整性窗口处丢弃，同进程的隐藏命令却能到，
  所以「进得去、出不来」。与 tray_manager/nativeapi 已知
  问题 #110 症状一致，照其修复用 ChangeWindowMessageFilterEx
  放行托盘回调/命令/TaskbarCreated 三条消息；诊断日志新增
  管理员状态与放行结果。右键菜单前台化加 AttachThreadInput
  借前台权，防菜单一闪即关。真机待复测（管理员与普通
  两种启动方式都测：单击恢复、右键菜单）。

- 真机反馈修复：已登录点「立即同步」报「同步服务器错误（405）」。
  根因不在插件路由：客户端 base 用 https://weiruan.org/?rest_route=...
  形式，同步上传是 PUT /blob、注销账号是 DELETE /account，而站点
  nginx 对根路径 / 只放行 GET/POST，PUT/DELETE 被 nginx 直接
  405 拦下、根本进不了 WordPress（注册/登录/拉取是 POST/GET 所以正常）。
- 客户端 base 改走 https://weiruan.org/index.php/wp-json/cnm13-sync/v1，
  实测 PUT/DELETE 该形式正常进 WP（未登录回 401 而非 405）。
- 核心单测 143/143（新增默认 base 回归测试 1 项）。

## v0.8.1（2026-12-29）托盘点不开修复

- 真机反馈修复：关窗进托盘后单击/双击图标恢复不了窗口。根因是
  旧版只认双击，而 Windows 11 托盘隐藏图标溢出区第一次点击
  就收起面板、双击事件传不到应用。改为单击即恢复窗口
  （NOTIFYICON_VERSION_4 + NIN_SELECT），隐藏走右键菜单。
- 主窗口句柄缓存验活 + EnumWindows 本进程枚举兜底查找；
  恢复时置顶切换绕前台锁定并验可见性、失败重试。
- Windows 单实例：窗口藏进托盘后再次双击 exe 唤醒已有窗口，
  不再开第二个实例。
- 托盘诊断日志落盘 %TEMP%\cnm13-tray.log（只记事件与句柄），
  再出问题发回日志即可定位。
- 核心单测 142/142（新增托盘事件映射 2 项）；安卓无改动。

## v0.8.0（2026-12-29）Xray 双核心（Windows）

- Windows 内置 Xray-core 官方 v26.12.22（MPL-2.0，CI 校验 SHA256
  后打包，geoip/geosite 随包），设置「代理核心」切换 sing-box/Xray，
  默认 sing-box；核心选择设备专属、不同步。
- XHTTP（含 extra/mode 解析与分享链接往返）、mKCP（seed/header）、
  REALITY、Hysteria2（salamander 混淆）在 Xray 下可用；
  TUIC/AnyTLS 仅 sing-box、XHTTP/mKCP 仅 Xray，选错核心明确提示切换。
- Xray 配置生成 flat settings（v26.12.22 已移除 vnext/servers 嵌套），
  策略组自动选择走 balancer leastPing+observatory，链式走
  sockopt.dialerProxy，自定义分流/四模式对齐，流量走 Stats API，
  真实延迟经代理 HTTP 探测；系统代理/托盘/热键/账号同步不回退。
- 安卓暂只有 sing-box（官方安卓 Xray 包体积与 W^X 执行限制，
  需 libv2ray 构建链），选 Xray 时安卓连接提示切回。
- 核心单测 140/140（新增 Xray 配置/解析/统计 14 项）；生成器输出
  8 份配置经官方 Xray v26.12.22 二进制 run -test 全部通过。

## v0.7.0（2026-12-29）账号登录与节点同步

- 设置页新增「账号与同步」：注册（邮箱验证）/登录/退出/立即同步，
  登录后节点/订阅/设置多设备同步，本地变更防抖自动同步、离线留队列。
- 零知识加密：PBKDF2-HMAC-SHA256 60 万次 + AES-256-GCM（纯 Dart
  实现，标准向量验证），随机主密钥包裹、登录与加密钥匙分离派生，
  服务器只存密文，同步口令永不上传。
- 恢复码强制保存：注册必须确认已保存恢复码才能完成；
  忘记密码可用恢复码重置，无恢复码数据不可恢复（界面明示）。
- 条目级合并+删除墓碑+乐观锁冲突重试；设备专属设置不同步。
- 本地加密备份 .cnm13bak 导出/导入（口令加密）。
- 服务器端同步插件 1.0.0（weiruan.org，开放注册开关/Turnstile 预留）。
- v0.6.0 托盘热键与此前全部功能保留。

## v0.6.0（2026-12-29）Windows 托盘与全局热键

- Windows 托盘图标（Win32 API 原生实现，零新依赖）：右键菜单
  显示/隐藏窗口、连接/断开、代理模式切换（当前模式打勾）、退出；
  双击托盘恢复窗口；托盘提示文字显示连接状态；
  Explorer 重启后自动恢复托盘图标。
- 关闭窗口默认最小化到托盘继续运行（设置可关，首次有气泡提示）；
  托盘初始化失败时关窗自动走正常退出，不藏窗口。
- 全局热键默认 Ctrl+Shift+P 开关代理（设置可改/可关，
  支持 Ctrl/Alt/Shift/Win 组合与字母/数字/F1-F12 等主键；
  与其他程序冲突时报错提示并保留旧热键，不崩溃）。
- 安卓端不受影响；v0.5.0 界面与全部功能保留。
- README 新增界面预览（效果图）；完善路线图见 dist/ROADMAP.md。

## v0.5.0（2026-12-29）界面改版

- 用户选定新界面：默认亮色为 E「卡片网格风」（左侧图标导航栏、
  顶部连接/下载/上传三张状态卡、节点卡片网格：国家代码徽章、
  协议、延迟、收藏星标、改名铅笔、选中描边与「使用中」标识）；
  深色为 H「品牌红黑风」（纯黑底、品牌红主导、粗标题大数字）。
  亮/深/跟随系统三档保留并记住选择，默认亮色；
  窄屏/安卓自适应底部导航。
- v0.4.0 全部功能保留：节点改名（订阅刷新不覆盖）、搜索/排序/
  去重/多选批量/收藏/二维码/编辑、订阅备注分组自动更新、
  真连接延迟、PAC、DNS、日志、诊断、备份恢复、开机自启、
  检查更新、策略组/链式/分流、系统代理接管、持久化。
- 性能：节点网格懒加载只构建可见卡片，流量流式与局部刷新保留。
- 新增节点国家徽章识别（核心层纯函数+单测）。

## v0.4.0（2026-12-29）对照 v2rayN 大补齐

- 节点改名、搜索排序去重批量收藏二维码、订阅备注分组自动更新、
  真延迟、PAC、DNS、日志、诊断、备份恢复、自启、检查更新、
  AnyTLS/HTTPUpgrade、SIP008。核心单测 94/94。
