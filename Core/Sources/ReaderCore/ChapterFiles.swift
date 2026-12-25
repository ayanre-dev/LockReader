import CryptoKit
import Foundation

struct ChapterFiles: Codable {
    struct Image: Codable {
        let file: String
        let media: String
    }
    let html: String
    let images: [Image]

    static func split(_ html: String, at directory: URL) throws -> Self {
        let pattern = try NSRegularExpression(pattern: #"src="data:(image/(?:png|jpeg|gif|webp));base64,([A-Za-z0-9+/=]+)""#)
        let matches = pattern.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var result = ""
        var images: [Image] = []
        var start = html.startIndex
        for match in matches {
            guard let whole = Range(match.range, in: html), let media = Range(match.range(at: 1), in: html),
                  let encoded = Range(match.range(at: 2), in: html),
                  let bytes = Data(base64Encoded: String(html[encoded])) else { throw LibraryError.damaged }
            let file = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() + ".image"
            let url = directory.appendingPathComponent(file)
            if !FileManager.default.fileExists(atPath: url.path) { try bytes.write(to: url, options: .atomic) }
            result += String(html[start..<whole.lowerBound]) + "src=\"lockreader-image:\(images.count)\""
            images.append(Image(file: file, media: String(html[media])))
            start = whole.upperBound
        }
        result += String(html[start...])
        return Self(html: result, images: images)
    }

    func render(at directory: URL) throws -> String {
        var result = html
        var count = 0
        for (index, image) in images.enumerated() {
            guard image.file.count == 70, image.file.hasSuffix(".image"),
                  image.file.dropLast(6).utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(image.media)
            else { throw LibraryError.damaged }
            let url = directory.appendingPathComponent(image.file)
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= 8 * 1024 * 1024 else { throw LibraryError.damaged }
            count += size
            guard count <= 16 * 1024 * 1024 else { throw LibraryError.damaged }
            let data = try Data(contentsOf: url)
            result = result.replacingOccurrences(of: "src=\"lockreader-image:\(index)\"",
                                                  with: "src=\"data:\(image.media);base64,\(data.base64EncodedString())\"")
        }
        return result
    }

    func search(_ term: String, book: String, chapter: String, limit: Int) throws -> [SearchHit] {
        let pattern = try NSRegularExpression(pattern: #"<(p|h[1-6]|figure) data-block="([0-9]+)"[^>]*>([\s\S]*?)</\1>"#)
        let matches = pattern.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var results: [SearchHit] = []
        for match in matches where results.count < limit {
            guard let index = Range(match.range(at: 2), in: html), let block = Int(html[index]),
                  let content = Range(match.range(at: 3), in: html) else { continue }
            let xml = String(html[content]).replacingOccurrences(of: #"<(?:img\b[^>]*|br)>"#,
                                                                  with: "", options: .regularExpression)
            let node = try BookXML.parse(Data("<p>\(xml)</p>".utf8))
            let normalized = ReadingText.normalize(ChapterHTML.baseText(node))
            var start = normalized.startIndex
            while results.count < limit,
                  let found = normalized.range(of: term, options: [.caseInsensitive], range: start..<normalized.endIndex) {
                let position = ReadingPosition(bookID: book, chapterID: chapter, blockIndex: block,
                                               charOffset: normalized.distance(from: normalized.startIndex, to: found.lowerBound))
                let context = normalized.index(found.lowerBound, offsetBy: -20, limitedBy: normalized.startIndex) ?? normalized.startIndex
                results.append(SearchHit(position: position, excerpt: String(normalized[context...].prefix(100))))
                start = found.upperBound
            }
        }
        return results
    }
}

