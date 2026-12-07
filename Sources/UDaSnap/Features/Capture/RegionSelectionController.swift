import AppKit
import UDaSnapCore

/// 一次截图要拿来做什么。
enum CaptureMode {
    case pin  // 框选区域 → 生成贴图浮窗
    case save  // 框选区域 → 只复制 + 保存，不贴图
    case app  // 点选应用窗口 → 只复制 + 保存，不贴图
    case scroll  // 框选区域 → 自动滚动拼接长图
    case ocr  // 框选区域 → 保存原图并识别文字
    case ai  // 框选区域 → 保存原图并打开 AI 识别结果窗（不复制图片）
    case aiTranslate  // 框选区域 → 保存原图，智能合并换行后自动翻译
    case annotate  // 框选区域 → 打开标注编辑器，不直接保存
    case annotateWindow  // 点选窗口 → 打开标注编辑器
    case immediate  // 框选后保留选区 → 标注 / 贴图 / 取消
}

// MARK: - 会话控制

/// 一次截图会话：冻结所有屏 → 铺遮罩 → 框选 / 点选窗口 → 出图。
/// 区域框选限制在单块屏内（跨屏框选是二期项）；应用模式可选跨屏窗口。
@MainActor
final class RegionSelectionController: NSObject {
    fileprivate static let maxOutputEdge = 16_384
    fileprivate static let maxOutputPixels: Int64 = 64_000_000

    private let pinStore: PinStore
    private lazy var scrollCapture = ScrollCaptureController()
    private var overlays: [OverlayWindow] = []
    private var images: [ObjectIdentifier: CGImage] = [:]
    private var windowSelector: WindowSelectionController?
    private var active = false
    private var mode: CaptureMode = .pin
    private var sessionGeneration = 0
    private var immediateActionCommitted = false

    /// 截图模式保存完成后的回调（true 表示落盘成功），用来闪一下菜单栏图标。
    var onSaved: ((Bool) -> Void)?
    /// AI 结果窗里「打开 AI 设置」的入口，由 AppDelegate 注入。
    var onOpenAISettings: (() -> Void)?
    /// 截图完成后进入标注编辑器的入口：(原图, 像素密度, 全局原点, 所在屏幕, 已画标注)。
    var onAnnotate: ((CGImage, CGFloat, CGPoint, NSScreen, [AnnotationObject]) -> Void)?

    init(pinStore: PinStore) {
        self.pinStore = pinStore
    }

    func begin(mode: CaptureMode = .pin) {
        guard AppEnvironment.shared.compliance.isAccepted else { return }
        guard !active, !scrollCapture.isRunning else { return }

        // 未授权时绝不能开遮罩：① 系统授权弹窗会被全屏遮罩挡住；
        // ② 没权限时 CGDisplayCreateImage 返回的是**全黑图而不是 nil**，截出来就是一片黑。
        // 所以这里只走系统授权流程，授权成功后再按一次热键即可。
        guard CaptureService.hasPermission else {
            CaptureService.requestPermission()
            CaptureService.openPermissionSettings()
            return
        }

        self.mode = mode
        immediateActionCommitted = false
        ScrollPreviewWindowController.shared.dismiss()
        switch mode {
        case .app, .annotateWindow:
            beginAppSelection()
        case .pin, .save, .scroll, .ocr, .ai, .aiTranslate, .annotate, .immediate:
            beginRegionSelection(mode: mode)
        }
    }

    private func beginAppSelection() {
        guard !active,
            AppEnvironment.shared.compliance.isAccepted,
            !scrollCapture.isRunning
        else { return }
        sessionGeneration &+= 1
        let selector = WindowSelectionController()
        windowSelector = selector
        active = true
        selector.onFinish = { [weak self] window in
            self?.finish(window: window)
        }
        selector.onCancel = { [weak self] in
            self?.teardown()
        }
        if !selector.begin() {
            windowSelector = nil
            active = false
        }
    }

    private func beginRegionSelection(mode: CaptureMode) {
        guard !active, AppEnvironment.shared.compliance.isAccepted else { return }
        sessionGeneration &+= 1
        var captured: [(NSScreen, CGImage)] = []
        ScreenshotThumbnailCenter.shared.hideForCapture()
        for screen in NSScreen.screens {
            if let img = CaptureService.capture(screen: screen) {
                captured.append((screen, img))
            }
        }
        ScreenshotThumbnailCenter.shared.restoreAfterCapture()
        guard !captured.isEmpty else { return }
        active = true

        let hint: String
        switch mode {
        case .pin:
            hint = "拖拽框选 · 松手贴图"
        case .save:
            hint = "拖拽框选 · 松手保存"
        case .scroll:
            hint = "拖拽框选滚动区域 · 松手自动滚动"
        case .ocr:
            hint = "拖拽框选文字区域 · 松手识字"
        case .ai:
            hint = "拖拽框选 · 松手 AI 识别"
        case .aiTranslate:
            hint = "拖拽框选 · 松手 AI 翻译"
        case .annotate:
            hint = "拖拽框选 · 松手进入标注"
        case .immediate:
            hint = "拖拽框选 · 松手选择标注或贴图"
        case .annotateWindow, .app:
            return
        }

        for (screen, image) in captured {
            let overlay = OverlayWindow(
                screen: screen,
                image: image,
                hint: hint,
                showsActionBar: mode == .immediate)
            if mode == .immediate {
                overlay.selectionView.onImmediateAction = { [weak self] action, rect, annotations, outputSize in
                    self?.finishImmediate(
                        action: action,
                        rect: rect,
                        annotations: annotations,
                        outputSize: outputSize,
                        screen: screen,
                        image: image)
                }
            } else {
                overlay.selectionView.onFinish = { [weak self] rect in
                    self?.finish(rect: rect, screen: screen, image: image, mode: mode)
                }
            }
            overlay.selectionView.onCancel = { [weak self] in self?.teardown() }
            overlays.append(overlay)
            images[ObjectIdentifier(overlay)] = image
            overlay.orderFrontRegardless()
        }

        // 只让鼠标所在那块屏成为 key，保证 Esc 与拖拽落在正确的窗口。
        let mouse = NSEvent.mouseLocation
        if let current = overlays.first(where: { $0.frame.contains(mouse) }) ?? overlays.first {
            current.makeKey()
            current.makeFirstResponder(current.selectionView)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finish(window: WindowCandidate) {
        guard AppEnvironment.shared.compliance.isAccepted else {
            teardown()
            return
        }
        teardown()
        let generation = sessionGeneration

        ScreenshotThumbnailCenter.shared.hideForCapture()
        CaptureService.captureWindow(id: window.id) { [weak self] image in
            guard let self, generation == self.sessionGeneration else { return }
            ScreenshotThumbnailCenter.shared.restoreAfterCapture()
            guard AppEnvironment.shared.compliance.isAccepted else { return }
            self.completeWindowCapture(image, window: window)
        }
    }

    private func completeWindowCapture(_ image: CGImage?, window: WindowCandidate) {
        guard let image else {
            NSSound.beep()
            HUDController.shared.show(
                title: "截图失败",
                detail: "窗口已关闭或受保护",
                at: NSEvent.mouseLocation,
                success: false
            )
            return
        }

        let screen =
            NSScreen.screens.first {
                $0.frame.contains(
                    CGPoint(x: window.bounds.midX, y: window.bounds.midY))
            } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else {
            NSSound.beep()
            return
        }
        let pixelScale = CGFloat(image.width) / max(window.bounds.width, 1)

        if mode == .annotateWindow {
            onAnnotate?(image, pixelScale, window.bounds.origin, screen, [])
            return
        }

        let savedResult = ScreenshotStorage.saveAndCopy(image)
        let clipboardFingerprint = savedResult.clipboardFingerprint
        let saved = savedResult.url
        let size = "\(window.contentPixelWidth) × \(window.contentPixelHeight)"

        if saved != nil {
            HUDController.shared.show(
                title: "已保存",
                detail: "\(window.appName)・\(size)",
                at: NSEvent.mouseLocation,
                success: true
            )
            ScreenshotThumbnailCenter.shared.show(
                ScreenshotThumbnailItem(
                    image: image,
                    savedURL: saved,
                    clipboardFingerprint: clipboardFingerprint,
                    screen: screen,
                    contentScale: pixelScale,
                    pinOrigin: window.bounds.origin,
                    createdAt: Date()
                ))
            onSaved?(true)
        } else {
            HUDController.shared.show(
                title: "保存失败",
                detail: "检查 ~/Pictures/UDaSnap 的写入权限",
                at: NSEvent.mouseLocation,
                success: false
            )
            onSaved?(false)
        }
    }

    private func finish(rect: CGRect, screen: NSScreen, image: CGImage, mode: CaptureMode) {
        guard AppEnvironment.shared.compliance.isAccepted else {
            teardown()
            return
        }
        guard let cropped = CaptureService.crop(image: image, selection: rect, screen: screen) else {
            teardown()
            return
        }
        teardown()

        if mode == .annotate {
            presentAnnotator(image: cropped, rect: rect, screen: screen)
            return
        }

        if mode == .scroll {
            startScrollCapture(initialImage: cropped, rect: rect, screen: screen)
            return
        }

        if mode == .ocr {
            // 识字模式不复制图片，剪贴板只留识别出的文字；原图仍按统一规则落盘。
            let saved = ScreenshotStorage.savePNG(cropped)
            let point = NSEvent.mouseLocation
            HUDController.shared.show(title: "识别中", detail: "正在读取文字…", at: point, success: true)
            let generation = sessionGeneration

            OCRService.recognize(image: cropped) { [weak self] result in
                guard let self,
                    self.sessionGeneration == generation,
                    AppEnvironment.shared.compliance.isAccepted
                else { return }
                switch result {
                case .text(let text):
                    if saved != nil { self.onSaved?(true) }
                    OCRResultWindowController.present(text: text, savedImage: saved, at: point)
                case .noText:
                    if saved != nil { self.onSaved?(true) }
                    HUDController.shared.show(
                        title: "未识别到文字",
                        detail: saved == nil ? "原图保存失败" : "原图已保存",
                        at: point,
                        success: false
                    )
                case .failed:
                    HUDController.shared.show(
                        title: "识别失败",
                        detail: saved == nil ? "原图保存失败" : "原图已保存",
                        at: point,
                        success: false
                    )
                }
            }
            return
        }

        if mode == .ai || mode == .aiTranslate {
            // AI 识别不复制图片到剪贴板；原图仍按统一规则落盘，窗口左侧显示原图。
            let saved = ScreenshotStorage.savePNG(cropped)
            onSaved?(saved != nil)
            let preview = NSImage(
                cgImage: cropped,
                size: NSSize(width: CGFloat(cropped.width), height: CGFloat(cropped.height))
            )
            AIResultWindowController.present(
                image: cropped,
                preview: preview,
                savedImage: saved,
                at: NSEvent.mouseLocation,
                autoTranslate: mode == .aiTranslate,
                openSettings: { [weak self] in self?.onOpenAISettings?() }
            )
            return
        }

        switch mode {
        case .pin:
            commitPin(image: cropped, rect: rect, screen: screen)

        case .save:
            commitSave(image: cropped, rect: rect, screen: screen)

        case .app, .scroll, .ocr, .ai, .aiTranslate, .annotate, .annotateWindow, .immediate:
            break
        }
    }

    /// “立即截图”的保留选区操作。只有真正执行贴图 / 保存 / 进编辑器时才裁剪并收起遮罩，
    /// 取消操作直接结束，不产生截图文件，也不碰剪贴板。
    private func finishImmediate(
        action: ImmediateSelectionAction,
        rect: CGRect,
        annotations: [AnnotationObject],
        outputSize: CGSize?,
        screen: NSScreen,
        image: CGImage
    ) {
        guard !immediateActionCommitted else { return }
        if action == .cancel {
            immediateActionCommitted = true
            teardown()
            return
        }
        guard AppEnvironment.shared.compliance.isAccepted else {
            immediateActionCommitted = true
            teardown()
            return
        }
        immediateActionCommitted = true

        guard let cropped = CaptureService.crop(image: image, selection: rect, screen: screen) else {
            NSSound.beep()
            teardown()
            return
        }

        switch action {
        case .openEditor:
            teardown()
            let editorSize = outputSize ?? CGSize(width: cropped.width, height: cropped.height)
            let editorImage = resizedImage(cropped, to: editorSize) ?? cropped
            let pixelScale = CGFloat(editorImage.width) / max(rect.width, 1)
            presentAnnotator(
                image: editorImage,
                rect: rect,
                screen: screen,
                objects: immediatePixelObjects(annotations, scale: pixelScale))

        case .pin:
            teardown()
            let image = finalImage(
                baked(annotations, into: cropped, rect: rect), outputSize: outputSize)
            commitPin(
                image: image,
                rect: rect,
                screen: screen,
                displaySize: rect.size)

        case .save:
            teardown()
            let image = finalImage(
                baked(annotations, into: cropped, rect: rect), outputSize: outputSize)
            commitSave(
                image: image,
                rect: rect,
                screen: screen)

        case .scroll:
            teardown()
            let generation = sessionGeneration
            // 等窗口服务器真正撤掉遮罩后再开始抓帧，否则首帧会把工具栏一起截进去。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self,
                    self.sessionGeneration == generation,
                    AppEnvironment.shared.compliance.isAccepted,
                    !self.active
                else { return }
                self.startScrollCapture(initialImage: cropped, rect: rect, screen: screen)
            }

        case .appWindow:
            teardown()
            let generation = sessionGeneration
            // 同理：窗口选择层会冻结当前屏幕，晚一拍再冻结可避免残留立即截图的操作条。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self,
                    self.sessionGeneration == generation,
                    AppEnvironment.shared.compliance.isAccepted,
                    !self.active
                else { return }
                self.mode = .app
                self.beginAppSelection()
            }

        case .fullScreen, .cancel:
            teardown()
        }
    }

    /// 把遮罩层上的标注按原始像素烘焙进截图。
    private func baked(
        _ annotations: [AnnotationObject],
        into image: CGImage,
        rect: CGRect
    ) -> CGImage {
        guard !annotations.isEmpty else { return image }
        let scale = CGFloat(image.width) / max(rect.width, 1)
        let document = AnnotationDocument(
            image: image,
            contentScale: scale,
            objects: immediatePixelObjects(annotations, scale: scale))
        return AnnotationPainter.render(document) ?? image
    }

    private func finalImage(_ image: CGImage, outputSize: CGSize?) -> CGImage {
        guard let outputSize else { return image }
        return resizedImage(image, to: outputSize) ?? image
    }

    fileprivate static func isOutputSizeAllowed(_ size: CGSize) -> Bool {
        guard size.width.isFinite, size.height.isFinite,
            size.width > 0, size.height > 0,
            size.width <= CGFloat(maxOutputEdge), size.height <= CGFloat(maxOutputEdge)
        else { return false }
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0 else { return false }
        return Int64(width) * Int64(height) <= maxOutputPixels
    }

    private func resizedImage(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0, Self.isOutputSizeAllowed(size) else { return nil }
        if width == image.width, height == image.height { return image }

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func presentAnnotator(
        image: CGImage,
        rect: CGRect,
        screen: NSScreen,
        objects: [AnnotationObject] = []
    ) {
        let pixelScale = CGFloat(image.width) / max(rect.width, 1)
        let origin = CGPoint(
            x: screen.frame.minX + rect.minX,
            y: screen.frame.minY + rect.minY)
        onAnnotate?(image, pixelScale, origin, screen, objects)
    }

    /// 和现有“立即贴图”一致：复制、落盘，再以选区全局原点生成贴图。
    private func commitPin(image: CGImage, rect: CGRect, screen: NSScreen, displaySize: NSSize? = nil) {
        let savedResult = ScreenshotStorage.saveAndCopy(image)
        let clipboardFingerprint = savedResult.clipboardFingerprint
        let saved = savedResult.url
        let globalOrigin = CGPoint(
            x: screen.frame.minX + rect.minX,
            y: screen.frame.minY + rect.minY)
        let pin = PinWindowController(
            image: image,
            savedURL: saved,
            clipboardFingerprint: clipboardFingerprint,
            origin: globalOrigin,
            onScreen: screen,
            displaySize: displaySize)
        pinStore.add(pin)
    }

    /// 和现有“框选截图”一致：复制、落盘、HUD 与右下角缩略图。
    private func commitSave(image: CGImage, rect: CGRect, screen: NSScreen) {
        let savedResult = ScreenshotStorage.saveAndCopy(image)
        let clipboardFingerprint = savedResult.clipboardFingerprint
        let saved = savedResult.url
        if saved != nil {
            let size = "\(image.width) × \(image.height)"
            HUDController.shared.show(
                title: "已保存", detail: size, at: NSEvent.mouseLocation, success: true)
            let pixelScale = CGFloat(image.width) / max(rect.width, 1)
            let origin = CGPoint(
                x: screen.frame.minX + rect.minX,
                y: screen.frame.minY + rect.minY)
            ScreenshotThumbnailCenter.shared.show(
                ScreenshotThumbnailItem(
                    image: image,
                    savedURL: saved,
                    clipboardFingerprint: clipboardFingerprint,
                    screen: screen,
                    contentScale: pixelScale,
                    pinOrigin: origin,
                    createdAt: Date()
                ))
            onSaved?(true)
        } else {
            HUDController.shared.show(
                title: "保存失败", detail: "检查 ~/Pictures/UDaSnap 的写入权限",
                at: NSEvent.mouseLocation, success: false)
            onSaved?(false)
        }
    }

    private func startScrollCapture(initialImage: CGImage, rect: CGRect, screen: NSScreen) {
        guard AppEnvironment.shared.compliance.isAccepted, !active, !scrollCapture.isRunning
        else { return }
        let center = CGPoint(
            x: screen.frame.minX + rect.midX,
            y: screen.frame.minY + rect.midY)
        let target = WindowCatalog.current(excluding: getpid()).first {
            $0.bounds.contains(center)
        }
        scrollCapture.onSaved = onSaved
        scrollCapture.start(
            initialImage: initialImage,
            screen: screen,
            selection: rect,
            targetPID: target?.ownerPID,
            targetName: target?.appName
        )
    }

    /// 撤回同意时中止所有选区、窗口选择和滚动会话。
    func cancelAll() {
        scrollCapture.cancel()
        teardown()
    }

    private func teardown() {
        sessionGeneration &+= 1
        windowSelector?.dismiss()
        windowSelector = nil
        for w in overlays { w.orderOut(nil) }
        overlays.removeAll()
        images.removeAll()
        active = false
    }
}

// MARK: - 遮罩窗口

@MainActor
final class OverlayWindow: NSWindow {
    let selectionView: SelectionView

    init(screen: NSScreen, image: CGImage, hint: String, showsActionBar: Bool = false) {
        let view = SelectionView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            image: image,
            hint: hint,
            showsActionBar: showsActionBar)
        self.selectionView = view
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.contentView = view
        self.level = .screenSaver
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            selectionView.handleEscape()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            selectionView.handleReturnKey()
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - 框选绘制与交互

@MainActor
final class SelectionView: NSView {

    var onFinish: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    var onImmediateAction: ((ImmediateSelectionAction, CGRect, [AnnotationObject], CGSize?) -> Void)?

    private enum DragMode: Equatable {
        case newSelection
        case move
        case resize(Handle)
    }

    private enum ObjectDrag {
        case draw(tool: AnnotationTool, start: CGPoint)
        case move(id: UUID, start: CGPoint, original: AnnotationObject)
        case resize(id: UUID, handle: ObjectHandle, original: AnnotationObject)
    }

    private let image: CGImage
    private let hint: String
    private let showsActionBar: Bool
    private let actionBar: ImmediateSelectionBarView?
    private var dragStart: CGPoint?
    private var dragMode: DragMode?
    private var initialRect: CGRect = .zero
    private var initialPoint: CGPoint = .zero
    private var selection: CGRect = .zero
    private var selectionIsComplete = false
    private var selectionOutputSize: CGSize?
    private var actionBarInsideSelection = false
    private var mouse: CGPoint = .zero
    private var tracking: NSTrackingArea?

    private let annotationModel = ImmediateAnnotationModel()
    private var annotationTool: AnnotationTool?
    private var annotationStyle = AnnotationStyle(color: .annotationRed, lineWidth: 4, fontSize: 18)
    private var annotationDraft: AnnotationObject?
    private var objectDrag: ObjectDrag?
    private var objectDragCheckpointed = false
    private var selectionResizeObjects: [AnnotationObject] = []
    private var textEditor: InlineAnnotationTextView?
    private var textAnchor: CGPoint?
    private var textStyle: AnnotationStyle?

    init(frame: NSRect, image: CGImage, hint: String, showsActionBar: Bool = false) {
        self.image = image
        self.hint = hint
        self.showsActionBar = showsActionBar
        self.actionBar = showsActionBar ? ImmediateSelectionBarView(frame: .zero) : nil
        super.init(frame: frame)
        if let actionBar {
            actionBar.onAction = { [weak self] action in
                self?.handleToolbarAction(action)
            }
            actionBar.onToolChange = { [weak self] tool in
                self?.setAnnotationTool(tool)
            }
            actionBar.onStyleChange = { [weak self] style in
                self?.applyAnnotationStyle(style)
            }
            actionBar.onClear = { [weak self] in
                self?.clearAnnotations()
            }
            actionBar.onUndo = { [weak self] in
                self?.undoAnnotation()
            }
            actionBar.onRedo = { [weak self] in
                self?.redoAnnotation()
            }
            actionBar.onCapturePreset = { [weak self] preset in
                self?.applyCapturePreset(preset)
            }
            actionBar.isHidden = true
            addSubview(actionBar)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self
        )
        addTrackingArea(tracking!)
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 冻结画面铺满整屏，按 point 尺寸绘制（像素密度由 CGImage 自带）。
        ctx.draw(image, in: bounds)

        let hasSelection = selection.width > 1 && selection.height > 1

        // 选区外压暗 40%，选区内保持原样。
        ctx.saveGState()
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        if hasSelection { dimPath.addRect(selection) }
        ctx.addPath(dimPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.drawPath(using: .eoFill)
        ctx.restoreGState()

        if hasSelection {
            ImmediateAnnotationPainter.draw(
                selection: selection,
                bounds: bounds,
                baseImage: image,
                objects: annotationModel.objects,
                draft: annotationDraft,
                selectedID: annotationModel.selectedID)
            drawSelectionChrome(ctx)
        } else {
            drawCrosshair(ctx)
            drawHint(hint, at: CGPoint(x: mouse.x + 18, y: mouse.y - 30))
        }
    }

    /// 光标移动只影响十字线和提示条，别让整张 5K 截图跟着重绘。
    private func invalidateMouseOverlay(from old: CGPoint, to new: CGPoint) {
        for p in [old, new] {
            invalidate(NSRect(x: 0, y: p.y - 2, width: bounds.width, height: 4))
            invalidate(NSRect(x: p.x - 2, y: 0, width: 4, height: bounds.height))
            invalidate(NSRect(x: p.x + 8, y: p.y - 48, width: 380, height: 72))
        }
    }

    /// 选区变化时只重绘旧、新选区及其描边/控制点范围。
    private func invalidateSelectionTransition(from old: CGRect, to new: CGRect) {
        let padding: CGFloat = 18
        var dirty = old.insetBy(dx: -padding, dy: -padding)
            .union(new.insetBy(dx: -padding, dy: -padding))
        if let actionBar, !actionBar.isHidden {
            dirty = dirty.union(actionBar.frame.insetBy(dx: -8, dy: -8))
        }
        invalidate(dirty)
    }

    private func invalidate(_ rect: NSRect) {
        let clipped = rect.intersection(bounds)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return }
        setNeedsDisplay(clipped)
    }

    private func drawSelectionChrome(_ ctx: CGContext) {
        // 白描边 + 外侧一圈深色，保证浅底深底都看得清。
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(selection)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(selection)

        for point in Handle.allCases.map({ $0.point(in: selection) }) {
            let r = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor.systemBlue.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(r)
        }

        // 尺寸用物理像素显示，Retina 上是 point 的 2 倍；有目标像素时追加输出尺寸。
        let scale = CGFloat(image.width) / bounds.width
        var label = "\(Int(selection.width * scale)) × \(Int(selection.height * scale))"
        if let output = selectionOutputSize {
            label += "  →  \(Int(output.width)) × \(Int(output.height))"
        }

        var origin: CGPoint
        if selectionIsComplete {
            // 完成后操作条在选区外，尺寸标签收进选区左上角，避免和操作条抢位置。
            if actionBarInsideSelection {
                origin = CGPoint(x: selection.minX + 8, y: selection.minY + 8)
            } else {
                origin = CGPoint(x: selection.minX + 8, y: selection.maxY - 28)
            }
        } else {
            origin = CGPoint(x: selection.minX, y: selection.maxY + 10)
            if origin.y > bounds.height - 30 { origin.y = selection.minY - 32 }
        }
        drawHint(label, at: origin)
    }

    private func drawCrosshair(_ ctx: CGContext) {
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: 0, y: mouse.y))
        ctx.addLine(to: CGPoint(x: bounds.width, y: mouse.y))
        ctx.move(to: CGPoint(x: mouse.x, y: 0))
        ctx.addLine(to: CGPoint(x: mouse.x, y: bounds.height))
        ctx.strokePath()
    }

    private func drawHint(_ text: String, at origin: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let pad: CGFloat = 6
        let bg = CGRect(x: origin.x, y: origin.y, width: size.width + pad * 2, height: size.height + pad * 2)
        let maxX = max(0, bounds.width - bg.width)
        let maxY = max(0, bounds.height - bg.height)
        let clamped = CGRect(
            x: max(0, min(bg.minX, maxX)),
            y: max(0, min(bg.minY, maxY)),
            width: min(bg.width, bounds.width),
            height: min(bg.height, bounds.height)
        )
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: clamped, xRadius: 5, yRadius: 5).fill()
        str.draw(at: CGPoint(x: clamped.minX + pad, y: clamped.minY + pad))
    }

    // MARK: 交互

    override func mouseMoved(with event: NSEvent) {
        let old = mouse
        mouse = convert(event.locationInWindow, from: nil)
        updateCursor(at: mouse)
        invalidateMouseOverlay(from: old, to: mouse)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        commitTextEditing()
        window?.makeFirstResponder(self)
        mouse = p

        guard showsActionBar else {
            beginNewSelection(at: p)
            return
        }

        if !actionBarInsideSelection, let actionBar, !actionBar.isHidden,
            actionBar.frame.contains(p)
        {
            return
        }

        guard selectionIsComplete, selection.width >= 4, selection.height >= 4 else {
            beginNewSelection(at: p)
            return
        }

        if let handle = handle(at: p) {
            beginSelectionResize(handle: handle, at: p)
            return
        }

        if annotationTool == nil,
            let selected = annotationModel.selectedObject,
            let objectHandle = objectHandle(at: p, for: selected)
        {
            beginObjectResize(selected, handle: objectHandle, at: p)
            return
        }

        if annotationTool == nil, let object = annotationModel.hitTest(localPoint(p)) {
            selectObject(object)
            beginObjectMove(object, at: p)
            return
        }

        if let tool = annotationTool, selection.contains(p) {
            beginAnnotation(tool: tool, at: p)
            return
        }

        if selection.contains(p) {
            dragMode = .move
            initialRect = selection
            initialPoint = p
            dragStart = p
            NSCursor.closedHand.set()
            return
        }

        // 点选区外的空白处：立即清掉旧选区，开始新一次拖拽。
        beginNewSelection(at: p)
    }

    override func mouseDragged(with event: NSEvent) {
        var p = convert(event.locationInWindow, from: nil)
        p.x = min(max(0, p.x), bounds.width)
        p.y = min(max(0, p.y), bounds.height)
        mouse = p
        let oldSelection = selection

        if let objectDrag {
            updateObjectDrag(objectDrag, to: localPoint(p))
            invalidate(oldSelection.insetBy(dx: -20, dy: -20))
            return
        }

        guard let mode = dragMode else { return }

        switch mode {
        case .newSelection:
            guard let start = dragStart else { return }
            selection = CGRect(
                x: min(start.x, p.x), y: min(start.y, p.y),
                width: abs(p.x - start.x), height: abs(p.y - start.y)
            )
        case .move:
            let dx = p.x - initialPoint.x
            let dy = p.y - initialPoint.y
            var rect = initialRect.offsetBy(dx: dx, dy: dy)
            rect.origin.x = min(max(0, rect.origin.x), bounds.width - rect.width)
            rect.origin.y = min(max(0, rect.origin.y), bounds.height - rect.height)
            selection = rect
        case .resize(let handle):
            let oldSelection = initialRect
            let newSelection = resized(initialRect, handle: handle, to: p)
            selectionOutputSize = nil
            if oldSelection.width > 1, oldSelection.height > 1 {
                let sx = newSelection.width / oldSelection.width
                let sy = newSelection.height / oldSelection.height
                // 锚定没有被拖动的那条边：拖右下角时左上角不动，拖左上角时右下角不动。
                let anchorX: CGFloat
                if abs(newSelection.minX - oldSelection.minX) < 0.5 {
                    anchorX = 0
                } else if abs(newSelection.maxX - oldSelection.maxX) < 0.5 {
                    anchorX = oldSelection.width
                } else {
                    anchorX = 0
                }
                let anchorY: CGFloat
                if abs(newSelection.maxY - oldSelection.maxY) < 0.5 {
                    anchorY = 0
                } else if abs(newSelection.minY - oldSelection.minY) < 0.5 {
                    anchorY = oldSelection.height
                } else {
                    anchorY = 0
                }
                annotationModel.replaceAll(
                    selectionResizeObjects.map {
                        immediateScaledObject(
                            $0,
                            sx: sx,
                            sy: sy,
                            anchorX: anchorX,
                            anchorY: anchorY,
                            originOffsetX: oldSelection.minX - newSelection.minX,
                            originOffsetY: oldSelection.maxY - newSelection.maxY)
                    })
            }
            selection = newSelection
        }

        if selectionIsComplete {
            layoutActionBar()
        }
        invalidateSelectionTransition(from: oldSelection, to: selection)
    }

    override func mouseUp(with event: NSEvent) {
        if let drag = objectDrag {
            finishObjectDrag(drag)
            objectDrag = nil
            objectDragCheckpointed = false
            annotationDraft = nil
            updateCursor(at: mouse)
            refreshActionBarState()
            needsDisplay = true
            return
        }

        let hadMode = dragMode
        dragMode = nil
        dragStart = nil

        guard showsActionBar else {
            guard selection.width >= 4, selection.height >= 4 else {
                selection = .zero
                needsDisplay = true
                return
            }
            onFinish?(selection)
            return
        }

        if hadMode == .newSelection {
            if selection.width >= 4, selection.height >= 4 {
                selectionIsComplete = true
                layoutActionBar()
                actionBar?.isHidden = false
            } else {
                resetSelection()
            }
        } else if hadMode == nil {
            // 只是点在选区内部/手柄上但没有拖动，保持原样。
        } else if selection.width >= 4, selection.height >= 4 {
            selectionIsComplete = true
            layoutActionBar()
            actionBar?.isHidden = false
        } else {
            resetSelection()
        }

        updateCursor(at: mouse)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            if event.charactersIgnoringModifiers?.lowercased() == "z" {
                if flags.contains(.shift) {
                    redoAnnotation()
                } else {
                    undoAnnotation()
                }
                return
            }
            super.keyDown(with: event)
            return
        }

        switch event.keyCode {
        case 53:  // Esc
            handleEscape()
            return
        case 51, 117:  // Delete / Forward Delete
            deleteSelectedAnnotation()
            return
        case 36, 76:  // Return
            handleReturnKey()
            return
        default:
            break
        }

        if let characters = event.charactersIgnoringModifiers?.lowercased() {
            if characters == "v" {
                setAnnotationTool(nil)
                return
            }
            if let tool = inlineTool(for: characters) {
                setAnnotationTool(tool)
                return
            }
        }
        super.keyDown(with: event)
    }

    func handleEscape() {
        if actionBar?.isFullScreenPopoverShown == true {
            actionBar?.closeFullScreenPopover()
            return
        }
        if actionBar?.isStylePopoverShown == true {
            actionBar?.closeStylePopover()
            return
        }
        if annotationTool != nil {
            setAnnotationTool(nil)
            return
        }
        if annotationModel.selectedID != nil {
            annotationModel.selectedID = nil
            needsDisplay = true
            return
        }
        onCancel?()
    }

    func handleReturnKey() {
        guard selection.width >= 4, selection.height >= 4 else { return }
        if showsActionBar {
            guard selectionIsComplete else { return }
            handleToolbarAction(.save)
        } else {
            onFinish?(selection)
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    // MARK: 立即截图状态

    private func beginNewSelection(at point: CGPoint) {
        commitTextEditing()
        annotationModel.reset()
        annotationDraft = nil
        objectDrag = nil
        annotationModel.selectedID = nil
        setAnnotationTool(nil)
        dragMode = .newSelection
        dragStart = point
        selection = CGRect(origin: point, size: .zero)
        selectionIsComplete = false
        selectionOutputSize = nil
        actionBarInsideSelection = false
        actionBar?.isHidden = true
        refreshActionBarState()
        needsDisplay = true
    }

    private func resetSelection() {
        selection = .zero
        selectionIsComplete = false
        selectionOutputSize = nil
        dragMode = nil
        dragStart = nil
        actionBarInsideSelection = false
        actionBar?.isHidden = true
        annotationModel.reset()
        annotationDraft = nil
        objectDrag = nil
        setAnnotationTool(nil)
        refreshActionBarState()
        needsDisplay = true
    }

    private func beginSelectionResize(handle: Handle, at point: CGPoint) {
        selectionResizeObjects = annotationModel.objects
        dragMode = .resize(handle)
        initialRect = selection
        initialPoint = point
        dragStart = point
        NSCursor.closedHand.set()
    }

    private func handleToolbarAction(_ action: ImmediateSelectionAction) {
        guard selection.width >= 4, selection.height >= 4 else { return }
        if action == .cancel {
            onCancel?()
            return
        }
        guard selectionIsComplete else { return }
        if action == .fullScreen {
            commitTextEditing()
            expandSelectionToScreen()
            return
        }
        commitTextEditing()
        if action == .openEditor || action == .pin || action == .save {
            annotationModel.selectedID = nil
            needsDisplay = true
        }
        onImmediateAction?(action, selection, annotationModel.objects, selectionOutputSize)
    }

    /// 全屏截图：把当前选区扩成整屏，标注按位移迁移，工具条和内容都保留。
    private func expandSelectionToScreen() {
        guard selection.width > 1, selection.height > 1 else { return }
        let dx = selection.minX
        let dy = bounds.height - selection.maxY
        annotationModel.replaceAll(
            annotationModel.objects.map { $0.translated(by: CGVector(dx: dx, dy: dy)) })
        selection = bounds
        selectionOutputSize = nil
        selectionIsComplete = true
        layoutActionBar()
        updateCursor(at: mouse)
        needsDisplay = true
    }

    // MARK: 全屏预设

    private func applyCapturePreset(_ preset: ImmediateCapturePreset) {
        guard selectionIsComplete, selection.width > 1, selection.height > 1 else { return }
        commitTextEditing()

        let aspect: CGFloat
        let output: CGSize?
        switch preset {
        case .aspect(let width, let height):
            guard width > 0, height > 0 else { return }
            aspect = width / height
            output = nil
        case .size(let width, let height):
            let currentAspect = selection.width / selection.height
            if let width, let height, width > 0, height > 0 {
                aspect = width / height
                output = CGSize(width: width, height: height)
            } else if let width, width > 0 {
                aspect = currentAspect
                output = CGSize(width: width, height: (width / currentAspect).rounded())
            } else if let height, height > 0 {
                aspect = currentAspect
                output = CGSize(width: (height * currentAspect).rounded(), height: height)
            } else {
                NSSound.beep()
                return
            }
        }

        if let output, !RegionSelectionController.isOutputSizeAllowed(output) {
            let alert = NSAlert()
            alert.messageText = "输出尺寸过大"
            alert.informativeText =
                "最大边不能超过 \(RegionSelectionController.maxOutputEdge) px，总像素不能超过 \(RegionSelectionController.maxOutputPixels / 1_000_000) MP。请改小尺寸后重试。"
            alert.addButton(withTitle: "知道了")
            alert.alertStyle = .warning
            let alertLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            alert.window.level = alertLevel
            alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async {
                alert.window.level = alertLevel
                alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                alert.window.orderFrontRegardless()
            }
            alert.runModal()
            return
        }

        // 常用比例以当前选区短边为基准，长边等比扩展；尺寸预设仍按整屏取最大区域。
        let newSelection: CGRect?
        switch preset {
        case .aspect:
            newSelection = aspectRectFromSelectionShortEdge(aspect: aspect, selection: selection)
        case .size:
            newSelection = aspectFittedRect(
                aspect: aspect,
                around: CGRect(origin: .zero, size: bounds.size))
        }
        guard let newSelection else { return }

        if let output {
            let nativeScale = CGFloat(image.width) / bounds.width
            let nativeWidth = newSelection.width * nativeScale
            let nativeHeight = newSelection.height * nativeScale
            if output.width > nativeWidth + 0.5 || output.height > nativeHeight + 0.5 {
                let alert = NSAlert()
                alert.messageText = "输出尺寸超过屏幕原生像素"
                alert.informativeText = "\(Int(output.width)) × \(Int(output.height)) 需要放大，画质可能变软。"
                alert.addButton(withTitle: "继续")
                alert.addButton(withTitle: "改尺寸")
                alert.addButton(withTitle: "取消")
                alert.alertStyle = .warning
                let alertLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
                alert.window.level = alertLevel
                alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                NSApp.activate(ignoringOtherApps: true)
                // NSAlert.runModal 会把窗口重新 orderFront 到普通层级，
                // 这里在模态循环启动后再抬到遮罩之上。
                DispatchQueue.main.async {
                    alert.window.level = alertLevel
                    alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                    alert.window.orderFrontRegardless()
                    alert.window.makeKey()
                }
                let response = alert.runModal()
                if response == .alertSecondButtonReturn {
                    window?.makeKey()
                    actionBar?.showFullScreenPresetPanel(
                        prefillWidth: output.width,
                        prefillHeight: output.height)
                    return
                }
                if response == .alertThirdButtonReturn {
                    window?.makeKey()
                    return
                }
                window?.makeKey()
            }
        }

        applySelection(newSelection, outputSize: output)
    }

    /// 以当前选区短边为基准取目标比例，长边等比扩展，并限制在屏幕内。
    private func aspectRectFromSelectionShortEdge(aspect: CGFloat, selection: CGRect) -> CGRect? {
        guard aspect > 0, selection.width > 1, selection.height > 1 else { return nil }
        let base = min(selection.width, selection.height)
        var width = base
        var height = base
        if aspect >= 1 {
            width = base * aspect
        } else {
            height = base / aspect
        }
        let scale = min(1, bounds.width / width, bounds.height / height)
        width *= scale
        height *= scale
        guard width >= 4, height >= 4 else { return nil }

        var x = selection.midX - width / 2
        var y = selection.midY - height / 2
        x = min(max(0, x), bounds.width - width)
        y = min(max(0, y), bounds.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// 在屏幕内取目标比例的最大区域，尽量保持当前选区中心。
    private func aspectFittedRect(aspect: CGFloat, around rect: CGRect) -> CGRect? {
        guard aspect > 0, bounds.width > 0, bounds.height > 0 else { return nil }
        var width = bounds.width
        var height = width / aspect
        if height > bounds.height {
            height = bounds.height
            width = height * aspect
        }
        guard width >= 4, height >= 4 else { return nil }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var x = center.x - width / 2
        var y = center.y - height / 2
        x = min(max(0, x), bounds.width - width)
        y = min(max(0, y), bounds.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func applySelection(_ newSelection: CGRect, outputSize: CGSize?) {
        let oldSelection = selection
        if oldSelection.width > 1, oldSelection.height > 1,
            abs(oldSelection.width - newSelection.width) > 0.01
                || abs(oldSelection.height - newSelection.height) > 0.01
                || abs(oldSelection.minX - newSelection.minX) > 0.01
                || abs(oldSelection.minY - newSelection.minY) > 0.01
        {
            annotationModel.replaceAll(
                annotationModel.objects.map {
                    immediateRemappedObject($0, from: oldSelection, to: newSelection)
                })
        }
        selection = newSelection
        selectionOutputSize = outputSize
        selectionIsComplete = true
        layoutActionBar()
        updateCursor(at: mouse)
        needsDisplay = true
    }

    private func handle(at point: CGPoint) -> Handle? {
        Handle.allCases.first { handle in
            let center = handle.point(in: selection)
            return CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14).contains(point)
        }
    }

    private func resized(_ rect: CGRect, handle: Handle, to point: CGPoint) -> CGRect {
        var minX = rect.minX
        var maxX = rect.maxX
        var minY = rect.minY
        var maxY = rect.maxY

        switch handle {
        case .nw:
            minX = point.x
            maxY = point.y
        case .n:
            maxY = point.y
        case .ne:
            maxX = point.x
            maxY = point.y
        case .e:
            maxX = point.x
        case .se:
            maxX = point.x
            minY = point.y
        case .s:
            minY = point.y
        case .sw:
            minX = point.x
            minY = point.y
        case .w:
            minX = point.x
        }

        minX = min(max(0, minX), maxX - 4)
        maxX = min(max(minX + 4, maxX), bounds.width)
        minY = min(max(0, minY), maxY - 4)
        maxY = min(max(minY + 4, maxY), bounds.height)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func layoutActionBar() {
        guard let actionBar, selectionIsComplete, selection.width >= 4, selection.height >= 4 else {
            self.actionBar?.isHidden = true
            return
        }

        let preferred = ImmediateSelectionBarView.preferredSize
        let size = NSSize(
            width: max(1, min(preferred.width, bounds.width - 16)),
            height: preferred.height)
        let gap: CGFloat = 12
        let margin: CGFloat = 8
        var origin = CGPoint.zero
        var inside = false

        let centeredX = selection.midX - size.width / 2
        let clampedX = min(
            max(margin, centeredX), max(margin, bounds.width - size.width - margin))
        let centeredY = selection.midY - size.height / 2
        let clampedY = min(
            max(margin, centeredY), max(margin, bounds.height - size.height - margin))

        // 优先上方居中；否则下方、右侧、左侧；实在四边都放不下时贴选区顶部内侧。
        if selection.maxY + gap + size.height <= bounds.maxY - margin {
            origin = CGPoint(x: clampedX, y: selection.maxY + gap)
        } else if selection.minY - gap - size.height >= margin {
            origin = CGPoint(x: clampedX, y: selection.minY - gap - size.height)
        } else if selection.maxX + gap + size.width <= bounds.maxX - margin {
            origin = CGPoint(x: selection.maxX + gap, y: clampedY)
        } else if selection.minX - gap - size.width >= margin {
            origin = CGPoint(x: selection.minX - gap - size.width, y: clampedY)
        } else {
            inside = true
            let proposedY = selection.maxY - size.height - 8
            // 整屏截图时顶部没有空间，工具条落在屏幕底部；避开 Dock 和菜单栏。
            let screenMinY = window?.screen?.frame.minY ?? 0
            let visibleMinY = window?.screen?.visibleFrame.minY ?? screenMinY
            let bottomSafe = max(margin, visibleMinY - screenMinY + margin)
            let y =
                selection.height > bounds.height * 0.7
                ? bottomSafe
                : min(max(bottomSafe, proposedY), max(bottomSafe, bounds.height - size.height - margin))
            origin = CGPoint(x: clampedX, y: y)
        }

        actionBarInsideSelection = inside
        actionBar.frame = NSRect(origin: origin, size: size)
        actionBar.isHidden = false
    }

    private func updateCursor(at point: CGPoint) {
        guard showsActionBar, selectionIsComplete, selection.width >= 4, selection.height >= 4 else {
            NSCursor.crosshair.set()
            return
        }
        if let actionBar, !actionBar.isHidden, actionBar.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }
        if annotationTool != nil, selection.contains(point) {
            NSCursor.crosshair.set()
            return
        }
        if let selected = annotationModel.selectedObject,
            let handle = objectHandle(at: point, for: selected)
        {
            handle.cursor.set()
            return
        }
        if annotationModel.hitTest(localPoint(point)) != nil {
            NSCursor.openHand.set()
            return
        }
        if let handle = handle(at: point) {
            handle.cursor.set()
        } else if selection.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    // MARK: 就地标注

    private func localPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - selection.minX, y: selection.maxY - point.y)
    }

    private func clampedLocalPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(0, point.x), selection.width),
            y: min(max(0, point.y), selection.height))
    }

    private func setAnnotationTool(_ tool: AnnotationTool?) {
        commitTextEditing()
        annotationTool = tool
        if tool != nil {
            annotationModel.selectedID = nil
        }
        actionBar?.setTool(tool)
        needsDisplay = true
        updateCursor(at: mouse)
    }

    private func applyAnnotationStyle(_ style: AnnotationStyle) {
        annotationStyle = style
        actionBar?.setStyle(style)
        if let id = annotationModel.selectedID, var object = annotationModel.object(id: id) {
            annotationModel.checkpoint()
            object.style = style
            annotationModel.replace(object)
            refreshActionBarState()
        }
        if let editor = textEditor {
            editor.font = AnnotationTextMetrics.font(size: style.fontSize)
            editor.textColor = style.color.nsColor
        }
        needsDisplay = true
    }

    private func selectObject(_ object: AnnotationObject) {
        annotationModel.selectedID = object.id
        annotationStyle = object.style
        actionBar?.setStyle(object.style)
        needsDisplay = true
    }

    private func beginAnnotation(tool: AnnotationTool, at point: CGPoint) {
        let local = clampedLocalPoint(localPoint(point))
        switch tool {
        case .text:
            beginTextEditing(at: local)
        case .number:
            addNumber(at: local)
        default:
            let frame: CGRect
            switch tool {
            case .pen, .highlighter:
                frame = CGRect(x: local.x, y: local.y, width: 1, height: 1)
            default:
                frame = CGRect(origin: local, size: .zero)
            }
            let draft = AnnotationObject(
                frame: frame,
                kind: kind(for: tool, start: local, end: local, points: [local]),
                style: annotationStyle)
            annotationDraft = draft
            objectDrag = .draw(tool: tool, start: local)
            objectDragCheckpointed = false
            needsDisplay = true
        }
    }

    private func updateObjectDrag(_ drag: ObjectDrag, to point: CGPoint) {
        let local = clampedLocalPoint(point)
        switch drag {
        case .draw(let tool, let start):
            guard var draft = annotationDraft else { return }
            switch tool {
            case .rectangle, .ellipse, .mosaic, .blur, .solid:
                draft.frame = CGRect(
                    x: min(start.x, local.x), y: min(start.y, local.y),
                    width: abs(local.x - start.x), height: abs(local.y - start.y))
            case .arrow, .line:
                draft.kind =
                    tool == .arrow
                    ? .arrow(start: start, end: local)
                    : .line(start: start, end: local)
                draft.frame = CGRect(
                    x: min(start.x, local.x), y: min(start.y, local.y),
                    width: abs(local.x - start.x), height: abs(local.y - start.y))
            case .pen, .highlighter:
                let points = penPoints(for: draft, adding: local)
                draft.kind = tool == .pen ? .pen(points) : .highlighter(points)
                draft.frame = freehandFrame(points, padding: max(2, draft.style.lineWidth))
            default:
                break
            }
            annotationDraft = draft

        case .move(_, let start, let original):
            if !objectDragCheckpointed {
                annotationModel.checkpoint()
                objectDragCheckpointed = true
            }
            let delta = CGVector(dx: local.x - start.x, dy: local.y - start.y)
            annotationModel.replace(original.translated(by: delta))

        case .resize(_, let handle, let original):
            if !objectDragCheckpointed {
                annotationModel.checkpoint()
                objectDragCheckpointed = true
            }
            let newFrame = handle.resizedFrame(original.frame, to: local)
            annotationModel.replace(original.resized(from: original.frame, to: newFrame))
        }
    }

    private func finishObjectDrag(_ drag: ObjectDrag) {
        switch drag {
        case .draw:
            guard let draft = annotationDraft, isValid(draft) else {
                annotationDraft = nil
                return
            }
            annotationModel.checkpoint()
            annotationModel.add(draft)
            annotationModel.selectedID = nil
            annotationDraft = nil
        case .move, .resize:
            break
        }
    }

    private func kind(
        for tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint]
    ) -> AnnotationKind {
        switch tool {
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .arrow: return .arrow(start: start, end: end)
        case .line: return .line(start: start, end: end)
        case .pen: return .pen(points)
        case .highlighter: return .highlighter(points)
        case .mosaic: return .mosaic
        case .blur: return .blur
        case .solid: return .solid
        default: return .rectangle
        }
    }

    private func penPoints(for draft: AnnotationObject, adding point: CGPoint) -> [CGPoint] {
        switch draft.kind {
        case .pen(let points): return points + [point]
        case .highlighter(let points): return points + [point]
        default: return [point]
        }
    }

    private func freehandFrame(_ points: [CGPoint], padding: CGFloat) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(
            x: minX - padding, y: minY - padding,
            width: max(1, maxX - minX) + padding * 2,
            height: max(1, maxY - minY) + padding * 2)
    }

    private func isValid(_ draft: AnnotationObject) -> Bool {
        switch draft.kind {
        case .rectangle, .ellipse, .mosaic, .blur, .solid:
            return draft.frame.width >= 3 && draft.frame.height >= 3
        case .arrow(let start, let end), .line(let start, let end):
            return hypot(end.x - start.x, end.y - start.y) >= 4
        case .pen(let points), .highlighter(let points):
            return points.count >= 2
        case .text(let text):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number:
            return true
        }
    }

    private func addNumber(at point: CGPoint) {
        let diameter = min(28, min(selection.width, selection.height))
        let frame = CGRect(
            x: min(max(0, point.x - diameter / 2), max(0, selection.width - diameter)),
            y: min(max(0, point.y - diameter / 2), max(0, selection.height - diameter)),
            width: diameter,
            height: diameter)
        let object = AnnotationObject(
            frame: frame,
            kind: .number(annotationModel.nextNumber),
            style: annotationStyle)
        annotationModel.checkpoint()
        annotationModel.add(object)
        annotationModel.selectedID = nil
        refreshActionBarState()
        needsDisplay = true
    }

    private func beginTextEditing(at point: CGPoint) {
        commitTextEditing()
        let style = annotationStyle
        let maxWidth = max(40, selection.width - point.x - 6)
        let probe = AnnotationTextMetrics.size(
            for: "文字", style: style, contentScale: 1, maxWidth: maxWidth)
        let width = max(40, min(maxWidth, max(80, probe.width)))
        let height = max(30, style.fontSize * 1.7)
        let origin = CGPoint(
            x: min(
                selection.minX + point.x,
                max(selection.minX, selection.maxX - width - 2)),
            y: min(
                selection.maxY - point.y - height,
                max(selection.minY, selection.maxY - height - 2)))

        let editor = InlineAnnotationTextView(
            frame: NSRect(origin: origin, size: NSSize(width: width, height: height)))
        editor.font = AnnotationTextMetrics.font(size: style.fontSize)
        editor.textColor = style.color.nsColor
        editor.insertionPointColor = style.color.nsColor
        editor.drawsBackground = true
        editor.backgroundColor = NSColor.white.withAlphaComponent(0.94)
        editor.isRichText = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = false
        editor.textContainerInset = NSSize(width: 5, height: 4)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.wantsLayer = true
        editor.layer?.borderWidth = 1
        editor.layer?.borderColor = NSColor.controlAccentColor.cgColor
        editor.layer?.cornerRadius = 3
        editor.onCommit = { [weak self] in
            self?.commitTextEditing()
        }
        textEditor = editor
        textAnchor = point
        textStyle = style
        addSubview(editor)
        window?.makeFirstResponder(editor)
        needsDisplay = true
    }

    private func commitTextEditing() {
        guard let editor = textEditor else { return }
        let text = editor.string
        let anchor = textAnchor ?? .zero
        let style = textStyle ?? annotationStyle
        textEditor = nil
        textAnchor = nil
        textStyle = nil
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            needsDisplay = true
            return
        }

        let maxWidth = max(40, selection.width - anchor.x)
        let size = AnnotationTextMetrics.size(
            for: text, style: style, contentScale: 1, maxWidth: maxWidth)
        var origin = anchor
        if origin.x + size.width > selection.width {
            origin.x = max(0, selection.width - size.width)
        }
        if origin.y + size.height > selection.height {
            origin.y = max(0, selection.height - size.height)
        }
        let object = AnnotationObject(
            frame: CGRect(origin: origin, size: size),
            kind: .text(text),
            style: style)
        annotationModel.checkpoint()
        annotationModel.add(object)
        annotationModel.selectedID = nil
        refreshActionBarState()
        needsDisplay = true
    }

    private func objectHandle(at point: CGPoint, for object: AnnotationObject) -> ObjectHandle? {
        let frame = ImmediateAnnotationPainter.viewRect(object.frame.standardized, in: selection)
        for handle in ObjectHandle.allCases {
            let center = handle.point(in: frame)
            if CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14).contains(point) {
                return handle
            }
        }
        return nil
    }

    private func beginObjectMove(_ object: AnnotationObject, at point: CGPoint) {
        objectDrag = .move(id: object.id, start: localPoint(point), original: object)
        objectDragCheckpointed = false
        NSCursor.closedHand.set()
    }

    private func beginObjectResize(_ object: AnnotationObject, handle: ObjectHandle, at point: CGPoint) {
        objectDrag = .resize(id: object.id, handle: handle, original: object)
        objectDragCheckpointed = false
        handle.cursor.set()
    }

    private func deleteSelectedAnnotation() {
        guard let id = annotationModel.selectedID else { return }
        annotationModel.checkpoint()
        annotationModel.remove(id: id)
        refreshActionBarState()
        needsDisplay = true
    }

    private func undoAnnotation() {
        guard annotationModel.undo() else { return }
        refreshActionBarState()
        needsDisplay = true
    }

    private func redoAnnotation() {
        guard annotationModel.redo() else { return }
        refreshActionBarState()
        needsDisplay = true
    }

    private func clearAnnotations() {
        guard !annotationModel.objects.isEmpty else { return }
        annotationModel.checkpoint()
        annotationModel.clear()
        refreshActionBarState()
        needsDisplay = true
    }

    private func refreshActionBarState() {
        actionBar?.setUndoAvailability(
            canUndo: annotationModel.canUndo,
            canRedo: annotationModel.canRedo)
    }

    private func inlineTool(for character: String) -> AnnotationTool? {
        switch character {
        case "r": return .rectangle
        case "o": return .ellipse
        case "a": return .arrow
        case "t": return .text
        case "n": return .number
        case "p": return .pen
        case "h": return .highlighter
        case "m": return .mosaic
        case "b": return .blur
        case "s": return .solid
        default: return nil
        }
    }
}

/// 选区与贴图缩放共用的 8 热区定义。
enum Handle: CaseIterable, Equatable {
    case nw, n, ne, e, se, s, sw, w

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .nw: return CGPoint(x: rect.minX, y: rect.maxY)
        case .n: return CGPoint(x: rect.midX, y: rect.maxY)
        case .ne: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .e: return CGPoint(x: rect.maxX, y: rect.midY)
        case .se: return CGPoint(x: rect.maxX, y: rect.minY)
        case .s: return CGPoint(x: rect.midX, y: rect.minY)
        case .sw: return CGPoint(x: rect.minX, y: rect.minY)
        case .w: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    var cursor: NSCursor {
        switch self {
        case .n, .s: return .resizeUpDown
        case .e, .w: return .resizeLeftRight
        case .nw, .se:
            return NSCursor(
                image: NSImage(
                    systemSymbolName: "arrow.up.left.and.arrow.down.right",
                    variableValue: 1.0,
                    accessibilityDescription: nil) ?? NSImage(),
                hotSpot: NSPoint(x: 8, y: 8))
        case .ne, .sw:
            return NSCursor(
                image: NSImage(
                    systemSymbolName: "arrow.up.right.and.arrow.down.left",
                    variableValue: 1.0,
                    accessibilityDescription: nil) ?? NSImage(),
                hotSpot: NSPoint(x: 8, y: 8))
        }
    }
}
