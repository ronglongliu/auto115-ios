# Auto115 1.0.1 · 离线验收记录

2026-12-20。本产物是**未安装到手机**的独立自动下载 dylib。未生成、修改或签名 IPA，也未改动现有插件安装。

## 1.0.1 增量（2026-12-20，待 iOS 26 真机复测）

- iOS 26 诊断反馈：从悬浮入口（App 已运行）打开可自动下载；从磁链中转跳转进入时诊断显示 `hook=OK, nav=1, entry=0, present=0`。说明加载到的云下载页 URL 已不是原始带参入口，或首个导航发生在钩子安装前。
- 1.0.1 在构造器内同步安装 `WKWebView -loadRequest:` 钩子（不再要求主线程再安装），并接受入口路径 `/lx` 与 `/lx/` 两种尾部形式。
- 增加 `PersonalCloud.SceneDelegate` 的 `scene:openURLContexts:` / `scene:willConnectToSession:options:` 及 AppDelegate `application:openURL:options:` 观察：仅当收到 `oof.disk://openurl/<合法空入口>` 时记录 12 秒一次性待命；115 随后无论把落地页改写成 `/lx/`（含丢 query）还是保留完整入口，都能在该 WebView 上建窗。普通打开 `/lx/`、无前置显式入口时仍不触发。
- 修复后复跑：双架构编译 + `qa/audit.py` 通过；Node/jsdom 自动逻辑 **59/59**；C 生命周期 **117,779 项**通过。新的跳转路径尚无 iOS 26 真机结果。
- 更新后的诊断版在 `shared/auto115/Auto115-diag-1.0.1/`，状态条新增 `ext`（armed / used-direct / used-landing）和 `open`（scheme://host/path + query 长度 + entry/landing 标志，不含 query 值）。


## 产物

- `dist/Auto115.dylib`：thin arm64（90,896 字节，SHA-256 `eb6e16fe80243c8435fe19bbae0318092bcb5c0ce766bb55b7d4484c8e6b9419`），推荐注入后重签。
- `dist/Auto115.fat.dylib`：arm64 + arm64e（205,584 字节，SHA-256 `ae471421077183e9aa89f9135e2973152b009d14d5ffc6b4c463c51841c2e933`）；arm64e 有 38 条认证重定位。最低 iOS 16.0，SDK 16.4。
- 依赖仅 `libSystem`、`libobjc`、`Foundation`、`UIKit`、`CoreGraphics`、`WebKit`。不申请 entitlement，不写日志或文件，不需要额外注入框架或配置文件。`ldid -Icom.auto115.inject` 是结构签名；安装前须由签名工具重签整个 App。
- 导入审计未发现系统剪贴板、网络或私有加载接口。核心只改 `WKWebView -loadRequest:` 一次，另一个副本按进程标记跳过。使用公开 Objective-C runtime 和 WKWebView 私有隔离世界的 `callAsyncJavaScript` 调用。

## 已验证

1. `python3 tools/build.py`：两个架构均用 clang-21/ld64 编译链接成功，ldid 签名通过。
2. `qa/audit.py`：两切片/薄文件与 Fat 的 Mach-O 结构有效，逐页 CodeDirectory 哈希通过；嵌入 JS 与 `src/auto.js` 一致，只包含自动粘贴与开始下载，不包含额外页面修改、配置或注入框架代码。
3. Node 22 / jsdom 26：自动网页逻辑回归 **59/59**（`qa/auto-dom.json`）。覆盖正常、异步显示、无 input 回填、失败/警告不重试、缺少票据、单条磁链校验、空/已有输入、手动操作、遮挡、离开、主动取消、取消测试。页面、来源与响应都是模拟；不能代替真机。
4. 独立 C 生命周期状态机：**117,779 项检查通过**（`qa/wake-state-result.txt`）。包含场景、2048 种布尔组合、操作序列；验证配置前后时序、后台等待、前台才提交、一次消费、离页/失效/取消后不能重放。C 测试与 native 共用 `WakeState.h`；AURL/AVisible 的门控未做完整原生模拟。
5. 本轮自动 JS 回归 **59/59**；页面、URL、后台与响应均由测试环境模拟。宿主身份按 `PersonalCloud` 识别，不锁定 Bundle ID，便于正常重签。

## 尚未验证

- 原始合法解密 IPA、注入工具、重签使用的证书均不在本次输入中；**没有生成或安装重签后的 IPA**，也不能用未解密 App Store IPA 直接注入加载。
- 未在新重签的免越狱 App 中验证 dylib 注入、签名兼容、启动、`loadRequest:` 钩子执行、真实冷启动/后台唤起或网页界面自动执行，也未验证任何新的云端下载任务。本独立包尚未进行这些真机验证。
- 真实系统可能限制注入后 entitlements 或签名工具替换签名；需要用户选定工具及合法 IPA 后测试。任何进一步上机或签名都不会在本次交付中自动发生。

本库注入即启用。若网站改版、按钮不唯一/被遮挡、候选不是单条有效 BTIH 磁链、已有输入或用户手动介入，则停止；不绕过验证码、会员或登录，不自动重试。日志已移除，排查只能通过注入工具/控制台或临时调试构建。
