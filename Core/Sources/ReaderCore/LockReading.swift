import Foundation

public enum LockReadingDirection: Sendable {
    case previous, next
}

public enum LockReadingError: LocalizedError, Equatable {
    case noBook, bookChanged, noText, beginning, end, expired, oversizedText

    public var errorDescription: String? {
        switch self {
        case .noBook: "Open a book to read on the Lock Screen."
        case .bookChanged: "Book changed. Start a new session."
        case .noText: "This book has no readable text."
        case .beginning: "Start of book."
        case .end: "End of book."
        case .expired: "Session finished."
        case .oversizedText: "This text is too long to display."
        }
    }
}

public struct LockReadingPage: Sendable {
    public let position: ReadingPosition
    public let title: String
    public let font: String
    public let theme: ReaderTheme
    public let lines: [String]
    public let hasPrevious: Bool
    public let hasNext: Bool
    public let hasImage: Bool?
}

public struct LockReadingIllustration: Sendable {
    public let page: LockReadingPage
    public let thumbnail: Data
}

struct LockReadingHistory: Codable {
    static let maximumPast = 500

    var past: [ReadingPosition] = []
    var future: [ReadingPosition] = []
    var replayOrigin: ReadingPosition?

    mutating func capPast() {
        let excess = past.count - Self.maximumPast
        if excess > 0 { past.removeFirst(excess) }
    }
}

struct LockChapterText {
    struct Page {
        let start: ReadingPosition
        let lines: [String]
        let next: ReadingPosition?
    }

    let bookID: String
    let chapterID: String
    let blocks: [String]

    private static let hanging: Set<Character> = ["、", "。", "」", "』"]
    private static let lineWidth = 32
    private static let lineBytes = 160

    var first: ReadingPosition? { normalize(position(block: 0, offset: 0)) }

    func normalize(_ cursor: ReadingPosition) -> ReadingPosition? {
        guard cursor.bookID == bookID, cursor.chapterID == chapterID,
              blocks.indices.contains(cursor.blockIndex), cursor.charOffset >= 0 else { return nil }
        for block in blocks.indices.dropFirst(cursor.blockIndex) {
            let offset = block == cursor.blockIndex ? cursor.charOffset : 0
            let text = blocks[block]
            if let index = text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex),
               index < text.endIndex {
                return position(block: block, offset: offset)
            }
        }
        return nil
    }

    func page(at cursor: ReadingPosition, before limit: ReadingPosition? = nil) throws -> Page? {
        guard let start = normalize(cursor) else { return nil }
        var next: ReadingPosition? = start
        var lines: [String] = []
        while lines.count < 3, let current = next, limit.map({ Self.earlier(current, than: $0) }) ?? true {
            let text = blocks[current.blockIndex]
            let startIndex = text.index(text.startIndex, offsetBy: current.charOffset)
            var endIndex = startIndex
            var width = 0
            var bytes = 0
            var count = 0
            let maxCount = limit.flatMap {
                $0.blockIndex == current.blockIndex ? $0.charOffset - current.charOffset : nil
            }
            // Indent authored leading punctuation, including an unusually long punctuation run.
            // The indent is display-only and never enters the grapheme coordinate space.
            let indent = Self.hanging.contains(text[startIndex]) ? "　" : ""
            while endIndex < text.endIndex, maxCount.map({ count < $0 }) ?? true {
                let glyph = text[endIndex]
                let size = String(glyph).utf8.count
                if size > Self.lineBytes - indent.utf8.count { throw LockReadingError.oversizedText }
                if bytes + size + indent.utf8.count > Self.lineBytes { break }
                if width >= Self.lineWidth, !Self.hanging.contains(glyph) { break }
                endIndex = text.index(after: endIndex)
                count += 1
                bytes += size
                width += size == 1 ? 1 : 2
            }
            guard count > 0 else { break }
            lines.append(indent + String(text[startIndex..<endIndex]))
            let offset = endIndex == text.endIndex ? position(block: current.blockIndex + 1, offset: 0)
                : position(block: current.blockIndex, offset: current.charOffset + count)
            next = normalize(offset)
        }
        guard !lines.isEmpty else { return nil }
        if let nextStart = next, let limit, !Self.earlier(nextStart, than: limit) { next = nil }
        return Page(start: start, lines: lines, next: next)
    }

    func previous(before limit: ReadingPosition?) throws -> ReadingPosition? {
        try previousStarts(before: limit, from: nil, keeping: 1).last
    }

    func previousStarts(
        before limit: ReadingPosition?, from origin: ReadingPosition?, keeping capacity: Int
    ) throws -> [ReadingPosition] {
        guard capacity > 0 else { return [] }
        let seed = origin.flatMap { candidate -> ReadingPosition? in
            guard normalize(candidate) == candidate,
                  limit.map({ Self.earlier(candidate, than: $0) }) ?? true else { return nil }
            return candidate
        }
        var cursor = seed ?? first
        var starts: [ReadingPosition] = []
        var oldest = 0
        while let start = cursor, let page = try page(at: start, before: limit) {
            if starts.count < capacity {
                starts.append(page.start)
            } else {
                starts[oldest] = page.start
                oldest = (oldest + 1) % capacity
            }
            cursor = page.next
        }
        return Array(starts[oldest...]) + Array(starts[..<oldest])
    }

    private func position(block: Int, offset: Int) -> ReadingPosition {
        ReadingPosition(bookID: bookID, chapterID: chapterID, blockIndex: block, charOffset: offset)
    }

    private static func earlier(_ a: ReadingPosition, than b: ReadingPosition) -> Bool {
        (a.blockIndex, a.charOffset) < (b.blockIndex, b.charOffset)
    }
}
