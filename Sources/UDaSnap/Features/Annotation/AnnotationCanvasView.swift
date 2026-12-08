import AppKit
import UDaSnapCore

@MainActor
final class InlineAnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 {
            onCommit?()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.option) || flags.contains(.shift) {
                insertNewline(nil)
                return
            }
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCommit?()
    }
}

/// 标注画布。内部坐标一律使用原图像素、左上角原点；视图层再按 `zoom` 缩放。
@MainActor
final class AnnotationCanvasView: NSView {

    private enum DragMode {
        case none
        case draft
        case object(AnnotationObjectDragSession)
        case crop(start: CGPoint)
    }

    private let draftBuilder = AnnotationDraftBuilder()

    var document: AnnotationDocument {
        didSet { needsDisplay = true }
    }
    var tool: AnnotationTool = .arrow {
        didSet { needsDisplay = true }
    }
    var style: AnnotationStyle = AnnotationStyle() {
        didSet { needsDisplay = true }
    }
    var zoom: CGFloat = 1 {
        didSet {
            guard zoom != oldValue else { return }
            updateFrameSize()
            needsDisplay = true
        }
    }

    var onDocumentChange: (() -> Void)?
    var onSelectionChange: ((UUID?) -> Void)?
    var onCropChange: ((CGRect?) -> Void)?
    var onZoomRequest: ((CGFloat) -> Void)?
    var onCancel: (() -> Void)?
    var onCanvasSizeChange: (() -> Void)?
    var onToolChange: ((AnnotationTool) -> Void)?
    var isTextEditing: Bool { textSession.isEditing }
    var currentCropRect: CGRect? { cropRect }

    private let textSession = AnnotationTextEditingSession()
    private var selectedID: UUID?
    private var draft: AnnotationObject?
    private var draftStart: CGPoint = .zero
    private var dragMode: DragMode = .none
    private var cropRect: CGRect?
    private var editingTextID: UUID?
    private var pendingTextOrigin: CGPoint?
    private var pendingTextStyle: AnnotationStyle?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    init(document: AnnotationDocument) {
        self.document = document
        super.init(frame: NSRect(origin: .zero, size: document.canvasSize))
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        updateFrameSize()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func updateFrameSize() {
        let size = CGSize(
            width: document.canvasSize.width * zoom,
            height: document.canvasSize.height * zoom)
        if frame.size != size {
            setFrameSize(size)
            onCanvasSizeChange?()
        }
    }

    func refreshCanvasSize() {
        updateFrameSize()
        needsDisplay = true
        onCanvasSizeChange?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.scaleBy(x: zoom, y: zoom)
        AnnotationPainter.draw(
            document: document,
            zoom: zoom,
            selectionID: selectedID,
            draft: draft,
            editingTextID: editingTextID,
            cropRect: cropRect,
            cropActive: tool == .crop && cropRect != nil
        )
        context.restoreGState()
    }

    // MARK: - Public actions

    func setTool(_ newTool: AnnotationTool) {
        guard newTool != tool else { return }
        commitTextEditing()
        if newTool != .crop {
            cropRect = nil
            onCropChange?(nil)
        }
        if newTool != .select {
            selectedID = nil
            onSelectionChange?(nil)
        }
        tool = newTool
        needsDisplay = true
    }

    func setSelected(_ id: UUID?) {
        selectedID = id
        onSelectionChange?(id)
        needsDisplay = true
    }

    func applyCrop() {
        guard let cropRect else { return }
        commitTextEditing()
        if document.crop(to: cropRect) {
            self.cropRect = nil
            selectedID = nil
            tool = .select
            onCropChange?(nil)
            refreshCanvasSize()
            onDocumentChange?()
        }
    }

    func cancelCrop() {
        cropRect = nil
        onCropChange?(nil)
        needsDisplay = true
    }

    func rotate(clockwise: Bool) {
        commitTextEditing()
        guard document.rotate(clockwise: clockwise) else { return }
        selectedID = nil
        cropRect = nil
        onCropChange?(nil)
        refreshCanvasSize()
        onDocumentChange?()
    }

    func flipHorizontally() {
        commitTextEditing()
        guard document.flipHorizontally() else { return }
        selectedID = nil
        cropRect = nil
        onCropChange?(nil)
        refreshCanvasSize()
        onDocumentChange?()
    }

    func undo() {
        commitTextEditing()
        guard document.canUndo else { return }
        document.undo()
        selectedID = nil
        cropRect = nil
        refreshCanvasSize()
        onDocumentChange?()
    }

    func redo() {
        commitTextEditing()
        guard document.canRedo else { return }
        document.redo()
        selectedID = nil
        cropRect = nil
        refreshCanvasSize()
        onDocumentChange?()
    }

    func deleteSelection() {
        guard let selectedID, let index = document.objects.firstIndex(where: { $0.id == selectedID }) else {
            return
        }
        document.checkpoint()
        document.remove(at: index)
        self.selectedID = nil
        onSelectionChange?(nil)
        onDocumentChange?()
        needsDisplay = true
    }

    func updateStyleForSelection(_ style: AnnotationStyle) {
        guard let selectedID, let index = document.objects.firstIndex(where: { $0.id == selectedID }) else {
            return
        }
        var object = document.objects[index]
        guard object.style != style else { return }
        document.checkpoint()
        object.style = style
        document.replace(object)
        onDocumentChange?()
        needsDisplay = true
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if textSession.isEditing {
            commitTextEditing()
        }
        let point = documentPoint(for: event)

        if tool == .crop {
            dragMode = .crop(start: point)
            cropRect = CGRect(origin: point, size: .zero)
            onCropChange?(cropRect)
            needsDisplay = true
            return
        }

        if tool == .select {
            if event.clickCount == 2, let index = document.hitTest(point, tolerance: 4 / zoom) {
                if case .text = document.objects[index].kind {
                    beginEditingExistingText(at: index)
                    return
                }
            }
            if let selectedID, let index = document.objects.firstIndex(where: { $0.id == selectedID }),
                let handle = handle(at: point, for: document.objects[index])
            {
                document.checkpoint()
                dragMode = .object(
                    AnnotationObjectDragSession(
                        original: document.objects[index],
                        operation: .resize(handle: handle)))
                return
            }
            if let index = document.hitTest(point, tolerance: 4 / zoom) {
                let object = document.objects[index]
                selectedID = object.id
                onSelectionChange?(object.id)
                document.checkpoint()
                dragMode = .object(
                    AnnotationObjectDragSession(
                        original: object,
                        operation: .move(start: point)))
                needsDisplay = true
                return
            }
            selectedID = nil
            onSelectionChange?(nil)
            needsDisplay = true
            return
        }

        if tool == .text {
            beginNewText(at: point)
            return
        }
        if tool == .number {
            addNumber(at: point)
            return
        }
        beginDraft(at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = documentPoint(for: event)
        switch dragMode {
        case .none:
            break

        case .crop(let start):
            let rect = CGRect(
                x: min(start.x, point.x),
                y: min(start.y, point.y),
                width: abs(point.x - start.x),
                height: abs(point.y - start.y))
            cropRect = rect.intersection(CGRect(origin: .zero, size: document.canvasSize))
            onCropChange?(cropRect)
            needsDisplay = true

        case .object(let drag):
            document.replace(drag.object(at: point))
            needsDisplay = true

        case .draft:
            updateDraft(to: point)
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch dragMode {
        case .crop:
            if let cropRect, cropRect.width < 4 || cropRect.height < 4 {
                self.cropRect = nil
                onCropChange?(nil)
            } else {
                onCropChange?(cropRect)
            }
            dragMode = .none
            needsDisplay = true

        case .object:
            dragMode = .none
            onDocumentChange?()

        case .draft:
            finishDraft()
            dragMode = .none

        case .none:
            break
        }
    }

    private func documentPoint(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        let raw = CGPoint(x: point.x / max(zoom, 0.01), y: point.y / max(zoom, 0.01))
        let canvas = document.canvasSize
        return CGPoint(
            x: min(max(0, raw.x), max(0, canvas.width)),
            y: min(max(0, raw.y), max(0, canvas.height)))
    }

    // MARK: - Draft drawing

    private func beginDraft(at point: CGPoint) {
        guard
            let draft = draftBuilder.makeDraft(
                tool: tool,
                at: point,
                style: style)
        else { return }
        self.draft = draft
        draftStart = point
        dragMode = .draft
        needsDisplay = true
    }

    private func updateDraft(to point: CGPoint) {
        guard let draft else { return }
        self.draft = draftBuilder.updatedDraft(
            draft,
            start: draftStart,
            to: point)
        needsDisplay = true
    }

    private func finishDraft() {
        guard let draft else { return }
        defer {
            self.draft = nil
            needsDisplay = true
        }
        let valid = AnnotationDraftValidator.isValid(
            draft,
            minimumShapeSize: 4,
            penMinimumPoints: 2,
            allowSinglePointPenWithFrame: true)
        guard valid else { return }
        document.checkpoint()
        document.add(draft)
        selectedID = draft.id
        onSelectionChange?(draft.id)
        onDocumentChange?()
    }

    private func addNumber(at point: CGPoint) {
        document.checkpoint()
        let diameter = 28 * document.contentScale
        let canvas = document.canvasSize
        let frame = AnnotationDraftGeometry.numberFrame(
            at: point,
            diameter: diameter,
            canvas: canvas)
        let object = AnnotationObject(
            frame: frame,
            kind: .number(document.nextNumber),
            style: style)
        document.add(object)
        selectedID = object.id
        onSelectionChange?(object.id)
        onDocumentChange?()
        needsDisplay = true
    }

    // MARK: - Text

    private func beginNewText(at point: CGPoint) {
        commitTextEditing()
        pendingTextOrigin = point
        pendingTextStyle = style
        editingTextID = nil
        showTextEditor(text: "", origin: point, style: style)
    }

    private func beginEditingExistingText(at index: Int) {
        guard document.objects.indices.contains(index) else { return }
        commitTextEditing()
        let object = document.objects[index]
        guard case .text(let text) = object.kind else { return }
        document.checkpoint()
        selectedID = object.id
        onSelectionChange?(object.id)
        editingTextID = object.id
        pendingTextOrigin = object.frame.origin
        pendingTextStyle = object.style
        showTextEditor(text: text, origin: object.frame.origin, style: object.style)
        needsDisplay = true
    }

    private func showTextEditor(text: String, origin: CGPoint, style: AnnotationStyle) {
        let scale = document.contentScale * zoom
        let font = AnnotationTextMetrics.font(size: style.fontSize * scale)
        let canvasWidth = document.canvasSize.width * zoom
        let canvasHeight = document.canvasSize.height * zoom
        let remainingWidth = max(40, canvasWidth - origin.x * zoom - 2)
        let width = max(40, min(420 * scale, remainingWidth))
        let initialHeight = max(font.pointSize * 2.4, 32)
        let remainingHeight = max(32, canvasHeight - origin.y * zoom - 2)
        let height = min(initialHeight, remainingHeight)
        // 靠近右边/下边时把编辑框往里推，避免固定最小宽度伸出画布。
        let x = max(0, min(origin.x * zoom - 2, canvasWidth - width - 2))
        let y = max(0, min(origin.y * zoom - 2, canvasHeight - height - 2))
        let frame = NSRect(x: x, y: y, width: width, height: height)

        textSession.begin(
            in: self,
            configuration: AnnotationTextEditingSession.Configuration(
                frame: frame,
                text: text,
                font: font,
                textColor: style.color.nsColor,
                insertionPointColor: nil,
                drawsBackground: false,
                backgroundColor: nil,
                textContainerInset: NSSize(width: 3, height: 3),
                maxSize: NSSize(width: width, height: max(32, canvasHeight)),
                isVerticallyResizable: true,
                usesDelegate: true,
                autoHeight: true,
                autoHeightLimit: canvasHeight,
                refocusAsync: true,
                onCommit: { [weak self] text in self?.finishTextEditing(text) }
            ))
        needsDisplay = true
    }

    func commitTextEditing() {
        textSession.commit()
    }

    private func finishTextEditing(_ text: String) {
        let style = pendingTextStyle ?? self.style
        let origin = pendingTextOrigin ?? CGPoint(x: 0, y: 0)
        let editingID = editingTextID
        editingTextID = nil

        let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isBlank {
            if let editingID {
                document.remove(id: editingID)
                selectedID = nil
                onSelectionChange?(nil)
                onDocumentChange?()
            }
            pendingTextOrigin = nil
            pendingTextStyle = nil
            needsDisplay = true
            return
        }

        let size = AnnotationTextMetrics.size(
            for: text,
            style: style,
            contentScale: document.contentScale)
        let canvas = document.canvasSize
        let frame = CGRect(
            origin: AnnotationTextPlacement.clampedOrigin(
                origin,
                size: size,
                in: canvas),
            size: size)
        if let editingID, let index = document.objects.firstIndex(where: { $0.id == editingID }) {
            var object = document.objects[index]
            object.frame = frame
            object.kind = .text(text)
            object.style = style
            document.replace(object)
            selectedID = editingID
            onSelectionChange?(editingID)
        } else {
            document.checkpoint()
            let object = AnnotationObject(frame: frame, kind: .text(text), style: style)
            document.add(object)
            selectedID = object.id
            onSelectionChange?(object.id)
        }
        pendingTextOrigin = nil
        pendingTextStyle = nil
        onDocumentChange?()
        needsDisplay = true
    }

    // MARK: - Selection geometry

    private func handle(at point: CGPoint, for object: AnnotationObject) -> AnnotationResizeHandle? {
        let frame = object.frame.standardized
        let tolerance = 7 / max(zoom, 0.01)
        return AnnotationResizeHandle.allCases.first {
            $0.hitTest(
                point,
                in: frame,
                tolerance: tolerance,
                orientation: .topLeftOrigin)
        }
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) { return }
        switch event.keyCode {
        case 53:  // Esc
            if tool == .crop, cropRect != nil {
                cancelCrop()
            } else if selectedID != nil {
                selectedID = nil
                onSelectionChange?(nil)
                needsDisplay = true
            } else {
                onCancel?()
            }
            return
        case 51, 117:  // Delete / Forward delete
            deleteSelection()
            return
        default:
            break
        }
        guard let characters = event.charactersIgnoringModifiers?.lowercased() else {
            super.keyDown(with: event)
            return
        }
        let shortcut: AnnotationTool?
        switch characters {
        case "v": shortcut = .select
        case "r": shortcut = .rectangle
        case "o": shortcut = .ellipse
        case "a": shortcut = .arrow
        case "l": shortcut = .line
        case "t": shortcut = .text
        case "n": shortcut = .number
        case "p": shortcut = .pen
        case "h": shortcut = .highlighter
        case "m": shortcut = .mosaic
        case "b": shortcut = .blur
        case "s": shortcut = .solid
        case "c": shortcut = .crop
        default: shortcut = nil
        }
        if let shortcut {
            onToolChange?(shortcut)
            setTool(shortcut)
        } else {
            super.keyDown(with: event)
        }
    }

    override func magnify(with event: NSEvent) {
        let proposed = zoom * (1 + event.magnification)
        onZoomRequest?(proposed)
    }
}
