import ReaderCore
import SwiftUI
import UIKit
import WebKit

enum ReaderTapZone: Equatable {
    case left, centre, right

    init(fraction: CGFloat) {
        if fraction < 1.0 / 3.0 { self = .left }
        else if fraction > 2.0 / 3.0 { self = .right }
        else { self = .centre }
    }

    func turnForward(vertical: Bool) -> Bool? {
        switch self {
        case .left: vertical
        case .right: !vertical
        case .centre: nil
        }
    }
}

struct ReaderScreen: View {
    @ObservedObject var reader: ReaderController
    let covered: Bool
    let back: () -> Void
    let openSessionControls: () -> Void
    let appendChapter: (String) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: ReaderNavigationSheet.Mode?
    @State private var controlsVisible = false
    @State private var panelVisible = false
    @State private var portraitTopClearance: CGFloat?

    private var keepsScreenAwake: Bool {
        reader.settings.keepScreenAwake == true && reader.ready && !covered && sheet == nil && scenePhase == .active
    }

    var body: some View {
        GeometryReader { geometry in
            let isPortrait = geometry.size.height >= geometry.size.width
            let top = geometry.frame(in: .global).minY
            readerPage
                .padding(.top, isPortrait ? max(0, (portraitTopClearance ?? top) - top) : 0)
                .background(reader.settings.theme.paper.ignoresSafeArea())
                .statusBarHidden(!isPortrait || portraitTopClearance != nil)
                .onChange(of: isPortrait ? top : 0, initial: true) { _, inset in
                    // Keep the system's top clearance when hiding the status bar removes it.
                    if portraitTopClearance == nil, inset > 0 {
                        let window = reader.webView.window ?? UIApplication.shared.connectedScenes
                            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
                        let windowTop = window?.safeAreaInsets.top ?? 0
                        portraitTopClearance = windowTop > 0 ? windowTop : inset
                    }
                }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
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

    private var readerPage: some View {
        let controls = ReaderControls(
            reader: reader, panelVisible: $panelVisible, back: back,
            openSearch: { sheet = .search }, openBookmarks: { sheet = .bookmarks },
            openSessionControls: openSessionControls, appendChapter: appendChapter
        )
        return ReaderWebView(reader: reader, onCentreTap: toggleControls)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if !reader.ready {
                    if reader.canRetry {
                        Button(action: reader.prepareWebView) {
                            Text("Retry chapter").foregroundStyle(reader.settings.theme.paper)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        ProgressView("Opening chapter...")
                            .accessibilityIdentifier("reader-opening")
                    }
                }
            }
            .overlay(alignment: .top) {
                if controlsVisible { controls.header }
            }
            .overlay(alignment: .bottom) {
                if controlsVisible {
                    VStack(spacing: 8) {
                        if panelVisible {
                            ReaderLayoutPanel(reader: reader) { panelVisible = false }
                        }
                        controls.footer
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                }
            }
            .accessibilityAction(named: Text(controlsVisible ? "Hide reader controls" : "Show reader controls")) {
                toggleControls()
            }
            .accessibilityAction(named: Text("Next page")) {
                Task { await reader.move(forward: true) }
            }
            .accessibilityAction(named: Text("Previous page")) {
                Task { await reader.move(forward: false) }
            }
    }

    private func toggleControls() {
        controlsVisible.toggle()
        if !controlsVisible { panelVisible = false }
    }
}

private struct ReaderWebView: UIViewRepresentable {
    let reader: ReaderController
    let onCentreTap: () -> Void

    func makeCoordinator() -> PageGestures { PageGestures(reader: reader, onCentreTap: onCentreTap) }

    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.install(on: reader.webView)
        return reader.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onCentreTap = onCentreTap
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: PageGestures) {
        coordinator.remove(from: uiView)
    }

    @MainActor
    final class PageGestures: NSObject, UIGestureRecognizerDelegate {
        private let reader: ReaderController
        var onCentreTap: () -> Void
        private var gestures: [UIGestureRecognizer] = []

        init(reader: ReaderController, onCentreTap: @escaping () -> Void) {
            self.reader = reader
            self.onCentreTap = onCentreTap
        }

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
            let fraction = (gesture.location(in: view).x - view.bounds.minX) / view.bounds.width
            let zone = ReaderTapZone(fraction: fraction)
            if let forward = zone.turnForward(vertical: reader.vertical) {
                Task { await reader.moveFromGesture(forward: forward) }
            } else {
                onCentreTap()
            }
        }

        @objc private func onSwipe(_ gesture: UISwipeGestureRecognizer) {
            let forward = reader.vertical ? gesture.direction == .right : gesture.direction == .left
            Task { await reader.moveFromGesture(forward: forward) }
        }
    }
}
