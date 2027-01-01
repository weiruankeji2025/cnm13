# cnm13 v1.1.1 — 安卓连接失败紧急修复（招募复测）

## 修复
- 安卓「绕过大陆/规则」模式点连接报「移动核心启动失败：start router: initialize rule-set geosite-cn/geoip-cn 拉 raw.githubusercontent .srs 时 no available network interface」。
- 根因：远程规则集在 TUN/代理起来前经 detour 拉 GitHub，安卓平台接口未就绪/国内拉不到，核心初始化直接失败。
- 修法：geosite-cn.srs、geoip-cn.srs、geosite-category-ads-all.srs 随包内置（SagerNet 官方 rule-set，共约 108KB），启动前释放到应用目录并校验，配置改 local 类型 rule_set，启动零网络依赖。Windows 桌面端同修。
- 兜底：规则集文件缺失/损坏时降级全局模式照常连接并提示，不再直接连接失败。

## 下载
- Android arm64（绝大多数手机）：cnm13-android-arm64-v8a.apk
- Android armeabi-v7a / x86_64：老 32 位机 / 模拟器
- Windows 安装包：cnm13-setup-v1.1.1.exe（附 .sha256，未签名）
- Windows 绿色包：cnm13-windows-x64.zip

## 未真机验证（如实）
- 安卓连接修复待真机复测，欢迎反馈（系统版本/模式/节点协议）。
- M 混搭版三端真机效果、鸿蒙未编译。
