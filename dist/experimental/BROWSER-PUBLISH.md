# 实验版发布说明（浏览器操作）

前提：v0.8.0 正式发布完成后再做，不要与正式版导入混在一起。
版本号不动，实验包单独 workflow + 单独 prerelease。

构建 #2 失败已修（2026-12-29）：`Multiple commands produce
'.../Release-iphoneos/.appex'`，根因扩展 target 的 PRODUCT_NAME
为空。重触发前须把本地新版 `add_packet_tunnel.rb` 覆盖仓内
`dist/experimental/add_packet_tunnel.rb`，并把新版
`ios-unsigned.yml` 覆盖 `.github/workflows/ios-unsigned.yml`
（多了 PRODUCT_NAME 诊断输出与 PlugIns/PacketTunnel.appex
硬校验，缺失直接失败不再假成功）。

构建 #5 失败已修（2026-12-29）：Runner 与 PacketTunnel 因
[CP] Embed Pods Frameworks 循环依赖。重触发前须覆盖仓内
`dist/experimental/add_packet_tunnel.rb` 与
`.github/workflows/ios-unsigned.yml` 两文件（新版 Podfile 只挂
Runner、pod install 后重跑注入脚本重排 Embed App Extensions
阶段并剥离扩展的 [CP] 阶段/反向依赖）。

1. 把 `dist/experimental/ios-unsigned.yml` 内容新建为仓库
   `.github/workflows/ios-unsigned.yml` 并提交；
   `ohos-source-check.yml` 同理新建
   `.github/workflows/ohos-source-check.yml`。
   （`add_packet_tunnel.rb`、`README-EXPERIMENTAL.md` 随源码
   在 `dist/experimental/`，确认已在仓内。）
2. Actions 页手动运行 `ios-unsigned`，先不勾
   publish_prerelease；三步重点看：AppDelegate 锚点、
   PacketTunnel target 注入、未签名构建。失败把日志要点
   回传修脚本，不要反复盲重试。
3. 成功后核 artifact `cnm13-ios-unsigned.ipa` 大小与
   PlugIns 含 PacketTunnel.appex（日志有警告即扩展没嵌入，
   停下报告）。
4. 再运行一次并勾 publish_prerelease，或手动建 prerelease
   `experimental` 上传 IPA；**不要设 Latest、不要动正式版
   Release**。标题注明实验版与连不上节点的限制。
5. 鸿蒙不出 CI 包：HAP 等本地 DevEco 自签名打包后手动
   上传同一 prerelease；`ohos-source-check` 只验源码完整。
6. README 实验版章节已在主 README，发布后核仓库主页显示。
   不发 NodeSeek/邮箱（除非用户另行批准）。
