import Foundation
import XCTest
@testable import LockReader

final class AppGroupProbeTests: XCTestCase {
    private let signedApp = "org.lockreader.spike.TESTTEAM12"

    func testRenamedAppAndExtensionResolveTheSameGroup() {
        let expected = ["group." + signedApp, "group.org.lockreader.spike"]
        let app = AppGroupProbe(bundleID: signedApp, surface: .app) { _ in nil }
        let activity = AppGroupProbe(bundleID: signedApp + ".widget", surface: .activity) { _ in nil }
        XCTAssertEqual(app.groupIDs, expected)
        XCTAssertEqual(activity.groupIDs, expected)
        XCTAssertEqual(
            AppGroupProbe(bundleID: "org.lockreader.spike.widget", surface: .activity).groupIDs,
            ["group.org.lockreader.spike"]
        )
    }

    func testIndependentReadRequiresTheExactChallengeInTheSharedGroup() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let signedGroup = "group." + signedApp
        let app = AppGroupProbe(bundleID: signedApp, surface: .app) { id in
            id == signedGroup ? directory : nil
        }
        let activity = AppGroupProbe(bundleID: signedApp + ".widget", surface: .activity) { id in
            id == signedGroup ? directory : nil
        }
        let challenge = UUID()
        XCTAssertEqual(activity.check(challenge), .notShared)
        try app.write(challenge)
        XCTAssertEqual(activity.check(challenge), .shared)
        XCTAssertEqual(activity.check(UUID()), .notShared)

        let next = UUID()
        try app.write(next)
        XCTAssertEqual(activity.check(challenge), .notShared)
        XCTAssertEqual(activity.check(next), .shared)
    }

    func testNoAccessibleGroupIsReportedAsUnavailable() {
        let probe = AppGroupProbe(bundleID: signedApp, surface: .app) { _ in nil }
        let challenge = UUID()
        XCTAssertEqual(probe.check(challenge), .unavailable)
        XCTAssertThrowsError(try probe.write(challenge)) { error in
            XCTAssertEqual(error as? AppGroupProbe.Failure, .unavailable)
        }
    }

    func testProbeChallengeFitsInTheActivityPayload() throws {
        let line = String(repeating: "読書「空。」", count: 8)
        var state = ReadingActivityRequest.makeContent(
            title: String(repeating: "日本語の長いタイトル", count: 100),
            lines: [line, line, line], font: "Mincho", hasPrevious: true, hasNext: true
        )
        state.appGroupChallenge = UUID()
        let request = ReadingActivityRequest(attributes: .init(
            sessionID: UUID().uuidString, bookID: String(repeating: "a", count: 64), deadline: .distantFuture
        ))
        XCTAssertTrue(request.fits(state))
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(ReadingActivity.ContentState.self, from: data)
        XCTAssertEqual(decoded.appGroupChallenge, state.appGroupChallenge)
    }
}
