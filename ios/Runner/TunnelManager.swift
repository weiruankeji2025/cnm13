// TunnelManager.swift
// cnm13 iOS App 侧 VPN 启停：NETunnelProviderManager 封装。
// 只加入 Runner target（不要加进 PacketTunnel 扩展）。
//
// 与安卓的对应关系：
//   安卓 MainActivity 先 VpnService.prepare() 要授权、再启动
//   Cnm13VpnService；
//   iOS 首次 saveToPreferences 时系统弹「添加 VPN 配置」授权框，
//   用户拒绝则 save/start 抛错，上层如实报错、不假装已连接。
//
// 状态：骨架代码，未经 Xcode 编译、未真机验证。无付费开发者账号、
// 无 NetworkExtension 能力与描述文件时，saveToPreferences 会失败，
// 这是预期行为，见 ios/README.md。

import Foundation
import NetworkExtension

enum TunnelManagerError: LocalizedError {
    case badConfig
    case appGroupUnavailable
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .badConfig:
            return "配置为空"
        case .appGroupUnavailable:
            return "App Group 共享容器不可用（group.org.weiruan.cnm13 未配置或未授权）"
        case .notConfigured:
            return "VPN 配置尚未创建"
        }
    }

    /// 与安卓 MethodChannel 错误码对齐（BAD_CONFIG / VPN_DENIED），
    /// iOS 独有失败用 TUNNEL_* 前缀，Dart 侧按 message 展示即可。
    var channelCode: String {
        switch self {
        case .badConfig: return "BAD_CONFIG"
        case .appGroupUnavailable: return "TUNNEL_APP_GROUP"
        case .notConfigured: return "TUNNEL_NOT_CONFIGURED"
        }
    }
}

final class TunnelManager {
    static let shared = TunnelManager()
    private init() {}

    /// 最近一次失败原因（status 方法回传，与安卓 lastError 对应）。
    private(set) var lastError: String?

    // MARK: - start / stop / status（MethodChannel 约定）

    /// 启动隧道。config 为 Dart 核心生成的 sing-box JSON 字符串
    /// （与安卓 start 的 config 参数同义，含 tun inbound）。
    func start(config: String, nodeName: String) async throws {
        guard !config.isEmpty else { throw TunnelManagerError.badConfig }
        guard let configURL = TunnelConstants.configFileURL else {
            throw TunnelManagerError.appGroupUnavailable
        }
        // 配置经 App Group 容器文件交给扩展进程；写失败直接抛错，
        // 不带着旧配置硬启动。
        try config.write(to: configURL, atomically: true, encoding: .utf8)

        let manager = try await loadOrCreateManager(nodeName: nodeName)
        manager.isEnabled = true
        // 首次保存触发系统 VPN 授权弹窗；用户拒绝时抛 NEVPNError，
        // 由 CoreChannel 映射为 VPN_DENIED 回 Dart。
        try await manager.saveToPreferences()
        // 保存后必须重新 load，系统回填的配置才完整（官方要求）。
        try await manager.loadFromPreferences()
        do {
            try manager.connection.startVPNTunnel()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// 停止隧道。未配置过时无事可停，直接成功（与安卓 stop 幂等一致）。
    func stop() async throws {
        guard let manager = try await existingManager() else { return }
        manager.connection.stopVPNTunnel()
    }

    /// 状态回传：["running": Bool, "error": String?]，
    /// 与安卓 status 返回的 map 形状一致。
    func status() async -> [String: Any] {
        guard let manager = try? await existingManager() else {
            return ["running": false, "error": lastError as Any]
        }
        let running = manager.connection.status == .connected
            || manager.connection.status == .connecting
        return ["running": running, "error": lastError as Any]
    }

    // MARK: - NETunnelProviderManager 管理

    private func existingManager() async throws -> NETunnelProviderManager? {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        return managers.first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == TunnelConstants.tunnelBundleID
        }
    }

    private func loadOrCreateManager(nodeName: String) async throws
        -> NETunnelProviderManager
    {
        if let manager = try await existingManager() {
            configure(manager, nodeName: nodeName)
            return manager
        }
        let manager = NETunnelProviderManager()
        configure(manager, nodeName: nodeName)
        return manager
    }

    private func configure(_ manager: NETunnelProviderManager, nodeName: String) {
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = TunnelConstants.tunnelBundleID
        // serverAddress 是系统设置里展示的「服务器」字段，填节点名；
        // 真实出站地址在 sing-box 配置里，系统不解析这个字段。
        proto.serverAddress = nodeName.isEmpty ? "cnm13" : nodeName
        // 只放展示名；配置本体走 App Group 文件（见 TunnelConstants）。
        proto.providerConfiguration = [TunnelConstants.nodeNameKey: nodeName]
        // 按需连接（NEOnDemandRule）骨架阶段不开，避免未授权时
        // 系统自动拉起扩展；接核心真机验证后再评估。
        manager.protocolConfiguration = proto
        manager.localizedDescription = "cnm13"
    }
}
