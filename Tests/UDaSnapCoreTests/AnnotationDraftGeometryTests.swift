import CoreGraphics
import XCTest

@testable import UDaSnapCore

final class AnnotationDraftGeometryTests: XCTestCase {

    func testRectStandardizesStartAndEnd() {
        XCTAssertEqual(
            AnnotationDraftGeometry.rect(
                from: CGPoint(x: 30, y: 40), to: CGPoint(x: 10, y: 20)),
            CGRect(x: 10, y: 20, width: 20, height: 20))
    }

    func testBoundingRectSupportsEditorAndImmediatePadding() {
        let points = [CGPoint(x: 10, y: 20), CGPoint(x: 10, y: 40)]
        XCTAssertEqual(
            AnnotationDraftGeometry.boundingRect(for: points),
            CGRect(x: 10, y: 20, width: 0, height: 20))
        XCTAssertEqual(
            AnnotationDraftGeometry.boundingRect(for: points, padding: 3, minimumSize: 1),
            CGRect(x: 7, y: 17, width: 7, height: 26))
    }

    func testNumberFrameIsClampedToCanvas() {
        XCTAssertEqual(
            AnnotationDraftGeometry.numberFrame(
                at: CGPoint(x: 1, y: 1), diameter: 28, canvas: CGSize(width: 100, height: 80)),
            CGRect(x: 0, y: 0, width: 28, height: 28))
        XCTAssertEqual(
            AnnotationDraftGeometry.numberFrame(
                at: CGPoint(x: 99, y: 79), diameter: 28, canvas: CGSize(width: 100, height: 80)),
            CGRect(x: 72, y: 52, width: 28, height: 28))
    }

    func testTextPlacementClampsToBounds() {
        XCTAssertEqual(
            AnnotationTextPlacement.clampedOrigin(
                CGPoint(x: -10, y: -20),
                size: CGSize(width: 30, height: 20),
                in: CGSize(width: 100, height: 80)),
            CGPoint(x: 0, y: 0))
        XCTAssertEqual(
            AnnotationTextPlacement.clampedOrigin(
                CGPoint(x: 95, y: 75),
                size: CGSize(width: 30, height: 20),
                in: CGSize(width: 100, height: 80)),
            CGPoint(x: 70, y: 60))
        XCTAssertEqual(
            AnnotationTextPlacement.clampedOrigin(
                CGPoint(x: 10, y: 10),
                size: CGSize(width: 120, height: 90),
                in: CGSize(width: 100, height: 80)),
            CGPoint(x: 0, y: 0))
    }

    func testValidatorKeepsHostSpecificThresholds() {
        let tinyShape = AnnotationObject(
            frame: CGRect(x: 0, y: 0, width: 3, height: 3),
            kind: .rectangle,
            style: AnnotationStyle())
        XCTAssertFalse(
            AnnotationDraftValidator.isValid(
                tinyShape, minimumShapeSize: 4, penMinimumPoints: 2,
                allowSinglePointPenWithFrame: true))
        XCTAssertTrue(
            AnnotationDraftValidator.isValid(
                tinyShape, minimumShapeSize: 3, penMinimumPoints: 2,
                allowSinglePointPenWithFrame: false))

        let onePointPen = AnnotationObject(
            frame: CGRect(x: 0, y: 0, width: 4, height: 1),
            kind: .pen([CGPoint(x: 0, y: 0)]),
            style: AnnotationStyle())
        XCTAssertTrue(
            AnnotationDraftValidator.isValid(
                onePointPen, minimumShapeSize: 4, penMinimumPoints: 2,
                allowSinglePointPenWithFrame: true))
        XCTAssertFalse(
            AnnotationDraftValidator.isValid(
                onePointPen, minimumShapeSize: 3, penMinimumPoints: 2,
                allowSinglePointPenWithFrame: false))
    }
}
