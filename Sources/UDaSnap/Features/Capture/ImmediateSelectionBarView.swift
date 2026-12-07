import AppKit
import UDaSnapCore

/// 立即截图操作条上的动作。标注工具不再经过这里，直接由工具栏切换。
enum ImmediateSelectionAction {
    case pin
    case save
    case cancel
    case scroll
    case fullScreen
    case appWindow
    case openEditor
}

/// 全屏按钮悬浮菜单选出的预设。
/// - aspect：只改选区比例，导出仍用屏幕原生像素。
/// - size：改选区比例，并把保存 / 贴图 / 编辑器统一输出到指定像素。
enum ImmediateCapturePreset {
    case aspect(width: CGFloat, height: CGFloat)
    case size(width: CGFloat?, height: CGFloat?)
}

/// 单行、纯图标的悬浮工具条。
/// 左侧 10 个标注工具，右侧 6 个动作；颜色/线宽/字号收进样式弹出面板。
@MainActor
final class ImmediateSelectionBarView: NSVisualEffectView, NSPopoverDelegate {

    static let preferredSize = NSSize(width: 635, height: 46)

    private static let tools: [AnnotationTool] = [
        .rectangle, .ellipse, .arrow, .text, .number,
        .pen, .highlighter, .mosaic, .blur, .solid,
    ]

    var onAction: ((ImmediateSelectionAction) -> Void)?
    var onToolChange: ((AnnotationTool?) -> Void)?
    var onStyleChange: ((AnnotationStyle) -> Void)?
    var onClear: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onCapturePreset: ((ImmediateCapturePreset) -> Void)?

    private(set) var tool: AnnotationTool?
    private(set) var style = AnnotationStyle(color: .annotationRed, lineWidth: 4, fontSize: 18)

    private var toolButtons: [AnnotationTool: ImmediateToolbarButton] = [:]
    private let styleButton = ImmediateToolbarButton(
        symbol: "paintpalette", fallbackSymbol: "paintbrush", tooltip: "样式（颜色、线宽、字号）")
    private var arrowStyleMenu: ArrowStyleHoverMenu?
    private var arrowToolButton: ImmediateToolbarButton?
    private let pinButton = ImmediateToolbarButton(symbol: "pin", tooltip: "贴图")
    private let scrollButton = ImmediateToolbarButton(
        symbol: "scroll", fallbackSymbol: "doc.plaintext", tooltip: "滚动截图")
    private let fullScreenButton = ImmediateToolbarButton(
        symbol: "arrow.up.left.and.arrow.down.right", tooltip: "全屏截图")
    private let windowButton = ImmediateToolbarButton(
        symbol: "macwindow", tooltip: "应用窗口截图")
    private let editorButton = ImmediateToolbarButton(
        symbol: "square.and.pencil", tooltip: "在编辑器中打开")
    private let cancelButton = ImmediateToolbarButton(
        symbol: "xmark", tooltip: "取消")
    private let saveButton = ImmediateToolbarButton(
        symbol: "checkmark", fallbackSymbol: "checkmark.circle", tooltip: "复制并保存")

    private let stylePopover = NSPopover()
    private let stylePanel = ImmediateStylePanelController()
    private let fullScreenPanel = ImmediateFullScreenPanelController()
    private let fullScreenPanelWindow = ImmediateFullScreenPanel()
    private var fullScreenHoverWorkItem: DispatchWorkItem?
    private var fullScreenOutsideMonitor: Any?
    private var separators: [NSView] = []
    private var tooltipWorkItem: DispatchWorkItem?
    private var tooltipButton: ImmediateToolbarButton?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: 构建

    private func build() {
        material = .popover
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.black.withAlphaComponent(0.18).cgColor

        let tint = NSView(frame: bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        addSubview(tint)

        for tool in Self.tools {
            let button = ImmediateToolbarButton(
                symbol: symbol(for: tool),
                fallbackSymbol: "square",
                customImage: tool == .arrow ? ArrowShape.glyph(size: 16) : nil,
                tooltip: "\(name(for: tool))（\(shortcut(for: tool))）")
            button.target = self
            button.action = #selector(toolClicked(_:))
            if tool == .arrow {
                button.showsBackground = false
                arrowToolButton = button
            }
            toolButtons[tool] = button
            addSubview(button)
        }

        let styleMenu = ArrowStyleHoverMenu(theme: .immediate, direction: .down)
        styleMenu.style = style.arrowStyle
        styleMenu.onSelect = { [weak self] style in
            guard let self else { return }
            var next = self.style
            next.arrowStyle = style
            self.apply(next)
        }
        if let arrowToolButton {
            styleMenu.attach(to: arrowToolButton, bar: self)
        }
        arrowStyleMenu = styleMenu

        styleButton.target = self
        styleButton.action = #selector(styleClicked)
        updateStyleIconTint()
        addSubview(styleButton)

        let actionButtons: [(ImmediateToolbarButton, ImmediateSelectionAction)] = [
            (pinButton, .pin),
            (scrollButton, .scroll),
            (fullScreenButton, .fullScreen),
            (windowButton, .appWindow),
            (editorButton, .openEditor),
            (cancelButton, .cancel),
            (saveButton, .save),
        ]
        for (button, action) in actionButtons {
            button.target = self
            button.action = #selector(actionClicked(_:))
            button.tag = tag(for: action)
            addSubview(button)
        }
        saveButton.isPrimary = true
        saveButton.frame.size = NSSize(width: 32, height: 30)

        bindHoverTracking()

        for _ in 0..<4 {
            let separator = NSView(frame: .zero)
            separator.wantsLayer = true
            separator.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.16).cgColor
            separators.append(separator)
            addSubview(separator)
        }

        stylePopover.behavior = .transient
        stylePopover.animates = false
        stylePopover.delegate = self
        stylePopover.contentViewController = stylePanel
        stylePanel.onColor = { [weak self] color in
            guard let self else { return }
            var next = self.style
            next.color = color
            self.apply(next)
        }
        stylePanel.onLineWidth = { [weak self] width in
            guard let self else { return }
            var next = self.style
            next.lineWidth = width
            self.apply(next)
        }
        stylePanel.onFontSize = { [weak self] size in
            guard let self else { return }
            var next = self.style
            next.fontSize = size
            self.apply(next)
        }
        stylePanel.onUndo = { [weak self] in self?.onUndo?() }
        stylePanel.onRedo = { [weak self] in self?.onRedo?() }
        stylePanel.onClear = { [weak self] in self?.onClear?() }

        fullScreenPanel.loadViewIfNeeded()
        fullScreenPanelWindow.setContent(fullScreenPanel.view)
        fullScreenPanel.onAspect = { [weak self] width, height in
            guard let self else { return }
            self.closeFullScreenPopover()
            self.onCapturePreset?(.aspect(width: width, height: height))
        }
        fullScreenPanel.onSize = { [weak self] width, height in
            guard let self else { return }
            self.closeFullScreenPopover()
            self.onCapturePreset?(.size(width: width, height: height))
        }

        layoutBar()
    }

    // MARK: 布局

    override func layout() {
        super.layout()
        layoutBar()
    }

    private func layoutBar() {
        let height: CGFloat = 46
        var x: CGFloat = 7
        // 窄屏时压缩按钮与间距，至少让操作条落在视口内；常规宽度仍是 28pt。
        let itemCount: CGFloat = 18
        let fixedSpace: CGFloat = 120
        let available = max(1, bounds.width - 14)
        let buttonWidth = max(16, min(28, (available - fixedSpace) / itemCount))
        let buttonSize = NSSize(width: buttonWidth, height: 28)
        let y = (height - buttonSize.height) / 2

        for tool in Self.tools {
            guard let button = toolButtons[tool] else { continue }
            let width = buttonSize.width
            button.frame = NSRect(
                origin: CGPoint(x: x, y: y),
                size: NSSize(width: width, height: buttonSize.height))
            x += width + 3
        }

        placeSeparator(index: 0, x: &x)
        styleButton.frame = NSRect(origin: CGPoint(x: x, y: y), size: buttonSize)
        x += buttonSize.width
        placeSeparator(index: 1, x: &x)

        for button in [pinButton, scrollButton, fullScreenButton, windowButton] {
            button.frame = NSRect(origin: CGPoint(x: x, y: y), size: buttonSize)
            x += buttonSize.width + 3
        }
        x -= 3

        placeSeparator(index: 2, x: &x)
        editorButton.frame = NSRect(origin: CGPoint(x: x, y: y), size: buttonSize)
        x += buttonSize.width
        placeSeparator(index: 3, x: &x)

        cancelButton.frame = NSRect(origin: CGPoint(x: x, y: y), size: buttonSize)
        x += buttonSize.width + 4
        let saveWidth = max(24, buttonSize.width + 4)
        saveButton.frame = NSRect(
            origin: CGPoint(x: x, y: (height - 30) / 2),
            size: NSSize(width: saveWidth, height: 30))
    }

    private func placeSeparator(index: Int, x: inout CGFloat) {
        guard separators.indices.contains(index) else { return }
        x += 6
        separators[index].frame = NSRect(x: x, y: 12, width: 1, height: 22)
        x += 7
    }

    // MARK: 悬停名称

    private func bindHoverTracking() {
        for button in toolButtons.values {
            bindHover(button)
        }
        for button in [
            styleButton, pinButton, scrollButton, fullScreenButton,
            windowButton, editorButton, cancelButton, saveButton,
        ] {
            bindHover(button)
        }
    }

    private func bindHover(_ button: ImmediateToolbarButton) {
        button.onHoverChanged = { [weak self, weak button] hovered in
            guard let self, let button else { return }
            // 箭头按钮的悬停交给形状菜单，不再弹文字提示。
            guard button !== self.arrowToolButton else { return }
            if hovered {
                scheduleTooltip(for: button)
            } else if self.tooltipButton === button {
                cancelTooltip()
            }
            if button === self.fullScreenButton {
                fullScreenHoverChanged(hovered)
            }
        }
    }

    private func scheduleTooltip(for button: ImmediateToolbarButton) {
        cancelTooltip()
        tooltipButton = button
        let work = DispatchWorkItem { [weak button] in
            guard let button, button.window != nil else { return }
            let rect = button.convert(button.bounds, to: nil)
            let screenRect = button.window?.convertToScreen(rect) ?? .zero
            let screen = button.window?.screen ?? NSScreen.main
            if let screen {
                ImmediateTooltipPanel.shared.show(
                    text: button.tooltipText, near: screenRect, on: screen)
            }
        }
        tooltipWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func cancelTooltip() {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        tooltipButton = nil
        ImmediateTooltipPanel.shared.hide()
    }

    // MARK: 全屏预设

    var isFullScreenPopoverShown: Bool { fullScreenPanelWindow.isVisible }

    func closeFullScreenPopover(restoreFocus: Bool = true) {
        fullScreenHoverWorkItem?.cancel()
        fullScreenHoverWorkItem = nil
        if let fullScreenOutsideMonitor {
            NSEvent.removeMonitor(fullScreenOutsideMonitor)
            self.fullScreenOutsideMonitor = nil
        }
        let wasVisible = fullScreenPanelWindow.isVisible
        fullScreenPanelWindow.orderOut(nil)
        // 面板里的输入框可能抢走 key window，收起后归还给遮罩；
        // 只在确实收起过面板时做，避免窗口销毁阶段误激活遮罩。
        if wasVisible, restoreFocus {
            window?.makeKey()
        }
    }

    func showFullScreenPresetPanel(prefillWidth: CGFloat? = nil, prefillHeight: CGFloat? = nil) {
        cancelTooltip()
        if stylePopover.isShown { stylePopover.performClose(nil) }
        fullScreenPanel.loadViewIfNeeded()
        fullScreenPanel.prefill(width: prefillWidth, height: prefillHeight)

        guard let window, let screen = window.screen else { return }
        let anchor = fullScreenButton.convert(fullScreenButton.bounds, to: nil)
        let anchorOnScreen = window.convertToScreen(anchor)
        let barOnScreen = window.convertToScreen(convert(bounds, to: nil))
        fullScreenPanelWindow.show(below: anchorOnScreen, bar: barOnScreen, on: screen)
        installFullScreenOutsideMonitor()
    }

    private func installFullScreenOutsideMonitor() {
        if let fullScreenOutsideMonitor {
            NSEvent.removeMonitor(fullScreenOutsideMonitor)
            self.fullScreenOutsideMonitor = nil
        }
        fullScreenOutsideMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self else { return event }
            if event.window === self.fullScreenPanelWindow {
                return event
            }
            let clickedInsideOverlay = event.window === self.window
            self.closeFullScreenPopover(restoreFocus: clickedInsideOverlay)
            // 点在操作条上时放行，让样式/保存等按钮一次点击就生效。
            if clickedInsideOverlay {
                let point = self.convert(event.locationInWindow, from: nil)
                if self.bounds.contains(point) {
                    return event
                }
            }
            return nil
        }
    }

    private func fullScreenHoverChanged(_ hovered: Bool) {
        fullScreenHoverWorkItem?.cancel()
        fullScreenHoverWorkItem = nil
        guard hovered, !fullScreenPanelWindow.isVisible, !stylePopover.isShown else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self,
                !self.fullScreenPanelWindow.isVisible,
                !self.stylePopover.isShown
            else { return }
            self.showFullScreenPresetPanel()
        }
        fullScreenHoverWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            cancelTooltip()
            closeFullScreenPopover(restoreFocus: false)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    // MARK: 状态

    func setTool(_ tool: AnnotationTool?) {
        self.tool = tool
        for (candidate, button) in toolButtons {
            button.isActive = candidate == tool
        }
    }

    func setStyle(_ style: AnnotationStyle) {
        self.style = style
        arrowStyleMenu?.style = style.arrowStyle
        updateArrowToolIcon()
        updateStyleIconTint()
        stylePanel.update(style: style, canUndo: stylePanel.canUndo, canRedo: stylePanel.canRedo)
    }

    private func updateArrowToolIcon() {
        toolButtons[.arrow]?.image = ArrowShape.glyph(
            style: style.arrowStyle,
            size: 16)
    }

    private func updateStyleIconTint() {
        let color = style.color.nsColor
        styleButton.iconTint = color
        styleButton.iconContrastBackground = isVeryLight(color)
    }

    /// 白色 / 近白色图标放在浅色工具栏上会看不见，需要垫一层深色底。
    private func isVeryLight(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB) else { return false }
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return luminance > 0.82
    }

    func setUndoAvailability(canUndo: Bool, canRedo: Bool) {
        stylePanel.update(style: style, canUndo: canUndo, canRedo: canRedo)
    }

    /// 样式面板是否还开着。Esc 应该先收面板，而不是直接退出整次截图。
    var isStylePopoverShown: Bool { stylePopover.isShown }

    func closeStylePopover() {
        guard stylePopover.isShown else { return }
        stylePopover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        // 样式面板会短暂抢走 key window；关掉后必须把遮罩重新拿回来，
        // 否则无边框遮罩会变成“看得见但点不动”。
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
    }

    private func apply(_ style: AnnotationStyle) {
        self.style = style
        arrowStyleMenu?.style = style.arrowStyle
        updateArrowToolIcon()
        stylePanel.update(style: style, canUndo: stylePanel.canUndo, canRedo: stylePanel.canRedo)
        onStyleChange?(style)
    }

    // MARK: 交互

    @objc private func toolClicked(_ sender: ImmediateToolbarButton) {
        guard let tool = toolButtons.first(where: { $0.value === sender })?.key else { return }
        let next: AnnotationTool? = (self.tool == tool) ? nil : tool
        setTool(next)
        onToolChange?(next)
    }

    @objc private func styleClicked() {
        cancelTooltip()
        if stylePopover.isShown {
            stylePopover.performClose(nil)
            return
        }
        closeFullScreenPopover()
        stylePanel.loadViewIfNeeded()
        stylePanel.update(style: style, canUndo: stylePanel.canUndo, canRedo: stylePanel.canRedo)
        stylePopover.show(relativeTo: styleButton.bounds, of: styleButton, preferredEdge: .maxY)
    }

    @objc private func actionClicked(_ sender: ImmediateToolbarButton) {
        cancelTooltip()
        guard let action = action(for: sender.tag) else { return }
        if action == .fullScreen {
            closeFullScreenPopover()
        }
        onAction?(action)
    }

    private func tag(for action: ImmediateSelectionAction) -> Int {
        switch action {
        case .pin: return 1
        case .scroll: return 2
        case .fullScreen: return 3
        case .appWindow: return 4
        case .openEditor: return 5
        case .cancel: return 6
        case .save: return 7
        }
    }

    private func action(for tag: Int) -> ImmediateSelectionAction? {
        switch tag {
        case 1: return .pin
        case 2: return .scroll
        case 3: return .fullScreen
        case 4: return .appWindow
        case 5: return .openEditor
        case 6: return .cancel
        case 7: return .save
        default: return nil
        }
    }

    // MARK: 工具元数据

    private func symbol(for tool: AnnotationTool) -> String {
        switch tool {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .text: return "textformat"
        case .number: return "number.circle"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .mosaic: return "square.grid.3x3.fill"
        case .blur: return "drop.halffull"
        case .solid: return "square.fill"
        case .crop: return "crop"
        case .select: return "cursorarrow"
        }
    }

    private func name(for tool: AnnotationTool) -> String {
        switch tool {
        case .rectangle: return "矩形"
        case .ellipse: return "椭圆"
        case .arrow: return "箭头"
        case .line: return "直线"
        case .text: return "文字"
        case .number: return "序号"
        case .pen: return "画笔"
        case .highlighter: return "高亮"
        case .mosaic: return "马赛克"
        case .blur: return "模糊"
        case .solid: return "色块"
        case .crop: return "裁剪"
        case .select: return "选择"
        }
    }

    private func shortcut(for tool: AnnotationTool) -> String {
        switch tool {
        case .rectangle: return "R"
        case .ellipse: return "O"
        case .arrow: return "A"
        case .line: return "L"
        case .text: return "T"
        case .number: return "N"
        case .pen: return "P"
        case .highlighter: return "H"
        case .mosaic: return "M"
        case .blur: return "B"
        case .solid: return "S"
        case .crop: return "C"
        case .select: return "V"
        }
    }
}

/// 工具条上的图标按钮。无边框、悬停变蓝、激活保持淡蓝底。
@MainActor
final class ImmediateToolbarButton: NSButton {
    var isActive = false {
        didSet { refreshAppearance() }
    }
    var isPrimary = false {
        didSet { refreshAppearance() }
    }
    /// 箭头工具加宽后只显示图标，不铺任何底色。
    var showsBackground = true {
        didSet { refreshAppearance() }
    }
    /// 给样式按钮用：图标本身始终跟随当前颜色，而不是悬停变蓝。
    var iconTint: NSColor? {
        didSet { refreshAppearance() }
    }
    /// 近白色图标需要深色底才能看清。
    var iconContrastBackground = false {
        didSet { refreshAppearance() }
    }
    let tooltipText: String
    var onHoverChanged: ((Bool) -> Void)?

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.35 }
    }

    private var hovered = false
    private var tracking: NSTrackingArea?

    init(
        symbol: String,
        fallbackSymbol: String = "square",
        customImage: NSImage? = nil,
        tooltip: String
    ) {
        self.tooltipText = tooltip
        super.init(frame: .zero)
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image =
            customImage
            ?? NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(configuration)
            ?? NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(configuration)
        self.image = image
        self.toolTip = tooltip
        setAccessibilityLabel(tooltip)
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.cornerRadius = 6
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        refreshAppearance()
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        refreshAppearance()
        onHoverChanged?(false)
    }

    private func refreshAppearance() {
        if !showsBackground {
            layer?.backgroundColor = NSColor.clear.cgColor
            if isActive || hovered {
                contentTintColor = iconTint ?? .systemBlue
            } else {
                contentTintColor = iconTint ?? NSColor(calibratedWhite: 0.14, alpha: 1)
            }
            return
        }
        if isPrimary {
            let fill =
                hovered
                ? (NSColor.systemBlue.blended(withFraction: 0.12, of: .white) ?? .systemBlue)
                : NSColor.systemBlue
            layer?.backgroundColor = fill.cgColor
            contentTintColor = .white
            return
        }
        if isActive {
            layer?.backgroundColor =
                iconContrastBackground
                ? NSColor.black.withAlphaComponent(0.22).cgColor
                : NSColor.systemBlue.withAlphaComponent(0.16).cgColor
            contentTintColor = iconTint ?? .systemBlue
            return
        }
        if hovered {
            layer?.backgroundColor =
                iconContrastBackground
                ? NSColor.black.withAlphaComponent(0.28).cgColor
                : NSColor.systemBlue.withAlphaComponent(0.10).cgColor
            contentTintColor = iconTint ?? .systemBlue
            return
        }
        layer?.backgroundColor =
            iconContrastBackground
            ? NSColor.black.withAlphaComponent(0.20).cgColor
            : NSColor.clear.cgColor
        contentTintColor = iconTint ?? NSColor(calibratedWhite: 0.14, alpha: 1)
    }
}

/// 遮罩处于 screenSaver 层级，系统原生 tooltip 不会浮到它上面，
/// 这里用同层级的无交互小面板补一个可控的悬停名称。
@MainActor
final class ImmediateTooltipPanel: NSPanel {
    static let shared = ImmediateTooltipPanel()

    private let label = NSTextField(labelWithString: "")

    private init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        sharingType = .none
        hidesOnDeactivate = true

        let background = NSView(frame: .zero)
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        background.layer?.cornerRadius = 5
        contentView = background

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byClipping
        background.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(text: String, near anchor: NSRect, on screen: NSScreen) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let width = ceil(textSize.width) + 16
        let height = ceil(textSize.height) + 10
        let visible = screen.visibleFrame
        var x = anchor.midX - width / 2
        var y = anchor.maxY + 6
        if y + height > visible.maxY {
            y = anchor.minY - height - 6
        }
        x = min(max(visible.minX + 4, x), visible.maxX - width - 4)
        y = min(max(visible.minY + 4, y), visible.maxY - height - 4)

        setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        label.frame = NSRect(x: 8, y: 5, width: width - 16, height: height - 10)
        label.stringValue = text
        orderFrontRegardless()
    }

    func hide() {
        orderOut(nil)
    }
}

/// 全屏按钮的悬浮预设面板窗口。
/// 遮罩在 screenSaver 层级，普通 NSPopover 收不到按钮点击，这里用同级非激活面板。
@MainActor
final class ImmediateFullScreenPanel: NSPanel {

    private let container = NSVisualEffectView()
    private var content: NSView?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 276),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        container.material = .popover
        container.blendingMode = .withinWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.black.withAlphaComponent(0.16).cgColor
        contentView = container
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeKey: Bool { true }

    func setContent(_ view: NSView) {
        content?.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        content = view
    }

    func show(below anchor: NSRect, bar: NSRect, on screen: NSScreen) {
        let size = frame.size
        let visible = screen.visibleFrame
        var x = anchor.midX - size.width / 2
        var y = bar.minY - size.height - 8
        if y < visible.minY + 6 {
            y = bar.maxY + 8
        }
        x = min(max(visible.minX + 6, x), visible.maxX - size.width - 6)
        y = min(max(visible.minY + 6, y), visible.maxY - size.height - 6)
        setFrameOrigin(NSPoint(x: x, y: y))
        orderFrontRegardless()
    }
}

/// 全屏按钮的悬浮预设面板：常用比例、常用尺寸、自定义像素。
@MainActor
final class ImmediateFullScreenPanelController: NSViewController {

    var onAspect: ((CGFloat, CGFloat) -> Void)?
    var onSize: ((CGFloat?, CGFloat?) -> Void)?

    private let ratios: [(CGFloat, CGFloat, String)] = [
        (1, 1, "1:1"),
        (4, 3, "4:3"),
        (3, 4, "3:4"),
        (16, 9, "16:9"),
        (9, 16, "9:16"),
    ]
    private let sizes: [(Int, Int)] = [
        (1280, 720), (1920, 1080), (2560, 1440),
        (3840, 2160), (1080, 1080), (1080, 1920),
    ]
    private let widthField = NSTextField()
    private let heightField = NSTextField()

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 276))
        view = container

        let title = label("全屏尺寸", font: .systemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        title.frame = NSRect(x: 14, y: 252, width: 160, height: 16)
        container.addSubview(title)

        let ratioLabel = label("常用比例", font: .systemFont(ofSize: 10, weight: .medium), color: .secondaryLabelColor)
        ratioLabel.frame = NSRect(x: 14, y: 230, width: 80, height: 14)
        container.addSubview(ratioLabel)

        for (index, ratio) in ratios.enumerated() {
            let button = NSButton(title: ratio.2, target: self, action: #selector(ratioClicked(_:)))
            button.tag = index
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 10, weight: .medium)
            button.frame = NSRect(x: 12 + CGFloat(index) * 56, y: 198, width: 52, height: 26)
            container.addSubview(button)
        }

        let sizeLabel = label("常用尺寸", font: .systemFont(ofSize: 10, weight: .medium), color: .secondaryLabelColor)
        sizeLabel.frame = NSRect(x: 14, y: 176, width: 80, height: 14)
        container.addSubview(sizeLabel)

        for (index, size) in sizes.enumerated() {
            let button = NSButton(
                title: "\(size.0)×\(size.1)",
                target: self,
                action: #selector(sizeClicked(_:)))
            button.tag = index
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            button.frame = NSRect(
                x: 12 + CGFloat(index % 2) * 138,
                y: 146 - CGFloat(index / 2) * 30,
                width: 132,
                height: 24)
            container.addSubview(button)
        }

        let separator = NSView(frame: NSRect(x: 14, y: 78, width: 272, height: 1))
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        container.addSubview(separator)

        let customLabel = label(
            "自定义尺寸（px）", font: .systemFont(ofSize: 10, weight: .medium), color: .secondaryLabelColor)
        customLabel.frame = NSRect(x: 14, y: 58, width: 160, height: 14)
        container.addSubview(customLabel)

        configureField(widthField, placeholder: "宽")
        configureField(heightField, placeholder: "高")
        widthField.frame = NSRect(x: 12, y: 24, width: 78, height: 24)
        heightField.frame = NSRect(x: 110, y: 24, width: 78, height: 24)
        container.addSubview(widthField)
        container.addSubview(heightField)

        let times = label("×", font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        times.frame = NSRect(x: 94, y: 29, width: 12, height: 14)
        container.addSubview(times)

        let unit = label("px", font: .systemFont(ofSize: 10), color: .tertiaryLabelColor)
        unit.frame = NSRect(x: 192, y: 29, width: 18, height: 14)
        container.addSubview(unit)

        let apply = NSButton(title: "应用", target: self, action: #selector(applyCustom))
        apply.bezelStyle = .rounded
        apply.controlSize = .small
        apply.keyEquivalent = "\r"
        apply.frame = NSRect(x: 214, y: 24, width: 74, height: 24)
        container.addSubview(apply)

        let hint = label("留空一项按当前选区比例补齐", font: .systemFont(ofSize: 9), color: .tertiaryLabelColor)
        hint.frame = NSRect(x: 14, y: 8, width: 260, height: 12)
        container.addSubview(hint)
    }

    func prefill(width: CGFloat?, height: CGFloat?) {
        loadViewIfNeeded()
        widthField.stringValue = width.map { "\(Int($0.rounded()))" } ?? ""
        heightField.stringValue = height.map { "\(Int($0.rounded()))" } ?? ""
    }

    private func configureField(_ field: NSTextField, placeholder: String) {
        field.placeholderString = placeholder
        field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.controlSize = .small
        field.target = self
        field.action = #selector(applyCustom)
    }

    private func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.lineBreakMode = .byClipping
        return field
    }

    @objc private func ratioClicked(_ sender: NSButton) {
        guard ratios.indices.contains(sender.tag) else { return }
        let ratio = ratios[sender.tag]
        onAspect?(ratio.0, ratio.1)
    }

    @objc private func sizeClicked(_ sender: NSButton) {
        guard sizes.indices.contains(sender.tag) else { return }
        let size = sizes[sender.tag]
        onSize?(CGFloat(size.0), CGFloat(size.1))
    }

    @objc private func applyCustom() {
        let widthText = widthField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let heightText = heightField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !widthText.isEmpty || !heightText.isEmpty else {
            NSSound.beep()
            return
        }

        let width = Int(widthText)
        let height = Int(heightText)
        if (!widthText.isEmpty && width == nil) || (!heightText.isEmpty && height == nil) {
            NSSound.beep()
            return
        }
        if let width, !(16...16384).contains(width) {
            NSSound.beep()
            return
        }
        if let height, !(16...16384).contains(height) {
            NSSound.beep()
            return
        }
        onSize?(width.map(CGFloat.init), height.map(CGFloat.init))
    }
}

/// 样式弹出面板：8 色、5 档线宽、6 档字号，外加撤销/重做/清除。
@MainActor
final class ImmediateStylePanelController: NSViewController {

    var onColor: ((AnnotationColor) -> Void)?
    var onLineWidth: ((CGFloat) -> Void)?
    var onFontSize: ((CGFloat) -> Void)?
    var onClear: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    private(set) var canUndo = false
    private(set) var canRedo = false

    private var swatches: [StyleSwatchButton] = []
    private var widthChips: [StyleChipButton] = []
    private var sizeChips: [StyleChipButton] = []
    private let undoButton = ImmediateToolbarButton(
        symbol: "arrow.uturn.backward", tooltip: "撤销（⌘Z）")
    private let redoButton = ImmediateToolbarButton(
        symbol: "arrow.uturn.forward", tooltip: "重做（⌘⇧Z）")
    private let clearButton = NSButton(title: "清除全部", target: nil, action: nil)

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 208))
        view = container
        preferredContentSize = container.frame.size

        let title = label("标注样式", font: .systemFont(ofSize: 11, weight: .semibold), color: .secondaryLabelColor)
        title.frame = NSRect(x: 14, y: 182, width: 120, height: 14)
        container.addSubview(title)

        for (index, color) in AnnotationColor.palette.enumerated() {
            let swatch = StyleSwatchButton(color: color)
            swatch.tag = index
            swatch.target = self
            swatch.action = #selector(colorClicked(_:))
            swatch.frame = NSRect(x: 14 + CGFloat(index) * 28, y: 148, width: 22, height: 22)
            swatches.append(swatch)
            container.addSubview(swatch)
        }

        addSeparator(to: container, y: 136)

        let widthLabel = label("线宽", font: .systemFont(ofSize: 10, weight: .medium), color: .secondaryLabelColor)
        widthLabel.frame = NSRect(x: 14, y: 106, width: 30, height: 14)
        container.addSubview(widthLabel)

        for (index, width) in AnnotationStyle.lineWidths.enumerated() {
            let chip = StyleChipButton(title: "\(Int(width))")
            chip.tag = index
            chip.target = self
            chip.action = #selector(widthClicked(_:))
            chip.frame = NSRect(x: 50 + CGFloat(index) * 40, y: 101, width: 36, height: 24)
            widthChips.append(chip)
            container.addSubview(chip)
        }

        let sizeLabel = label("字号", font: .systemFont(ofSize: 10, weight: .medium), color: .secondaryLabelColor)
        sizeLabel.frame = NSRect(x: 14, y: 72, width: 30, height: 14)
        container.addSubview(sizeLabel)

        for (index, size) in AnnotationStyle.fontSizes.enumerated() {
            let chip = StyleChipButton(title: "\(Int(size))")
            chip.tag = index
            chip.target = self
            chip.action = #selector(sizeClicked(_:))
            chip.frame = NSRect(x: 50 + CGFloat(index) * 40, y: 67, width: 36, height: 24)
            sizeChips.append(chip)
            container.addSubview(chip)
        }

        addSeparator(to: container, y: 55)

        undoButton.target = self
        undoButton.action = #selector(undoClicked)
        undoButton.frame = NSRect(x: 14, y: 19, width: 26, height: 26)
        container.addSubview(undoButton)

        redoButton.target = self
        redoButton.action = #selector(redoClicked)
        redoButton.frame = NSRect(x: 46, y: 19, width: 26, height: 26)
        container.addSubview(redoButton)

        clearButton.target = self
        clearButton.action = #selector(clearClicked)
        clearButton.isBordered = false
        clearButton.font = .systemFont(ofSize: 11, weight: .medium)
        clearButton.contentTintColor = .systemRed
        clearButton.frame = NSRect(x: 164, y: 22, width: 74, height: 20)
        container.addSubview(clearButton)

        let hint = label(
            "选中对象时，样式会应用到该对象",
            font: .systemFont(ofSize: 9),
            color: .tertiaryLabelColor)
        hint.frame = NSRect(x: 14, y: 6, width: 220, height: 12)
        container.addSubview(hint)
    }

    func update(style: AnnotationStyle, canUndo: Bool, canRedo: Bool) {
        self.canUndo = canUndo
        self.canRedo = canRedo
        guard isViewLoaded else { return }

        for (index, color) in AnnotationColor.palette.enumerated() where swatches.indices.contains(index) {
            swatches[index].isChosen = color == style.color
        }
        for (index, width) in AnnotationStyle.lineWidths.enumerated() where widthChips.indices.contains(index) {
            widthChips[index].isChosen = abs(width - style.lineWidth) < 0.01
        }
        for (index, size) in AnnotationStyle.fontSizes.enumerated() where sizeChips.indices.contains(index) {
            sizeChips[index].isChosen = abs(size - style.fontSize) < 0.01
        }
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = canRedo
        clearButton.isEnabled = true
    }

    @objc private func colorClicked(_ sender: StyleSwatchButton) {
        guard AnnotationColor.palette.indices.contains(sender.tag) else { return }
        onColor?(AnnotationColor.palette[sender.tag])
    }

    @objc private func widthClicked(_ sender: StyleChipButton) {
        guard AnnotationStyle.lineWidths.indices.contains(sender.tag) else { return }
        onLineWidth?(AnnotationStyle.lineWidths[sender.tag])
    }

    @objc private func sizeClicked(_ sender: StyleChipButton) {
        guard AnnotationStyle.fontSizes.indices.contains(sender.tag) else { return }
        onFontSize?(AnnotationStyle.fontSizes[sender.tag])
    }

    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func clearClicked() { onClear?() }

    private func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        return field
    }

    private func addSeparator(to container: NSView, y: CGFloat) {
        let separator = NSView(frame: NSRect(x: 14, y: y, width: 224, height: 1))
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        container.addSubview(separator)
    }
}

@MainActor
final class StyleSwatchButton: NSButton {
    var isChosen = false {
        didSet { refresh() }
    }
    private let swatchColor: AnnotationColor

    init(color: AnnotationColor) {
        self.swatchColor = color
        super.init(frame: .zero)
        title = ""
        attributedTitle = NSAttributedString(string: "")
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.cornerRadius = 11
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refresh() {
        layer?.backgroundColor = swatchColor.nsColor.cgColor
        layer?.borderWidth = isChosen ? 2.5 : 1
        layer?.borderColor =
            (isChosen
            ? NSColor.controlAccentColor
            : NSColor.black.withAlphaComponent(0.20)).cgColor
    }
}

@MainActor
final class StyleChipButton: NSButton {
    var isChosen = false {
        didSet { refresh() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        font = .systemFont(ofSize: 11, weight: .medium)
        wantsLayer = true
        layer?.cornerRadius = 5
        refresh()
    }

    convenience init(title: String) {
        self.init(frame: .zero)
        self.title = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refresh() {
        layer?.backgroundColor =
            (isChosen
            ? NSColor.controlAccentColor.withAlphaComponent(0.16)
            : NSColor.clear).cgColor
        layer?.borderWidth = isChosen ? 1 : 0.5
        layer?.borderColor =
            (isChosen
            ? NSColor.controlAccentColor
            : NSColor.black.withAlphaComponent(0.15)).cgColor
    }
}
