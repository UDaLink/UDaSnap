import AppKit
import UDaSnapCore

/// 八向手柄在 AppKit 中的光标表现。核心几何不依赖 AppKit，光标只在表现层定义。
@MainActor
extension AnnotationResizeHandle {
    var cursor: NSCursor {
        switch self {
        case .top, .bottom:
            return .resizeUpDown
        case .left, .right:
            return .resizeLeftRight
        case .topLeft, .bottomRight:
            return Self.diagonalTopLeftBottomRight
        case .topRight, .bottomLeft:
            return Self.diagonalTopRightBottomLeft
        }
    }

    private static let diagonalTopLeftBottomRight = NSCursor(
        image: NSImage(
            systemSymbolName: "arrow.up.left.and.arrow.down.right",
            variableValue: 1.0,
            accessibilityDescription: nil) ?? NSImage(),
        hotSpot: NSPoint(x: 8, y: 8))

    private static let diagonalTopRightBottomLeft = NSCursor(
        image: NSImage(
            systemSymbolName: "arrow.up.right.and.arrow.down.left",
            variableValue: 1.0,
            accessibilityDescription: nil) ?? NSImage(),
        hotSpot: NSPoint(x: 8, y: 8))
}
