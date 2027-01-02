#!/usr/bin/env python3
"""把 flutter create 生成的 Android 工程改成 cnm13 VPN 工程。

- AndroidManifest: INTERNET / 前台服务 / 通知权限 + Cnm13VpnService 声明
- build.gradle(.kts): 依赖 libs/libbox.aar，minSdk 至少 24
- libs/libbox.aar: 裁掉用不上的 ABI 原生库（见 prune_libbox_aar）
在仓库根目录运行；幂等，重复运行不重复插入。
"""
import pathlib
import re
import sys
import zipfile

root = pathlib.Path.cwd()
manifest = root / "android/app/src/main/AndroidManifest.xml"
text = manifest.read_text()

permissions = [
    "android.permission.INTERNET",
    "android.permission.ACCESS_NETWORK_STATE",
    # API 28-30 requestNetwork 需要，否则默认网络监听抛 SecurityException
    "android.permission.CHANGE_NETWORK_STATE",
    "android.permission.FOREGROUND_SERVICE",
    # Android 14+：specialUse 类型必须配此权限，否则 startForeground
    # 抛 SecurityException/MissingForegroundServiceTypeException 闪退
    # （2027-01-01 用户真机点连接闪退根因，对照官方 SFA/ToyVpn 声明）。
    "android.permission.FOREGROUND_SERVICE_SPECIAL_USE",
    "android.permission.POST_NOTIFICATIONS",
    # 电池优化豁免申请（对照 SFA manifest）：无此权限无法弹
    # ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS，后台易被冻结/杀。
    "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
]
for perm in permissions:
    if perm not in text:
        text = text.replace(
            "<application",
            f'    <uses-permission android:name="{perm}" />\n    <application',
            1,
        )

if "Cnm13VpnService" not in text:
    service = """        <service
            android:name=".Cnm13VpnService"
            android:exported="false"
            android:foregroundServiceType="specialUse"
            android:permission="android.permission.BIND_VPN_SERVICE">
            <intent-filter>
                <action android:name="android.net.VpnService" />
            </intent-filter>
            <property
                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="vpn" />
        </service>
    </application>"""
    text = text.replace("</application>", service, 1)
# 包可见性（v1.1.9 微信、v1.1.10 国内应用名单）：Android 11+
# 无 queries 时 addDisallowedApplication 抛 NameNotFound，
# 排除静默失效；package_name 路由规则的 findConnectionOwner
# 同样需要包可见性。名单必须与 lib/ui/core_bridge.dart 的
# domesticBypassPackages 同步。
DOMESTIC_BYPASS_PACKAGES = [
    "com.tencent.mm",
    "com.tencent.mobileqq",
    "com.tencent.tim",
    "com.tencent.wework",
    "com.eg.android.AlipayGphone",
    "com.taobao.taobao",
    "com.jingdong.app.mall",
    "com.xunmeng.pinduoduo",
    "com.sankuai.meituan",
    "tv.danmaku.bili",
    "com.ss.android.ugc.aweme",
    "com.autonavi.minimap",
    "com.baidu.BaiduMap",
    "com.netease.cloudmusic",
    "com.sina.weibo",
    "com.xingin.xhs",
    "com.zhihu.android",
    "com.MobileTicket",
    "com.alibaba.android.rimet",
    "com.unionpay",
]
missing = [pkg for pkg in DOMESTIC_BYPASS_PACKAGES if pkg not in text]
if missing:
    queries = "    <queries>\n" + "".join(
        f'        <package android:name="{pkg}" />\n' for pkg in missing
    ) + "    </queries>\n    <application"
    text = text.replace("<application", queries, 1)
manifest.write_text(text)
print("manifest patched")

gradle_kts = root / "android/app/build.gradle.kts"
gradle_groovy = root / "android/app/build.gradle"
if gradle_kts.exists():
    g = gradle_kts.read_text()
    if "libbox.aar" not in g:
        g = g.rstrip() + '\n\ndependencies {\n    implementation(files("libs/libbox.aar"))\n}\n'
    # minSdk 至少 24（libbox 主 AAR 要求）
    g = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", g)
    gradle_kts.write_text(g)
    print("build.gradle.kts patched")
elif gradle_groovy.exists():
    g = gradle_groovy.read_text()
    if "libbox.aar" not in g:
        g = g.rstrip() + "\n\ndependencies {\n    implementation files('libs/libbox.aar')\n}\n"
    g = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 24", g)
    gradle_groovy.write_text(g)
    print("build.gradle patched")
else:
    sys.exit("找不到 android/app/build.gradle(.kts)")

# ---- libbox AAR 原生库裁剪（APK 瘦身，v0.3.0）----
# 背景：gomobile 构建的 libbox AAR 含 arm64-v8a / armeabi-v7a /
# x86 / x86_64 四个 ABI 的 libgojni.so，通用包把四份都打进去，
# v0.2.2 APK 约 280MB 主因在此。CI 已改 --split-per-abi 分包，
# 每个 APK 只含本 ABI 的 .so；这里再补一刀：
# - jni/x86（32 位 x86）：Flutter 无此引擎目标、CI 也不出该架构包，
#   这份 .so 永远用不上，从 AAR 里删掉，通用包/误打包也不再带它。
# - 只保留下面三个与 CI --target-platform 一致的 ABI，其余一律裁。
# 为什么不在 gradle 里加 ndk abiFilters：它与 --split-per-abi 生成的
# splits.abi 配置冲突，AGP 报 "Conflicting configuration ... in ndk
# abiFilters cannot be present when splits abi filters are set"，
# 构建直接失败。分包本身已按 ABI 拆 .so，abiFilters 无额外收益。
# 未做 R8 minify/shrinkResources：libbox 经 JNI/反射调用，keep 规则
# 未真机验证前不开，避免瘦身把核心弄崩；.so 本身不受 R8 影响。
KEEP_ABIS = {"arm64-v8a", "armeabi-v7a", "x86_64"}


def prune_libbox_aar(aar: pathlib.Path) -> None:
    if not aar.exists():
        print(f"警告: {aar} 不存在，跳过 AAR 裁剪")
        return
    with zipfile.ZipFile(aar) as zin:
        entries = zin.infolist()
        drop = [
            e for e in entries
            if e.filename.startswith("jni/")
            and len(e.filename.split("/")) > 2
            and e.filename.split("/")[1] not in KEEP_ABIS
        ]
        if not drop:
            print("libbox.aar 无可裁剪 ABI，原样保留")
            return
        dropped_bytes = sum(e.file_size for e in drop)
        drop_names = {e.filename for e in drop}
        tmp = aar.with_suffix(".aar.tmp")
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
            for e in entries:
                if e.filename in drop_names:
                    continue
                # 保留原始压缩方式（.so 在 AAR 里通常已压缩或存储，
                # 照抄 compress_type 避免无谓重压/膨胀）。
                info = zipfile.ZipInfo(e.filename, date_time=e.date_time)
                info.compress_type = e.compress_type
                info.external_attr = e.external_attr
                zout.writestr(info, zin.read(e.filename))
    tmp.replace(aar)
    for e in drop:
        print(f"libbox.aar 裁掉 {e.filename} ({e.file_size} bytes)")
    print(f"libbox.aar 共裁掉 {len(drop)} 个文件、{dropped_bytes} bytes（未压缩口径）")


prune_libbox_aar(root / "android/app/libs/libbox.aar")
