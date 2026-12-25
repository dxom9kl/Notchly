import AppKit
import UniformTypeIdentifiers

/// A picture of the screen that is kept as a file.
struct Shot: Identifiable, Equatable {
    let url: URL, date: Date
    /// In pixels.
    let size: CGSize
    var id: String { url.path }
}

/// What people want from the screen: a part of it, all of it or the text on it.
enum CaptureKind: Equatable { case area, screen, words }

/// A new picture and what to do with it.
struct Capture {
    enum Wish { case keep, save, pin(CGRect) }
    let image: CGImage
    /// Pixels in a point.
    let scale: CGFloat
    var wish = Wish.keep
    /// How long the picture flies into the notch. The card waits for it, the clipboard doesn't.
    var flight = 0.0
}

enum SampleColorFormat:String,CaseIterable {
    case hex = "HEX",rgb = "RGB",hsl = "HSL"
    func format(_ value:String) -> String? {
        guard value.hasPrefix("#"),value.utf8.count == 7,
              let hex = UInt32(value.dropFirst(),radix:16) else { return nil }
        let r = Int(hex>>16), g = Int(hex>>8 & 255), b = Int(hex & 255)
        switch self {
        case .hex: return value.uppercased()
        case .rgb: return "rgb(\(r), \(g), \(b))"
        case .hsl:
            let color = NSColor(srgbRed:CGFloat(r)/255,green:CGFloat(g)/255,blue:CGFloat(b)/255,alpha:1)
            let lum = color.brightnessComponent * (1-color.saturationComponent/2)
            let saturation = (lum == 0 || lum == 1) ? 0 : (color.brightnessComponent-lum)/min(lum,1-lum)
            let hue = Int((color.hueComponent * 360).rounded()) % 360
            return "hsl(\(hue), \(Int((saturation*100).rounded()))%, \(Int((lum*100).rounded()))%)"
        }
    }
}

/// What the notch says after a picture was taken.
struct ShotNews: Equatable {
    enum Kind: Equatable { case picture, words, color, failed }
    let id = UUID()
    var kind = Kind.picture
    var title: String, detail: String
    var image: NSImage?
    var swatch: String?
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    /// A made-up picture for the settings: hills in the evening.
    static let example = NSImage(size: NSSize(width: 144, height: 90), flipped: false) { frame in
        NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.55, blue: 0.55, alpha: 1), NSColor(srgbRed: 0.35, green: 0.25, blue: 0.62, alpha: 1)])?.draw(in: frame, angle: 90)
        NSColor(srgbRed: 1, green: 0.90, blue: 0.70, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 92, y: 42, width: 22, height: 22)).fill()
        for (height, color) in [(34.0, NSColor(srgbRed: 0.45, green: 0.24, blue: 0.55, alpha: 1)), (20.0, NSColor(srgbRed: 0.24, green: 0.13, blue: 0.38, alpha: 1))] {
            let hill = NSBezierPath()
            hill.move(to: .zero)
            hill.line(to: NSPoint(x: 0, y: height))
            hill.curve(to: NSPoint(x: 144, y: height * 0.8), controlPoint1: NSPoint(x: 50, y: height + 26), controlPoint2: NSPoint(x: 90, y: height - 22))
            hill.line(to: NSPoint(x: 144, y: 0))
            color.setFill()
            hill.fill()
        }
        return true
    }
}

/// Takes pictures of the screen and remembers where the last ones are. Only paths are saved, like on the shelf.
@MainActor
final class Shots: ObservableObject {
    static let limit = 30
    private static let key = "panel.shots.recent"

    @Published private(set) var items: [Shot] = []
    @Published private(set) var allowed = true
    @Published private(set) var unavailable = 0
    @Published var colorFormat:SampleColorFormat {
        didSet { defaults.set(colorFormat.rawValue,forKey:"shots.colorFormat") }
    }
    var options = PanelOptions.Shots()
    var source = ShotSource()
    /// Puts something on the clipboard, together with the history of Notchly.
    var copyPicture: (Data) -> Void = { _ in }, copyWords: (String) -> Void = { _ in }
    var announce: (ShotNews) -> Void = { _ in }
    /// Starts choosing a part of the screen.
    var capture: (CaptureKind) -> Void = { _ in }
    /// Puts a picture above all windows.
    var pinUp: (CGImage, CGRect) -> Void = { _, _ in }
    var edit: (Shot) -> Void = { _ in }
    /// Shows how to give the permission.
    var ask: () -> Void = {}
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        colorFormat = defaults.string(forKey:"shots.colorFormat").flatMap(SampleColorFormat.init(rawValue:)) ?? .hex
    }

    var folder: URL {
        options.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Notchly", isDirectory: true)
    }

    /// Reads the sizes of the last pictures, and forgets those that are gone.
    func look() {
        allowed = source.allowed()
        let paths = defaults.stringArray(forKey: Self.key) ?? []
        Task {
            var seen = Set<String>()
            let distinct = Array(paths.filter { seen.insert($0).inserted }.prefix(Self.limit))
            let found = await Task.detached(priority: .userInitiated) { distinct.compactMap(Self.read) }.value
            guard (defaults.stringArray(forKey: Self.key) ?? []) == paths else { return }
            if found != items { items = found }
            if unavailable != distinct.count - found.count { unavailable = distinct.count - found.count }
        }
    }
    nonisolated static func read(_ path: String) -> Shot? {
        let url = URL(fileURLWithPath: path)
        if let info = try? url.resourceValues(forKeys:[.isUbiquitousItemKey,.ubiquitousItemDownloadingStatusKey]),
           info.isUbiquitousItem == true,info.ubiquitousItemDownloadingStatus != .current { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        return Shot(url: url, date: date, size: CGSize(width: width, height: height))
    }
    func register(_ url: URL) {
        Task {
            if let item = await Task.detached(priority:.utility,operation:{ Self.read(url.path) }).value {
                remember(item)
            }
        }
    }
    private func remember(_ shot: Shot) {
        items = Array(([shot] + items.filter { $0.url != shot.url }).prefix(Self.limit))
        let paths = [shot.url.path] + (defaults.stringArray(forKey: Self.key) ?? []).filter { $0 != shot.url.path }
        defaults.set(Array(paths.prefix(Self.limit)), forKey: Self.key)
    }

    // MARK: A new picture

    func take(_ capture: Capture) {
        switch capture.wish {
        case .pin(let frame): pinUp(capture.image, frame)
        case .save: save(capture)
        case .keep: keep(capture)
        }
    }

    private func keep(_ capture: Capture) {
        let size = "\(capture.image.width) × \(capture.image.height)", options = options, folder = folder
        let small = Self.small(capture.image)
        if options.card {
            let news = ShotNews(title: options.copies ? tr("Знімок скопійовано", "Screenshot copied") : tr("Знімок збережено", "Screenshot saved"),
                                detail: options.saves ? size + "  ·  " + folder.lastPathComponent : size, image: small)
            Task {
                try? await Task.sleep(for: .seconds(capture.flight))
                announce(news)
            }
        }
        Task {
            guard let data = await Self.png(capture.image, scale: capture.scale) else { return failed() }
            if options.copies { copyPicture(data) }
            guard options.saves else { return }
            let name = Self.name(.now), url = await Task.detached(priority: .userInitiated) { Self.write(data, in: folder, name: name) }.value
            guard let url else { return failed() }
            remember(Shot(url: url, date: .now, size: CGSize(width: capture.image.width, height: capture.image.height)))
        }
    }
    private func failed() {
        announce(ShotNews(kind: .failed, title: tr("Не вдалося зберегти знімок", "Couldn’t save the screenshot"),
                          detail: tr("Перевір папку в налаштуваннях", "Check the folder in the settings")))
    }

    /// Asks where to put it, and copies nothing.
    private func save(_ capture: Capture) {
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.directoryURL = FileManager.default.fileExists(atPath: folder.path) ? folder : nil
        dialog.nameFieldStringValue = Self.name(.now) + ".png"
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        Task {
            guard let data = await Self.png(capture.image, scale: capture.scale), (try? data.write(to: url, options: .atomic)) != nil else { return failed() }
            remember(Shot(url: url, date: .now, size: CGSize(width: capture.image.width, height: capture.image.height)))
            if options.card {
                announce(ShotNews(title: tr("Знімок збережено", "Screenshot saved"), detail: url.lastPathComponent, image: Self.small(capture.image)))
            }
        }
    }

    func read(_ image: CGImage) {
        Task {
            let words = await source.words(image)
            guard !words.isEmpty else {
                return announce(ShotNews(kind: .failed, title: tr("Тексту не знайдено", "No text found"), detail: tr("Спробуй виділити більшу частину", "Try a larger area")))
            }
            copyWords(words)
            announce(ShotNews(kind: .words, title: tr("Текст скопійовано", "Text copied"), detail: words.replacingOccurrences(of: "\n", with: " ")))
        }
    }

    func picked(_ hex: String) {
        guard let value = colorFormat.format(hex) else { return }
        copyWords(value)
        announce(ShotNews(kind: .color, title: tr("Колір скопійовано", "Color copied"), detail:value,swatch:hex))
    }

    // MARK: Pictures from before

    func copy(_ image: CGImage) {
        Task { if let data = await Self.png(image, scale: 2) { copyPicture(data) } }
    }
    func copy(_ shot: Shot) {
        if shot.url.pathExtension.lowercased() != "png" {
            guard let image = Self.picture(shot.url) else { return look() }
            return copy(image)
        }
        guard let data = try? Data(contentsOf: shot.url) else { return look() }
        copyPicture(data)
    }
    func reveal(_ shot: Shot) { NSWorkspace.shared.activateFileViewerSelecting([shot.url]) }
    /// The file goes to the Trash, where people can get it back.
    func remove(_ shot: Shot) {
        guard (try? FileManager.default.trashItem(at: shot.url, resultingItemURL: nil)) != nil || !FileManager.default.fileExists(atPath: shot.url.path) else { return }
        items.removeAll { $0 == shot }
        defaults.set((defaults.stringArray(forKey: Self.key) ?? []).filter { $0 != shot.url.path }, forKey: Self.key)
    }
    func pin(_ shot: Shot) {
        guard let image = Self.picture(shot.url), let screen = NSScreen.main else { return }
        let scale = screen.backingScaleFactor, area = screen.visibleFrame
        let fit = min(1, area.width * 0.6 / (shot.size.width / scale), area.height * 0.6 / (shot.size.height / scale))
        let size = CGSize(width: shot.size.width / scale * fit, height: shot.size.height / scale * fit)
        pinUp(image, CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height))
    }
    static func picture(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
    }

    // MARK: Files

    static func name(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return tr("Знімок", "Screenshot") + " " + format.string(from: date)
    }
    /// Never writes over another file.
    nonisolated static func write(_ data: Data, in folder: URL, name: String) -> URL? {
        let manager = FileManager.default
        var url = folder.appendingPathComponent(name + ".png"), number = 2
        while manager.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(number).png")
            number += 1
        }
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }
    /// With its density, so that a picture from a Retina display isn't shown twice as big.
    static func png(_ image: CGImage, scale: CGFloat) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            let data = NSMutableData()
            guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
            let density = 72 * scale
            CGImageDestinationAddImage(file, image, [kCGImagePropertyDPIWidth: density, kCGImagePropertyDPIHeight: density] as CFDictionary)
            return CGImageDestinationFinalize(file) ? data as Data : nil
        }.value
    }
    /// A small copy for the card in the notch.
    static func small(_ image: CGImage, side: CGFloat = 240) -> NSImage {
        let fit = min(1, side / CGFloat(max(image.width, image.height))), width = max(1, Int(CGFloat(image.width) * fit)), height = max(1, Int(CGFloat(image.height) * fit))
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return NSImage(cgImage: context?.makeImage() ?? image, size: NSSize(width: CGFloat(width) / 2, height: CGFloat(height) / 2))
    }
}
