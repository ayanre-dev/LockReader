import ReaderCore
import SwiftUI

struct ReaderNavigationSheet: View {
    enum Mode: String, Identifiable {
        case search, bookmarks
        var id: Self { self }
    }

    @ObservedObject var reader: ReaderController
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .search:
                    VStack {
                        TextField("Search this book", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .padding(.horizontal)
                        if let message { Text(message).foregroundStyle(.secondary) }
                        List(hits) { hit in
                            Button(hit.excerpt) { jump(hit.position) }
                                .listRowBackground(reader.settings.theme.surface)
                        }
                        .scrollContentBackground(.hidden)
                    }
                    .task(id: query) {
                        hits = []
                        message = nil
                        guard !ReadingText.normalize(query).isEmpty else { return }
                        do {
                            let results = try await reader.search(query)
                            guard !Task.isCancelled else { return }
                            hits = results
                            if results.isEmpty { message = "No matches." }
                        } catch is CancellationError {
                            return
                        } catch {
                            if !Task.isCancelled { message = "Could not search this book. Edit the search to retry." }
                        }
                    }
                case .bookmarks:
                    List {
                        Group {
                            if reader.bookmarks.isEmpty { Text("No bookmarks yet.") }
                            ForEach(reader.bookmarks, id: \.self) { mark in
                                Button(title(mark)) { jump(mark) }
                            }
                        }
                        .listRowBackground(reader.settings.theme.surface)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(reader.settings.theme.paper)
            .navigationTitle(mode == .search ? "Search" : "Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .readingNavigationBar(reader.settings.theme)
            .toolbar { Button("Done") { dismiss() } }
        }
        .readingPresentation(reader.settings.theme)
    }

    private func title(_ mark: ReadingPosition) -> String {
        let chapter = reader.book?.chapters.first { $0.id == mark.chapterID }?.title ?? "Chapter"
        return "\(chapter), paragraph \(mark.blockIndex + 1)"
    }

    private func jump(_ mark: ReadingPosition) {
        dismiss()
        Task { await reader.jump(to: mark.chapterID, blockIndex: mark.blockIndex, charOffset: mark.charOffset) }
    }
}
