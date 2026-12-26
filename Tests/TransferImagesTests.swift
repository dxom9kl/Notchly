import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct TransferImagesTests {
    static func main() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }

        let photo = root.appendingPathComponent("Кадр.PNG", isDirectory: false)
        let rotated = root.appendingPathComponent("Кадр.tiff", isDirectory: false)
        let gif = root.appendingPathComponent("animated.gif", isDirectory: false)
        let web = URL(string: "https://example.org/image.png")!
        precondition(TransferImages.accepts([photo, rotated, gif])) // No files exist yet.
        precondition(!TransferImages.accepts([]))
        precondition(!TransferImages.accepts([photo, web]))
        precondition(!TransferImages.accepts([photo, root.appendingPathComponent("note.txt")]))
        precondition(!TransferImages.accepts([root.appendingPathComponent("folder.png", isDirectory: true)]))

        let bitmap = CGContext(data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.clear(CGRect(x: 0, y: 0, width: 128, height: 64))
        bitmap.setFillColor(gray: 0, alpha: 1)
        bitmap.fill(CGRect(x: 64, y: 0, width: 64, height: 64))
        let picture = bitmap.makeImage()!
        func fixture(_ url: URL, _ type: UTType, orientation: Int = 1, frames: Int = 1) {
            let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames, nil)!
            for _ in 0..<frames {
                CGImageDestinationAddImage(destination, picture, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            }
            precondition(CGImageDestinationFinalize(destination))
        }
        fixture(photo, .png)
        fixture(rotated, .tiff, orientation: 6)
        fixture(gif, .gif, frames: 2)
        let original = try Data(contentsOf: photo)
        let occupied = root.appendingPathComponent("Кадр.jpg")
        try files.createSymbolicLink(atPath: occupied.path, withDestinationPath: "missing")

        let jpgs = try await TransferImages.convert([photo, rotated], to: root, format: .jpeg)
        precondition(jpgs.map(\.lastPathComponent) == ["Кадр 2.jpg", "Кадр 3.jpg"])
        let link = try files.destinationOfSymbolicLink(atPath: occupied.path)
        precondition(link == "missing" && !files.fileExists(atPath: occupied.path))
        func decode(_ file: URL, as type: UTType) -> CGImage {
            let source = CGImageSourceCreateWithURL(file as CFURL, nil)!
            precondition(CGImageSourceGetType(source) as String? == type.identifier)
            return CGImageSourceCreateImageAtIndex(source, 0, nil)!
        }
        let jpeg = decode(jpgs[0], as: .jpeg)
        bitmap.draw(jpeg, in: CGRect(x: 0, y: 0, width: 128, height: 64))
        let bytes = bitmap.data!.assumingMemoryBound(to: UInt8.self)
        precondition(bytes[0] > 245 && bytes[3] == 255 && bytes[127 * 4] < 10)
        let portrait = decode(jpgs[1], as: .jpeg)
        precondition(portrait.width == 64 && portrait.height == 128)

        let types: [(TransferImages.Format, UTType)] = [(.png, .png), (.tiff, .tiff), (.heic, .heic)]
        for (format, type) in types {
            let result = try await TransferImages.convert([photo], to: root, format: format)
            precondition(result.count == 1 && result[0] != photo && result[0] != rotated)
            let image = decode(result[0], as: type)
            precondition(image.width == 128 && image.height == 64)
            if format == .png {
                bitmap.setBlendMode(.copy)
                bitmap.draw(image, in: CGRect(x: 0, y: 0, width: 128, height: 64))
                precondition(bytes[3] == 0 && bytes[127 * 4 + 3] == 255)
            }
        }
        let pdf = try await TransferImages.convert([rotated, photo], to: root, format: .pdf)
        precondition(pdf.count == 1)
        let document = CGPDFDocument(pdf[0] as CFURL)!
        precondition(document.numberOfPages == 2)
        precondition(document.page(at: 1)?.getBoxRect(.mediaBox).size == CGSize(width: 64, height: 128))
        precondition(document.page(at: 2)?.getBoxRect(.mediaBox).size == CGSize(width: 128, height: 64))
        let preserved = try Data(contentsOf: photo)
        precondition(original == preserved)

        let bad = root.appendingPathComponent("corrupt.png")
        try Data("invalid".utf8).write(to: bad)
        // A sparse file exercises the input cap without allocating a large bitmap.
        let huge = root.appendingPathComponent("huge.png")
        try Data().write(to: huge)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: 289 * 1024 * 1024)
        try handle.close()
        let before = try files.contentsOfDirectory(atPath: root.path).sorted()
        let failures: [(URL, TransferImages.Failure)] = [(bad, .unreadable), (gif, .multipleFrames), (huge, .tooLarge)]
        for (invalid, expected) in failures {
            do {
                _ = try await TransferImages.convert([photo, invalid], to: root, format: .png)
                preconditionFailure("Published invalid image")
            } catch let error as TransferImages.Failure { precondition(error == expected) }
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await TransferImages.convert([photo], to: root, format: .pdf)
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Published cancelled conversion")
        } catch is CancellationError {}
        let after = try files.contentsOfDirectory(atPath: root.path).sorted()
        precondition(before == after)
        print("PASS — image formats, orientation, alpha, PDF order, exclusive publication and cancellation")
    }
}
