import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LockReaderWidgets: WidgetBundle {
    var body: some Widget {
        LockScreenWidget()
        SpikeLiveActivity()
    }
}

private struct WidgetEntry: TimelineEntry {
    var date = Date()
    var sample: SampleText?
    var status = ""
}

private struct SpikeTimeline: TimelineProvider {
    func placeholder(in context: Context) -> WidgetEntry { WidgetEntry(sample: .first) }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        completion(Timeline(entries: [entry(confirmRead: !context.isPreview)], policy: .never))
    }

    private func entry(confirmRead: Bool = false) -> WidgetEntry {
        guard let store = WidgetStore.resolve() else {
            return WidgetEntry(status: "Widget unavailable")
        }
        do {
            let sample = try store.read()
            if sample != nil, confirmRead { try? store.confirmWidgetRead() }
            return WidgetEntry(sample: sample ?? .first)
        } catch {
            return WidgetEntry(status: "Could not read text")
        }
    }
}

private struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.kind, provider: SpikeTimeline()) { entry in
            VStack(alignment: .leading, spacing: 2) {
                if let sample = entry.sample {
                    Text(sample.rawValue).font(.caption)
                    Button("Change text", intent: ChangeSampleText()).font(.caption)
                } else {
                    Text(entry.status).font(.caption)
                }
            }
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("LockReader Test")
        .description("Change sample text on the Lock Screen.")
        .supportedFamilies([.accessoryRectangular])
    }
}

private struct SpikeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SpikeActivity.self) { context in
            HStack {
                Text(context.state.sample.rawValue)
                Spacer()
                Button("Change text", intent: ChangeSampleText())
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.sample.rawValue)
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
