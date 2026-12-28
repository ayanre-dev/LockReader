import CryptoKit
import Foundation

public enum LibraryError: LocalizedError {
    case damaged, storage, duplicate
    public var errorDescription: String? {
        switch self {
        case .damaged: "This book or its saved data is damaged. Try reopening it or import the original EPUB again."
        case .storage: "Could not update the library. Check available storage and try again."
        case .duplicate: "This EPUB is already in your library."
        }
    }
}

public struct ReaderSettings: Codable, Equatable, Sendable {
    public var vertical = true
    public var fontSize = 20
    public var spacing = 1.8
    public var font = "Mincho"
    private var dark = false
    private var chosenTheme: ReaderTheme?

    public var theme: ReaderTheme {
        get { chosenTheme ?? (dark ? .black : .white) }
        set {
            chosenTheme = newValue
            dark = newValue == .black
        }
    }

    private enum CodingKeys: String, CodingKey {
        case vertical, fontSize, spacing, font, dark, lockSessionMinutes, keepScreenAwake
        case chosenTheme = "theme"
    }
    public var lockSessionMinutes: Int?
    public var keepScreenAwake: Bool?
    public init() {}
}

public struct LibraryEntry: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let coverURL: URL?
    public let needsOriginal: Bool
    public let isReadable: Bool
}

public struct SearchHit: Identifiable, Sendable {
    public var id: ReadingPosition { position }
    public let position: ReadingPosition
    public let excerpt: String
}

public struct ReadingSession: Sendable {
    public let book: ReaderBook
    public let position: ReadingPosition?
    public let bookmarks: [ReadingPosition]
    public let owner: UUID
    public let preparedChapter: ReaderBook.Chapter?
}

public struct PreloadedChapter: Sendable {
    fileprivate let bookID: String
    fileprivate let generation: UUID
    fileprivate let index: Int
    fileprivate let chapter: ReaderBook.Chapter
}

public actor ReadingStore {
    public static let shared = ReadingStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("LockReader")
    )

    private struct Record<Value: Codable>: Codable {
        var version = 1
        let value: Value
    }
    private struct LastRead: Codable {
        let id: String?
    }
    private struct PositionRecord: Codable {
        var version = 2
        let position: ReadingPosition
        var history: LockReadingHistory?
    }
    private struct Manifest: Codable {
        let book: ReaderBook
        let generation: UUID
        let original: Bool
        let cover: String?
        // Older version-1 manifests have no index. Their chapters remain readable as-is.
        let imageSpineIndices: [Int]?
    }
    private struct LockWindow {
        let chapter: Int
        let first: ReadingPosition?
        let page: LockChapterText.Page
    }
    private let directory: URL
    private var lastSequence: [String: UInt64] = [:]
    private var owners: [String: UUID] = [:]
    private var damagedGenerations: Set<UUID> = []
    private var checkedInterruptedWrites = false
    private var selectionGeneration = UUID()
    private let fs = FileManager.default

    public init(directory: URL) { self.directory = directory }

    private var books: URL { directory.appendingPathComponent("Books") }
    private var selection: URL { directory.appendingPathComponent("last-read.json") }
    private var aozoraPick: URL { directory.appendingPathComponent("aozora-pick.json") }

    private func selectedID() throws -> String? { try readWithBackup(LastRead.self, at: selection)?.id }

    private func setSelection(_ id: String?) throws {
        let previous = try selectedID()
        guard previous != id else { return }
        try update(LastRead(id: id), at: selection)
        selectionGeneration = UUID()
    }

    private func folder(_ id: String) throws -> URL {
        guard id.utf8.count == 64, id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw LibraryError.damaged }
        return books.appendingPathComponent(id)
    }

    private nonisolated func read<T: Codable>(_ type: T.Type, at url: URL) throws -> T {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...48 * 1024 * 1024).contains(size),
              let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record<T>.self, from: data)
        else { throw LibraryError.damaged }
        guard record.version == 1 else { throw LibraryError.damaged }
        return record.value
    }

    private func write<T: Codable>(_ value: T, at url: URL) throws {
        try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Record(value: value)).write(to: url, options: .atomic)
    }

    private func backup(_ url: URL) -> URL { url.appendingPathExtension("previous") }

    private func readWithBackup<T: Codable>(_ type: T.Type, at url: URL) throws -> T? {
        guard fs.fileExists(atPath: url.path) || fs.fileExists(atPath: backup(url).path) else { return nil }
        if let good = try? read(type, at: url) { return good }
        if let good = try? read(type, at: backup(url)) { return good }
        throw LibraryError.damaged
    }

    private func update<T: Codable>(_ value: T, at url: URL) throws {
        if let previous = try readWithBackup(T.self, at: url) { try write(previous, at: backup(url)) }
        try write(value, at: url)
    }

    private func manifest(_ id: String) throws -> Manifest {
        let url = try folder(id).appendingPathComponent("manifest.json")
        guard let record = try readWithBackup(Manifest.self, at: url), record.book.id == id,
              !record.book.chapters.isEmpty else { throw LibraryError.damaged }
        return record
    }

    public func migrate() throws {
        let legacy = directory.appendingPathComponent("book.json")
        guard fs.fileExists(atPath: legacy.path) else { return }
        let book = try JSONDecoder().decode(ReaderBook.self, from: Data(contentsOf: legacy))
        let target = try folder(book.id)
        if !fs.fileExists(atPath: target.appendingPathComponent("manifest.json").path) {
            try saveBook(book)
        }
        let stored = try manifest(book.id)
        guard stored.book.chapters.map(\.id) == book.chapters.map(\.id) else { throw LibraryError.damaged }
        for index in book.chapters.indices {
            _ = try chapter(at: index, in: book.id)
        }
        let positionURL = target.appendingPathComponent("position.json")
        let oldPositions = ["position.json", "position.previous.json"]
        var valid: [PositionRecord] = []
        for name in oldPositions {
            let source = directory.appendingPathComponent(name)
            if let value = positionRecord(source, book: book) { valid.append(value) }
        }
        if valid.isEmpty, oldPositions.contains(where: {
            fs.fileExists(atPath: directory.appendingPathComponent($0).path)
        }) {
            throw LibraryError.damaged
        }
        if let first = valid.first {
            if fs.fileExists(atPath: positionURL.path) {
                guard positionRecord(positionURL, book: book) != nil else { throw LibraryError.damaged }
            } else {
                if let previous = valid.dropFirst().first {
                    let backup = target.appendingPathComponent("position.previous.json")
                    try JSONEncoder().encode(previous).write(to: backup, options: .atomic)
                    guard positionRecord(backup, book: book)?.position == previous.position else { throw LibraryError.damaged }
                }
                try JSONEncoder().encode(first).write(to: positionURL, options: .atomic)
                guard positionRecord(positionURL, book: book)?.position == first.position else { throw LibraryError.damaged }
            }
        }
        let archive = directory.appendingPathComponent("M1-backup")
        try fs.createDirectory(at: archive, withIntermediateDirectories: true)
        for name in oldPositions + ["book.json"] {
            let source = directory.appendingPathComponent(name)
            let destination = archive.appendingPathComponent(name)
            if fs.fileExists(atPath: source.path), !fs.fileExists(atPath: destination.path) {
                try fs.moveItem(at: source, to: destination)
            }
        }
    }

    public func library() throws -> [LibraryEntry] {
        try fs.createDirectory(at: books, withIntermediateDirectories: true)
        let folders = try fs.contentsOfDirectory(at: books, includingPropertiesForKeys: nil)
        let bookFolders = folders.filter { !$0.lastPathComponent.hasPrefix(".") }
        var visible = bookFolders
        if !checkedInterruptedWrites {
            for folder in folders where folder.lastPathComponent.hasPrefix(".deleted-") {
                do { try fs.removeItem(at: folder) }
                catch { continue } // Retry on the next launch.
            }
            for folder in bookFolders { cleanGenerations(in: folder) }
            visible = bookFolders.filter { fs.fileExists(atPath: $0.path) }
            checkedInterruptedWrites = true
        }
        return visible.compactMap { url -> LibraryEntry? in
                let id = url.lastPathComponent
                guard let value = try? manifest(id) else {
                    return LibraryEntry(id: id, title: "Unreadable book", coverURL: nil, needsOriginal: false, isReadable: false)
                }
                if value.book.source == .aozora, (try? isSavedAozora(id)) != true { return nil }
                let cover = value.book.source != nil
                    ? (try? generatedCover(for: value.book))
                    : value.cover.map { url.appendingPathComponent(value.generation.uuidString).appendingPathComponent($0) }
                return LibraryEntry(id: id, title: value.book.title, coverURL: cover, needsOriginal: value.book.source == nil && !value.original, isReadable: true)
            }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func generatedCover(for book: ReaderBook) throws -> URL {
        let url = try folder(book.id).appendingPathComponent(GeneratedBookCover.filename)
        if fs.fileExists(atPath: url.path) { return url }
        let author = book.source == .aozora
            ? AozoraWork.catalog.first { $0.title == book.title && $0.id == book.id }?.author
            : nil
        try GeneratedBookCover.make(title: book.title, author: author).write(to: url, options: .atomic)
        return url
    }

    private func cleanGenerations(in base: URL) {
        guard (try? folder(base.lastPathComponent).path) == base.path,
              let properties = try? base.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              properties.isDirectory == true, properties.isSymbolicLink == false,
              let children = try? fs.contentsOfDirectory(
                  at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
              ) else { return }
        let pointers = ["manifest.json", "manifest.json.previous"]
        let seen = Set(children.map { $0.lastPathComponent.lowercased() })
        if !seen.contains(pointers[0]) {
            // A backup or a previously verified generation indicates a possibly lost primary pointer.
            // Only prune an unpublished book folder when no such evidence remains.
            guard !seen.contains(pointers[1]),
                  !seen.contains("position.json"), !seen.contains("position.previous.json"),
                  !seen.contains("bookmarks.json"), !seen.contains("bookmarks.json.previous"),
                  !children.contains(where: {
                      fs.fileExists(atPath: $0.appendingPathComponent("verified.json").path)
                  }) else { return }
        }
        var retained: Set<UUID> = []
        for reference in children where pointers.contains(reference.lastPathComponent.lowercased()) {
            // A pointer that cannot be read may still refer to a generation.
            guard let record = try? read(Manifest.self, at: reference),
                  record.book.id == base.lastPathComponent,
                  !record.book.chapters.isEmpty else { return }
            retained.insert(record.generation)
        }
        for child in children {
            guard let id = UUID(uuidString: child.lastPathComponent), !retained.contains(id),
                  let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink == false else { continue }
            do { try fs.removeItem(at: child) }
            catch { continue } // Retry on the next launch or a write to this book.
        }
        if let remaining = try? fs.contentsOfDirectory(atPath: base.path), remaining.isEmpty {
            do { try fs.removeItem(at: base) }
            catch { return }
        }
    }

    public func restoreSession() throws -> ReadingSession? {
        if let saved = try readWithBackup(LastRead.self, at: selection) {
            guard let id = saved.id else { return nil }
            guard fs.fileExists(atPath: try folder(id).path) else {
                try setSelection(nil)
                return nil
            }
            return try resumeSession(id)
        }
        // Older installs have no recorded selection. A single book can be resumed unambiguously.
        let readable = try library().filter(\.isReadable)
        guard readable.count == 1, let book = readable.first else { return nil }
        return try resumeSession(book.id)
    }

    private func resumeSession(_ id: String) throws -> ReadingSession {
        let record = try manifest(id)
        let book = record.book
        let position = try checkedPosition(for: book)
        let index = position.flatMap { saved in book.chapters.firstIndex { $0.id == saved.chapterID } } ?? 0
        let prepared = try chapter(at: index, in: record)
        return try openSession(book, position: position, preparedChapter: prepared)
    }

    public func lastReadBook() throws -> ReaderBook? {
        guard let id = try readWithBackup(LastRead.self, at: selection)?.id,
              fs.fileExists(atPath: try folder(id).path) else { return nil }
        let record = try manifest(id)
        guard !damagedGenerations.contains(record.generation) else { throw LibraryError.damaged }
        _ = try checkedPosition(for: record.book)
        _ = try bookmarks(id)
        return record.book
    }

    public func loadBook() throws -> ReaderBook? {
        guard let id = try library().first?.id else { return nil }
        return try book(id)
    }

    public func book(_ id: String) throws -> ReaderBook { try manifest(id).book }

    public func openSession(_ id: String) throws -> ReadingSession {
        let book = try manifest(id).book
        return try openSession(book, position: checkedPosition(for: book), preparedChapter: nil)
    }

    private func openSession(
        _ book: ReaderBook, position: ReadingPosition?, preparedChapter: ReaderBook.Chapter?
    ) throws -> ReadingSession {
        let id = book.id
        let bookmarks = try bookmarks(id)
        try setSelection(id)
        let owner = UUID()
        owners[id] = owner
        return ReadingSession(book: book, position: position, bookmarks: bookmarks, owner: owner,
                              preparedChapter: preparedChapter)
    }

    public func refreshReaderSession(bookID: String, owner: UUID, allowBookChange: Bool = false) throws -> ReadingSession? {
        guard let selected = try selectedID() else { return nil }
        if selected != bookID { return allowBookChange ? try resumeSession(selected) : nil }
        guard owners[bookID] != owner else { return nil }
        return try resumeSession(bookID)
    }

    public struct AozoraPlan: Sendable {
        public let work: AozoraWork
        fileprivate let generation: UUID
    }

    public func aozoraPlan(expectedBookID: String? = nil) throws -> AozoraPlan? {
        let selected = try selectedID()
        if let expectedBookID, selected != expectedBookID { throw LockReadingError.bookChanged }
        if let pick = try? readWithBackup(String.self, at: aozoraPick), pick != selected,
           (try? aozoraPage(pick)) != nil { return nil }
        let cached = Set(cachedAozoraIDs())
        let next = AozoraWork.catalog.shuffled().first { work in
            let id = work.id
            return id != selected && !cached.contains(id)
        }
        return next.map { AozoraPlan(work: $0, generation: selectionGeneration) }
    }

    public func stageAozora(_ book: ReaderBook, for plan: AozoraPlan, deadline: Date? = nil) throws {
        try Task.checkCancellation()
        if let deadline, Date() >= deadline { throw LockReadingError.expired }
        guard plan.generation == selectionGeneration else { throw LockReadingError.bookChanged }
        guard book.id == plan.work.id, book.source == .aozora else { throw AozoraError.invalid }
        if (try? aozoraPage(book.id)) == nil { try saveBook(book) }
        _ = try aozoraPage(book.id)
        if (try? readWithBackup(String.self, at: aozoraPick)) != nil {
            try update(book.id, at: aozoraPick)
        } else {
            try write(book.id, at: aozoraPick)
        }
    }

    public func canShuffleAozora(excluding id: String) -> Bool {
        if let pick = try? readWithBackup(String.self, at: aozoraPick), pick != id,
           isCachedAozora(pick) { return true }
        return cachedAozoraIDs().contains { $0 != id }
    }

    public func shuffleAozora(
        expected: String?, deadline: Date? = nil, requireAozora: Bool = false
    ) throws -> LockReadingPage {
        try migrate()
        if let deadline, Date() >= deadline { throw LockReadingError.expired }
        let selected = try selectedID()
        guard selected == expected else { throw LockReadingError.bookChanged }
        if requireAozora {
            guard let selected, try manifest(selected).book.source == .aozora else {
                throw AozoraError.shuffleRequiresAozora
            }
        }
        guard let page = aozoraCandidate(excluding: selected) else { throw AozoraError.noPick }
        if let deadline, Date() >= deadline { throw LockReadingError.expired }
        try setSelection(page.position.bookID)
        if let selected { owners[selected] = nil }
        return page
    }

    @discardableResult
    public func saveAozora(bookID: String, deadline: Date? = nil) throws -> Bool {
        if let deadline, Date() >= deadline { throw LockReadingError.expired }
        let current = try lockBook(expected: bookID)
        guard current.book.source == .aozora else { throw AozoraError.notAozora }
        if try isSavedAozora(bookID) { return false }
        try update(true, at: try folder(bookID).appendingPathComponent("saved.json"))
        return true
    }

    public func isSavedAozora(_ id: String) throws -> Bool {
        try readWithBackup(Bool.self, at: folder(id).appendingPathComponent("saved.json")) ?? false
    }

    private func aozoraCandidate(excluding id: String?) -> LockReadingPage? {
        if let pick = try? readWithBackup(String.self, at: aozoraPick), pick != id,
           let page = try? aozoraPage(pick) { return page }
        for cached in cachedAozoraIDs().shuffled() where cached != id {
            if let page = try? aozoraPage(cached) { return page }
        }
        return nil
    }

    private func cachedAozoraIDs() -> [String] {
        let entries = (try? fs.contentsOfDirectory(at: books, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return entries.map(\.lastPathComponent).filter { isCachedAozora($0) }
    }

    private func isCachedAozora(_ id: String) -> Bool {
        guard let cached = try? manifest(id) else { return false }
        return cached.book.source == .aozora && !damagedGenerations.contains(cached.generation)
    }

    private func aozoraPage(_ id: String) throws -> LockReadingPage {
        let value = try manifest(id)
        guard value.book.source == .aozora else { throw AozoraError.notAozora }
        return try lockPage(in: value)
    }

    public struct AozoraArtworkPlan: Sendable {
        let work: AozoraWork
        let artwork: AozoraArtwork?
        fileprivate let selection: UUID
        fileprivate let generation: UUID
    }

    public func aozoraArtworkPlan(bookID: String) throws -> AozoraArtworkPlan? {
        guard try selectedID() == bookID else { return nil }
        let value = try manifest(bookID)
        guard value.book.source == .aozora, value.book.aozoraArtwork?.pending.isEmpty != true,
              let work = AozoraWork.catalog.first(where: { $0.title == value.book.title && $0.id == bookID })
        else { return nil }
        return AozoraArtworkPlan(work: work, artwork: value.book.aozoraArtwork,
                                 selection: selectionGeneration, generation: value.generation)
    }

    @discardableResult
    public func installAozoraArtwork(
        _ batch: AozoraArtworkBatch, for plan: AozoraArtworkPlan, deadline: Date? = nil
    ) throws -> Bool {
        try Task.checkCancellation()
        if let deadline, Date() >= deadline { throw LockReadingError.expired }
        let bookID = plan.work.id
        guard selectionGeneration == plan.selection, try selectedID() == bookID else {
            throw LockReadingError.bookChanged
        }
        let current = try manifest(bookID)
        guard current.generation == plan.generation, current.book.source == .aozora else {
            throw LockReadingError.bookChanged
        }
        guard batch.original != nil || batch.artwork.resolved != current.book.aozoraArtwork?.resolved else { return false }
        var chapters = try current.book.chapters.indices.map { try chapter(at: $0, in: current) }
        if let original = batch.original {
            guard original.id == bookID, chapters.count == original.chapters.count,
                  zip(chapters, original.chapters).allSatisfy({ pair in
                      pair.0.id == pair.1.id && pair.0.blockCount == pair.1.blockCount && pair.0.html == pair.1.html
                  }) else { throw AozoraError.invalid }
        }
        for reference in batch.artwork.references {
            guard let png = batch.images[reference.path] else { continue }
            guard chapters.indices.contains(reference.chapter) else { throw LibraryError.damaged }
            let chapter = chapters[reference.chapter]
            let html = try ChapterHTML.insertingAozoraImage(png, alt: reference.alt, in: chapter.html, block: reference.block)
            chapters[reference.chapter] = .init(id: chapter.id, title: chapter.title, html: html, blockCount: chapter.blockCount)
        }
        try saveBook(ReaderBook(id: bookID, title: current.book.title, chapters: chapters, contents: current.book.contents,
                                cover: nil, source: .aozora, aozoraArtwork: batch.artwork))
        return !batch.images.isEmpty
    }

    public func addPastedChapter(
        title: String, text: String, to bookID: String?, owner: UUID? = nil
    ) throws -> ReadingSession {
        let chapter = try PasteChapter.prepare(title: title, text: text)
        let book: ReaderBook
        if let bookID {
            guard let owner, owners[bookID] == owner, try selectedID() == bookID else {
                throw PasteChapterError.changedBook
            }
            let current = try manifest(bookID)
            guard current.book.source == .pasted else { throw PasteChapterError.changedBook }
            guard current.book.chapters.count < PasteChapter.maximumChapters else {
                throw PasteChapterError.tooManyChapters
            }
            let chapters = try current.book.chapters.indices.map { try self.chapter(at: $0, in: current) }
            book = ReaderBook(id: bookID, title: current.book.title, chapters: chapters + [chapter],
                              contents: nil, cover: nil, source: .pasted)
        } else {
            let id = SHA256.hash(data: Data("Paste:\(UUID().uuidString)".utf8))
                .map { String(format: "%02x", $0) }.joined()
            book = ReaderBook(id: id, title: chapter.title, chapters: [chapter],
                              contents: nil, cover: nil, source: .pasted)
        }
        try saveBook(book)
        return try resumeSession(book.id)
    }

    public func saveBook(_ book: ReaderBook, original: Data? = nil) throws {
        let base = try folder(book.id)
        let pointer = base.appendingPathComponent("manifest.json")
        let old = try? manifest(book.id)
        if original != nil, let old, old.original, !damagedGenerations.contains(old.generation) {
            throw LibraryError.duplicate
        }
        if let original {
            guard SHA256.hash(data: original).map({ String(format: "%02x", $0) }).joined() == book.id
            else { throw LibraryError.damaged }
        }
        guard !book.chapters.isEmpty, book.chapters.allSatisfy({ $0.blockCount > 0 }) else {
            throw LibraryError.damaged
        }
        let generation = UUID()
        let root = base.appendingPathComponent(generation.uuidString)
        defer { cleanGenerations(in: base) }
        do {
            try fs.createDirectory(at: root, withIntermediateDirectories: true)
            if let original { try original.write(to: root.appendingPathComponent("original.epub"), options: .atomic) }
            var cover: String?
            var imageSpineIndices: [Int] = []
            for (i, chapter) in book.chapters.enumerated() {
                let value = try ChapterFiles.split(chapter.html, at: root)
                try write(value, at: root.appendingPathComponent("chapter-\(i).json"))
                if !value.images.isEmpty { imageSpineIndices.append(i) }
                if cover == nil { cover = value.images.first?.file }
            }
            if let image = book.cover {
                let value = try ChapterFiles.split("<img src=\"\(image)\">", at: root)
                cover = value.images.first?.file ?? cover
            }
            let metadata = ReaderBook(id: book.id, title: book.title, chapters: book.chapters.map {
                .init(id: $0.id, title: $0.title, html: "", blockCount: $0.blockCount)
            }, contents: book.contents, cover: nil, source: book.source, aozoraArtwork: book.aozoraArtwork)
            let record = Manifest(book: metadata, generation: generation, original: original != nil,
                                  cover: cover, imageSpineIndices: imageSpineIndices)
            let candidate = root.appendingPathComponent("verified.json")
            try write(record, at: candidate)
            let verified = try read(Manifest.self, at: candidate)
            guard verified.book.id == book.id else { throw LibraryError.damaged }
            for index in book.chapters.indices {
                _ = try read(ChapterFiles.self, at: root.appendingPathComponent("chapter-\(index).json"))
            }
            if let old { try write(old, at: backup(pointer)) }
            try write(verified, at: pointer)
            if let old { damagedGenerations.remove(old.generation) }
        } catch {
            throw (error as? LibraryError) ?? LibraryError.storage
        }
    }

    public func chapter(at index: Int, in id: String, using preload: PreloadedChapter? = nil) throws -> ReaderBook.Chapter {
        let value = try manifest(id)
        if let preload, preload.bookID == id, preload.generation == value.generation, preload.index == index {
            return preload.chapter
        }
        return try chapter(at: index, in: value)
    }

    public func preloadChapter(at index: Int, in id: String) async throws -> PreloadedChapter {
        try Task.checkCancellation()
        let value = try manifest(id)
        guard value.book.chapters.indices.contains(index) else { throw LibraryError.damaged }
        let metadata = value.book.chapters[index]
        let root = try folder(id).appendingPathComponent(value.generation.uuidString)
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try self.readChapter(metadata, at: index, in: root, allowMissingImages: value.book.source == .aozora)
        }
        let chapter = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        return PreloadedChapter(bookID: id, generation: value.generation, index: index, chapter: chapter)
    }

    private func chapter(at index: Int, in value: Manifest) throws -> ReaderBook.Chapter {
        guard value.book.chapters.indices.contains(index) else { throw LibraryError.damaged }
        let chapter = value.book.chapters[index]
        let root = try folder(value.book.id).appendingPathComponent(value.generation.uuidString)
        do {
            return try readChapter(chapter, at: index, in: root, allowMissingImages: value.book.source == .aozora)
        } catch {
            damagedGenerations.insert(value.generation)
            throw LibraryError.damaged
        }
    }

    private nonisolated func readChapter(
        _ chapter: ReaderBook.Chapter, at index: Int, in root: URL, allowMissingImages: Bool
    ) throws -> ReaderBook.Chapter {
        let content = try read(ChapterFiles.self, at: root.appendingPathComponent("chapter-\(index).json"))
        return .init(id: chapter.id, title: chapter.title, html: try content.render(at: root, allowMissingImages: allowMissingImages),
                     blockCount: chapter.blockCount)
    }

    public func search(_ query: String, in id: String) throws -> [SearchHit] {
        let term = ReadingText.normalize(query)
        guard !term.isEmpty else { return [] }
        let value = try manifest(id)
        let root = try folder(id).appendingPathComponent(value.generation.uuidString)
        var hits: [SearchHit] = []
        for (i, chapter) in value.book.chapters.enumerated() {
            try Task.checkCancellation()
            let content = try read(ChapterFiles.self, at: root.appendingPathComponent("chapter-\(i).json"))
            hits += try content.search(term, book: id, chapter: chapter.id, limit: 100 - hits.count)
            if hits.count >= 100 { break }
        }
        return hits
    }

    public func delete(_ id: String) throws {
        let url = try folder(id)
        let trash = books.appendingPathComponent(".deleted-\(UUID().uuidString)")
        do { try fs.moveItem(at: url, to: trash) }
        catch { throw LibraryError.storage }
        lastSequence[id] = nil
        owners[id] = nil
        selectionGeneration = UUID()
        if (try? readWithBackup(LastRead.self, at: selection))?.id == id {
            try setSelection(nil)
        }
        // A successful rename removes the book from the library in one filesystem operation.
        // If cleanup is interrupted, retry it at the next launch.
        do { try fs.removeItem(at: trash) }
        catch { return }
    }

    public func settings() throws -> ReaderSettings {
        try readWithBackup(ReaderSettings.self, at: directory.appendingPathComponent("settings.json")) ?? ReaderSettings()
    }

    public func saveSettings(_ settings: ReaderSettings) throws {
        try update(settings, at: directory.appendingPathComponent("settings.json"))
    }

    public func bookmarks(_ id: String) throws -> [ReadingPosition] {
        try readWithBackup([ReadingPosition].self, at: folder(id).appendingPathComponent("bookmarks.json")) ?? []
    }

    public func toggleBookmark(_ position: ReadingPosition) throws -> [ReadingPosition] {
        _ = try manifest(position.bookID)
        var items = try bookmarks(position.bookID)
        if let index = items.firstIndex(of: position) { items.remove(at: index) }
        else { items.append(position) }
        try update(items, at: folder(position.bookID).appendingPathComponent("bookmarks.json"))
        return items
    }

    public func loadPosition(for book: ReaderBook) -> ReadingPosition? {
        progress(for: book)?.position
    }

    private func progress(for book: ReaderBook) -> PositionRecord? {
        guard let base = try? folder(book.id) else { return nil }
        for name in ["position.json", "position.previous.json"] {
            if let record = positionRecord(base.appendingPathComponent(name), book: book) { return record }
        }
        return nil
    }

    public func checkedPosition(for book: ReaderBook) throws -> ReadingPosition? {
        if let position = loadPosition(for: book) { return position }
        let base = try folder(book.id)
        guard !["position.json", "position.previous.json"].contains(where: {
            fs.fileExists(atPath: base.appendingPathComponent($0).path)
        }) else { throw LibraryError.damaged }
        return nil
    }

    @discardableResult
    public func save(_ position: ReadingPosition, sequence: UInt64, owner: UUID? = nil) throws -> Bool {
        if let owner, owners[position.bookID] != owner { return false }
        guard sequence > (lastSequence[position.bookID] ?? 0) else { return false }
        let manifest = try manifest(position.bookID)
        let book = manifest.book
        let current = try checkedPosition(for: book)
        if current == position {
            lastSequence[book.id] = sequence
            return false
        }
        try writeProgress(PositionRecord(position: position), in: manifest)
        lastSequence[book.id] = sequence
        return true
    }

    private func writeProgress(_ record: PositionRecord, in manifest: Manifest) throws {
        let book = manifest.book
        guard valid(record.position, in: book) else { throw LibraryError.damaged }
        let base = try folder(book.id)
        let primary = base.appendingPathComponent("position.json")
        if var previous = progress(for: book) {
            if var history = previous.history, history.past.count > LockReadingHistory.maximumPast {
                if history.replayOrigin == nil {
                    history.replayOrigin = record.history?.replayOrigin
                        ?? replayOrigin(for: history, current: previous.position, in: manifest)
                }
                history.capPast()
                previous.history = history
            }
            try JSONEncoder().encode(previous).write(to: base.appendingPathComponent("position.previous.json"), options: .atomic)
        }
        try JSONEncoder().encode(record).write(to: primary, options: .atomic)
    }

    private func positionRecord(_ url: URL, book: ReaderBook) -> PositionRecord? {
        guard let bytes = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(PositionRecord.self, from: bytes),
              [1, 2].contains(record.version), valid(record.position, in: book)
        else { return nil }
        return record
    }

    private func valid(_ position: ReadingPosition, in book: ReaderBook) -> Bool {
        guard position.bookID == book.id,
              let chapter = book.chapters.first(where: { $0.id == position.chapterID }) else { return false }
        return (0..<chapter.blockCount).contains(position.blockIndex) && position.charOffset >= 0
    }
}

extension ReadingStore {
    public func lockPage(bookID: String? = nil) throws -> LockReadingPage {
        try lockPage(in: lockBook(expected: bookID))
    }

    private func lockPage(in manifest: Manifest) throws -> LockReadingPage {
        let saved = try checkedPosition(for: manifest.book)
        let history = progress(for: manifest.book)?.history ?? LockReadingHistory()
        let window = try currentWindow(in: manifest, saved: saved, limit: history.future.last)
        return try lockPage(window, in: manifest, history: history)
    }

    public func lockImage(bookID: String, deadline: Date) throws -> LockReadingIllustration? {
        guard Date() < deadline else { throw LockReadingError.expired }
        let manifest = try lockBook(expected: bookID)
        let saved = try checkedPosition(for: manifest.book)
        let history = progress(for: manifest.book)?.history ?? LockReadingHistory()
        let window = try currentWindow(in: manifest, saved: saved, limit: history.future.last)
        let start = saved ?? window.page.start
        let origin = manifest.book.chapters.firstIndex(where: { $0.id == start.chapterID }) ?? window.chapter
        let candidates = manifest.imageSpineIndices ?? Array(manifest.book.chapters.indices)
        guard candidates.allSatisfy(manifest.book.chapters.indices.contains) else { throw LibraryError.damaged }
        let inOrder = candidates.sorted { (abs($0 - origin), $0) < (abs($1 - origin), $1) }
        var couldNotLoad = false
        var damagedAssets: Set<String> = []
        for spine in inOrder {
            guard Date() < deadline else { throw LockReadingError.expired }
            let files: ChapterFiles
            let root: URL
            let images: [Int]
            do {
                (files, root) = try lockChapterFiles(spine, in: manifest)
                if spine == origin {
                    images = try files.imagesByDistance(toBlock: start.blockIndex, charOffset: start.charOffset)
                } else {
                    // Approach earlier pages from their end and later pages from their start.
                    images = spine < origin ? Array(files.images.indices.reversed()) : Array(files.images.indices)
                }
            } catch {
                couldNotLoad = true
                continue
            }
            for index in images where files.images.indices.contains(index) {
                guard Date() < deadline else { throw LockReadingError.expired }
                let asset = files.images[index].file
                guard !damagedAssets.contains(asset) else { continue }
                let thumbnail: Data
                do {
                    let data = try files.raster(at: index, in: root)
                    thumbnail = try LockImageThumbnail.make(from: data)
                } catch {
                    damagedAssets.insert(asset)
                    couldNotLoad = true
                    continue
                }
                guard Date() < deadline else { throw LockReadingError.expired }
                return LockReadingIllustration(
                    page: try lockPage(window, in: manifest, history: history), thumbnail: thumbnail
                )
            }
        }
        guard Date() < deadline else { throw LockReadingError.expired }
        if manifest.book.source != nil,
           let cover = try? generatedCover(for: manifest.book),
           let data = try? Data(contentsOf: cover),
           let thumbnail = try? LockImageThumbnail.make(from: data) {
            guard Date() < deadline else { throw LockReadingError.expired }
            return LockReadingIllustration(
                page: try lockPage(window, in: manifest, history: history), thumbnail: thumbnail
            )
        }
        if couldNotLoad { throw LibraryError.damaged }
        return nil
    }

    /// The entire position change runs under one actor turn, including the disk commit.
    public func moveOnLockScreen(
        _ direction: LockReadingDirection, bookID: String, deadline: Date
    ) throws -> LockReadingPage {
        guard Date() < deadline else { throw LockReadingError.expired }
        let manifest = try lockBook(expected: bookID)
        let book = manifest.book
        let saved = try checkedPosition(for: book)
        var history = progress(for: book)?.history ?? LockReadingHistory()
        let current = try currentWindow(in: manifest, saved: saved, limit: history.future.last)
        if history.replayOrigin == nil {
            history.replayOrigin = replayOrigin(for: history, current: current.page.start, in: manifest)
        }
        let destination: LockWindow
        switch direction {
        case .next:
            if let forward = history.future.popLast() {
                destination = try anchoredWindow(forward, in: manifest, limit: history.future.last)
            } else {
                let next = current.page.next
                guard let found = try window(
                    in: manifest, from: current.chapter + (next == nil ? 1 : 0), cursor: next
                ) else { throw LockReadingError.end }
                destination = found
            }
            history.past.append(current.page.start)
        case .previous:
            if history.past.isEmpty {
                history.past = try rebuildPast(of: current, origin: history.replayOrigin, in: manifest)
            }
            guard let earlier = history.past.popLast() else { throw LockReadingError.beginning }
            history.future.append(current.page.start)
            destination = try anchoredWindow(earlier, in: manifest, limit: current.page.start)
        }
        history.capPast()
        let page = try lockPage(destination, in: manifest, history: history)
        guard Date() < deadline else { throw LockReadingError.expired }
        try writeProgress(PositionRecord(position: page.position, history: history), in: manifest)
        owners[book.id] = nil
        return page
    }

    private func lockBook(expected: String?) throws -> Manifest {
        try migrate()
        if let selectionRecord = try readWithBackup(LastRead.self, at: selection) {
            guard let id = selectionRecord.id else { throw LockReadingError.noBook }
            if let expected, expected != id { throw LockReadingError.bookChanged }
            guard fs.fileExists(atPath: try folder(id).path) else { throw LockReadingError.noBook }
            return try manifest(id)
        }
        let readable = try library().filter(\.isReadable)
        guard readable.count == 1, let only = readable.first else { throw LockReadingError.noBook }
        if let expected, expected != only.id { throw LockReadingError.bookChanged }
        try setSelection(only.id)
        return try manifest(only.id)
    }

    private func lockChapterFiles(_ index: Int, in manifest: Manifest) throws -> (ChapterFiles, URL) {
        guard manifest.book.chapters.indices.contains(index) else { throw LibraryError.damaged }
        let root = try folder(manifest.book.id).appendingPathComponent(manifest.generation.uuidString)
        return (try read(ChapterFiles.self, at: root.appendingPathComponent("chapter-\(index).json")), root)
    }

    private func lockChapter(_ index: Int, in manifest: Manifest) throws -> LockChapterText {
        guard manifest.book.chapters.indices.contains(index) else { throw LibraryError.damaged }
        let chapter = manifest.book.chapters[index]
        do {
            let (data, _) = try lockChapterFiles(index, in: manifest)
            let blocks = try data.textBlocks(expectedCount: chapter.blockCount)
            return LockChapterText(bookID: manifest.book.id, chapterID: chapter.id, blocks: blocks)
        } catch {
            damagedGenerations.insert(manifest.generation)
            throw LibraryError.damaged
        }
    }

    private func currentWindow(
        in manifest: Manifest, saved: ReadingPosition?, limit: ReadingPosition?
    ) throws -> LockWindow {
        let index = saved.flatMap { location in manifest.book.chapters.firstIndex { $0.id == location.chapterID } } ?? 0
        if let found = try window(in: manifest, from: index, cursor: saved, limit: limit) { return found }
        // The in-app reader can save the end of the last block or an image-only trailing chapter.
        if let saved, let earlier = try previousStart(in: manifest, from: index, before: saved) {
            return try anchoredWindow(earlier, in: manifest, limit: nil)
        }
        throw LockReadingError.noText
    }

    private func anchoredWindow(
        _ start: ReadingPosition, in manifest: Manifest, limit: ReadingPosition?
    ) throws -> LockWindow {
        guard start.bookID == manifest.book.id,
              let index = manifest.book.chapters.firstIndex(where: { $0.id == start.chapterID }) else {
            throw LibraryError.damaged
        }
        let chapter = try lockChapter(index, in: manifest)
        guard let page = try chapter.page(at: start, before: limit?.chapterID == start.chapterID ? limit : nil),
              page.start == start else { throw LibraryError.damaged }
        return LockWindow(chapter: index, first: chapter.first, page: page)
    }

    private func window(
        in manifest: Manifest, from index: Int, cursor: ReadingPosition?, limit: ReadingPosition? = nil
    ) throws -> LockWindow? {
        for ordinal in manifest.book.chapters.indices.dropFirst(index) {
            let chapter = try lockChapter(ordinal, in: manifest)
            let start = ordinal == index ? cursor ?? chapter.first : chapter.first
            if let start, let page = try chapter.page(
                at: start, before: limit?.chapterID == chapter.chapterID ? limit : nil
            ) {
                return LockWindow(chapter: ordinal, first: chapter.first, page: page)
            }
        }
        return nil
    }

    private func previousStart(
        in manifest: Manifest, from index: Int, before cursor: ReadingPosition
    ) throws -> ReadingPosition? {
        for ordinal in stride(from: index, through: 0, by: -1) {
            let chapter = try lockChapter(ordinal, in: manifest)
            if let start = try chapter.previous(before: ordinal == index ? cursor : nil) { return start }
        }
        return nil
    }

    private func rebuildPast(
        of current: LockWindow, origin: ReadingPosition?, in manifest: Manifest
    ) throws -> [ReadingPosition] {
        for index in stride(from: current.chapter, through: 0, by: -1) {
            let chapter = try lockChapter(index, in: manifest)
            let starts = try chapter.previousStarts(
                before: index == current.chapter ? current.page.start : nil,
                from: origin?.chapterID == chapter.chapterID ? origin : nil,
                keeping: LockReadingHistory.maximumPast
            )
            if !starts.isEmpty { return starts }
        }
        return []
    }

    private func replayOrigin(
        for history: LockReadingHistory, current: ReadingPosition, in manifest: Manifest
    ) -> ReadingPosition {
        // Old history can include a short page just before the original in-app anchor.
        // Find that split before trimming old records, retaining only its text coordinate.
        let starts = history.past + [current] + Array(history.future.reversed())
        var chapter: LockChapterText?
        for (earlier, later) in zip(starts, starts.dropFirst()) where earlier.chapterID == later.chapterID {
            if chapter?.chapterID != earlier.chapterID,
               let index = manifest.book.chapters.firstIndex(where: { $0.id == earlier.chapterID }) {
                chapter = try? lockChapter(index, in: manifest)
            }
            if let chapter, let page = try? chapter.page(at: earlier), page.next != later {
                return later
            }
        }
        return history.past.first ?? current
    }

    private func lockPage(
        _ window: LockWindow, in manifest: Manifest, history: LockReadingHistory
    ) throws -> LockReadingPage {
        let preferences = try settings()
        return LockReadingPage(
            position: window.page.start, title: manifest.book.title, font: preferences.font, theme: preferences.theme,
            lines: window.page.lines,
            hasPrevious: !history.past.isEmpty || window.chapter > 0 || window.first != window.page.start,
            hasNext: !history.future.isEmpty || window.page.next != nil || window.chapter < manifest.book.chapters.count - 1,
            hasImage: manifest.book.source != nil ? true : manifest.imageSpineIndices.map { !$0.isEmpty }
        )
    }
}
