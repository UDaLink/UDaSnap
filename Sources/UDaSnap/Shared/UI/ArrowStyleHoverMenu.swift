import AppKit
import UDaSnapCore

/// 悬停在箭头工具上 1 秒后出现的三选一箭头形状条。
/// 只有三个与工具条同尺寸的箭头，带与操作条一致的圆角底色；三行紧挨。
@MainActor
final class ArrowStyleHoverMenu: NSObject {

    private static let menuWidth: CGFloat = 44
    private static let rowHeight: CGFloat = 26

    enum Theme {
        case immediate
        case editor
    }

    enum Direction {
        case down
        case up
    }

    var style: ArrowStyle = .tapered {
        didSet { optionsView.selectedStyle = style }
    }
    var onSelect: ((ArrowStyle) -> Void)?

    private let theme: Theme
    private let preferredDirection: Direction
    private let panel: ArrowStyleHoverWindow
    private let optionsView = ArrowStyleOptionsView()
    private weak var anchorView: NSView?
    private weak var barView: NSView?
    private var anchorTracking: NSTrackingArea?
    private var optionsTracking: NSTrackingArea?
    private var showWorkItem: DispatchWorkItem?
    private var hideWorkItem: DispatchWorkItem?
    private var eventMonitor: Any?
    private var hoveringAnchor = false

    init(theme: Theme, direction: Direction) {
        self.theme = theme
        self.preferredDirection = direction
        self.panel = ArrowStyleHoverWindow(theme: theme)
        super.init()
        panel.setContent(optionsView)
        optionsView.selectedStyle = style
        optionsView.onSelect = { [weak self] style in
            self?.choose(style)
        }
    }

    /// 把 1 秒悬停绑定到实际箭头按钮；选项条宽度与按钮同宽。
    func attach(to anchor: NSView, bar: NSView) {
        if let anchorTracking {
            anchorView?.removeTrackingArea(anchorTracking)
        }
        anchorView = anchor
        barView = bar
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil)
        anchor.addTrackingArea(tracking)
        anchorTracking = tracking

        if optionsTracking == nil {
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil)
            optionsView.addTrackingArea(area)
            optionsTracking = area
        }
    }

    func hide() {
        cancelShow()
        cancelHide()
        removeEventMonitor()
        hoveringAnchor = false
        panel.orderOut(nil)
        anchorView?.window?.makeKey()
    }

    // MARK: - Hover

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        if event.trackingArea === anchorTracking {
            hoveringAnchor = true
            cancelHide()
            scheduleShow()
        } else if event.trackingArea === optionsTracking {
            cancelHide()
        }
    }

    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        if event.trackingArea === anchorTracking {
            hoveringAnchor = false
            cancelShow()
            if panel.isVisible {
                scheduleHide(after: 0.28)
            }
        } else if event.trackingArea === optionsTracking {
            if panel.isVisible {
                scheduleHide(after: 0.16)
            }
        }
    }

    private func scheduleShow() {
        cancelShow()
        guard !panel.isVisible else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hoveringAnchor else { return }
            self.show()
        }
        showWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func scheduleHide(after delay: TimeInterval) {
        cancelHide()
        let work = DispatchWorkItem { [weak self] in
            self?.hide()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelShow() {
        showWorkItem?.cancel()
        showWorkItem = nil
    }

    private func cancelHide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
    }

    private func show() {
        guard
            let anchor = anchorView,
            let bar = barView,
            let window = anchor.window,
            let barWindow = bar.window
        else { return }

        // 鼠标已经离开箭头按钮就不要弹。
        let pointer = anchor.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard anchor.bounds.contains(pointer) else {
            hoveringAnchor = false
            return
        }

        let barRect = barWindow.convertToScreen(bar.convert(bar.bounds, to: nil))
        let anchorRect = barWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let width = Self.menuWidth
        let height = Self.rowHeight * 3
        let screen = window.screen ?? barWindow.screen ?? NSScreen.main
        guard let screen else { return }
        let visible = screen.visibleFrame
        let gap: CGFloat = 6

        var y: CGFloat
        switch preferredDirection {
        case .down:
            y = barRect.minY - height - gap
            if y < visible.minY + 4 {
                y = barRect.maxY + gap
            }
        case .up:
            y = barRect.maxY + gap
            if y + height > visible.maxY - 4 {
                y = barRect.minY - height - gap
            }
        }

        var x = anchorRect.midX - width / 2
        x = min(max(visible.minX + 4, x), visible.maxX - width - 4)
        y = min(max(visible.minY + 4, y), visible.maxY - height - 4)

        optionsView.selectedStyle = style
        panel.setFrame(
            NSRect(x: x, y: y, width: width, height: height),
            display: false)
        panel.makeKeyAndOrderFront(nil)
        installEventMonitor()
    }

    private func choose(_ style: ArrowStyle) {
        self.style = style
        onSelect?(style)
        hide()
    }

    // MARK: - Dismissal

    private func installEventMonitor() {
        removeEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.hide()
                    return nil
                }
                return event
            }
            if event.window === self.panel {
                return event
            }
            if let anchor = self.anchorView, event.window === anchor.window {
                let point = anchor.convert(event.locationInWindow, from: nil)
                if anchor.bounds.contains(point) {
                    self.hide()
                    return event
                }
            }
            self.hide()
            return event
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}

/// 无底板、无阴影的透明浮层，只负责把三枚箭头放出来并接收点击。
@MainActor
final class ArrowStyleHoverWindow: NSWindow {

    private let container = NSView()

    init(theme: ArrowStyleHoverMenu.Theme) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 44, height: 26),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        switch theme {
        case .immediate:
            level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        case .editor:
            level = .floating
        }
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = container
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeKey: Bool { true }

    func setContent(_ view: NSView) {
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
    }
}

/// 竖向三行选项，三行紧挨；每一行只画一枚箭头。底色与操作条一致。
@MainActor
final class ArrowStyleOptionsView: NSVisualEffectView {

    var onSelect: ((ArrowStyle) -> Void)?
    var selectedStyle: ArrowStyle = .tapered {
        didSet {
            for row in rows {
                row.isSelected = row.arrowStyle == selectedStyle
            }
        }
    }

    private var rows: [ArrowStyleOptionButton] = []
    private let tint = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.black.withAlphaComponent(0.18).cgColor

        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tint)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fillEqually
        stack.alignment = .width
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        for style in ArrowStyle.allCases {
            let row = ArrowStyleOptionButton(style: style)
            row.target = self
            row.action = #selector(rowClicked(_:))
            row.isSelected = style == selectedStyle
            rows.append(row)
            stack.addArrangedSubview(row)
        }

        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: trailingAnchor),
            tint.topAnchor.constraint(equalTo: topAnchor),
            tint.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func rowClicked(_ sender: ArrowStyleOptionButton) {
        onSelect?(sender.arrowStyle)
    }
}

@MainActor
final class ArrowStyleOptionButton: NSButton {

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
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        focusRingType = .none
        refusesFirstResponder = true
        setAccessibilityLabel(style.title)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        needsDisplay = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 44, height: 26)
    }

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
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor
        if isSelected || hovered {
            color = .controlAccentColor
        } else {
            color = NSColor.labelColor.withAlphaComponent(0.78)
        }

        let iconSize: CGFloat = 16
        let inset = max(1, iconSize * 0.05)
        let arrowWidth = iconSize - inset * 2
        let midY = bounds.midY
        ArrowShape.draw(
            start: CGPoint(x: bounds.midX - arrowWidth / 2, y: midY),
            end: CGPoint(x: bounds.midX + arrowWidth / 2, y: midY),
            style: arrowStyle,
            lineWidth: max(1, iconSize * 0.105),
            scale: 1,
            color: color)
    }
}
