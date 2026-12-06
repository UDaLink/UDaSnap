import AppKit
import UDaSnapCore

/// 箭头的实际几何。三种形状都从 `ArrowStyle` 出发，绘制器和工具栏预览共用。
@MainActor
enum ArrowShape {

    struct Drawing {
        var fill: NSBezierPath?
        var stroke: NSBezierPath?
        var strokeWidth: CGFloat
        var lineCap: NSBezierPath.LineCapStyle = .round
    }

    /// 直箭头：圆头直线 + 带内凹的实心箭头。
    /// 渐宽箭头：尾部收尖、箭身连续变宽，箭头根部外扩成倒刺，整体实心填充。
    /// 尺寸标注箭头：两端各一个内凹箭头，箭头外侧再各加一条短竖线。
    static func drawing(
        start: CGPoint,
        end: CGPoint,
        style: ArrowStyle,
        lineWidth: CGFloat,
        scale: CGFloat = 1
    ) -> Drawing? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return nil }

        let direction = CGVector(dx: dx / length, dy: dy / length)
        let perpendicular = CGVector(dx: -direction.dy, dy: direction.dx)
        let width = max(1, lineWidth)

        switch style {
        case .straight:
            let headLength = max(
                min(length * 0.14, 48 * scale),
                min(8 * scale, length * 0.60))
            let head = notchedHead(
                tip: end,
                direction: direction,
                headLength: headLength,
                perpendicular: perpendicular)
            let shaft = NSBezierPath()
            shaft.move(to: start)
            shaft.line(
                to: point(
                    end,
                    back: headLength * 0.66,
                    direction: direction))
            shaft.lineWidth = width
            shaft.lineCapStyle = .round
            return Drawing(fill: head, stroke: shaft, strokeWidth: width, lineCap: .round)

        case .tapered:
            var headLength = min(length * 0.24, 44 * scale)
            headLength = max(headLength, min(length * 0.5, 10 * scale))
            headLength = max(headLength, min(length * 0.5, width * 2.3))
            headLength = min(headLength, 44 * scale)
            headLength = min(headLength, length * 0.82)

            let barbHalfWidth = headLength * 0.48
            let shaftHalfWidth = headLength * 0.17
            let barbBase = point(end, back: headLength, direction: direction)
            let shaftJoin = point(end, back: headLength * 0.795, direction: direction)

            let path = NSBezierPath()
            path.move(to: start)
            path.line(to: offset(shaftJoin, by: shaftHalfWidth, perpendicular: perpendicular))
            path.line(to: offset(barbBase, by: barbHalfWidth, perpendicular: perpendicular))
            path.line(to: end)
            path.line(to: offset(barbBase, by: -barbHalfWidth, perpendicular: perpendicular))
            path.line(to: offset(shaftJoin, by: -shaftHalfWidth, perpendicular: perpendicular))
            path.close()
            return Drawing(fill: path, stroke: nil, strokeWidth: width)

        case .dimension:
            let headLength = max(
                min(length * 0.12, 48 * scale),
                min(8 * scale, length * 0.55))
            let notchInset = headLength * 0.66
            let barHalfHeight = max(width * 2.2, headLength * 0.75)
            let barWidth = max(1.2, width * 1.15)

            let shaft = NSBezierPath()
            shaft.move(
                to: point(start, forward: notchInset, direction: direction))
            shaft.line(
                to: point(end, back: notchInset, direction: direction))
            shaft.lineWidth = width
            shaft.lineCapStyle = .butt

            let bars = NSBezierPath()
            bars.move(
                to: offset(start, by: barHalfHeight, perpendicular: perpendicular))
            bars.line(
                to: offset(start, by: -barHalfHeight, perpendicular: perpendicular))
            bars.move(
                to: offset(end, by: barHalfHeight, perpendicular: perpendicular))
            bars.line(
                to: offset(end, by: -barHalfHeight, perpendicular: perpendicular))
            bars.lineWidth = barWidth
            bars.lineCapStyle = .butt

            shaft.append(bars)

            let leftHead = notchedHead(
                tip: start,
                direction: CGVector(dx: -direction.dx, dy: -direction.dy),
                headLength: headLength,
                perpendicular: perpendicular)
            let rightHead = notchedHead(
                tip: end,
                direction: direction,
                headLength: headLength,
                perpendicular: perpendicular)
            rightHead.append(leftHead)
            return Drawing(fill: rightHead, stroke: shaft, strokeWidth: width, lineCap: .butt)
        }
    }

    static func draw(
        start: CGPoint,
        end: CGPoint,
        style: ArrowStyle,
        lineWidth: CGFloat,
        scale: CGFloat = 1,
        color: NSColor
    ) {
        guard
            let drawing = drawing(
                start: start,
                end: end,
                style: style,
                lineWidth: lineWidth,
                scale: scale)
        else { return }

        if let fill = drawing.fill {
            color.setFill()
            fill.fill()
        }
        if let stroke = drawing.stroke {
            color.setStroke()
            stroke.lineWidth = drawing.strokeWidth
            stroke.lineCapStyle = drawing.lineCap
            stroke.stroke()
        }
    }

    /// 菜单项和工具按钮用的模板图；始终是纯黑，交给 AppKit 着色。
    static func preview(
        style: ArrowStyle,
        size: NSSize = NSSize(width: 38, height: 18),
        lineWidth: CGFloat = 1.7
    ) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            let start = CGPoint(x: rect.minX + 4, y: rect.midY)
            let end = CGPoint(x: rect.maxX - 4, y: rect.midY)
            draw(
                start: start,
                end: end,
                style: style,
                lineWidth: lineWidth,
                scale: 1,
                color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func glyph(style: ArrowStyle = .tapered, size: CGFloat = 15) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = max(1, size * 0.05)
            draw(
                start: CGPoint(x: rect.minX + inset, y: rect.midY),
                end: CGPoint(x: rect.maxX - inset, y: rect.midY),
                style: style,
                lineWidth: max(1, size * 0.105),
                scale: size / 15,
                color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func notchedHead(
        tip: CGPoint,
        direction: CGVector,
        headLength: CGFloat,
        perpendicular: CGVector
    ) -> NSBezierPath {
        let back = point(tip, back: headLength, direction: direction)
        let notch = point(tip, back: headLength * 0.66, direction: direction)
        let halfWidth = headLength * 0.5
        let path = NSBezierPath()
        path.move(to: tip)
        path.line(to: offset(back, by: halfWidth, perpendicular: perpendicular))
        path.line(to: notch)
        path.line(to: offset(back, by: -halfWidth, perpendicular: perpendicular))
        path.close()
        return path
    }

    private static func point(
        _ origin: CGPoint,
        back distance: CGFloat,
        direction: CGVector
    ) -> CGPoint {
        CGPoint(
            x: origin.x - direction.dx * distance,
            y: origin.y - direction.dy * distance)
    }

    private static func point(
        _ origin: CGPoint,
        forward distance: CGFloat,
        direction: CGVector
    ) -> CGPoint {
        CGPoint(
            x: origin.x + direction.dx * distance,
            y: origin.y + direction.dy * distance)
    }

    private static func offset(
        _ point: CGPoint,
        by distance: CGFloat,
        perpendicular: CGVector
    ) -> CGPoint {
        CGPoint(
            x: point.x + perpendicular.dx * distance,
            y: point.y + perpendicular.dy * distance)
    }
}
