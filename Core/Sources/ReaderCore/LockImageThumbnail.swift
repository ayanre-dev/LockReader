import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LockImageThumbnail {
    static func make(from data: Data, maxWidth: Int = 660, maxHeight: Int = 384) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source),
              ["public.png", "public.jpeg", "com.compuserve.gif", "org.webmproject.webp"].contains(type as String),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...10_000).contains(width), (1...10_000).contains(height),
              width * height <= 24_000_000 else { throw LibraryError.damaged }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let turned = (5...8).contains(orientation)
        let displayWidth = Double(turned ? height : width)
        let displayHeight = Double(turned ? width : height)
        let scale = min(1, Double(maxWidth) / displayWidth, Double(maxHeight) / displayHeight)
        let maximum = max(1, Int((max(displayWidth, displayHeight) * scale).rounded(.down)))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              thumbnail.width <= maxWidth, thumbnail.height <= maxHeight,
              let bytes = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw LibraryError.damaged }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination) else { throw LibraryError.damaged }
        return bytes as Data
    }
}
