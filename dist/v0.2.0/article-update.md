# cnm13 v0.2.0 更新稿（更新 weiruan.org 现有 cnm13 文章正文）

标题建议改为：cnm13 多核心代理客户端 v0.2.0 — Windows/安卓接 sing-box 核心，威软科技制作
封面：沿用现有专属封面（或换 dist/cover.png 同图），不要复用其他文章封面。

正文更新要点（替换「当前进度/未完成项」段，保留功能/四端/架构段）：

## v0.2.0 更新（2026-12-29）
- Windows 版内置 sing-box v1.14.12 官方核心（GPL-3.0 署名），点「连接」真实启动核心：先校验配置、启动后确认核心 API 就绪才显示已连接，失败弹窗显示原因。
- 安卓版接入 libbox + 系统 VpnService，连接走系统 VPN 授权。
- 导入订阅改为真实拉取解析，节点列表、测延迟、流量统计均为真实数据；示例节点不可连接。
- 下载：GitHub Release v0.2.0（安卓 APK / Windows zip，链接以 Release 页为准）。

## 实测与未测（如实）
- 已实测：官方核心配置校验、本地 SOCKS 链路转发、流量 API、核心单测 28/28。
- 未测：真实订阅节点连通、安卓/Windows 真机连接，待测试订阅与真机复测；本版仍非稳定版。
- iOS/鸿蒙待开发者账号与 VPN 权限审核，暂无安装包。

GitHub：https://github.com/weiruankeji2025/cnm13
Release：https://github.com/weiruankeji2025/cnm13/releases/tag/v0.2.0
