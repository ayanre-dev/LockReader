import Foundation

public enum ReaderTheme: String, Codable, CaseIterable, Hashable, Sendable {
    case black, white, sepia

    public var title: String { rawValue.capitalized }

    public var paperRGB: UInt32 {
        switch self {
        case .black: 0x171717
        case .white: 0xffffff
        case .sepia: 0xf3e7d0
        }
    }

    public var inkRGB: UInt32 {
        switch self {
        case .black: 0xededed
        case .white: 0x171717
        case .sepia: 0x35271c
        }
    }

    public var surfaceRGB: UInt32 {
        switch self {
        case .black: 0x242424
        case .white: 0xf5f5f5
        case .sepia: 0xeadbc0
        }
    }

    public var selectionRGB: UInt32 {
        switch self {
        case .black: 0xbebebe
        case .white: 0xd6d6d6
        case .sepia: 0xd7bc94
        }
    }

    public var selectedInkRGB: UInt32 { self == .black ? 0x171717 : inkRGB }
}
