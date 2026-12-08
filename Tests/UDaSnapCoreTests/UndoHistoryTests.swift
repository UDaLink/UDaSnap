import XCTest

@testable import UDaSnapCore

final class UndoHistoryTests: XCTestCase {

    func testCheckpointUndoAndRedo() {
        var history = UndoHistory<Int>(limit: 10)
        history.checkpoint(0)
        history.checkpoint(1)

        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undo(current: 2), 1)
        XCTAssertEqual(history.undo(current: 1), 0)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)

        XCTAssertEqual(history.redo(current: 0), 1)
        XCTAssertEqual(history.redo(current: 1), 2)
        XCTAssertFalse(history.canRedo)
    }

    func testHistoryIsTruncatedToLimit() {
        var history = UndoHistory<Int>(limit: 2)
        history.checkpoint(0)
        history.checkpoint(1)
        history.checkpoint(2)

        XCTAssertEqual(history.undo(current: 3), 2)
        XCTAssertEqual(history.undo(current: 2), 1)
        XCTAssertNil(history.undo(current: 1))
    }

    func testNewCheckpointClearsRedo() {
        var history = UndoHistory<Int>(limit: 10)
        history.checkpoint(0)
        XCTAssertEqual(history.undo(current: 1), 0)
        XCTAssertTrue(history.canRedo)

        history.checkpoint(5)
        XCTAssertFalse(history.canRedo)
        XCTAssertNil(history.redo(current: 5))
    }

    func testRemoveAllClearsBothStacks() {
        var history = UndoHistory<Int>(limit: 10)
        history.checkpoint(0)
        _ = history.undo(current: 1)
        history.removeAll()

        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
    }
}
