import Foundation
@testable import ReaderCore
import XCTest
@testable import LockReader

final class EPUBTests: XCTestCase {
    func testWhitespaceAndEscapedTextKeepTheirSanitizedBlocks() throws {
        let input = #"<body><p> &#xD;&#xA;&#x9; </p><p>&#xA0;</p><p>「猫」 &amp; &lt;x&gt; &quot;</p></body>"#
        let body = try BookXML.parse(Data(input.utf8))
        var sanitizer = ChapterHTML { _ in nil }
        try sanitizer.append(body.children)
        XCTAssertEqual(sanitizer.blockCount, 2)
        XCTAssertEqual(sanitizer.html,
                       "<p data-block=\"0\">\u{00a0}</p><p data-block=\"1\">「猫」 &amp; &lt;x&gt; &quot;</p>")
    }

    static func fixture(_ name: String, extension ext: String = "epub") throws -> URL {
        try XCTUnwrap(Bundle(for: EPUBTests.self).url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
    }

    func testImportKeepsRubyAndImagesAndRemovesActiveContent() throws {
        let book = try EPUB.open(Self.fixture("Japanese-Small"))
        XCTAssertEqual(book.chapters.count, 3)
        XCTAssertEqual(book.chapters[0].id, "ch1")
        XCTAssertEqual(book.chapterLinks.first?.title, "目次の章 1")
        XCTAssertEqual(book.chapterLinks.last?.title, "同じファイル内の別の章")
        XCTAssertEqual(book.chapterLinks.last?.chapterID, "ch1")
        XCTAssertEqual(book.chapterLinks.last?.blockIndex, 4)
        XCTAssertTrue(book.chapters[0].html.contains("<ruby>青空<rp>"))
        XCTAssertTrue(book.chapters[0].html.contains("<rt>あおぞら</rt>"))
        XCTAssertTrue(book.chapters[0].html.contains("src=\"data:image/png;base64,"))
        for forbidden in ["<script", "<style", "onclick", "example.invalid"] {
            XCTAssertFalse(book.chapters[0].html.contains(forbidden))
        }
        XCTAssertEqual(try EPUB.open(Self.fixture("Japanese-Small")).id, book.id)
        XCTAssertEqual(try EPUB.open(Self.fixture("Japanese-Large")).chapters.count, 64)
    }

    func testSVGWrapperRetainsOnlyLocalRasterIllustration() throws {
        let book = try EPUB.open(Self.fixture("Reader-Review"))
        let html = try XCTUnwrap(book.chapters.first?.html)
        XCTAssertEqual(html.components(separatedBy: "data:image/png;base64,").count, 2)
        XCTAssertTrue(html.contains("alt=\"青と黄色の見本\""))
        for forbidden in ["<svg", "foreignObject", "<script", "example.invalid"] {
            XCTAssertFalse(html.contains(forbidden), forbidden)
        }
    }

    func testRejectsProtectedMalformedAndUnsafeArchives() throws {
        for (name, expected) in [("Protected", EPUBError.protected), ("Invalid", .invalid), ("Unsafe-Path", .invalid)] {
            XCTAssertThrowsError(try EPUB.open(Self.fixture(name))) { error in
                XCTAssertEqual(error as? EPUBError, expected)
            }
        }
        let legacy = try EPUB.open(Self.fixture("Obfuscated-Font"))
        XCTAssertEqual(legacy.chapters.count, 1)
        XCTAssertEqual(legacy.chapterLinks.first?.title, "旧版の章")
        XCTAssertEqual(legacy.chapterLinks.first?.blockIndex, 4)
    }

    func testPositionNormalizationMatchesSharedGraphemeFixtures() throws {
        struct Example: Decodable {
            var parts: [String]
            var normalized: String
            var count: Int
        }
        let data = try Data(contentsOf: Self.fixture("PositionText", extension: "json"))
        for example in try JSONDecoder().decode([Example].self, from: data) {
            let normalized = ReadingText.normalize(example.parts.joined())
            XCTAssertEqual(normalized, example.normalized)
            XCTAssertEqual(normalized.count, example.count)
        }
    }

    func testLegacyMigrationAndIndependentBookPositions() async throws {
        let small = try EPUB.open(Self.fixture("Japanese-Small"))
        let large = try EPUB.open(Self.fixture("Japanese-Large"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = ReadingPosition(bookID: small.id, chapterID: "ch1", blockIndex: 2, charOffset: 1)
        let second = ReadingPosition(bookID: large.id, chapterID: "ch1", blockIndex: 4, charOffset: 2)
        struct Legacy: Encodable { let version = 1; let position: ReadingPosition }
        try JSONEncoder().encode(small).write(to: dir.appendingPathComponent("book.json"))
        try JSONEncoder().encode(Legacy(position: first)).write(to: dir.appendingPathComponent("position.json"))
        let previous = ReadingPosition(bookID: small.id, chapterID: "ch1", blockIndex: 1, charOffset: 0)
        let interrupted = dir.appendingPathComponent("Books/\(small.id)")
        try FileManager.default.createDirectory(at: interrupted, withIntermediateDirectories: true)
        let backupBytes = try JSONEncoder().encode(Legacy(position: previous))
        try backupBytes.write(to: dir.appendingPathComponent("position.previous.json"))
        try backupBytes.write(to: interrupted.appendingPathComponent("position.previous.json"))
        let store = ReadingStore(directory: dir)
        try await store.migrate()
        try await store.migrate()
        try await store.saveBook(large)
        try await store.save(second, sequence: 2)
        let reopened = ReadingStore(directory: dir)
        let a = await reopened.loadPosition(for: small)
        let b = await reopened.loadPosition(for: large)
        XCTAssertEqual(a, first)
        XCTAssertEqual(b, second)
        let backup = try Data(contentsOf: dir.appendingPathComponent("M1-backup/book.json"))
        XCTAssertEqual(try JSONDecoder().decode(ReaderBook.self, from: backup).id, small.id)
    }

    func testStoreRestoresPreviousPositionAfterDamageAndIgnoresOldWrites() async throws {
        let book = try EPUB.open(Self.fixture("Japanese-Small"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let first = ReadingPosition(bookID: book.id, chapterID: "ch1", blockIndex: 2, charOffset: 3)
        let second = ReadingPosition(bookID: book.id, chapterID: "ch2", blockIndex: 2, charOffset: 4)
        try await store.saveBook(book)
        try await store.save(first, sequence: 1)
        try await store.save(second, sequence: 3)
        try await store.save(first, sequence: 2)
        let reopened = ReadingStore(directory: dir)
        let saved = await reopened.loadPosition(for: book)
        let loadedBook = try await reopened.loadBook()
        XCTAssertEqual(saved, second)
        XCTAssertEqual(loadedBook?.id, book.id)

        try Data("broken".utf8).write(to: dir.appendingPathComponent("Books/\(book.id)/position.json"))
        let recovered = await reopened.loadPosition(for: book)
        XCTAssertEqual(recovered, first)
    }
}
