import Foundation

// Convert a small CSS subset to classes owned by the reader. Never emit publisher CSS.
struct PublisherStyle {
    struct Rule {
        let tag: String?
        let name: String?
        let declarations: String

        func matches(_ node: BookXML.Element, classes: [Substring]) -> Bool {
            (tag == nil || tag == node.name) && (name == nil || classes.contains { String($0) == name })
        }
    }

    let rules: [Rule]

    init(_ sheets: [String]) {
        var rules: [Rule] = []
        for sheet in sheets {
            let stripped = sheet.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
            for block in stripped.split(separator: "}") where rules.count < 1_024 {
                let parts = block.split(separator: "{", omittingEmptySubsequences: false)
                guard parts.count == 2 else { continue }
                for raw in parts[0].split(separator: ",") where rules.count < 1_024 {
                    let selector = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard selector.range(of: #"^(?:[A-Za-z][A-Za-z0-9-]*)?(?:\.[A-Za-z_][A-Za-z0-9_-]*)?$"#,
                                         options: .regularExpression) != nil, !selector.isEmpty else { continue }
                    let pieces = selector.split(separator: ".", omittingEmptySubsequences: false)
                    let tag = pieces.first.flatMap { $0.isEmpty ? nil : $0.lowercased() }
                    let name = pieces.dropFirst().first.map(String.init)
                    rules.append(Rule(tag: tag, name: name, declarations: String(parts[1])))
                }
            }
        }
        self.rules = rules
    }

    func attribute(for node: BookXML.Element) -> String {
        let classes = (node.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace)
        let matching = rules.filter { $0.matches(node, classes: classes) }
        // Respect specificity for the supported simple selectors, then apply inline declarations.
        let declarations = matching.filter { $0.name == nil } + matching.filter { $0.tag == nil }
            + matching.filter { $0.name != nil && $0.tag != nil }
        var values: [String: String] = [:]
        for source in declarations.map(\.declarations) + [node.attributes["style"] ?? ""] {
            for declaration in source.split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let property = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                switch property {
                case "text-emphasis", "-webkit-text-emphasis", "text-emphasis-style", "-webkit-text-emphasis-style":
                    values["emphasis"] = value
                case "text-combine-upright", "-webkit-text-combine":
                    values["combine"] = value
                case "text-orientation", "-webkit-text-orientation":
                    values["orientation"] = value
                case "width", "height":
                    values[property] = value
                default: break
                }
            }
        }
        var safe: [String] = []
        if let value = values["emphasis"], ["dot", "filled", "filled dot", "dot filled"].contains(value) {
            safe.append("lr-emphasis")
        }
        if node.name == "img", classes.contains("gaiji") || values["width"] == "1em" || values["height"] == "1em" {
            safe.append("lr-character")
        }
        guard values["combine"] != nil || values["orientation"] == "sideways" else {
            return Self.markup(safe)
        }
        let content = ReadingText.normalize(ChapterHTML.baseText(node))
        let number = !content.isEmpty && content.allSatisfy { $0.wholeNumberValue != nil }
        if number, let value = values["combine"],
           ["all", "horizontal", "digits", "digits 2", "digits 3", "digits 4"].contains(value) {
            safe.append("lr-combine")
        } else if number, values["orientation"] == "sideways" {
            safe.append("lr-sideways")
        }
        return Self.markup(safe)
    }

    private static func markup(_ safe: [String]) -> String {
        safe.isEmpty ? "" : " class=\"\(safe.joined(separator: " "))\""
    }
}
