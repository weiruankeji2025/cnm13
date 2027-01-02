package org.weiruan.cnm13

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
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
import android.os.PowerManager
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
import java.net.InetSocketAddress
import android.os.Process
import android.system.OsConstants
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
    // Doze idle 监听（对照 SFA BoxService）：进 idle 时
    // commandServer.pause()、退出 wake()，核心定时器/连接
    // 按系统节电语义暂停恢复，而不是在 Doze 断网期硬重试
    // 把长连接打死。libbox Pause/Wake 自 sing-box 1.13 起，
    // 本地锁 1.14.12 可用。
    private var idleReceiver: BroadcastReceiver? = null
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
                    appVersion = "1.1.11"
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
                    registerIdleReceiver()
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
        unregisterIdleReceiver()
        state = "stopping"
        cleanupCore()
        state = "stopped"
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelfCompat(startId)
    }

    private fun registerIdleReceiver() {
        if (idleReceiver != null ||
            Build.VERSION.SDK_INT < Build.VERSION_CODES.M
        ) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action !=
                    PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED
                ) return
                val idle = getSystemService(PowerManager::class.java)
                    .isDeviceIdleMode
                appendCoreLog("[cnm13] device idle=$idle")
                safeExecute {
                    runCatching {
                        if (idle) commandServer?.pause()
                        else commandServer?.wake()
                    }
                }
            }
        }
        runCatching {
            registerReceiver(
                receiver,
                IntentFilter(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
            )
            idleReceiver = receiver
        }
    }

    private fun unregisterIdleReceiver() {
        idleReceiver?.let { runCatching { unregisterReceiver(it) } }
        idleReceiver = null
    }

    /** 划掉最近任务不拆 VPN（对照 SFA 无 onTaskRemoved 停服逻辑，
     *  服务与任务解耦）；只记日志供诊断区分「用户划掉」与被杀。 */
    override fun onTaskRemoved(rootIntent: Intent?) {
        appendCoreLog("[cnm13] onTaskRemoved (keep VPN running)")
        super.onTaskRemoved(rootIntent)
    }

    override fun onRevoke() {
        appendCoreLog("[cnm13] onRevoke (VPN permission revoked)")
        // 不调 super（默认 stopSelf 会与 executor 任务并发销毁）；
        // 带 generation 校验，已有更新 START 时不误杀。
        val gen = generation
        safeExecute { stopCore(-1, gen) }
    }

    override fun onDestroy() {
        unregisterIdleReceiver()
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
        fun addAddresses(it: RoutePrefixIterator): Int {
            var count = 0
            while (it.hasNext()) {
                val p = it.next()
                builder.addAddress(p.address(), p.prefix())
                count++
            }
            return count
        }
        val inet4AddressCount = addAddresses(options.inet4Address)
        val inet6AddressCount = addAddresses(options.inet6Address)
        if (options.autoRoute) {
            // DNS：libbox 给的 dnsServerAddress 可能为空（配置未写
            // dns_address 时），为空时系统无 DNS、网页全挂；兜底
            // 用 TUN 地址下一跳 172.19.0.2（核心 hijack-dns 处理）。
            // 对齐 SFA：dnsMode=disabled 时不设系统 DNS；其余逐个
            // 加入核心给的地址（默认 hijack 时核心自动给下一地址，
            // 不再本地兜底写死）。
            if (options.dnsMode?.value != "disabled") {
                val dns = options.dnsServerAddress
                while (dns.hasNext()) {
                    val server = dns.next()
                    builder.addDnsServer(server)
                    appendCoreLog("[cnm13] tun dns server: $server")
                }
            }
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
                if (addRoutes(options.inet4RouteAddress, false) == 0 &&
                    inet4AddressCount > 0
                ) {
                    builder.addRoute("0.0.0.0", 0)
                }
                // 无 IPv6 地址时绝不兜底加 ::/0（v1.1.7）：配置
                // 故意 IPv4-only（防微信 HTTPDNS IPv6 进 TUN
                // 反复重试），兜底加回 v6 路由等于白改。
                if (addRoutes(options.inet6RouteAddress, false) == 0 &&
                    inet6AddressCount > 0
                ) {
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
                if (addRoutes(options.inet4RouteRange) == 0 &&
                    inet4AddressCount > 0
                ) {
                    builder.addRoute("0.0.0.0", 0)
                }
                if (addRoutes(options.inet6RouteRange) == 0 &&
                    inet6AddressCount > 0
                ) {
                    builder.addRoute("::", 0)
                }
            }
            val include = options.includePackage
            var hasInclude = false
            while (include.hasNext()) {
                hasInclude = true
                runCatching { builder.addAllowedApplication(include.next()) }
            }
            val lockdown = android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q && isLockdownEnabled
            appendCoreLog("[cnm13] lockdown=$lockdown")
            val exclude = options.excludePackage
            var excludeOk = 0
            var excludeSkip = 0
            var excludeFail = 0
            while (exclude.hasNext()) {
                val pkg = exclude.next()
                // 不再静默吞错（v1.1.9）：无包可见性声明时
                // addDisallowedApplication 抛 NameNotFound 被吞，
                // 排除根本没生效且无日志。v1.1.10 国内名单多数
                // 未安装：先查可见性，未装跳过（不算失败），
                // 已装必须排除成功、失败进诊断日志逐个可见。
                if (lockdown) {
                    excludeSkip++
                    appendCoreLog("[cnm13] lockdown, route by package: $pkg")
                    continue
                }
                val visible = runCatching {
                    packageManager.getPackageInfo(pkg, 0)
                }.isSuccess
                if (!visible) {
                    excludeSkip++
                    appendCoreLog("[cnm13] exclude_package skip (not installed/invisible): $pkg")
                    continue
                }
                runCatching { builder.addDisallowedApplication(pkg) }
                    .onSuccess {
                        excludeOk++
                        appendCoreLog("[cnm13] exclude_package ok: $pkg")
                    }
                    .onFailure {
                        excludeFail++
                        appendCoreLog("[cnm13] exclude_package FAILED: $pkg $it")
                    }
            }
            appendCoreLog(
                "[cnm13] openTun mtu=${options.mtu} autoRoute=${options.autoRoute} " +
                    "exclude ok=$excludeOk skip=$excludeSkip fail=$excludeFail " +
                    "httpProxy=${options.isHTTPProxyEnabled}"
            )
            // 排除自身流量进 TUN（v2rayNG 等成熟客户端做法；SFA 靠
            // protect，本应用双保险）：核心出站/DNS 直连底层网络，
            // 不依赖 protect 成功、不回环。代价是 cnm13 自身流量
            // （账号同步等）不走代理，符合代理客户端预期。
            // 有 includePackage 白名单时不能再 disallow（两者互斥）。
            if (!hasInclude) {
                runCatching { builder.addDisallowedApplication(packageName) }
            }
        }
        // 系统 HTTP 代理（对齐 SFA VPNService.openTun 块外设置）：
        // 配置 platform.http_proxy 开启时，Chrome 等应用走本地
        // mixed 代理，其余流量仍走 TUN。bypass 域名一并传。
        if (options.isHTTPProxyEnabled &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        ) {
            val bypass = mutableListOf<String>()
            val bypassIt = options.httpProxyBypassDomain
            while (bypassIt.hasNext()) bypass.add(bypassIt.next())
            builder.setHttpProxy(
                ProxyInfo.buildDirectProxy(
                    options.httpProxyServer, options.httpProxyServerPort, bypass
                )
            )
        }
        // 不调 setUnderlyingNetworks（v1.1.6 对齐 SFA：官方全仓
        // 从不调用，靠系统自动推断底层网络。本地多处调用会在
        // 连接刚建立/metered 翻转时制造系统网络变化事件，
        // Chrome 报 ERR_NETWORK_CHANGED/ABORTED）。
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
        return pfd.fd
    }

    override fun findConnectionOwner(
        ipProtocol: Int,
        sourceAddress: String,
        sourcePort: Int,
        destinationAddress: String,
        destinationPort: Int
    ): ConnectionOwner {
        // 对齐 SFA PlatformInterfaceWrapper.findConnectionOwner：
        // Q+ 用 getConnectionOwnerUid，找不到抛错让核心按未知处理；
        // 旧版恒返回 uid=0 空属主，进程/包名规则必然误判。
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            error("android: connection owner not found")
        }
        val uid = getSystemService(ConnectivityManager::class.java)
            .getConnectionOwnerUid(
                ipProtocol,
                InetSocketAddress(sourceAddress, sourcePort),
                InetSocketAddress(destinationAddress, destinationPort)
            )
        if (uid == Process.INVALID_UID) {
            error("android: connection owner not found")
        }
        val packages = runCatching {
            packageManager.getPackagesForUid(uid)?.toList() ?: emptyList()
        }.getOrDefault(emptyList())
        return ConnectionOwner().apply {
            userId = uid
            userName = packages.firstOrNull() ?: ""
            setAndroidPackageNames(StringListIterator(packages))
        }
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        // 对齐 SFA DefaultNetworkMonitor/DefaultNetworkListener：
        // 1) 先同步预置 activeNetwork（非 VPN）并立即上报，
        //    不等异步回调（异步首报晚于核心启动会触发
        //    ResetNetwork 关存量连接）；
        // 2) request 只带 INTERNET+NOT_RESTRICTED（官方不带
        //    NOT_VPN，best-matching/request 本就只给默认网络，
        //    VPN 网络在 report 里按 TRANSPORT_VPN 跳过）；
        // 3) expensive/constrained 恒 false（官方恒 false，
        //    metered 不进上报、不进，去重键）；
        // 4) onLost 上报空接口等系统给新默认网络，不猜替补；
        // 5) API28-30 requestNetwork 带 handler，API26-27
        //    registerDefaultNetworkCallback(handler)，24-25 无 handler。
        networkCallback?.let {
            runCatching {
                getSystemService(ConnectivityManager::class.java)
                    .unregisterNetworkCallback(it)
            }
        }
        networkCallback = null
        interfaceListener = listener
        val cm = getSystemService(ConnectivityManager::class.java)
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            private var reportedName: String? = null
            private var reportedIndex: Int = -1

            override fun onAvailable(network: Network) = report(network)

            override fun onLost(network: Network) {
                if (network != defaultNetwork) return
                appendCoreLog("[cnm13] default network lost: $defaultInterfaceName")
                defaultNetwork = null
                defaultInterfaceName = ""
                defaultInterfaceIndex = -1
                reportedName = ""
                reportedIndex = -1
                listener.updateDefaultInterface("", -1, false, false)
            }

            override fun onCapabilitiesChanged(
                network: Network,
                caps: NetworkCapabilities
            ) {
                if (network == defaultNetwork) report(network)
            }

            fun report(network: Network, attempt: Int = 0) {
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
                    if (attempt < 10) {
                        callbackHandler.postDelayed({ report(network, attempt + 1) }, 50)
                    }
                    return
                }
                defaultNetwork = network
                if (name == reportedName && index == reportedIndex) return
                reportedName = name
                reportedIndex = index
                defaultInterfaceName = name
                defaultInterfaceIndex = index
                appendCoreLog("[cnm13] default interface -> $name ($index)")
                listener.updateDefaultInterface(name, index, false, false)
            }
        }
        networkCallback = callback
        // 同步预置+立即上报（SFA DefaultNetworkMonitor.start +
        // setListener 立即 checkDefaultInterfaceUpdate）。
        val preset = runCatching { cm.activeNetwork }.getOrNull()?.takeUnless { network ->
            cm.getNetworkCapabilities(network)
                ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        }
        if (preset != null) callback.report(preset)
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ->
                cm.registerBestMatchingNetworkCallback(request, callback, callbackHandler)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.P ->
                cm.requestNetwork(request, callback, callbackHandler)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O ->
                cm.registerDefaultNetworkCallback(callback, callbackHandler)
            else -> cm.registerDefaultNetworkCallback(callback)
        }
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        if (interfaceListener !== listener) return
        interfaceListener = null
        defaultNetwork = null
        defaultInterfaceName = ""
        defaultInterfaceIndex = -1
        networkCallback?.let {
            runCatching {
                getSystemService(ConnectivityManager::class.java)
                    .unregisterNetworkCallback(it)
            }
        }
        networkCallback = null
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        // 对齐 SFA PlatformInterfaceWrapper.getInterfaces：遍历
        // ConnectivityManager.allNetworks，填 type/dnsServer/
        // gateway/metered，flags 仅 INTERNET 能力时 UP|RUNNING
        // （核心按 FlagUp 过滤），另加 loopback/p2p/multicast 位。
        // 旧版遍历 NetworkInterface 全报 UP|RUNNING 且 type 恒 0
        // （=WIFI），非 INTERNET 接口也被核心当可用。
        val cm = getSystemService(ConnectivityManager::class.java)
        val javaInterfaces = runCatching {
            java.net.NetworkInterface.getNetworkInterfaces()?.toList()
        }.getOrNull() ?: emptyList()
        val items = mutableListOf<NetworkInterface>()
        for (network in cm.allNetworks) {
            val linkProperties = cm.getLinkProperties(network) ?: continue
            val caps = cm.getNetworkCapabilities(network) ?: continue
            val name = linkProperties.interfaceName ?: continue
            val element = javaInterfaces.find { it.name == name } ?: continue
            var dumpFlags = 0
            if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                dumpFlags = OsConstants.IFF_UP or OsConstants.IFF_RUNNING
            }
            if (runCatching { element.isLoopback }.getOrDefault(false)) {
                dumpFlags = dumpFlags or OsConstants.IFF_LOOPBACK
            }
            if (runCatching { element.isPointToPoint }.getOrDefault(false)) {
                dumpFlags = dumpFlags or OsConstants.IFF_POINTOPOINT
            }
            if (runCatching { element.supportsMulticast() }.getOrDefault(false)) {
                dumpFlags = dumpFlags or OsConstants.IFF_MULTICAST
            }
            items.add(NetworkInterface().apply {
                this.name = name
                index = element.index
                flags = dumpFlags
                runCatching { mtu = element.mtu }
                // constant/network.go iota: wifi=0 cellular=1
                // ethernet=2 other=3
                type = when {
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> 0
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> 1
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> 2
                    else -> 3
                }
                metered = !caps.hasCapability(
                    NetworkCapabilities.NET_CAPABILITY_NOT_METERED
                )
                dnsServer = StringListIterator(
                    linkProperties.dnsServers.mapNotNull {
                        it.hostAddress?.substringBefore('%')
                    }
                )
                gateway = StringListIterator(
                    linkProperties.routes
                        .filter { it.destination.prefixLength == 0 }
                        .mapNotNull { it.gateway }
                        .filterNot { it.isAnyLocalAddress }
                        .mapNotNull { it.hostAddress?.substringBefore('%') }
                )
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
