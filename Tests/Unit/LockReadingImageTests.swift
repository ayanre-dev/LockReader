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
        XCTAssertEqual(try files.imagesByDistance(toBlock: 1, charOffset: 0).first, 0)
        XCTAssertEqual(try files.imagesByDistance(toBlock: 2, charOffset: 1).first, 1)
        XCTAssertEqual(try files.imagesByDistance(toBlock: 2, charOffset: 5).first, 2)
        XCTAssertEqual(try files.imagesByDistance(toBlock: 3, charOffset: 0).first, 1)
        let text = ChapterFiles(html: "<p data-block=\"0\">Text</p>", images: [])
        XCTAssertTrue(try text.imagesByDistance(toBlock: 0, charOffset: 0).isEmpty)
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
        // Corrupt the other candidates too to exercise failure after the whole-book search.
        let generationFiles = try FileManager.default.contentsOfDirectory(at: generation, includingPropertiesForKeys: nil)
        for asset in generationFiles where asset.pathExtension == "image" && asset.lastPathComponent != file {
            try Data("invalid image".utf8).write(to: asset, options: .atomic)
        }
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
        XCTAssertEqual(requested.status.message, "No image in this book")
        XCTAssertEqual(requested.lines, content.lines)
        XCTAssertFalse(ToggleReadingImageIntent.openAppWhenRun)

        let expired = ReadingActivityRequest(attributes: .init(sessionID: "a", bookID: book.id, deadline: .distantPast))
        do {
            _ = try await expired.toggleImage(content, store: store, cache: cache)
            XCTFail("An expired activity accepted an image request.")
        } catch LockReadingError.expired {
            let saved = await store.loadPosition(for: book)
            XCTAssertNil(saved)
        }
    }

    @MainActor
    func testLegacyActivityAndManifestFindNextUsableImageWithoutMoving() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = ReadingStore(directory: dir)
        let book = try EPUB.open(EPUBTests.fixture("M3-SplitChapter"))
        try await original.saveBook(book)
        _ = try await original.openSession(book.id)
        let middle = try XCTUnwrap(book.chapters.dropFirst(2).first)
        let position = ReadingPosition(bookID: book.id, chapterID: middle.id, blockIndex: 0, charOffset: 0)
        try await original.save(position, sequence: 1)
        let before = try await original.lockPage()
        XCTAssertEqual(before.hasImage, true)
        let expectedRows = ["川沿いを歩いた。", "", ""]

        let folder = dir.appendingPathComponent("Books/\(book.id)")
        let manifestURL = folder.appendingPathComponent("manifest.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL))
        var record = try XCTUnwrap(json as? [String: Any])
        var manifest = try XCTUnwrap(record["value"] as? [String: Any])
        manifest.removeValue(forKey: "imageSpineIndices")
        record["value"] = manifest
        try JSONSerialization.data(withJSONObject: record).write(to: manifestURL, options: .atomic)
        let generationID = try XCTUnwrap(manifest["generation"] as? String)
        let generation = folder.appendingPathComponent(generationID)
        let firstImage = try JSONDecoder().decode(
            SavedImageChapter.self, from: Data(contentsOf: generation.appendingPathComponent("chapter-1.json"))
        )
        let damaged = try XCTUnwrap(firstImage.value.images.first)
        try Data("broken image".utf8).write(to: generation.appendingPathComponent(damaged.file), options: .atomic)
        let store = ReadingStore(directory: dir)

        let challenge = UUID()
        let oldPayload = """
            {"title":"Old text","lines":["Old lines"],"font":"Mincho","hasPrevious":true,"hasNext":true,
             "status":"reading","hasImage":false,"imageID":"\(UUID())","appGroupChallenge":"\(challenge)"}
            """
        let old = try JSONDecoder().decode(ReadingActivity.ContentState.self, from: Data(oldPayload.utf8))
        XCTAssertNil(old.imagePresentationVersion)
        let request = ReadingActivityRequest(attributes: .init(
            sessionID: UUID().uuidString, bookID: book.id, deadline: .distantFuture
        ))
        let cache = ReadingImageCache(probe: AppGroupProbe(surface: .app) { _ in dir })
        let showing = try await request.toggleImage(old, store: store, cache: cache)
        XCTAssertNotNil(showing.imagePresentationVersion)
        XCTAssertEqual(showing.appGroupChallenge, challenge)
        XCTAssertEqual(showing.lines, expectedRows)
        let id = try XCTUnwrap(showing.imageID)
        XCTAssertNotEqual(id, old.imageID)
        let thumbnail = try XCTUnwrap(cache.read(id))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(thumbnail as CFData, nil))
        let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(bitmap.width, 160, "Skip the damaged earlier page and use the later image.")
        let text = try await request.toggleImage(showing, store: store, cache: cache)
        XCTAssertNil(text.imageID)
        XCTAssertEqual(text.lines, expectedRows)
        let saved = await store.loadPosition(for: book)
        XCTAssertEqual(saved, position)

        let unavailableCache = ReadingImageCache(probe: AppGroupProbe(surface: .app) { _ in nil })
        do {
            _ = try await request.toggleImage(text, store: store, cache: unavailableCache)
            XCTFail("An unavailable cache should report a display failure.")
        } catch ReadingImageCache.Failure.unavailable {
            let unchanged = await store.loadPosition(for: book)
            XCTAssertEqual(unchanged, position)
        }
    }

    private struct SavedImageChapter: Decodable {
        struct Value: Decodable {
            struct Image: Decodable { let file: String }
            let images: [Image]
        }
        let value: Value
    }
}
