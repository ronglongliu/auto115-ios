# Auto115 1.0.3 · 115 自动贴入并开始下载（免越狱注入 dylib）

只做一件事：`115` 收到指定的云下载入口后，等网页自己弹出「剪切板链接」提示，自动点「粘贴」、核对填入的是同一条链接，然后点一次「开始下载」。链接支持 `magnet:?…` 与 `ed2k://|file|…|/` 两种。只包含自动粘贴和开始下载，不包含页面修改、探针、日志、设置页或额外任务接口。

## 成品

| 文件 | 用途 | SHA-256 |
|---|---|---|
| `dist/Auto115.dylib` | **推荐**，thin arm64，用于 IPA 注入和重签 | `70858718ae400c82cb9bddc9a56d6c5aac87b5367f2c609738f38cbe8fe7363f` |
| `dist/Auto115.fat.dylib` | arm64 + arm64e 双架构，注入工具支持 fat dylib 时可选 | `db0630db9927945a1d1ade31ecc06a94eb220b06f90e61ed0f9a609eb4bd7070` |

ad-hoc 签名仅用于校验二进制结构。**必须使用你选择的注入/重签方式把 dylib 和整个 IPA 一起重新签名**，再把重签后的 IPA 安装到免越狱设备。本产物不是可直接安装的 IPA；没有把它安装到手机，也没有发布修改后的 115 App。

## 1.0.3 修复

- **后续（App 已运行）跳转不自动**：
  - 入口钩子原本只观察 `WKWebView -loadRequest:`；App 已运行时 115 可能直接重用已打开的 `/lx` 页、调用 `reload` 或在网页内路由。新增 `-reload` / `-reloadFromOrigin` 观察。
  - 从 SceneDelegate/AppDelegate 收到入口 URL 后，在 12 秒窗口内以及 App 激活后定时扫描可见 `WKWebView`；URL 为入口页或落点页即可建立一次捕获，不再依赖一次新的 `-loadRequest:`。
  - 固定空入口（`taskdg=1&url=`）每次跳转 URL 相同：现在只在同一次捕获仍然存活时抑制 115 内部重复加载；回到 App 后再次跳转会重新开始一次。已用外部入口窗口只在捕获成功后消费。
  - 查询里 `url=` 为空时对 `nil`/空串都按空入口处理。
- **ed2k 链接不自动粘贴**：网页脚本的候选校验新增 `ed2k://|file|文件名|字节数|32位MD4|/`（可选 `h=<AICH>` 与 `sources,…` 字段），与 `magnet:` 一样要求单条、完整合法；原生入口 URL 的 `url=`/`mag=` 也接受 ed2k 前缀。

## 使用方式

1. 使用**你有权修改和重签**的 IPA，例如从自己的 App 解密得到的 IPA 或自有签名包。App Store 直接下载的加密 App 不能只在可执行文件里加一个加载命令就运行，需先得到合法解密版本。本次未提供或生成 IPA，也未接触原 App。
2. 在免越狱注入/签名工具里给目标 App 注入 `Auto115.dylib`（加入 App 的 `Frameworks` 并让主程序加载它），然后重新签名整个 IPA。选 arm64 成品最稳妥；若工具明确支持多架构 dylib，再选 fat 版。需要 iOS 16.0 或更新系统。
3. 安装并打开重签后的「115生活」或「115」。dylib 只验证主程序是 `.app` 且可执行文件名为 `PersonalCloud`；它**不绑定原 Bundle ID**，所以换签名 Bundle ID 也能加载。如果未来 App 更改主可执行名，dylib 会保持不激活。
4. 由其他 App 或系统入口打开以下任一入口（`/lx` 与 `/lx/` 均可，磁链或 ed2k 也可以在入口查询里，或在剪贴板里由网页读取）：

   - `oof.disk://openurl/http://115.com/lx?taskdg=1&url=`（空 `url=`，剪贴板已有单条链接）
   - `https://115.com/lx?taskdg=1&url=<magnet 或 ed2k>`
   - `https://115.com/lx?taskdg=1&mag=<magnet 或 ed2k>`
   - `https://115.com/lx?mag=<magnet 或 ed2k>`

   只在刚才的入口打开的网页里工作；普通打开 `/lx/`、旧页面里的剪切板提示不自动提交。页面弹出「剪切板链接」提示后，由网页自己读取剪贴板；识别到单条有效 `magnet:` 或 `ed2k://|file|…` 候选后自动点「粘贴」和一次「开始下载」。不校验剪贴板内容是否来自本次跳转，可能提交旧磁链，并可能产生真实下载任务。

5. 不支持或未满足条件时让行：没有弹窗、输入已非空、用户已操作、页面或按钮被遮挡、手动 / App 退后台或离开目标页都会停止。最长窗口 12 秒，每个入口最多一次确认，不自动重试。冷启动和后台唤起会等待前台，不会在后台自动点。

## 卸载与注意

- 卸载：关掉重签后的 App 并安装原来的签名 IPA，或去掉 dylib 后重新注入签名；不要在运行中覆盖 IPA 内的库。
- 如已经注入其他自动提交插件，请不要同时注入，否则会叠加操作。本库不包含额外的页面修改功能。
- no-jailbreak 安装仍依赖系统可接受的签名方式；免费个人签名过期后需按工具说明续签。签名、Apple ID 或 IPA 不包含在交付物里。

## 实现

- `src/Auto115.m`：启动时同步安装 `WKWebView -loadRequest:` 钩子（以及 `reload` / `reloadFromOrigin` 观察），并接收 `SceneDelegate`/AppDelegate 的 `oof.disk://openurl/` 原始入口；在导航前捕获指定的入口导航，或在 12 秒入口窗口内由可见 `WKWebView` 扫描建立捕获（覆盖 App 已运行时的页面重用 / 网页内路由）。`WKContentWorld` 私有世界执行自动操作；前台、可见性、WebView 唯一性、时间窗和一次性消费门控。不读文件，不调用系统剪贴板、网络或日志 API。
- `src/auto.js`：点击网页「粘贴」和「开始下载」；对 H5 控件结构、`magnet:` / `ed2k://|file|…` 链接合法性、回填一致性和失败提示做边界检查；失败或未知不重试。
- `src/WakeState.h`：冷启动/后台等待状态机。后台捕获可等前台，新派发后失去前台则取消并禁止重放。
- 库内自带嵌入式脚本，不需要再安装 JS 文件。没有配置文件：注入即启用，移除/重签去掉即停用。

本地复建所需 clang-21/ld64/ldid/SDK、Apple 框架桩工具及 Node/jsdom 均由外部提供，没有打入交付包。构建：`AUTO_TC=<toolchain> python3 tools/build.py`；静态审计：`PYTHONPATH=tools python3 qa/audit.py`；自动操作测试：`NODE_PATH=<jsdom目录> node qa/auto-dom.cjs`。`qa/build.log` 是构建输出，`dist/BUILD.json` 是编译器/切片/输入校验和。

详细验收范围和未验证边界见 [REPORT.md](REPORT.md)。
