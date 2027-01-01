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
        const val EXTRA_CONFIG_PATH = "configPath"
        const val EXTRA_NODE = "nodeName"
        private const val CHANNEL_ID = "cnm13_vpn"
        private const val NOTIFICATION_ID = 13
        @Volatile var running: Boolean = false
            private set
        @Volatile var lastError: String? = null
            private set
        // 状态机+generation（全链路审查）：START 到达即清旧错误、
        // 置 starting，Dart 不再被上次失败的 lastError 毒化重试，
        // 切节点时 running 不再是旧连接的 true 假成功。
        @Volatile var state: String = "stopped"
            private set
        @Volatile var generation: Int = 0
            private set

        @Volatile private var setupDone = false
        // 核心日志环形缓冲（v1.1.4）：writeDebugMessage 此前只打
        // Logcat，Dart 诊断页拿不到，出站失败原因无从定位。
        private val coreLogBuffer = ArrayDeque<String>()
        @Volatile var defaultInterfaceName: String = ""
            private set
        @Volatile var defaultInterfaceIndex: Int = -1
            private set
        @Volatile var protectFailures: Int = 0
            private set
        fun coreLogs(): List<String> = synchronized(coreLogBuffer) { coreLogBuffer.toList() }
        fun appendCoreLog(message: String) {
            synchronized(coreLogBuffer) {
                coreLogBuffer.addLast(message)
                while (coreLogBuffer.size > 300) coreLogBuffer.removeFirst()
            }
        }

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
                    appVersion = "1.1.5"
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
                    val gen = synchronized(Cnm13VpnService::class.java) { ++generation }
                    lastError = null
                    running = false
                    state = "starting"
                    val config = intent.getStringExtra(EXTRA_CONFIG)
                        ?: intent.getStringExtra(EXTRA_CONFIG_PATH)?.let { path ->
                            runCatching { File(path).readText() }.getOrNull()
                        }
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
                    safeExecute { startCore(config, node, startId, gen) }
                }
                ACTION_STOP -> {
                    val gen = synchronized(Cnm13VpnService::class.java) { ++generation }
                    state = "stopping"
                    safeExecute { stopCore(startId, gen) }
                }
                else -> {
                    // 系统重启投递空 intent 等：不假装恢复连接，直接停。
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
        } catch (t: Throwable) {
            running = false
            state = "stopped"
            lastError = "VPN 服务启动失败：${t.message ?: t.toString()}"
            Log.e("cnm13", "onStartCommand failed", t)
            // startForegroundService 拉起后未进前台就停，系统按
            // ForegroundServiceDidNotStartInTime 杀进程；先尽力进前台。
            runCatching { startForegroundCompat("") }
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

    private fun startCore(config: String, nodeName: String, startId: Int = -1, gen: Int = -1) {
        if (gen >= 0 && gen != generation) return // 已被更新意图取代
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
            if (gen >= 0 && gen != generation) return
            running = true
            state = "running"
            lastError = null
            Log.i("cnm13", "core started: $nodeName")
        } catch (e: Throwable) {
            if (gen >= 0 && gen != generation) return
            running = false
            state = "stopped"
            lastError = e.message ?: e.toString()
            Log.e("cnm13", "core start failed", e)
            // 失败必须清理半截状态（旧版不关 commandServer/tunFd，
            // 下次连接复用已坏的 server、旧 TUN 还占着 VPN 槽位，
            // establish 报 Cannot bind）。closeService 可能回调
            // serviceStop，stopping 守卫防递归 stopCore。
            cleanupCore()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfCompat(startId)
        }
    }

    private val cleanupLock = Any()
    @Volatile private var destroyed = false

    /** 只关核心/TUN/server，不停服务本身。同一把锁串行化，
     *  onDestroy 与 executor 并发 cleanup 不双关/不复活。 */
    private fun cleanupCore() {
        synchronized(cleanupLock) {
            running = false
            runCatching { commandServer?.closeService() }
            runCatching { tunFd?.close() }
            tunFd = null
            runCatching { commandServer?.close() }
            commandServer = null
        }
    }

    /** stopSelf(startId)：只有 startId 仍是最近一次启动命令时才真停。
     *  旧版无条件 stopSelf()：断开后立刻重连时，STOP 任务在
     *  executor 里排在 START 之前执行，无条件停服务把正在启动的
     *  新连接一起停掉，系统解绑 VpnService 后 establish 报
     *  "Cannot bind org.weiruan.cnm13.Cnm13VpnService"
     *  （guo v1.1.2 第二次连接真机报错）。带 startId 时若已有更新的
     *  START 命令到达，本次 stop 不再停服务，新连接在同一实例上
     *  继续 establish。startId<0（内部调用）才无条件停。 */
    private fun stopSelfCompat(startId: Int) {
        if (startId >= 0) stopSelf(startId) else stopSelf()
    }

    private fun stopCore(startId: Int = -1, gen: Int = -1) {
        if (gen >= 0 && gen != generation) return
        state = "stopping"
        cleanupCore()
        state = "stopped"
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelfCompat(startId)
    }

    override fun onRevoke() {
        appendCoreLog("[cnm13] onRevoke (VPN permission revoked)")
        // 不调 super（默认 stopSelf 会与 executor 任务并发销毁）；
        // 带 generation 校验，已有更新 START 时不误杀。
        val gen = generation
        safeExecute { stopCore(-1, gen) }
    }

    override fun onDestroy() {
        destroyed = true
        state = "stopped"
        running = false
        executor.shutdownNow()
        // 异步清理避免主线程 closeService 阻塞 ANR；锁保证不与
        // executor 残余任务并发双关。
        Thread { runCatching { cleanupCore() } }.start()
        super.onDestroy()
    }

    // ---- CommandServerHandler ----
    override fun serviceStop() {
        appendCoreLog("[cnm13] serviceStop (core reload/close)")
        // 对齐 SFA：这是 reload/close 流程一环，只同步关 TUN fd
        // 与核心服务，不停 VpnService 本身、不关 CommandServer。
        // 旧版排队无条件 stopCore 会杀掉刚重连的新连接。
        running = false
        synchronized(cleanupLock) {
            runCatching { tunFd?.close() }
            tunFd = null
            runCatching { commandServer?.closeService() }
        }
    }

    override fun serviceReload() {
        appendCoreLog("[cnm13] serviceReload requested by core")
        // 已停止时不复活（v1.1.5）：旧版 gen=-1 绕过状态机，
        // 停止后迟到的 reload 能把服务重新拉起。
        if (state != "running") return
        val config = lastConfig ?: return
        val gen = generation
        safeExecute { startCore(config, lastNodeName, -1, gen) }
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
        appendCoreLog(message)
        Log.d("cnm13-core", message)
    }

    override fun connectSSHAgent(): Int = -1

    // ---- PlatformInterface ----
    override fun localDNSTransport(): LocalDNSTransport? = null

    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true

    override fun autoDetectInterfaceControl(fd: Int) {
        // 对照 SFA：protect(fd) 不看返回值、绝不抛错。旧版 protect
        // 返回 false 就 error()，该异常穿透 Go dial 层把出站连接
        // 直接打断，mixed 入站对本地客户端 RST，表现为自检
        // "Connection reset by peer, address=127.0.0.1"、已连接但
        // 转发不通（guo v1.1.2）。protect 在 TUN 尚未 establish、
        // 或个别 OEM 上会返回 false，此时抛错只会让所有出站全灭；
        // 本应用已在 openTun 里 addDisallowedApplication(自身)，
        // 出站流量本就不进 TUN，protect 失败也不回环。
        if (!protect(fd)) {
            protectFailures++
            Log.w("cnm13", "protect(fd) returned false, ignored")
        }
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
            var hasInclude = false
            while (include.hasNext()) {
                hasInclude = true
                runCatching { builder.addAllowedApplication(include.next()) }
            }
            val exclude = options.excludePackage
            while (exclude.hasNext()) {
                runCatching { builder.addDisallowedApplication(exclude.next()) }
            }
            // 排除自身流量进 TUN（v2rayNG 等成熟客户端做法；SFA 靠
            // protect，本应用双保险）：核心出站/DNS 直连底层网络，
            // 不依赖 protect 成功、不回环。代价是 cnm13 自身流量
            // （账号同步等）不走代理，符合代理客户端预期。
            // 有 includePackage 白名单时不能再 disallow（两者互斥）。
            if (!hasInclude) {
                runCatching { builder.addDisallowedApplication(packageName) }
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
        // 对照 SFA：只保存最新 fd，不在 reload 时关旧 fd。establish
        // 已让系统切换到新接口，旧 ParcelFileDescriptor 关闭时机
        // 不当可能把刚建立的 VPN 网络一并拆掉；旧 fd 随 stopCore
        // 关闭最新 fd、服务销毁时由系统回收。
        val oldFd = tunFd
        tunFd = pfd
        // establish 已切换到新接口，关旧 fd 防 reload/切节点泄漏
        // （serviceStop 同步关是主路径，这里兜底）。
        if (oldFd != null && oldFd !== pfd) runCatching { oldFd.close() }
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
        // 重复注册先注销旧 callback，防泄漏与旧 listener 继续收更新。
        networkCallback?.let {
            runCatching {
                getSystemService(ConnectivityManager::class.java)
                    .unregisterNetworkCallback(it)
            }
        }
        networkCallback = null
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
            // 上次已上报给核心的 (接口名, 索引, metered)，去重用。
            private var reportedName: String? = null
            private var reportedIndex: Int = -1
            private var reportedMetered: Boolean = false

            override fun onAvailable(network: Network) = report(network)
            override fun onLinkPropertiesChanged(
                network: Network,
                linkProperties: android.net.LinkProperties
            ) {
                if (network == defaultNetwork) report(network)
            }

            override fun onLost(network: Network) {
                if (network != defaultNetwork) return
                appendCoreLog("[cnm13] default network lost: $defaultInterfaceName")
                defaultNetwork = null
                // 先找替补物理网络（WiFi 掉线还有蜂窝等），有就直接
                // 切过去；旧版无条件报空接口，核心暂停/重置出站，
                // 存量连接全 abort。best-matching 的 onAvailable
                // 随后也会来，去重保证不重复上报。
                val fallback = runCatching {
                    cm.allNetworks.firstOrNull { candidate ->
                        if (candidate == network) return@firstOrNull false
                        val caps = cm.getNetworkCapabilities(candidate)
                            ?: return@firstOrNull false
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                            !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                            cm.getLinkProperties(candidate)?.interfaceName != null
                    }
                }.getOrNull()
                if (fallback != null) {
                    report(fallback)
                    return
                }
                defaultInterfaceName = ""
                defaultInterfaceIndex = -1
                reportedName = ""
                reportedIndex = -1
                runCatching { setUnderlyingNetworks(null) }
                listener.updateDefaultInterface("", -1, false, false)
            }

            override fun onCapabilitiesChanged(
                network: Network,
                caps: NetworkCapabilities
            ) {
                if (network == defaultNetwork) report(network)
            }

            private fun report(network: Network, attempt: Int = 0) {
                if (interfaceListener !== listener) return
                val caps = cm.getNetworkCapabilities(network)
                if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) return
                val name = cm.getLinkProperties(network)?.interfaceName
                val index = name?.let {
                    runCatching {
                        java.net.NetworkInterface.getByName(it)?.index ?: -1
                    }.getOrDefault(-1)
                } ?: -1
                if (name == null || index < 0) {
                    // 接口名/索引可能晚于 onAvailable 就绪：延时重试，
                    // 不 Thread.sleep 堵回调线程（旧版 sleep 会拖住
                    // onLost 等后续回调，接口切换被延迟堆积）。
                    if (attempt < 10) {
                        callbackHandler.postDelayed({ report(network, attempt + 1) }, 50)
                    }
                    return
                }
                val metered = caps?.hasCapability(
                    NetworkCapabilities.NET_CAPABILITY_NOT_METERED
                ) == false
                defaultNetwork = network
                // 去重（v1.1.5）：onCapabilitiesChanged 触发极频繁
                // （信号/带宽估计都触发），旧版每次都
                // updateDefaultInterface + setUnderlyingNetworks，
                // 核心把每次上报当接口变化重置出站连接，表现为
                // 连上能打开、后一秒 ERR_CONNECTION_ABORTED。
                // (名,索引,metered) 没变就什么都不做。
                if (name == reportedName && index == reportedIndex &&
                    metered == reportedMetered
                ) return
                reportedName = name
                reportedIndex = index
                reportedMetered = metered
                defaultInterfaceName = name
                defaultInterfaceIndex = index
                appendCoreLog("[cnm13] default interface -> $name ($index) metered=$metered")
                runCatching { setUnderlyingNetworks(arrayOf(network)) }
                listener.updateDefaultInterface(name, index, metered, false)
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
        // 不手动报 activeNetwork（v1.1.5）：best-matching/request
        // 注册后本就立即回调 onAvailable；手动再报一次会重复上报，
        // 还可能把 active 的蜂窝覆盖到 best-matching 的 WiFi 之上，
        // 之后 WiFi 回调因 network != defaultNetwork 全被忽略、
        // 状态错位无法自愈。
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        if (interfaceListener !== listener) return
        interfaceListener = null
        defaultNetwork = null
        defaultInterfaceName = ""
        defaultInterfaceIndex = -1
        runCatching { setUnderlyingNetworks(null) }
        networkCallback?.let {
            runCatching {
                getSystemService(ConnectivityManager::class.java)
                    .unregisterNetworkCallback(it)
            }
        }
        networkCallback = null
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        // 对照 SFA：核心 route.NetworkManager.UpdateInterfaces 只保留
        // Flags & FlagUp != 0 的接口。旧版只填 name/index/mtu/addresses、
        // flags 恒 0，核心可用接口列表恒为空，auto_detect_interface
        // 出站绑定找不到接口（v1.1.0 规则集下载已报过
        // "no available network interface"，v1.1.3 表现为已连接但
        // 所有节点转发 RST、流量 0，换节点一样）。必须填 flags。
        val items = mutableListOf<NetworkInterface>()
        val enumeration = runCatching {
            java.net.NetworkInterface.getNetworkInterfaces()
        }.getOrNull()
        while (enumeration?.hasMoreElements() == true) {
            val element = enumeration.nextElement()
            if (element.isLoopback) continue
            if (!runCatching { element.isUp }.getOrDefault(false)) continue
            if (element.name.startsWith("tun")) continue
            if (myTunName != null && element.name == myTunName) continue
            // 不做 INTERNET 白名单过滤（v1.1.5，对齐 SFA）：白名单
            // 集合随 VPN 建立/蜂窝待机抖动，核心每次接口更新调
            // getInterfaces，列表来回变 = 又一次「接口变更」reset。
            // 只排除 loopback/tun/自家 TUN，核心按 flags 自己过滤，
            // 同一物理状态下返回完全一致。
            items.add(NetworkInterface().apply {
                name = element.name
                index = element.index
                // IFF_UP(0x1) | IFF_RUNNING(0x40)：核心按 FlagUp 过滤。
                flags = 0x1 or 0x40
                runCatching { mtu = element.mtu }
                addresses = StringListIterator(
                    element.interfaceAddresses.mapNotNull { ia ->
                        runCatching {
                            val plain = InetAddress.getByAddress(ia.address.address)
                                .hostAddress?.substringBefore('%')
                                ?: return@runCatching null
                            "$plain/${ia.networkPrefixLength}"
                        }.getOrNull()
                    }
                )
            })
        }
        items.sortBy { it.index }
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

    @Volatile private var myTunName: String? = null
    override fun registerMyInterface(name: String) {
        myTunName = name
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
