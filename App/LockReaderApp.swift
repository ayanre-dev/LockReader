import SwiftUI
import ReaderCore
import UniformTypeIdentifiers

@main
struct LockReaderApp: App {
    var body: some Scene {
        WindowGroup { LibraryView() }
    }
}

private struct LibraryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var reader = ReaderController()
    @State private var choosingFile = false
    @State private var reading = false
    @State private var sessionControls = false

    private var allowsAozora: Bool {
        ProcessInfo.processInfo.environment["LOCKREADER_OFFLINE_TEST"] != "1"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Button("Open EPUB") { choosingFile = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(reader.busy)
                    Button("Random Aozora work", systemImage: "shuffle") {
                        Task { if await reader.shuffleAozora() { reading = true } }
                    }
                    .disabled(reader.busy)
                    LibraryShelf(reader: reader) { id in
                        Task { if await reader.select(id) { reading = true } }
                    }
                    Button("Lock Screen") { sessionControls = true }
                }
                .padding()
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let message = reader.openingMessage {
                    ProgressView(message)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
            }
            .navigationTitle("LockReader")
            .navigationDestination(isPresented: $reading) {
                ReaderScreen(reader: reader, covered: sessionControls)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            if reader.book?.source == .aozora {
                                Menu("Aozora", systemImage: "book") {
                                    Button("Save to Library") { Task { await reader.saveAozora() } }
                                    Button("Shuffle") { Task { _ = await reader.shuffleAozora() } }
                                }
                                .disabled(reader.busy)
                            }
                        }
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Lock Screen", systemImage: "lock") { sessionControls = true }
                                .labelStyle(.iconOnly)
                        }
                    }
            }
        }
        .sheet(isPresented: $sessionControls) {
            ReadingSessionControls(reader: reader)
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
            if await reader.restore() {
                reading = true
            } else if allowsAozora, await reader.shuffleAozora() {
                reading = true
            }
            await ReadingActivityCoordinator.refresh()
        }
        .task(id: scenePhase == .active && allowsAozora && !reader.busy ? reader.book?.id : nil) {
            if scenePhase == .active && allowsAozora && !reader.busy { await reader.prefetchAozora() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ReadingActivityCoordinator.positionChanged)) { _ in
            Task { await reader.refreshAfterLockScreen() }
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                Task {
                    await reader.refreshAfterLockScreen()
                    await ReadingActivityCoordinator.refresh()
                }
            } else if scenePhase == .background {
                reader.flushPosition()
            }
        }
    }
}
