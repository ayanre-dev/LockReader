import Foundation
import ReaderCore
import XCTest

final class LibraryTests: XCTestCase {
    func testKeepScreenAwakeDefaultsOffAndPersistsAcrossStores() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        var settings = try await store.settings()
        XCTAssertFalse(settings.keepScreenAwake ?? false)
        settings.keepScreenAwake = true
        try await store.saveSettings(settings)
        let reopened = ReadingStore(directory: directory)
        let restored = try await reopened.settings()
        XCTAssertEqual(restored.keepScreenAwake, true)
    }

    func testLargeIllustratedBookStoresMediaSeparatelyAndIsolatesCorruptChapter() async throws {
        let fixture = try EPUBTests.fixture("M2-Illustrated")
        var start = ProcessInfo.processInfo.systemUptime
        let original = try EPUB.importBook(fixture)
        let parseTime = ProcessInfo.processInfo.systemUptime - start
        XCTAssertGreaterThan(original.original.count, 2_000_000)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        start = ProcessInfo.processInfo.systemUptime
        try await store.saveBook(original.book, original: original.original)
        let saveTime = ProcessInfo.processInfo.systemUptime - start
        let small = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        try await store.saveBook(small)
        start = ProcessInfo.processInfo.systemUptime
        let entries = try await store.library()
        let libraryTime = ProcessInfo.processInfo.systemUptime - start
        print(String(format: "EPUB_STORAGE_TIMING parse=%.3fs save=%.3fs shelf=%.3fs", parseTime, saveTime, libraryTime))
        let large = try XCTUnwrap(entries.first { $0.id == original.book.id })
        let cover = try XCTUnwrap(large.coverURL)
        let generation = cover.deletingLastPathComponent()
        XCTAssertEqual(try Data(contentsOf: generation.appendingPathComponent("original.epub")), original.original)
        XCTAssertGreaterThan(try Data(contentsOf: cover).count, 1_000_000)
        let metadata = try await store.book(large.id)
        XCTAssertEqual(metadata.chapters.count, 64)
        XCTAssertTrue(metadata.chapters.allSatisfy { $0.html.isEmpty })

        let lastFile = generation.appendingPathComponent("chapter-63.json")
        let bytes = try Data(contentsOf: lastFile)
        let json = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertFalse(json.contains("base64,"))
        let raster = try XCTUnwrap(json.range(of: #"[0-9a-f]{64}\.image"#, options: .regularExpression))
        try FileManager.default.removeItem(at: generation.appendingPathComponent(String(json[raster])))
        let first = try await store.chapter(at: 0, in: large.id)
        XCTAssertTrue(first.html.contains("data:image/png;base64,"))
        do {
            _ = try await store.chapter(at: 63, in: large.id)
            XCTFail("A chapter with missing media should fail independently.")
        } catch {
            let other = try await store.chapter(at: 0, in: small.id)
            XCTAssertFalse(other.html.isEmpty)
        }
        try Data("broken".utf8).write(to: lastFile)
        do {
            _ = try await store.chapter(at: 63, in: large.id)
            XCTFail("A chapter with invalid JSON should fail independently.")
        } catch {
            let remaining = try await store.library()
            XCTAssertEqual(remaining.count, 2)
        }
    }

    func testStyledReimportKeepsLegacyOffsetsBookmarksAndSettings() async throws {
        let imported = try EPUB.importBook(EPUBTests.fixture("M2-Illustrated"))
        let id = imported.book.id
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoded = try JSONEncoder().encode(imported.book)
        let styled = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        let unstyled = styled.replacingOccurrences(
            of: #" class=\\"lr-(?:emphasis|sideways|combine|character)\\""#, with: "", options: .regularExpression
        )
        XCTAssertNotEqual(unstyled, styled)
        try Data(unstyled.utf8).write(to: dir.appendingPathComponent("book.json"))
        let store = ReadingStore(directory: dir)
        try await store.migrate()
        let legacyResults = try await store.search("探索語", in: id)
        let saved = try XCTUnwrap(legacyResults.first?.position)
        let oldChapter = try await store.chapter(at: 0, in: id)
        XCTAssertFalse(oldChapter.html.contains("lr-emphasis"))
        try await store.save(saved, sequence: 2)
        _ = try await store.toggleBookmark(saved)
        var settings = ReaderSettings()
        settings.vertical = false
        settings.fontSize = 14
        settings.spacing = 2.2
        settings.font = "Gothic"
        settings.dark = true
        try await store.saveSettings(settings)
        try await store.saveBook(imported.book, original: imported.original)
        do {
            try await store.saveBook(imported.book, original: imported.original)
            XCTFail("The same EPUB must use its existing entry.")
        } catch LibraryError.duplicate {
            let entries = try await store.library()
            XCTAssertEqual(entries.count, 1)
        }
        let reopened = ReadingStore(directory: dir)
        let chapter = try await reopened.chapter(at: 0, in: id)
        for value in ["lr-emphasis", "lr-sideways", "lr-combine", "lr-character"] {
            XCTAssertTrue(chapter.html.contains(value), value)
        }
        for value in ["example.invalid", "onclick", "<style", "<script"] {
            XCTAssertFalse(chapter.html.contains(value), value)
        }
        let unstylizedChapter = chapter.html.replacingOccurrences(
            of: #" class="lr-(?:emphasis|sideways|combine|character)""#, with: "", options: .regularExpression
        )
        XCTAssertEqual(unstylizedChapter, oldChapter.html)
        let updatedResults = try await reopened.search("探索語", in: id)
        let updatedPosition = try await reopened.checkedPosition(for: imported.book)
        let bookmarks = try await reopened.bookmarks(id)
        let updatedSettings = try await reopened.settings()
        XCTAssertEqual(updatedResults.map(\.position), legacyResults.map(\.position))
        XCTAssertEqual(updatedPosition, saved)
        XCTAssertEqual(bookmarks, [saved])
        XCTAssertEqual(updatedSettings, settings)
    }

    func testSwitchingReaderInstancesRejectsOldWritesPerBook() async throws {
        let small = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        let large = try EPUB.open(EPUBTests.fixture("Japanese-Large"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReadingStore(directory: dir)
        try await store.saveBook(small)
        try await store.saveBook(large)
        let obsolete = try await store.openSession(small.id).owner
        let other = try await store.openSession(large.id).owner
        let current = try await store.openSession(small.id).owner
        let old = ReadingPosition(bookID: small.id, chapterID: "ch1", blockIndex: 1, charOffset: 0)
        let latest = ReadingPosition(bookID: small.id, chapterID: "ch1", blockIndex: 2, charOffset: 0)
        let independent = ReadingPosition(bookID: large.id, chapterID: "ch1", blockIndex: 3, charOffset: 0)
        try await store.save(latest, sequence: 10, owner: current)
        try await store.save(old, sequence: 9, owner: current)
        try await store.save(old, sequence: 12, owner: obsolete)
        try await store.save(independent, sequence: 1, owner: other)
        let actual = try await store.checkedPosition(for: small)
        let actualOther = try await store.checkedPosition(for: large)
        XCTAssertEqual(actual, latest)
        XCTAssertEqual(actualOther, independent)
    }
}
