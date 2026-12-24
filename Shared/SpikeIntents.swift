import ActivityKit
import AppIntents
import Foundation

struct SpikeActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var sample: SampleText
    }
}

enum SpikeIntentError: LocalizedError {
    case appGroupUnavailable
    case widgetWriteFailed

    var errorDescription: String? {
        switch self {
        case .appGroupUnavailable: "The App Group is unavailable for this install."
        case .widgetWriteFailed: "Could not save the widget text."
        }
    }
}

struct ChangeWidgetText: AppIntent {
    static let title: LocalizedStringResource = "Change widget text"

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let store = WidgetStore.resolve() else { throw SpikeIntentError.appGroupUnavailable }
        do {
            try store.advance()
        } catch {
            throw SpikeIntentError.widgetWriteFailed
        }
        // WidgetKit reloads the timeline after the intent finishes.
        return .result()
    }
}

struct ChangeActivityText: LiveActivityIntent {
    static let title: LocalizedStringResource = "Change Live Activity text"

    @MainActor
    func perform() async throws -> some IntentResult {
        if let activity = Activity<SpikeActivity>.activities.first {
            let state = SpikeActivity.ContentState(sample: activity.content.state.sample.next)
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        return .result()
    }
}
