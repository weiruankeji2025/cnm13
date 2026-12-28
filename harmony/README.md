# cnm13 鸿蒙端（ArkTS）— 第一期骨架

威软科技多核心代理客户端 cnm13 的鸿蒙 NEXT 原生端。视觉与交互对齐
Flutter 版（Windows/Android/iOS）：**默认亮色、可切换深色/跟随系统**，
logo 为红色旋形 C+13。

> **状态：代码骨架，未构建、未真机验证。** 本机无鸿蒙 SDK /
> DevEco Studio，以下代码未编译过，不要声称构建通过。连接按钮只
> 切换界面状态，不建立真实 VPN 连接。

## 目录

```
harmony/
├── AppScope/app.json5                  应用级配置（bundleName 为占位）
├── build-profile.json5                 工程构建配置（SDK 版本待 IDE 对齐）
├── oh-package.json5 / hvigorfile.ts    依赖与构建入口
└── entry/
    ├── build-profile.json5 / oh-package.json5 / hvigorfile.ts
    └── src/main/
        ├── module.json5                模块配置与权限声明
        ├── ets/
        │   ├── entryability/EntryAbility.ets   入口 Ability
        │   ├── pages/Index.ets                 主界面（状态/四模式/节点列表/主题切换）
        │   └── core/
        │       ├── NodeModel.ets       节点/订阅/模式/主题等数据模型（与 Dart 核心对齐）
        │       └── ConfigGen.ets       节点 → sing-box JSON 配置生成骨架
        └── resources/base/             字符串/颜色/页面清单
```

## 构建与运行（需自行准备环境）

1. 安装 **DevEco Studio**（华为官方 IDE，含鸿蒙 SDK / hvigor / ohpm），
   版本与目标 API 以华为开发者官网当前要求为准。
2. 用 DevEco Studio 打开本目录（`harmony/`），按 IDE 提示对齐
   `build-profile.json5` 中的 `targetSdkVersion` /
   `compatibleSdkVersion`（骨架里写的是占位值）。
3. 注册 **华为开发者账号** 并实名认证；在 AppGallery Connect 创建应用、
   配置签名证书与 Profile，填入 `build-profile.json5` 的
   `signingConfigs`（骨架为空，未签名无法真机安装）。
4. 连接鸿蒙真机或使用模拟器，Run `entry` 模块。

## 硬约束（提前说清）

- **VPN 权限需审核**：鸿蒙 VPN Kit（NetworkKit）建立 TUN 需要
  VPN 权限资格，须以华为开发者账号提交资质审核；未获批前无法
  建立 TUN、无法上架/分发。第二期接核心时按官方文档在
  `module.json5` 补 VPN 类型 `extensionAbilities` 与对应权限，
  不要在骨架阶段随意声明。
- **无账号则只能出代码**：没有华为开发者账号与签名，无法真机
  验证（与 iOS 端同理，见 `../docs/ARCHITECTURE.md`）。
- **核心接入（第二期）**：sing-box 交叉编译为鸿蒙 `.so`（或经
  NAPI 封装），VPN Kit 建 TUN 后把 fd 交给核心；`ConfigGen.ets`
  中 TUN inbound 目前只是占位结构，fd 注入方式接核心时定稿。
- **许可证**：核心 sing-box 为 GPL-3.0，客户端须保留署名并按
  GPL-3.0 分发（见 `../docs/ARCHITECTURE.md`）。

## TODO（接手时逐项核对）

- [ ] DevEco Studio 打开工程，修编译错误（ArkTS 严格模式下
      `ConfigGen.ets` 的可选字段/Record 用法重点核）
- [ ] logo 资产：把 `cnm13-plan/logo/cnm13-logo-transparent.png`
      放入 `entry/src/main/resources/base/media/`，在
      `app.json5` / `module.json5` 补 `icon`，`Index.ets` 顶栏
      占位圆换 `Image($r('app.media.xxx'))`
- [ ] `bundleName` 定稿（现占位 `org.weiruan.cnm13`）
- [ ] 主题选择持久化（preferences）+ 跟随系统读系统深色状态
- [ ] 订阅导入（Clash YAML / sing-box JSON / 通用订阅 / 分享链接 /
      `cnm13://`）、节点增删改、测延迟
- [ ] 与 Dart 核心共用配置生成测试用例，逐协议对拍输出
- [ ] VPN Kit 权限申请 + sing-box `.so` 接入（第二期）
