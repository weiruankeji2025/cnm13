# cnm13 v0.3.1

威软科技多核心代理客户端，核心 sing-box v1.14.12（GPL-3.0，保留署名）。
本版合并 v0.3.0 全部功能（策略组/链式代理/自定义分流/持久化/Android 分架构 APK）+ 针对实测「速度上不来、开软件系统卡」的性能优化。

## 速度优化
- DNS 分流：国内域名走本地 DNS 直连解析（拿国内 CDN 就近 IP），其余走远程 DoH 经代理；此前全部域名经代理 DoH 解析，慢且国内站绕远路。
- prefer_ipv4：不再等 IPv6 超时拖慢连接。
- DNS 乐观缓存 + store_dns 落盘：重启后解析秒回。
- TCP Fast Open、域名嗅探（sniff）、节点域名本地解析。
- 规则集更新间隔 1 天 → 7 天，cache.db 放可写目录，少重复下载。

## 卡顿优化
- 核心日志 info → warn：不再每条连接/DNS 写一行日志洪流进界面。
- 界面不再每秒整页重绘，只刷新连接/流量卡；流量改 Clash API /traffic 流式推送，零轮询，不再每秒全量解析连接表。
- 测延迟限并发 8（此前全部节点同时连接）；子进程日志限流；HttpClient 复用。
- 系统代理绕过补全 localhost/127.*/<local>，本地流量不进代理。

## 附带修复
- Reality 节点没填 fp 时自动补 uTLS（此前整份配置被核心拒绝启动）。

## 下载
- Windows：cnm13-windows-x64.zip（解压运行，含 sing-box.exe）
- Android：cnm13-android-arm64-v8a.apk（绝大多数手机选这个）/ armeabi-v7a / x86_64

验证：核心单测 66/66、sing-box 配置校验 11/11、本地 VMess 链路 e2e 通过。
未测：Windows 真机速度与卡顿改善幅度待实测复测；本版仍非稳定版。
不卖节点、不内置订阅、不收集数据。GPL-3.0。
