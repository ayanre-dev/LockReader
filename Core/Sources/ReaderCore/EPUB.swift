import CryptoKit
import Foundation
import ZIPFoundation

public enum EPUBError: LocalizedError, Equatable {
    case invalid
    case protected
    case tooLarge
    case unsupportedLayout

    public var errorDescription: String? {
        switch self {
        case .invalid: "This EPUB is damaged or uses an unsupported format."
        case .protected: "This EPUB is DRM-protected. Open a DRM-free copy."
        case .tooLarge: "This EPUB exceeds the reader's size limit."
        case .unsupportedLayout: "This EPUB uses fixed layout. Open a reflowable EPUB."
        }
    }
}

public enum EPUB {
    private static let archiveLimit = 48 * 1024 * 1024
    private static let expandedLimit = 96 * 1024 * 1024
    private static let xmlLimit = 2 * 1024 * 1024
    private static let chapterLimit = 16 * 1024 * 1024
    private static let imageLimit = 8 * 1024 * 1024

    public static func open(_ url: URL) throws -> ReaderBook {
        try importBook(url).book
    }

    public static func importBook(_ url: URL) throws -> (book: ReaderBook, original: Data) {
        try importBook(url, firstChapter: nil)
    }

    static func importBook(_ url: URL, firstChapter: (() -> Void)?) throws -> (book: ReaderBook, original: Data) {
        guard url.isFileURL else { throw EPUBError.invalid }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: archiveLimit + 1) ?? Data()
            guard data.count <= archiveLimit else { throw EPUBError.tooLarge }
            return (try read(data, firstChapter: firstChapter), data)
        } catch let error as EPUBError {
            throw error
        } catch {
            throw EPUBError.invalid
        }
    }

    private struct Resource {
        let path: String
        let media: String
        let properties: [Substring]
    }

    private static func read(_ bytes: Data, firstChapter: (() -> Void)?) throws -> ReaderBook {
        let archive = try Archive(data: bytes, accessMode: .read)
        var entries: [String: Entry] = [:]
        var expanded: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            guard count <= 4_000, entry.uncompressedSize <= expandedLimit else { throw EPUBError.tooLarge }
            expanded += entry.uncompressedSize
            guard expanded <= expandedLimit else { throw EPUBError.tooLarge }
            let path = entry.type == .directory && entry.path.hasSuffix("/")
                ? String(entry.path.dropLast()) : entry.path
            guard validPath(path), entry.type != .symlink else { throw EPUBError.invalid }
            if entry.type == .file {
                guard entries.updateValue(entry, forKey: path) == nil else { throw EPUBError.invalid }
            }
        }

        func extract(_ path: String, limit: Int) throws -> Data {
            guard let entry = entries[path] else { throw EPUBError.invalid }
            guard entry.uncompressedSize <= limit else { throw EPUBError.tooLarge }
            var data = Data()
            let checksum = try archive.extract(entry, bufferSize: 32_768) { chunk in
                guard chunk.count <= limit - data.count else { throw EPUBError.tooLarge }
                data.append(chunk)
            }
            guard checksum == entry.checksum, data.count == entry.uncompressedSize else {
                throw EPUBError.invalid
            }
            return data
        }

        func xml(_ path: String) throws -> BookXML.Element {
            try BookXML.parse(extract(path, limit: xmlLimit))
        }

        guard try extract("mimetype", limit: 64) == Data("application/epub+zip".utf8),
              let packagePath = try xml("META-INF/container.xml").descendants("rootfile")
                .first?.attributes["full-path"], validPath(packagePath) else { throw EPUBError.invalid }

        let package = try xml(packagePath)
        guard package.name == "package",
              let manifest = package.direct("manifest").first,
              let spine = package.direct("spine").first else { throw EPUBError.invalid }

        var resources: [String: Resource] = [:]
        var mediaTypes: [String: String] = [:]
        for node in manifest.direct("item") {
            guard let id = node.attributes["id"], let ref = node.attributes["href"],
                  let media = node.attributes["media-type"] else { throw EPUBError.invalid }
            // A remote manifest entry cannot become a locally served resource.
            guard let path = resolve(ref, relativeTo: packagePath) else { continue }
            let properties = (node.attributes["properties"] ?? "").split(separator: " ")
            guard resources.updateValue(Resource(path: path, media: media, properties: properties),
                                        forKey: id) == nil else { throw EPUBError.invalid }
            mediaTypes[path] = media
        }

        if entries["META-INF/rights.xml"] != nil || entries["META-INF/license.lcpl"] != nil {
            throw EPUBError.protected
        }
        if entries["META-INF/encryption.xml"] != nil {
            let encrypted = try xml("META-INF/encryption.xml").descendants("encrypteddata")
            let fontAlgorithms = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
            for item in encrypted {
                guard let algorithm = item.descendants("encryptionmethod").first?.attributes["Algorithm"],
                      fontAlgorithms.contains(algorithm),
                      let uri = item.descendants("cipherreference").first?.attributes["URI"],
                      let path = resolve(uri, relativeTo: ""),
                      let media = mediaTypes[path],
                      media.hasPrefix("font/") || ["otf", "ttf", "woff", "woff2"].contains(
                        URL(fileURLWithPath: path).pathExtension.lowercased()
                      ) else { throw EPUBError.protected }
            }
            guard !encrypted.isEmpty else { throw EPUBError.protected }
        }

        var chapters: [ReaderBook.Chapter] = []
        var targets: [String: (id: String, anchors: [String: Int], count: Int)] = [:]
        var totalHTML = 0
        let title = package.descendants("title").first.map { ReadingText.normalize($0.text) }
        let fixed = package.descendants("meta").contains {
            $0.attributes["property"] == "rendition:layout" && ReadingText.normalize($0.text) == "pre-paginated"
        }
        if fixed { throw EPUBError.unsupportedLayout }
        var styleCache: [String: String] = [:]
        for item in spine.direct("itemref") where item.attributes["linear"] != "no" {
            guard let id = item.attributes["idref"], let resource = resources[id],
                  resource.media == "application/xhtml+xml" else { throw EPUBError.invalid }
            if resource.properties.contains("nav") { continue }
            if (item.attributes["properties"] ?? "").contains("layout-pre-paginated") {
                throw EPUBError.unsupportedLayout
            }
            guard !chapters.contains(where: { $0.id == id }) else { throw EPUBError.invalid }
            let chapter = try xml(resource.path)
            guard let body = chapter.direct("body").first else { throw EPUBError.invalid }

            var sheets: [String] = []
            var styleBytes = 0
            if let head = chapter.direct("head").first {
                for part in head.children {
                    guard case .element(let node) = part else { continue }
                    var sheet: String?
                    if node.name == "style" { sheet = node.text }
                    if node.name == "link", node.attributes["rel"]?.lowercased() == "stylesheet",
                       let href = node.attributes["href"], let path = resolve(href, relativeTo: resource.path),
                       mediaTypes[path] == "text/css" {
                        if let cached = styleCache[path] {
                            sheet = cached
                        } else if let data = try? extract(path, limit: 256 * 1024),
                                  let parsed = String(data: data, encoding: .utf8) {
                            if styleCache.count < 8 { styleCache[path] = parsed }
                            sheet = parsed
                        }
                    }
                    if let sheet, sheet.utf8.count <= 512 * 1024 - styleBytes {
                        sheets.append(sheet)
                        styleBytes += sheet.utf8.count
                    }
                }
            }

            var imageBytes = 0
            var images: [String: String] = [:]
            let safeTypes = ["image/png", "image/jpeg", "image/gif", "image/webp"]
            var sanitizer = ChapterHTML(stylesheets: sheets, image: { reference in
                guard let path = resolve(reference, relativeTo: resource.path),
                      let media = mediaTypes[path], safeTypes.contains(media), entries[path] != nil else {
                    return nil
                }
                let url: String
                if let cached = images[path] {
                    url = cached
                } else {
                    let image = try extract(path, limit: imageLimit)
                    url = "data:\(media);base64,\(image.base64EncodedString())"
                    images[path] = url
                }
                imageBytes += url.utf8.count
                guard imageBytes <= chapterLimit else { throw EPUBError.tooLarge }
                return url
            })
            try sanitizer.append(body.children)
            let html = sanitizer.html
            totalHTML += html.utf8.count
            guard totalHTML <= expandedLimit else { throw EPUBError.tooLarge }
            let heading = ["h1", "h2", "h3"].lazy.compactMap { body.descendants($0).first }.first
            let label = heading.map { ReadingText.normalize(ChapterHTML.baseText($0)) }
            if targets[resource.path] == nil {
                targets[resource.path] = (id, sanitizer.anchors, sanitizer.blockCount)
            }
            chapters.append(.init(
                id: id, title: label.flatMap { $0.isEmpty ? nil : $0 } ?? "Chapter \(chapters.count + 1)",
                html: html, blockCount: sanitizer.blockCount
            ))
            if chapters.count == 1 { firstChapter?() }
        }
        guard !chapters.isEmpty else { throw EPUBError.invalid }
        func chapterLinks(_ links: [(href: String, title: String)], relativeTo base: String)
            -> [ReaderBook.ContentsEntry] {
            var results: [ReaderBook.ContentsEntry] = []
            for link in links {
                let title = ReadingText.normalize(link.title)
                guard !title.isEmpty, let path = resolve(link.href, relativeTo: base),
                      let target = targets[path] else { continue }
                let fragment = link.href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                    .dropFirst().first.flatMap { $0.removingPercentEncoding }
                let block: Int
                if let fragment, !fragment.isEmpty {
                    guard let anchor = target.anchors[fragment] else { continue }
                    block = min(anchor, target.count - 1)
                } else {
                    block = 0
                }
                results.append(.init(id: results.count, title: title, chapterID: target.id, blockIndex: block))
            }
            return results
        }

        var contents: [ReaderBook.ContentsEntry] = []
        if let path = resources.values.first(where: { $0.properties.contains("nav") })?.path,
           let toc = (try? xml(path))?.descendants("nav").first(where: {
               $0.attributes["epub:type"]?.split(whereSeparator: \.isWhitespace).contains("toc") == true
           }) {
            let links = toc.descendants("a").compactMap { node -> (String, String)? in
                guard let href = node.attributes["href"] else { return nil }
                return (href, ChapterHTML.baseText(node))
            }
            contents = chapterLinks(links, relativeTo: path)
        }
        if contents.isEmpty, let id = spine.attributes["toc"], let path = resources[id]?.path,
           let map = (try? xml(path))?.direct("navmap").first {
            let links = map.descendants("navpoint").compactMap { node -> (String, String)? in
                guard let href = node.direct("content").first?.attributes["src"],
                      let label = node.direct("navlabel").first else { return nil }
                return (href, label.text)
            }
            contents = chapterLinks(links, relativeTo: path)
        }

        let coverID = package.descendants("meta").first { $0.attributes["name"] == "cover" }?.attributes["content"]
        let coverResource = resources.values.filter { $0.properties.contains("cover-image") }
            .sorted { $0.path < $1.path }.first ?? coverID.flatMap { resources[$0] }
        var cover: String?
        if let coverResource, ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(coverResource.media),
           let data = try? extract(coverResource.path, limit: imageLimit) {
            cover = "data:\(coverResource.media);base64,\(data.base64EncodedString())"
        }
        return ReaderBook(id: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                          title: title.flatMap { $0.isEmpty ? nil : $0 } ?? "EPUB", chapters: chapters,
                          contents: contents.isEmpty ? nil : contents, cover: cover)
    }

    private static func validPath(_ path: String) -> Bool {
        !path.contains("\\") && !path.contains(":") && !path.contains("\0")
            && path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func resolve(_ reference: String, relativeTo base: String) -> String? {
        let parts = reference.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let raw = parts.first, let local = raw.removingPercentEncoding,
              !local.isEmpty, !local.hasPrefix("/"), !local.contains(":"),
              !local.contains("\\"), !local.contains("\0"), !local.contains("?") else { return nil }
        var segments = Array(base.split(separator: "/").dropLast())
        for segment in local.split(separator: "/", omittingEmptySubsequences: false) {
            switch segment {
            case "..":
                guard !segments.isEmpty else { return nil }
                segments.removeLast()
            case ".": continue
            case "": return nil
            default: segments.append(segment)
            }
        }
        return segments.isEmpty ? nil : segments.joined(separator: "/")
    }
}
