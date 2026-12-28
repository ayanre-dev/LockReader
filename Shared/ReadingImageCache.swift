import Foundation

struct ReadingImageCache {
    enum Failure: LocalizedError {
        case unavailable

        var errorDescription: String? { "Could not show the illustration." }
    }

    let group: ReadingImageGroup
    private let maximumBytes = 1280 * 1024
    private let keptFiles = 8

    func write(_ data: Data) throws -> UUID {
        guard (1...maximumBytes).contains(data.count), let group = self.group.groupDirectories.first else {
            throw Failure.unavailable
        }
        let folder = folder(in: group)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw Failure.unavailable
        }
        let id = UUID()
        let url = file(id, in: folder)
        try data.write(to: url, options: .atomic)
        prune(folder, keeping: url, files: files)
        return id
    }

    func read(_ id: UUID) -> Data? {
        for group in group.groupDirectories {
            let url = file(id, in: folder(in: group))
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false,
                  let size = values.fileSize, (1...maximumBytes).contains(size),
                  let data = try? Data(contentsOf: url), data.count <= maximumBytes else { continue }
            return data
        }
        return nil
    }

    private func folder(in group: URL) -> URL {
        group.appendingPathComponent("Library/Caches/LockReaderLiveImages-v1", isDirectory: true)
    }

    private func file(_ id: UUID, in folder: URL) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension("png")
    }

    private func prune(_ folder: URL, keeping current: URL, files: FileManager) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let entries = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        let old = entries.compactMap { url -> (URL, Date)? in
            guard url.path != current.path, url.pathExtension == "png",
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink == false,
                  let date = values.contentModificationDate else { return nil }
            return (url, date)
        }.sorted { $0.1 > $1.1 }
        for (url, _) in old.dropFirst(keptFiles - 1) {
            do { try files.removeItem(at: url) }
            catch { continue } // Try again on the next write.
        }
    }
}
