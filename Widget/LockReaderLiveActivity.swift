import ActivityKit
import Foundation
import ImageIO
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
        let illustration = context.state.imageID.flatMap(loadIllustration)
        let message = finished(context) ? ReadingActivity.Status.finished.message
            : context.state.imageID != nil && illustration == nil ? ReadingActivity.Status.imageShowFailed.message
            : context.state.status.message
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(verbatim: context.state.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                if let challenge = context.state.appGroupChallenge {
                    Spacer(minLength: 0)
                    Text(AppGroupProbe(surface: .activity).check(challenge).message)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(height: 15)
            if let illustration {
                Image(decorative: illustration, scale: 2, orientation: .up)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 62)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Book illustration")
            } else {
                ForEach(Array(context.state.lines.enumerated()), id: \.offset) { row in
                    Text(verbatim: row.element.isEmpty ? "\u{00a0}" : row.element)
                        .font(readingFont(context.state.font))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .frame(height: 20)
                        .accessibilityHidden(row.element.isEmpty)
                }
            }
            if let message {
                Text(message)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(height: 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func controls(_ context: ActivityViewContext<ReadingActivity>) -> some View {
        let session = context.attributes.sessionID
        let expired = finished(context)
        let canTurn = context.state.status.canTurn
        let deadline = context.attributes.deadline
        let showingImage = context.state.imageID != nil
        let noImage = context.state.imagePresentationVersion != nil && context.state.hasImage == false
        return HStack(spacing: 6) {
            Button(intent: MoveReadingIntent(sessionID: session, forward: false)) {
                Text("Previous").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(!expired && (!canTurn || !context.state.hasPrevious))
            Button(intent: MoveReadingIntent(sessionID: session, forward: true)) {
                Text("Next").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(!expired && (!canTurn || !context.state.hasNext))
            Button(intent: ToggleReadingImageIntent(sessionID: session)) {
                Image(systemName: showingImage ? "text.alignleft" : "photo")
                    .opacity(noImage ? 0.35 : 1)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(showingImage ? "Show text" : "Show image")
            .accessibilityHint(noImage ? "No image in this book" : "")
            Spacer(minLength: 0)
            Text(timerInterval: min(Date(), deadline)...deadline, pauseTime: deadline, countsDown: true)
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
                .frame(width: 62, alignment: .trailing)
            Button(intent: EndReadingIntent(sessionID: session)) {
                Text("End").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
        }
        .font(.system(size: 14, weight: .medium))
        .buttonStyle(.plain)
    }

    private func loadIllustration(_ id: UUID) -> CGImage? {
        let cache = ReadingImageCache(probe: AppGroupProbe(surface: .activity))
        guard let data = cache.read(id),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...240).contains(width), (1...124).contains(height) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func finished(_ context: ActivityViewContext<ReadingActivity>) -> Bool {
        context.isStale || Date() >= context.attributes.deadline || context.state.status == .finished
    }

    private func readingFont(_ choice: String) -> Font {
        switch choice {
        case "Gothic": .custom("HiraginoSans-W3", fixedSize: 16)
        case "Rounded": .custom("HiraMaruProN-W4", fixedSize: 16)
        default: .custom("HiraMinProN-W3", fixedSize: 16)
        }
    }
}
