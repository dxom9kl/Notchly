import AppKit
import UniformTypeIdentifiers

enum StudioFailure:LocalizedError {
    case input,render,format,project,folder,write,corrupt,expired
    var errorDescription:String? {
        switch self {
        case .input:tr("Не вдалося прочитати зображення.","Could not read the image.","Не удалось прочитать изображение.")
        case .render:tr("Перевір розмір і вибрані ефекти.","Check image dimensions and effects.","Проверь размер и выбранные эффекты.")
        case .format:tr("Формат недоступний. Вибери PNG.","Format unavailable. Try PNG.","Формат недоступен. Попробуй PNG.")
        case .project:tr("Проєкт завеликий або містить помилку.","The project is too large or invalid.","Проект слишком большой или содержит ошибку.")
        case .folder:tr("Вибери іншу папку.","Choose a different folder.","Выбери другую папку.")
        case .write:tr("Не вдалося зберегти.","Could not save the file.","Не удалось сохранить файл.")
        case .corrupt:tr("Пошкоджений або невідомий формат.","Damaged or unsupported file.","Файл повреждён или имеет неизвестный формат.")
        case .expired:tr("Файл більше недоступний.","File no longer available.","Файл больше недоступен.")
        }
    }
}

struct StudioSnapshot {
    let page:StudioPage
    let source:StudioCanvas
    let name:String
    let wasWindow:Bool
    init(page:StudioPage,source:StudioCanvas,name:String,wasWindow:Bool = false) {
        self.page = page
        self.source = source
        self.name = name
        self.wasWindow = wasWindow
    }
    @MainActor init(_ doc:StudioDocument) {
        self.init(page:doc.page,source:doc.canvas,name:doc.name,wasWindow:doc.capturedWindow)
    }
    func render(standard:Bool = false) throws -> StudioOutput {
        let factor:CGFloat = standard ? 1/max(1,page.scale):1
        guard let rendered = source.render(page,scale:factor) else { throw StudioFailure.render }
        return StudioOutput(image:rendered,scale:factor*page.scale)
    }
    func archive() throws -> Data {
        guard page.valid,name.utf8.count < 4096,page.assets.count <= 96,source.image.studioSize.studioAllowed,
              let original = StudioFormat.png.encode(source.image) else { throw StudioFailure.project }
        var photos = [String:Data]()
        var pixels = source.image.width*source.image.height
        var bytes = original.count
        for id in page.assets {
            guard let image = source.assets[id],image.studioSize.studioAllowed else { throw StudioFailure.project }
            pixels += image.width*image.height
            guard pixels <= Project.maxPixels,let data = StudioFormat.png.encode(image) else { throw StudioFailure.project }
            bytes += data.count
            guard bytes <= Project.limit else { throw StudioFailure.project }
            photos[id.uuidString] = data
        }
        let item = Project(revision:1,name:name,page:page,photo:original,assets:photos,window:wasWindow)
        let writer = PropertyListEncoder()
        writer.outputFormat = .binary
        let data = try writer.encode(item)
        guard data.count <= Project.limit else { throw StudioFailure.project }
        return data
    }

    static let ext = "notchlyshot"
    static func open(_ url:URL) throws -> Self {
        if url.pathExtension.lowercased() == ext {
            let properties = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard properties.isRegularFile == true,(properties.fileSize ?? Int.max) <= Project.limit else { throw StudioFailure.corrupt }
            return try decode(Data(contentsOf:url,options:.mappedIfSafe))
        }
        let name = url.deletingPathExtension().lastPathComponent
        guard let picture = StudioRaster.image(url) else { throw StudioFailure.input }
        let source = CGImageSourceCreateWithURL(url as CFURL,nil)
        let info = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0,0,nil) as? [CFString:Any] }
        let density = info?[kCGImagePropertyDPIWidth] as? Double ?? 72
        let scale = [2.0,3.0,4.0].first { abs(density-72*$0) < 0.99 } ?? 1
        return .init(page:.init(picture.studioSize,scale:scale),source:.init(image:picture),name:name)
    }
    static func decode(_ data:Data) throws -> Self {
        guard data.count <= Project.limit,
              let file = try? PropertyListDecoder().decode(Project.self,from:data),
              file.revision == 1,file.name.utf8.count < 4096,file.page.valid,file.assets.count <= 96,
              file.assets.count == file.page.assets.count,let photo = StudioRaster.image(file.photo) else { throw StudioFailure.corrupt }
        var assets = [UUID:CGImage]()
        var pixels = photo.width*photo.height
        for id in file.page.assets {
            guard let encoded = file.assets[id.uuidString],let picture = StudioRaster.image(encoded) else { throw StudioFailure.corrupt }
            pixels += picture.width*picture.height
            guard pixels <= Project.maxPixels else { throw StudioFailure.project }
            assets[id] = picture
        }
        return .init(page:file.page,source:.init(image:photo,assets:assets),name:file.name,wasWindow:file.window ?? false)
    }
    private struct Project:Codable {
        static let maxPixels = 112_000_000
        static let limit = 288 * 1024 * 1024
        let revision:Int
        let name:String
        let page:StudioPage
        let photo:Data
        let assets:[String:Data]
        let window:Bool?
    }
}

struct StudioOutput {
    let image:CGImage
    let scale:CGFloat
    // Keep the flattened bytes only for a delivery that needs them twice.
    // A different crop, revision or export scale always starts with new pixels.
    private(set) var preparedPNG:Data?

    func preparingPNG(if needed:Bool) throws -> Self {
        guard needed,preparedPNG == nil else { return self }
        var output = self
        output.preparedPNG = try encode(.png,quality:1)
        return output
    }
    var pixelsOnly:Self { .init(image:image,scale:scale) }

    func encode(_ format:StudioFormat,quality:Double) throws -> Data {
        if format == .png,let preparedPNG { return preparedPNG }
        guard let data = format.encode(image,scale:scale,quality:quality) else { throw StudioFailure.format }
        return data
    }
    func clipboard(_ format:StudioFormat,quality:Double,compatibility:Bool = true) throws -> StudioCopy {
        let png = try encode(.png,quality:1)
        var types = [(String,Data)]()
        if compatibility && format != .png,let data = try? encode(format,quality:quality) { types.append((format.identifier,data)) }
        types.append((UTType.png.identifier,png))
        if compatibility && image.width*image.height < 32_000_000 {
            let tiff = NSMutableData()
            if let output = CGImageDestinationCreateWithData(tiff,UTType.tiff.identifier as CFString,1,nil) {
                CGImageDestinationAddImage(output,image,[kCGImagePropertyDPIWidth:72*scale,kCGImagePropertyDPIHeight:72*scale] as CFDictionary)
                if CGImageDestinationFinalize(output) { types.append((UTType.tiff.identifier,tiff as Data)) }
            }
        }
        return .init(types:types,png:png)
    }
}

struct StudioCopy {
    let types:[(String,Data)]
    let png:Data
    @MainActor func place(on pasteboard:NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        for (uti,data) in types where !data.isEmpty { item.setData(data,forType:.init(uti)) }
        guard item.types.contains(.png) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}

enum StudioNaming {
    static let photo = "{name} {date} {time}"
    static let movie = "{name} {date} {time}"
    static func base(_ template:String,name:String,date:Date = Date(),app:String? = nil,
                     size:CGSize = .zero,includeApp:Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from:date)
        formatter.dateFormat = "HH.mm.ss"
        let time = formatter.string(from:date)
        let dimensions = size.studioAllowed ? "\(Int(size.width))x\(Int(size.height))":""
        let fields = ["name":name,"date":day,"time":time,"app":includeApp ? app ?? "":"","size":dimensions]
        var safe = template.isEmpty ? photo:String(template.prefix(240))
        if let expression = try? NSRegularExpression(pattern:"\\{([^{}]*)\\}") {
            for match in expression.matches(in:safe,range:NSRange(safe.startIndex...,in:safe)).reversed() {
                guard let range = Range(match.range,in:safe),let label = Range(match.range(at:1),in:safe) else { continue }
                safe.replaceSubrange(range,with:fields[String(safe[label])] ?? "")
            }
        }
        let forbidden = CharacterSet.controlCharacters.union(.init(charactersIn:"/\\:"))
        safe = safe.components(separatedBy:forbidden).joined(separator:" ").split(whereSeparator:\.isWhitespace).joined(separator:" ")
        safe = safe.trimmingCharacters(in:.whitespacesAndNewlines.union(.init(charactersIn:".")))
        while safe.utf8.count > 186 { safe.removeLast() }
        return safe.isEmpty ? "Notchly "+day+" "+time:safe
    }
    static func write(_ bytes:Data,folder:URL,stem:String,ext:String) throws -> URL {
        try Task.checkCancellation()
        guard !bytes.isEmpty,folder.isFileURL,!ext.isEmpty,!stem.isEmpty,
              !stem.contains("/"),!ext.contains("/"),stem != ".",stem != ".." else { throw StudioFailure.folder }
        let fm = FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let pending = folder.appendingPathComponent(".notchly-"+UUID().uuidString)
        defer { try? fm.removeItem(at:pending) }
        try bytes.write(to:pending,options:.withoutOverwriting)
        for n in 1...4096 {
            try Task.checkCancellation()
            let name = n == 1 ? stem:"\(stem) \(n)"
            let result = folder.appendingPathComponent(name+"."+ext)
            do { try StudioCommit.publish(pending,at:result);return result }
            catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
        }
        throw StudioFailure.write
    }
}
