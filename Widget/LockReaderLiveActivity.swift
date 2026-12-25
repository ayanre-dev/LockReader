import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LockReaderLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingActivity.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                lines(context)
                controls(context)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(.black)
            .activityBackgroundTint(.white)
            .activitySystemActionForegroundColor(.black)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    lines(context).foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    controls(context).foregroundStyle(.white)
                }
            } compactLeading: {
                Image(systemName: "book").foregroundStyle(.white)
            } compactTrailing: {
                if finished(context) { Image(systemName: "checkmark").foregroundStyle(.white) }
            } minimal: {
                Image(systemName: "book").foregroundStyle(.white)
            }
        }
    }

    private func lines(_ context: ActivityViewContext<ReadingActivity>) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: context.state.title).font(.caption.weight(.semibold)).lineLimit(1)
            ForEach(Array(context.state.lines.enumerated()), id: \.offset) { row in
                Text(verbatim: row.element.isEmpty ? "\u{00a0}" : row.element)
                    .font(readingFont(context.state.font))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .accessibilityHidden(row.element.isEmpty)
            }
            if let message = finished(context) ? ReadingActivity.Status.finished.message : context.state.status.message {
                Text(message).font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func controls(_ context: ActivityViewContext<ReadingActivity>) -> some View {
        let session = context.attributes.sessionID
        let canTurn = !finished(context) && context.state.status.canTurn
        return HStack(spacing: 14) {
            Button(intent: MoveReadingIntent(sessionID: session, forward: false)) {
                Text("Previous").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(!canTurn || !context.state.hasPrevious)
            Button(intent: MoveReadingIntent(sessionID: session, forward: true)) {
                Text("Next").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(!canTurn || !context.state.hasNext)
            Spacer()
            Button(intent: EndReadingIntent(sessionID: session)) {
                Text("End").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    private func finished(_ context: ActivityViewContext<ReadingActivity>) -> Bool {
        context.isStale || context.state.status == .finished
    }

    private func readingFont(_ choice: String) -> Font {
        switch choice {
        case "Gothic": .custom("HiraginoSans-W3", fixedSize: 16)
        case "Rounded": .custom("HiraMaruProN-W4", fixedSize: 16)
        default: .custom("HiraMinProN-W3", fixedSize: 16)
        }
    }
}
