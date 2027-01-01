# cnm13 鸿蒙端（ArkTS）— 骨架补齐（未构建、未分发）

威软科技多核心代理客户端 cnm13 的鸿蒙 NEXT 原生端。视觉与交互对齐
Flutter 版 v1.1.0 **M 混搭版**：深蓝星空大圆钮主页、白色常用节点卡、
节点分组列表（圆形首字头像/延迟彩色/选中打勾）、红/蓝/绿配色大圆角，
亮色/深色/跟随系统可切换，logo 为 cnm13 专有红色 C 形标志。
版本名已同步 1.1.0（app.json5），未经 DevEco 编译验证。

> **状态实话：代码骨架，不能编译出可安装的包，更不能上架。**
> 缺三样硬东西，缺一不可：
>
> 1. **华为开发者账号**（实名认证）+ AppGallery Connect 应用与
>    签名证书/Profile。无账号无签名，无法真机安装验证。
> 2. **VPN 权限资格审核**：鸿蒙 VPN Kit 建 TUN 需 VPN 权限资质，
>    须以开发者账号提交审核。未获批前扩展不会被系统拉起、
>    无法建立 TUN、无法上架/分发。
> 3. **DevEco Studio + 鸿蒙 SDK** 构建环境，且 sing-box 核心
>    （GPL-3.0）尚未交叉编译为鸿蒙 `.so`。
>
> 本机无 DevEco / 鸿蒙 SDK，以下代码**未经编译、未真机验证**。
> 连接按钮走真实核心边界（`core/VpnCore.ets`），核心未接入时
> 明确报错、状态保持未连接，不切换假状态。不要声称鸿蒙版已完成。

## 已补齐的真实逻辑（逻辑层已用 Node 等价测试）

- **页面**（`pages/Index.ets`）：节点列表（空状态、无示例假节点）、
  导入订阅面板、四模式切换（全局/绕过大陆/规则/直连）、
  主题亮/深/跟随系统（系统深色由 EntryAbility 写 AppStorage）、
  节点选中/删除、更新订阅、本地持久化（主题/模式/节点/订阅地址）。
- **订阅解析**（`core/Subscription.ets`，纯逻辑）：节点链接
  vmess/vless/trojan/ss/hysteria2/tuic/socks、裸 base64 vmess、
  多行批量、base64 订阅体递归、sing-box JSON outbounds、
  Clash YAML proxies 子集（扁平键值 + ws-opts/reality-opts/headers
  一层嵌套；锚点/流式映射不支持，解析不到明确报错）。
  口径与 Dart 核心 `packages/cnm13_core/lib/src/parse.dart` 对齐。
- **订阅拉取**（`core/SubscriptionFetch.ets`）：NetworkKit http
  拉取 + `subscription-userinfo` 流量/到期头解析，非 200 抛错。
- **配置生成**（`core/ConfigGen.ets`）：与 Dart 版
  `config_gen.dart` 逐项对齐 sing-box 1.14 字段——dns 段、
  `route.default_domain_resolver`（1.12+ 必填）、远程规则集
  geosite-cn/geoip-cn（+规则模式 ads 集）经 http_clients 走代理、
  WireGuard endpoints、TUN address 172.19.0.1/30、
  Clash API + cache_file、Hysteria2 obfs、SOCKS version 5、
  节点 tag 全 id 防撞。全局/直连不带规则集（防启动先拉规则集
  把核心卡死，Dart 版实测结论）。
- **VPN 扩展骨架**（`ets/vpnextension/VpnExtensionAbility.ets` +
  `module.json5` 的 `extensionAbilities` type `vpn` 声明）：
  生命周期、建 TUN 目标实现注释、权限说明；现状 `setupTun`
  明确抛错。
- **权限声明**（`module.json5`）：`ohos.permission.INTERNET`、
  `ohos.permission.GET_NETWORK_INFO`。VPN 本身不是普通
  permission，靠扩展声明 + 资质审核，不要编造权限名。

逻辑层验证口径：`Subscription.ets`/`ConfigGen.ets`/`NodeModel.ets`
是无 Kit 依赖的纯 TS 子集，2026-12-29 用 Node
`--experimental-transform-types` 跑等价测试 31 项全过
（各协议链接、base64 订阅、Clash 子集、sing-box JSON、四模式
配置字段）。**这不等于 ArkTS 编译通过**：ArkUI 组件、Kit API
（http/preferences/VpnExtensionAbility）、严格模式类型规则
都未经 DevEco 验证。

## 目录

```
harmony/
├── AppScope/app.json5                  应用级配置（bundleName 为占位）
├── build-profile.json5                 工程构建配置（SDK 版本待 IDE 对齐）
├── oh-package.json5 / hvigorfile.ts    依赖与构建入口
└── entry/
    ├── build-profile.json5 / oh-package.json5 / hvigorfile.ts
    └── src/main/
        ├── module.json5                模块配置、VPN 扩展与权限声明
        ├── ets/
        │   ├── entryability/EntryAbility.ets     入口 Ability（系统深色同步）
        │   ├── vpnextension/VpnExtensionAbility.ets  VPN 扩展骨架
        │   ├── pages/Index.ets                   主界面（状态/四模式/节点/导入/主题）
        │   └── core/
        │       ├── NodeModel.ets         节点/订阅/模式/主题数据模型
        │       ├── Subscription.ets      订阅/链接解析（纯逻辑）
        │       ├── SubscriptionFetch.ets 订阅拉取（NetworkKit http）
        │       ├── ConfigGen.ets         sing-box 1.14 配置生成
        │       ├── Store.ets             preferences 持久化
        │       └── VpnCore.ets           核心桥（未接入明确报错）
        └── resources/base/             字符串/颜色/页面清单
```

## 构建与运行（需自行准备环境）

1. 安装 **DevEco Studio**（华为官方 IDE，含鸿蒙 SDK / hvigor /
   ohpm），版本与目标 API 以华为开发者官网当前要求为准。
2. 用 DevEco Studio 打开本目录（`harmony/`），按 IDE 提示对齐
   `build-profile.json5` 中的 `targetSdkVersion` /
   `compatibleSdkVersion`（骨架里写的是占位值），并逐项修
   ArkTS 编译错误（重点核：Kit API 符号名、Record/可选字段、
   `getContext` 与 `getUIContext().getHostContext()` 取舍、
   删除按钮点击是否冒泡整行）。
3. 注册**华为开发者账号**并实名认证；在 AppGallery Connect
   创建应用、配置签名证书与 Profile，填入 `build-profile.json5`
   的 `signingConfigs`（骨架为空，未签名无法真机安装）。
4. 申请 **VPN 权限资格**并按审核要求补齐声明；交叉编译
   sing-box 鸿蒙 `.so`（或 NAPI 封装 libbox），按
   `core/VpnCore.ets` 文件头清单接核心（TUN fd 交接、
   protect 防回环、Clash API 流量统计）。
5. 连接鸿蒙真机 Run `entry` 模块，验导入/连接/断开/切网/主题。

## 未验证清单

- [ ] 全部 ArkTS 代码未经 DevEco Studio 编译（Kit API 以 SDK 声明为准修）
- [ ] `module.json5` extensionAbilities 字段未经构建 schema 校验
- [ ] VPN 权限资格未申请，扩展未被系统拉起过
- [ ] sing-box 鸿蒙 `.so` 未构建，`VpnCore.startTunnel` 仍抛错占位
- [ ] 订阅拉取/持久化/跟随系统主题未真机验证
- [x] logo 已放入 entry/AppScope `resources/base/media/app_icon.png`，
      `app.json5` / `module.json5` 的 `icon` 已补（未真机核显示）
- [ ] `bundleName` 仍为占位 `org.weiruan.cnm13`，定稿后四端统一
- [ ] 测延迟未实现（节点延迟显示「未测速」，不造假数据）
- [ ] 与 Dart 核心共用配置生成测试用例逐协议对拍（现为字段级对齐）

许可证：核心 sing-box 为 GPL-3.0，客户端须保留署名并按
GPL-3.0 分发（见 `../docs/ARCHITECTURE.md`）。
