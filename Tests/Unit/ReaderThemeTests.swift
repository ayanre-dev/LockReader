import ImageIO
import ReaderCore
import SwiftUI
import UIKit
import XCTest
@testable import LockReader

final class ReaderThemeTests: XCTestCase {
    func testOldDarkSettingAndNewThemesUseTheSamePreferencesFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let settingsFile = folder.appendingPathComponent("settings.json")
        let legacy = #"{"version":1,"value":{"vertical":false,"fontSize":24,"spacing":2.2,"font":"Gothic","dark":true,"lockSessionMinutes":15}}"#
        try Data(legacy.utf8).write(to: settingsFile)
        let store = ReadingStore(directory: folder)
        var value = try await store.settings()
        XCTAssertEqual(value.theme, .black)
        XCTAssertEqual(value.fontSize, 24)
        XCTAssertEqual(value.lockSessionMinutes, 15)
        XCTAssertFalse(value.vertical)

        for theme in ReaderTheme.allCases {
            value.theme = theme
            try await store.saveSettings(value)
            let reopened = try await ReadingStore(directory: folder).settings()
            XCTAssertEqual(reopened, value)
            let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsFile))
            let envelope = try XCTUnwrap(contents as? [String: Any])
            let record = try XCTUnwrap(envelope["value"] as? [String: Any])
            XCTAssertEqual(record["dark"] as? Bool, theme == .black)
            XCTAssertEqual(record["theme"] as? String, theme.rawValue)
        }
    }

    @MainActor
    func testActivityPalettesFitTheExistingLayoutAndPayload() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ReadingStore(directory: folder)
        let book = try EPUB.open(EPUBTests.fixture("M3-SplitChapter"))
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)

        let attributes = ReadingActivity(sessionID: UUID().uuidString, bookID: book.id,
                                         deadline: Date().addingTimeInterval(15 * 60))
        let request = ReadingActivityRequest(attributes: attributes)
        let illustration = try await store.lockImage(bookID: book.id, deadline: attributes.deadline)
        let imageData = try XCTUnwrap(illustration?.thumbnail)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(imageData as CFData, nil))
        let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        for theme in ReaderTheme.allCases {
            var settings = ReaderSettings()
            settings.theme = theme
            try await store.saveSettings(settings)
            let page = try await store.lockPage()
            var state = ReadingActivityRequest.content(page)
            XCTAssertEqual(state.theme, theme)
            XCTAssertTrue(request.fits(state))
            let encoded = try JSONEncoder().encode(state)
            XCTAssertEqual(try JSONDecoder().decode(ReadingActivity.ContentState.self, from: encoded).theme, theme)
            try attach(state, attributes: attributes, image: nil, name: "ActivityText-\(theme.rawValue)")

            state.imageID = UUID()
            XCTAssertTrue(request.fits(state))
            try attach(state, attributes: attributes, image: bitmap, name: "ActivityImage-\(theme.rawValue)")
        }
    }

    @MainActor
    private func attach(_ state: ReadingActivity.ContentState, attributes: ReadingActivity, image: CGImage?,
                        name: String) throws {
        let view = ReadingActivityPresentation(
            context: .init(attributes: attributes, state: state, isStale: false), illustration: image
        )
        let renderer = ImageRenderer(content: view.frame(width: 390))
        renderer.scale = 2
        let rendered = try XCTUnwrap(renderer.uiImage)
        XCTAssertEqual(rendered.size.width, 390)
        XCTAssertLessThanOrEqual(rendered.size.height, 160)
        let attachment = XCTAttachment(data: try XCTUnwrap(rendered.pngData()), uniformTypeIdentifier: "public.png")
        attachment.name = "Stage1-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
