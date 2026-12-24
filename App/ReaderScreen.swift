import SwiftUI
import WebKit

struct ReaderScreen: View {
    @ObservedObject var reader: ReaderController

    var body: some View {
        VStack(spacing: 0) {
            ReaderWebView(view: reader.webView)
                .overlay {
                    if reader.ready {
                        GeometryReader { geometry in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(turnGesture(width: geometry.size.width))
                        }
                        .accessibilityHidden(true)
                    } else if reader.canRetry {
                        Button("Retry chapter", action: reader.prepareWebView)
                            .buttonStyle(.borderedProminent)
                    } else {
                        ProgressView("Opening chapter…")
                    }
                }
            Divider()
            HStack {
                if reader.vertical { page("Next", forward: true) }
                page("Previous", forward: false)
                Spacer()
                VStack {
                    Text(reader.book?.chapters.first(where: { $0.id == reader.chapterID })?.title ?? "Chapter")
                        .lineLimit(1)
                    if let page = reader.pageNumber, let total = reader.pageCount {
                        Text("Page \(page) of \(total)")
                            .monospacedDigit()
                            .accessibilityIdentifier("reader-page")
                    }
                }
                .font(.footnote)
                Spacer()
                if reader.vertical == false { page("Next", forward: true) }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .disabled(!reader.ready || reader.busy)
        }
        .navigationTitle(reader.book?.title ?? "EPUB")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Chapters") {
                    ForEach(reader.book?.chapterLinks ?? []) { link in
                        Button(link.title) { Task { await reader.jump(to: link.chapterID, blockIndex: link.blockIndex) } }
                    }
                }
                .disabled(!reader.ready || reader.busy)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Layout") {
                    Button(reader.vertical ? "Horizontal" : "Vertical") {
                        update(vertical: !reader.vertical, size: reader.fontSize)
                    }
                    Button("Larger text") { update(vertical: reader.vertical, size: reader.fontSize + 2) }
                        .disabled(reader.fontSize >= 36)
                    Button("Smaller text") { update(vertical: reader.vertical, size: reader.fontSize - 2) }
                        .disabled(reader.fontSize <= 14)
                }
                .disabled(!reader.ready || reader.busy)
            }
        }
        .task { reader.prepareWebView() }
        .onDisappear { reader.flushPosition() }
    }

    private func turnGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .exclusively(before: SpatialTapGesture())
            .onEnded { event in
                let forward: Bool
                switch event {
                case .first(let drag):
                    let x = drag.translation.width
                    guard abs(x) >= 32, abs(x) > abs(drag.translation.height) else { return }
                    forward = reader.vertical ? x > 0 : x < 0
                case .second(let tap):
                    let fraction = tap.location.x / max(width, 1)
                    guard fraction < 0.33 || fraction > 0.67 else { return }
                    forward = reader.vertical ? fraction < 0.33 : fraction > 0.67
                }
                Task { await reader.move(forward: forward) }
            }
    }

    private func page(_ title: String, forward: Bool) -> some View {
        Button(title) { Task { await reader.move(forward: forward) } }
    }

    private func update(vertical: Bool, size: Int) {
        Task { await reader.layout(vertical: vertical, fontSize: size) }
    }
}

private struct ReaderWebView: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
