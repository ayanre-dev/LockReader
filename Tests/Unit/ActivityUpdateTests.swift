import ActivityKit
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
            sample: { displayed },
            update: { sample in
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
        let first = Task { await queue.run { await SampleActivityTarget.reconcile([target]) { saved } } }
        var signal = started.makeAsyncIterator()
        _ = await signal.next()
        saved = .first
        let second = Task { await queue.run { await SampleActivityTarget.reconcile([target]) { saved } } }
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
                sample: { .first },
                update: { _ in updated.append(state) },
                dismiss: { dismissed.append(state) }
            )
        }
        let running = await SampleActivityTarget.reconcile(
            [target(.ended), target(.dismissed), target(.active), target(.stale)]
        ) { .second }
        XCTAssertTrue(running)
        XCTAssertEqual(updated, [.active, .stale])
        XCTAssertEqual(dismissed, [.ended])

        let finished = await SampleActivityTarget.reconcile([target(.ended), target(.dismissed)]) { .first }
        XCTAssertFalse(finished)
    }
}
