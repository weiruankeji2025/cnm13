// TunnelConstants.swift
// cnm13 iOS 端共享常量：App（Runner）与 PacketTunnel 扩展两个 target
// 都要编译这份文件（Xcode 里勾选两个 target membership）。
//
// 状态：骨架代码，未经 Xcode 编译、未真机验证。缺 Apple 付费开发者
// 账号 + NetworkExtension 能力 + libbox xcframework，见 ios/README.md。

import Foundation

enum TunnelConstants {
    /// App Bundle ID（与 Dart/Android 的 org.weiruan.cnm13 对齐）。
    static let appBundleID = "org.weiruan.cnm13"

    /// PacketTunnel 扩展 Bundle ID：必须是 App Bundle ID 的子标识，
    /// 且与 Xcode 中扩展 target 的 PRODUCT_BUNDLE_IDENTIFIER 一致，
    /// 否则 NETunnelProviderManager 找不到扩展、启动直接失败。
    static let tunnelBundleID = "org.weiruan.cnm13.PacketTunnel"

    /// App Group：App 把 sing-box 配置 JSON 写进共享容器，
    /// 扩展进程从同一容器读。两个 target 的 entitlements 都要声明，
    /// 且须在开发者后台 App ID 上开启 App Groups 后重新生成描述文件。
    static let appGroupID = "group.org.weiruan.cnm13"

    /// 共享容器内的配置文件名。配置含节点凭据，只放 App Group
    /// 容器（本机沙箱），不进 providerConfiguration（会同步到系统
    /// VPN 配置存储）、不打日志。
    static let configFileName = "config.json"

    /// providerConfiguration 里携带的节点显示名键（仅展示用，
    /// 与安卓 start(config, nodeName) 的 nodeName 同义）。
    static let nodeNameKey = "nodeName"

    /// Dart 侧 MethodChannel 名，与安卓 MainActivity.kt 完全一致：
    /// lib/ui/core_bridge.dart 的 MethodChannel('org.weiruan.cnm13/core')。
    static let methodChannelName = "org.weiruan.cnm13/core"

    /// TUN 虚拟地址，与 Dart 核心 generateSingBoxConfig 的 tun
    /// inbound address ['172.19.0.1/30'] 对齐，四端一致勿单改。
    static let tunIPv4Address = "172.19.0.1"
    static let tunIPv4SubnetMask = "255.255.255.252" // /30

    /// 共享容器目录；App Group 未配置/未授权时返回 nil，
    /// 调用方必须报错而不是退回普通沙箱（扩展进程读不到）。
    static var sharedContainerURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var configFileURL: URL? {
        sharedContainerURL?.appendingPathComponent(configFileName)
    }
}
