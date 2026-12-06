import AppKit
import UDaSnapCore

/// 立即截图工具条上的对象手柄。与标注编辑器的 8 向手柄一致。
enum ObjectHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .top: return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    var cursor: NSCursor {
        switch self {
        case .top, .bottom: return .resizeUpDown
        case .left, .right: return .resizeLeftRight
        case .topLeft, .bottomRight:
            return NSCursor(
                image: NSImage(
                    systemSymbolName: "arrow.up.left.and.arrow.down.right",
                    variableValue: 1.0,
                    accessibilityDescription: nil) ?? NSImage(),
                hotSpot: NSPoint(x: 8, y: 8))
        case .topRight, .bottomLeft:
            return NSCursor(
                image: NSImage(
                    systemSymbolName: "arrow.up.right.and.arrow.down.left",
                    variableValue: 1.0,
                    accessibilityDescription: nil) ?? NSImage(),
                hotSpot: NSPoint(x: 8, y: 8))
        }
    }

    func resizedFrame(_ frame: CGRect, to point: CGPoint) -> CGRect {
        let original = frame.standardized
        var minX = original.minX
        var maxX = original.maxX
        var minY = original.minY
        var maxY = original.maxY
        switch self {
        case .topLeft:
            minX = point.x
            minY = point.y
        case .top:
            minY = point.y
        case .topRight:
            maxX = point.x
            minY = point.y
        case .right:
            maxX = point.x
        case .bottomRight:
            maxX = point.x
            maxY = point.y
        case .bottom:
            maxY = point.y
        case .bottomLeft:
            minX = point.x
            maxY = point.y
        case .left:
            minX = point.x
        }

        let minimum: CGFloat = 6
        if maxX - minX < minimum {
            if self == .topLeft || self == .bottomLeft || self == .left {
                minX = maxX - minimum
            } else {
                maxX = minX + minimum
            }
        }
        if maxY - minY < minimum {
            if self == .topLeft || self == .topRight || self == .top {
                minY = maxY - minimum
            } else {
                maxY = minY + minimum
            }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// 就地标注的对象仓库。坐标一律是“选区左上角为原点、y 向下”的 point。
/// 与 AnnotationDocument 保持同样的撤销语义，但不绑定图片，方便遮罩层实时绘制。
@MainActor
final class ImmediateAnnotationModel {
    private(set) var objects: [AnnotationObject] = []
    var selectedID: UUID?

    private var undoStack: [[AnnotationObject]] = []
    private var redoStack: [[AnnotationObject]] = []
    private let maxHistory = 60

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var selectedObject: AnnotationObject? {
        guard let selectedID else { return nil }
        return object(id: selectedID)
    }
    var nextNumber: Int {
        (objects.compactMap {
            if case .number(let value) = $0.kind { return value }
            return nil
        }.max() ?? 0) + 1
    }

    func object(id: UUID) -> AnnotationObject? {
        objects.first { $0.id == id }
    }

    func checkpoint() {
        undoStack.append(objects)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
    }

    @discardableResult
    func undo() -> Bool {
        guard let snapshot = undoStack.popLast() else { return false }
        redoStack.append(objects)
        objects = snapshot
        if let selectedID, !objects.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let snapshot = redoStack.popLast() else { return false }
        undoStack.append(objects)
        objects = snapshot
        if let selectedID, !objects.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
        return true
    }

    func add(_ object: AnnotationObject) {
        objects.append(object)
        selectedID = object.id
    }

    func replace(_ object: AnnotationObject) {
        guard let index = objects.firstIndex(where: { $0.id == object.id }) else { return }
        objects[index] = object
    }

    func replaceAll(_ newObjects: [AnnotationObject]) {
        objects = newObjects
        if let selectedID, !objects.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    func remove(id: UUID) {
        objects.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
    }

    func clear() {
        objects.removeAll()
        selectedID = nil
    }

    /// 新一次框选：丢弃对象，同时清空历史，避免撤销跨截图会话。
    func reset() {
        objects.removeAll()
        selectedID = nil
        undoStack.removeAll()
        redoStack.removeAll()
    }

    func hitTest(_ point: CGPoint) -> AnnotationObject? {
        for object in objects.reversed() where object.hitTest(point, tolerance: 3) {
            return object
        }
        return nil
    }

    /// 选区缩放时，标注按同一比例缩放，保持“贴着内容”的位置关系。
    func scaleAll(sx: CGFloat, sy: CGFloat) {
        objects = objects.map { immediateScaledObject($0, sx: sx, sy: sy) }
    }

}

/// 选区缩放时，按比例缩放单个对象。point 坐标，字号随较小边缩放。
/// anchorX/anchorY 是缩放锚点在对象坐标系（选区左上角原点）里的位置；
/// 拖拽选区手柄时传入对侧边角，标注才会跟着被拖动的那一侧伸缩。
func immediateScaledObject(
    _ object: AnnotationObject,
    sx: CGFloat,
    sy: CGFloat,
    anchorX: CGFloat = 0,
    anchorY: CGFloat = 0
) -> AnnotationObject {
    guard sx > 0, sy > 0 else { return object }
    let tx = anchorX * (1 - sx)
    let ty = anchorY * (1 - sy)
    var copy = object
    copy.frame = CGRect(
        x: object.frame.minX * sx + tx,
        y: object.frame.minY * sy + ty,
        width: object.frame.width * sx,
        height: object.frame.height * sy)
    switch object.kind {
    case .arrow(let start, let end):
        copy.kind = .arrow(
            start: CGPoint(x: start.x * sx + tx, y: start.y * sy + ty),
            end: CGPoint(x: end.x * sx + tx, y: end.y * sy + ty))
    case .line(let start, let end):
        copy.kind = .line(
            start: CGPoint(x: start.x * sx + tx, y: start.y * sy + ty),
            end: CGPoint(x: end.x * sx + tx, y: end.y * sy + ty))
    case .pen(let points):
        copy.kind = .pen(points.map { CGPoint(x: $0.x * sx + tx, y: $0.y * sy + ty) })
    case .highlighter(let points):
        copy.kind = .highlighter(points.map { CGPoint(x: $0.x * sx + tx, y: $0.y * sy + ty) })
    case .text:
        copy.style.fontSize = max(8, object.style.fontSize * min(sx, sy))
    default:
        break
    }
    return copy
}

/// 选区整体换比例时，把对象从旧选区坐标映射到新选区坐标。
func immediateRemappedObject(
    _ object: AnnotationObject,
    from oldSelection: CGRect,
    to newSelection: CGRect
) -> AnnotationObject {
    guard oldSelection.width > 1, oldSelection.height > 1,
        newSelection.width > 1, newSelection.height > 1
    else { return object }
    let sx = newSelection.width / oldSelection.width
    let sy = newSelection.height / oldSelection.height
    let uniform = min(sx, sy)

    // 对象坐标是“选区左上角为原点”的局部坐标，换比例时只做缩放，
    // 不能再叠加新旧选区原点的差值，否则对象会被平移到选区外。
    var copy = object
    copy.frame = CGRect(
        x: object.frame.minX * sx,
        y: object.frame.minY * sy,
        width: object.frame.width * sx,
        height: object.frame.height * sy)
    copy.style.lineWidth = max(1, object.style.lineWidth * uniform)
    switch object.kind {
    case .arrow(let start, let end):
        copy.kind = .arrow(
            start: CGPoint(x: start.x * sx, y: start.y * sy),
            end: CGPoint(x: end.x * sx, y: end.y * sy))
    case .line(let start, let end):
        copy.kind = .line(
            start: CGPoint(x: start.x * sx, y: start.y * sy),
            end: CGPoint(x: end.x * sx, y: end.y * sy))
    case .pen(let points):
        copy.kind = .pen(points.map { CGPoint(x: $0.x * sx, y: $0.y * sy) })
    case .highlighter(let points):
        copy.kind = .highlighter(points.map { CGPoint(x: $0.x * sx, y: $0.y * sy) })
    case .text:
        copy.style.fontSize = max(8, object.style.fontSize * uniform)
    default:
        break
    }
    return copy
}

/// 把 point 坐标的对象转换成原图像素坐标，交给 AnnotationPainter 烘焙。
func immediatePixelObjects(_ objects: [AnnotationObject], scale: CGFloat) -> [AnnotationObject] {
    objects.map { object in
        var copy = object
        copy.frame = CGRect(
            x: object.frame.minX * scale,
            y: object.frame.minY * scale,
            width: object.frame.width * scale,
            height: object.frame.height * scale)
        switch object.kind {
        case .arrow(let start, let end):
            copy.kind = .arrow(
                start: CGPoint(x: start.x * scale, y: start.y * scale),
                end: CGPoint(x: end.x * scale, y: end.y * scale))
        case .line(let start, let end):
            copy.kind = .line(
                start: CGPoint(x: start.x * scale, y: start.y * scale),
                end: CGPoint(x: end.x * scale, y: end.y * scale))
        case .pen(let points):
            copy.kind = .pen(points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) })
        case .highlighter(let points):
            copy.kind = .highlighter(points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) })
        default:
            break
        }
        return copy
    }
}

/// 遮罩层的实时采样器。坐标是选区左上角原点、y 向下，绘制时再翻成 AppKit 的 y 向上。
@MainActor
enum ImmediateAnnotationPainter {

    static func viewRect(_ rect: CGRect, in selection: CGRect) -> CGRect {
        CGRect(
            x: selection.minX + rect.minX,
            y: selection.maxY - rect.maxY,
            width: rect.width,
            height: rect.height)
    }

    static func viewPoint(_ point: CGPoint, in selection: CGRect) -> CGPoint {
        CGPoint(x: selection.minX + point.x, y: selection.maxY - point.y)
    }

    static func draw(
        selection: CGRect,
        bounds: CGRect,
        baseImage: CGImage,
        objects: [AnnotationObject],
        draft: AnnotationObject?,
        selectedID: UUID?
    ) {
        guard selection.width > 1, selection.height > 1 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: selection).addClip()
        for object in objects {
            draw(object, selection: selection, bounds: bounds, baseImage: baseImage)
        }
        if let draft {
            draw(draft, selection: selection, bounds: bounds, baseImage: baseImage)
        }
        NSGraphicsContext.restoreGraphicsState()

        if let selectedID, let object = objects.first(where: { $0.id == selectedID }) {
            drawSelection(object, selection: selection)
        }
    }

    private static func draw(
        _ object: AnnotationObject,
        selection: CGRect,
        bounds: CGRect,
        baseImage: CGImage
    ) {
        let style = object.style
        let color = style.color.nsColor
        let lineWidth = max(1, style.lineWidth)
        let frame = viewRect(object.frame.standardized, in: selection)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        switch object.kind {
        case .rectangle:
            let path = NSBezierPath(rect: frame)
            path.lineWidth = lineWidth
            color.setStroke()
            path.stroke()

        case .ellipse:
            let path = NSBezierPath(ovalIn: frame)
            path.lineWidth = lineWidth
            color.setStroke()
            path.stroke()

        case .line(let start, let end):
            let path = NSBezierPath()
            path.move(to: viewPoint(start, in: selection))
            path.line(to: viewPoint(end, in: selection))
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()

        case .arrow(let start, let end):
            drawArrow(
                start: viewPoint(start, in: selection),
                end: viewPoint(end, in: selection),
                color: color,
                lineWidth: lineWidth)

        case .text(let text):
            guard !text.isEmpty else { break }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: max(8, style.fontSize), weight: .medium),
                .foregroundColor: color,
                .paragraphStyle: paragraph,
            ]
            NSAttributedString(string: text, attributes: attributes).draw(
                with: frame,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil)

        case .number(let value):
            let diameter = min(frame.width, frame.height)
            let circle = CGRect(
                x: frame.midX - diameter / 2,
                y: frame.midY - diameter / 2,
                width: diameter,
                height: diameter)
            color.setFill()
            NSBezierPath(ovalIn: circle).fill()
            let font = NSFont.systemFont(ofSize: max(8, diameter * 0.52), weight: .bold)
            let text = "\(value)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white,
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(
                    x: circle.midX - size.width / 2,
                    y: circle.midY - size.height / 2),
                withAttributes: attributes)

        case .pen(let points):
            drawFreehand(
                points.map { viewPoint($0, in: selection) },
                color: color,
                width: lineWidth)

        case .highlighter(let points):
            drawFreehand(
                points.map { viewPoint($0, in: selection) },
                color: NSColor.systemYellow.withAlphaComponent(0.36),
                width: max(4, lineWidth * 3))

        case .mosaic, .blur:
            let scaleX = CGFloat(baseImage.width) / max(bounds.width, 1)
            let scaleY = CGFloat(baseImage.height) / max(bounds.height, 1)
            let imageRect = CGRect(
                x: (selection.minX + object.frame.minX) * scaleX,
                y: (bounds.height - selection.maxY + object.frame.minY) * scaleY,
                width: object.frame.width * scaleX,
                height: object.frame.height * scaleY)
            if let redacted = AnnotationRedactionRenderer.image(
                base: baseImage, rect: imageRect, mode: object.kind)
            {
                redacted.draw(
                    in: frame,
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1,
                    respectFlipped: true,
                    hints: [.interpolation: NSImageInterpolation.high])
            } else {
                NSColor.black.setFill()
                NSBezierPath(rect: frame).fill()
            }

        case .solid:
            NSColor.black.setFill()
            NSBezierPath(rect: frame).fill()
        }
    }

    private static func drawArrow(
        start: CGPoint,
        end: CGPoint,
        color: NSColor,
        lineWidth: CGFloat
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }
        let angle = atan2(dy, dx)
        let headLength = max(10, lineWidth * 2.4)
        let headHalfWidth = headLength * 0.42
        let base = CGPoint(
            x: end.x - cos(angle) * headLength,
            y: end.y - sin(angle) * headLength)
        let perpendicular = CGVector(dx: -sin(angle), dy: cos(angle))

        let shaft = NSBezierPath()
        shaft.move(to: start)
        shaft.line(to: base)
        shaft.lineWidth = lineWidth
        shaft.lineCapStyle = .round
        color.setStroke()
        shaft.stroke()

        let head = NSBezierPath()
        head.move(to: end)
        head.line(
            to: CGPoint(
                x: base.x + perpendicular.dx * headHalfWidth,
                y: base.y + perpendicular.dy * headHalfWidth))
        head.line(
            to: CGPoint(
                x: base.x - perpendicular.dx * headHalfWidth,
                y: base.y - perpendicular.dy * headHalfWidth))
        head.close()
        color.setFill()
        head.fill()
    }

    private static func drawFreehand(_ points: [CGPoint], color: NSColor, width: CGFloat) {
        guard let first = points.first else { return }
        let path = NSBezierPath()
        path.move(to: first)
        for point in points.dropFirst() {
            path.line(to: point)
        }
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private static func drawSelection(_ object: AnnotationObject, selection: CGRect) {
        let frame = viewRect(object.frame.standardized, in: selection)
        let border = NSBezierPath(rect: frame)
        border.lineWidth = 1
        border.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        border.stroke()

        for handle in ObjectHandle.allCases {
            let point = handle.point(in: frame)
            let rect = CGRect(
                x: point.x - 3,
                y: point.y - 3,
                width: 6,
                height: 6)
            let path = NSBezierPath(rect: rect)
            NSColor.white.setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}
