# cnm13 v0.8.2 — 账号同步 405 + 托盘点不开修复

修复真机反馈：已登录账号点「立即同步」报
「同步服务器错误（405）」，节点一直同步不上去；
最小化进托盘后单击/双击/右键全无反应。

## 修复

- 根因：客户端同步接口用 https://weiruan.org/?rest_route=...
  形式，同步上传是 PUT、注销账号是 DELETE，而站点 nginx
  对根路径 / 只放行 GET/POST，PUT/DELETE 被 nginx 直接
  405 拦下、根本进不了 WordPress（注册/登录/拉取是
  POST/GET，所以能登录、只有上传失败）。
- 客户端接口改走
  https://weiruan.org/index.php/wp-json/cnm13-sync/v1，
  实测 PUT/DELETE 该形式正常进 WordPress。
- 服务端插件无需改动；已注册账号不用重注册，升级后
  直接点「立即同步」即可。
- 托盘根因：管理员运行时 Windows UIPI 拦截 Explorer 投递的
  托盘回调消息（同进程隐藏命令能到、点击到不了），已用
  ChangeWindowMessageFilterEx 放行回调消息，管理员与普通
  启动都可单击恢复、右键出菜单。
- Xray 双核心、账号同步零知识加密等全部保留。

## 验证

- 核心单测 143/143（新增默认接口地址回归测试 1 项）。
- 线上接口实测：PUT /?rest_route=/cnm13-sync/v1/blob 回
  nginx 405；PUT /index.php/wp-json/cnm13-sync/v1/blob
  正常进 WP（未登录回 401）。真机同步待用户复测。

下载：Windows zip / 安卓 arm64 / armeabi-v7a / x86_64 分架构 APK。
威软科技制作，核心 sing-box（GPL-3.0）+ Xray-core（MPL-2.0）。
