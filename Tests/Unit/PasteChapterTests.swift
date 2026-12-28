import Foundation
import ImageIO
import ReaderCore
import XCTest

final class PasteChapterTests: XCTestCase {
    func testPasteAppendAndRelaunchUseTheSharedPositionAndSanitizer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        let first = try await store.addPastedChapter(title: " 一章 ", text: "日本語 <script> &", to: nil)
        XCTAssertEqual(first.book.title, "一章")
        XCTAssertEqual(first.book.source, .pasted)
        let contents = try await store.chapter(at: 0, in: first.book.id)
        XCTAssertTrue(contents.html.contains("&lt;script&gt; &amp;"))
        XCTAssertFalse(contents.html.contains("<script>"))
        let position = ReadingPosition(bookID: first.book.id, chapterID: contents.id, blockIndex: 0, charOffset: 1)
        let saved = try await store.save(position, sequence: 1, owner: first.owner)
        XCTAssertTrue(saved)
        let bookmarks = try await store.toggleBookmark(position)
        XCTAssertEqual(bookmarks, [position])

        let appended = try await store.addPastedChapter(title: "二章", text: "次の物語。\r\n二段落目。",
                                                        to: first.book.id, owner: first.owner)
        XCTAssertEqual(appended.book.id, first.book.id)
        XCTAssertEqual(appended.position, position)
        XCTAssertEqual(appended.book.chapters.map(\.id).first, contents.id)
        XCTAssertEqual(appended.book.chapterLinks.map(\.title), ["一章", "二章"])
        let cold = ReadingStore(directory: directory)
        let page = try await cold.lockPage()
        XCTAssertEqual(page.position, position)
        XCTAssertTrue(page.hasNext)
        let next = try await cold.moveOnLockScreen(.next, bookID: first.book.id, deadline: .distantFuture)
        let relaunched = ReadingStore(directory: directory)
        let restored = try await relaunched.restoreSession()
        XCTAssertEqual(restored?.position, next.position)
        XCTAssertEqual(restored?.book.chapters.count, 2)
        XCTAssertEqual(restored?.bookmarks, [position])
        XCTAssertTrue(next.lines.joined().contains("次の物語"))
    }

    func testExistingPastedBookGetsFittedCoverAndLockScreenFallback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReadingStore(directory: root)
        let session = try await store.addPastedChapter(title: String(repeating: "?", count: 80), text: "???", to: nil)
        let coverFile = root.appendingPathComponent("Books/\(session.book.id)/generated-cover-v1.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: coverFile.path))

        let cold = ReadingStore(directory: root)
        let shelf = try await cold.library()
        let cover = try XCTUnwrap(shelf.first?.coverURL)
        XCTAssertEqual(cover, coverFile)
        let coverSource = try XCTUnwrap(CGImageSourceCreateWithURL(cover as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(coverSource, 0, nil))
        XCTAssertEqual(image.width, 360)
        XCTAssertEqual(image.height, 516)
        let page = try await cold.lockPage()
        XCTAssertEqual(page.hasImage, true)
        let fallback = try await cold.lockImage(bookID: session.book.id, deadline: .distantFuture)
        let illustration = try XCTUnwrap(fallback)
        XCTAssertEqual(illustration.page.position, page.position)
        XCTAssertEqual(illustration.page.lines, page.lines)
        let thumbnail = try XCTUnwrap(CGImageSourceCreateWithData(illustration.thumbnail as CFData, nil))
        let lockImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(thumbnail, 0, nil))
        XCTAssertLessThanOrEqual(lockImage.height, 384)
    }

    func testPasteLimitsAndObsoleteOwnerLeaveExistingBookIntact() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        let first = try await store.addPastedChapter(title: "本", text: "読書。", to: nil)
        let bad: [(String, String, PasteChapterError)] = [
            (" ", "有", .title),
            (String(repeating: "本", count: 81), "有", .title),
            ("空", " \n\t", .empty),
            ("大", String(repeating: "本", count: PasteChapter.maximumBytes / 3 + 1), .tooLarge),
            ("字", "日本語\u{0000}", .invalidText)
        ]
        for (title, text, expected) in bad {
            do {
                _ = try await store.addPastedChapter(title: title, text: text, to: first.book.id, owner: first.owner)
                XCTFail("Invalid paste succeeded")
            } catch let error as PasteChapterError { XCTAssertEqual(error, expected) }
        }
        var current = try await store.openSession(first.book.id)
        do {
            _ = try await store.addPastedChapter(title: "古い", text: "本文", to: first.book.id, owner: first.owner)
            XCTFail("Obsolete owner appended to book")
        } catch PasteChapterError.changedBook {}

        for index in 1..<PasteChapter.maximumChapters {
            current = try await store.addPastedChapter(title: "章\(index)", text: "本文",
                                                       to: current.book.id, owner: current.owner)
        }
        do {
            _ = try await store.addPastedChapter(title: "最後", text: "本文", to: current.book.id, owner: current.owner)
            XCTFail("Exceeded chapter limit")
        } catch PasteChapterError.tooManyChapters {}
        let cold = ReadingStore(directory: directory)
        let restored = try await cold.restoreSession()
        XCTAssertEqual(restored?.book.chapters.count, PasteChapter.maximumChapters)
        let chapter = try await cold.chapter(at: 0, in: first.book.id)
        XCTAssertTrue(chapter.html.contains("読書。"))
    }
}
