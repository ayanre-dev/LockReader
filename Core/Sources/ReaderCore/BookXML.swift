import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

final class BookXML: NSObject, XMLParserDelegate {
    final class Element {
        let name: String
        let attributes: [String: String]
        var children: [Part] = []

        init(_ name: String, _ attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }

        var text: String {
            children.map {
                switch $0 {
                case .text(let text): return text
                case .element(let node): return node.text
                }
            }.joined()
        }

        func direct(_ name: String) -> [Element] {
            children.compactMap {
                guard case .element(let node) = $0, node.name == name else { return nil }
                return node
            }
        }

        func descendants(_ name: String) -> [Element] {
            children.flatMap { part -> [Element] in
                guard case .element(let node) = part else { return [] }
                return (node.name == name ? [node] : []) + node.descendants(name)
            }
        }
    }

    enum Part {
        case text(String)
        case element(Element)
    }

    private var root: Element?
    private var stack: [Element] = []
    private var nodes = 0

    static func parse(_ data: Data) throws -> Element {
        guard let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!ENTITY") else { throw EPUBError.invalid }
        let delegate = BookXML()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), let root = delegate.root else { throw EPUBError.invalid }
        return root
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        nodes += 1
        guard nodes <= 100_000, stack.count < 100 else {
            parser.abortParsing()
            return
        }
        let localName = name.split(separator: ":").last.map(String.init) ?? name
        let element = Element(localName.lowercased(), attributes)
        if let parent = stack.last { parent.children.append(.element(element)) }
        else { root = element }
        stack.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement: String, namespaceURI: String?, qualifiedName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.children.append(.text(string))
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if let text = String(data: data, encoding: .utf8) { stack.last?.children.append(.text(text)) }
    }
}
