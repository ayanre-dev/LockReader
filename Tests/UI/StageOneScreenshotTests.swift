import CoreGraphics
import XCTest

final class StageOneScreenshotTests: XCTestCase {
    @MainActor func testBlackScreens() { captureScreens(theme: "Black") }
    @MainActor func testWhiteScreens() { captureScreens(theme: "White") }
    @MainActor func testSepiaScreens() { captureScreens(theme: "Sepia") }

    @MainActor
    private func captureScreens(theme: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LOCKREADER_OFFLINE_TEST"] = "1"
        app.launchEnvironment["LOCKREADER_SCREENSHOT_STORE"] = UUID().uuidString
        app.launch()

        let themeMenu = app.buttons["Theme"]
        require(themeMenu, in: app)
        themeMenu.tap()
        let option = app.buttons[theme]
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        option.tap()

        let paste = app.buttons["Paste Chapter"]
        require(app.buttons["Open EPUB"], paste, app.buttons["Lock Screen"], in: app)
        pairDoesNotOverlap(app.buttons["Open EPUB"], paste)
        attach("Library", theme: theme)

        paste.tap()
        let title = app.textFields["Chapter title"]
        let text = app.textViews.firstMatch
        require(title, text, app.buttons["Cancel"], app.buttons["Open"], in: app)
        attach("Paste", theme: theme)
        title.tap()
        title.typeText("Paper")
        text.tap()
        text.typeText("The room was quiet. She opened the book and read until the rain stopped.")
        app.buttons["Open"].tap()

        let search = app.buttons["Search"]
        require(app.webViews.firstMatch, search, app.buttons["Bookmarks"], in: app)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: search)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 15), .completed)
        pairDoesNotOverlap(app.buttons["Search"], app.buttons["Bookmarks"])
        attach("Reader", theme: theme)

        let layout = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "reader-layout", "Layout"
        )).firstMatch
        if !layout.exists || !layout.isHittable {
            let bar = app.navigationBars.firstMatch
            require(bar, in: app)
            let more = bar.buttons.matching(NSPredicate(
                format: "label == %@ OR label == %@", "More", "More Actions"
            )).firstMatch
            if more.exists && more.isHittable {
                more.tap()
            } else {
                // The pinned iPhone 16 simulator puts the overflow button at the trailing edge.
                bar.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                    .withOffset(CGVector(dx: -24, dy: 0)).tap()
            }
        }
        require(layout, in: app)
        layout.tap()
        let themeOptions = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Theme")).firstMatch
        XCTAssertTrue(themeOptions.waitForExistence(timeout: 8))
        attach("Layout", theme: theme)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.65)).tap()

        app.buttons["Search"].tap()
        require(app.textFields["Search this book"], app.buttons["Done"], in: app)
        attach("Search", theme: theme)
        app.buttons["Done"].tap()

        app.buttons["Bookmarks"].tap()
        require(app.staticTexts["No bookmarks yet."], app.buttons["Done"], in: app)
        attach("Bookmarks", theme: theme)
        app.buttons["Done"].tap()

        app.buttons["Lock Screen"].tap()
        let start = app.buttons["Start Live Activity"]
        let end = app.buttons["End Live Activity"]
        let length = app.descendants(matching: .any).matching(identifier: "lock-session-length").firstMatch
        require(length, start, end, app.buttons["Done"], in: app)
        XCTAssertFalse(app.buttons["Check App Group"].exists)
        pairDoesNotOverlap(start, end)
        attach("Session", theme: theme)
    }

    @MainActor
    private func require(_ elements: XCUIElement..., in app: XCUIApplication, file: StaticString = #filePath,
                         line: UInt = #line) {
        for element in elements {
            guard element.waitForExistence(timeout: 10) else {
                XCTFail("A required screen control did not appear", file: file, line: line)
                return
            }
            XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(element.frame),
                          "Outside the visible screen", file: file, line: line)
        }
    }

    @MainActor
    private func pairDoesNotOverlap(_ first: XCUIElement, _ second: XCUIElement, file: StaticString = #filePath,
                                    line: UInt = #line) {
        XCTAssertFalse(first.frame.intersects(second.frame), "Controls overlap", file: file, line: line)
    }

    @MainActor
    private func attach(_ screen: String, theme: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Stage1-\(screen)-\(theme.lowercased())"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
