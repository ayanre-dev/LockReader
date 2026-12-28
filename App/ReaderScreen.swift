import ReaderCore
import SwiftUI
import UIKit
import WebKit

struct ReaderScreen: View {
    @ObservedObject var reader: ReaderController
    let covered: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: ReaderNavigationSheet.Mode?

    private var keepsScreenAwake: Bool {
        reader.settings.keepScreenAwake == true && reader.ready && !covered && sheet == nil && scenePhase == .active
    }

    var body: some View {
        VStack(spacing: 0) {
            ReaderWebView(reader: reader)
                .overlay {
                    if !reader.ready {
                        if reader.canRetry {
                            Button(action: reader.prepareWebView) {
                                Text("Retry chapter").foregroundStyle(reader.settings.theme.paper)
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            ProgressView("Opening chapter...")
                        }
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
        .background(reader.settings.theme.paper)
        .navigationTitle(reader.book?.title ?? "EPUB")
        .navigationBarTitleDisplayMode(.inline)
        .readingNavigationBar(reader.settings.theme)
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
                Button("Copy") { Task { await reader.copySelection() } }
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
                    Menu("Font") {
                        ForEach(["Mincho", "Gothic", "Rounded"], id: \.self) { font in
                            Button(font) { change { $0.font = font } }
                        }
                    }
                    Menu("Line spacing") {
                        Button("Compact") { change { $0.spacing = 1.4 } }
                        Button("Standard") { change { $0.spacing = 1.8 } }
                        Button("Wide") { change { $0.spacing = 2.2 } }
                    }
                    Menu("Theme") { ReaderThemeOptions(reader: reader) }
                    Toggle("Keep screen awake", isOn: Binding(
                        get: { reader.settings.keepScreenAwake == true },
                        set: { enabled in Task { await reader.setKeepScreenAwake(enabled) } }
                    ))
                }
                .accessibilityIdentifier("reader-layout")
                .disabled(!reader.ready || reader.busy)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                if reader.book?.source == .aozora {
                    HStack {
                        Button(reader.isCurrentAozoraSaved ? "Saved" : "Save") { Task { await reader.saveAozora() } }
                            .disabled(reader.isCurrentAozoraSaved || reader.savingAozora)
                        Button("Shuffle", systemImage: "shuffle") { Task { _ = await reader.shuffleAozora() } }
                            .disabled(reader.savingAozora)
                    }
                }
                HStack {
                    Button("Search") { sheet = .search }
                    Spacer()
                    Button(reader.isBookmarked ? "Remove bookmark" : "Bookmark") {
                        Task { await reader.toggleBookmark() }
                    }
                    Spacer()
                    Button("Bookmarks") { sheet = .bookmarks }
                }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
            .padding(.horizontal)
            .padding(.bottom, 4)
            .background(reader.settings.theme.surface)
            .disabled(!reader.ready || reader.busy)
        }
        .sheet(item: $sheet) { ReaderNavigationSheet(reader: reader, mode: $0) }
        .task {
            reader.setReaderVisible(true)
            reader.prepareWebView()
        }
        .onChange(of: reader.busy) {
            reader.showCachedArtworkIfReady()
        }
        .onChange(of: keepsScreenAwake, initial: true) {
            UIApplication.shared.isIdleTimerDisabled = keepsScreenAwake
        }
        .onDisappear {
            reader.setReaderVisible(false)
            UIApplication.shared.isIdleTimerDisabled = false
            reader.flushPosition()
        }
    }

    private func change(_ edit: (inout ReaderSettings) -> Void) {
        var value = reader.settings
        edit(&value)
        Task { await reader.layout(value) }
    }

    private func page(_ title: String, forward: Bool) -> some View {
        Button(title) { Task { await reader.move(forward: forward) } }
    }

    private func update(vertical: Bool, size: Int) {
        Task { await reader.layout(vertical: vertical, fontSize: size) }
    }
}

private struct ReaderWebView: UIViewRepresentable {
    let reader: ReaderController

    func makeCoordinator() -> PageGestures { PageGestures(reader: reader) }

    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.install(on: reader.webView)
        return reader.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: PageGestures) {
        coordinator.remove(from: uiView)
    }

    @MainActor
    final class PageGestures: NSObject, UIGestureRecognizerDelegate {
        private let reader: ReaderController
        private var gestures: [UIGestureRecognizer] = []

        init(reader: ReaderController) { self.reader = reader }

        func install(on view: WKWebView) {
            let hold = UILongPressGestureRecognizer()
            hold.minimumPressDuration = 0.35
            let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
            let left = UISwipeGestureRecognizer(target: self, action: #selector(onSwipe(_:)))
            left.direction = .left
            let right = UISwipeGestureRecognizer(target: self, action: #selector(onSwipe(_:)))
            right.direction = .right
            for turn in [tap, left, right] as [UIGestureRecognizer] {
                turn.require(toFail: hold)
            }
            gestures = [hold, tap, left, right]
            for gesture in gestures {
                gesture.delegate = self
                gesture.cancelsTouchesInView = false
                gesture.delaysTouchesEnded = false
                view.addGestureRecognizer(gesture)
            }
        }

        func remove(from view: WKWebView) {
            for gesture in gestures { view.removeGestureRecognizer(gesture) }
            gestures.removeAll()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }

        @objc private func onTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0 else { return }
            let x = gesture.location(in: view).x / view.bounds.width
            guard x < 0.33 || x > 0.67 else { return }
            let forward = reader.vertical ? x < 0.33 : x > 0.67
            Task { await reader.moveFromGesture(forward: forward) }
        }

        @objc private func onSwipe(_ gesture: UISwipeGestureRecognizer) {
            let forward = reader.vertical ? gesture.direction == .right : gesture.direction == .left
            Task { await reader.moveFromGesture(forward: forward) }
        }
    }
}
