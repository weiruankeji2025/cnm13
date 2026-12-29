# cnm13 v0.8.5 — 全面审计修复

针对真机反馈五项问题逐项查根因修复。

## 托盘点不动（根因坐实）
- tray_manager 0.5.3 的 Windows 原生在松开鼠标时发的事件名是
  onTrayIconMouseDown / onTrayIconRightMouseDown，v0.8.3 监听的
  MouseUp/RightMouseUp 在 Windows 上永远不触发。
- 托盘图标传的是相对路径，原生 LoadImage 按当前目录找文件，
  找不到图标。改绝对路径 exe/data/flutter_assets/assets/logo.ico，
  文件不存在时界面明示失败原因且不拦截关窗（不会藏窗口找不回）。

## 再次双击 exe 像闪退
- 单实例改命名事件唤醒：第二进程 SetEvent，首个实例等待
  isolate 收到后把窗口恢复前台；FindWindow 兜底；
  全部失败弹窗说明去托盘打开，不再无声退出像闪退。

## 内存占用
- 图片缓存封顶 16MB（默认 100MB），1024px logo 按显示尺寸解码。
- 藏到托盘时 EmptyWorkingSet 释放工作集，任务管理器数字明显下降。
- 说明：Flutter Windows 桌面基线本身约 120–180MB（引擎+GPU+Dart），
  连接后 sing-box/Xray 是独立子进程另计。

## 导入导出
- 新增「文件导入」（txt/json/yaml/备份文件，智能识别）与
  「导出到文件」（全部节点链接存 txt，可再导入）。
- 订阅拉取带 User-Agent + 20 秒超时，失败明确报错不转圈。
- 剪贴板导入/导出、二维码、加密备份保留。

## 同步状态看得清
- 侧栏常驻同步状态：待同步 / 同步中 / 已同步到云端+时间 /
  同步失败原因；添加节点后自动同步成功或失败都有提示。
- 设置页「查看同步日志」，日志落盘 cnm13-sync-log.txt。

## 验证
- 核心单测 165/165（新增导入导出往返 5 项：导出再导入、
  base64 订阅、剪贴板识别、备份 JSON 往返、二维码链接解析）。
- UI 测试 11/11，flutter analyze 改动文件无错误。
- CI 三 job 全绿后发布；托盘单击/右键、双击唤醒、内存数字
  需 Windows 真机复测，未真机验证。

下载：Windows zip / 安卓 arm64 / armeabi-v7a / x86_64 分架构 APK。
威软科技制作，核心 sing-box（GPL-3.0）+ Xray-core（MPL-2.0）。
