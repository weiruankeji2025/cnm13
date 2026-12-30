# cnm13 TUN 模式说明（未发布，真机未验证）

借鉴：sing-box 官方 TUN inbound 文档、v2rayN/Hiddify 的
「TUN 与系统代理互斥 + 非管理员提示提权重启」做法。

## 已实现（源码）
- 配置生成（packages/cnm13_core/lib/src/config_gen.dart）：
  tun inbound（interface_name=cnm13-tun、172.19.0.1/30、mtu 9000、
  auto_route、strict_route、stack mixed）+ route
  auto_detect_interface 防回环 + 53 端口 hijack-dns 防 DNS 泄漏/全挂。
- 互斥决策纯逻辑（packages/cnm13_core/lib/src/tun.dart）：
  TUN 开强制系统代理 off（原设置保留，关 TUN 自动恢复）；
  Xray+TUN 明确拦截；移动端 TUN 恒开不需管理员。
- 管理员提权（lib/ui/tun_admin.dart + home_page 开关）：
  Windows 非管理员开 TUN 先弹窗说明，确认后保存开关、断开并恢复
  系统代理、延迟 helper 以管理员身份重启（避单实例互斥体冲突，
  取消 UAC 回退普通权限拉起）；连接前再查一次提权，未提权在
  停旧连接之前报错、旧连接保持。
- wintun.dll：CI 打包从 sing-box 官方包复制随包，缺失构建报错；
  连接前检查与 sing-box.exe 同目录，缺失明确报错。
- 失败回滚（core_bridge）：核心启动失败/启动后退出/超时统一
  停核心（sing-box 退出撤 TUN 网卡与 auto_route 路由）、恢复
  系统代理原状、清连接状态；TUN 开关切换失败恢复开关原值并
  按切换前状态重连，重连也失败彻底断开恢复系统代理。

## 测试
- core 单测 173/173（新增 tun_test 8 项：配置生成、互斥、提权决策）。
- UI 测试 11/11；flutter analyze 仅既有 material 弃用 info。

## 真机未验证（发布前必须 Windows 真机逐项验）
1. 非管理员开 TUN：弹窗→UAC→提权实例正常打开、单实例不冲突；
   取消 UAC 能以普通权限回来、开关状态正确。
2. 提权后连接：cnm13-tun 网卡出现、全部流量走节点（含不读
   系统代理的应用）、DNS 不泄漏、断开后网卡/路由消失不断网。
3. TUN 开时系统代理注册表不被改动；关 TUN 后恢复原代理模式。
4. TUN 连接失败（如节点不通/核心被杀）后整机网络恢复、无残留路由。
5. wintun.dll 随包存在（CI 构建产物核对）。
6. 与其他 VPN/杀毒软件共存、睡眠唤醒后路由恢复。
