import Foundation

struct AppGroupProbe {
    enum Surface { case app, activity }

    enum Failure: LocalizedError, Equatable {
        case unavailable, cannotWrite

        var errorDescription: String? {
            switch self {
            case .unavailable: "App Group: unavailable in the app."
            case .cannotWrite: "App Group: could not write the check file."
            }
        }
    }

    enum Result: Equatable {
        case shared, notShared, unavailable

        var message: String {
            switch self {
            case .shared: "App Group: shared"
            case .notShared: "App Group: not shared"
            case .unavailable: "App Group: unavailable"
            }
        }
    }

    private struct Marker: Codable {
        var version = 1
        let challenge: UUID
    }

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

    func write(_ challenge: UUID) throws {
        guard let directory = groupDirectories.first else { throw Failure.unavailable }
        let url = markerURL(in: directory)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Marker(challenge: challenge))
            try data.write(to: url, options: .atomic)
        } catch {
            throw Failure.cannotWrite
        }
    }

    func check(_ challenge: UUID) -> Result {
        let directories = groupDirectories
        guard !directories.isEmpty else { return .unavailable }
        for directory in directories {
            let url = markerURL(in: directory)
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...512).contains(size),
                  let data = try? Data(contentsOf: url),
                  let marker = try? JSONDecoder().decode(Marker.self, from: data),
                  marker.version == 1, marker.challenge == challenge else { continue }
            return .shared
        }
        return .notShared
    }

    private func markerURL(in directory: URL) -> URL {
        directory.appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent("LockReader-AppGroupProbe.json")
    }
}
