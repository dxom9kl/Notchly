import Foundation
import ImageIO
import UniformTypeIdentifiers

enum TransferImages {
    enum Format: String, CaseIterable, Sendable {
        case png, jpeg, heic, tiff, pdf

        fileprivate var type: UTType {
            switch self {
            case .png: .png
            case .jpeg: .jpeg
            case .heic: .heic
            case .tiff: .tiff
            case .pdf: .pdf
            }
        }
    }

    enum Failure: Error {
        case multipleFrames, tooLarge, unreadable, encoding
    }

    private static let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// Used while building the menu. Never resolve a URL or open a cloud placeholder here.
    static func accepts(_ urls: [URL]) -> Bool {
        !urls.isEmpty && urls.allSatisfy { url in
            guard url.isFileURL, !url.hasDirectoryPath, !url.path.utf8.contains(0),
                  let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
            return type.conforms(to: .image) && readable.contains(type.identifier)
        }
    }

    static func convert(_ urls: [URL], to folder: URL, format: Format, quality: Double = 0.9) async throws -> [URL] {
        try Task.checkCancellation()
        guard accepts(urls) else { throw Failure.unreadable }
        guard folder.isFileURL, !folder.path.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
        let worker = Task.detached(priority: .userInitiated) {
            try stageAndPublish(urls, to: folder, format: format, quality: quality)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }

    private static func stageAndPublish(_ urls: [URL], to folder: URL, format: Format, quality: Double) throws -> [URL] {
        let files = FileManager.default
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: folder, create: true)
        defer { try? files.removeItem(at: work) }

        // Decode the entire selection successfully before making any result visible.
        let ext = format == .jpeg ? "jpg" : format.rawValue
        var staged: [(file: URL, stem: String)] = []
        for index in urls.indices {
            try Task.checkCancellation()
            let file = work.appendingPathComponent("\(index).\(ext)", isDirectory: false)
            let inputs = format == .pdf ? urls[...] : urls[index...index]
            try encode(inputs, to: file, format: format, quality: quality)
            let name = urls[index].deletingPathExtension().lastPathComponent
            let usable = !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && name.utf8.count < 230
            staged.append((file, inputs.count > 1 ? "Images" : (usable ? name : "Image")))
            if format == .pdf { break }
        }

        return try staged.map { item in
            var number = 1
            while true {
                let suffix = number == 1 ? "" : " \(number)"
                let result = folder.appendingPathComponent("\(item.stem)\(suffix).\(ext)", isDirectory: false)
                do {
                    try StudioCommit.publish(item.file, at: result)
                    return result
                } catch CocoaError.fileWriteFileExists { number += 1 }
            }
        }
    }

    private static func encode(_ inputs: ArraySlice<URL>, to file: URL, format: Format, quality: Double) throws {
        guard let writer = CGImageDestinationCreateWithURL(file as CFURL, format.type.identifier as CFString,
                                                           inputs.count, nil) else { throw Failure.encoding }
        var options: [CFString: Any] = [:]
        if format == .jpeg || format == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = quality.isFinite ? min(1, max(0.05, quality)) : 0.9
        }
        if format == .jpeg { options[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1) }
        // ImageIO adds one page per image for PDF. Release each source before opening the next.
        for url in inputs {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try decode(url)
                try Task.checkCancellation()
                CGImageDestinationAddImage(writer, image, options as CFDictionary)
            }
        }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(writer) else { throw Failure.encoding }
    }

    private static func decode(_ url: URL) throws -> CGImage {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let bytes = info.fileSize, bytes > 0 else { throw Failure.unreadable }
        guard bytes <= 288 * 1024 * 1024 else { throw Failure.tooLarge }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0 else { throw Failure.unreadable }
        guard CGImageSourceGetCount(source) == 1 else { throw Failure.multipleFrames }
        guard let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = details[kCGImagePropertyPixelWidth] as? Int,
              let height = details[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw Failure.unreadable }
        // Match Studio's pixel limits before allocating a full-size, EXIF-oriented bitmap.
        guard width <= 65_535, height <= 65_535, width * height <= 80_000_000 else { throw Failure.tooLarge }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Failure.unreadable }
        return image
    }
}
