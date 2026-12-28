import CoreGraphics
import XCTest
@testable import LockReader

final class ReaderTapTests: XCTestCase {
    func testOnlyTheCentreThirdTogglesControlsInEitherDirection() {
        let central: [CGFloat] = [1.0 / 3.0, 0.5, 2.0 / 3.0]
        for fraction in central {
            let zone = ReaderTapZone(fraction: fraction)
            XCTAssertEqual(zone, .centre)
            XCTAssertNil(zone.turnForward(vertical: true))
            XCTAssertNil(zone.turnForward(vertical: false))
        }
        let left = ReaderTapZone(fraction: 0.32)
        let right = ReaderTapZone(fraction: 0.68)
        XCTAssertEqual(left, .left)
        XCTAssertEqual(right, .right)
        XCTAssertEqual(left.turnForward(vertical: true), true)
        XCTAssertEqual(right.turnForward(vertical: true), false)
        XCTAssertEqual(left.turnForward(vertical: false), false)
        XCTAssertEqual(right.turnForward(vertical: false), true)
    }
}
