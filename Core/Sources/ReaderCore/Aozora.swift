import CryptoKit
import Foundation

public enum AozoraError: LocalizedError, Equatable {
    case offline, unavailable, blocked, invalid, noPick, notAozora, shuffleRequiresAozora

    public var errorDescription: String? {
        switch self {
        case .offline: "Aozora is offline. Try again when connected."
        case .unavailable: "Aozora could not be reached. Try again later."
        case .blocked: "Aozora has paused requests. Try again later."
        case .invalid: "Aozora returned an unreadable work."
        case .noPick: "No offline shuffle pick is ready."
        case .shuffleRequiresAozora: "Shuffle is available in Aozora books."
        case .notAozora: "Save applies to Aozora picks."
        }
    }
}

public struct AozoraWork: Sendable {
    public let title: String
    let author: String
    let path: String
    public var id: String {
        SHA256.hash(data: Data("Aozora:\(path)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private var address: String { "https://www.aozora.gr.jp/\(path)" }
    var url: URL? { URL(string: address) }

    private struct CatalogRow: Decodable {
        let title: String
        let author: String
        let path: String
    }

    public static let catalog: [AozoraWork] = {
        guard let url = Bundle.module.url(forResource: "AozoraCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([CatalogRow].self, from: data) else { return [] }
        return rows.map { AozoraWork(title: $0.title, author: $0.author, path: $0.path) }
    }()

    static let byteLimit = 2 * 1024 * 1024

    func parse(_ data: Data) throws -> ReaderBook {
        guard (1...Self.byteLimit).contains(data.count),
              let decoded = String(data: data, encoding: .shiftJIS) ?? String(data: data, encoding: .utf8),
              let bodyStart = decoded.range(of: #"<body(?:\s[^>]*)?>"#, options: .regularExpression),
              let bodyEnd = decoded.range(of: "</body>", range: bodyStart.upperBound..<decoded.endIndex) else {
            throw AozoraError.invalid
        }
        // XHTML files include legacy named entities and occasionally unquoted attributes.
        let body = decoded[bodyStart.upperBound..<bodyEnd.lowerBound]
            .replacingOccurrences(of: #"<!--(?s:.*?)-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\s)([\w:-]+)=([0-9]+)(?=[\s/>])"#,
                                  with: "$1=\"$2\"", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: "&#160;")
        guard let root = try? BookXML.parse(Data("<body>\(body)</body>".utf8)),
              let heading = root.descendants("h1").first(where: { $0.attributes["class"] == "title" }),
              ReadingText.normalize(heading.text) == title,
              let main = root.direct("div").first(where: { $0.attributes["class"] == "main_text" }),
              let credits = root.direct("div").first(where: { $0.attributes["class"] == "bibliographical_information" }),
              ChapterHTML.baseText(main).unicodeScalars.filter({ (0x3040...0x9FFF).contains($0.value) }).count >= 100,
              credits.text.contains("青空文庫") else { throw AozoraError.invalid }

        var paragraphs: [BookXML.Part] = []
        var line: [BookXML.Part] = []
        var images: [(path: String, paragraph: Int, alt: String)] = []
        var collectingImages = true
        func recordImages(in node: BookXML.Element) {
            guard collectingImages, images.count < AozoraArtwork.imageLimit,
                  !["script", "style", "iframe", "svg", "object", "template", "rt", "rp"].contains(node.name)
            else { return }
            if node.name == "img" {
                let classes = (node.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace)
                guard !classes.contains("gaiji"), let src = node.attributes["src"], let path = illustrationPath(src),
                      !images.contains(where: { $0.path == path }) else { return }
                images.append((path, paragraphs.count, String((node.attributes["alt"] ?? "").prefix(160))))
                return
            }
            for part in node.children {
                if case .element(let child) = part { recordImages(in: child) }
            }
        }
        func flush() {
            guard line.contains(where: {
                if case .text(let text) = $0 { return !ReadingText.normalize(text).isEmpty }
                return true
            }) else { line.removeAll(); return }
            let paragraph = BookXML.Element("p", [:])
            paragraph.children = line
            paragraphs.append(.element(paragraph))
            line.removeAll()
        }
        func collect(_ parts: [BookXML.Part]) {
            for part in parts {
                guard case .element(let node) = part else { line.append(part); continue }
                switch node.name {
                case "br", "hr": flush()
                case "p", "div", "h2", "h3", "h4", "h5", "h6":
                    flush()
                    collect(node.children)
                    flush()
                case "script", "style": break
                default:
                    recordImages(in: node)
                    line.append(Self.annotation(node))
                }
            }
        }
        collect(main.children)
        flush()
        let paragraphsPerChapter = 120
        var chapters: [ReaderBook.Chapter] = []
        for start in stride(from: 0, to: paragraphs.count, by: paragraphsPerChapter) {
            let index = chapters.count + 1
            chapters.append(try ChapterHTML.chapter(id: "text-\(index)", title: "\(title) · \(index)",
                                             parts: Array(paragraphs[start..<min(start + paragraphsPerChapter, paragraphs.count)])))
        }
        let artwork = AozoraArtwork(references: images.compactMap { image in
            guard !chapters.isEmpty else { return nil }
            let chapter = min(image.paragraph / paragraphsPerChapter, chapters.count - 1)
            let block = min(image.paragraph - chapter * paragraphsPerChapter, chapters[chapter].blockCount - 1)
            return AozoraArtwork.Reference(path: image.path, chapter: chapter, block: block, alt: image.alt)
        })
        collectingImages = false
        paragraphs.removeAll()
        let attribution = BookXML.Element("p", [:])
        attribution.children = [.text("\(title) — \(author) · 青空文庫\n\(address)\n"
            + "表示用に整形。外字は可能な場合は Unicode、それ以外は注記で表示。")]
        paragraphs.append(.element(attribution))
        collect(credits.children)
        for notes in root.direct("div") where notes.attributes["class"] == "notation_notes" {
            collect(notes.children)
        }
        flush()
        chapters.append(try ChapterHTML.chapter(id: "credits", title: "青空文庫・出典", parts: paragraphs))
        return ReaderBook(id: id, title: title, chapters: chapters, contents: nil, cover: nil, source: .aozora, aozoraArtwork: artwork)
    }

    private static func annotation(_ node: BookXML.Element) -> BookXML.Part {
        let classes = (node.attributes["class"] ?? "").split(separator: " ")
        if node.name == "img", classes.contains("gaiji") {
            let description = node.attributes["alt"] ?? "外字"
            if let range = description.range(of: #"(?i)U\+[0-9a-f]{4,6}\b"#, options: .regularExpression),
               let code = UInt32(description[range].dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code) {
                return .text(String(scalar))
            }
            return .text(description)
        }
        let dots = classes.contains { $0.hasSuffix("_dot") || $0.hasSuffix("_circle") || $0.hasSuffix("_triangle") }
        let copy = BookXML.Element(dots ? "span" : node.name, dots ? ["style": "text-emphasis: dot"] : [:])
        copy.children = node.children.map {
            if case .element(let child) = $0 { return annotation(child) }
            return $0
        }
        return .element(copy)
    }
}
