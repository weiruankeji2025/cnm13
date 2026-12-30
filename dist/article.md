> **归档标注（2026-12-31）**：本文为项目初稿，已过时。现行版本 v1.0.3（四主题可切换、sing-box+Xray 双核心、红色 C 形标志 logo），最新信息以仓库 README 与 GitHub Releases 为准：https://github.com/weiruankeji2025/cnm13 。以下正文仅作历史留存。

# cnm13：威软科技多核心代理客户端，四端同步开发

威软科技自有代理客户端 **cnm13** 正在开发中。它面向已有订阅或自建节点的个人用户，目标很简单：导入订阅、选节点、一键连接，分流默认配好。四端（Windows / Android / iOS / 鸿蒙）同步开发，界面与功能尽量保持一致，默认亮色主题，可切换深色或跟随系统。

先说清边界：**cnm13 不卖节点、不卖机场服务、不内置任何第三方订阅**，也不做流量中转服务器。你需要有自己的订阅或节点，cnm13 只负责把它们管好、连上。

## 功能规划

- **订阅与导入**：Clash YAML、sing-box JSON、通用订阅（Base64 节点列表）、单条分享链接；剪贴板、扫码（移动端）、文件（桌面端）导入；多订阅分组、节点搜索、按延迟排序、按地区筛选。
- **协议支持**：VMess、VLESS（含 Reality）、Shadowsocks、Trojan、Hysteria2、TUIC、WireGuard、SOCKS、HTTP，基于开源 sing-box 核心的原生能力。
- **节点管理**：节点增删改、单节点与整组批量测延迟（结果按延迟着色）、克隆、复制分享链接、收藏置顶。
- **连接与模式**：一键连接/断开，连接状态、时长、上下行速率与累计流量实时显示；四种模式——全局、绕过大陆、规则、直连；TUN 模式开关；桌面端系统代理与开机自启、断线自动重连。
- **分流规则**：预置绕过局域网、绕过大陆域名/IP、常用国外服务走代理等规则集；自定义域名/IP/关键词规则；广告域名拦截可选开关。
- **策略组与链式代理**（后续期）：最低延迟、故障转移、负载均衡策略组；两跳链式代理。
- **其他**：核心日志查看与导出、配置备份/恢复、中文/英文界面、GitHub Releases 版本更新检查。

## 四端进度

| 端 | 技术路线 | 当前状态 |
|---|---|---|
| Windows | Flutter UI + sing-box 子进程 + Wintun（TUN） | UI 骨架与 sing-box 子进程接口已落地，安装包待 GitHub Actions 构建，未真机测通 |
| Android | Flutter UI + libbox + VpnService | UI 骨架已建，APK 待 GitHub Actions 构建，未真机测通 |
| iOS | Flutter UI + libbox XCFramework + NetworkExtension | 代码同步开发；真机验证与分发需苹果开发者账号，尚未验证 |
| 鸿蒙 | ArkTS 原生 UI + sing-box 交叉编译 + VPN Kit | 工程骨架已建、未编译验证；真机验证需华为开发者账号与 VPN 权限审核，尚未验证 |

Windows 与 Android 是第一期可独立交付实测的两端；iOS 与鸿蒙的代码同步推进，但真机验证和分发卡在开发者账号与平台审核，不承诺上架任何应用商店。

## 当前已完成（截至本文初稿）

- 核心逻辑包：订阅解析（Clash / sing-box / 通用 Base64 / 分享链接）、节点模型、sing-box 配置生成（四模式、TUN 可选、DNS、规则集）、延迟分级与 TCP 测延迟接口，本地单元测试 24/24 通过（含 sing-box 子进程接口）。
- Flutter UI 骨架：亮色默认、亮/深/跟随系统主题切换、节点列表、连接状态、四模式切换。
- 鸿蒙 ArkTS 工程骨架（订阅解析与配置生成的 TypeScript 实现，视觉对齐 Flutter 版）。

## 还没完成（不吹）

- sing-box 核心各端接入：桌面子进程调用接口已落地，未内置核心二进制、未连通实测；安卓 libbox 未接入
- Windows 安装包 / Android APK：暂未发布，构建 workflow 已备好待 GitHub Actions 实跑
- 真机连真实订阅测通：未测
- 策略组、链式代理、`cnm13://` 一键导入、订阅自动更新：规划在后续期，未上线前不算功能。

## 下载与源码

- GitHub 仓库：https://github.com/weiruankeji2025/cnm13
- 安装包下载：暂未发布安装包，请勿下载来路不明的所谓 cnm13 包

## 开源与署名

cnm13 客户端代码以 **GPL-3.0** 许可证开源（全文见仓库 `LICENSE`）。代理核心使用开源项目 [sing-box](https://github.com/SagerNet/sing-box)（作者 SagerNet，GPL-3.0），随包分发时保留其许可证与署名。cnm13 的界面与代码为威软科技自有实现。

不内置节点与订阅，不收集用户数据。后续进展、下载链接与实测结果会在本文与 GitHub Releases 同步更新。

—— 威软科技 weiruan.org
