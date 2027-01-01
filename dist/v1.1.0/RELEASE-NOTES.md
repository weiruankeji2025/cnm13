# cnm13 v1.1.0 — M 混搭版 UI + 安卓点连接闪退修复（招募帮测）

## 安卓闪退修复（重点帮测）

- 根因：AndroidManifest 前台服务声明了 `foregroundServiceType=specialUse` 却缺 `FOREGROUND_SERVICE_SPECIAL_USE` 权限，且 `startForeground` 未带类型、未兜底，Android 14+ 点连接抛 SecurityException 直接崩进程。
- 修复：对照 sing-box 官方安卓客户端（SFA）与 Google ToyVpn 声明补齐权限+类型（SDK>=34 带 `FOREGROUND_SERVICE_TYPE_SPECIAL_USE`），subtype 改 vpn；VpnService/MainActivity 全路径 try/catch，失败显示可读错误不闪退；通知运行时权限连接时申请；安卓配置去掉桌面 TUN 字段，cache.db 落 filesDir；启动后回读原生状态，核心失败如实报错不假连接。
- **未真机验证**：请安卓用户装 arm64 包点连接复测，反馈请提 Issue（系统版本/节点协议/模式）。

## M 混搭版 UI

- 桌面：侧栏（logo+版本+导航+系统代理开关卡）、深色状态大卡（当前代理组/真实上下行速率/流量曲线/模式钮/断开钮/TUN）、节点卡网格（协议·订阅/延迟弧环/使用中绿标/选中蓝边框）。
- 安卓：深蓝星空大圆钮主页（状态弧环动画/常用节点卡），节点页分组列表（圆形首字头像/延迟彩色/选中打勾）。
- 鸿蒙：同步同版式（**未 DevEco 编译验证**，无 HAP 资产）。
- 主题：A=M 混搭·浅色、B=M 混搭·深色、跟随系统=M 深/浅，C 玻璃/D 圆润保留配色共用版式；旧设置与账号同步兼容。示意数据不写死，全部接真实节点/延迟/速率。

## 下载

- Windows 安装包 `cnm13-setup-v1.1.0.exe`（附 .sha256，未签名，SmartScreen 点「更多信息 → 仍要运行」）
- Windows 绿色包 `cnm13-windows-x64.zip`
- Android：绝大多数手机下 `cnm13-android-arm64-v8a.apk`；老 32 位机 armeabi-v7a；x86_64 仅模拟器/少数平板。

## 未真机验证（如实）

安卓连接/闪退修复、M 版三端真机效果、鸿蒙编译、托盘双击隐藏、关窗进托盘保活、真延迟数值、TUN、系统代理恢复。招募帮测，反馈提 GitHub Issue。
