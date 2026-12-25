import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SpikeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SpikeActivity.self) { context in
            HStack {
                VStack(alignment: .leading) {
                    if let book = context.state.book {
                        Text(book.title).font(.headline).lineLimit(1)
                    }
                    Text(context.state.sample.rawValue)
                }
                Spacer()
                Button("Change text", intent: ChangeSampleText())
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    VStack {
                        if let book = context.state.book { Text(book.title).lineLimit(1) }
                        Text(context.state.sample.rawValue)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Button("Change text", intent: ChangeSampleText())
                }
            } compactLeading: {
                Image(systemName: "book")
            } compactTrailing: {
                Text(context.state.sample == .first ? "A" : "B")
            } minimal: {
                Image(systemName: "book")
            }
        }
    }
}
