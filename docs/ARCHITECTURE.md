# cnm13 架构

威软科技多核心代理客户端，四端：Windows / Android / iOS（Flutter）
+ 鸿蒙 NEXT（ArkTS 原生）。方案见 `workspace/cnm13-plan/PLAN.md`，
本文只写工程架构与集成方式。

**品牌与主题（四端一致）**：logo 为 cnm13 专有红色 C 形标志；
**四主题可切换**（A 现代极简 / B 深色专业仪表盘 / C 玻璃拟态蓝紫 /
D 圆润活泼 + 跟随系统），入口在顶栏/设置，选择持久化记住。

**不做**：不卖节点/机场服务、不内置任何第三方订阅、不做流量
中转服务器、不收集用户数据、不承诺各应用商店上架过审。

## 1. 四端架构

```
┌──────────────────────────────────────────────┐
│ UI 层                                         │
│  Windows/Android/iOS：Flutter 共用一套 UI      │
│  鸿蒙：ArkTS 原生 UI（视觉/交互对齐 Flutter 版）│
├──────────────────────────────────────────────┤
│ 业务层（四端逻辑一致，各自实现）                │
│  订阅解析 → 节点模型 → sing-box 配置生成       │
│  测延迟 / 策略组 / 规则集 / 状态与流量统计      │
├──────────────────────────────────────────────┤
│ 核心层：sing-box（GPL-3.0，保留许可证署名）    │
│  Windows：sing-box.exe 子进程 + Wintun         │
│  Android：libbox AAR + VpnService              │
│  iOS：libbox XCFramework + NetworkExtension    │
│  鸿蒙：sing-box 交叉编译 .so + VPN Kit         │
└──────────────────────────────────────────────┘
```

- Flutter 三端共用 UI，平台差异用条件编译与原生通道
  （MethodChannel）隔离：系统代理、开机自启、VPN 启停。
- 鸿蒙 NEXT 不兼容安卓 APK、Flutter 官方不支持鸿蒙，故鸿蒙端
  单独 ArkTS 写 UI；业务逻辑（订阅解析、配置生成）用 ArkTS
  重写一份，与 Dart 版**共用同一份测试用例**保证行为一致
  （字段定义见 `harmony/entry/src/main/ets/core/NodeModel.ets`）。
- 配置生成是核心资产：节点模型 → sing-box JSON 的转换层四端
  共用设计、各自实现，单元测试覆盖每种协议至少 1 例。

仓库布局（第一期）：

```
cnm13/
├── lib/、packages/、pubspec.yaml   Flutter 三端（并行开发）
├── harmony/                        鸿蒙 ArkTS 工程骨架
└── docs/                           本文档与 BUILD.md
```

## 2. 功能与协议范围

- 导入：Clash YAML、sing-box JSON、通用订阅（Base64 节点列表）、
  单条分享链接、`cnm13://` 一键导入（导入前弹窗确认）、剪贴板/
  扫码（移动端）/文件（桌面端）；订阅自动更新与流量/到期展示。
- 协议：VMess、VLESS、Shadowsocks、Trojan、Hysteria2、TUIC、
  WireGuard、SOCKS、HTTP（sing-box 原生支持范围；AnyTLS/Naive
  等视核心版本二期评估，首期不承诺）。
- 连接：一键连接/断开、状态/时长/速率/累计流量；四模式
  **全局 / 绕过大陆 / 规则 / 直连**；TUN 开关与四模式叠加；
  桌面端系统代理与开机自启；断线自动重连。
- 策略组（最低延迟/故障转移/负载均衡）与链式代理两跳、
  自定义分流规则：第三期，数据模型先行。

## 3. sing-box 核心集成（各端）

锁定 sing-box 版本，升级时跑全量配置生成单测（核心改配置格式
是已知风险）。核心二进制不进源码仓库，随构建下载/编译并校验
哈希（构建细节见 BUILD.md）。

| 端 | 集成方式 | 流量接管 | 约束 |
|---|---|---|---|
| Windows | `sing-box.exe` 子进程，配置 JSON 文件传入，日志走 stdout/文件 | 系统代理（默认）+ TUN（Wintun 虚拟网卡） | TUN 需管理员权限；无代码签名时 SmartScreen 警告 |
| Android | libbox AAR（gomobile 构建）嵌入，JNI/MethodChannel 调用 | VpnService 建立 TUN，fd 交核心 | 系统弹窗授权一次；支持分应用代理 |
| iOS | libbox XCFramework 嵌入 Packet Tunnel 扩展 | NetworkExtension Packet Tunnel | 内存上限约 50MB，核心需裁剪；必须苹果开发者账号（99 美元/年）+ 权限申请 |
| 鸿蒙 | sing-box 交叉编译 `.so`，NAPI 封装调用 | VPN Kit（NetworkKit）建立 TUN，fd 交核心 | 必须华为开发者账号实名 + VPN 权限资格审核 |

第一期状态：Windows/Android 为可用版目标；iOS/鸿蒙先出工程
骨架与 UI，第二期接核心。**无开发者账号时 iOS/鸿蒙只能出代码、
无法真机验证**，汇报时必须明说未真机验证。

## 4. 配置生成数据流

```
订阅 URL / 文件 / 剪贴板 / cnm13:// 链接
        │  拉取（订阅响应头解析流量/到期）
        ▼
订阅解析层（Clash YAML / sing-box JSON / Base64 列表 / 分享链接）
        │  不支持的冷门字段导入时明确提示，不静默丢弃
        ▼
节点模型 NodeConfig[]（四端字段一致，见 NodeModel 定义）
        │  用户选节点 + 四模式 + TUN 开关 + 自定义规则
        ▼
配置生成层 generateConfig(nodes, selectedId, mode, options)
        │  输出 sing-box JSON 字符串
        ▼
sing-box 核心（子进程 / libbox / .so）
        │  状态、流量、日志回填 UI
        ▼
连接状态 / 速率 / 累计流量 / 日志查看
```

生成约定（四端统一，改动须同步）：

- 内置出站 tag 固定：`proxy`（selector 组）、`direct`、`block`；
  节点 tag 为 `node-<id 前 8 位>`。
- 本地混合入站 `mixed-in` 默认 `127.0.0.1:2080`。
- 私有/局域网地址始终直连（`ip_is_private`）。
- 绕过大陆/规则模式：预置 `geosite-cn`、`geoip-cn` 规则集
  （`.srs`）直连，其余走 `proxy`；全局模式除私有地址外全走
  `proxy`；直连模式 final 为 `direct`。
- 可选字段缺省即不写入 JSON；延迟着色绿 <150ms、黄 <400ms、
  红 ≥400ms/超时。

## 5. GPL-3.0 署名

- 核心 [sing-box](https://github.com/SagerNet/sing-box) 为
  GPL-3.0 许可证；cnm13 客户端代码按 GPL-3.0 开源分发，
  保留上游许可证与版权声明。
- 应用内「关于」页与仓库 `LICENSE` / `NOTICE` 须包含：
  sing-box 名称、版本、上游仓库链接、GPL-3.0 全文或链接、
  本客户端源码仓库链接。
- 规则集（geosite/geoip `.srs`）如取自第三方，同样保留其
  许可证署名，来源定稿后在此补记。
- 不照搬任何同类产品（如 KAV2/Karing）的代码、界面、文案与截图。

## 6. 分期

1. **第一期**：四端工程骨架、订阅导入、节点列表/增删改、测延迟、
   一键连接、四模式、绕过大陆预置规则、流量显示；
   Windows exe + Android APK 可用。
2. **第二期**：iOS Packet Tunnel、鸿蒙 VPN Kit 接核心，
   两端 UI 与一期对齐（真机验证卡开发者账号）。
3. **第三期**：策略组、链式代理两跳、自定义规则+规则集订阅、
   `cnm13://` 一键导入、订阅自动更新、日志导出、备份恢复。
4. **第四期**：GitHub Releases、weiruan.org 专属封面文章、
   YouTube 演示视频、薅羊毛专栏联动入口。
