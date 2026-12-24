import SwiftUI

@main
struct LockReaderApp: App {
    var body: some Scene {
        WindowGroup { SpikeView() }
    }
}

private struct SpikeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SampleText.defaultsKey) private var storedSample = SampleText.first.rawValue
    @State private var activityStatus = ""

    private var sample: SampleText { SampleText(rawValue: storedSample) ?? .first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("LockReader Test").font(.title)
            Text(sample.rawValue).accessibilityIdentifier("app-sample")
            Button("Change app text") { Task { await SampleSync.change() } }
                .buttonStyle(.borderedProminent)
            Button("Start Live Activity") {
                Task { activityStatus = await SampleSync.startActivity() }
            }
            if !activityStatus.isEmpty { Text(activityStatus) }
        }
        .padding()
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                Task { await SampleSync.refreshActivity() }
            }
        }
    }
}
