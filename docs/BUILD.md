# cnm13 构建说明

四端：Windows / Android / iOS（Flutter）+ 鸿蒙（ArkTS）。
架构见 [ARCHITECTURE.md](ARCHITECTURE.md)。

## 本机工具链现状（2026-12-29 实测）

| 工具 | 状态 |
|---|---|
| Dart SDK 3.14.5 | ✅ 已装：`workspace/tools/dart-sdk/bin/dart`（`dart --version` 实测 3.14.5 stable） |
| Flutter SDK | ❌ 本机无 |
| Android SDK / JDK 构建链 | ❌ 本机无（未核实 JDK，不声称可用） |
| 鸿蒙 SDK / DevEco Studio | ❌ 本机无 |
| Xcode（iOS 构建） | ❌ 本机为 Linux，无 macOS/Xcode |

结论：本机目前只能跑纯 Dart 代码与单测（如配置生成逻辑的
Dart 版测试）；Flutter 三端打包、鸿蒙编译均需补装工具链或走
GitHub Actions。**未在本机构建过的端，不要声称构建通过。**

## 各端构建步骤

### Windows（Flutter）

前置：Windows 机器 + Flutter SDK（stable）+ Visual Studio
（Desktop development with C++ 工作负载）。

```powershell
flutter pub get
flutter build windows --release
```

产物在 `build/windows/x64/runner/Release/`。sing-box 核心
`sing-box.exe` 与 Wintun 驱动随包分发（版本锁定、校验哈希）；
无代码签名证书时 SmartScreen 会弹警告，证书可选购。

### Android（Flutter）

前置：Flutter SDK + Android SDK（cmdline-tools / platform-tools /
对应 compileSdk）+ JDK 17。

```bash
flutter pub get
flutter build apk --release        # 或 flutter build appbundle
```

libbox AAR 放入 `android/` 对应模块并在 Gradle 中引用；
VpnService 需在 `AndroidManifest.xml` 声明。APK 自签名可直接
分发（GitHub/网站下载）；Google Play 上架首期不承诺。

### iOS（Flutter）

前置：**macOS + Xcode** + Flutter SDK + **苹果开发者账号**
（99 美元/年）+ NetworkExtension 权限。

```bash
flutter pub get
flutter build ios --release        # 真机/TestFlight 需签名
```

libbox XCFramework 嵌入主 App 与 Packet Tunnel 扩展两个
target；扩展内存上限约 50MB，核心配置需裁剪。无账号只能出
代码、无法真机验证，不承诺 App Store 过审。

### 鸿蒙（ArkTS）

前置：**DevEco Studio**（含鸿蒙 SDK/hvigor/ohpm）+
**华为开发者账号**实名 + 签名证书/Profile；VPN Kit 权限
需另行提交资质审核。

1. DevEco Studio 打开 `harmony/` 目录，按提示对齐
   `build-profile.json5` 的 SDK 版本（骨架为占位值）。
2. 在 AppGallery Connect 建应用、配签名，填入
   `signingConfigs`。
3. 连接真机或模拟器 Run `entry` 模块；发布构建在 IDE 中
   Build → Build Hap(s)/APP(s)。

细节与约束见 [`../harmony/README.md`](../harmony/README.md)。

## GitHub Actions 构建建议

本机缺工具链时，四端构建放 CI；鸿蒙无官方云构建，需自备
runner 或本地 DevEco Studio 出包。

```yaml
# .github/workflows/build.yml（建议稿，未实际运行验证）
name: build
on:
  push:
    tags: ['v*']
  workflow_dispatch:
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: dart-lang/setup-dart@v1
      - run: dart test   # 配置生成/订阅解析单测（路径按工程定稿）
  windows:
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with: { channel: stable }
      - run: flutter pub get
      - run: flutter build windows --release
      # TODO: 下载锁定版本 sing-box.exe + Wintun，校验哈希后打包 zip
      - uses: actions/upload-artifact@v4
        with:
          name: cnm13-windows
          path: build/windows/x64/runner/Release/
  android:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with: { distribution: temurin, java-version: '17' }
      - uses: subosito/flutter-action@v2
        with: { channel: stable }
      - run: flutter pub get
      - run: flutter build apk --release
      # 签名密钥走 GitHub Secrets 注入，勿提交仓库
      - uses: actions/upload-artifact@v4
        with:
          name: cnm13-android
          path: build/app/outputs/flutter-apk/app-release.apk
  ios:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with: { channel: stable }
      - run: flutter pub get
      - run: flutter build ios --release --no-codesign
      # 无签名产物仅证明编译通过；真机/TestFlight 需开发者账号签名
  # 鸿蒙：GitHub 托管 runner 无鸿蒙 SDK。
  # 方案 A：自备装 DevEco Studio 的 self-hosted runner 跑 hvigor；
  # 方案 B：本地 DevEco Studio 出包后手动上传 Release。
  # 两者都需华为开发者账号签名，CI 里勿明文放证书/密码。
```

要点：

- sing-box 核心各端二进制（exe / AAR / XCFramework / .so）
  在 CI 中按锁定版本下载或编译并校验哈希，不提交大二进制
  进仓库；GPL-3.0 署名随包附带（见 ARCHITECTURE.md §5）。
- 签名材料（Android keystore、Apple 证书、鸿蒙证书）只走
  GitHub Secrets / 本地安全存储，绝不进仓库。
- tag 触发构建后发 GitHub Releases，下载链接匿名可达再对外
  宣传（网站文章带专属封面）。
