import ActivityKit
import ReaderCore
import XCTest
@testable import LockReader

final class ActivityUpdateTests: XCTestCase {
    @MainActor
    func testQueuedUpdatesReadLatestAndDoNotOverlap() async {
        let queue = ActivityUpdateQueue()
        let (started, notifyStarted) = AsyncStream<Void>.makeStream()
        let (release, notifyRelease) = AsyncStream<Void>.makeStream()
        var saved = SampleText.second
        var displayed = SampleText.first
        var sent: [SampleText] = []
        let target = SampleActivityTarget(
            state: { .active },
            content: { .init(sample: displayed) },
            update: { content in
                let sample = content.sample
                sent.append(sample)
                if sent.count == 1 {
                    notifyStarted.yield(())
                    var gate = release.makeAsyncIterator()
                    _ = await gate.next()
                }
                displayed = sample
            },
            dismiss: {}
        )
        let first = Task { await queue.run { await SampleActivityTarget.reconcile([target]) { .init(sample: saved) } } }
        var signal = started.makeAsyncIterator()
        _ = await signal.next()
        saved = .first
        let second = Task { await queue.run { await SampleActivityTarget.reconcile([target]) { .init(sample: saved) } } }
        await Task.yield()
        XCTAssertEqual(sent, [.second])
        notifyRelease.yield(())
        _ = await first.value
        _ = await second.value
        XCTAssertEqual(sent, [.second, .first])
        XCTAssertEqual(displayed, saved)
    }

    @MainActor
    func testOnlyActiveAndStaleRunAndEndedIsDismissed() async {
        var updated: [ActivityState] = []
        var dismissed: [ActivityState] = []
        func target(_ state: ActivityState) -> SampleActivityTarget {
            SampleActivityTarget(
                state: { state },
                content: { .init(sample: .first) },
                update: { _ in updated.append(state) },
                dismiss: { dismissed.append(state) }
            )
        }
        let running = await SampleActivityTarget.reconcile(
            [target(.ended), target(.dismissed), target(.active), target(.stale)]
        ) { .init(sample: .second) }
        XCTAssertTrue(running)
        XCTAssertEqual(updated, [.active, .stale])
        XCTAssertEqual(dismissed, [.ended])

        let finished = await SampleActivityTarget.reconcile([target(.ended), target(.dismissed)]) { .init(sample: .first) }
        XCTAssertFalse(finished)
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
        var displayed = await SampleSync.currentState(in: store)
        let originalSample = displayed.sample
        XCTAssertEqual(displayed.book?.id, first.id)

        let target = SampleActivityTarget(
            state: { .active },
            content: { displayed },
            update: { displayed = $0 },
            dismiss: {}
        )
        _ = try await store.openSession(second.id)
        let reopened = ReadingStore(directory: directory)
        let restored = try await reopened.restoreSession()
        _ = await SampleActivityTarget.reconcile([target]) { await SampleSync.currentState(in: reopened) }
        XCTAssertEqual(displayed.book?.id, restored?.book.id)
        XCTAssertEqual(displayed.book?.id, second.id)
        XCTAssertEqual(displayed.sample, originalSample)

        try await reopened.delete(second.id)
        _ = await SampleActivityTarget.reconcile([target]) { await SampleSync.currentState(in: reopened) }
        XCTAssertNil(displayed.book)
        XCTAssertEqual(displayed.sample, originalSample)
    }
}
