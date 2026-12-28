import Foundation

struct AozoraArtwork: Codable, Sendable {
    static let imageLimit = 8
    static let byteLimit = 768 * 1024

    struct Reference: Codable, Sendable {
        let path: String
        let chapter: Int
        let block: Int
        let alt: String
    }

    let references: [Reference]
    var resolved: Set<String> = []

    var pending: [Reference] { references.filter { !resolved.contains($0.path) } }
}

public struct AozoraArtworkBatch: Sendable {
    let artwork: AozoraArtwork
    let images: [String: Data]
    let original: ReaderBook?
}

extension AozoraWork {
    func illustrationPath(_ source: String) -> String? {
        guard let url, let candidate = URL(string: source, relativeTo: url)?.absoluteURL,
              let parts = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "www.aozora.gr.jp",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil,
              let workNumber = url.lastPathComponent.split(separator: "_").first,
              workNumber.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let root = "/" + path.split(separator: "/").dropLast().joined(separator: "/") + "/"
        let resolved = parts.path
        guard resolved.hasPrefix(root),
              resolved.range(of: #"^/[a-zA-Z0-9_./-]+$"#, options: .regularExpression) != nil,
              !resolved.split(separator: "/").contains(where: {
                  $0 == "." || $0 == ".." || $0.lowercased() == "gaiji"
              }),
              candidate.lastPathComponent.range(
                  of: "^fig\(workNumber)_[0-9]+[.](png|gif|jpe?g|webp)$",
                  options: [.regularExpression, .caseInsensitive]
              ) != nil
        else { return nil }
        return String(resolved.dropFirst())
    }
}
