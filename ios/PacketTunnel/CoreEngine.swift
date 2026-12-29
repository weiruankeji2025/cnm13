// CoreEngine.swift
// cnm13 iOS 扩展进程内的 sing-box 核心边界。
// 只加入 PacketTunnel target。
//
// 现状（实话）：libbox xcframework 还没构建（需 macOS + Xcode +
// gomobile，见 ios/README.md），所以这里只有协议 + 一个明确报错的
// 占位实现。占位实现启动即抛错，隧道不会假装连通、流量不会被
// 黑洞吞掉——与 Dart 侧「未接入明确报错」口径一致。
//
// 接核心时要做的（第二期）：
// 1. 用 sing-box 官方源码 gomobile 构建 Libbox.xcframework，
//    嵌入 PacketTunnel target（不是 Runner），GPL-3.0 署名保留。
// 2. 写 LibboxCoreEngine 实现本协议，内部对应安卓
//    Cnm13VpnService.kt 的同一套 libbox 契约：
//      Libbox.setup(SetupOptions)           // base/working/temp 路径
//      Libbox.checkConfig(config)           // 启动前校验
//      CommandServer(handler, platform)     // 平台接口回调
//      server.startOrReloadService(config)  // 启动/重载
//      server.closeService()                // 停止
//    gomobile 生成的 Swift/ObjC 符号名以构建产物头文件为准，
//    不要照安卓 Kotlin 名硬套。
// 3. PlatformInterface 的 openTun 在 iOS 上没有安卓那种 fd 交接：
//    由 PacketTunnelProvider 先 setTunnelNetworkSettings 建好
//    虚拟接口，核心经 NetworkExtension 的 packetFlow 收发包，
//    具体接法按 sing-box iOS 官方实现（SFI）核对后定稿。
// 4. 扩展进程内存上限约 50MB（jetsam），sing-box 需设
//    GOMEMLIMIT 等限制并真机压测，超限会被系统杀扩展、表现为断连。
//
// 状态：骨架代码，未经 Xcode 编译、未真机验证。

import Foundation

enum CoreEngineError: LocalizedError {
    case coreNotEmbedded
    case configMissing

    var errorDescription: String? {
        switch self {
        case .coreNotEmbedded:
            return "sing-box 核心（libbox xcframework）尚未嵌入，无法连接"
        case .configMissing:
            return "共享容器里没有 config.json，请先在 App 内导入节点再连接"
        }
    }
}

/// 扩展内核心的启停边界。实现方负责校验配置、启动 sing-box、
/// 停止时释放全部资源；抛错即隧道启动失败，系统会回滚 VPN 状态。
protocol CoreEngine {
    func start(configJSON: String) throws
    func stop()
}

/// 占位实现：明确报错，不建立任何连接。
/// libbox 接入后用 LibboxCoreEngine 替换 PacketTunnelProvider 里的实例。
final class UnavailableCoreEngine: CoreEngine {
    func start(configJSON: String) throws {
        throw CoreEngineError.coreNotEmbedded
    }

    func stop() {
        // 未启动，无事可停。
    }
}
