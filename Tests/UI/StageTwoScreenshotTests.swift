import CoreGraphics
import XCTest

final class StageTwoScreenshotTests: XCTestCase {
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

        let page = app.webViews.firstMatch
        require(page, in: app)
        let opening = app.descendants(matching: .any).matching(identifier: "reader-opening").firstMatch
        if opening.exists {
            let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: opening)
            XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 15), .completed)
        }
        attach("Reader", theme: theme)
        let viewport = page.frame
        XCTAssertGreaterThan(viewport.minY, app.frame.minY)
        XCTAssertLessThan(viewport.maxY, app.frame.maxY)
        let back = app.buttons["Back to library"]
        XCTAssertFalse(back.exists)

        let centre = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.35)).tap()
        XCTAssertFalse(back.exists)
        centre.tap()

        let search = app.buttons["Search"]
        let layout = app.buttons.matching(identifier: "reader-layout").firstMatch
        let bookmarkMenu = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Bookmarks")).firstMatch
        let progress = app.staticTexts.matching(identifier: "reader-page").firstMatch
        require(back, search, layout, bookmarkMenu, progress, in: app)
        let originalPage = progress.label
        let copy = app.buttons["Copy"]
        require(copy, in: app)
        pairDoesNotOverlap(back, search)
        pairDoesNotOverlap(layout, copy)
        XCTAssertEqual(page.frame, viewport)
        attach("ReaderControls", theme: theme)

        layout.tap()
        let panelTitle = app.staticTexts["Reading settings"]
        let font = app.descendants(matching: .any).matching(identifier: "reader-font").firstMatch
        require(panelTitle, font, app.buttons["Done"], in: app)
        XCTAssertEqual(page.frame, viewport)
        XCTAssertEqual(progress.label, originalPage)
        attach("ReaderPanel", theme: theme)
        app.buttons["Done"].tap()

        centre.tap()
        XCTAssertFalse(back.exists)
        XCTAssertEqual(page.frame, viewport)
        centre.tap()
        require(search, progress, in: app)
        XCTAssertEqual(progress.label, originalPage)

        search.tap()
        let searchField = app.textFields["Search this book"]
        require(searchField, app.buttons["Done"], in: app)
        attach("Search", theme: theme)
        app.buttons["Done"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: searchField)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 10), .completed)

        require(bookmarkMenu, in: app)
        bookmarkMenu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let viewBookmarks = app.buttons["View bookmarks"]
        require(viewBookmarks, in: app)
        viewBookmarks.tap()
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
        attachment.name = "Stage2-\(screen)-\(theme.lowercased())"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
