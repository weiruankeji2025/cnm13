# cnm13 v1.1.2 — 安卓假连接修复（招募复测）

## 修复
- v1.1.1 真机实测：安卓「绕过大陆」已连接，但后台打开网页失败、探活失败、上下行 0，假连接（显示已连接实际不通）。
- 对照 sing-box 官方安卓客户端 SFA 排查 TUN 转发链，修四处：
  1. openTun 路由兜底：libbox 路由地址为空时旧版不加任何路由、流量不进 TUN；按 SFA 兜底 0.0.0.0/0 与 ::/0，配置写死 route_address 双默认路由。
  2. DNS 兜底：系统 DNS 为空时补 172.19.0.2；TUN 补双栈地址、dns_mode hijack、dns_address；本地 DNS 明确直连出站。
  3. 默认接口监控对齐 SFA：只盯默认网络（best-matching/requestNetwork），旧版收所有匹配网络会绑错接口、任一网络丢失报无默认接口；初始过滤 VPN 本身；同步底层网络。
  4. 接口列表排除 VPN、IPv6 去 scope；安卓 TUN stack 走核心默认 system。
- 安卓连接后立即自检并如实显示，探活首探提前到 5 秒。

## 下载
- Android arm64（绝大多数手机）：cnm13-android-arm64-v8a.apk
- Android armeabi-v7a / x86_64：老 32 位机 / 模拟器
- Windows 安装包：cnm13-setup-v1.1.2.exe（附 .sha256，未签名）
- Windows 绿色包：cnm13-windows-x64.zip

## 未真机验证（如实）
- 安卓转发修复待真机复测，欢迎反馈（系统版本/模式/节点协议/自检结果）。
- M 混搭版三端真机效果、鸿蒙未编译。
