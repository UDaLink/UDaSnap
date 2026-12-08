# UDaSnap

**截图即用。**  
**Capture. Understand. Use.**

UDaSnap 是一个 macOS 菜单栏截图工具。框选、标注、贴图、滚动长图、OCR、AI 理解与翻译，都在同一条从屏幕到结果的链路里完成。

当前版本：`2.0.2` / build `25`。

![platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)
![swift](https://img.shields.io/badge/Swift-6-orange)
![license](https://img.shields.io/badge/license-MIT-blue)

## 为什么是“截图即用”

截图不该停在“保存到桌面”。UDaSnap 把截图之后最常用的动作直接接到选区松手的那一刻：

- 需要参考图：框选后变成始终置顶、可拖动、可缩放的浮窗。
- 只需要一张图：框选后复制到剪贴板并保存，鼠标旁闪一下提示，屏幕右下角出现可操作的缩略图。
- 需要某个窗口：点选窗口，连阴影一起截下来。
- 需要一整页：框选可滚动区域，自动滚动并拼接成长图。
- 需要文字：框选文字区域，Vision 在本机识别成可编辑文本。
- 需要圈重点或遮挡隐私：框选后直接在冻结屏幕上画框、箭头、文字、序号、马赛克，画完再保存、贴图或进编辑器。
- 需要理解或翻译：把截图交给可配置的 OpenAI 兼容接口，左图右文，继续追问。

## 功能

- **五种热键入口**：立即截图、立即贴图、全屏截图、窗口截图、滚动截图；OCR、AI 分析、截图并翻译从菜单栏进入；“框选截图”和“标注截图”已从菜单栏移除。
- **立即截图图标工具栏**：框选后保留选区与八个缩放点，选区外是单行纯图标工具栏：矩形、椭圆、箭头、文字、序号、画笔、高亮、马赛克、模糊、色块、样式、贴图、滚动截图、全屏截图、应用窗口截图、在编辑器中打开、取消、保存；按钮悬停显示名称；箭头工具与其它图标同宽且不铺底色，悬停 1 秒后出现与操作条图标同尺寸的竖排三行箭头选项（直箭头、渐宽箭头、尺寸标注箭头），三行紧挨，带与操作条一致的圆角底色，没有文字。样式面板提供 8 色、2/4/7/12/20 线宽和文字 12/14/18/24/36/48 字号；全屏截图悬停可选常用比例、常用尺寸或自定义输出像素，常用比例以当前选区短边为基准，长边等比扩展并居中。
- **就地标注**：选中工具后直接在冻结屏幕选区内绘制，不再先进入编辑器；对象可选中、移动、八手柄缩放、`Delete` 删除，`⌘Z` / `⌘⇧Z` 撤销重做；保存和贴图按原始像素烘焙，全屏扩展保留标注。
- **标注编辑器**：可从截图缩略图、贴图左下角或立即截图工具栏的“在编辑器中打开”进入；矩形、椭圆、箭头、直线、文字、序号、画笔、高亮、马赛克、模糊、色块、裁剪，支持撤销/重做、旋转与翻转；可同时打开多个标注窗口，分别编辑不同截图。
- **标注输出**：点“完成”复制并保存一张最终 PNG；点“贴图”再生成始终置顶的浮窗。隐私遮挡在导出时烘焙进像素，不保留遮挡下的原内容。
- **截图缩略图**：框选保存、窗口截图、全屏截图保存后，屏幕右下角出现系统风格缩略图；约 5 秒淡出，悬浮暂停并显示四角删除 / 关闭 / 在 Finder 打开 / 贴图；点图主体进入标注，多张向上堆叠。
- **框选即贴 / 即存 / 即滚 / 即文字 / 即 AI / 即翻译**：拖出选区，松手即进入对应结果，不需要再点一次“开始”。
- **贴图浮窗**：始终置顶、跨桌面、8 向缩放、滚轮缩放；悬浮显示浅色四角删除 / 关闭 / 标注 / 在 Finder 打开，移出即淡出；右侧外部居中提供浅色半透明蒙版，蒙版上为深色左对齐文字“文字提取（OCR）/ AI 分析 / 立即翻译”，离开贴图与选项后淡出。
- **滚动长图**：可从菜单、热键或立即截图工具栏进入；自动滚动、手动接管、拼接后弹出可缩放预览。
- **本地 OCR**：使用 macOS Vision，识别结果可编辑、可复制；支持智能合并视觉换行。
- **AI 双模式**：文字提取与内容理解，各自缓存结果、上一版与对话；SSE 流式回答可停止。
- **逐段翻译**：源语言自动检测，目标语言可选简中 / 繁中 / 英 / 日 / 韩；原文与译文交错显示。
- **统一偏好设置**：AI、快捷键、隐私与数据三页；五个热键均可重录，支持强力模式。标注不占热键。
- **隐私默认本地**：截图、滚动拼接、OCR 默认不联网；只有主动触发 AI 才发送到你配置的接口。
- **无遥测**：不收集统计、不上报崩溃、不自动检查更新、不投放广告。

三种箭头（自上而下）：直箭头、渐宽箭头（默认）、尺寸标注箭头。

![UDaSnap 箭头形状](docs/images/arrow-styles.png)

![UDaSnap 标注编辑器](docs/images/annotation-editor.png)

![UDaSnap 偏好设置：快捷键页](docs/images/preferences-shortcuts.png)

更完整的功能说明见 [docs/USAGE.md](docs/USAGE.md)。

## 系统要求

| 项 | 要求 |
|---|---|
| 系统 | macOS 14 (Sonoma) 及以上 |
| 架构 | Universal（arm64 + x86_64）；Apple Silicon 已实测，Intel 未实机验证 |
| 工具链 | Xcode Command Line Tools（`xcode-select --install`）或完整 Xcode |
| 权限 | 屏幕录制必需；辅助功能仅“强力模式”和滚动自动滚动需要 |
| 网络 | 可选，仅 AI 功能需要访问你配置的接口 |

## 安装

UDaSnap 通过 GitHub 分发，不发布 Mac App Store 版本。发布工作流已支持 Apple Developer ID 签名、hardened runtime 和公证；在仓库配置证书与公证凭据之前，`2.0.2` 仍由本机 ad-hoc 构建、未签名未公证，只适合愿意自行评估风险的用户。

### A. 从源码构建（推荐）

```bash
git clone https://github.com/UDaLink/UDaSnap.git
cd UDaSnap

bash ./build.sh            # 产物：dist/UDaSnap.app
bash ./build.sh install    # 安装到 /Applications/UDaSnap.app
```

构建脚本默认 ad-hoc 签名，适用于本机开发与自用。若你已有固定签名证书，可显式传入：

```bash
SIGN_IDENTITY="Your Codesigning Identity" bash ./build.sh install
```

做分发构建时，必须指定 Developer ID 并打开失败保护；身份不存在时脚本会直接失败，不会静默回退到 ad-hoc：

```bash
SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" REQUIRE_SIGNING=1 bash ./build.sh
NOTARY_PROFILE="UDaSnap Notary" bash ./scripts/notarize.sh dist/UDaSnap.app
PACKAGE_LABEL=notarized bash ./scripts/package.sh
```

Developer ID 身份会自动使用 `--options runtime --timestamp`。公证凭据的 `notarytool store-credentials` 配置方法见 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#发布签名与公证)。

首次运行请在“系统设置 → 隐私与安全性 → 屏幕录制”中允许 UDaSnap，然后重新打开应用。

### B. 预编译包

`2.0.2` 的预编译包与 `SHA256SUMS.txt` 见 [Releases](https://github.com/UDaLink/UDaSnap/releases)。该包是 ad-hoc 签名的 Universal 构建，**未使用 Apple Developer ID 签名、未公证**，`spctl` 会拒绝它，Gatekeeper 可能阻止首次打开；首次打开需右键选择“打开”，或执行 `xattr -d com.apple.quarantine UDaSnap.app`。它不是面向普通用户的安全安装路径；需要可信构建时请使用 A 路径，或自行重新签名。等仓库配置好 Developer ID 与公证凭据后，发布工作流产出的资产会命名为 `...-notarized.zip`；在那之前请以 Release 正文的签名说明为准。之前的 `1.2.0` 包仍保留在 Release 历史中。

## 隐私

- 截图默认保存在 `~/Pictures/UDaSnap/`。
- 配置保存在 `~/Library/Application Support/com.udalink.udasnap/`。
- API Key 只保存在 macOS 钥匙串（service `com.udalink.udasnap.ai` / account `api-key`），不写入配置文件。
- 远程 AI 接口只允许 HTTPS；HTTP 仅允许 localhost、局域网地址和 `.local` 主机。
- 首次启动需要同意《隐私政策》和《用户协议》；首次向某个“接口 + 模型”发送数据前，还会单独确认接口 host、模型与发送内容。

![UDaSnap 首次启动：隐私与数据说明](docs/images/onboarding.png)

详见 [PRIVACY.md](PRIVACY.md)、[TERMS.md](TERMS.md) 与 [SECURITY.md](SECURITY.md)。

## 开发

```bash
swift build          # debug 构建
bash ./build.sh      # Universal release + .app
swift format lint -r Sources Tests   # 格式检查（需 swift-format）
```

架构、目录约定、并发模型与测试方式见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 和 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)。

## 许可证

源代码以 [MIT License](LICENSE) 授权。UDaSnap 名称、图标和文档版权归项目维护者所有。
