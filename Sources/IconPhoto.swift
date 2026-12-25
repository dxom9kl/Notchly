import AppKit
import ImageIO
import UniformTypeIdentifiers

enum IconError: LocalizedError {
    case format, unsafe, full, invalid, failed
    var errorDescription: String? {
        switch self {
        case .format: tr("Вибери PNG, ICNS, JPEG, HEIC або простий SVG до 12 МБ.", "Choose a PNG, ICNS, JPEG, HEIC or a simple SVG up to 12 MB.", "Выбери PNG, ICNS, JPEG, HEIC или простой SVG до 12 МБ.")
        case .unsafe: tr("SVG може містити лише локальні фігури та градієнти. Спробуй PNG.", "Use an SVG with local shapes and gradients only, or a PNG.", "Подойдёт SVG с локальными фигурами и градиентами или PNG.")
        case .invalid: tr("Не вдалося прочитати набір Notchly.", "Could not read this Notchly icon pack.", "Не удалось прочитать набор значков Notchly.")
        case .full: tr("Завеликий набір. Зменш кількість значків.", "The set is too large. Remove some icons.", "Слишком большой набор. Удали часть значков.")
        case .failed: tr("Не вдалося записати набір.", "Could not save this pack.", "Не удалось сохранить набор.")
        }
    }
}

enum IconPhoto {
    static let side = 256
    static let maxSource = 12 * 1024 * 1024
    static let maxBytes = 300 * 1024

    static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw IconError.format }
        let meta = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard meta.isRegularFile == true,meta.isSymbolicLink != true,
              let size = meta.fileSize, size > 0, size <= limit else { throw IconError.format }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount:limit+1),data.count == size else { throw IconError.format }
        return data
    }

    /// Originals never become dependencies of the Dock. Normalize once, strip
    /// metadata and preserve alpha with a transparent, square canvas.
    static func load(_ url: URL) throws -> Data {
        let data = try read(url,limit:maxSource)
        if url.pathExtension.lowercased() == "svg" {
            let svg = IconVector()
            guard svg.accepts(data),let source = NSImage(data:data) else { throw IconError.unsafe }
            let factor = CGFloat(side)/max(1,source.size.width,source.size.height)
            var proposed = CGRect(x:0,y:0,width:source.size.width*factor,height:source.size.height*factor)
            guard let image = source.cgImage(forProposedRect:&proposed,context:nil,hints:nil) else { throw IconError.unsafe }
            return try png(image)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png,.icns,.jpeg,.heic].contains(where:{ $0.identifier == type }) else { throw IconError.format }
        let count = CGImageSourceGetCount(source)
        guard (1...64).contains(count) else { throw IconError.format }
        var best = 0,index = 0
        for i in 0..<count {
            guard let metadata = CGImageSourceCopyPropertiesAtIndex(source,i,nil) as? [CFString:Any],
                  let w = metadata[kCGImagePropertyPixelWidth] as? Int,
                  let h = metadata[kCGImagePropertyPixelHeight] as? Int,w>0,h>0,
                  w<=16384,h<=16384,w*h<=64*1024*1024 else { throw IconError.format }
            if max(w,h) > best { best = max(w,h);index = i }
        }
        let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:side,kCGImageSourceCreateThumbnailWithTransform:true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source,index,options as CFDictionary) else { throw IconError.format }
        return try png(image)
    }

    static func png(_ image: CGImage) throws -> Data {
        guard let space = CGColorSpace(name:CGColorSpace.sRGB),
              let ctx = CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:0,space:space,
                                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw IconError.format }
        let extent = CGFloat(side)
        let factor = extent / CGFloat(max(image.width,image.height))
        let width = CGFloat(image.width)*factor,height = CGFloat(image.height)*factor
        ctx.interpolationQuality = .high
        ctx.draw(image,in:CGRect(x:(extent-width)/2,y:(extent-height)/2,width:width,height:height))
        let data = NSMutableData()
        guard let raster = ctx.makeImage(),let out = CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else { throw IconError.format }
        CGImageDestinationAddImage(out,raster,nil)
        guard CGImageDestinationFinalize(out), data.length <= maxBytes else { throw IconError.format }
        return data as Data
    }

    static func raster(_ bytes:Data) -> CGImage? {
        guard bytes.count <= maxBytes,
              let source = CGImageSourceCreateWithData(bytes as CFData,nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              props[kCGImagePropertyPixelWidth] as? Int == side, props[kCGImagePropertyPixelHeight] as? Int == side,
              CGImageSourceGetStatusAtIndex(source,0) == .statusComplete else { return nil }
        return CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
    }
}

/// Permit only static paths, shapes, transforms and local paint servers. In
/// particular, no imported markup, images, scripts, CSS or external references.
private final class IconVector: NSObject, XMLParserDelegate {
    private static let shapes: Set<String> = ["svg","path","g","rect","line","polyline","polygon","circle","ellipse","defs","linearGradient","radialGradient","stop","title","desc","clipPath"]
    private static let attributes: Set<String> = ["xmlns","width","height","viewBox","version","d","id","role","aria-hidden",
        "x","y","x1","y1","x2","y2","cx","cy","r","rx","ry","fx","fy","points","transform","preserveAspectRatio",
        "opacity","fill","fill-rule","fill-opacity","clip-rule","clip-path","color","stroke","stroke-width","stroke-opacity",
        "stroke-linejoin","stroke-linecap","stroke-miterlimit","stroke-dasharray","stroke-dashoffset",
        "gradientUnits","gradientTransform","offset","stop-color","stop-opacity","vector-effect"]
    private var depth = 0
    private var nodes = 0
    private var failed = false
    func accepts(_ data: Data) -> Bool {
        guard data.count <= 512*1024,let raw = String(data:data,encoding:.utf8),
              !raw.contains("\0"), !raw.contains("&"),
              // Drawing apps leave comments. Everything else that begins like them may change the document.
              raw.range(of:"<!(?!--)",options:.regularExpression) == nil, !raw.contains("\\"), !raw.contains("/*") else { return false }
        let parser = XMLParser(data:data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        return parser.parse() && !failed && depth == 0 && nodes > 0
    }
    private func reject(_ parser: XMLParser) { failed = true;parser.abortParsing() }
    func parser(_ parser:XMLParser,foundProcessingInstructionWithTarget target:String,data:String?) { reject(parser) }
    func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes fields:[String:String]) {
        depth += 1;nodes += 1
        guard depth <= 40,nodes <= 4096,Self.shapes.contains(name),(depth == 1) == (name == "svg") else { return reject(parser) }
        for (key,value) in fields {
            // A name for a style sheet, and there is none.
            if key == "class" { continue }
            guard Self.attributes.contains(key),!value.contains("%3A") else { return reject(parser) }
            if key == "xmlns" {
                guard value == "http://www.w3.org/2000/svg" else { return reject(parser) }
                continue
            }
            if value.contains(":") || value.contains("/") || value.contains("@") { return reject(parser) }
            if value.localizedCaseInsensitiveContains("url") {
                guard ["fill","stroke","clip-path"].contains(key),
                      value.range(of:#"^url\(#[a-zA-Z0-9_.-]+\)$"#,options:.regularExpression) != nil else { return reject(parser) }
            }
            if key == "width" || key == "height" {
                let number = value.hasSuffix("px") ? value.dropLast(2):value.hasSuffix("%") ? value.dropLast():value[...]
                guard let length = Double(number),length.isFinite,(0...8192).contains(length) else { return reject(parser) }
            }
        }
    }
    func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) { depth -= 1 }
}
