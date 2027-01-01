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
import android.os.Handler
import android.os.HandlerThread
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
    @Volatile private var defaultNetwork: Network? = null
    @Volatile private var interfaceListener: InterfaceUpdateListener? = null
    private val callbackHandler by lazy {
        Handler(HandlerThread("cnm13-network-callback").apply { start() }.looper)
    }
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
                    appVersion = "1.1.2"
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
            // DNS：libbox 给的 dnsServerAddress 可能为空（配置未写
            // dns_address 时），为空时系统无 DNS、网页全挂；兜底
            // 用 TUN 地址下一跳 172.19.0.2（核心 hijack-dns 处理）。
            var dnsCount = 0
            val dns = options.dnsServerAddress
            while (dns.hasNext()) {
                builder.addDnsServer(dns.next())
                dnsCount++
            }
            if (dnsCount == 0) builder.addDnsServer("172.19.0.2")
            // 路由：对照 SFA openTun——routeAddress 为空时必须兜底
            // addRoute 0.0.0.0/0 与 ::/0。旧版为空时不加任何路由，
            // 流量不进 TUN，表现为已连接但网页不通、流量 0
            // （v1.1.1 guo 真机假连接）。
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                fun addRoutes(it: RoutePrefixIterator, exclude: Boolean): Int {
                    var count = 0
                    while (it.hasNext()) {
                        val p = it.next()
                        val prefix = IpPrefix(InetAddress.getByName(p.address()), p.prefix())
                        if (exclude) builder.excludeRoute(prefix) else builder.addRoute(prefix)
                        count++
                    }
                    return count
                }
                if (addRoutes(options.inet4RouteAddress, false) == 0) {
                    builder.addRoute("0.0.0.0", 0)
                }
                if (addRoutes(options.inet6RouteAddress, false) == 0) {
                    builder.addRoute("::", 0)
                }
                addRoutes(options.inet4RouteExcludeAddress, true)
                addRoutes(options.inet6RouteExcludeAddress, true)
            } else {
                fun addRoutes(it: RoutePrefixIterator): Int {
                    var count = 0
                    while (it.hasNext()) {
                        val p = it.next()
                        builder.addRoute(p.address(), p.prefix())
                        count++
                    }
                    return count
                }
                if (addRoutes(options.inet4RouteRange) == 0) {
                    builder.addRoute("0.0.0.0", 0)
                }
                if (addRoutes(options.inet6RouteRange) == 0) {
                    builder.addRoute("::", 0)
                }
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
            // 告诉系统 VPN 的底层网络（校验/默认网络判定要用）；
            // Builder.setUnderlyingNetworks 需 API 29+，低版本靠
            // establish 后 VpnService.setUnderlyingNetworks 补。
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                defaultNetwork?.let {
                    runCatching { builder.setUnderlyingNetworks(arrayOf(it)) }
                }
            }
        }
        val pfd = builder.establish()
            ?: error("android: the application is not prepared or is revoked")
        val old = tunFd
        tunFd = pfd
        runCatching { old?.close() }
        defaultNetwork?.let {
            runCatching { setUnderlyingNetworks(arrayOf(it)) }
        }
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
        interfaceListener = listener
        val cm = getSystemService(ConnectivityManager::class.java)
        // 对照 SFA DefaultNetworkListener：用 best-matching/request
        // 只盯默认网络。旧版 registerNetworkCallback 会收到所有
        // 匹配网络（WiFi+蜂窝），后到者覆盖默认接口、任一网络
        // onLost 就报无默认接口，核心出站绑错接口/暂停转发
        // （v1.1.1 假连接嫌疑之一）。
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = report(network)
            override fun onLinkPropertiesChanged(
                network: Network,
                linkProperties: android.net.LinkProperties
            ) {
                if (network == defaultNetwork) report(network)
            }

            override fun onLost(network: Network) {
                if (network != defaultNetwork) return
                defaultNetwork = null
                listener.updateDefaultInterface("", -1, false, false)
            }

            private fun report(network: Network) {
                val caps = cm.getNetworkCapabilities(network)
                if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) return
                // 接口名/索引可能晚于 onAvailable 就绪（SFA 重试 10 次）。
                for (times in 0 until 10) {
                    val name = cm.getLinkProperties(network)?.interfaceName
                    val index = name?.let {
                        runCatching {
                            java.net.NetworkInterface.getByName(it)?.index ?: -1
                        }.getOrDefault(-1)
                    } ?: -1
                    if (name != null && index >= 0) {
                        defaultNetwork = network
                        runCatching { setUnderlyingNetworks(arrayOf(network)) }
                        val metered = caps?.hasCapability(
                            NetworkCapabilities.NET_CAPABILITY_NOT_METERED
                        ) == false
                        listener.updateDefaultInterface(name, index, metered, false)
                        return
                    }
                    Thread.sleep(100)
                }
            }
        }
        networkCallback = callback
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ->
                cm.registerBestMatchingNetworkCallback(request, callback, callbackHandler)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.P ->
                cm.requestNetwork(request, callback)
            else -> cm.registerNetworkCallback(request, callback)
        }
        // 初始默认网络：activeNetwork 在 VPN 已起时是 VPN 本身，
        // 必须过滤 TRANSPORT_VPN，否则核心把 tun 当默认接口。
        cm.activeNetwork?.let { network ->
            val caps = cm.getNetworkCapabilities(network)
            if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) != true &&
                caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) == true
            ) {
                callback.onAvailable(network)
            }
        }
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        interfaceListener = null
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
            val caps = cm.getNetworkCapabilities(network)
            // 排除 VPN 网络本身，防核心把 tun 当可用出站接口。
            if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) continue
            val lp = cm.getLinkProperties(network) ?: continue
            val name = lp.interfaceName ?: continue
            val javaIf = runCatching { java.net.NetworkInterface.getByName(name) }
                .getOrNull()
            // IPv6 hostAddress 带 %scope，核心 netip 解析会失败；
            // 经 getByAddress 重构去掉 scope（对照 SFA toPrefix）。
            fun plain(addr: InetAddress): String =
                InetAddress.getByAddress(addr.address).hostAddress ?: ""
            val addresses = lp.linkAddresses.map { "${plain(it.address)}/${it.prefixLength}" }
            val dns = lp.dnsServers.map { plain(it) }.filter { it.isNotEmpty() }
            val gateways = lp.routes.mapNotNull { it.gateway?.let { g -> plain(g) } }
                .filter { it.isNotEmpty() }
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
