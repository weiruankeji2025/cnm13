# cnm13 v0.9.0 — TUN 模式 + Windows 安装包（招募真机测试）

本版新增 TUN 模式与 Windows 安装包。**如实说明：TUN、安装包、以及
v0.8.5 的托盘修复均未做 Windows 真机验证**（CI 构建与单测已过，
见下）。作者暂时没空真机测，现公开招募帮测，反馈请提 Issue：
https://github.com/weiruankeji2025/cnm13/issues
请写清 Windows 版本、用的 zip 还是安装包、复现步骤；测通也欢迎报平安。

## 新增：TUN 模式（Windows）
- 按 sing-box 官方 TUN inbound 实现：auto_route 全流量进 TUN、
  strict_route 防 DNS 泄漏、auto_detect_interface 防回环、
  53 端口 DNS 劫持；网卡名 cnm13-tun，wintun.dll 随包分发。
- 与系统代理互斥：开 TUN 自动关系统代理（原设置保留），关 TUN 自动恢复。
- **需要管理员权限**：非管理员开 TUN 会先弹窗说明，确认后以管理员
  身份重启；取消 UAC 则回退普通权限，不带病启动。
- 失败回滚：核心启动失败/退出/超时统一停核心（撤 TUN 网卡与路由）、
  恢复系统代理、清状态；开关切换失败恢复原值并按切换前状态重连，
  不留残留路由/死代理。Xray 核心不支持 TUN（明确拦截，请切 sing-box）。

## 新增：Windows 安装包
- `cnm13-setup-v0.9.0.exe`（+ .sha256 校验）与便携 zip 并列：
  开始菜单/可选桌面快捷方式/卸载齐全，升级覆盖安装。
- 节点/设置数据在 `%APPDATA%\cnm13`，升级与卸载都不碰；
  彻底清除需手动删该目录。CI 静默装卸冒烟验证：装后文件齐全
  （含 wintun.dll），卸载删净程序且 AppData 数据保留。
- **未签名**（SignPath 免费签名审核中）：SmartScreen 弹出时点
  「更多信息」→「仍要运行」。zip 版同样未签名。

## 包含 v0.8.5 全部修复（同样待真机复测）
托盘单击/右键（事件名根因修复）、双击 exe 唤醒、藏托盘释放内存、
文件导入/导出、同步状态常驻、个人中心删减节点、账号零知识同步。

## 如何完全退出
托盘图标右键「退出」；或窗口关闭后在托盘右键退出。退出会停核心、
撤 TUN 路由、恢复系统代理。异常残留时：任务管理器结束 cnm13.exe
与 sing-box.exe，再到系统设置关掉代理即可恢复网络。

## 验证情况
- 核心单测 173/173、UI 测试 11/11；CI 三 job 全绿（含安装包
  静默装卸冒烟、wintun.dll 在包内）后发布。
- 未真机验证：TUN 提权/全流量/DNS、安装包真实安装升级、
  托盘单击右键、双击唤醒、内存数字。帮测反馈请提 Issue。

下载：Windows 安装包 / Windows zip / 安卓 arm64 / armeabi-v7a / x86_64。
威软科技制作，核心 sing-box（GPL-3.0）+ Xray-core（MPL-2.0）。
