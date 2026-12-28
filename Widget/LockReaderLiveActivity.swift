import ActivityKit
import Foundation
import ImageIO
import SwiftUI
import WidgetKit

@main
struct LockReaderLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingActivity.self) { context in
            lockScreen(context)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(.black)
            .activityBackgroundTint(.white)
            .activitySystemActionForegroundColor(.black)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    lines(context, illustration: context.state.imageID.flatMap(loadIllustration)).foregroundStyle(.white)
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

    @ViewBuilder
    private func lockScreen(_ context: ActivityViewContext<ReadingActivity>) -> some View {
        let illustration = context.state.imageID.flatMap(loadIllustration)
        if let illustration, !finished(context) {
            VStack(alignment: .leading, spacing: 1) {
                heading(context, image: true)
                HStack(spacing: 8) {
                    picture(illustration, height: 128)
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            turn(context, forward: false, icon: true)
                            turn(context, forward: true, icon: true)
                        }
                        HStack(spacing: 0) {
                            imageButton(context)
                            endButton(context)
                        }
                        HStack(spacing: 0) {
                            aozoraButton(context, save: true)
                            aozoraButton(context, save: false)
                        }
                    }
                    .font(.system(size: 14, weight: .medium))
                    .buttonStyle(.plain)
                }
                .frame(height: 128)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                lines(context, illustration: nil)
                controls(context)
            }
        }
    }

    private func heading(_ context: ActivityViewContext<ReadingActivity>, image: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: (image ? context.state.status.message : nil) ?? context.state.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let challenge = context.state.appGroupChallenge {
                Text(AppGroupProbe(surface: .activity).check(challenge).message)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                countdown(context)
            }
        }
        .frame(height: 15)
    }

    private func picture(_ illustration: CGImage, height: CGFloat) -> some View {
        Image(decorative: illustration, scale: 3, orientation: .up)
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .clipped()
            .accessibilityLabel("Book illustration")
    }

    private func lines(_ context: ActivityViewContext<ReadingActivity>, illustration: CGImage?) -> some View {
        let message = finished(context) ? ReadingActivity.Status.finished.message
            : context.state.imageID != nil && illustration == nil ? ReadingActivity.Status.imageShowFailed.message
            : context.state.status.message
        return VStack(alignment: .leading, spacing: 1) {
            heading(context)
            if let illustration {
                picture(illustration, height: 62)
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
        HStack(spacing: 0) {
            turn(context, forward: false, icon: true)
            turn(context, forward: true, icon: true)
            imageButton(context)
            Spacer(minLength: 0)
            aozoraButton(context, save: true)
            aozoraButton(context, save: false)
            endButton(context)
        }
        .font(.system(size: 14, weight: .medium))
        .buttonStyle(.plain)
    }

    private func turn(_ context: ActivityViewContext<ReadingActivity>, forward: Bool, icon: Bool) -> some View {
        let label = forward ? "Next" : "Previous"
        let available = context.state.status.canTurn && (forward ? context.state.hasNext : context.state.hasPrevious)
        return Button(intent: MoveReadingIntent(sessionID: context.attributes.sessionID, forward: forward)) {
            Group {
                if icon { Image(systemName: forward ? "chevron.right" : "chevron.left") }
                else { Text(label) }
            }
            .opacity(available || finished(context) ? 1 : 0.35)
            .frame(minWidth: 44, minHeight: 42)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func imageButton(_ context: ActivityViewContext<ReadingActivity>) -> some View {
        let showingImage = context.state.imageID != nil
        let noImage = context.state.imagePresentationVersion != nil && context.state.hasImage == false
        return Button(intent: ToggleReadingImageIntent(sessionID: context.attributes.sessionID)) {
                Image(systemName: showingImage ? "text.alignleft" : "photo")
                    .opacity(noImage ? 0.35 : 1)
                    .frame(minWidth: 44, minHeight: 42)
                    .contentShape(Rectangle())
        }
        .accessibilityLabel(showingImage ? "Show text" : "Show image")
        .accessibilityHint(noImage ? "No image in this book" : "")
    }

    private func aozoraButton(_ context: ActivityViewContext<ReadingActivity>, save: Bool) -> some View {
        let available = (save ? context.state.canSave : context.state.canShuffle) == true
        return Button(intent: AozoraReadingIntent(
            sessionID: context.attributes.sessionID,
            bookID: context.state.selectedBookID ?? context.attributes.bookID, save: save
        )) {
            Text(save ? "Save" : "Shuffle")
                .font(.system(size: 12, weight: .medium))
                .opacity(available && !finished(context) ? 1 : 0.35)
                .frame(minWidth: 44, minHeight: 42)
                .contentShape(Rectangle())
        }
    }

    private func countdown(_ context: ActivityViewContext<ReadingActivity>) -> some View {
        let deadline = context.attributes.deadline
        return Text(timerInterval: min(Date(), deadline)...deadline, pauseTime: deadline, countsDown: true)
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
                .frame(width: 62, alignment: .trailing)
    }

    private func endButton(_ context: ActivityViewContext<ReadingActivity>) -> some View {
        Button(intent: EndReadingIntent(sessionID: context.attributes.sessionID)) {
            Text("End").frame(minWidth: 44, minHeight: 42).contentShape(Rectangle())
        }
    }

    private func loadIllustration(_ id: UUID) -> CGImage? {
        let cache = ReadingImageCache(probe: AppGroupProbe(surface: .activity))
        guard let data = cache.read(id),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...660).contains(width), (1...384).contains(height) else { return nil }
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
