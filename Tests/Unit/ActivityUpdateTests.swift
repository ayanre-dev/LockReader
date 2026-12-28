import ReaderCore
import XCTest
@testable import LockReader

final class ActivityUpdateTests: XCTestCase {
    @MainActor
    func testQueuedUpdatesReadLatestAndDoNotOverlap() async {
        let queue = ActivityUpdateQueue()
        let (started, notifyStarted) = AsyncStream<Void>.makeStream()
        let (release, notifyRelease) = AsyncStream<Void>.makeStream()
        var saved = "Second page"
        var displayed = "First page"
        var sent: [String] = []
        @MainActor func submit() async {
            let latest = saved
            sent.append(latest)
            if sent.count == 1 {
                notifyStarted.yield(())
                var gate = release.makeAsyncIterator()
                _ = await gate.next()
            }
            displayed = latest
        }
        let first = Task { await queue.run { await submit() } }
        var signal = started.makeAsyncIterator()
        _ = await signal.next()
        saved = "First page"
        let second = Task { await queue.run { await submit() } }
        await Task.yield()
        XCTAssertEqual(sent, ["Second page"])
        notifyRelease.yield(())
        _ = await first.value
        _ = await second.value
        XCTAssertEqual(sent, ["Second page", "First page"])
        XCTAssertEqual(displayed, saved)
    }

    @MainActor
    func testActivityFollowsRestoredBookAndClearsItsTitleOnDeletion() async throws {
        let first = try EPUB.open(EPUBTests.fixture("Japanese-Small"))
        let second = try EPUB.open(EPUBTests.fixture("Reader-Review"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingStore(directory: directory)
        try await store.saveBook(first)
        try await store.saveBook(second)
        _ = try await store.openSession(first.id)
        let firstPage = try await store.lockPage()
        XCTAssertEqual(firstPage.position.bookID, first.id)

        _ = try await store.openSession(second.id)
        let reopened = ReadingStore(directory: directory)
        let restored = try await reopened.restoreSession()
        let page = try await reopened.lockPage()
        XCTAssertEqual(page.position.bookID, restored?.book.id)
        XCTAssertEqual(page.position.bookID, second.id)
        XCTAssertEqual(ReadingActivityRequest.content(page).title, second.title)

        try await reopened.delete(second.id)
        do {
            _ = try await reopened.lockPage(bookID: second.id)
            XCTFail("The deleted book still had an activity page.")
        } catch LockReadingError.noBook {}
    }
}
