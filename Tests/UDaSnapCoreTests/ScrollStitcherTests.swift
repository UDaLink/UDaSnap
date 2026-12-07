import XCTest

@testable import UDaSnapCore

final class ScrollStitcherTests: XCTestCase {
    func testMaxHeightUsesPixelBudgetForWideImages() {
        XCTAssertEqual(ScrollStitcher.maxHeight(forWidth: 100), ScrollStitcher.maxHeight)
        XCTAssertEqual(ScrollStitcher.maxHeight(forWidth: 4_000), 16_000)
        XCTAssertEqual(ScrollStitcher.maxHeight(forWidth: 100_000_000), 1)
    }

    func testMaxHeightRejectsInvalidWidth() {
        XCTAssertEqual(ScrollStitcher.maxHeight(forWidth: 0), 0)
        XCTAssertEqual(ScrollStitcher.maxHeight(forWidth: -1), 0)
    }
}
