// CoreChannel.swift
// cnm13 iOS MethodChannel 对接：与 Dart 侧约定完全一致，
// 不新造协议。只加入 Runner target。
//
// Dart 侧（lib/ui/core_bridge.dart，RealCoreBridge）：
//   static const _channel = MethodChannel('org.weiruan.cnm13/core');
//   start: invokeMethod('start', {'config': <sing-box JSON>, 'nodeName': <名>})
//   stop:  invokeMethod('stop')
// 安卓侧（android-src/.../MainActivity.kt）另有 status，iOS 同步实现，
// 返回 {"running": Bool, "error": String?}。
//
// 注意（2026-12-29 现状）：Dart 的 connect() 目前只在
// Platform.isAndroid 时走本通道，iOS 会在 !_isDesktop 分支直接抛
// 「核心尚未接入」。本文件先把原生侧备好；启用 iOS 时需在
// lib/ui/core_bridge.dart 把 iOS 与 Android 并到同一通道分支
// （本次任务范围不含 lib/，未改）。
//
// 注册方式（flutter create 生成 Runner 后，在 AppDelegate 里加）：
//   import Flutter
//   // didFinishLaunchingWithOptions 内、GeneratedPluginRegistrant 之后：
//   if let controller = window?.rootViewController as? FlutterViewController {
//       CoreChannel.register(binaryMessenger: controller.binaryMessenger)
//   }
//
// 状态：骨架代码，未经 Xcode 编译、未真机验证。

import Flutter
import Foundation
import NetworkExtension

enum CoreChannel {
    static func register(binaryMessenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(
            name: TunnelConstants.methodChannelName,
            binaryMessenger: binaryMessenger)
        channel.setMethodCallHandler { call, result in
            switch call.method {
            case "start":
                let args = call.arguments as? [String: Any]
                let config = args?["config"] as? String ?? ""
                let nodeName = args?["nodeName"] as? String ?? ""
                Task { @MainActor in
                    do {
                        try await TunnelManager.shared.start(
                            config: config, nodeName: nodeName)
                        result(nil)
                    } catch {
                        result(flutterError(from: error))
                    }
                }
            case "stop":
                Task { @MainActor in
                    do {
                        try await TunnelManager.shared.stop()
                        result(nil)
                    } catch {
                        result(flutterError(from: error))
                    }
                }
            case "status":
                Task { @MainActor in
                    result(await TunnelManager.shared.status())
                }
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    /// 错误码与安卓对齐：BAD_CONFIG / VPN_DENIED，其余 TUNNEL_*。
    /// message 直接给用户看，写清原因，不吞错。
    private static func flutterError(from error: Error) -> FlutterError {
        if let e = error as? TunnelManagerError {
            return FlutterError(code: e.channelCode, message: e.errorDescription, details: nil)
        }
        if let e = error as? NEVPNError, e.code == .configurationReadWriteFailed
            || e.code == .configurationInvalid
        {
            // 常见于用户在系统弹窗里拒绝添加 VPN 配置，
            // 或描述文件缺 NetworkExtension 能力。
            return FlutterError(
                code: "VPN_DENIED",
                message: "VPN 配置未获批准或能力未配置：\(e.localizedDescription)",
                details: nil)
        }
        return FlutterError(
            code: "TUNNEL_START_FAILED",
            message: "iOS 核心启动失败：\(error.localizedDescription)",
            details: nil)
    }
}
