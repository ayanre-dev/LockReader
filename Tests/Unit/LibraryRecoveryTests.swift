import Foundation
import ReaderCore
import XCTest

final class LibraryRecoveryTests: XCTestCase {
    func testLastReadSurvivesRelaunchAndDeletionClearsIt() async throws {
        let first = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        let second = try EPUB.open(EPUBTests.fixture("Reader-Review"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        try await store.saveBook(first)
        try await store.saveBook(second)
        _ = try await store.openSession(first.id)
        _ = try await store.openSession(second.id)

        let reopened = ReadingStore(directory: directory)
        let restored = try await reopened.restoreSession()
        let activityBook = try await reopened.lastReadBook()
        XCTAssertEqual(restored?.book.id, second.id)
        XCTAssertEqual(activityBook?.id, restored?.book.id)

        try await reopened.delete(second.id)
        let afterDeletion = ReadingStore(directory: directory)
        let deletedSession = try await afterDeletion.restoreSession()
        let deletedActivityBook = try await afterDeletion.lastReadBook()
        let otherBook = try await afterDeletion.book(first.id)
        XCTAssertNil(deletedSession)
        XCTAssertNil(deletedActivityBook)
        XCTAssertEqual(otherBook.id, first.id)
    }

    func testDamagedLastReadBookDoesNotSelectAnotherBook() async throws {
        let first = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        let second = try EPUB.open(EPUBTests.fixture("Reader-Review"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        try await store.saveBook(first)
        try await store.saveBook(second)
        _ = try await store.openSession(second.id)
        let manifest = directory.appendingPathComponent("Books/\(second.id)/manifest.json")
        try Data("unreadable".utf8).write(to: manifest, options: .atomic)

        let reopened = ReadingStore(directory: directory)
        do {
            _ = try await reopened.restoreSession()
            XCTFail("The saved book is damaged.")
        } catch LibraryError.damaged {
            do {
                _ = try await reopened.lastReadBook()
                XCTFail("The Live Activity must not use the damaged book.")
            } catch LibraryError.damaged {
                let selected = try await reopened.openSession(first.id)
                XCTAssertEqual(selected.book.id, first.id)
            }
        }
    }

    func testGenerationCleanupKeepsCurrentAndBackup() async throws {
        let book = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        try await store.saveBook(book)
        let firstEntries = try await store.library()
        let first = try XCTUnwrap(firstEntries.first?.coverURL).deletingLastPathComponent()
        try await store.saveBook(book)
        let secondEntries = try await store.library()
        let second = try XCTUnwrap(secondEntries.first?.coverURL).deletingLastPathComponent()
        try await store.saveBook(book)
        let thirdEntries = try await store.library()
        let third = try XCTUnwrap(thirdEntries.first?.coverURL).deletingLastPathComponent()
        let fs = FileManager.default
        XCTAssertFalse(fs.fileExists(atPath: first.path))
        XCTAssertTrue(fs.fileExists(atPath: second.path))
        XCTAssertTrue(fs.fileExists(atPath: third.path))

        let folder = third.deletingLastPathComponent()
        let interrupted = folder.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: interrupted, withIntermediateDirectories: false)
        let reopened = ReadingStore(directory: directory)
        _ = try await reopened.library()
        XCTAssertFalse(fs.fileExists(atPath: interrupted.path))
        let interruptedLater = folder.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: interruptedLater, withIntermediateDirectories: false)
        _ = try await reopened.library()
        XCTAssertTrue(fs.fileExists(atPath: interruptedLater.path))
        _ = try await ReadingStore(directory: directory).library()
        XCTAssertFalse(fs.fileExists(atPath: interruptedLater.path))
        try Data("unreadable".utf8).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
        let orphan = folder.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: orphan, withIntermediateDirectories: false)
        _ = try await reopened.library()
        XCTAssertTrue(fs.fileExists(atPath: second.path))
        XCTAssertTrue(fs.fileExists(atPath: third.path))
        XCTAssertTrue(fs.fileExists(atPath: orphan.path))
        let recovered = try await reopened.chapter(at: 0, in: book.id)
        XCTAssertFalse(recovered.html.isEmpty)

        try fs.removeItem(at: folder.appendingPathComponent("manifest.json"))
        _ = try await reopened.library()
        XCTAssertTrue(fs.fileExists(atPath: second.path))
        XCTAssertTrue(fs.fileExists(atPath: third.path))
        try fs.removeItem(at: folder.appendingPathComponent("manifest.json.previous"))
        _ = try await reopened.library()
        XCTAssertTrue(fs.fileExists(atPath: second.path))
        XCTAssertTrue(fs.fileExists(atPath: third.path))
    }

    func testFailedImportRemovesItsUnpublishedGeneration() async throws {
        let book = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        try await store.saveBook(book)
        let entries = try await store.library()
        let current = try XCTUnwrap(entries.first?.coverURL).deletingLastPathComponent()
        let folder = current.deletingLastPathComponent()
        var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as? [String: Any])
        var chapters = try XCTUnwrap(encoded["chapters"] as? [[String: Any]])
        let first = try XCTUnwrap(chapters.indices.first)
        chapters[first]["html"] = #"<p data-block="0"><img src="data:image/png;base64,A"></p>"#
        encoded["chapters"] = chapters
        let bad = try JSONDecoder().decode(ReaderBook.self, from: JSONSerialization.data(withJSONObject: encoded))
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        do {
            try await store.saveBook(bad)
            XCTFail("The invalid image should abort the import.")
        } catch LibraryError.damaged {
            let after = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            XCTAssertEqual(after, before)
        }
    }
}
