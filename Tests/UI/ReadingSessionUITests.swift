import Foundation
import XCTest

final class ReadingSessionUITests: XCTestCase {
    func testLiveActivityControlsAndDurationPersistence() {
        let app = XCUIApplication()
        app.launchEnvironment["LOCKREADER_OFFLINE_TEST"] = "1"
        let started = ProcessInfo.processInfo.systemUptime
        app.launch()
        XCTAssertTrue(app.buttons["Open EPUB"].waitForExistence(timeout: 5))
        print(String(format: "EPUB_UI_TIMING launchToLibrary=%.3fs", ProcessInfo.processInfo.systemUptime - started))

        app.buttons["Lock Screen"].tap()
        let minutes = app.descendants(matching: .any).matching(identifier: "lock-session-length").firstMatch
        XCTAssertTrue(minutes.waitForExistence(timeout: 5))
        let start = app.buttons["Start Live Activity"]
        XCTAssertTrue(start.exists)
        XCTAssertFalse(start.isEnabled)
        XCTAssertTrue(app.buttons["End Live Activity"].exists)

        let original = minutes.value as? String
        XCTAssertNotNil(original)
        let changed = original == "5 minutes" ? "30 minutes" : "5 minutes"
        minutes.tap()
        app.buttons[changed].tap()
        let updated = app.descendants(matching: .any).matching(identifier: "lock-session-length")
            .matching(NSPredicate(format: "value == %@", changed)).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        app.buttons["Lock Screen"].tap()
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
    }
}
