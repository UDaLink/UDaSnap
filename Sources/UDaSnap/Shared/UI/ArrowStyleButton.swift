import AppKit
import UDaSnapCore

/// 工具条上的「箭头形状」下拉：左侧显示当前箭头预览，右侧 chevron。
/// 立即截图操作条和标注编辑器共用，只负责切换形状，不负责切换工具。
@MainActor
final class ArrowStyleButton: NSButton {

    enum Theme {
        case immediate
        case editor
    }

    enum MenuDirection {
        case down
        case up
    }

    var style: ArrowStyle = .tapered {
        didSet {
            guard style != oldValue else { return }
            needsDisplay = true
            toolTip = "箭头形状：\(style.title)"
        }
    }
    var onSelect: ((ArrowStyle) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    let tooltipText = "箭头形状"

    private let theme: Theme
    private let menuDirection: MenuDirection
    private let menuPanel = ArrowStyleMenuPanel()
    private let menuController = ArrowStyleMenuController()
    private var hovered = false
    private var tracking: NSTrackingArea?
    private var outsideMonitor: Any?

    init(theme: Theme, menuDirection: MenuDirection = .down) {
        self.theme = theme
        self.menuDirection = menuDirection
        super.init(frame: .zero)
        toolTip = "箭头形状：\(style.title)"
        setAccessibilityLabel("箭头形状")
        title = ""
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .noImage
        focusRingType = .none
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        target = self
        action = #selector(showMenu)

        menuPanel.setContent(menuController.view)
        menuController.onSelect = { [weak self] style in
            guard let self else { return }
            self.style = style
            self.onSelect?(style)
            self.closeMenu()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 64, height: 28)
    }

    override var acceptsFirstResponder: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
        needsDisplay = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
        onHoverChanged?(false)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let background = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: 6,
            yRadius: 6)
        switch theme {
        case .immediate:
            NSColor.white.withAlphaComponent(hovered ? 0.88 : 0.68).setFill()
        case .editor:
            NSColor.controlBackgroundColor.setFill()
        }
        background.fill()

        if hovered {
            NSColor.systemBlue.withAlphaComponent(0.10).setFill()
            background.fill()
        }
        switch theme {
        case .immediate:
            NSColor.black.withAlphaComponent(0.14).setStroke()
        case .editor:
            NSColor.separatorColor.withAlphaComponent(0.9).setStroke()
        }
        background.lineWidth = 1
        background.stroke()

        let arrowColor: NSColor = theme == .immediate
            ? NSColor(calibratedWhite: 0.14, alpha: 1)
            : .labelColor
        let start = CGPoint(x: 7, y: bounds.midY)
        let end = CGPoint(x: bounds.maxX - 20, y: bounds.midY)
        ArrowShape.draw(
            start: start,
            end: end,
            style: style,
            lineWidth: 1.55,
            scale: 1,
            color: arrowColor)

        let chevron = NSBezierPath()
        let centerX = bounds.maxX - 11
        chevron.move(to: CGPoint(x: centerX - 3.5, y: bounds.midY + 2))
        chevron.line(to: CGPoint(x: centerX, y: bounds.midY - 1.5))
        chevron.line(to: CGPoint(x: centerX + 3.5, y: bounds.midY + 2))
        chevron.lineWidth = 1.3
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        arrowColor.withAlphaComponent(0.72).setStroke()
        chevron.stroke()
    }

    @objc private func showMenu() {
        guard isEnabled else { return }
        onHoverChanged?(false)
        hovered = false
        needsDisplay = true

        menuController.selectedStyle = style
        menuPanel.setContent(menuController.view)
        guard let window, let screen = window.screen else { return }
        let anchor = window.convertToScreen(convert(bounds, to: nil))
        menuPanel.show(relativeTo: anchor, direction: menuDirection, on: screen)
        installOutsideMonitor()
    }

    private func installOutsideMonitor() {
        removeOutsideMonitor()
        outsideMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self else { return event }
            if event.window === self.menuPanel {
                return event
            }
            if event.window === self.window {
                let point = self.convert(event.locationInWindow, from: nil)
                if self.bounds.contains(point) {
                    self.closeMenu()
                    return event
                }
            }
            self.closeMenu()
            return nil
        }
    }

    private func removeOutsideMonitor() {
        if let outsideMonitor {
            NSEvent.removeMonitor(outsideMonitor)
            self.outsideMonitor = nil
        }
    }

    private func closeMenu() {
        removeOutsideMonitor()
        menuPanel.orderOut(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
    }
}

/// 下拉面板。遮罩在 screenSaver 层级，普通 NSMenu / NSPopover 的窗口层级
/// 不足以稳定接收点击，这里用同级但更高一层的非激活面板承载三行选项。
@MainActor
final class ArrowStyleMenuPanel: NSPanel {

    private let container = NSVisualEffectView()
    private var content: NSView?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 196, height: 118),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = true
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

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeKey: Bool { true }

    func setContent(_ view: NSView) {
        content?.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        content = view
    }

    func show(relativeTo anchor: NSRect, direction: ArrowStyleButton.MenuDirection, on screen: NSScreen) {
        let size = frame.size
        let visible = screen.visibleFrame
        var x = anchor.midX - size.width / 2
        var y = direction == .down
            ? anchor.minY - size.height - 6
            : anchor.maxY + 6
        x = min(max(visible.minX + 6, x), visible.maxX - size.width - 6)
        y = min(max(visible.minY + 6, y), visible.maxY - size.height - 6)
        setFrameOrigin(NSPoint(x: x, y: y))
        makeKeyAndOrderFront(nil)
    }
}

/// 下拉里的三行：左边形状预览，中间名称，右边当前项勾选。
@MainActor
final class ArrowStyleMenuController: NSViewController {

    var onSelect: ((ArrowStyle) -> Void)?
    var selectedStyle: ArrowStyle = .tapered {
        didSet {
            guard isViewLoaded else { return }
            for row in rows {
                row.isSelected = row.arrowStyle == selectedStyle
            }
        }
    }

    private var rows: [ArrowStyleMenuRow] = []

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 196, height: 118))
        preferredContentSize = container.frame.size
        view = container

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 1
        stack.alignment = .width
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        for style in ArrowStyle.allCases {
            let row = ArrowStyleMenuRow(style: style)
            row.target = self
            row.action = #selector(rowClicked(_:))
            row.isSelected = style == selectedStyle
            rows.append(row)
            stack.addArrangedSubview(row)
        }

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
        ])
    }

    @objc private func rowClicked(_ sender: ArrowStyleMenuRow) {
        onSelect?(sender.arrowStyle)
    }
}

@MainActor
final class ArrowStyleMenuRow: NSButton {

    let arrowStyle: ArrowStyle
    var isSelected = false {
        didSet { needsDisplay = true }
    }

    private var hovered = false
    private var tracking: NSTrackingArea?

    init(style: ArrowStyle) {
        self.arrowStyle = style
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        refusesFirstResponder = true
        toolTip = style.title
        setAccessibilityLabel(style.title)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        needsDisplay = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 184, height: 34)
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
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rowRect = bounds.insetBy(dx: 1, dy: 1)
        if hovered || isSelected {
            let fill = hovered
                ? NSColor.labelColor.withAlphaComponent(0.07)
                : NSColor.controlAccentColor.withAlphaComponent(0.12)
            fill.setFill()
            NSBezierPath(roundedRect: rowRect, xRadius: 5, yRadius: 5).fill()
        }

        let start = CGPoint(x: 10, y: bounds.midY)
        let end = CGPoint(x: 48, y: bounds.midY)
        ArrowShape.draw(
            start: start,
            end: end,
            style: arrowStyle,
            lineWidth: 1.7,
            scale: 1,
            color: .labelColor)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]
        let text = arrowStyle.title as NSString
        let size = text.size(withAttributes: attributes)
        text.draw(
            at: NSPoint(x: 58, y: bounds.midY - size.height / 2),
            withAttributes: attributes)

        if isSelected {
            let check = NSBezierPath()
            let x = bounds.maxX - 20
            let y = bounds.midY
            check.move(to: CGPoint(x: x - 5, y: y))
            check.line(to: CGPoint(x: x - 1.5, y: y - 3.5))
            check.line(to: CGPoint(x: x + 5, y: y + 4))
            check.lineWidth = 1.6
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.controlAccentColor.setStroke()
            check.stroke()
        }
    }
}
