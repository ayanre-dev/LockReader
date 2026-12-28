import Foundation

struct ReadingImageGroup {
    enum Surface { case app, activity }

    private let bundleID: String?
    private let surface: Surface
    private let container: (String) -> URL?

    init(
        bundleID: String? = Bundle.main.bundleIdentifier, surface: Surface,
        container: @escaping (String) -> URL? = {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
    ) {
        self.bundleID = bundleID
        self.surface = surface
        self.container = container
    }

    var groupIDs: [String] {
        let original = "group.org.lockreader.spike"
        guard let bundleID, !bundleID.isEmpty else { return [original] }
        // iLoader uses group.<signed app bundle ID> and preserves the extension suffix.
        let suffix = ".widget"
        let appID: String
        switch surface {
        case .app: appID = bundleID
        case .activity:
            guard bundleID.hasSuffix(suffix) else { return [original] }
            appID = String(bundleID.dropLast(suffix.count))
        }
        let signed = "group." + appID
        return signed == original ? [original] : [signed, original]
    }

    var groupDirectories: [URL] { groupIDs.compactMap(container) }
}
