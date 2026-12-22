import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main
struct ClockTests {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchlyTests." + UUID().uuidString)

    // The top half is red and the bottom half is blue, unless the picture is transparent.
    static func picture(_ width: Int, _ height: Int, _ type: UTType, clear: Bool = false, info: [CFString: Any] = [:]) -> URL {
        let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if !clear {
            canvas.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            canvas.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
            canvas.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            canvas.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        }
        let url = folder.appendingPathComponent(UUID().uuidString)
        let file = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(file, canvas.makeImage()!, info as CFDictionary)
        precondition(CGImageDestinationFinalize(file))
        return url
    }

    static func open(_ data: Data?) -> (image: CGImage, info: [CFString: Any]) {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { fatalError("No picture") }
        precondition(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return (image, info)
    }

    // x and y run from the top-left corner, from 0 to 1.
    static func color(_ image: CGImage, _ x: Double, _ y: Double) -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let canvas = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let width = Double(image.width), height = Double(image.height)
        canvas.draw(image, in: CGRect(x: -(width * x).rounded(.down), y: -(height * (1 - y)).rounded(.down), width: width, height: height))
        return pixel.prefix(3).map(Int.init)
    }

    static func main() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // The short side is 320 pixels and the shape stays the same.
        for (type, size, expected) in [(UTType.jpeg, (4000, 3000), (427, 320)), (.png, (1200, 1600), (320, 427)),
                                       (.heic, (900, 900), (320, 320)), (.png, (40, 30), (40, 30))] {
            let copy = open(ClockPhoto.copy(of: picture(size.0, size.1, type)))
            precondition(abs(copy.image.width - expected.0) <= 1 && abs(copy.image.height - expected.1) <= 1,
                         "\(size) became \(copy.image.width) × \(copy.image.height)")
            precondition(color(copy.image, 0.5, 0.2)[0] > 200 && color(copy.image, 0.5, 0.8)[2] > 200)
        }
        // A very wide panorama must not grow without a limit.
        precondition(open(ClockPhoto.copy(of: picture(8000, 200, .jpeg))).image.width == 1600)

        // Photos taken sideways are turned upright. The location is left out.
        let sideways = open(ClockPhoto.copy(of: picture(1600, 1200, .jpeg, info: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 50.45, kCGImagePropertyGPSLatitudeRef: "N"]
        ])))
        precondition(sideways.image.width == 320 && sideways.image.height == 427)
        precondition(color(sideways.image, 0.8, 0.5)[0] > 200 && color(sideways.image, 0.2, 0.5)[2] > 200)
        precondition(sideways.info[kCGImagePropertyGPSDictionary] == nil)
        precondition((sideways.info[kCGImagePropertyOrientation] as? Int ?? 1) == 1)

        // Transparent areas take the color of the drawn clocks.
        let clear = color(open(ClockPhoto.copy(of: picture(500, 500, .png, clear: true))).image, 0.5, 0.5)
        precondition(zip(clear, [21, 19, 26]).allSatisfy { abs($0 - $1) <= 3 }, "\(clear)")

        // Other files are refused instead of becoming an empty clock.
        let text = folder.appendingPathComponent("photo.jpg")
        try Data("not a photo".utf8).write(to: text)
        precondition(ClockPhoto.copy(of: text) == nil)
        precondition(ClockPhoto.copy(of: folder.appendingPathComponent("missing.jpg")) == nil)
        print("PASS — clock photo size, shape, rotation, location, transparency and unreadable files")
    }
}
