import Foundation

enum SampleText: String, Codable {
    case first = "Sample A"
    case second = "Sample B"

    var next: Self { self == .first ? .second : .first }
}

struct WidgetStore {
    static let kind = "LockReaderSpike"
    static let configuredGroup = "group.org.lockreader.spike"
    private static let groupEntitlement = "com.apple.security.application-groups"

    let container: URL

    static func resolve(in bundle: Bundle = .main) -> Self? {
        let alternateGroups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let container = firstContainer(
            alternateGroups: alternateGroups,
            profileGroups: {
                guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
                      let data = try? Data(contentsOf: url) else { return [] }
                return groups(inProfile: data)
            },
            lookup: { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        )
        return container.map { Self(container: $0) }
    }

    static func firstContainer(
        alternateGroups: [String],
        profileGroups: () -> [String],
        lookup: (String) -> URL?
    ) -> URL? {
        for group in [configuredGroup] + alternateGroups {
            if let url = lookup(group) { return url }
        }
        for group in profileGroups() {
            if let url = lookup(group) { return url }
        }
        return nil
    }

    // A profile can contain an XML plist. Use its group IDs only as lookup hints.
    // The system decides which containers this process can access.
    static func groups(inProfile data: Data) -> [String] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(
                of: Data("</plist>".utf8),
                in: start.lowerBound..<data.endIndex
              ),
              let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound),
                options: [],
                format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements[groupEntitlement] as? [String] ?? []
    }

    private var file: URL { container.appendingPathComponent("widget-sample.json") }

    func read() throws -> SampleText? {
        do {
            return try JSONDecoder().decode(SampleText.self, from: Data(contentsOf: file))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == NSFileReadNoSuchFileError {
            return nil
        }
    }

    func advance() throws {
        let next = try (read() ?? .first).next
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
    }

    static func appStatus(store: Self?) -> String {
        guard let store else { return "App Group: unavailable for this install" }
        do {
            if let text = try store.read() {
                return "App Group: working (widget wrote \(text.rawValue))"
            }
            return "App Group: awaiting widget button press"
        } catch {
            return "App Group: could not read widget text"
        }
    }
}
