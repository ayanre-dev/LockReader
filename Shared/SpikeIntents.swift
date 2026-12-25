import ActivityKit
import AppIntents
import Foundation
#if LOCKREADER_APP
import ReaderCore
#endif

struct SpikeActivity: ActivityAttributes {
    struct Book: Codable, Hashable, Sendable {
        let id: String
        let title: String
    }

    struct ContentState: Codable, Hashable, Sendable {
        var sample: SampleText
        var book: Book? = nil
    }
}

struct ChangeSampleText: LiveActivityIntent {
    static let title: LocalizedStringResource = "Change sample text"

    @MainActor
    func perform() async throws -> some IntentResult {
        #if LOCKREADER_APP
        await SampleSync.change()
        #endif
        return .result()
    }
}

#if LOCKREADER_APP
@MainActor
final class ActivityUpdateQueue {
    private var tail: Task<Void, Never>?

    func run<Result: Sendable>(_ operation: @escaping @MainActor () async -> Result) async -> Result {
        let previous = tail
        let next = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        tail = Task { @MainActor in _ = await next.value }
        return await next.value
    }
}

@MainActor
struct SampleActivityTarget {
    var state: () -> ActivityState
    var content: () -> SpikeActivity.ContentState
    var update: (SpikeActivity.ContentState) async -> Void
    var dismiss: () async -> Void

    var isRunning: Bool { state() == .active || state() == .stale }

    static func reconcile(
        _ targets: [Self], latest: @MainActor () async -> SpikeActivity.ContentState
    ) async -> Bool {
        for target in targets {
            if target.state() == .ended {
                await target.dismiss()
            } else if target.isRunning {
                let content = await latest()
                if target.state() == .ended {
                    await target.dismiss()
                } else if target.isRunning, target.content() != content {
                    await target.update(content)
                }
            }
        }
        return targets.contains { $0.isRunning }
    }
}

@MainActor
enum SampleSync {
    private static let queue = ActivityUpdateQueue()

    static func change() async {
        SampleText.advance()
        await refreshActivity()
    }

    static func refreshActivity(store: ReadingStore = .shared) async {
        await queue.run { _ = await reconcile(store: store) }
    }

    static func startActivity() async -> String {
        await queue.run {
            if await reconcile(store: .shared) { return "Live Activity is running." }
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                return "Live Activities are disabled."
            }
            do {
                _ = try Activity.request(
                    attributes: SpikeActivity(), content: content(await currentState(in: .shared)), pushType: nil
                )
                return "Live Activity is running."
            } catch {
                return "Could not start the Live Activity."
            }
        }
    }

    static func currentState(in store: ReadingStore) async -> SpikeActivity.ContentState {
        let lastRead = try? await store.lastReadBook()
        let book = lastRead.map {
            SpikeActivity.Book(id: $0.id, title: String($0.title.unicodeScalars.prefix(120)))
        }
        return SpikeActivity.ContentState(sample: SampleText.current(), book: book)
    }

    private static func content(_ state: SpikeActivity.ContentState) -> ActivityContent<SpikeActivity.ContentState> {
        ActivityContent(state: state, staleDate: nil)
    }

    private static func reconcile(store: ReadingStore) async -> Bool {
        let targets = Activity<SpikeActivity>.activities.map { activity in
            SampleActivityTarget(
                state: { activity.activityState },
                content: { activity.content.state },
                update: { await activity.update(content($0)) },
                dismiss: { await activity.end(nil, dismissalPolicy: .immediate) }
            )
        }
        return await SampleActivityTarget.reconcile(targets) { await currentState(in: store) }
    }
}
#endif
