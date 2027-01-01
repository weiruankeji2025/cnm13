package org.weiruan.cnm13

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import io.nekohasekai.libbox.BridgeOptions
import io.nekohasekai.libbox.BridgeSession
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.NeighborUpdateListener
import io.nekohasekai.libbox.NetworkInterface
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.Notification as LibboxNotification
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.PlatformUser
import io.nekohasekai.libbox.RoutePrefixIterator
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.ShellSession
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.io.File
import java.net.InetAddress
import java.util.concurrent.Executors

/**
 * cnm13 Android VPN 服务：VpnService + sing-box libbox（GPL-3.0）。
 * 原创实现，结构按官方 libbox PlatformInterface 契约：
 * Android 建 TUN 并把 fd 交给核心，核心 outbound socket 经 protect 防回环。
 */
class Cnm13VpnService : VpnService(), PlatformInterface, CommandServerHandler {

    private val executor = Executors.newSingleThreadExecutor()
    private var commandServer: CommandServer? = null
    private var tunFd: ParcelFileDescriptor? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile private var lastConfig: String? = null
    @Volatile private var lastNodeName: String = ""

    companion object {
        const val ACTION_START = "org.weiruan.cnm13.START"
        const val ACTION_STOP = "org.weiruan.cnm13.STOP"
        const val EXTRA_CONFIG = "config"
        const val EXTRA_NODE = "nodeName"
        private const val CHANNEL_ID = "cnm13_vpn"
        private const val NOTIFICATION_ID = 13
        @Volatile var running: Boolean = false
            private set
        @Volatile var lastError: String? = null
            private set

        @Volatile private var setupDone = false

        fun ensureSetup(context: Context) {
            if (setupDone) return
            synchronized(this) {
                if (setupDone) return
                val base = File(context.filesDir, "libbox").apply { mkdirs() }
                val work = File(context.filesDir, "libbox-work").apply { mkdirs() }
                Libbox.setup(SetupOptions().apply {
                    basePath = base.absolutePath
                    workingPath = work.absolutePath
                    tempPath = context.cacheDir.absolutePath
                    fixAndroidStack = true
                    logMaxLines = 300L
                    appVersion = "1.1.0"
                })
                setupDone = true
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 全路径兜底：任何异常都记 lastError 并停服务，绝不闪退
        // （Android 14+ startForeground 类型/权限问题曾致点连接闪退）。
        try {
            when (intent?.action) {
                ACTION_START -> {
                    val config = intent.getStringExtra(EXTRA_CONFIG)
                    val node = intent.getStringExtra(EXTRA_NODE) ?: ""
                    if (config.isNullOrEmpty()) {
                        lastError = "配置为空"
                        // 已由 startForegroundService 拉起：先进前台再停，
                        // 避免 ForegroundServiceDidNotStartInTime 崩溃。
                        runCatching { startForegroundCompat(node) }
                        stopForeground(STOP_FOREGROUND_REMOVE)
                        stopSelf()
                        return START_NOT_STICKY
                    }
                    startForegroundCompat(node)
                    safeExecute { startCore(config, node) }
                }
                ACTION_STOP -> safeExecute { stopCore() }
                else -> {
                    // 系统重启投递空 intent 等：不假装恢复连接，直接停。
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
        } catch (t: Throwable) {
            running = false
            lastError = "VPN 服务启动失败：${t.message ?: t.toString()}"
            Log.e("cnm13", "onStartCommand failed", t)
            runCatching { stopForeground(STOP_FOREGROUND_REMOVE) }
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    /** Android 14+ 必须带类型调 startForeground，且与 manifest 的
     *  specialUse + FOREGROUND_SERVICE_SPECIAL_USE 权限配套
     *  （对照 sing-box 官方安卓客户端 SFA 与 Google ToyVpn 声明）。 */
    private fun startForegroundCompat(nodeName: String) {
        val notification = buildNotification(nodeName)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    /** executor 已 shutdown 后再投递会抛 RejectedExecutionException，
     *  回调路径（onRevoke/serviceStop 等）一律走这里兜底。 */
    private fun safeExecute(task: () -> Unit) {
        try {
            executor.execute {
                try {
                    task()
                } catch (t: Throwable) {
                    Log.e("cnm13", "vpn task failed", t)
                    lastError = t.message ?: t.toString()
                }
            }
        } catch (t: Throwable) {
            Log.e("cnm13", "executor rejected", t)
        }
    }

    private fun buildNotification(nodeName: String): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "cnm13 VPN", NotificationManager.IMPORTANCE_LOW)
            )
        }
        val openIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(this)
        }
        return builder
            .setContentTitle("cnm13 已连接")
            .setContentText(nodeName.ifEmpty { "sing-box 核心运行中" })
            .setSmallIcon(android.R.drawable.stat_sys_upload_done)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .build()
    }

    private fun startCore(config: String, nodeName: String) {
        try {
            ensureSetup(this)
            Libbox.checkConfig(config)
            check(Libbox.hasTunInbound(config)) { "配置缺少 TUN 入站" }
            lastConfig = config
            lastNodeName = nodeName
            val server = commandServer ?: CommandServer(this, this).also {
                it.start()
                commandServer = it
            }
            server.startOrReloadService(config, OverrideOptions())
            running = true
            lastError = null
            Log.i("cnm13", "core started: $nodeName")
        } catch (e: Throwable) {
            // libbox 原生层可能抛 Error（.so 缺失/链接失败），一并兜底不闪退。
            running = false
            lastError = e.message ?: e.toString()
            Log.e("cnm13", "core start failed", e)
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun stopCore() {
        running = false
        runCatching { commandServer?.closeService() }
        runCatching { tunFd?.close() }
        tunFd = null
        runCatching { commandServer?.close() }
        commandServer = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onRevoke() {
        safeExecute { stopCore() }
        super.onRevoke()
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }

    // ---- CommandServerHandler ----
    override fun serviceStop() {
        safeExecute { stopCore() }
    }

    override fun serviceReload() {
        val config = lastConfig ?: return
        safeExecute { startCore(config, lastNodeName) }
    }

    override fun getSystemProxyStatus(): SystemProxyStatus =
        SystemProxyStatus().apply {
            available = false
            enabled = false
        }

    override fun setSystemProxyEnabled(enabled: Boolean) {
        // Android 无系统代理开关：静默忽略，抛异常进 Go 回调可能崩核心。
        Log.d("cnm13", "setSystemProxyEnabled ignored: $enabled")
    }

    override fun triggerNativeCrash() {
        throw UnsupportedOperationException("不支持")
    }

    override fun writeDebugMessage(message: String) {
        Log.d("cnm13-core", message)
    }

    override fun connectSSHAgent(): Int = -1

    // ---- PlatformInterface ----
    override fun localDNSTransport(): LocalDNSTransport? = null

    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true

    override fun autoDetectInterfaceControl(fd: Int) {
        if (!protect(fd)) error("protect socket failed")
    }

    override fun openTun(options: TunOptions): Int {
        check(prepare(this) == null) { "VPN 权限未授予或已被撤销" }
        val builder = Builder()
            .setSession("cnm13")
            .setMtu(options.mtu)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }
        fun addAddresses(it: RoutePrefixIterator) {
            while (it.hasNext()) {
                val p = it.next()
                builder.addAddress(p.address(), p.prefix())
            }
        }
        addAddresses(options.inet4Address)
        addAddresses(options.inet6Address)
        if (options.autoRoute) {
            val dns = options.dnsServerAddress
            while (dns.hasNext()) builder.addDnsServer(dns.next())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                fun addRoutes(it: RoutePrefixIterator, exclude: Boolean) {
                    while (it.hasNext()) {
                        val p = it.next()
                        val prefix = IpPrefix(InetAddress.getByName(p.address()), p.prefix())
                        if (exclude) builder.excludeRoute(prefix) else builder.addRoute(prefix)
                    }
                }
                addRoutes(options.inet4RouteAddress, false)
                addRoutes(options.inet6RouteAddress, false)
                addRoutes(options.inet4RouteExcludeAddress, true)
                addRoutes(options.inet6RouteExcludeAddress, true)
            } else {
                fun addRoutes(it: RoutePrefixIterator) {
                    while (it.hasNext()) {
                        val p = it.next()
                        builder.addRoute(p.address(), p.prefix())
                    }
                }
                addRoutes(options.inet4RouteRange)
                addRoutes(options.inet6RouteRange)
            }
            val include = options.includePackage
            while (include.hasNext()) {
                runCatching { builder.addAllowedApplication(include.next()) }
            }
            val exclude = options.excludePackage
            while (exclude.hasNext()) {
                runCatching { builder.addDisallowedApplication(exclude.next()) }
            }
            if (options.isHTTPProxyEnabled &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
            ) {
                builder.setHttpProxy(
                    ProxyInfo.buildDirectProxy(
                        options.httpProxyServer, options.httpProxyServerPort
                    )
                )
            }
        }
        val pfd = builder.establish()
            ?: error("android: the application is not prepared or is revoked")
        val old = tunFd
        tunFd = pfd
        runCatching { old?.close() }
        return pfd.fd
    }

    override fun findConnectionOwner(
        ipProtocol: Int,
        sourceAddress: String,
        sourcePort: Int,
        destinationAddress: String,
        destinationPort: Int
    ): ConnectionOwner {
        // 未接入属主查询时返回空属主，核心按未知处理；抛异常可能崩核心。
        return ConnectionOwner()
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        val cm = getSystemService(ConnectivityManager::class.java)
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = report(network)
            override fun onLinkPropertiesChanged(
                network: Network,
                linkProperties: android.net.LinkProperties
            ) = report(network)

            override fun onLost(network: Network) {
                listener.updateDefaultInterface("", -1, false, false)
            }

            private fun report(network: Network) {
                val name = cm.getLinkProperties(network)?.interfaceName ?: return
                val index = runCatching {
                    java.net.NetworkInterface.getByName(name)?.index ?: -1
                }.getOrDefault(-1)
                val caps = cm.getNetworkCapabilities(network)
                val metered = caps?.hasCapability(
                    NetworkCapabilities.NET_CAPABILITY_NOT_METERED
                ) == false
                listener.updateDefaultInterface(name, index, metered, false)
            }
        }
        networkCallback = callback
        cm.registerNetworkCallback(request, callback)
        cm.activeNetwork?.let { network ->
            val name = cm.getLinkProperties(network)?.interfaceName
            if (name != null) {
                val index = runCatching {
                    java.net.NetworkInterface.getByName(name)?.index ?: -1
                }.getOrDefault(-1)
                listener.updateDefaultInterface(name, index, false, false)
            }
        }
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        networkCallback?.let {
            runCatching {
                getSystemService(ConnectivityManager::class.java)
                    .unregisterNetworkCallback(it)
            }
        }
        networkCallback = null
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        val cm = getSystemService(ConnectivityManager::class.java)
        val items = mutableListOf<NetworkInterface>()
        for (network in cm.allNetworks) {
            val lp = cm.getLinkProperties(network) ?: continue
            val name = lp.interfaceName ?: continue
            val javaIf = runCatching { java.net.NetworkInterface.getByName(name) }
                .getOrNull()
            val addresses = lp.linkAddresses.map { "${it.address.hostAddress}/${it.prefixLength}" }
            val dns = lp.dnsServers.mapNotNull { it.hostAddress }
            val gateways = lp.routes.mapNotNull { it.gateway?.hostAddress }
            val caps = cm.getNetworkCapabilities(network)
            items.add(NetworkInterface().apply {
                index = javaIf?.index ?: -1
                mtu = lp.mtu
                this.name = name
                this.addresses = StringListIterator(addresses)
                flags = 0
                type = when {
                    caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ->
                        Libbox.InterfaceTypeWIFI
                    caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true ->
                        Libbox.InterfaceTypeCellular
                    caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true ->
                        Libbox.InterfaceTypeEthernet
                    else -> Libbox.InterfaceTypeOther
                }
                dnsServer = StringListIterator(dns)
                gateway = StringListIterator(gateways)
                metered = caps?.hasCapability(
                    NetworkCapabilities.NET_CAPABILITY_NOT_METERED
                ) == false
            })
        }
        return NetworkInterfaceListIterator(items)
    }

    override fun underNetworkExtension(): Boolean = false
    override fun underAppStore(): Boolean = false
    override fun includeAllNetworks(): Boolean = false
    override fun readWIFIState(): WIFIState? = null
    override fun clearDNSCache() {}

    override fun sendNotification(notification: LibboxNotification) {
        Log.i("cnm13", "core notification: ${notification.title} ${notification.body}")
    }

    override fun cancelNotification(identifier: String, typeID: Int) {}

    override fun startNeighborMonitor(listener: NeighborUpdateListener) {
        // 邻居监控未接入： no-op，核心无邻居数据但不崩。
        Log.d("cnm13", "neighbor monitor not implemented, ignored")
    }

    override fun closeNeighborMonitor(listener: NeighborUpdateListener) {}

    override fun registerMyInterface(name: String) {
        Log.d("cnm13", "tun interface: $name")
    }

    override fun usePlatformShell(): Boolean = false

    override fun checkPlatformShell() {
        // usePlatformShell=false，核心不应调用；被调也只记录不抛。
        Log.d("cnm13", "checkPlatformShell ignored")
    }

    override fun openShellSession(
        user: PlatformUser,
        command: String,
        environ: StringIterator,
        term: String,
        rows: Int,
        cols: Int
    ): ShellSession {
        throw UnsupportedOperationException("不支持平台 shell")
    }

    override fun lookupUser(username: String): PlatformUser {
        throw UnsupportedOperationException("不支持用户查询")
    }

    override fun lookupSFTPServer(): String {
        throw UnsupportedOperationException("不支持 SFTP")
    }

    override fun readSystemSSHHostKey(): String {
        throw UnsupportedOperationException("不支持 SSH")
    }

    override fun tailscaleHostname(): String = ""

    override fun usePlatformBridge(): Boolean = false

    override fun createBridge(options: BridgeOptions): BridgeSession {
        throw UnsupportedOperationException("不支持 bridge")
    }
}

class StringListIterator(private val items: List<String>) : StringIterator {
    private var index = 0
    override fun len(): Int = items.size
    override fun hasNext(): Boolean = index < items.size
    override fun next(): String = items[index++]
}

class NetworkInterfaceListIterator(
    private val items: List<NetworkInterface>
) : NetworkInterfaceIterator {
    private var index = 0
    override fun hasNext(): Boolean = index < items.size
    override fun next(): NetworkInterface = items[index++]
}
