import ActivityKit
import AppIntents
import Foundation
#if LOCKREADER_APP
import ReaderCore
#endif

// Keep these identities so the new app can dismiss activities created by older installs.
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
        await ReadingActivityCoordinator.retireLegacy()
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
    static func currentState(in store: ReadingStore) async -> SpikeActivity.ContentState {
        let lastRead = try? await store.lastReadBook()
        let book = lastRead.map {
            SpikeActivity.Book(id: $0.id, title: String($0.title.unicodeScalars.prefix(120)))
        }
        return SpikeActivity.ContentState(sample: SampleText.current(), book: book)
    }
}
#endif
