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

/// 单行、纯图标的悬浮工具条。
/// 左侧 10 个标注工具，右侧 6 个动作；颜色/线宽/字号收进样式弹出面板。
@MainActor
final class ImmediateSelectionBarView: NSVisualEffectView, NSPopoverDelegate {

    static let preferredSize = NSSize(width: 618, height: 46)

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

    private(set) var tool: AnnotationTool?
    private(set) var style = AnnotationStyle(color: .annotationRed, lineWidth: 4, fontSize: 18)

    private var toolButtons: [AnnotationTool: ImmediateToolbarButton] = [:]
    private let styleButton = ImmediateToolbarButton(
        symbol: "paintpalette", fallbackSymbol: "paintbrush", tooltip: "样式（颜色、线宽、字号）")
    private let pinButton = ImmediateToolbarButton(symbol: "pin", tooltip: "贴图")
    private let scrollButton = ImmediateToolbarButton(
        symbol: "arrow.down.to.line", tooltip: "滚动截图")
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
    private var separators: [NSView] = []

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
                tooltip: "\(name(for: tool))（\(shortcut(for: tool))）")
            button.target = self
            button.action = #selector(toolClicked(_:))
            toolButtons[tool] = button
            addSubview(button)
        }

        styleButton.target = self
        styleButton.action = #selector(styleClicked)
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
        let buttonSize = NSSize(width: 28, height: 28)
        let y = (height - buttonSize.height) / 2

        for tool in Self.tools {
            guard let button = toolButtons[tool] else { continue }
            button.frame = NSRect(origin: CGPoint(x: x, y: y), size: buttonSize)
            x += buttonSize.width + 3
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
        saveButton.frame = NSRect(
            origin: CGPoint(x: x, y: (height - 30) / 2),
            size: NSSize(width: 32, height: 30))
    }

    private func placeSeparator(index: Int, x: inout CGFloat) {
        guard separators.indices.contains(index) else { return }
        x += 6
        separators[index].frame = NSRect(x: x, y: 12, width: 1, height: 22)
        x += 7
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
        stylePanel.update(style: style, canUndo: stylePanel.canUndo, canRedo: stylePanel.canRedo)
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
        if stylePopover.isShown {
            stylePopover.performClose(nil)
            return
        }
        stylePanel.loadViewIfNeeded()
        stylePanel.update(style: style, canUndo: stylePanel.canUndo, canRedo: stylePanel.canRedo)
        stylePopover.show(relativeTo: styleButton.bounds, of: styleButton, preferredEdge: .maxY)
    }

    @objc private func actionClicked(_ sender: ImmediateToolbarButton) {
        guard let action = action(for: sender.tag) else { return }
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

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.35 }
    }

    private var hovered = false
    private var tracking: NSTrackingArea?

    init(symbol: String, fallbackSymbol: String = "square", tooltip: String) {
        super.init(frame: .zero)
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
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
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        refreshAppearance()
    }

    private func refreshAppearance() {
        if isPrimary {
            let fill = hovered
                ? (NSColor.systemBlue.blended(withFraction: 0.12, of: .white) ?? .systemBlue)
                : NSColor.systemBlue
            layer?.backgroundColor = fill.cgColor
            contentTintColor = .white
            return
        }
        if isActive {
            layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.16).cgColor
            contentTintColor = .systemBlue
            return
        }
        if hovered {
            layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.10).cgColor
            contentTintColor = .systemBlue
            return
        }
        layer?.backgroundColor = NSColor.clear.cgColor
        contentTintColor = NSColor(calibratedWhite: 0.14, alpha: 1)
    }
}

/// 样式弹出面板：8 色、3 档线宽、3 档字号，外加撤销/重做/清除。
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
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 252, height: 208))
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
        layer?.borderColor = (isChosen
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
        layer?.backgroundColor = (isChosen
            ? NSColor.controlAccentColor.withAlphaComponent(0.16)
            : NSColor.clear).cgColor
        layer?.borderWidth = isChosen ? 1 : 0.5
        layer?.borderColor = (isChosen
            ? NSColor.controlAccentColor
            : NSColor.black.withAlphaComponent(0.15)).cgColor
    }
}
