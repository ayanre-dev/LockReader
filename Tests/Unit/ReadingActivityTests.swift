import Foundation
import ReaderCore
import XCTest
@testable import LockReader

final class ReadingActivityTests: XCTestCase {
    @MainActor
    func testStartingAgainReplacesSessionWithNewDeadlineAtSamePosition() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let book = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)
        let initial = ReadingPosition(bookID: book.id, chapterID: "ch1", blockIndex: 2, charOffset: 1)
        try await store.save(initial, sequence: 1)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let original = ReadingActivity(sessionID: "old", bookID: book.id, deadline: now.addingTimeInterval(900))
        var active: ReadingActivity? = original
        var events: [String] = []

        try await ReadingActivityRequest.replace(
            minutes: 1, store: store, now: { now },
            endCurrent: {
                XCTAssertEqual(active?.sessionID, original.sessionID)
                active = nil
                events.append("end")
            },
            request: { attributes, state in
                XCTAssertNil(active)
                XCTAssertEqual(state.lines.count, 3)
                active = attributes
                events.append("start")
            }
        )
        XCTAssertEqual(events, ["end", "start"])
        XCTAssertNotEqual(active?.sessionID, original.sessionID)
        XCTAssertEqual(active?.bookID, book.id)
        XCTAssertEqual(active?.deadline, now.addingTimeInterval(60))
        let saved = await store.loadPosition(for: book)
        XCTAssertEqual(saved, initial)
    }

    func testExpiredIntentCannotMoveInEitherDirection() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        let book = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        try await store.saveBook(book)
        _ = try await store.openSession(book.id)
        let initial = ReadingPosition(bookID: book.id, chapterID: "ch1", blockIndex: 4, charOffset: 1)
        try await store.save(initial, sequence: 1)
        let expired = ReadingActivityRequest(attributes: .init(
            sessionID: "old", bookID: book.id, deadline: .distantPast
        ))
        for forward in [true, false] {
            do {
                _ = try await expired.turn(forward: forward, store: store)
                XCTFail("An expired session accepted a page turn.")
            } catch LockReadingError.expired {
                let saved = await store.loadPosition(for: book)
                XCTAssertEqual(saved, initial)
            }
        }
    }

    func testActivityPayloadFitsWithDenseJapaneseAndLongTitle() throws {
        let attributes = ReadingActivity(
            sessionID: UUID().uuidString, bookID: String(repeating: "a", count: 64), deadline: .distantFuture
        )
        let request = ReadingActivityRequest(attributes: attributes)
        let line = String(repeating: "読書「空。」", count: 8)
        let content = ReadingActivityRequest.makeContent(
            title: String(repeating: "日本語の長いタイトル👩‍👩‍👧‍👦", count: 1000),
            lines: [line, line, line], font: "Rounded", hasPrevious: true, hasNext: true
        )
        XCTAssertEqual(content.lines, [line, line, line])
        XCTAssertEqual(content.font, "Rounded")
        XCTAssertLessThanOrEqual(content.title.utf8.count, 100)
        XCTAssertTrue(request.fits(content))
        let encoder = JSONEncoder()
        XCTAssertLessThan(try encoder.encode(attributes).count + encoder.encode(content).count, 4096)
    }

    func testColdIntentRequestMigratesAndTurnsWithoutReaderUI() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let book = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        try JSONEncoder().encode(book).write(to: dir.appendingPathComponent("book.json"))
        let initial = ReadingPosition(bookID: book.id, chapterID: "ch1", blockIndex: 2, charOffset: 0)
        struct Legacy: Encodable { let version = 1; let position: ReadingPosition }
        try JSONEncoder().encode(Legacy(position: initial)).write(to: dir.appendingPathComponent("position.json"))
        let request = ReadingActivityRequest(attributes: ReadingActivity(
            sessionID: UUID().uuidString, bookID: book.id, deadline: .distantFuture
        ))
        let forward = try await request.turn(forward: true, store: ReadingStore(directory: dir))
        XCTAssertEqual(forward.lines.count, 3)
        XCTAssertTrue(forward.hasPrevious)
        let reopened = ReadingStore(directory: dir)
        let back = try await request.turn(forward: false, store: reopened)
        let saved = await reopened.loadPosition(for: book)
        XCTAssertEqual(saved, initial)
        XCTAssertNotEqual(forward.lines, back.lines)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("M1-backup/book.json").path))
    }
}
