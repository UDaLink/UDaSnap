import CoreGraphics
import XCTest

@testable import UDaSnapCore

final class AnnotationGeometryTests: XCTestCase {

    private let rect = CGRect(x: 10, y: 20, width: 100, height: 40)

    func testHandlePointsFollowCoordinateOrientation() {
        XCTAssertEqual(
            AnnotationResizeHandle.topLeft.point(in: rect, orientation: .topLeftOrigin),
            CGPoint(x: 10, y: 20))
        XCTAssertEqual(
            AnnotationResizeHandle.bottomRight.point(in: rect, orientation: .topLeftOrigin),
            CGPoint(x: 110, y: 60))
        XCTAssertEqual(
            AnnotationResizeHandle.topLeft.point(in: rect, orientation: .bottomLeftOrigin),
            CGPoint(x: 10, y: 60))
        XCTAssertEqual(
            AnnotationResizeHandle.bottomRight.point(in: rect, orientation: .bottomLeftOrigin),
            CGPoint(x: 110, y: 20))
        XCTAssertEqual(
            AnnotationResizeHandle.right.point(in: rect, orientation: .bottomLeftOrigin),
            CGPoint(x: 110, y: 40))
    }

    func testResizeMovesOnlyTheDraggedEdgesInTopLeftCoordinates() {
        XCTAssertEqual(
            AnnotationResizeHandle.topLeft.resizedFrame(rect, to: CGPoint(x: 20, y: 30)),
            CGRect(x: 20, y: 30, width: 90, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.top.resizedFrame(rect, to: CGPoint(x: 50, y: 30)),
            CGRect(x: 10, y: 30, width: 100, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.topRight.resizedFrame(rect, to: CGPoint(x: 90, y: 30)),
            CGRect(x: 10, y: 30, width: 80, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.right.resizedFrame(rect, to: CGPoint(x: 90, y: 40)),
            CGRect(x: 10, y: 20, width: 80, height: 40))
        XCTAssertEqual(
            AnnotationResizeHandle.bottomRight.resizedFrame(rect, to: CGPoint(x: 90, y: 50)),
            CGRect(x: 10, y: 20, width: 80, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.bottom.resizedFrame(rect, to: CGPoint(x: 50, y: 50)),
            CGRect(x: 10, y: 20, width: 100, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.bottomLeft.resizedFrame(rect, to: CGPoint(x: 20, y: 50)),
            CGRect(x: 20, y: 20, width: 90, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.left.resizedFrame(rect, to: CGPoint(x: 20, y: 40)),
            CGRect(x: 20, y: 20, width: 90, height: 40))
    }

    func testResizeMovesOnlyTheDraggedEdgesInBottomLeftCoordinates() {
        XCTAssertEqual(
            AnnotationResizeHandle.topLeft.resizedFrame(
                rect, to: CGPoint(x: 20, y: 50), orientation: .bottomLeftOrigin),
            CGRect(x: 20, y: 20, width: 90, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.top.resizedFrame(
                rect, to: CGPoint(x: 50, y: 50), orientation: .bottomLeftOrigin),
            CGRect(x: 10, y: 20, width: 100, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.bottomRight.resizedFrame(
                rect, to: CGPoint(x: 90, y: 30), orientation: .bottomLeftOrigin),
            CGRect(x: 10, y: 30, width: 80, height: 30))
        XCTAssertEqual(
            AnnotationResizeHandle.bottomLeft.resizedFrame(
                rect, to: CGPoint(x: 20, y: 30), orientation: .bottomLeftOrigin),
            CGRect(x: 20, y: 30, width: 90, height: 30))
    }

    func testResizeEnforcesMinimumSizeFromTheCorrectEdge() {
        let narrow = CGRect(x: 10, y: 20, width: 100, height: 40)
        XCTAssertEqual(
            AnnotationResizeHandle.right.resizedFrame(narrow, to: CGPoint(x: 0, y: 40)),
            CGRect(x: 10, y: 20, width: 6, height: 40))

        let short = CGRect(x: 10, y: 20, width: 100, height: 3)
        XCTAssertEqual(
            AnnotationResizeHandle.top.resizedFrame(
                short, to: CGPoint(x: 60, y: 21), orientation: .bottomLeftOrigin),
            CGRect(x: 10, y: 20, width: 100, height: 6))
    }

    func testHitTestUsesToleranceAndOrientation() {
        XCTAssertTrue(
            AnnotationResizeHandle.topLeft.hitTest(
                CGPoint(x: 15, y: 25), in: rect, tolerance: 5))
        XCTAssertFalse(
            AnnotationResizeHandle.topLeft.hitTest(
                CGPoint(x: 16, y: 25), in: rect, tolerance: 5))
        XCTAssertTrue(
            AnnotationResizeHandle.topLeft.hitTest(
                CGPoint(x: 15, y: 55), in: rect, tolerance: 5,
                orientation: .bottomLeftOrigin))
    }
}
