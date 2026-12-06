import AppKit

/// 锥形 / Dart 箭头。标注绘制和两个工具栏的箭头图标共用同一套轮廓。
@MainActor
enum DartArrow {
    /// 从 start 指向 end 的实心锥形箭头。尾部窄、箭头宽，尾部有一个浅凹口。
    static func path(
        start: CGPoint,
        end: CGPoint,
        lineWidth: CGFloat,
        scale: CGFloat = 1
    ) -> NSBezierPath? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return nil }

        let direction = CGVector(dx: dx / length, dy: dy / length)
        let perpendicular = CGVector(dx: -direction.dy, dy: direction.dx)
        let headLength = min(length * 0.55, max(10 * scale, lineWidth * 2.8))
        let headHalfWidth = max(headLength * 0.5, lineWidth * 1.4)
        let tailHalfWidth = max(lineWidth * 0.55, 0.9 * scale)
        let notchDepth = min(headLength * 0.16, length * 0.08)

        let base = CGPoint(
            x: end.x - direction.dx * headLength,
            y: end.y - direction.dy * headLength)
        let notch = CGPoint(
            x: start.x + direction.dx * notchDepth,
            y: start.y + direction.dy * notchDepth)

        let path = NSBezierPath()
        path.move(to: end)
        path.line(
            to: CGPoint(
                x: base.x + perpendicular.dx * headHalfWidth,
                y: base.y + perpendicular.dy * headHalfWidth))
        path.line(
            to: CGPoint(
                x: start.x + perpendicular.dx * tailHalfWidth,
                y: start.y + perpendicular.dy * tailHalfWidth))
        path.line(to: notch)
        path.line(
            to: CGPoint(
                x: start.x - perpendicular.dx * tailHalfWidth,
                y: start.y - perpendicular.dy * tailHalfWidth))
        path.line(
            to: CGPoint(
                x: base.x - perpendicular.dx * headHalfWidth,
                y: base.y - perpendicular.dy * headHalfWidth))
        path.close()
        return path
    }

    /// 工具栏使用的模板图标，由 NSButton 的 contentTintColor 统一着色。
    static func glyph(size: CGFloat = 15) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let start = CGPoint(x: rect.minX + size * 0.12, y: rect.minY + size * 0.12)
            let end = CGPoint(x: rect.maxX - size * 0.08, y: rect.maxY - size * 0.08)
            guard
                let path = path(
                    start: start,
                    end: end,
                    lineWidth: max(1, size * 0.12),
                    scale: size / 15)
            else { return true }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
