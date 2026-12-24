import XCTest

final class SpikeUITests: XCTestCase {
    func testAppButtonAndSamplePersistence() {
        let app = XCUIApplication()
        app.launch()

        let sample = app.staticTexts["app-sample"]
        XCTAssertTrue(sample.exists)
        XCTAssertTrue(app.buttons["Start Live Activity"].exists)

        let original = sample.label
        XCTAssertTrue(["Sample A", "Sample B"].contains(original))
        app.buttons["Change app text"].tap()
        let changed = original == "Sample A" ? "Sample B" : "Sample A"
        let updated = app.staticTexts.matching(identifier: "app-sample")
            .matching(NSPredicate(format: "label == %@", changed)).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
    }
}
