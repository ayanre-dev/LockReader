import Foundation
import XCTest
@testable import ReaderCore
@testable import LockReader

final class AozoraTests: XCTestCase {
    private func railway() throws -> AozoraWork {
        try XCTUnwrap(AozoraWork.catalog.first { $0.title == "銀河鉄道の夜" })
    }

    func testBundledCatalogCoversThousandsOfWorksAndKeepsOriginalIDs() throws {
        let catalog = AozoraWork.catalog
        XCTAssertGreaterThan(catalog.count, 2_000)
        XCTAssertGreaterThan(Set(catalog.map(\.author)).count, 100)
        let paths = [
            "走れメロス": "cards/000035/files/1567_14913.html",
            "こころ": "cards/000148/files/773_14560.html",
            "坊っちゃん": "cards/000148/files/752_14964.html",
            "銀河鉄道の夜": "cards/000081/files/456_15050.html"
        ]
        for (title, path) in paths {
            let work = try XCTUnwrap(catalog.first { $0.title == title })
            XCTAssertEqual(work.path, path)
        }
        let bundledPaths = Set(catalog.map(\.path))
        XCTAssertEqual(bundledPaths.count, catalog.count)
        XCTAssertFalse(bundledPaths.contains("cards/000325/files/2195_25512.html"))
        XCTAssertFalse(bundledPaths.contains("cards/000317/files/47439_32599.html"))
        XCTAssertTrue(catalog.contains { $0.title == "羅生門" })
        XCTAssertTrue(catalog.contains { $0.title == "山月記" })
    }

    private func workData(_ work: AozoraWork) throws -> Data {
        let text = String(repeating: "日本語の読書。", count: 60)
        return try XCTUnwrap("""
        <html><body><h1 class="title">\(work.title)</h1>
        <div class="main_text">\(text)<br/><ruby><rb>漢字</rb><rt>かんじ</rt></ruby>
        <span class="sesame_dot">強調</span><img class="gaiji" src="../../../gaiji/a.png" alt="U+2000B" />
        <img class="gaiji" src="../../../gaiji/b.png" alt="※（外字の説明）" /><script>bad()</script></div>
        <div class="bibliographical_information">青空文庫<br/>入力：\(work.author)</div></body></html>
        """.data(using: .shiftJIS))
    }

    func testOfficialShiftJISRubyCreditsAndGaijiFallback() throws {
        let work = try railway()
        let data = try Data(contentsOf: EPUBTests.fixture("Aozora-456", extension: "html"))
        let book = try work.parse(data)
        XCTAssertEqual(book.title, work.title)
        XCTAssertEqual(book.source, .aozora)
        XCTAssertTrue(book.chapters.contains { $0.html.contains("<rt>") })
        let credits = try XCTUnwrap(book.chapters.last)
        XCTAssertTrue(credits.html.contains("青空文庫"))
        XCTAssertTrue(credits.html.contains("校正"))
        XCTAssertTrue(credits.html.contains("456_15050.html"))

        let sample = try work.parse(workData(work))
        let first = try XCTUnwrap(sample.chapters.first)
        XCTAssertTrue(first.html.contains("lr-emphasis"))
        XCTAssertTrue(first.html.contains("𠀋"))
        XCTAssertTrue(first.html.contains("外字の説明"))
        XCTAssertFalse(first.html.contains("<img"))
        XCTAssertFalse(first.html.contains("bad()"))
    }

    func testColdStoreShuffleSaveTurnAndRejectStaleDownload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        let firstPlan = try await store.aozoraPlan()
        let plan = try XCTUnwrap(firstPlan)
        try await store.stageAozora(plan.work.parse(workData(plan.work)), for: plan)
        let first = try await store.shuffleAozora(expected: nil)
        let nextPlan = try await store.aozoraPlan()
        let next = try XCTUnwrap(nextPlan)
        try await store.stageAozora(next.work.parse(workData(next.work)), for: next)

        let cold = ReadingStore(directory: directory)
        let hidden = try await cold.library()
        XCTAssertTrue(hidden.isEmpty)
        let deadline = Date().addingTimeInterval(60)
        let saved = try await cold.saveAozora(bookID: first.position.bookID, deadline: deadline)
        XCTAssertTrue(saved)
        let second = try await cold.shuffleAozora(expected: first.position.bookID, deadline: deadline)
        XCTAssertEqual(second.position.bookID, next.work.id)
        let advanced = try await cold.moveOnLockScreen(.next, bookID: next.work.id, deadline: deadline)
        let reopened = ReadingStore(directory: directory)
        let resumed = try await reopened.restoreSession()
        let shelf = try await reopened.library()
        XCTAssertEqual(resumed?.position, advanced.position)
        XCTAssertEqual(shelf.map(\.id), [first.position.bookID])
        XCTAssertNotNil(shelf.first?.coverURL)

        do {
            _ = try await cold.shuffleAozora(expected: first.position.bookID, deadline: deadline)
            XCTFail("An obsolete book accepted a shuffle")
        } catch LockReadingError.bookChanged {}
        do {
            _ = try await cold.saveAozora(bookID: next.work.id, deadline: .distantPast)
            XCTFail("An expired session saved a pick")
        } catch LockReadingError.expired {}

        let oldReader = try await store.openSession(first.position.bookID)
        _ = try await store.shuffleAozora(expected: first.position.bookID)
        do {
            try await store.stageAozora(next.work.parse(workData(next.work)), for: next)
            XCTFail("An old download was installed")
        } catch LockReadingError.bookChanged {}
        let oldWrite = try await store.save(first.position, sequence: .max, owner: oldReader.owner)
        XCTAssertFalse(oldWrite)

        let offline = ReadingStore(directory: directory)
        let fallback = try await offline.shuffleAozora(expected: next.work.id, deadline: deadline)
        XCTAssertEqual(fallback.position.bookID, first.position.bookID)
    }

    @MainActor
    func testLockShuffleSubmitsPageBeforeSchedulingPrefetch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReadingStore(directory: root)
        let initial = try await store.aozoraPlan()
        let first = try XCTUnwrap(initial)
        try await store.stageAozora(first.work.parse(workData(first.work)), for: first)
        _ = try await store.openSession(first.work.id)
        let next = try await store.aozoraPlan()
        let second = try XCTUnwrap(next)
        try await store.stageAozora(second.work.parse(workData(second.work)), for: second)

        let request = ReadingActivityRequest(attributes: .init(
            sessionID: "shuffle", bookID: first.work.id, deadline: .distantFuture
        ))
        var events: [String] = []
        try await request.shuffle(store: store) { page in
            XCTAssertEqual(page.position.bookID, second.work.id)
            events.append("page")
        } prefetch: { id in
            XCTAssertEqual(id, second.work.id)
            events.append("prefetch")
        }
        XCTAssertEqual(events, ["page", "prefetch"])
        do {
            _ = try await store.aozoraPlan(expectedBookID: first.work.id)
            XCTFail("Prefetched for the old book")
        } catch LockReadingError.bookChanged {}
        let late = try await store.aozoraPlan(expectedBookID: second.work.id)
        let plan = try XCTUnwrap(late)
        do {
            try await store.stageAozora(plan.work.parse(workData(plan.work)), for: plan, deadline: .distantPast)
            XCTFail("An expired session staged a pick")
        } catch LockReadingError.expired {}
    }

    @MainActor
    func testLockShuffleKeepsEPUBAndPastedBooksSelectedEvenWithAPick() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReadingStore(directory: root)
        let plan = try await store.aozoraPlan()
        let work = try XCTUnwrap(plan)
        try await store.stageAozora(work.work.parse(workData(work.work)), for: work)
        let epub = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        try await store.saveBook(epub)
        let pasted = try await store.addPastedChapter(title: "?", text: "??????", to: nil)
        for id in [epub.id, pasted.book.id] {
            _ = try await store.openSession(id)
            let initial = try await store.lockPage()
            let state = await ReadingActivityRequest.withAozora(
                ReadingActivityRequest.content(initial), bookID: id, store: store
            )
            XCTAssertEqual(state.canShuffle, false)
            let request = ReadingActivityRequest(attributes: .init(
                sessionID: "shuffle", bookID: id, deadline: .distantFuture
            ))
            do {
                try await request.shuffle(store: store) { _ in XCTFail("Page changed") } prefetch: { _ in
                    XCTFail("Scheduled a fetch")
                }
                XCTFail("Shuffle succeeded outside Aozora")
            } catch AozoraError.shuffleRequiresAozora {}
            let unchanged = try await store.lockPage()
            XCTAssertEqual(unchanged.position, initial.position)
            XCTAssertEqual(unchanged.lines, initial.lines)
        }
    }

    @MainActor
    func testReaderSaveAndShuffleKeepTheOldPosition() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        let candidate = try await store.aozoraPlan()
        let first = try XCTUnwrap(candidate)
        let book = try first.work.parse(workData(first.work))
        try await store.stageAozora(book, for: first)
        _ = try await store.openSession(book.id)
        let chapter = try XCTUnwrap(book.chapters.first)
        let position = ReadingPosition(bookID: book.id, chapterID: chapter.id, blockIndex: 0, charOffset: 3)
        try await store.save(position, sequence: 1)
        let alternate = try await store.aozoraPlan()
        let second = try XCTUnwrap(alternate)
        try await store.stageAozora(second.work.parse(workData(second.work)), for: second)

        let reader = ReaderController(directory: directory)
        let restored = await reader.restore()
        XCTAssertTrue(restored)
        XCTAssertFalse(reader.isCurrentAozoraSaved)
        async let firstSave: Void = reader.saveAozora()
        async let secondSave: Void = reader.saveAozora()
        _ = await (firstSave, secondSave)
        XCTAssertTrue(reader.isCurrentAozoraSaved)
        let shuffled = await reader.shuffleAozora()
        XCTAssertTrue(shuffled)
        XCTAssertEqual(reader.book?.id, second.work.id)
        XCTAssertFalse(reader.isCurrentAozoraSaved)
        let saved = await store.loadPosition(for: book)
        XCTAssertEqual(saved, position)
    }

    func testBadResponsesAndRetryAfterWithoutLiveNetwork() async throws {
        let work = try railway()
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let download = AozoraDownload(defaultsSuite: UUID().uuidString)
        let attempts = Requests()
        let data = try workData(work)
        let imported = try await download.fetch(work, request: { url in
            let attempt = await attempts.next()
            if attempt == 1 { throw URLError(.timedOut) }
            return .init(status: attempt == 2 ? 503 : 200, url: url, mimeType: "text/html",
                         retryAfter: nil, data: data)
        }, sleep: { _ in }, now: { clock })
        XCTAssertEqual(imported.title, work.title)
        let count = await attempts.count
        XCTAssertEqual(count, 3)

        let cases: [(Int, String, Bool, AozoraError)] = [
            (200, "text/html", false, .invalid),
            (200, "text/plain", true, .invalid),
            (200, "text/html", true, .invalid),
            (404, "text/html", true, .unavailable),
            (403, "text/html", true, .blocked),
            (429, "text/html", true, .blocked)
        ]
        for (status, type, sameHost, expected) in cases {
            let suite = UUID().uuidString
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let source = AozoraDownload(defaultsSuite: suite)
            let counter = Requests()
            do {
                _ = try await source.fetch(work, request: { url in
                    _ = await counter.next()
                    return .init(status: status, url: sameHost ? url : URL(string: "https://example.org"),
                                 mimeType: type, retryAfter: "120", data: Data("<html>Sign in</html>".utf8))
                }, sleep: { _ in }, now: { clock })
                XCTFail("Accepted invalid response \(status)")
            } catch let error as AozoraError { XCTAssertEqual(error, expected) }
            if expected == .blocked {
                let cold = AozoraDownload(defaultsSuite: suite)
                do {
                    _ = try await cold.fetch(work, request: { _ in
                        _ = await counter.next()
                        throw URLError(.notConnectedToInternet)
                    }, sleep: { _ in }, now: { clock.addingTimeInterval(119) })
                    XCTFail("Retry-After was ignored")
                } catch AozoraError.blocked {}
            }
            let requestCount = await counter.count
            XCTAssertEqual(requestCount, 1)
        }

        do {
            _ = try await download.fetch(work, request: { _ in throw URLError(.notConnectedToInternet) },
                                         sleep: { _ in }, now: { clock })
            XCTFail("Offline request unexpectedly succeeded")
        } catch AozoraError.offline {}
    }

    private actor Requests {
        private(set) var count = 0
        func next() -> Int { count += 1; return count }
    }
}
