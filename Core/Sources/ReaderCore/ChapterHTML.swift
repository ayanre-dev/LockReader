import Foundation

struct ChapterHTML {
    private static let containers: Set<String> = [
        "address", "article", "aside", "blockquote", "div", "dl", "figure", "footer",
        "header", "main", "nav", "ol", "section", "table", "tbody", "tr", "ul"
    ]
    private static let blocks: Set<String> = [
        "dd", "dt", "figcaption", "h1", "h2", "h3", "h4", "h5", "h6", "li", "p", "pre", "td", "th"
    ]
    private static let inline: Set<String> = [
        "b", "br", "cite", "code", "em", "i", "mark", "q", "rb", "rp", "rt", "ruby", "s",
        "small", "span", "strong", "sub", "sup", "u"
    ]
    private static let discard: Set<String> = [
        "applet", "audio", "base", "button", "embed", "form", "iframe", "input",
        "link", "math", "meta", "noscript", "object", "script", "style", "svg", "template", "video"
    ]

    private let publisher: PublisherStyle
    let image: (String) throws -> String?
    private var blocks: [String] = []
    private(set) var anchors: [String: Int] = [:]

    private mutating func index(_ node: BookXML.Element, descendants: Bool) {
        guard !Self.discard.contains(node.name) else { return }
        if let id = node.attributes["id"] ?? node.attributes["xml:id"] ?? node.attributes["name"],
           anchors[id] == nil {
            anchors[id] = blocks.count
        }
        if descendants {
            for part in node.children {
                if case .element(let child) = part { index(child, descendants: true) }
            }
        }
    }
    var blockCount: Int { max(1, blocks.count) }
    var html: String { blocks.isEmpty ? "<p data-block=\"0\"></p>" : blocks.joined() }

    init(stylesheets: [String] = [], image: @escaping (String) throws -> String?) {
        self.image = image
        publisher = PublisherStyle(stylesheets)
    }

    static func chapter(id: String, title: String, parts: [BookXML.Part]) throws -> ReaderBook.Chapter {
        var html = ChapterHTML(image: { _ in nil })
        try html.append(parts)
        return ReaderBook.Chapter(id: id, title: title, html: html.html, blockCount: html.blockCount)
    }

    static func insertingAozoraImage(_ png: Data, alt: String, in html: String, block: Int) throws -> String {
        guard let opening = html.range(of: "<p data-block=\"\(block)\""),
              let closing = html.range(of: "</p>", range: opening.upperBound..<html.endIndex) else {
            throw LibraryError.damaged
        }
        let renderer = ChapterHTML(image: { _ in "data:image/png;base64,\(png.base64EncodedString())" })
        let image = try renderer.render(.element(BookXML.Element("img", ["src": "art", "alt": alt])))
        var result = html
        result.insert(contentsOf: image, at: closing.lowerBound)
        return result
    }

    mutating func append(_ parts: [BookXML.Part]) throws {
        var pending = ""
        for part in parts {
            if case .element(let node) = part, Self.containers.contains(node.name) {
                flush(&pending)
                index(node, descendants: false)
                try append(node.children)
            } else if case .element(let node) = part, Self.blocks.contains(node.name) {
                flush(&pending)
                index(node, descendants: true)
                let markup = try node.children.map { try render($0) }.joined()
                block(markup, tag: node.name.hasPrefix("h") ? node.name : "p", style: publisher.attribute(for: node))
            } else if case .element(let node) = part, ["img", "svg"].contains(node.name) {
                flush(&pending)
                index(node, descendants: false)
                block(try render(part), tag: "figure")
            } else {
                if case .element(let node) = part { index(node, descendants: true) }
                pending += try render(part)
            }
        }
        flush(&pending)
    }

    private mutating func flush(_ pending: inout String) {
        block(pending, tag: "p")
        pending = ""
    }

    private mutating func block(_ markup: String, tag: String, style: String = "") {
        // Only test for HTML whitespace here. Normalizing the whole block would also scan embedded images.
        guard markup.utf8.contains(where: { byte in
            byte != 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0C && byte != 0x0D
        }) else { return }
        blocks.append("<\(tag) data-block=\"\(blocks.count)\"\(style)>\(markup)</\(tag)>")
    }

    private func render(_ part: BookXML.Part) throws -> String {
        switch part {
        case .text(let text): return Self.escape(text)
        case .element(let node):
            if node.name == "svg" {
                // EPUB illustrations often wrap raster art in SVG. Rebuild only direct image children.
                let description = node.direct("title").first.map(Self.baseText) ?? ""
                return try node.direct("image").map { child in
                    try raster(child.attributes["href"] ?? child.attributes["xlink:href"], alt: description)
                }.joined()
            }
            guard !Self.discard.contains(node.name) else { return "" }
            if node.name == "img" {
                return try raster(node.attributes["src"], alt: node.attributes["alt"] ?? "", style: publisher.attribute(for: node))
            }
            if node.name == "br" { return "<br>" }
            let children = try node.children.map { try render($0) }.joined()
            guard Self.inline.contains(node.name) else { return children }
            return "<\(node.name)\(publisher.attribute(for: node))>\(children)</\(node.name)>"
        }
    }

    private func raster(_ source: String?, alt: String, style: String = "") throws -> String {
        guard let source, let url = try image(source) else { return "" }
        return "<img src=\"\(url)\" alt=\"\(Self.escape(alt))\"\(style)>"
    }

    static func baseText(_ node: BookXML.Element) -> String {
        guard node.name != "rp", node.name != "rt", !discard.contains(node.name) else { return "" }
        return node.children.map {
            switch $0 {
            case .text(let text): return text
            case .element(let child): return baseText(child)
            }
        }.joined()
    }

    private static func escape(_ value: String) -> String {
        guard value.utf8.contains(where: { $0 == 0x26 || $0 == 0x3C || $0 == 0x3E || $0 == 0x22 })
        else { return value }
        return value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
