import SwiftUI
import UniformTypeIdentifiers

@main
struct LockReaderApp: App {
    var body: some Scene {
        WindowGroup { SpikeView() }
    }
}

private struct SpikeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SampleText.defaultsKey) private var storedSample = SampleText.first.rawValue
    @StateObject private var reader = ReaderController()
    @State private var activityStatus = ""
    @State private var choosingFile = false
    @State private var reading = false

    private var sample: SampleText { SampleText(rawValue: storedSample) ?? .first }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Button("Open EPUB") { choosingFile = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(reader.busy)
                    LibraryShelf(reader: reader) { id in
                        Task { if await reader.select(id) { reading = true } }
                    }
                    if reader.busy { ProgressView("Opening EPUB…") }
                    Divider()
                    Text(sample.rawValue).accessibilityIdentifier("app-sample")
                    Button("Change app text") { Task { await SampleSync.change() } }
                        .buttonStyle(.borderedProminent)
                    Button("Start Live Activity") {
                        Task { activityStatus = await SampleSync.startActivity() }
                    }
                    if !activityStatus.isEmpty { Text(activityStatus) }
                }
                .padding()
            }
            .navigationTitle("LockReader")
            .navigationDestination(isPresented: $reading) {
                ReaderScreen(reader: reader)
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.epub]) { result in
            switch result {
            case .success(let url):
                Task { if await reader.open(url) { reading = true } }
            case .failure:
                reader.errorMessage = "Could not open this file from Files."
            }
        }
        .alert("Reader", isPresented: Binding(
            get: { reader.errorMessage != nil },
            set: { if !$0 { reader.errorMessage = nil } }
        )) {
            Button("OK") { reader.errorMessage = nil }
        } message: {
            Text(reader.errorMessage ?? "")
        }
        .task {
            if await reader.restore() { reading = true }
            await SampleSync.refreshActivity()
        }
        .onChange(of: reader.book?.id) {
            Task { await SampleSync.refreshActivity() }
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                Task { await SampleSync.refreshActivity() }
            } else if scenePhase == .background {
                reader.flushPosition()
            }
        }
    }
}
