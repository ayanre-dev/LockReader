import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LockReaderLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingActivity.self) { context in
            let content = presentation(context)
            content
                .activityBackgroundTint(content.theme.paper)
                .activitySystemActionForegroundColor(content.theme.ink)
        } dynamicIsland: { context in
            let content = presentation(context)
            let compactInk: Color = content.theme == .sepia ? content.theme.paper : .white
            return DynamicIsland {
                DynamicIslandExpandedRegion(.center) { content.islandLines }
                DynamicIslandExpandedRegion(.bottom) { content.islandControls }
            } compactLeading: {
                Image(systemName: "book").foregroundStyle(compactInk)
            } compactTrailing: {
                if content.isFinished { Image(systemName: "checkmark").foregroundStyle(compactInk) }
            } minimal: {
                Image(systemName: "book").foregroundStyle(compactInk)
            }
        }
    }

    private func presentation(_ context: ActivityViewContext<ReadingActivity>) -> ReadingActivityPresentation {
        ReadingActivityPresentation(context: .init(
            attributes: context.attributes, state: context.state, isStale: context.isStale
        ))
    }
}
