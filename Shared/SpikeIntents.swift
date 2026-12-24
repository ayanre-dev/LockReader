import ActivityKit
import AppIntents
import Foundation
import WidgetKit

struct SpikeActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var sample: SampleText
    }
}

enum SpikeIntentError: LocalizedError {
    case widgetWriteFailed

    var errorDescription: String? { "Could not sync the widget text." }
}

struct ChangeSampleText: LiveActivityIntent {
    static let title: LocalizedStringResource = "Change sample text"

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SampleSync.change()
        return .result()
    }
}

// Both intent buttons execute in the app process, including from the Lock Screen.
@MainActor
enum SampleSync {
    static let defaultsKey = "app-sample"

    static var current: SampleText {
        let saved = UserDefaults.standard.string(forKey: defaultsKey)
        return saved.flatMap(SampleText.init(rawValue:)) ?? .first
    }

    static func change() async throws {
        try await publish(current.next)
    }

    static func refresh() async throws {
        try await publish(current)
    }

    private static func publish(_ sample: SampleText) async throws {
        let widgetChanged: Bool
        do {
            widgetChanged = try WidgetStore.resolve()?.publish(sample) ?? false
        } catch {
            throw SpikeIntentError.widgetWriteFailed
        }
        if current != sample {
            UserDefaults.standard.set(sample.rawValue, forKey: defaultsKey)
        }
        if widgetChanged {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
        }

        for activity in Activity<SpikeActivity>.activities {
            var target = current
            while activity.content.state.sample != target {
                let content = ActivityContent(
                    state: SpikeActivity.ContentState(sample: target), staleDate: nil
                )
                await activity.update(content)

                // A newer press can arrive while ActivityKit applies the update.
                let latest = current
                if latest == target { break }
                target = latest
            }
        }
    }
}
