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

// The app and the Live Activity intent both run this code in the app process.
@MainActor
enum SampleSync {
    static func change() async {
        SampleText.advance()
        await refreshActivity()
    }

    static func refreshActivity() async {
        for activity in Activity<SpikeActivity>.activities {
            var target = SampleText.current()
            while activity.content.state.sample != target {
                let content = ActivityContent(
                    state: SpikeActivity.ContentState(sample: target), staleDate: nil
                )
                await activity.update(content)

                // A newer press can arrive while ActivityKit applies the update.
                let latest = SampleText.current()
                if latest == target { break }
                target = latest
            }
        }
    }
}
