# cnm13 v1.1.2 浏览器执行简报

背景：v1.1.1 guo 真机假连接（已连接、网页不通、探活失败、流量 0）。
v1.1.2 修 TUN 转发链（默认路由/DNS 兜底、默认接口监控对齐 SFA、
本地 DNS 直连、stack system、连接后自检），代码已推 main 后 CI 构建。

## 步骤
1. 盯 build workflow 最新 run 三 job 全绿（核心单测/Windows/Android），记 run_id。
2. 上传 dist/v1.1.2/release-v112.yml 到 .github/workflows/release-v112.yml
   （run_id 默认值改成全绿 run_id），手动运行盯绿。
3. 核实 Release v1.1.2 Latest 6 资产：
   https://github.com/weiruankeji2025/cnm13/releases/tag/v1.1.2
   安卓 arm64 直达（立刻推 guo 复测：连接后看自检、打开网页、探活、流量）：
   https://github.com/weiruankeji2025/cnm13/releases/download/v1.1.2/cnm13-android-arm64-v8a.apk
4. 网站同步：weiruan.org 文章 992 升 v1.1.2 换 cover-v112.png、
   横幅 WPCode #1126/#1127、cnmdnews WPCode 10179、导航站 hero 升 v1.1.2，
   全部匿名验证。不发 NodeSeek。
