import Foundation
import XCTest
@testable import LockReader

final class ReadingImageGroupTests: XCTestCase {
    private let signedApp = "org.lockreader.spike.TESTTEAM12"

    func testRenamedAppAndExtensionResolveTheSameGroup() {
        let expected = ["group." + signedApp, "group.org.lockreader.spike"]
        let app = ReadingImageGroup(bundleID: signedApp, surface: .app) { _ in nil }
        let activity = ReadingImageGroup(bundleID: signedApp + ".widget", surface: .activity) { _ in nil }
        XCTAssertEqual(app.groupIDs, expected)
        XCTAssertEqual(activity.groupIDs, expected)
        XCTAssertEqual(
            ReadingImageGroup(bundleID: "org.lockreader.spike.widget", surface: .activity).groupIDs,
            ["group.org.lockreader.spike"]
        )
    }
}
