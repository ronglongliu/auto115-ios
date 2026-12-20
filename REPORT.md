# Auto115 1.0.3 · 离线验收记录

2026-12-20。本产物是**未安装到手机**的独立自动下载 dylib。未生成、修改或签名 IPA，也未改动现有插件安装。

## 1.0.2 → 1.0.3 增量（2026-12-20，待 iOS 26 真机复测）

- 用户反馈（iOS 26）：1.0.2 第一条（冷启动 App 后）可以跳转自动，后续再跳转不再自动；另外 `ed2k://|file|` 开头的链接不会自动粘贴。
- 后续跳转不自动的理论修复：
  - 1.0.2 的去重条件 `ASubmitted && 同 URL hash && 12 s` 对固定空入口（`taskdg=1&url=`，每次跳转 URL 相同）会拦住后续跳转；现在只在同一次捕获仍存活（`AState.present`）时抑制 115 内部重复加载；SceneDelegate/AppDelegate 的入口观察会重置去重状态。
  - 入口窗口（12 s）只在捕获成功后消费，不再被先到的无关导航提前清零。
  - 新增 `-[WKWebView reload]` / `-[WKWebView reloadFromOrigin]` 观察：App 已运行时 115 对相同 URL 可能返回 reload 而不调用 `-loadRequest:`。
  - 新增可见 `WKWebView` 扫描 `AProbe`：入口窗口期间及 App 激活后定时（0.15/0.40/0.80/1.30/2.00/3.00 s）查找处于入口 URL 或落点 URL 的可见 WebView 并建立一次捕获，覆盖「已存在页面被直接重用 / 网页内路由」不触发 `-loadRequest:` 的路径。未在入口窗口内时只接受新的入口 URL 或正在加载的导航，不重复触发旧页面。
  - 空 `url=` 查询参数对 `nil` / 空串都按空入口处理，避免 iOS 26 解析差异。
- ed2k 支持：
  - `src/auto.js` 新增 `validEd2k`：`ed2k://|file|文件名|字节数|32位十六进制MD4|/`，可选 `|h=<32位AICH>|/` 与 `|sources,<地址列表>|/`；要求单条、长度 ≤ 8192、无控制/零宽字符、文件名非空 ≤ 600 字符。`validLink` 统一接受 `magnet:` 与 `ed2k:`；`pageOK()`、候选校验与失败码（`invalid_link`）均已更新。
  - `src/Auto115.m`：`ALinkValue` 允许 `url=` / `mag=` 查询值为 `magnet:` 或 `ed2k:`（含百分号编码前缀）；`/lx` 路径、`taskdg=1`、空 `url=` 等门控不变。
- 其余行为不变：仅一种候选、一次尝试、不重试；不读剪贴板、不写输入框、不调用网络或日志；不使用同步 WebKit 回调。

## 产物

- `dist/Auto115.dylib`：thin arm64（107,792 字节，SHA-256 `be84f980b5ea53c8443eeb4e8db0085dcc64fdb764456929b64cc0b201b066dc`），推荐注入后重签。
- `dist/Auto115.fat.dylib`：arm64 + arm64e（238,864 字节，SHA-256 `b04cb8e69ffce9280c90f5beac097de639dfc3b6391cf37b33dc2819b74763d8`）；arm64e 有认证重定位。最低 iOS 16.0，SDK 16.4。
- 依赖仅 `libSystem`、`libobjc`、`Foundation`、`UIKit`、`CoreGraphics`、`WebKit`。不申请 entitlement，不写日志或文件，不需要额外注入框架或配置文件。`ldid -Icom.auto115.inject` 是结构签名；安装前须由签名工具重签整个 App。
- 导入审计未发现系统剪贴板、网络或私有加载接口。核心改 `WKWebView -loadRequest:` 一次，并按需观察 `reload`/`reloadFromOrigin`；另一个副本按进程标记跳过。使用公开 Objective-C runtime 和 WKWebView 私有隔离世界的 `callAsyncJavaScript` 调用。

## 已验证（离线）

1. `AUTO_TC=/tmp/lx115tc python3 tools/build.py`：两个架构均用 clang-21/ld64 编译链接成功，ldid 签名通过。`dist/BUILD.json` version `1.0.3`，源码输入哈希一致。
2. `PYTHONPATH=tools python3 qa/audit.py`：两切片/薄文件与 Fat 的 Mach-O 结构有效，逐页 CodeDirectory 哈希通过；嵌入 JS 与 `src/auto.js` 一致。3 条 PASS。
3. Node 22 / jsdom 26：自动网页逻辑回归 **71/71**（`qa/auto-dom.json`）。在原有 59 项上新增：ed2k 基础/带 sources/带 AICH 成功，ed2k `url=` / `mag=` 入口页面识别，7 种非法 ed2k 拒绝（失败码 `invalid_link`）。页面、来源与响应都是模拟；不能代替真机。
4. 独立 C 生命周期状态机：**117,779 项检查通过**（`qa/wake-state-result.txt`）。`WakeState.h` 与 1.0.2 相同；C 测试与 native 共用该头文件。AURL/ALinkValue/AVisible/AProbe 的门控未做完整原生模拟。

## 尚未验证

- 原始合法解密 IPA、注入工具、重签使用的证书均不在本次输入中；**没有生成或安装重签后的 IPA**，也不能用未解密 App Store IPA 直接注入加载。
- 未在新重签的免越狱 App 中验证 dylib 注入、签名兼容、启动、`loadRequest:`/`reload` 钩子执行、冷启动/后台唤起/多次跳转的自动执行，也未验证任何新的云端下载任务。1.0.2/1.0.3 的 iOS 26 行为均为理论修复后的离线验证；真机复测由用户进行。
- `ed2k://|file|` 候选只验证了 JS 侧格式与现有 115 页面结构假定的匹配；115 网页是否以同样 DOM 展示 ed2k 候选未在真机验证。

本库注入即启用。若网站改版、按钮不唯一/被遮挡、候选不是单条有效 `magnet:`/`ed2k:` 链接、已有输入或用户手动介入，则停止；不绕过验证码、会员或登录，不自动重试。日志已移除，排查只能通过注入工具/控制台或临时调试构建。
