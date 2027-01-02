package org.weiruan.cnm13

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * cnm13 主入口：MethodChannel org.weiruan.cnm13/core
 * start(config,nodeName) 先走系统 VPN 授权，批准后启动前台 VpnService；
 * stop 停止核心；status 返回运行状态与最近错误。
 *
 * 防御式（2027-01-01 安卓点连接闪退修复）：全路径 try/catch，
 * 失败经 result.error 回给 Dart 显示可读错误，绝不让异常穿透
 * MethodChannel/onActivityResult 崩进程；pendingResult 只回复一次。
 */
class MainActivity : FlutterActivity() {
    private var pendingResult: MethodChannel.Result? = null
    private var pendingConfig: String? = null
    private var pendingNode: String = ""

    companion object {
        private const val CHANNEL = "org.weiruan.cnm13/core"
        private const val VPN_REQUEST_CODE = 13
        private const val NOTIFICATION_REQUEST_CODE = 14
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> {
                            val config = call.argument<String>("config")
                            val node = call.argument<String>("nodeName") ?: ""
                            if (config.isNullOrEmpty()) {
                                result.error("BAD_CONFIG", "配置为空", null)
                                return@setMethodCallHandler
                            }
                            requestNotificationPermission()
                            val prepareIntent = VpnService.prepare(this)
                            if (prepareIntent != null) {
                                if (pendingResult != null) {
                                    result.error(
                                        "VPN_BUSY",
                                        "VPN 授权正在进行，请先完成授权弹窗",
                                        null
                                    )
                                    return@setMethodCallHandler
                                }
                                pendingResult = result
                                pendingConfig = config
                                pendingNode = node
                                @Suppress("DEPRECATION")
                                startActivityForResult(
                                    prepareIntent, VPN_REQUEST_CODE
                                )
                            } else {
                                startVpnService(config, node)
                                result.success(null)
                            }
                        }
                        "filesDir" -> result.success(filesDir.absolutePath)
                        // 电池优化豁免（对照 SFA 设置页后台权限卡）：
                        // 无豁免时 Doze/OEM 后台管理会冻结或杀连接。
                        "isIgnoringBatteryOptimizations" -> {
                            val pm = getSystemService(PowerManager::class.java)
                            result.success(
                                Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                                    pm.isIgnoringBatteryOptimizations(packageName)
                            )
                        }
                        "requestIgnoreBatteryOptimizations" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                runCatching {
                                    startActivity(
                                        Intent(
                                            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                            Uri.parse("package:$packageName")
                                        )
                                    )
                                }.onFailure {
                                    // 个别 OEM 无此页面：退到电池优化列表
                                    runCatching {
                                        startActivity(
                                            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                                        )
                                    }
                                }
                            }
                            result.success(null)
                        }
                        "coreLogs" -> result.success(Cnm13VpnService.coreLogs())
                        "stop" -> {
                            // 未运行时不凭空创建服务；启动失败必须回
                            // error，不再吞掉假装已断开（后台限制）。
                            if (Cnm13VpnService.state == "stopped") {
                                result.success(null)
                            } else {
                                try {
                                    startService(
                                        Intent(this, Cnm13VpnService::class.java)
                                            .setAction(Cnm13VpnService.ACTION_STOP)
                                    )
                                    result.success(null)
                                } catch (t: Throwable) {
                                    result.error("STOP_FAILED", "停止 VPN 失败：${t.message}", null)
                                }
                            }
                        }
                        "status" -> result.success(
                            mapOf(
                                "running" to Cnm13VpnService.running,
                                "error" to Cnm13VpnService.lastError,
                                "state" to Cnm13VpnService.state,
                                "generation" to Cnm13VpnService.generation,
                                "defaultInterface" to Cnm13VpnService.defaultInterfaceName,
                                "defaultInterfaceIndex" to Cnm13VpnService.defaultInterfaceIndex,
                                "protectFailures" to Cnm13VpnService.protectFailures
                            )
                        )
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    Log.e("cnm13", "method ${call.method} failed", t)
                    runCatching {
                        result.error(
                            "CORE_START_FAILED",
                            "核心启动失败：${t.message ?: t.toString()}",
                            null
                        )
                    }
                }
            }
    }

    /** Android 13+ 前台服务通知需要运行时权限；不阻塞连接，
     *  用户拒绝时服务仍运行、只是通知不显示。 */
    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < 33) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        runCatching {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_REQUEST_CODE
            )
        }.onFailure { Log.e("cnm13", "request notification failed", it) }
    }

    private fun startVpnService(config: String, node: String) {
        // 配置写文件传路径：节点多的订阅 JSON 走 Intent extra
        // 可超 Binder ~1MB 上限抛 TransactionTooLargeException。
        val configFile = java.io.File(filesDir, "cnm13-config.json")
        configFile.writeText(config)
        val intent = Intent(this, Cnm13VpnService::class.java)
            .setAction(Cnm13VpnService.ACTION_START)
            .putExtra(Cnm13VpnService.EXTRA_CONFIG_PATH, configFile.absolutePath)
            .putExtra(Cnm13VpnService.EXTRA_NODE, node)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != VPN_REQUEST_CODE) return
        // 先摘下 pending 再回复，保证只回复一次（重复回复会崩）。
        val result = pendingResult
        val config = pendingConfig
        val node = pendingNode
        pendingResult = null
        pendingConfig = null
        pendingNode = ""
        try {
            if (resultCode == Activity.RESULT_OK && config != null) {
                startVpnService(config, node)
                result?.success(null)
            } else {
                result?.error("VPN_DENIED", "用户未批准 VPN 授权", null)
            }
        } catch (t: Throwable) {
            Log.e("cnm13", "start after vpn prepare failed", t)
            runCatching {
                result?.error(
                    "CORE_START_FAILED",
                    "核心启动失败：${t.message ?: t.toString()}",
                    null
                )
            }
        }
    }
}
