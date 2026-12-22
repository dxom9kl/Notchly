import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The clock keeps its own small copy, so the original photo can be moved or deleted.
enum ClockPhoto {
    static let key = "panel.clockPhoto"
    // The largest clock on a Retina display is 224 pixels wide.
    static let shortSide = 320.0
    static let longSide = 1600.0

    static func copy(of url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Double,
              let height = info[kCGImagePropertyPixelHeight] as? Double, min(width, height) > 0 else { return nil }
        let longest = min(longSide, (shortSide * max(width, height) / min(width, height)).rounded(.up))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // Apply the rotation saved by the camera.
            kCGImageSourceThumbnailMaxPixelSize: longest
        ]
        // Drawing the pixels again fills transparent areas and leaves out the location and camera details.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.setFillColor(CGColor(srgbRed: 21 / 255, green: 19 / 255, blue: 26 / 255, alpha: 1))
        canvas.fill(bounds)
        canvas.draw(image, in: bounds)
        let data = NSMutableData()
        guard let result = canvas.makeImage(),
              let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, result, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}
