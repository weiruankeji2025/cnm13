# cnm13 v0.2.0

威软科技多核心代理客户端，核心 sing-box v1.14.12（GPL-3.0，保留署名）。

## 本版变化
- Windows：内置 sing-box.exe 子进程，连接按钮真实启停核心；配置先校验、启动后等 Clash API 就绪才报已连接，失败弹窗显示原因与核心日志。
- Android：libbox + VpnService 接入（见构建说明），连接走系统 VPN 授权。
- 订阅导入真实拉取解析（Clash YAML / sing-box JSON / 通用 Base64 / 分享链接），节点列表替换示例节点；示例节点不可连接。
- 流量卡改为核心 Clash API 实时统计；测全部延迟改为真实 TCP 测速。
- 核心配置生成适配 sing-box 1.14：WireGuard 改 endpoints、default_domain_resolver、规则集 http_client、全局/直连不带远程规则集、节点 tag 防碰撞。
- 核心单测 28/28。

## 本机实测（2026-12-29，Linux amd64，sing-box 1.14.12 官方包，SHA256 与官方一致）
- cnm13_core 生成的 direct / chain（SOCKS 节点）/ 全协议示例配置，`sing-box check` 全部通过。
- 双实例链路：mixed 入站 -> SOCKS 节点出站 -> 另一 sing-box 入站 -> 本地 HTTP 服务，SOCKS5 与 HTTP 代理两种形式均返回 200。
- Clash API /version、/traffic、/connections 正常返回。
- 未测：真实订阅节点连通（无用户测试订阅，不编造）；本机沙箱外网出口受限，example.com 经代理未通不代表配置问题，需真机/真实订阅复测。

## 下载
- Android：app-release.apk
- Windows：cnm13-windows-x64.zip（解压运行，含 sing-box.exe）

iOS / 鸿蒙：待开发者账号与 VPN 权限审核，本版无安装包。
不卖节点、不内置订阅、不收集数据。GPL-3.0。
