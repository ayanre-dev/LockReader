import ActivityKit
import AppIntents
import Foundation

struct SpikeActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var sample: SampleText
    }
}

struct ChangeSampleText: LiveActivityIntent {
    static let title: LocalizedStringResource = "Change sample text"

    @MainActor
    func perform() async throws -> some IntentResult {
        await SampleSync.change()
        return .result()
    }
}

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
    var sample: () -> SampleText
    var update: (SampleText) async -> Void
    var dismiss: () async -> Void

    var isRunning: Bool { state() == .active || state() == .stale }

    static func reconcile(_ targets: [Self], latest: () -> SampleText) async -> Bool {
        for target in targets {
            if target.state() == .ended {
                await target.dismiss()
            } else if target.isRunning {
                let sample = latest()
                if target.sample() != sample {
                    await target.update(sample)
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

    static func refreshActivity() async {
        await queue.run { _ = await reconcile() }
    }

    static func startActivity() async -> String {
        await queue.run {
            if await reconcile() { return "Live Activity is running." }
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                return "Live Activities are disabled."
            }
            do {
                _ = try Activity.request(
                    attributes: SpikeActivity(), content: content(SampleText.current()), pushType: nil
                )
                return "Live Activity is running."
            } catch {
                return "Could not start the Live Activity."
            }
        }
    }

    private static func content(_ sample: SampleText) -> ActivityContent<SpikeActivity.ContentState> {
        ActivityContent(state: SpikeActivity.ContentState(sample: sample), staleDate: nil)
    }

    private static func reconcile() async -> Bool {
        let targets = Activity<SpikeActivity>.activities.map { activity in
            SampleActivityTarget(
                state: { activity.activityState },
                sample: { activity.content.state.sample },
                update: { await activity.update(content($0)) },
                dismiss: { await activity.end(nil, dismissalPolicy: .immediate) }
            )
        }
        return await SampleActivityTarget.reconcile(targets, latest: { SampleText.current() })
    }
}
