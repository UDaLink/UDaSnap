import CoreGraphics
import Foundation

/// 草稿对象的唯一创建/更新入口。编辑器与立即截图只在画笔留白、
/// 初始尺寸和提交阈值上不同，几何与箭头/画笔的更新规则保持一致。
package struct AnnotationDraftBuilder {
    package var penPadding: CGFloat
    package var minimumPenSize: CGFloat
    package var initialPenSize: CGFloat

    package init(
        penPadding: CGFloat = 0,
        minimumPenSize: CGFloat = 0,
        initialPenSize: CGFloat = 0
    ) {
        self.penPadding = penPadding
        self.minimumPenSize = minimumPenSize
        self.initialPenSize = initialPenSize
    }

    package func makeDraft(
        tool: AnnotationTool,
        at point: CGPoint,
        style: AnnotationStyle
    ) -> AnnotationObject? {
        let kind: AnnotationKind
        var frame = CGRect(origin: point, size: .zero)
        switch tool {
        case .rectangle:
            kind = .rectangle
        case .ellipse:
            kind = .ellipse
        case .arrow:
            kind = .arrow(start: point, end: point)
        case .line:
            kind = .line(start: point, end: point)
        case .pen:
            kind = .pen([point])
            frame.size = CGSize(width: initialPenSize, height: initialPenSize)
        case .highlighter:
            kind = .highlighter([point])
            frame.size = CGSize(width: initialPenSize, height: initialPenSize)
        case .mosaic:
            kind = .mosaic
        case .blur:
            kind = .blur
        case .solid:
            kind = .solid
        case .select, .text, .number, .crop:
            return nil
        }
        return AnnotationObject(frame: frame, kind: kind, style: style)
    }

    package func updatedDraft(
        _ draft: AnnotationObject,
        start: CGPoint,
        to point: CGPoint
    ) -> AnnotationObject {
        var copy = draft
        switch draft.kind {
        case .rectangle, .ellipse, .mosaic, .blur, .solid:
            copy.frame = AnnotationDraftGeometry.rect(from: start, to: point)
        case .arrow(let start, _):
            copy.kind = .arrow(start: start, end: point)
            copy.frame = AnnotationDraftGeometry.rect(from: start, to: point)
        case .line(let start, _):
            copy.kind = .line(start: start, end: point)
            copy.frame = AnnotationDraftGeometry.rect(from: start, to: point)
        case .pen(var points):
            points.append(point)
            copy.kind = .pen(points)
            copy.frame = AnnotationDraftGeometry.boundingRect(
                for: points,
                padding: penPadding,
                minimumSize: minimumPenSize)
        case .highlighter(var points):
            points.append(point)
            copy.kind = .highlighter(points)
            copy.frame = AnnotationDraftGeometry.boundingRect(
                for: points,
                padding: penPadding,
                minimumSize: minimumPenSize)
        case .text, .number:
            break
        }
        return copy
    }
}

/// 已按下的对象拖拽。原对象、移动起点或缩放手柄在按下时固定，
/// 后续每次鼠标移动都从同一份原始状态计算，避免累计误差。
package struct AnnotationObjectDragSession: Equatable, Sendable {
    package enum Operation: Equatable, Sendable {
        case move(start: CGPoint)
        case resize(handle: AnnotationResizeHandle)
    }

    package let original: AnnotationObject
    package let operation: Operation

    package init(original: AnnotationObject, operation: Operation) {
        self.original = original
        self.operation = operation
    }

    package var id: UUID { original.id }

    package func object(at point: CGPoint) -> AnnotationObject {
        switch operation {
        case .move(let start):
            return original.translated(
                by: CGVector(dx: point.x - start.x, dy: point.y - start.y))
        case .resize(let handle):
            let frame = handle.resizedFrame(
                original.frame,
                to: point,
                minimum: 6,
                orientation: .topLeftOrigin)
            return original.resized(from: original.frame, to: frame)
        }
    }
}
