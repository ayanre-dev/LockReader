import ActivityKit
import SwiftUI

@main
struct LockReaderApp: App {
    var body: some Scene {
        WindowGroup { SpikeView() }
    }
}

private struct SpikeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SampleSync.defaultsKey) private var storedSample = SampleText.first.rawValue
    @State private var groupStatus = WidgetStore.appStatus(store: WidgetStore.resolve())
    @State private var activityStatus = ""
    @State private var syncError = ""

    private var sample: SampleText { SampleText(rawValue: storedSample) ?? .first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("LockReader Test").font(.title)
            Text(sample.rawValue).accessibilityIdentifier("app-sample")
            Button("Change app text") { Task { await sync(change: true) } }
                .buttonStyle(.borderedProminent)
            Text(groupStatus).accessibilityIdentifier("app-group-status")
            Button("Start Live Activity", action: startActivity)
            if !activityStatus.isEmpty { Text(activityStatus) }
            if !syncError.isEmpty { Text(syncError) }
        }
        .padding()
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                Task { await sync(change: false) }
            }
        }
    }

    @MainActor
    private func sync(change: Bool) async {
        do {
            if change {
                try await SampleSync.change()
            } else {
                try await SampleSync.refresh()
            }
            syncError = ""
        } catch {
            syncError = error.localizedDescription
        }
        groupStatus = WidgetStore.appStatus(store: WidgetStore.resolve())
    }

    private func startActivity() {
        if !Activity<SpikeActivity>.activities.isEmpty {
            activityStatus = "Live Activity is running."
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            activityStatus = "Live Activities are disabled."
            return
        }
        do {
            let content = ActivityContent(
                state: SpikeActivity.ContentState(sample: SampleSync.current), staleDate: nil
            )
            _ = try Activity<SpikeActivity>.request(attributes: SpikeActivity(), content: content, pushType: nil)
            activityStatus = "Live Activity is running."
        } catch {
            activityStatus = "Could not start the Live Activity."
        }
    }
}
