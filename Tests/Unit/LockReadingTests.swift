import Foundation
import XCTest
@testable import ReaderCore

final class LockReadingTests: XCTestCase {
    func testThreeLinesPreserveGraphemesAndAvoidLeadingPunctuation() throws {
        let legacy = try Data(contentsOf: EPUBTests.fixture("PositionText", extension: "json"))
        struct Example: Decodable {
            let normalized: String
            let count: Int
            let markup: String?
        }
        let cases = try JSONDecoder().decode([Example].self, from: legacy)
        for sample in cases {
            guard let markup = sample.markup else { continue }
            let text = try ChapterFiles(html: markup, images: []).textBlocks(expectedCount: 1)
            XCTAssertEqual(text, [sample.normalized])
            XCTAssertEqual(text.first?.count, sample.count)
        }
        XCTAssertTrue(cases.contains { $0.markup != nil })
        let source = String(repeating: "かな👩‍👩‍👧‍👦English 12、空。」』しおり", count: 200)
        let chapter = LockChapterText(
            bookID: "book", chapterID: "chapter", blocks: ["", source, "", "最終段落"]
        )
        var cursor = try XCTUnwrap(chapter.first)
        var collected = ""
        while let page = try chapter.page(at: cursor) {
            XCTAssertTrue((1...3).contains(page.lines.count))
            for line in page.lines {
                XCTAssertFalse(line.first.map { "、。」』".contains($0) } ?? true)
                collected += line
            }
            guard let next = page.next else { break }
            guard next != cursor else { return XCTFail("The next start must move forward.") }
            cursor = next
        }
        XCTAssertEqual(collected, source + "最終段落")
        XCTAssertNil(try LockChapterText(bookID: "book", chapterID: "empty", blocks: ["", ""]).page(
            at: ReadingPosition(bookID: "book", chapterID: "empty", blockIndex: 0, charOffset: 0)
        ))
    }

    func testHundredRapidTurnsAndExactPreviousAfterStoreRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let book = generatedBook(id: "a")
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)
        let first = try await store.lockPage()
        let results = try await burst(.next, book: book.id, store: store)
        XCTAssertEqual(Set(results.map(\.position)).count, 100)
        XCTAssertTrue(results.contains { $0.position.chapterID == "second" })
        let reopened = ReadingStore(directory: dir)
        let back = try await burst(.previous, book: book.id, store: reopened)
        XCTAssertEqual(Set(back.map(\.position)).count, 100)
        let final = try await reopened.lockPage()
        XCTAssertEqual(final.position, first.position)
        XCTAssertEqual(final.lines, first.lines)
        do {
            _ = try await reopened.moveOnLockScreen(.previous, bookID: book.id, deadline: .distantFuture)
            XCTFail("First page should reject a backwards turn.")
        } catch LockReadingError.beginning {
            let unchanged = try await reopened.lockPage()
            XCTAssertEqual(unchanged.position, first.position)
        }
    }

    func testPreviousHistoryIsCappedAndReplaysOverAThousandTurnsAcrossChapters() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let text = String(repeating: "日本語とEnglish、次の段落。", count: 190)
        let chapters = (0..<25).map { index in
            ReaderBook.Chapter(id: "chapter-\(index)", title: "Chapter \(index)",
                               html: "<p data-block=\"0\">\(text)</p>", blockCount: 1)
        }
        let book = ReaderBook(id: String(repeating: "d", count: 64), title: "History",
                              chapters: chapters, contents: nil, cover: nil)
        try await store.saveBook(book)
        let reader = try await store.openSession(book.id)
        let start = ReadingPosition(bookID: book.id, chapterID: "chapter-0", blockIndex: 0, charOffset: 7)
        try await store.save(start, sequence: 1, owner: reader.owner)
        let first = try await store.moveOnLockScreen(.previous, bookID: book.id, deadline: .distantFuture)
        _ = try await store.moveOnLockScreen(.next, bookID: book.id, deadline: .distantFuture)
        var expected = [try await store.lockPage()]
        for _ in 0..<1_005 {
            expected.append(try await store.moveOnLockScreen(.next, bookID: book.id, deadline: .distantFuture))
        }
        XCTAssertGreaterThan(Set(expected.prefix(505).map(\.position.chapterID)).count, 2)

        let bookFolder = dir.appendingPathComponent("Books/\(book.id)")
        XCTAssertEqual(try savedPastCount(in: bookFolder.appendingPathComponent("position.json")), 500)
        XCTAssertEqual(try savedPastCount(in: bookFolder.appendingPathComponent("position.previous.json")), 500)

        // Simulate a pre-cap M3 save with a short page before the original in-app anchor.
        struct Legacy: Encodable {
            struct History: Encodable {
                let past: [ReadingPosition]
                let future: [ReadingPosition] = []
            }
            let version = 2
            let position: ReadingPosition
            let history: History
        }
        let end = try XCTUnwrap(expected.last)
        let legacy = Legacy(position: end.position, history: .init(past: [first.position] + expected.dropLast().map(\.position)))
        try JSONEncoder().encode(legacy).write(to: bookFolder.appendingPathComponent("position.json"), options: .atomic)
        let reopened = ReadingStore(directory: dir)
        let firstBack = try await reopened.moveOnLockScreen(.previous, bookID: book.id, deadline: .distantFuture)
        XCTAssertEqual(firstBack.position, expected.dropLast().last?.position)
        XCTAssertEqual(firstBack.lines, expected.dropLast().last?.lines)
        XCTAssertEqual(try savedPastCount(in: bookFolder.appendingPathComponent("position.json")), 500)
        XCTAssertEqual(try savedPastCount(in: bookFolder.appendingPathComponent("position.previous.json")), 500)
        for page in expected.dropLast(2).reversed() {
            let previous = try await reopened.moveOnLockScreen(.previous, bookID: book.id, deadline: .distantFuture)
            XCTAssertEqual(previous.position, page.position)
            XCTAssertEqual(previous.lines, page.lines)
        }
        let restored = await reopened.loadPosition(for: book)
        XCTAssertEqual(restored, start)
        let backToFirst = try await reopened.moveOnLockScreen(.previous, bookID: book.id, deadline: .distantFuture)
        XCTAssertEqual(backToFirst.position, first.position)
        XCTAssertEqual(backToFirst.lines, first.lines)
    }

    func testLockMoveRejectsStaleReaderExpiredBookSwitchAndDeletion() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let first = generatedBook(id: "a")
        let other = generatedBook(id: "b")
        try await store.saveBook(first)
        try await store.saveBook(other)
        let old = try await store.openSession(first.id)
        let start = try await store.lockPage()
        let moved = try await store.moveOnLockScreen(.next, bookID: first.id, deadline: .distantFuture)
        try await store.save(start.position, sequence: .max, owner: old.owner)
        let reopened = try await store.refreshReaderSession(bookID: first.id, owner: old.owner)
        XCTAssertEqual(reopened?.position, moved.position)
        do {
            _ = try await store.moveOnLockScreen(.next, bookID: first.id, deadline: .distantPast)
            XCTFail("Expired sessions cannot move.")
        } catch LockReadingError.expired {
            let position = try await store.lockPage()
            XCTAssertEqual(position.position, moved.position)
        }
        _ = try await store.openSession(other.id)
        do {
            _ = try await store.moveOnLockScreen(.next, bookID: first.id, deadline: .distantFuture)
            XCTFail("Old activity cannot move the new book.")
        } catch LockReadingError.bookChanged {
            let position = await store.loadPosition(for: other)
            XCTAssertNil(position)
        }
        try await store.delete(other.id)
        do {
            _ = try await store.moveOnLockScreen(.next, bookID: other.id, deadline: .distantFuture)
            XCTFail("Deleted book cannot move.")
        } catch LockReadingError.noBook {
            let position = await store.loadPosition(for: first)
            XCTAssertEqual(position, moved.position)
        }
    }

    func testChapterBoundariesAndCorruptionLeavePreviousPositionIntact() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let book = generatedBook(id: "c", length: 1)
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)
        let initial = try await store.lockPage()
        let end = try await store.moveOnLockScreen(.next, bookID: book.id, deadline: .distantFuture)
        XCTAssertEqual(end.position.chapterID, "second")
        XCTAssertFalse(end.hasNext)
        do {
            _ = try await store.moveOnLockScreen(.next, bookID: book.id, deadline: .distantFuture)
            XCTFail("No next page exists.")
        } catch LockReadingError.end {
            let back = try await store.moveOnLockScreen(.previous, bookID: book.id, deadline: .distantFuture)
            XCTAssertEqual(back.position, initial.position)
        }
        let dirBook = dir.appendingPathComponent("Books/\(book.id)")
        let generation = try XCTUnwrap(FileManager.default.contentsOfDirectory(
            at: dirBook, includingPropertiesForKeys: nil
        ).first { UUID(uuidString: $0.lastPathComponent) != nil })
        try Data("bad".utf8).write(to: generation.appendingPathComponent("chapter-2.json"), options: .atomic)
        do {
            _ = try await store.moveOnLockScreen(.next, bookID: book.id, deadline: .distantFuture)
            XCTFail("The destination chapter is damaged.")
        } catch LibraryError.damaged {
            let unchanged = await store.loadPosition(for: book)
            XCTAssertEqual(unchanged, initial.position)
        }
    }

    private struct SavedHistory: Decodable {
        struct History: Decodable { let past: [ReadingPosition] }
        let history: History
    }

    private func savedPastCount(in file: URL) throws -> Int {
        let data = try Data(contentsOf: file)
        let saved = try JSONDecoder().decode(SavedHistory.self, from: data)
        return saved.history.past.count
    }

    private func generatedBook(id: String, length: Int = 45) -> ReaderBook {
        let first = String(repeating: "文章の段落を読む。", count: length)
        let second = String(repeating: "新しい章の続きです。", count: length == 1 ? 1 : 1000)
        return ReaderBook(id: String(repeating: id, count: 64), title: "テスト本", chapters: [
            .init(id: "first", title: "First", html: "<p data-block=\"0\">\(first)</p>", blockCount: 1),
            .init(id: "empty", title: "Empty", html: "<p data-block=\"0\"></p>", blockCount: 1),
            .init(id: "second", title: "Second", html: "<p data-block=\"0\">\(second)</p>", blockCount: 1)
        ], contents: nil, cover: nil)
    }

    private func burst(
        _ direction: LockReadingDirection, book: String, store: ReadingStore
    ) async throws -> [LockReadingPage] {
        try await withThrowingTaskGroup(of: LockReadingPage.self) { group in
            for _ in 0..<100 {
                group.addTask {
                    try await store.moveOnLockScreen(direction, bookID: book, deadline: .distantFuture)
                }
            }
            var results: [LockReadingPage] = []
            for try await page in group { results.append(page) }
            return results
        }
    }
}
