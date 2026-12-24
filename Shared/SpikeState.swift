import Foundation

enum SampleText: String, Codable {
    case first = "Sample A"
    case second = "Sample B"

    static let defaultsKey = "app-sample"

    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .first
    }

    static func advance(in defaults: UserDefaults = .standard) {
        let next: Self = current(in: defaults) == .first ? .second : .first
        defaults.set(next.rawValue, forKey: defaultsKey)
    }
}
