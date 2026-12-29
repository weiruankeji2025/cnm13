#!/usr/bin/env python3
"""把 flutter create 生成的 Android 工程改成 cnm13 VPN 工程。

- AndroidManifest: INTERNET / 前台服务 / 通知权限 + Cnm13VpnService 声明
- build.gradle(.kts): 依赖 libs/libbox.aar，minSdk 至少 24
在仓库根目录运行；幂等，重复运行不重复插入。
"""
import pathlib
import re
import sys

root = pathlib.Path.cwd()
manifest = root / "android/app/src/main/AndroidManifest.xml"
text = manifest.read_text()

permissions = [
    "android.permission.INTERNET",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.FOREGROUND_SERVICE",
    "android.permission.POST_NOTIFICATIONS",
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
                android:value="VPN proxy core" />
        </service>
    </application>"""
    text = text.replace("</application>", service, 1)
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
