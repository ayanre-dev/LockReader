import Foundation

public enum PasteChapterError: LocalizedError, Equatable {
    case title, empty, tooLarge, invalidText, tooManyChapters, changedBook

    public var errorDescription: String? {
        switch self {
        case .title: "Enter a title of up to 240 UTF-8 bytes."
        case .empty: "Paste some chapter text."
        case .tooLarge: "This chapter exceeds the 128 KiB text limit."
        case .invalidText: "The chapter contains unsupported control characters."
        case .tooManyChapters: "A pasted book can contain up to 16 chapters."
        case .changedBook: "The selected pasted book changed. Reopen it to append."
        }
    }
}

public enum PasteChapter {
    public static let maximumBytes = 128 * 1024
    public static let maximumChapters = 16

    static func prepare(title: String, text: String) throws -> ReaderBook.Chapter {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.utf8.count <= 240 else { throw PasteChapterError.title }
        guard text.utf8.count <= maximumBytes else { throw PasteChapterError.tooLarge }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PasteChapterError.empty }
        guard text.unicodeScalars.allSatisfy({ $0.value >= 32 || [9, 10, 13].contains($0.value) }) else {
            throw PasteChapterError.invalidText
        }

        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let parts = normalized.components(separatedBy: "\n").compactMap { line -> BookXML.Part? in
            guard !ReadingText.normalize(line).isEmpty else { return nil }
            let paragraph = BookXML.Element("p", [:])
            paragraph.children = [.text(line)]
            return .element(paragraph)
        }
        return try ChapterHTML.chapter(id: UUID().uuidString, title: title, parts: parts)
    }
}
