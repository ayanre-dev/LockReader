import Foundation

public struct ReaderBook: Codable, Sendable {
    public let id: String
    public let title: String
    public let chapters: [Chapter]
    let contents: [ContentsEntry]?

    public struct ContentsEntry: Codable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let chapterID: String
        public let blockIndex: Int
    }

    public var chapterLinks: [ContentsEntry] {
        contents ?? chapters.enumerated().map { index, chapter in
            ContentsEntry(id: index, title: chapter.title, chapterID: chapter.id, blockIndex: 0)
        }
    }

    public struct Chapter: Codable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let html: String
        public let blockCount: Int
    }
}

public struct ReadingPosition: Codable, Equatable, Sendable {
    public let bookID: String
    public let chapterID: String
    public let blockIndex: Int
    public let charOffset: Int

    public init(bookID: String, chapterID: String, blockIndex: Int, charOffset: Int) {
        self.bookID = bookID
        self.chapterID = chapterID
        self.blockIndex = blockIndex
        self.charOffset = charOffset
    }
}

public enum ReadingText {
    // Matches position.js. Collapse only HTML whitespace and preserve other Unicode spaces.
    public static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "[ \\t\\n\\r\\u000C]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " "))
    }
}

public actor ReadingStore {
    private struct Record: Codable {
        let version: Int
        let position: ReadingPosition
    }

    private let directory: URL
    private var lastSequence: UInt64 = 0

    public init(directory: URL) { self.directory = directory }

    public func loadBook() throws -> ReaderBook? {
        let url = file("book.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let book = try JSONDecoder().decode(ReaderBook.self, from: Data(contentsOf: url))
        guard !book.chapters.isEmpty, book.chapters.allSatisfy({ $0.blockCount > 0 }) else {
            throw EPUBError.invalid
        }
        return book
    }

    public func saveBook(_ book: ReaderBook) throws {
        try write(JSONEncoder().encode(book), to: file("book.json"))
    }

    public func loadPosition(for book: ReaderBook) -> ReadingPosition? {
        for name in ["position.json", "position.previous.json"] {
            guard let decoded = decode(file(name)),
                  decoded.1.bookID == book.id,
                  let chapter = book.chapters.first(where: { $0.id == decoded.1.chapterID }),
                  decoded.1.blockIndex < chapter.blockCount else { continue }
            if name != "position.json" { try? write(decoded.0, to: file("position.json")) }
            return decoded.1
        }
        return nil
    }

    public func save(_ position: ReadingPosition, sequence: UInt64) throws {
        guard sequence > lastSequence else { return }
        let primary = file("position.json")
        if let (bytes, previous) = decode(primary), previous != position {
            try write(bytes, to: file("position.previous.json"))
        } else if decode(primary)?.1 == position {
            lastSequence = sequence
            return
        }
        try write(JSONEncoder().encode(Record(version: 1, position: position)), to: primary)
        lastSequence = sequence
    }

    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    private func write(_ bytes: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
    }

    private func decode(_ url: URL) -> (Data, ReadingPosition)? {
        guard let bytes = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: bytes),
              record.version == 1, record.position.blockIndex >= 0,
              record.position.charOffset >= 0 else { return nil }
        return (bytes, record.position)
    }
}
