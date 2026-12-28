import Foundation

public struct ReaderBook: Codable, Sendable {
    public let id: String
    public let title: String
    public let chapters: [Chapter]
    let contents: [ContentsEntry]?
    let cover: String?
    public let source: Source?
    let aozoraArtwork: AozoraArtwork?

    public enum Source: String, Codable, Sendable {
        case aozora, pasted
    }

    init(id: String, title: String, chapters: [Chapter], contents: [ContentsEntry]?, cover: String?,
         source: Source? = nil, aozoraArtwork: AozoraArtwork? = nil) {
        self.id = id
        self.title = title
        self.chapters = chapters
        self.contents = contents
        self.cover = cover
        self.source = source
        self.aozoraArtwork = aozoraArtwork
    }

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

public struct ReadingPosition: Codable, Hashable, Sendable {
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
