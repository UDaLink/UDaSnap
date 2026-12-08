import CoreGraphics

/// 八向缩放热区的唯一几何定义。
///
/// 标注统一使用“左上角原点、y 向下”的像素坐标；选区遮罩和贴图视图使用
/// AppKit 默认的“左下角原点、y 向上”坐标。调用方必须显式传入坐标方向，
/// 避免同一个手柄类型在两种坐标系里产生不同的命中/缩放结果。
package enum AnnotationResizeHandle: CaseIterable, Equatable, Sendable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    /// 手柄中心点。`orientation` 决定上下边对应的 `minY` / `maxY`。
    package func point(
        in rect: CGRect,
        orientation: AnnotationCoordinateOrientation = .topLeftOrigin
    ) -> CGPoint {
        let rect = rect.standardized
        switch orientation {
        case .topLeftOrigin:
            switch self {
            case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
            case .top: return CGPoint(x: rect.midX, y: rect.minY)
            case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
            case .right: return CGPoint(x: rect.maxX, y: rect.midY)
            case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
            case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
            case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
            case .left: return CGPoint(x: rect.minX, y: rect.midY)
            }
        case .bottomLeftOrigin:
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
    }

    /// 命中测试。`tolerance` 使用与 `rect` 相同的坐标单位。
    package func hitTest(
        _ point: CGPoint,
        in rect: CGRect,
        tolerance: CGFloat,
        orientation: AnnotationCoordinateOrientation = .topLeftOrigin
    ) -> Bool {
        let center = self.point(in: rect, orientation: orientation)
        return abs(point.x - center.x) <= tolerance && abs(point.y - center.y) <= tolerance
    }

    /// 把一个手柄拖到 `point` 后的矩形。
    ///
    /// 只移动该手柄负责的边；另一条边保持不动。缩放后宽高不得小于
    /// `minimum`，恢复时移动的是当前手柄所在的边，而不是整块矩形。
    package func resizedFrame(
        _ frame: CGRect,
        to point: CGPoint,
        minimum: CGFloat = 6,
        orientation: AnnotationCoordinateOrientation = .topLeftOrigin
    ) -> CGRect {
        let original = frame.standardized
        var minX = original.minX
        var maxX = original.maxX
        var minY = original.minY
        var maxY = original.maxY

        switch orientation {
        case .topLeftOrigin:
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
        case .bottomLeftOrigin:
            switch self {
            case .topLeft:
                minX = point.x
                maxY = point.y
            case .top:
                maxY = point.y
            case .topRight:
                maxX = point.x
                maxY = point.y
            case .right:
                maxX = point.x
            case .bottomRight:
                maxX = point.x
                minY = point.y
            case .bottom:
                minY = point.y
            case .bottomLeft:
                minX = point.x
                minY = point.y
            case .left:
                minX = point.x
            }
        }

        if maxX - minX < minimum {
            if self == .topLeft || self == .bottomLeft || self == .left {
                minX = maxX - minimum
            } else {
                maxX = minX + minimum
            }
        }

        if maxY - minY < minimum {
            switch orientation {
            case .topLeftOrigin:
                if self == .topLeft || self == .topRight || self == .top {
                    minY = maxY - minimum
                } else {
                    maxY = minY + minimum
                }
            case .bottomLeftOrigin:
                if self == .topLeft || self == .topRight || self == .top {
                    maxY = minY + minimum
                } else {
                    minY = maxY - minimum
                }
            }
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// 用哪条边作为 y 轴原点。标注模型用 `.topLeftOrigin`，AppKit 视图默认用 `.bottomLeftOrigin`。
package enum AnnotationCoordinateOrientation: Sendable {
    case topLeftOrigin
    case bottomLeftOrigin
}
