import Foundation
import XCTest
@testable import ReaderCore

final class AozoraArtworkTests: XCTestCase {
    func testOfficialIllustrationMarkupScopesRequestsToTheWork() throws {
        let (work, book) = try illustratedWork()
        let artwork = try XCTUnwrap(book.aozoraArtwork)
        XCTAssertEqual(artwork.references.count, AozoraArtwork.imageLimit)
        let first = try XCTUnwrap(artwork.references.first)
        XCTAssertEqual(first.path, "cards/000125/files/fig1317_01.png")
        XCTAssertFalse(first.alt.isEmpty)
        XCTAssertTrue(book.chapters.indices.contains(first.chapter))
        XCTAssertLessThan(first.block, book.chapters[first.chapter].blockCount)
        XCTAssertFalse(book.chapters[first.chapter].html.contains("<img"))
        for url in [
            "https://example.org/cards/000125/files/fig1317_01.png",
            "https://www.aozora.gr.jp:444/cards/000125/files/fig1317_01.png",
            "https://www.aozora.gr.jp/cards/000126/files/fig1317_01.png",
            "../files/fig999_01.png", "../../../gaiji/fig1317_01.png", "fig1317_01.png?track=1",
            "data:image/png;base64,a", "fig1317_00.svg"
        ] {
            XCTAssertNil(work.illustrationPath(url), url)
        }
    }

    func testCachedWorkKeepsTextPositionAndBookmarksWhenImagesFailOrArrive() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, book) = try illustratedWork()
        let old = ReaderBook(id: book.id, title: book.title, chapters: book.chapters,
                             contents: nil, cover: nil, source: .aozora)
        let store = ReadingStore(directory: directory)
        try await store.saveBook(old)
        let reader = try await store.openSession(book.id)
        let opening = try await store.lockPage()
        let position = opening.position
        try await store.save(position, sequence: 1, owner: reader.owner)
        _ = try await store.toggleBookmark(position)
        let cover = try await store.lockImage(bookID: book.id, deadline: .distantFuture)

        let stagedPlan = try await store.aozoraArtworkPlan(bookID: book.id)
        let plan = try XCTUnwrap(stagedPlan)
        let png = try GeneratedBookCover.make(title: "図", author: nil)
        let source = AozoraDownload(defaultsSuite: UUID().uuidString)
        let requests = Requests()
        let batch = try await source.fetchArtwork(for: plan, loadText: { _ in book }, request: { url in
            let index = await requests.next()
            if index == 1 {
                return .init(status: 200, url: url, mimeType: "image/png", retryAfter: nil, data: png)
            }
            if index == 2 {
                return .init(status: 404, url: url, mimeType: nil, retryAfter: nil, data: Data())
            }
            throw URLError(.notConnectedToInternet)
        }, wait: { _ in })
        let count = await requests.count
        XCTAssertEqual(count, 3)
        XCTAssertEqual(batch.images.count, 1)
        let updated = try await store.installAozoraArtwork(batch, for: plan)
        XCTAssertTrue(updated)
        let fresh = ReadingStore(directory: directory)
        let saved = try await fresh.restoreSession()
        XCTAssertEqual(saved?.position, position)
        XCTAssertEqual(saved?.bookmarks, [position])
        XCTAssertEqual(saved?.book.chapters.map(\.id), book.chapters.map(\.id))
        XCTAssertEqual(saved?.book.chapters.map(\.blockCount), book.chapters.map(\.blockCount))
        let reference = try XCTUnwrap(batch.artwork.references.first)
        let rendered = try await fresh.chapter(at: reference.chapter, in: book.id)
        XCTAssertTrue(rendered.html.contains("data:image/png;base64,"))
        let missing = try XCTUnwrap(batch.artwork.references.dropFirst().first)
        XCTAssertNil(batch.images[missing.path])
        let illustration = try await fresh.lockImage(bookID: book.id, deadline: .distantFuture)
        XCTAssertEqual(illustration?.page.lines, opening.lines)
        XCTAssertNotEqual(illustration?.thumbnail, cover?.thumbnail)

        let bookFolder = directory.appendingPathComponent("Books/\(book.id)")
        let paths = try XCTUnwrap(FileManager.default.enumerator(at: bookFolder, includingPropertiesForKeys: nil))
        let raster = try XCTUnwrap(paths.compactMap { $0 as? URL }.first { $0.pathExtension == "image" })
        try FileManager.default.removeItem(at: raster)
        let textOnly = try await fresh.chapter(at: reference.chapter, in: book.id)
        XCTAssertEqual(textOnly.html, book.chapters[reference.chapter].html)
        let recovered = try await fresh.lockImage(bookID: book.id, deadline: .distantFuture)
        XCTAssertEqual(recovered?.thumbnail, cover?.thumbnail)
        do {
            _ = try await store.installAozoraArtwork(batch, for: plan)
            XCTFail("Obsolete art request replaced the current generation")
        } catch LockReadingError.bookChanged {}
        do {
            _ = try await store.installAozoraArtwork(batch, for: plan, deadline: .distantPast)
            XCTFail("Expired session accepted artwork")
        } catch LockReadingError.expired {}
    }

    private func illustratedWork() throws -> (AozoraWork, ReaderBook) {
        let work = try XCTUnwrap(AozoraWork.catalog.first { $0.path == "cards/000125/files/1317_23268.html" })
        let fixture = try EPUBTests.fixture("Aozora-1317", extension: "html")
        return (work, try work.parse(Data(contentsOf: fixture)))
    }

    private actor Requests {
        private(set) var count = 0
        func next() -> Int { count += 1; return count }
    }
}
