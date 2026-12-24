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
    private func inspect(_ reader: ReaderController) async throws -> [String: Any] {
        let value = try await reader.webView.callAsyncJavaScript(
            "return LockReader.inspect()", arguments: [:], in: nil, contentWorld: .page
        )
        return try XCTUnwrap(value as? [String: Any])
    }
}
