import ReaderCore
import SwiftUI
import WebKit

@MainActor
final class ReaderController: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var book: ReaderBook?
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published private(set) var chapterID: String?
    @Published private(set) var pageNumber: Int?
    @Published private(set) var pageCount: Int?
    @Published private(set) var vertical = true
    @Published private(set) var fontSize = 20
    @Published var errorMessage: String?

    let webView: WKWebView
    private let store: ReadingStore
    private let resources: Bundle
    private let messages: ReaderMessageHandler
    private var position: ReadingPosition?
    private var sequence: UInt64 = 0
    private var loadingBookID: String?
    private var restored = false

    init(directory: URL? = nil, resources: Bundle = .main) {
        let dataDirectory = directory ?? URL.applicationSupportDirectory.appendingPathComponent("LockReader")
        store = ReadingStore(directory: dataDirectory)
        self.resources = resources
        let messages = ReaderMessageHandler()
        self.messages = messages
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addScriptMessageHandler(
            messages, contentWorld: .page, name: "chapter"
        )
        configuration.userContentController.addScriptMessageHandler(
            messages, contentWorld: .page, name: "reader"
        )
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 620), configuration: configuration)
        super.init()
        messages.owner = self
        webView.navigationDelegate = self
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = true
        webView.accessibilityIdentifier = "epub-web-view"
    }

    func restore() async {
        guard !restored else { return }
        restored = true
        do {
            if let book = try await store.loadBook() {
                install(book, position: await store.loadPosition(for: book))
            }
        } catch {
            errorMessage = "The saved EPUB could not be reopened. Import it again."
        }
    }

    func open(_ url: URL) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            let next = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try EPUB.open(url)
            }.value
            try await store.saveBook(next)
            let saved = await store.loadPosition(for: next)
            install(next, position: saved)
            return true
        } catch let error as EPUBError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Could not save this EPUB on the device."
        }
        return false
    }

    private func install(_ book: ReaderBook, position: ReadingPosition?) {
        ready = false
        loadingBookID = nil
        pageNumber = nil
        pageCount = nil
        self.position = position
        chapterID = position?.chapterID ?? book.chapters.first?.id
        self.book = book
    }

    func prepareWebView() {
        guard let id = book?.id, id != loadingBookID else { return }
        do {
            let source = try shell()
            loadingBookID = id
            webView.loadHTMLString(source, baseURL: nil)
        } catch {
            errorMessage = "The bundled reader could not be loaded."
        }
    }

    func move(forward: Bool) async {
        await command("return await LockReader.page(forward)", arguments: ["forward": forward])
    }

    func jump(to id: String, blockIndex: Int = 0) async {
        await command("return await LockReader.jump(chapter, block)", arguments: ["chapter": id, "block": blockIndex])
    }

    func layout(vertical: Bool, fontSize: Int) async {
        let success = await command(
            "return await LockReader.layout(vertical, fontSize)",
            arguments: ["vertical": vertical, "fontSize": fontSize]
        )
        if success {
            self.vertical = vertical
            self.fontSize = fontSize
        }
    }

    @discardableResult
    private func command(_ source: String, arguments: [String: Any]) async -> Bool {
        guard ready, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            _ = try await webView.callAsyncJavaScript(source, arguments: arguments, in: nil, contentWorld: .page)
            return true
        } catch {
            errorMessage = "Could not display this page."
            return false
        }
    }

    func flushPosition() {
        guard let position else { return }
        sequence += 1
        let order = sequence
        Task {
            do {
                try await store.save(position, sequence: order)
            } catch {
                errorMessage = "Could not save the reading position."
            }
        }
    }

    fileprivate func receive(_ message: WKScriptMessage) -> (Any?, String?) {
        guard let book, message.frameInfo.isMainFrame else { return (nil, "Invalid reader request") }
        if message.name == "chapter", let index = message.body as? Int,
           book.chapters.indices.contains(index) {
            return (book.chapters[index].html, nil)
        }
        if message.name == "reader", let body = message.body as? [String: Any],
           body["type"] as? String == "page", let page = body["page"] as? Int,
           let total = body["total"] as? Int, page > 0, total >= page {
            pageNumber = page
            pageCount = total
            return (true, nil)
        }
        if message.name == "reader", let body = message.body as? [String: Any],
           body["type"] as? String == "position",
           let raw = body["position"] as? [String: Any],
           raw["bookID"] as? String == book.id,
           let id = raw["chapterID"] as? String,
           let block = raw["blockIndex"] as? Int, block >= 0,
           let chapter = book.chapters.first(where: { $0.id == id }), block < chapter.blockCount,
           let offset = raw["charOffset"] as? Int, offset >= 0 {
            position = ReadingPosition(bookID: book.id, chapterID: id, blockIndex: block, charOffset: offset)
            chapterID = id
            flushPosition()
            return (true, nil)
        }
        return (nil, "Invalid reader request")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let book, book.id == loadingBookID, !ready else { return }
        let options: [String: Any] = [
            "bookID": book.id, "chapters": book.chapters.map(\.id),
            "vertical": vertical, "fontSize": fontSize
        ]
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
                if self.book?.id == book.id { ready = true }
            } catch {
                errorMessage = "This chapter could not be opened by the reader."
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

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        loadingBookID = nil
        errorMessage = "The reader closed unexpectedly. Reopen the chapter to continue."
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
        let foliate = raw.replacingOccurrences(of: "export class Paginator", with: "class Paginator")
            .replacingOccurrences(of: "allow-same-origin allow-scripts", with: "allow-same-origin")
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
              html, body { overflow: hidden; background: white; }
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
        let response = owner?.receive(message) ?? (nil, "Reader unavailable")
        replyHandler(response.0, response.1)
    }
}
