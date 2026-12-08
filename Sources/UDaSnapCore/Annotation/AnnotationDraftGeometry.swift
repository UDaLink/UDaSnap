import CoreGraphics

/// 草稿和对象共用的纯几何计算，避免编辑器与立即截图各写一套 bounding box。
package enum AnnotationDraftGeometry {
    /// 两个对角点形成的标准化矩形。
    package static func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y))
    }

    /// 点集的包围盒。`padding` 为描边预留空间，`minimumSize` 用于保证
    /// 画笔/高亮至少有一个可命中的尺寸。
    package static func boundingRect(
        for points: [CGPoint],
        padding: CGFloat = 0,
        minimumSize: CGFloat = 0
    ) -> CGRect {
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
            x: minX - padding,
            y: minY - padding,
            width: max(minimumSize, maxX - minX) + padding * 2,
            height: max(minimumSize, maxY - minY) + padding * 2)
    }

    /// 序号以点击点为中心，并夹在画布内。
    package static func numberFrame(
        at point: CGPoint,
        diameter: CGFloat,
        canvas: CGSize
    ) -> CGRect {
        CGRect(
            x: min(max(0, point.x - diameter / 2), max(0, canvas.width - diameter)),
            y: min(max(0, point.y - diameter / 2), max(0, canvas.height - diameter)),
            width: diameter,
            height: diameter)
    }
}

/// 文字提交后的落点。编辑器用像素坐标，立即截图用选区局部坐标，
/// 但“先保证左上角不小于 0，再保证右下角不越界”的规则一致。
package enum AnnotationTextPlacement {
    package static func clampedOrigin(
        _ origin: CGPoint,
        size: CGSize,
        in bounds: CGSize
    ) -> CGPoint {
        CGPoint(
            x: min(max(0, origin.x), max(0, bounds.width - size.width)),
            y: min(max(0, origin.y), max(0, bounds.height - size.height)))
    }
}

/// 草稿是否达到可以提交的最小尺寸。两个宿主的阈值不同，但判定顺序和
/// 各工具的语义保持一致。
package enum AnnotationDraftValidator {
    package static func isValid(
        _ draft: AnnotationObject,
        minimumShapeSize: CGFloat,
        penMinimumPoints: Int,
        allowSinglePointPenWithFrame: Bool
    ) -> Bool {
        switch draft.kind {
        case .rectangle, .ellipse, .mosaic, .blur, .solid:
            return draft.frame.width >= minimumShapeSize
                && draft.frame.height >= minimumShapeSize
        case .arrow(let start, let end), .line(let start, let end):
            return hypot(end.x - start.x, end.y - start.y) >= 4
        case .pen(let points), .highlighter(let points):
            if points.count >= penMinimumPoints { return true }
            return allowSinglePointPenWithFrame
                && (draft.frame.width > 1 || draft.frame.height > 1)
        case .text(let text):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number:
            return true
        }
    }
}
