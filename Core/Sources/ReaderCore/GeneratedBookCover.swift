import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum GeneratedBookCover {
    static let filename = "generated-cover-v1.png"

    static func make(title: String, author: String?) throws -> Data {
        let width = 360
        let height = 516
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw LibraryError.storage }
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(2)
        context.stroke(bounds.insetBy(dx: 16, dy: 16))
        context.setFillColor(gray: 0, alpha: 1)
        context.textMatrix = .identity

        let titleBounds = CGRect(x: 84, y: 46, width: 220, height: 422)
        guard let titleFrame = frame(title, in: titleBounds, maximumSize: 44) else { throw LibraryError.damaged }
        CTFrameDraw(titleFrame, context)
        if let author, let authorFrame = frame(author, in: CGRect(x: 39, y: 37, width: 38, height: 310), maximumSize: 24) {
            CTFrameDraw(authorFrame, context)
        }
        guard let image = context.makeImage(), let bytes = CFDataCreateMutable(nil, 0),
              let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw LibraryError.storage }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw LibraryError.storage }
        return bytes as Data
    }

    private static func frame(_ text: String, in bounds: CGRect, maximumSize: Int) -> CTFrame? {
        let path = CGPath(rect: bounds, transform: nil)
        let attributes = [kCTFrameProgressionAttributeName as String: CTFrameProgression.rightToLeft.rawValue]
        for size in stride(from: maximumSize, through: 8, by: -2) {
            let font = CTFontCreateWithName("HiraMinProN-W3" as CFString, CGFloat(size), nil)
            let string = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTVerticalFormsAttributeName as String): true
            ])
            let setter = CTFramesetterCreateWithAttributedString(string as CFAttributedString)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, attributes as CFDictionary)
            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length == string.length { return frame }
        }
        return nil
    }
}
