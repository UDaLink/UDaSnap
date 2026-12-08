import CoreGraphics
import XCTest

@testable import UDaSnapCore

final class AnnotationGesturesTests: XCTestCase {

    private let style = AnnotationStyle()

    func testDraftBuilderCreatesAndUpdatesRectangle() {
        let builder = AnnotationDraftBuilder()
        let start = CGPoint(x: 30, y: 40)

        guard let draft = builder.makeDraft(tool: .rectangle, at: start, style: style) else {
            return XCTFail("rectangle draft should be created")
        }
        XCTAssertEqual(draft.frame, CGRect(origin: start, size: .zero))

        let updated = builder.updatedDraft(
            draft,
            start: start,
            to: CGPoint(x: 10, y: 20))
        XCTAssertEqual(updated.frame, CGRect(x: 10, y: 20, width: 20, height: 20))
        XCTAssertEqual(updated.kind, .rectangle)
    }

    func testDraftBuilderUpdatesArrowEndpointsAndFrame() {
        let builder = AnnotationDraftBuilder()
        let start = CGPoint(x: 30, y: 40)

        guard let draft = builder.makeDraft(tool: .arrow, at: start, style: style) else {
            return XCTFail("arrow draft should be created")
        }
        let updated = builder.updatedDraft(
            draft,
            start: start,
            to: CGPoint(x: 10, y: 20))

        XCTAssertEqual(
            updated.kind,
            .arrow(start: CGPoint(x: 30, y: 40), end: CGPoint(x: 10, y: 20)))
        XCTAssertEqual(updated.frame, CGRect(x: 10, y: 20, width: 20, height: 20))
    }

    func testDraftBuilderPenUsesConfiguredPaddingAndInitialSize() {
        let builder = AnnotationDraftBuilder(
            penPadding: 3,
            minimumPenSize: 1,
            initialPenSize: 1)
        let start = CGPoint(x: 10, y: 20)

        guard let draft = builder.makeDraft(tool: .pen, at: start, style: style) else {
            return XCTFail("pen draft should be created")
        }
        XCTAssertEqual(draft.frame, CGRect(x: 10, y: 20, width: 1, height: 1))

        let updated = builder.updatedDraft(
            draft,
            start: start,
            to: CGPoint(x: 10, y: 40))
        XCTAssertEqual(updated.frame, CGRect(x: 7, y: 17, width: 7, height: 26))
        XCTAssertEqual(updated.kind, .pen([start, CGPoint(x: 10, y: 40)]))
    }

    func testDraftBuilderRejectsNonDrawingTools() {
        let builder = AnnotationDraftBuilder()
        for tool: AnnotationTool in [.select, .text, .number, .crop] {
            XCTAssertNil(builder.makeDraft(tool: tool, at: .zero, style: style))
        }
    }

    func testObjectDragSessionMovesArrowAndFrame() {
        let arrow = AnnotationObject(
            frame: CGRect(x: 10, y: 20, width: 100, height: 40),
            kind: .arrow(start: CGPoint(x: 10, y: 20), end: CGPoint(x: 110, y: 60)),
            style: style)
        let session = AnnotationObjectDragSession(
            original: arrow,
            operation: .move(start: CGPoint(x: 10, y: 20)))

        let moved = session.object(at: CGPoint(x: 30, y: 50))
        XCTAssertEqual(moved.frame, CGRect(x: 30, y: 50, width: 100, height: 40))
        XCTAssertEqual(
            moved.kind,
            .arrow(start: CGPoint(x: 30, y: 50), end: CGPoint(x: 130, y: 90)))
    }

    func testObjectDragSessionResizesAndKeepsMinimumSize() {
        let object = AnnotationObject(
            frame: CGRect(x: 10, y: 20, width: 100, height: 40),
            kind: .rectangle,
            style: style)

        let enlarged = AnnotationObjectDragSession(
            original: object,
            operation: .resize(handle: .bottomRight)
        ).object(at: CGPoint(x: 150, y: 100))
        XCTAssertEqual(enlarged.frame, CGRect(x: 10, y: 20, width: 140, height: 80))

        let collapsed = AnnotationObjectDragSession(
            original: object,
            operation: .resize(handle: .topLeft)
        ).object(at: CGPoint(x: 200, y: 200))
        XCTAssertEqual(collapsed.frame, CGRect(x: 104, y: 54, width: 6, height: 6))
    }

    func testObjectDragSessionResizesPenPoints() {
        let pen = AnnotationObject(
            frame: CGRect(x: 10, y: 20, width: 10, height: 10),
            kind: .pen([CGPoint(x: 10, y: 20), CGPoint(x: 20, y: 30)]),
            style: style)
        let resized = AnnotationObjectDragSession(
            original: pen,
            operation: .resize(handle: .bottomRight)
        ).object(at: CGPoint(x: 30, y: 50))

        XCTAssertEqual(resized.frame, CGRect(x: 10, y: 20, width: 20, height: 30))
        XCTAssertEqual(
            resized.kind,
            .pen([CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 50)]))
    }
}
