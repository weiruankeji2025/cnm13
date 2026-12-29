package org.weiruan.cnm13

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * cnm13 主入口：MethodChannel org.weiruan.cnm13/core
 * start(config,nodeName) 先走系统 VPN 授权，批准后启动前台 VpnService；
 * stop 停止核心；status 返回运行状态与最近错误。
 */
class MainActivity : FlutterActivity() {
    private var pendingResult: MethodChannel.Result? = null
    private var pendingConfig: String? = null
    private var pendingNode: String = ""

    companion object {
        private const val CHANNEL = "org.weiruan.cnm13/core"
        private const val VPN_REQUEST_CODE = 13
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val config = call.argument<String>("config")
                        val node = call.argument<String>("nodeName") ?: ""
                        if (config.isNullOrEmpty()) {
                            result.error("BAD_CONFIG", "配置为空", null)
                            return@setMethodCallHandler
                        }
                        val prepareIntent = VpnService.prepare(this)
                        if (prepareIntent != null) {
                            pendingResult = result
                            pendingConfig = config
                            pendingNode = node
                            @Suppress("DEPRECATION")
                            startActivityForResult(prepareIntent, VPN_REQUEST_CODE)
                        } else {
                            startVpnService(config, node)
                            result.success(null)
                        }
                    }
                    "filesDir" -> result.success(filesDir.absolutePath)
                    "stop" -> {
                        startService(
                            Intent(this, Cnm13VpnService::class.java)
                                .setAction(Cnm13VpnService.ACTION_STOP)
                        )
                        result.success(null)
                    }
                    "status" -> result.success(
                        mapOf(
                            "running" to Cnm13VpnService.running,
                            "error" to Cnm13VpnService.lastError
                        )
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun startVpnService(config: String, node: String) {
        val intent = Intent(this, Cnm13VpnService::class.java)
            .setAction(Cnm13VpnService.ACTION_START)
            .putExtra(Cnm13VpnService.EXTRA_CONFIG, config)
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
        val result = pendingResult
        val config = pendingConfig
        pendingResult = null
        pendingConfig = null
        if (resultCode == Activity.RESULT_OK && config != null) {
            startVpnService(config, pendingNode)
            result?.success(null)
        } else {
            result?.error("VPN_DENIED", "用户未批准 VPN 授权", null)
        }
    }
}
