import ReaderCore
import SwiftUI

@MainActor
struct ReaderControls {
    let reader: ReaderController
    let panelVisible: Binding<Bool>
    let back: () -> Void
    let openSearch: () -> Void
    let openBookmarks: () -> Void
    let openSessionControls: () -> Void
    let appendChapter: (String) -> Void

    private var unavailable: Bool { !reader.ready || reader.busy }
    private var theme: ReaderTheme { reader.settings.theme }

    var header: some View {
        HStack(spacing: 0) {
            icon("Back to library", "chevron.backward", action: back)
            Text(reader.book?.title ?? "Reader")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                Menu {
                    ForEach(reader.book?.chapterLinks ?? []) { link in
                        Button(link.title) {
                            Task { await reader.jump(to: link.chapterID, blockIndex: link.blockIndex) }
                        }
                    }
                } label: {
                    glyph("list.bullet")
                }
                .accessibilityLabel("Contents")

                icon("Search", "magnifyingglass", action: openSearch)

                Menu {
                    Button(reader.isBookmarked ? "Remove bookmark" : "Add bookmark") {
                        Task { await reader.toggleBookmark() }
                    }
                    Button("View bookmarks", action: openBookmarks)
                } label: {
                    glyph(reader.isBookmarked ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel("Bookmarks")
            }
            .disabled(unavailable)
        }
        .padding(.horizontal, 6)
        .foregroundStyle(theme.ink)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    var footer: some View {
        HStack(spacing: 0) {
            progress
            if let book = reader.book {
                switch book.source {
                case .aozora:
                    icon(reader.isCurrentAozoraSaved ? "Saved to library" : "Save to library",
                         reader.isCurrentAozoraSaved ? "tray.and.arrow.down.fill" : "tray.and.arrow.down") {
                        Task { await reader.saveAozora() }
                    }
                    .disabled(reader.isCurrentAozoraSaved || reader.savingAozora)
                    icon("Shuffle", "shuffle") { Task { _ = await reader.shuffleAozora() } }
                        .disabled(reader.savingAozora)
                case .pasted:
                    icon("Append chapter", "plus") { appendChapter(book.id) }
                case nil:
                    EmptyView()
                }
            }
            icon("Copy", "doc.on.doc") { Task { await reader.copySelection() } }
            icon("Lock Screen", "lock", action: openSessionControls)
            Button {
                panelVisible.wrappedValue.toggle()
            } label: {
                Text("Aa")
                    .font(.callout.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reading settings")
            .accessibilityIdentifier("reader-layout")
        }
        .padding(.horizontal, 6)
        .foregroundStyle(theme.ink)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .disabled(unavailable)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 3) {
            let chapter = reader.book?.chapters.first(where: { $0.id == reader.chapterID })
            Text(chapter?.title ?? "Chapter")
                .lineLimit(1)
            if let page = reader.pageNumber, let total = reader.pageCount {
                Text("Page \(page) of \(total)")
                    .monospacedDigit()
                    .accessibilityIdentifier("reader-page")
            }
        }
        .font(.caption2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 8)
    }

    private func icon(_ label: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(name) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.callout.weight(.medium))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
