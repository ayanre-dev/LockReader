import Foundation
import ImageIO
import XCTest
@testable import ReaderCore
@testable import LockReader

final class LockReadingImageTests: XCTestCase {
    func testFindsImageOnlySpinePagesAndPrefersEarlierOnTie() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let book = try EPUB.open(EPUBTests.fixture("M3-SplitChapter"))
        XCTAssertEqual(book.chapters.count, 5)
        XCTAssertEqual(book.chapterLinks.count, 2)
        let middle = try XCTUnwrap(book.chapters.dropFirst(2).first)
        let last = try XCTUnwrap(book.chapters.last)
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)

        for (sequence, entry) in [(middle, 112), (last, 160)].enumerated() {
            let (chapter, expectedWidth) = entry
            let position = ReadingPosition(bookID: book.id, chapterID: chapter.id, blockIndex: 0, charOffset: 0)
            try await store.save(position, sequence: UInt64(sequence + 1))
            let before = try await store.lockPage()
            let result = try await store.lockImage(bookID: book.id, deadline: .distantFuture)
            let image = try XCTUnwrap(result, "An image-only spine page should still be found.")
            let source = try XCTUnwrap(CGImageSourceCreateWithData(image.thumbnail as CFData, nil))
            let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(bitmap.width, expectedWidth)
            XCTAssertEqual(image.page.lines, before.lines)
            let saved = await store.loadPosition(for: book)
            XCTAssertEqual(saved, position)
        }
    }

    func testChoosesNearestBlockAndNearestInlineImage() throws {
        let files = ChapterFiles(
            html: """
                <figure data-block="0"><img src="lockreader-image:0" alt=""></figure>
                <p data-block="1">前</p>
                <p data-block="2">字<img src="lockreader-image:1" alt="">+                <ruby>本文<rt>ほんぶん</rt></ruby>👩‍👩‍👧‍👦末<img src="lockreader-image:2" alt=""></p>
                <p data-block="3">後</p>
                """,
            images: (0..<3).map { _ in .init(file: "fixture", media: "image/png") }
        )
        XCTAssertEqual(try files.closestImage(toBlock: 1, charOffset: 0), 0)
        XCTAssertEqual(try files.closestImage(toBlock: 2, charOffset: 1), 1)
        XCTAssertEqual(try files.closestImage(toBlock: 2, charOffset: 5), 2)
        XCTAssertEqual(try files.closestImage(toBlock: 3, charOffset: 0), 1)
        let text = ChapterFiles(html: "<p data-block=\"0\">Text</p>", images: [])
        XCTAssertNil(try text.closestImage(toBlock: 0, charOffset: 0))
    }

    @MainActor
    func testLargeIllustrationTogglesThroughGroupCacheWithoutChangingPosition() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let book = try EPUB.open(EPUBTests.fixture("M2-Illustrated"))
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)
        let chapter = try XCTUnwrap(book.chapters.last)
        let position = ReadingPosition(bookID: book.id, chapterID: chapter.id, blockIndex: 0, charOffset: 0)
        try await store.save(position, sequence: 1)
        let initialPage = try await store.lockPage()
        let initial = ReadingActivityRequest.content(initialPage)
        XCTAssertEqual(initial.hasImage, true)

        let appCache = ReadingImageCache(probe: AppGroupProbe(surface: .app) { _ in dir })
        let extensionCache = ReadingImageCache(probe: AppGroupProbe(surface: .activity) { _ in dir })
        let request = ReadingActivityRequest(attributes: .init(
            sessionID: UUID().uuidString, bookID: book.id, deadline: .distantFuture
        ))
        let showing = try await request.toggleImage(initial, store: store, cache: appCache)
        let imageID = try XCTUnwrap(showing.imageID)
        let bytes = try XCTUnwrap(extensionCache.read(imageID))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(bytes as CFData, nil))
        let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertLessThanOrEqual(bitmap.width, 240)
        XCTAssertLessThanOrEqual(bitmap.height, 124)
        XCTAssertEqual(bitmap.width, bitmap.height)
        XCTAssertTrue(request.fits(showing))
        XCTAssertEqual(showing.lines, initial.lines)
        let text = try await request.toggleImage(showing, store: store, cache: appCache)
        XCTAssertNil(text.imageID)
        XCTAssertEqual(text.lines, initial.lines)
        let saved = await store.loadPosition(for: book)
        XCTAssertEqual(saved, position)

        let bookFolder = dir.appendingPathComponent("Books/\(book.id)")
        let entries = try FileManager.default.contentsOfDirectory(at: bookFolder, includingPropertiesForKeys: nil)
        let generation = try XCTUnwrap(entries.first { UUID(uuidString: $0.lastPathComponent) != nil })
        let chapterData = try Data(contentsOf: generation.appendingPathComponent("chapter-63.json"))
        let record = try JSONSerialization.jsonObject(with: chapterData) as? [String: Any]
        let value = try XCTUnwrap(record?["value"] as? [String: Any])
        let assets = try XCTUnwrap(value["images"] as? [[String: String]])
        let file = try XCTUnwrap(assets.first?["file"])
        try Data("invalid image".utf8).write(to: generation.appendingPathComponent(file), options: .atomic)
        do {
            _ = try await request.toggleImage(text, store: store, cache: appCache)
            XCTFail("A corrupt illustration should fail.")
        } catch LibraryError.damaged {
            let unchanged = try await store.lockPage()
            XCTAssertEqual(unchanged.position, position)
            XCTAssertEqual(unchanged.lines, initial.lines)
        }
    }

    @MainActor
    func testTextOnlyChapterAndExpiredImageActionDoNotMove() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let chapter = ReaderBook.Chapter(id: "one", title: "One", html: "<p data-block=\"0\">本文</p>", blockCount: 1)
        let book = ReaderBook(id: String(repeating: "c", count: 64), title: "Text only",
                              chapters: [chapter], contents: nil, cover: nil)
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)
        let page = try await store.lockPage()
        let content = ReadingActivityRequest.content(page)
        XCTAssertEqual(content.hasImage, false)
        let cache = ReadingImageCache(probe: AppGroupProbe(surface: .app) { _ in dir })
        let valid = ReadingActivityRequest(attributes: .init(sessionID: "a", bookID: book.id, deadline: .distantFuture))
        let requested = try await valid.toggleImage(content, store: store, cache: cache)
        XCTAssertNil(requested.imageID)
        XCTAssertEqual(requested.lines, content.lines)

        let expired = ReadingActivityRequest(attributes: .init(sessionID: "a", bookID: book.id, deadline: .distantPast))
        do {
            _ = try await expired.toggleImage(content, store: store, cache: cache)
            XCTFail("An expired activity accepted an image request.")
        } catch LockReadingError.expired {
            let saved = await store.loadPosition(for: book)
            XCTAssertNil(saved)
        }
    }
}
