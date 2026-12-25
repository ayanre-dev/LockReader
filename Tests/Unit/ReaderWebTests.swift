import ReaderCore
import UIKit
import WebKit
import XCTest
@testable import LockReader

final class ReaderWebTests: XCTestCase {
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
        reader.prepareWebView()
        for _ in 0..<100 where !reader.ready && reader.errorMessage == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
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
        reader.prepareWebView()
        try await waitFor { reader.ready }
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
        reader.prepareWebView()
        try await waitFor { reader.canRetry }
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
        reader.prepareWebView()
        try await waitFor { reader.ready }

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
        reader.prepareWebView()
        try await waitFor { reader.ready }

        let initialPage = try XCTUnwrap(reader.pageNumber)
        let copied = try await reader.webView.callAsyncJavaScript(
            """
            const doc = document.querySelector("foliate-paginator").getContents()[0].doc;
            const ruby = doc.querySelector("ruby");
            const range = doc.createRange();
            range.selectNodeContents(ruby);
            const selection = doc.getSelection();
            selection.removeAllRanges();
            selection.addRange(range);
            selection.extend(ruby.nextSibling, ruby.nextSibling.length);
            const clipboard = new doc.defaultView.DataTransfer();
            const event = new doc.defaultView.ClipboardEvent("copy", {
                bubbles: true, cancelable: true, clipboardData: clipboard
            });
            ruby.dispatchEvent(event);
            return [clipboard.getData("text/plain"), event.defaultPrevented,
                    doc.defaultView.frameElement.sandbox.contains("allow-scripts")];
            """, arguments: [:], in: nil, contentWorld: .page
        )
        let result = try XCTUnwrap(copied as? [Any])
        XCTAssertEqual(result[0] as? String, "青空を見上げた。")
        XCTAssertEqual(result[1] as? Bool, true)
        XCTAssertEqual(result[2] as? Bool, false)

        let retained = try await swipe(reader, clearSelection: false)
        XCTAssertTrue(retained)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(reader.pageNumber, initialPage)

        let cleared = try await swipe(reader, clearSelection: true)
        XCTAssertFalse(cleared)
        try await waitFor { reader.pageNumber == initialPage + 1 }
    }

    @MainActor
    private func swipe(_ reader: ReaderController, clearSelection: Bool) async throws -> Bool {
        let result = try await reader.webView.callAsyncJavaScript(
            """
            const doc = document.querySelector("foliate-paginator").getContents()[0].doc;
            if (clearSelection) doc.getSelection().removeAllRanges();
            function touch(type, x) {
                const event = new doc.defaultView.Event(type, { bubbles: true, cancelable: true });
                const point = { identifier: 1, clientX: x, clientY: 200 };
                Object.defineProperties(event, { touches: { value: type === "touchstart" ? [point] : [] },
                                                 changedTouches: { value: [point] } });
                doc.body.dispatchEvent(event);
            }
            touch("touchstart", 130);
            touch("touchend", 210);
            return !doc.getSelection().isCollapsed;
            """, arguments: ["clearSelection": clearSelection], in: nil, contentWorld: .page
        )
        return try XCTUnwrap(result as? Bool)
    }

    @MainActor
    private func show(_ reader: ReaderController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 385, height: 620)
        let host = UIViewController()
        window.rootViewController = host
        host.view.addSubview(reader.webView)
        reader.webView.frame = window.bounds
        window.makeKeyAndVisible()
        return window
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ReaderStateTimeout()
    }

    private struct ReaderStateTimeout: LocalizedError {
        var errorDescription: String? { "Timed out waiting for the reader state." }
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
