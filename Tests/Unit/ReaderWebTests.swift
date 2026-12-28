import ReaderCore
import UIKit
import WebKit
import XCTest
@testable import LockReader

final class ReaderWebTests: XCTestCase {
    @MainActor private static var didWarmUpWebKit = false

    override func setUp() async throws {
        try await super.setUp()
        try await warmUpWebKit()
    }

    @MainActor
    func testIllustratedEPUBLoadTimings() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try EPUBTests.fixture("M2-Illustrated")
        let reader = ReaderController(directory: directory)
        let importStarted = ProcessInfo.processInfo.systemUptime
        let imported = await reader.open(fixture)
        let importTime = ProcessInfo.processInfo.systemUptime - importStarted
        print(String(format: "EPUB_TIMING import=%.3fs", importTime))
        XCTAssertTrue(imported)
        let book = try XCTUnwrap(reader.book)
        let last = try XCTUnwrap(book.chapters.last)
        XCTAssertEqual(book.chapters.count, 64)
        let window = try show(reader, makeKey: true)
        defer { window.isHidden = true }
        try await prepareInitialWebView(reader, checkpoint: "import-first-page")
        let firstReadable = ProcessInfo.processInfo.systemUptime - importStarted
        print(String(format: "EPUB_TIMING firstReadable=%.3fs", firstReadable))
        let importedPage = try await inspect(reader)
        XCTAssertEqual(importedPage["imageLoaded"] as? Bool, true)

        var start = ProcessInfo.processInfo.systemUptime
        let selected = await reader.select(book.id)
        XCTAssertTrue(selected)
        reader.prepareWebView()
        try await waitFor("reselect-first-page") { reader.ready }
        let bookTime = ProcessInfo.processInfo.systemUptime - start
        let firstPage = try await inspect(reader)
        XCTAssertEqual(firstPage["imageLoaded"] as? Bool, true)
        reader.setReaderVisible(true)
        defer { reader.setReaderVisible(false) }

        start = ProcessInfo.processInfo.systemUptime
        await reader.jump(to: last.id)
        let chapterTime = ProcessInfo.processInfo.systemUptime - start
        let lastPage = try await inspect(reader)
        XCTAssertEqual((lastPage["position"] as? [String: Any])?["chapterID"] as? String, last.id)
        XCTAssertEqual(lastPage["imageLoaded"] as? Bool, true)
        await reader.saveCurrentPosition()
        window.isHidden = true

        start = ProcessInfo.processInfo.systemUptime
        let reopened = ReaderController(directory: directory)
        let resumed = await reopened.restore()
        XCTAssertTrue(resumed)
        let restoredWindow = try show(reopened, makeKey: true)
        defer { restoredWindow.isHidden = true }
        reopened.prepareWebView()
        try await waitFor("relaunch-saved-page") { reopened.ready }
        let restoreTime = ProcessInfo.processInfo.systemUptime - start
        let restored = try await inspect(reopened)
        XCTAssertEqual((restored["position"] as? [String: Any])?["chapterID"] as? String, last.id)
        XCTAssertEqual(restored["imageLoaded"] as? Bool, true)
        print(String(format: "EPUB_TIMING import=%.3fs firstReadable=%.3fs book=%.3fs chapter=%.3fs restore=%.3fs",
                     importTime, firstReadable, bookTime, chapterTime, restoreTime))
    }

    @MainActor
    func testFoliateOnIOSPagesVerticallyAndRestoresAnchorAfterReflow() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = ReaderController(directory: directory)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.frame = CGRect(x: 0, y: 0, width: 385, height: 620)
        host.view.addSubview(reader.webView)
        reader.webView.frame = CGRect(x: 0, y: 0, width: 385, height: 620)
        window.isHidden = false
        defer { window.isHidden = true }

        let opened = await reader.open(try EPUBTests.fixture("Japanese-Small"))
        XCTAssertTrue(opened)
        try await prepareInitialWebView(reader) { reader.ready || reader.errorMessage != nil }
        guard reader.ready else {
            XCTFail(reader.errorMessage ?? "Foliate did not finish opening the chapter.")
            return
        }
        let before = try await inspect(reader)
        XCTAssertEqual(before["writingMode"] as? String, "vertical-rl")
        XCTAssertGreaterThan(before["pages"] as? Int ?? 0, 3)
        XCTAssertEqual(reader.pageNumber, 1)
        XCTAssertEqual(reader.pageCount, (before["pages"] as? Int ?? 0) - 2)
        XCTAssertGreaterThan(before["rubies"] as? Int ?? 0, 0)
        XCTAssertEqual(before["imageLoaded"] as? Bool, true)
        XCTAssertTrue(before["badScript"] is NSNull)
        XCTAssertEqual(before["frameCount"] as? Int, 1)

        await reader.move(forward: true)
        let after = try await inspect(reader)
        XCTAssertGreaterThan(after["page"] as? Int ?? 0, before["page"] as? Int ?? 0)
        XCTAssertEqual(reader.pageNumber, 2)
        let anchor = try XCTUnwrap(after["position"] as? NSDictionary)
        XCTAssertNotEqual(anchor, before["position"] as? NSDictionary)

        await reader.layout(vertical: false, fontSize: 26)
        let reflow = try await inspect(reader)
        XCTAssertEqual(reflow["writingMode"] as? String, "horizontal-tb")
        XCTAssertEqual(reflow["position"] as? NSDictionary, anchor)
        await reader.jump(to: "ch3")
        let jump = try await inspect(reader)
        XCTAssertEqual((jump["position"] as? [String: Any])?["chapterID"] as? String, "ch3")
        XCTAssertEqual(jump["frameCount"] as? Int, 1)
        let link = try XCTUnwrap(reader.book?.chapterLinks.last)
        await reader.jump(to: link.chapterID, blockIndex: link.blockIndex)
        let section = try await inspect(reader)
        XCTAssertEqual((section["position"] as? [String: Any])?["chapterID"] as? String, link.chapterID)
        XCTAssertEqual((section["position"] as? [String: Any])?["blockIndex"] as? Int, link.blockIndex)
    }

    @MainActor
    func testSavedGlyphIsVisibleAfterDelayedReflowAndReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = ReaderController(directory: directory)
        let window = try show(reader)
        defer { window.isHidden = true }
        let opened = await reader.open(try EPUBTests.fixture("Reader-Review"))
        XCTAssertTrue(opened)
        try await prepareInitialWebView(reader)
        let view = try await inspect(reader)
        XCTAssertEqual(view["imageLoaded"] as? Bool, true)

        let location = ReadingPosition(bookID: try XCTUnwrap(reader.book?.id),
                                       chapterID: "ch1", blockIndex: 44, charOffset: 0)
        await reader.jump(to: location.chapterID, blockIndex: location.blockIndex)
        let original = try await visibleCharacter(reader, location)
        XCTAssertEqual(original, "段")

        await reader.layout(vertical: false, fontSize: 28)
        try await Task.sleep(for: .milliseconds(500))
        let reflowed = try await visibleCharacter(reader, location)
        XCTAssertEqual(reflowed, original)

        let store = ReadingStore(directory: directory)
        let book = try XCTUnwrap(reader.book)
        for _ in 0..<30 {
            if await store.loadPosition(for: book) == location { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let saved = await store.loadPosition(for: book)
        XCTAssertEqual(saved, location)

        window.isHidden = true
        let relaunched = ReaderController(directory: directory)
        let newWindow = try show(relaunched)
        defer { newWindow.isHidden = true }
        await relaunched.restore()
        relaunched.prepareWebView()
        try await waitFor { relaunched.ready }
        try await Task.sleep(for: .milliseconds(500))
        let reopened = try await visibleCharacter(relaunched, location)
        XCTAssertEqual(reopened, original)

        // The probe must reject an offscreen glyph, even in the same chapter.
        await relaunched.jump(to: location.chapterID)
        let offscreen = try await visibleCharacter(relaunched, location)
        XCTAssertNil(offscreen)
    }

    @MainActor
    func testRetryAfterChapterFailureAndProcessTermination() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var failures = Set(["ch1", "ch2"])
        let reader = ReaderController(directory: directory, chapterHTML: { chapter in
            if failures.remove(chapter.id) != nil {
                return nil
            }
            return chapter.html
        })
        let window = try show(reader)
        defer { window.isHidden = true }
        let opened = await reader.open(try EPUBTests.fixture("Reader-Review"))
        XCTAssertTrue(opened)
        try await prepareInitialWebView(reader) { reader.canRetry }
        XCTAssertFalse(reader.ready)

        reader.prepareWebView()
        try await waitFor { reader.ready }
        await reader.jump(to: "ch2")
        XCTAssertTrue(reader.canRetry)
        XCTAssertEqual(reader.chapterID, "ch1")

        reader.prepareWebView()
        try await waitFor { reader.ready }
        await reader.jump(to: "ch2")
        XCTAssertEqual(reader.chapterID, "ch2")

        reader.webViewWebContentProcessDidTerminate(reader.webView)
        XCTAssertTrue(reader.canRetry)
        XCTAssertFalse(reader.ready)

        reader.prepareWebView()
        try await waitFor { reader.ready }
        let view = try await inspect(reader)
        XCTAssertEqual(view["writingMode"] as? String, "vertical-rl")
    }

    @MainActor
    func testFontSizeStepsUpdateParagraphsAndKeepTheVisibleAnchor() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = ReaderController(directory: directory)
        let window = try show(reader)
        defer { window.isHidden = true }
        let opened = await reader.open(try EPUBTests.fixture("Reader-Review"))
        XCTAssertTrue(opened)
        try await prepareInitialWebView(reader)

        let location = ReadingPosition(bookID: try XCTUnwrap(reader.book?.id),
                                       chapterID: "ch1", blockIndex: 44, charOffset: 0)
        await reader.jump(to: location.chapterID, blockIndex: location.blockIndex)
        let sizes = Array(stride(from: 36, through: 14, by: -2)) + Array(stride(from: 16, through: 36, by: 2))
        for vertical in [true, false] {
            for size in sizes {
                await reader.layout(vertical: vertical, fontSize: size)
                let result = try await reader.webView.callAsyncJavaScript(
                    """
                    const doc = document.querySelector("foliate-paginator").getContents()[0].doc;
                    const vertical = doc.defaultView.getComputedStyle(doc.body).writingMode === "vertical-rl";
                    const paragraphs = doc.querySelectorAll('[data-block="4"], [data-block="16"], [data-block="29"]');
                    return Array.from(paragraphs, paragraph => {
                        const range = doc.createRange();
                        range.setStart(paragraph.firstChild, 0);
                        range.setEnd(paragraph.firstChild, 2);
                        const rect = range.getBoundingClientRect();
                        return [parseFloat(doc.defaultView.getComputedStyle(paragraph).fontSize),
                                (vertical ? rect.height : rect.width) / 2];
                    });
                    """, arguments: [:], in: nil, contentWorld: .page
                )
                let metrics = try XCTUnwrap(result as? [[Double]])
                XCTAssertEqual(metrics.count, 3)
                for metric in metrics {
                    XCTAssertEqual(metric[0], Double(size), accuracy: 0.1, "CSS size at \(size), vertical=\(vertical)")
                    XCTAssertEqual(metric[1], Double(size), accuracy: 1, "Rendered glyph advance at \(size), vertical=\(vertical)")
                }
                let glyph = try await visibleCharacter(reader, location)
                XCTAssertEqual(glyph, "\u{6BB5}", "Saved glyph at \(size), vertical=\(vertical)")
            }
        }
    }

    @MainActor
    func testCopyExcludesRubyAndSelectionSuppressesSwipe() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = ReaderController(directory: directory)
        let window = try show(reader)
        defer { window.isHidden = true }
        let opened = await reader.open(try EPUBTests.fixture("Reader-Review"))
        XCTAssertTrue(opened)
        try await prepareInitialWebView(reader)

        let initialPage = try XCTUnwrap(reader.pageNumber)
        let selection = try await reader.webView.callAsyncJavaScript(
            """
            const doc = document.querySelector("foliate-paginator").getContents()[0].doc;
            const ruby = doc.querySelector("ruby");
            const range = doc.createRange();
            range.selectNodeContents(ruby);
            const selection = doc.getSelection();
            selection.removeAllRanges();
            selection.addRange(range);
            selection.extend(ruby.nextSibling, ruby.nextSibling.length);
            return [selection.toString(), LockReader.selectedText(),
                    doc.defaultView.getComputedStyle(ruby.querySelector("rt"), "::before").content,
                    doc.defaultView.frameElement.sandbox.contains("allow-scripts")];
            """, arguments: [:], in: nil, contentWorld: .page
        )
        let values = try XCTUnwrap(selection as? [Any])
        XCTAssertEqual(values.count, 4)
        XCTAssertEqual(values.first as? String, "青空を見上げた。")
        XCTAssertEqual(values.dropFirst().first as? String, "青空を見上げた。")
        XCTAssertTrue((values.dropFirst(2).first as? String)?.contains("あおぞら") == true)
        XCTAssertEqual(values.last as? Bool, false)

        await reader.moveFromGesture(forward: true)
        XCTAssertEqual(reader.pageNumber, initialPage)

        _ = try await reader.webView.callAsyncJavaScript(
            """
            document.querySelector("foliate-paginator").getContents()[0].doc.getSelection().removeAllRanges();
            """, arguments: [:], in: nil, contentWorld: .page
        )
        await reader.moveFromGesture(forward: true)
        try await waitFor { reader.pageNumber == initialPage + 1 }
    }

    @MainActor
    func testSearchJumpsToVisibleTextAndSettingsPersistInWebKit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = ReaderController(directory: directory)
        let window = try show(reader)
        defer { window.isHidden = true }
        let opened = await reader.open(try EPUBTests.fixture("M2-Illustrated"))
        XCTAssertTrue(opened)
        try await prepareInitialWebView(reader)
        let results = try await reader.search("探索語")
        let target = try XCTUnwrap(results.first?.position)
        await reader.jump(to: target.chapterID, blockIndex: target.blockIndex, charOffset: target.charOffset)
        let initial = try await visibleCharacter(reader, target)
        XCTAssertEqual(initial, "探")

        var settings = ReaderSettings()
        settings.vertical = false
        settings.fontSize = 24
        settings.font = "Gothic"
        settings.spacing = 2.2
        settings.theme = .black
        await reader.layout(settings)
        await reader.saveCurrentPosition()

        let relaunched = ReaderController(directory: directory)
        let nextWindow = try show(relaunched)
        defer { nextWindow.isHidden = true }
        await relaunched.restore()
        relaunched.prepareWebView()
        try await waitFor { relaunched.ready }
        let glyph = try await visibleCharacter(relaunched, target)
        XCTAssertEqual(glyph, "探")
        let result = try await relaunched.webView.callAsyncJavaScript("""
            const doc = document.querySelector("foliate-paginator").getContents()[0].doc;
            const computed = doc.defaultView.getComputedStyle(doc.body);
            const dot = doc.defaultView.getComputedStyle(doc.querySelector(".lr-emphasis"));
            const number = doc.defaultView.getComputedStyle(doc.querySelector(".lr-sideways"));
            const character = doc.querySelector(".lr-character");
            return { size: computed.fontSize, font: computed.fontFamily, direction: computed.writingMode,
                     lineHeight: parseFloat(computed.lineHeight), background: computed.backgroundColor,
                     emphasis: dot.getPropertyValue("text-emphasis-style"),
                     orientation: number.textOrientation, image: character.naturalWidth > 0 };
            """, arguments: [:], in: nil, contentWorld: .page)
        let styles = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(styles["size"] as? String, "24px")
        XCTAssertEqual(styles["font"] as? String, "sans-serif")
        XCTAssertEqual(styles["direction"] as? String, "horizontal-tb")
        XCTAssertEqual(try XCTUnwrap(styles["lineHeight"] as? Double), 52.8, accuracy: 0.2)
        XCTAssertEqual(styles["background"] as? String, "rgb(23, 23, 23)")
        // WebKit omits the default filled keyword from this computed value.
        XCTAssertEqual(styles["emphasis"] as? String, "dot")
        XCTAssertEqual(styles["orientation"] as? String, "sideways")
        XCTAssertEqual(styles["image"] as? Bool, true)
    }
    @MainActor
    func testThemeChangesChapterColorsWithoutReplacingThePage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = ReaderController(directory: directory)
        let imported = await reader.open(try EPUBTests.fixture("Japanese-Small"))
        XCTAssertTrue(imported)
        let window = try show(reader, makeKey: true)
        defer { window.isHidden = true }
        try await prepareInitialWebView(reader, checkpoint: "opening theme test")

        let initial = try await inspect(reader)
        _ = try await reader.webView.callAsyncJavaScript("""
            document.querySelector("foliate-paginator").getContents()[0].doc.documentElement.dataset.testPage = "same";
            """, arguments: [:], in: nil, contentWorld: .page)
        for (theme, paper, ink, selection) in [
            (ReaderTheme.black, "rgb(23, 23, 23)", "rgb(237, 237, 237)", "rgb(190, 190, 190)"),
            (.white, "rgb(255, 255, 255)", "rgb(23, 23, 23)", "rgb(214, 214, 214)"),
            (.sepia, "rgb(243, 231, 208)", "rgb(53, 39, 28)", "rgb(215, 188, 148)")
        ] {
            await reader.setTheme(theme)
            let result = try await reader.webView.callAsyncJavaScript("""
                const doc = document.querySelector("foliate-paginator").getContents()[0].doc;
                const style = doc.defaultView.getComputedStyle(doc.body);
                const selection = doc.defaultView.getComputedStyle(doc.body, "::selection");
                return [style.backgroundColor, style.color, style.caretColor, selection.backgroundColor,
                        doc.documentElement.dataset.testPage];
                """, arguments: [:], in: nil, contentWorld: .page)
            let values = try XCTUnwrap(result as? [String])
            XCTAssertEqual(values, [paper, ink, ink, selection, "same"])
            let after = try await inspect(reader)
            XCTAssertEqual(after["page"] as? Int, initial["page"] as? Int)
            XCTAssertEqual(after["pages"] as? Int, initial["pages"] as? Int)
        }
    }

    @MainActor
    private func show(_ reader: ReaderController, makeKey: Bool = false) throws -> UIWindow {
        try show(reader.webView, makeKey: makeKey)
    }

    @MainActor
    private func show(_ webView: WKWebView, makeKey: Bool) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 385, height: 620)
        let host = UIViewController()
        window.rootViewController = host
        host.view.addSubview(webView)
        webView.frame = window.bounds
        if makeKey { window.makeKeyAndVisible() } else { window.isHidden = false }
        return window
    }

    @MainActor
    private func warmUpWebKit() async throws {
        guard !Self.didWarmUpWebKit else { return }
        Self.didWarmUpWebKit = true
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let window = try show(webView, makeKey: false)
        defer { window.isHidden = true }

        let started = ProcessInfo.processInfo.systemUptime
        let navigation = webView.loadHTMLString("<!doctype html><p>WebKit warm-up</p>", baseURL: nil)
        defer { logInitialLoad("warm-up", started: started, webView: webView) }
        if navigation != nil {
            try await pollInitialLoad(started: started) { !webView.isLoading && webView.estimatedProgress >= 1 }
        }
    }

    @MainActor
    private func prepareInitialWebView(
        _ reader: ReaderController, checkpoint: String = #function, until: (() -> Bool)? = nil
    ) async throws {
        let finished = until ?? { reader.ready }
        let started = ProcessInfo.processInfo.systemUptime
        reader.prepareWebView()
        defer {
            logInitialLoad(checkpoint, started: started, webView: reader.webView,
                           ready: reader.ready, error: reader.errorMessage)
        }
        try await pollInitialLoad(started: started) { finished() || reader.errorMessage != nil }
        guard finished() else { throw ReaderStateTimeout(checkpoint: "\(checkpoint) initial web view load") }
    }

    @MainActor
    private func pollInitialLoad(started: TimeInterval, until finished: () -> Bool) async throws {
        while !finished() && ProcessInfo.processInfo.systemUptime - started < 60 {
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @MainActor
    private func logInitialLoad(_ checkpoint: String, started: TimeInterval, webView: WKWebView,
                                ready: Bool? = nil, error: String? = nil) {
        let elapsed = String(format: "%.3fs", ProcessInfo.processInfo.systemUptime - started)
        let webViewFinished = !webView.isLoading && webView.estimatedProgress >= 1
        print("WEBKIT_INITIAL_LOAD \(checkpoint) wait=\(elapsed) webViewFinished=\(webViewFinished) "
              + "isLoading=\(webView.isLoading) progress=\(webView.estimatedProgress) "
              + "readerReady=\(ready.map { String($0) } ?? "n/a") readerError=\(error ?? "none")")
    }

    @MainActor
    private func waitFor(_ checkpoint: String = "reader state", _ condition: () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ReaderStateTimeout(checkpoint: checkpoint)
    }

    private struct ReaderStateTimeout: LocalizedError {
        let checkpoint: String
        var errorDescription: String? { "Timed out waiting for \(checkpoint)." }
    }

    @MainActor
    private func visibleCharacter(_ reader: ReaderController, _ position: ReadingPosition) async throws -> String? {
        try await reader.webView.callAsyncJavaScript(
            "return LockReader.visibleCharacter(location)",
            arguments: ["location": [
                "chapterID": position.chapterID, "blockIndex": position.blockIndex,
                "charOffset": position.charOffset
            ]],
            in: nil, contentWorld: .page
        ) as? String
    }

    @MainActor
    private func inspect(_ reader: ReaderController) async throws -> [String: Any] {
        let value = try await reader.webView.callAsyncJavaScript(
            "return LockReader.inspect()", arguments: [:], in: nil, contentWorld: .page
        )
        return try XCTUnwrap(value as? [String: Any])
    }
}
