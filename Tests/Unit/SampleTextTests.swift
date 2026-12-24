import Foundation
import XCTest
@testable import LockReader

final class SampleTextTests: XCTestCase {
    func testSampleStartsAtAAndAlternatesAcrossStoreInstances() throws {
        let suite = "LockReaderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SampleText.current(in: defaults), .first)
        SampleText.advance(in: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(SampleText.current(in: reopened), .second)
        SampleText.advance(in: reopened)
        XCTAssertEqual(SampleText.current(in: defaults), .first)
    }

    func testExistingInstallSampleIsUsedByTheLiveActivity() throws {
        let suite = "LockReaderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("Sample B", forKey: "app-sample")
        let content = SpikeActivity.ContentState(sample: SampleText.current(in: defaults))
        let encoded = try JSONEncoder().encode(content)
        let decoded = try JSONDecoder().decode(SpikeActivity.ContentState.self, from: encoded)
        XCTAssertEqual(decoded.sample, .second)
    }
}
