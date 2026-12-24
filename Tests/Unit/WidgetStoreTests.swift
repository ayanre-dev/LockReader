import Foundation
import XCTest
@testable import LockReader

final class WidgetStoreTests: XCTestCase {
    func testResolutionPrefersConfiguredThenAlternateThenProfile() {
        let container = URL(fileURLWithPath: "/test-container")
        let ordered = [WidgetStore.configuredGroup, "group.alternate", "group.profile"]

        for (index, expected) in ordered.enumerated() {
            var attempted: [String] = []
            var readProfile = false
            let result = WidgetStore.firstContainer(
                alternateGroups: ["group.alternate"],
                profileGroups: {
                    readProfile = true
                    return ["group.profile"]
                },
                lookup: {
                    attempted.append($0)
                    return $0 == expected ? container : nil
                }
            )
            XCTAssertEqual(result, container)
            XCTAssertEqual(attempted, Array(ordered.prefix(index + 1)))
            XCTAssertEqual(readProfile, index == 2)
        }
        XCTAssertNil(WidgetStore.firstContainer(
            alternateGroups: ["group.alternate"],
            profileGroups: { ["group.profile"] },
            lookup: { _ in nil }
        ))
    }

    func testProfileGroupsIgnoreUnrecognizedData() throws {
        let groups = ["group.profile"]
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["Entitlements": ["com.apple.security.application-groups": groups]],
            format: .xml,
            options: 0
        )
        XCTAssertEqual(WidgetStore.groups(inProfile: Data([0, 1]) + plist + Data([0, 1])), groups)
        XCTAssertEqual(WidgetStore.groups(inProfile: Data([0, 1])), [])
    }

    func testWidgetTextPersistsAcrossStoreInstances() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = WidgetStore(container: directory)
        XCTAssertNil(try store.read())
        XCTAssertEqual(WidgetStore.appStatus(store: store), "App Group: awaiting widget refresh")
        XCTAssertEqual(WidgetStore.appStatus(store: nil), "App Group: unavailable for this install")
        XCTAssertTrue(try store.publish(.second))
        XCTAssertFalse(try store.publish(.second))
        let reopened = WidgetStore(container: directory)
        XCTAssertEqual(try reopened.read(), .second)
        XCTAssertEqual(WidgetStore.appStatus(store: store), "App Group: awaiting widget refresh")
        try reopened.confirmWidgetRead()
        XCTAssertEqual(WidgetStore.appStatus(store: store), "App Group: working")
        XCTAssertTrue(try store.publish(.first))
        XCTAssertEqual(try reopened.read(), .first)
    }
}
