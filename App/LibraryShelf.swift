import ReaderCore
import SwiftUI
import UIKit

struct LibraryShelf: View {
    @ObservedObject var reader: ReaderController
    let open: (String) -> Void
    @State private var deleting: LibraryEntry?

    var body: some View {
        if reader.library.isEmpty {
            Text("Import an EPUB to start reading.").foregroundStyle(.secondary)
        }
        ForEach(reader.library) { entry in
            HStack {
                Button { open(entry.id) } label: {
                    HStack {
                        BookCover(url: entry.coverURL)
                        VStack(alignment: .leading) {
                            Text(entry.title).font(.headline)
                            if entry.needsOriginal {
                                Text("Re-import the original EPUB for publisher styling. Your place is kept.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library-book-\(entry.id)")
                Button(role: .destructive) { deleting = entry } label: {
                    Image(systemName: "trash").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Delete \(entry.title)")
            }
            .disabled(reader.busy)
        }
        Color.clear.frame(height: 0)
            .confirmationDialog("Delete book?", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { entry in
                Button("Delete \(entry.title)", role: .destructive) {
                    Task { await reader.delete(entry.id) }
                }
            } message: { _ in
                Text("This removes the imported copy, its saved position and bookmarks.")
            }
    }
}

private struct BookCover: View {
    let url: URL?
    @State private var data: Data?

    var body: some View {
        Group {
            if let data, let cover = UIImage(data: data) {
                Image(uiImage: cover).resizable().scaledToFit()
            } else {
                Image(systemName: "book.closed").foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 64)
        .accessibilityHidden(true)
        .task(id: url) {
            data = nil
            guard let url else { return }
            let result = await Task.detached {
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size <= 8 * 1024 * 1024 else { return nil as Data? }
                return try? Data(contentsOf: url)
            }.value
            if !Task.isCancelled { data = result }
        }
    }
}
