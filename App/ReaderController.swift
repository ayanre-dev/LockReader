import ReaderCore
import SwiftUI
import UIKit
import WebKit

@MainActor
final class ReaderController: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var book: ReaderBook?
    @Published private(set) var ready = false
    @Published private(set) var canRetry = false
    @Published private(set) var busy = false
    @Published private(set) var savingAozora = false
    @Published private(set) var openingMessage: String?
    @Published private(set) var chapterID: String?
    @Published private(set) var pageNumber: Int?
    @Published private(set) var pageCount: Int?
    @Published private(set) var settings = ReaderSettings()
    @Published private(set) var library: [LibraryEntry] = []
    @Published private(set) var bookmarks: [ReadingPosition] = []
    var vertical: Bool { settings.vertical }
    var fontSize: Int { settings.fontSize }
    @Published var errorMessage: String?

    private(set) lazy var webView: WKWebView = makeWebView()
    private let store: ReadingStore
    private let resources: Bundle
    private let messages: ReaderMessageHandler
    @Published private var position: ReadingPosition?
    var isBookmarked: Bool { position.map { bookmarks.contains($0) } ?? false }
    private var revision = UUID()
    private var sessionOwner: UUID?
    private var loadingNavigation: WKNavigation?
    private let chapterHTML: (ReaderBook.Chapter) -> String?
    private var restored = false
    private var refreshingLockPosition = false
    private var lockRefreshPending = false
    private var preparedChapter: ReaderBook.Chapter?
    private struct PreloadTarget: Equatable {
        let revision: UUID
        let bookID: String
        let index: Int
    }
    private var readerVisible = false
    private var pendingArtworkBookID: String?
    private var preloadTarget: PreloadTarget?
    private var preloadTask: Task<Void, Never>?
    private var preloadedChapter: PreloadedChapter?

    init(
        directory: URL? = nil, resources: Bundle = .main,
        chapterHTML: @escaping (ReaderBook.Chapter) -> String? = { $0.html }
    ) {
        self.chapterHTML = chapterHTML
        store = directory.map { ReadingStore(directory: $0) } ?? .shared
        self.resources = resources
        messages = ReaderMessageHandler()
        super.init()
        messages.owner = self
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addScriptMessageHandler(
            messages, contentWorld: .page, name: "chapter"
        )
        configuration.userContentController.addScriptMessageHandler(
            messages, contentWorld: .page, name: "reader"
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 620), configuration: configuration)
        configureAppearance(of: webView, theme: settings.theme)
        webView.navigationDelegate = self
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = true
        webView.accessibilityIdentifier = "epub-web-view"
        return webView
    }

    @discardableResult
    func restore() async -> Bool {
        guard !restored, !busy else { return false }
        busy = true
        openingMessage = "Loading library…"
        defer {
            openingMessage = nil
            busy = false
        }
        do {
            try await store.migrate()
            settings = try await store.settings()
            library = try await store.library()
            restored = true
            if let session = try await store.restoreSession() {
                install(session)
                return true
            }
        } catch {
            show(error)
            do { library = try await store.library() }
            catch { show(error) }
        }
        return false
    }

    func open(_ url: URL) async -> Bool {
        guard !busy else { return false }
        busy = true
        openingMessage = "Importing EPUB…"
        defer {
            openingMessage = nil
            busy = false
        }
        do {
            let imported = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try EPUB.importBook(url)
            }.value
            await saveCurrentPosition()
            do { try await store.saveBook(imported.book, original: imported.original) }
            catch LibraryError.duplicate {
                show(LibraryError.duplicate)
                return false
            }
            library = try await store.library()
            try await load(imported.book.id)
            return true
        } catch { show(error) }
        return false
    }

    func select(_ id: String) async -> Bool {
        guard !busy else { return false }
        busy = true
        openingMessage = "Opening book…"
        defer {
            openingMessage = nil
            busy = false
        }
        do {
            await saveCurrentPosition()
            try await load(id)
            return true
        } catch { show(error) }
        return false
    }

    func shuffleAozora() async -> Bool {
        guard !busy else { return false }
        busy = true
        openingMessage = "Opening an Aozora work?"
        defer {
            busy = false
            openingMessage = nil
        }
        let expected = book?.id
        await saveCurrentPosition()
        do {
            let id: String
            do {
                id = try await ReadingActivityCoordinator.shuffleAozora(expected: expected, store: store)
            } catch AozoraError.noPick {
                try await prepareAozoraPick()
                try Task.checkCancellation()
                id = try await ReadingActivityCoordinator.shuffleAozora(expected: expected, store: store)
            }
            try await load(id)
            if readerVisible { prepareWebView() }
            return true
        } catch is CancellationError {
            return false
        } catch { show(error) }
        return false
    }

    func prefetchAozora() async {
        guard let book else { return }
        do { try await prepareAozoraPick() }
        catch { /* Artwork is independent of the next text pick. */ }
        guard !Task.isCancelled, book.source == .aozora else { return }
        do {
            guard let plan = try await store.aozoraArtworkPlan(bookID: book.id) else { return }
            let batch = try await AozoraDownload.shared.fetchArtwork(for: plan)
            if try await store.installAozoraArtwork(batch, for: plan) { artworkCached(bookID: book.id) }
        } catch { return }
    }

    func artworkCached(bookID: String) {
        guard book?.id == bookID else { return }
        preparedChapter = nil
        pendingArtworkBookID = bookID
        showCachedArtworkIfReady()
    }

    func showCachedArtworkIfReady() {
        guard let book, pendingArtworkBookID == book.id, readerVisible, ready, !busy else { return }
        pendingArtworkBookID = nil
        install(book, position: position)
        prepareWebView()
    }

    private func prepareAozoraPick() async throws {
        guard let plan = try await store.aozoraPlan() else { return }
        let work = try await AozoraDownload.shared.fetch(plan.work)
        try Task.checkCancellation()
        try await store.stageAozora(work, for: plan)
        await ReadingActivityCoordinator.refreshAozoraAvailability(store: store)
    }

    var isCurrentAozoraSaved: Bool {
        guard let book, book.source == .aozora else { return false }
        return library.contains { $0.id == book.id }
    }

    func saveAozora() async {
        guard let book, book.source == .aozora, !busy, !savingAozora, !isCurrentAozoraSaved else { return }
        savingAozora = true
        defer { savingAozora = false }
        do {
            _ = try await store.saveAozora(bookID: book.id)
            library = try await store.library()
            await ReadingActivityCoordinator.refreshAozoraAvailability(store: store)
        } catch { show(error) }
    }

    func pasteChapter(title: String, text: String, to bookID: String?) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            await saveCurrentPosition()
            let session = try await store.addPastedChapter(title: title, text: text, to: bookID, owner: sessionOwner)
            library = try await store.library()
            let showingReader = ready || loadingNavigation != nil || canRetry
            install(session)
            if showingReader { prepareWebView() }
            await ReadingActivityCoordinator.refresh(store: store)
            return true
        } catch { show(error) }
        return false
    }

    private func load(_ id: String) async throws {
        install(try await store.openSession(id))
        await ReadingActivityCoordinator.refresh(store: store)
    }

    private func install(_ session: ReadingSession) {
        sessionOwner = session.owner
        bookmarks = session.bookmarks
        preparedChapter = session.preparedChapter
        install(session.book, position: session.position)
    }

    func delete(_ id: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if book?.id == id { await saveCurrentPosition() }
            try await store.delete(id)
            if book?.id == id {
                cancelPreload()
                revision = UUID()
                book = nil
                sessionOwner = nil
                position = nil
                bookmarks = []
                loadingNavigation = nil
                preparedChapter = nil
                ready = false
            }
            library = try await store.library()
            await ReadingActivityCoordinator.refresh(store: store)
        } catch {
            show(error)
            if let entries = try? await store.library() { library = entries }
            await ReadingActivityCoordinator.refresh(store: store)
        }
    }

    func search(_ query: String) async throws -> [SearchHit] {
        guard let id = book?.id else { return [] }
        let request = revision
        let hits = try await store.search(query, in: id)
        try Task.checkCancellation()
        guard revision == request else { throw CancellationError() }
        return hits
    }

    func toggleBookmark() async {
        guard ready, !busy, let position else { return }
        busy = true
        defer { busy = false }
        do { bookmarks = try await store.toggleBookmark(position) }
        catch { show(error) }
    }

    private func show(_ error: Error) {
        errorMessage = (error as? LocalizedError)?.errorDescription ?? LibraryError.storage.errorDescription
    }
    private func install(_ book: ReaderBook, position: ReadingPosition?) {
        cancelPreload()
        revision = UUID()
        ready = false
        loadingNavigation = nil
        canRetry = false
        pageNumber = nil
        pageCount = nil
        self.position = position
        chapterID = position?.chapterID ?? book.chapters.first?.id
        self.book = book
    }

    func prepareWebView() {
        guard book != nil, loadingNavigation == nil, !ready else { return }
        revision = UUID()
        canRetry = false
        errorMessage = nil
        do {
            configureAppearance(of: webView, theme: settings.theme)
            let source = try shell()
            guard let navigation = webView.loadHTMLString(source, baseURL: nil) else {
                loadFailed("Could not open the reader. Try again.")
                return
            }
            loadingNavigation = navigation
        } catch {
            loadFailed("The bundled reader could not be loaded.")
        }
    }

    func setReaderVisible(_ visible: Bool) {
        readerVisible = visible
        if visible {
            showCachedArtworkIfReady()
            updatePreload()
        }
        else { cancelPreload() }
    }

    private func cancelPreload() {
        preloadTarget = nil
        preloadedChapter = nil
        preloadTask?.cancel()
    }

    private func updatePreload() {
        guard readerVisible, ready, let book, let chapterID,
              let current = book.chapters.firstIndex(where: { $0.id == chapterID }),
              book.chapters.indices.contains(current + 1) else {
            cancelPreload()
            return
        }
        let target = PreloadTarget(revision: revision, bookID: book.id, index: current + 1)
        guard target != preloadTarget else { return }
        cancelPreload()
        preloadTarget = target
        startPreload()
    }

    private func startPreload() {
        // A canceled read can finish its current disk operation before releasing the slot.
        guard preloadTask == nil, let target = preloadTarget else { return }
        preloadTask = Task(priority: .utility) { [weak self, store] in
            let result = try? await store.preloadChapter(at: target.index, in: target.bookID)
            guard let self else { return }
            preloadTask = nil
            if Task.isCancelled || target != preloadTarget {
                startPreload()
            } else {
                preloadedChapter = result
            }
        }
    }

    func move(forward: Bool) async {
        await command("return await LockReader.page(forward)", arguments: ["forward": forward])
    }

    func moveFromGesture(forward: Bool) async {
        await command("return await LockReader.pageFromGesture(forward)", arguments: ["forward": forward])
    }

    func copySelection() async {
        guard ready, !busy else { return }
        do {
            let text = try await webView.callAsyncJavaScript(
                "return LockReader.selectedText()", arguments: [:], in: nil, contentWorld: .page
            ) as? String
            guard let text, !text.isEmpty else {
                errorMessage = "Select text in the chapter first."
                return
            }
            UIPasteboard.general.string = text
        } catch {
            errorMessage = "Could not copy the selected text."
        }
    }

    func jump(to id: String, blockIndex: Int = 0, charOffset: Int = 0) async {
        await command("return await LockReader.jump(chapter, block, offset)",
                      arguments: ["chapter": id, "block": blockIndex, "offset": charOffset])
    }

    func layout(vertical: Bool, fontSize: Int) async {
        var next = settings
        next.vertical = vertical
        next.fontSize = fontSize
        await layout(next)
    }

    var lockSessionMinutes: Int { settings.lockSessionMinutes ?? 15 }

    func setKeepScreenAwake(_ enabled: Bool) async {
        guard !busy, (settings.keepScreenAwake ?? false) != enabled else { return }
        busy = true
        defer { busy = false }
        var next = settings
        next.keepScreenAwake = enabled
        do {
            try await store.saveSettings(next)
            settings = next
        } catch { show(error) }
    }

    func setLockSessionMinutes(_ minutes: Int) async {
        guard (1...480).contains(minutes), !busy else { return }
        busy = true
        defer { busy = false }
        var next = settings
        next.lockSessionMinutes = minutes
        do {
            try await store.saveSettings(next)
            settings = next
        } catch { show(error) }
    }

    func refreshAfterLockScreen() async {
        lockRefreshPending = true
        guard !refreshingLockPosition else { return }
        refreshingLockPosition = true
        defer { refreshingLockPosition = false }
        while lockRefreshPending {
            lockRefreshPending = false
            guard let id = book?.id, let owner = sessionOwner, !busy else { continue }
            do {
                let shelf = try await store.library()
                guard book?.id == id, sessionOwner == owner, !busy else { continue }
                library = shelf
                let session = try await store.refreshReaderSession(bookID: id, owner: owner, allowBookChange: true)
                guard let session, book?.id == id, sessionOwner == owner, !busy else { continue }
                let displayingReader = ready || loadingNavigation != nil || canRetry
                install(session)
                if displayingReader { prepareWebView() }
            } catch {
                if book?.id == id, sessionOwner == owner { show(error) }
            }
        }
    }

    func setTheme(_ theme: ReaderTheme) async {
        guard !busy, settings.theme != theme else { return }
        busy = true
        defer { busy = false }
        var next = settings
        next.theme = theme
        do {
            try await store.saveSettings(next)
            settings = next
            if ready || loadingNavigation != nil { configureAppearance(of: webView, theme: theme) }
            if ready {
                do { try await setWebPalette(theme) }
                catch { loadFailed("Could not update the theme. Try reopening the page.") }
            }
            await ReadingActivityCoordinator.refreshTheme(store: store)
        } catch { show(error) }
    }

    private func configureAppearance(of view: WKWebView, theme: ReaderTheme) {
        view.tintColor = UIColor(theme.ink)
        view.backgroundColor = UIColor(theme.paper)
        view.underPageBackgroundColor = UIColor(theme.paper)
    }

    private func webPalette(_ theme: ReaderTheme) -> [String: String] {
        func hex(_ rgb: UInt32) -> String { String(format: "#%06x", rgb) }
        return ["paper": hex(theme.paperRGB), "ink": hex(theme.inkRGB),
                "selection": hex(theme.selectionRGB), "selectedInk": hex(theme.selectedInkRGB)]
    }

    private func setWebPalette(_ theme: ReaderTheme) async throws {
        _ = try await webView.callAsyncJavaScript(
            "return await LockReader.setPalette(palette)", arguments: ["palette": webPalette(theme)],
            in: nil, contentWorld: .page
        )
    }

    func layout(_ next: ReaderSettings) async {
        guard ready, !busy else { return }
        busy = true
        defer { busy = false }
        let request = revision
        do {
            _ = try await webView.callAsyncJavaScript(
                "return await LockReader.layout(options)",
                arguments: ["options": styleOptions(next)], in: nil, contentWorld: .page
            )
            guard revision == request else { return }
            settings = next
            configureAppearance(of: webView, theme: next.theme)
            try await store.saveSettings(next)
            await ReadingActivityCoordinator.refresh(store: store)
        } catch {
            guard revision == request else { return }
            show(error)
            if settings != next { loadFailed("Could not update the layout. Try again.") }
        }
    }

    private func styleOptions(_ value: ReaderSettings) -> [String: Any] {
        ["vertical": value.vertical, "fontSize": value.fontSize, "spacing": value.spacing,
         "font": value.font, "palette": webPalette(value.theme)]
    }
    @discardableResult
    private func command(_ source: String, arguments: [String: Any]) async -> Bool {
        guard ready, !busy else { return false }
        busy = true
        defer { busy = false }
        let request = revision
        do {
            _ = try await webView.callAsyncJavaScript(source, arguments: arguments, in: nil, contentWorld: .page)
            return revision == request
        } catch {
            if revision == request, ready { loadFailed("Could not display this page. Try again.") }
            return false
        }
    }

    func flushPosition() {
        guard let position, let sessionOwner else { return }
        let order = DispatchTime.now().uptimeNanoseconds
        Task { await save(position, order: order, owner: sessionOwner) }
    }

    func saveCurrentPosition() async {
        guard let position, let sessionOwner else { return }
        await save(position, order: DispatchTime.now().uptimeNanoseconds, owner: sessionOwner)
    }

    private func save(_ position: ReadingPosition, order: UInt64, owner: UUID) async {
        do {
            if try await store.save(position, sequence: order, owner: owner) {
                await ReadingActivityCoordinator.refresh(store: store)
            }
        }
        catch {
            if book?.id == position.bookID { show(error) }
        }
    }

    fileprivate func receiveChapter(_ message: WKScriptMessage) async -> (Any?, String?) {
        guard let book, message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              body["readerID"] as? String == revision.uuidString, let index = body["index"] as? Int,
              book.chapters.indices.contains(index) else { return (nil, "Invalid chapter request") }
        let request = revision
        let prepared = preparedChapter
        preparedChapter = nil
        let preload = preloadedChapter
        cancelPreload()
        do {
            let chapter: ReaderBook.Chapter
            if let prepared, prepared.id == book.chapters[index].id {
                chapter = prepared
            } else {
                chapter = try await store.chapter(at: index, in: book.id, using: preload)
            }
            guard revision == request, let html = chapterHTML(chapter) else { return (nil, "Chapter unavailable") }
            return (html, nil)
        } catch {
            if revision == request { await ReadingActivityCoordinator.refresh(store: store) }
            return (nil, "Chapter unavailable")
        }
    }

    fileprivate func receive(_ message: WKScriptMessage) -> (Any?, String?) {
        guard let book, message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              body["readerID"] as? String == revision.uuidString else { return (nil, "Invalid reader request") }
        if message.name == "reader",
           body["type"] as? String == "page", let page = body["page"] as? Int,
           let total = body["total"] as? Int, page > 0, total >= page {
            pageNumber = page
            pageCount = total
            return (true, nil)
        }
        if message.name == "reader",
           body["type"] as? String == "position",
           let raw = body["position"] as? [String: Any],
           raw["bookID"] as? String == book.id,
           let id = raw["chapterID"] as? String,
           let block = raw["blockIndex"] as? Int, block >= 0,
           let chapter = book.chapters.first(where: { $0.id == id }), block < chapter.blockCount,
           let offset = raw["charOffset"] as? Int, offset >= 0 {
            position = ReadingPosition(bookID: book.id, chapterID: id, blockIndex: block, charOffset: offset)
            let changedChapter = chapterID != id
            chapterID = id
            flushPosition()
            if changedChapter || preloadTarget == nil { updatePreload() }
            return (true, nil)
        }
        return (nil, "Invalid reader request")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let book, let navigation, navigation === loadingNavigation, !ready else { return }
        let openingTheme = settings.theme
        var options = styleOptions(settings)
        options["bookID"] = book.id
        options["readerID"] = revision.uuidString
        options["chapters"] = book.chapters.map(\.id)
        let saved: Any
        if let position {
            saved = ["bookID": position.bookID, "chapterID": position.chapterID,
                     "blockIndex": position.blockIndex, "charOffset": position.charOffset] as [String: Any]
        } else {
            saved = NSNull()
        }
        Task {
            do {
                _ = try await webView.callAsyncJavaScript(
                    "return await LockReader.open(options, saved)",
                    arguments: ["options": options, "saved": saved], in: nil, contentWorld: .page
                )
                guard navigation === loadingNavigation else { return }
                if openingTheme != settings.theme { try await setWebPalette(settings.theme) }
                guard navigation === loadingNavigation else { return }
                loadingNavigation = nil
                ready = true
                showCachedArtworkIfReady()
                updatePreload()
            } catch {
                guard navigation === loadingNavigation else { return }
                loadFailed("This chapter could not be opened by the reader. Try again.")
            }
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url, let frame = navigationAction.targetFrame else {
            decisionHandler(.cancel)
            return
        }
        let blank = url.absoluteString == "about:blank"
        let permitted = frame.isMainFrame ? blank : blank || url.scheme == "blob"
        decisionHandler(permitted ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let navigation, navigation === loadingNavigation else { return }
        loadFailed("The reader could not load this chapter. Try again.")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard book != nil else { return }
        loadFailed("The reader closed unexpectedly. Try again to continue.")
    }

    private func loadFailed(_ message: String) {
        loadingNavigation = nil
        preparedChapter = nil
        cancelPreload()
        ready = false
        canRetry = true
        errorMessage = message
    }

    private func shell() throws -> String {
        func script(_ name: String, in directory: String) throws -> String {
            guard let url = resources.url(forResource: name, withExtension: "js", subdirectory: directory) else {
                throw EPUBError.invalid
            }
            return try String(contentsOf: url, encoding: .utf8)
        }
        let raw = try script("paginator", in: "ReaderWeb/Foliate")
        guard raw.contains("export class Paginator"), raw.contains("allow-same-origin allow-scripts") else {
            throw EPUBError.invalid
        }
        // Adapt the standalone ES module for an inline script and prohibit scripts in book frames.
        var foliate = raw.replacingOccurrences(of: "export class Paginator", with: "class Paginator")
            .replacingOccurrences(of: "allow-same-origin allow-scripts", with: "allow-same-origin")
        // This pinned adapter supplies its own touch routing. Foliate's default
        // pointer-selection handler can turn the page as selection handles move.
        guard let input = foliate.range(of: "        const opts = { passive: false }"),
              let end = foliate.range(of: "        this.#mediaQueryListener =", range: input.upperBound..<foliate.endIndex)
        else { throw EPUBError.invalid }
        foliate.removeSubrange(input.lowerBound..<end.lowerBound)
        let position = try script("position", in: "ReaderWeb")
        let reader = try script("reader", in: "ReaderWeb")
        let nonce = UUID().uuidString
        return """
            <!doctype html><html lang="ja"><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta http-equiv="Content-Security-Policy"
            content="default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'unsafe-inline'; frame-src blob:; img-src data: blob:">
            <style>
              html, body, #reader, foliate-paginator { width: 100%; height: 100%; margin: 0; }
              html, body { overflow: hidden; background: \(webPalette(settings.theme)["paper"] ?? "#ffffff"); }
              foliate-paginator { display: block; }
            </style></head><body><main id="reader"></main>
            <script nonce="\(nonce)">\(foliate)</script>
            <script nonce="\(nonce)">\(position)</script>
            <script nonce="\(nonce)">\(reader)</script>
            </body></html>
            """
    }
}

@MainActor
private final class ReaderMessageHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var owner: ReaderController?

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        if message.name == "chapter" {
            Task {
                let response = await owner?.receiveChapter(message) ?? (nil, "Reader unavailable")
                replyHandler(response.0, response.1)
            }
            return
        }
        let response = owner?.receive(message) ?? (nil, "Reader unavailable")
        replyHandler(response.0, response.1)
    }
}
