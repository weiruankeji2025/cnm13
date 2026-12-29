// PacketTunnelProvider.swift
// cnm13 iOS Packet Tunnel 扩展入口（NEPacketTunnelProvider）。
// 只加入 PacketTunnel target；扩展的 Info.plist 里
// NSExtensionPrincipalClass 指向本类（见同目录 Info.plist）。
//
// 职责边界：
// - 本类只做系统侧的事：读 App Group 里的 sing-box 配置、
//   设置隧道网络参数（虚拟 IP/DNS/MTU/默认路由）、
//   把配置交给 CoreEngine 启停 sing-box。
// - sing-box 本体经 CoreEngine 边界接入，现状为占位实现、
//   启动明确报错（见 CoreEngine.swift），不假装连通。
//
// 状态：骨架代码，未经 Xcode 编译、未真机验证。无付费开发者账号
// + NetworkExtension 能力 + 对应描述文件时，系统不会加载本扩展。

import Foundation
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    /// TODO(二期): libbox xcframework 嵌入后换成 LibboxCoreEngine。
    private let engine: CoreEngine = UnavailableCoreEngine()

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        // 1. 读配置：App 侧 TunnelManager.start 写入 App Group 容器。
        guard let configURL = TunnelConstants.configFileURL,
              let configJSON = try? String(contentsOf: configURL, encoding: .utf8),
              !configJSON.isEmpty
        else {
            completionHandler(CoreEngineError.configMissing)
            return
        }

        // 2. 隧道网络参数：虚拟地址与 Dart 核心 tun inbound 对齐
        //    （172.19.0.1/30）；默认路由把全部 IPv4 流量引进隧道，
        //    分流（绕过大陆/规则/直连）由 sing-box route 规则决定，
        //    不在系统路由层做，避免与核心规则打架。
        //    IPv6：骨架阶段不声明，系统不把 IPv6 引进隧道；
        //    接核心时按 sing-box iOS 官方实现补 IPv6 设置并防泄漏。
        let settings = NEPacketTunnelNetworkSettings(
            tunnelRemoteAddress: TunnelConstants.tunIPv4Address)
        let ipv4 = NEIPv4Settings(
            addresses: [TunnelConstants.tunIPv4Address],
            subnetMasks: [TunnelConstants.tunIPv4SubnetMask])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = ipv4
        // DNS 指向隧道内地址，由 sing-box dns 模块接管解析
        // （配置里 dns-remote/dns-local，见 Dart config_gen.dart）；
        // 写死公共 DNS 会绕过核心分流，不要改成 8.8.8.8 之类。
        settings.dnsSettings = NEDNSSettings(servers: [TunnelConstants.tunIPv4Address])
        // MTU 与安卓/桌面 tun 保持一致量级；真机压测后再调，
        // 过大易在移动网络下分片丢包。
        settings.mtu = 9000

        // 3. 先让系统建好虚拟接口，再启核心；任一步失败都把错误
        //    回给系统，VPN 状态回滚为未连接，不留半截隧道。
        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else {
                completionHandler(CoreEngineError.coreNotEmbedded)
                return
            }
            if let error {
                completionHandler(error)
                return
            }
            do {
                try self.engine.start(configJSON: configJSON)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        engine.stop()
        completionHandler()
    }

    /// App 侧可经 sendProviderMessage 发消息（如查流量/重载配置）。
    /// 骨架阶段不实现协议，返回空数据；接核心后按需定义，
    /// 不要在此回传配置内容或节点凭据。
    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        completionHandler?(nil)
    }

    /// 系统网络切换（Wi-Fi/蜂窝）时回调。骨架阶段不处理；
    /// 接核心后在此通知 sing-box 接口变化（对应安卓
    /// PlatformInterface 的接口监听），避免切网后连接假死。
    override func sleep(completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func wake() {
        // 见 sleep 说明，二期接核心时补。
    }
}
