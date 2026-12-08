# 开发

## 环境

- macOS 14+
- Swift 6.x，Xcode Command Line Tools 即可
- `swift format`（随 Swift 工具链或单独安装）
- 可选：`gh` 或 GitHub CLI，用于仓库与 Release 操作

检查：

```bash
swift --version
swift format --version
xcode-select -p
```

## 本地构建

```bash
swift build
swift build -c release
```

构建可执行位于 `.build/debug/UDaSnap` 或 `.build/release/UDaSnap`。

## 打包

```bash
bash ./build.sh            # dist/UDaSnap.app
bash ./build.sh install    # 安装到 /Applications
```

默认 ad-hoc 签名。需要固定证书时：

```bash
SIGN_IDENTITY="Your Codesigning Identity" bash ./build.sh install
```

`bash ./build.sh install` 在默认 ad-hoc 模式下，会优先用本机已有的 `PinShot Local` 证书重新签安装版（仅 `/Applications`，不改变 `dist` 的分发签名）。这样本机 Screen Recording / TCC 的代码要求和后续 rebuild 保持稳定；ad-hoc 每次 cdhash 变化会让授权反复失效。没有该证书时跳回 ad-hoc。

若系统设置里已有旧的 UDaSnap 条目或授权残留，先清理当前 bundle 的屏幕录制记录再授权：

```bash
tccutil reset ScreenCapture com.udalink.udasnap
```

`build.sh` 会：

1. 构建 Universal release（arm64 + x86_64）；
2. 组装 `.app`；
3. 写入 `Info.plist`（bundle id `com.udalink.udasnap`，版本 `2.0.2` / `25`，可用 `VERSION` / `BUILD_NUMBER` 覆盖）；
4. 复制图标和 `PRIVACY.md`、`TERMS.md` 到 `Contents/Resources/Legal/`；
5. `codesign` 并验证；Developer ID 身份使用 `--options runtime --timestamp`。

### 发布签名与公证

`build.sh` 对 Developer ID 身份（以及 `REQUIRE_SIGNING=1`）自动加 `--options runtime --timestamp`。`REQUIRE_SIGNING=1` 时，如果身份仍是 `-` 或本机找不到证书，构建直接失败，不会产出“看起来已签名”的包。

先创建 notarytool 凭据 profile（二选一）：

```bash
# App Store Connect Team API key
xcrun notarytool store-credentials "UDaSnap Notary" \
  --key /path/to/AuthKey_XXXXXXXXXX.p8 \
  --key-id XXXXXXXXXX \
  --issuer 00000000-0000-0000-0000-000000000000
```

```bash
# Apple ID + app-specific password
xcrun notarytool store-credentials "UDaSnap Notary" \
  --apple-id you@example.com \
  --team-id TEAMID \
  --password "xxxx-xxxx-xxxx-xxxx"
```

然后构建、公证、打包：

```bash
SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" \
REQUIRE_SIGNING=1 bash ./build.sh
NOTARY_PROFILE="UDaSnap Notary" bash ./scripts/notarize.sh dist/UDaSnap.app
PACKAGE_LABEL=notarized bash ./scripts/package.sh
```

`scripts/notarize.sh` 会创建临时 zip、执行 `notarytool submit --wait`、检查结果为 `Accepted`、运行 `stapler staple/validate`，最后用 `spctl -a -vvv -t install` 验证 Gatekeeper。`scripts/package.sh` 的 `PACKAGE_LABEL` 只允许字母、数字、点、下划线和连字符，默认 `unsigned`。

### GitHub Release

发布工作流在 tag `v*` 时运行，也支持手动触发。它要求以下 repository secrets：

- `APPLE_DEVELOPER_ID_CERTIFICATE_P12`：Developer ID Application 证书的 base64（`base64 -i cert.p12 | pbcopy`）
- `APPLE_DEVELOPER_ID_CERTIFICATE_PASSWORD`
- `APPLE_KEYCHAIN_PASSWORD`：CI 临时 keychain 密码
- 公证凭据二选一：
  - `APPSTORE_API_KEY_ID`、`APPSTORE_API_ISSUER_ID`、`APPSTORE_API_PRIVATE_KEY`（`.p8` 全文）
  - 或 `APPLE_ID`、`APPLE_APP_SPECIFIC_PASSWORD`、`APPLE_TEAM_ID`

工作流会导入证书、创建临时 keychain、配置 notary profile、以 `REQUIRE_SIGNING=1` 构建、验证 Developer ID 与 hardened runtime、公证、staple、`spctl` 验证、打包为 `...-macos-universal-notarized.zip` 并上传。缺少凭据时会在构建前失败，不会发布未签名资产。

## 测试

```bash
swift test
```

测试只覆盖 `UDaSnapCore`，包括标注模型的编号、撤销/重做、裁剪、旋转、翻转与命中测试，以及共享手柄几何、草稿构建/校验、对象拖拽会话、文字落点和通用撤销栈。本机仅安装 Command Line Tools 时可能没有 XCTest；以 GitHub Actions 的 macOS runner 结果为准。`ScreenshotOutput` / `ScreenshotDelivery`、HUD 和缩略图属于 App 层，当前由构建、`--self-test` 和手动截图矩阵覆盖，没有 UI 自动化。

## 格式

仓库根目录的 `.swift-format` 是格式基线：

```bash
swift format lint -r Sources Tests
swift format format -i -r Sources Tests
swift format lint -r Sources Tests Package.swift
```

CI 会执行 `swift format lint`，格式不一致会使检查失败。

## 冒烟

```bash
.build/debug/UDaSnap --self-test
```

该模式只截取主屏并打印尺寸、权限与保存路径，不弹窗，不启动常驻菜单栏。正常启动：

```bash
open dist/UDaSnap.app
```

手动检查：

- 菜单栏图标出现；
- 五个热键可触发对应流程：立即截图、贴图、全屏、应用窗口、滚动；OCR 与标注没有全局热键；
- 菜单栏不再提供“框选截图”和“标注截图”；标注编辑器可从截图缩略图、贴图左下角或立即截图工具栏进入，工具、样式、撤销/重做、文字、裁剪、旋转、翻转、隐私遮挡可用；
- 框选保存、应用窗口截图、全屏截图保存后出现右下角缩略图，悬浮显示四角操作，点击主体进入标注；
- 贴图悬浮显示四角操作与右侧外部 OCR / AI / 翻译按钮；
- 偏好设置快捷键页只有五项，按菜单顺序排列：立即截图 `⌘F1`、立即贴图 `⌘F2`、全屏 `⌘F3`、应用窗口 `⌘F4`、滚动 `⌘F5`，备用键对应 `⌥⇧1`–`⌥⇧5`；旧 `settings.json` 缺少 `shortcutOrderVersion` 时五键按新顺序一次性重置，`annotationKeyCode`、`ocrKeyCode`、`saveKeyCode` 等废弃字段被删除；
- “完成”与“贴图”都能复制、保存最终 PNG，并确认 PNG 方向与像素尺寸；
- 截图保存到 `~/Pictures/UDaSnap/`；
- 偏好设置三页可打开；
- 首次启动同意页与逐接口 AI 同意正常；
- 退出后无残留进程。

## 代码约定

- Core 不出现 `import AppKit` / `import Carbon`。
- 新类型按职责命名：`Service`、`Store`、`Client`、`Policy`、`WindowController`、`View`；避免泛化 `Manager` 和重复产品前缀。
- 注释与 DocC 用英文；界面文案与 README 用中文。
- 不提交 `.build/`、`dist/`、`*.zip` 或签名产物。
- 提交信息用祈使句，说明“为什么”而不是只列文件。

## CI / Release

- `.github/workflows/ci.yml`：push / PR 跑 `swift build`、`swift test`、`swift format lint`。
- `.github/workflows/release.yml`：`v*` tag 或手动触发，导入 Developer ID 证书、创建临时 keychain、配置 notary profile，构建并验证签名，公证、staple、`spctl` 验证，打包 `...-notarized.zip` 与 `SHA256SUMS.txt`，上传 Release 资产。缺少凭据时在构建前失败。

发布前确认：

```bash
SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" \
REQUIRE_SIGNING=1 bash ./build.sh
NOTARY_PROFILE="UDaSnap Notary" bash ./scripts/notarize.sh dist/UDaSnap.app
codesign --verify --deep --strict dist/UDaSnap.app
spctl -a -vvv -t install dist/UDaSnap.app   # 签名并公证后预期 accepted
```
