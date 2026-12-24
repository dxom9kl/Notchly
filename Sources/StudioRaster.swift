import AppKit
import CoreImage
import Vision
import UniformTypeIdentifiers
#if canImport(CWebP)
import CWebP
#endif

enum StudioFormat: String, Codable, CaseIterable, Identifiable {
    case png, jpeg, heic, webp, avif
    var id: Self { self }
    var ext: String { self == .jpeg ? "jpg":rawValue }
    var title: String { rawValue.uppercased() }
    var identifier: String {
        switch self {
        case .png: UTType.png.identifier
        case .jpeg: UTType.jpeg.identifier
        case .heic: UTType.heic.identifier
        case .webp: UTType.webP.identifier
        case .avif: "public.avif"
        }
    }
    var type: UTType { UTType(identifier) ?? UTType(filenameExtension:ext) ?? .image }
    static let systemFormats = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
    var supported: Bool {
        #if canImport(CWebP)
        if self == .webp { return true }
        #endif
        return Self.systemFormats.contains(identifier)
    }
    func encode(_ image:CGImage,scale:CGFloat = 1,quality:Double = 0.92) -> Data? {
        let q = min(1,max(0.05,quality))
        guard supported,image.studioSize.studioAllowed else { return nil }
        #if canImport(CWebP)
        if self == .webp { return Self.encodeWebP(image,q) }
        #endif
        let bytes = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(bytes,identifier as CFString,1,nil) else { return nil }
        let density = 72 * min(8,max(0.25,scale))
        var options:[CFString:Any] = [kCGImagePropertyDPIWidth:density,kCGImagePropertyDPIHeight:density]
        // On systems advertising public.avif the exact lossless endpoint can reject
        // even a solid color. Keep the quality control in its supported lossy range.
        if self != .png { options[kCGImageDestinationLossyCompressionQuality] = self == .avif ? min(q,0.99):q }
        if self == .jpeg { options[kCGImageDestinationBackgroundColor] = CGColor(gray:1,alpha:1) }
        CGImageDestinationAddImage(dest,image,options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return bytes as Data
    }

    #if canImport(CWebP)
    private static func encodeWebP(_ image:CGImage,_ q:Double) -> Data? {
        let w = image.width,h = image.height
        guard w <= 16383,h <= 16383,let c = StudioRaster.context(image.studioSize),let data = c.data else { return nil }
        c.draw(image,in:CGRect(origin:.zero,size:image.studioSize))
        let rgba = data.assumingMemoryBound(to:UInt8.self)
        // Core Graphics uses premultiplied channels. The WebP RGBA encoder expects straight alpha.
        if image.alphaInfo != .none && image.alphaInfo != .noneSkipFirst && image.alphaInfo != .noneSkipLast {
            for i in stride(from:0,to:w*h*4,by:4) {
                let a = Int(rgba[i+3])
                if a == 0 || a == 255 { continue }
                for j in 0..<3 { rgba[i+j] = UInt8(clamping:(Int(rgba[i+j])*255+a/2)/a) }
            }
        }
        var result:UnsafeMutablePointer<UInt8>?
        let length = q == 1
            ? WebPEncodeLosslessRGBA(rgba,Int32(w),Int32(h),Int32(w*4),&result)
            : WebPEncodeRGBA(rgba,Int32(w),Int32(h),Int32(w*4),Float(q*100),&result)
        guard let result else { return nil }
        defer { WebPFree(result) }
        return length > 0 ? Data(bytes:result,count:length):nil
    }
    #endif
}

extension CGImage {
    var studioSize: CGSize { CGSize(width:width,height:height) }
    var studioBounds: CGRect { CGRect(origin:.zero,size:studioSize) }
}

enum StudioRaster {
    static let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
    static let ci = CIContext(options:[.cacheIntermediates:false,.workingColorSpace:rgb])
    static func context(_ size:CGSize) -> CGContext? {
        let size = CGSize(width:size.width.rounded(),height:size.height.rounded())
        guard size.studioAllowed else { return nil }
        return CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,
                         bytesPerRow:Int(size.width)*4,space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    static func color(_ rgb:UInt32,_ alpha:CGFloat = 1) -> CGColor {
        CGColor(srgbRed:CGFloat(rgb>>16&255)/255,green:CGFloat(rgb>>8&255)/255,blue:CGFloat(rgb&255)/255,alpha:alpha)
    }
    static func ink(on rgb:UInt32) -> UInt32 {
        let r = Int(rgb>>16&255),g = Int(rgb>>8&255),b = Int(rgb&255)
        return 299*r+587*g+114*b > 151000 ? 0x101018:0xffffff
    }
    static func draw(_ image:CGImage,in rect:CGRect,on c:CGContext) {
        c.saveGState()
        c.translateBy(x:rect.minX,y:rect.maxY)
        c.scaleBy(x:1,y:-1)
        c.draw(image,in:CGRect(origin:.zero,size:rect.size))
        c.restoreGState()
    }
    static func sample(_ image:CGImage,at p:CGPoint) -> UInt32? {
        guard image.studioBounds.contains(p),let c = context(.init(width:1,height:1)),
              let one = image.cropping(to:CGRect(x:floor(p.x),y:floor(p.y),width:1,height:1)),let data = c.data else { return nil }
        c.draw(one,in:CGRect(x:0,y:0,width:1,height:1))
        let bytes = data.assumingMemoryBound(to:UInt8.self)
        let a = max(1,UInt32(bytes[3]))
        func channel(_ i:Int) -> UInt32 { min(255,UInt32(bytes[i])*255/a) }
        return channel(0)<<16 | channel(1)<<8 | channel(2)
    }
    static func image(_ data:Data,maxSide:Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        return decode(source,maxSide:maxSide)
    }
    static func image(_ file:URL,maxSide:Int? = nil) -> CGImage? {
        guard file.isFileURL,let source = CGImageSourceCreateWithURL(file as CFURL,nil) else { return nil }
        return decode(source,maxSide:maxSide)
    }
    private static func decode(_ source:CGImageSource,maxSide:Int?) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        if maxSide == nil && !CGSize(width:w,height:h).studioAllowed { return nil }
        let limit = min(max(w,h),maxSide ?? max(w,h))
        let tags:[CFString:Any] = [kCGImageSourceCreateThumbnailWithTransform:true,
                                  kCGImageSourceThumbnailMaxPixelSize:limit,
                                  kCGImageSourceCreateThumbnailFromImageAlways:true,
                                  kCGImageSourceShouldCacheImmediately:true]
        return CGImageSourceCreateThumbnailAtIndex(source,0,tags as CFDictionary)
    }
    static func scaled(_ image:CGImage,by scale:CGFloat) -> CGImage? {
        if scale == 1 { return image }
        let size = CGSize(width:max(1,CGFloat(image.width)*scale),height:max(1,CGFloat(image.height)*scale))
        guard let c = context(size) else { return nil }
        c.interpolationQuality = .high
        c.draw(image,in:CGRect(x:0,y:0,width:c.width,height:c.height))
        return c.makeImage()
    }
    static func ciImage(_ input:CIImage,bounds:CGRect) -> CGImage? {
        ci.createCGImage(input,from:bounds,format:.RGBA8,colorSpace:rgb)
    }
    static func blur(_ image:CGImage,radius:CGFloat,pixels:Bool = false) -> CGImage? {
        guard radius > 0 else { return image }
        let input = CIImage(cgImage:image)
        let filter = pixels ? "CIPixellate":"CIGaussianBlur"
        let output = input.clampedToExtent().applyingFilter(filter,parameters:[pixels ? kCIInputScaleKey:kCIInputRadiusKey:radius])
        return ciImage(output,bounds:input.extent)
    }
    static func foreground(_ image:CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage:image)
        guard (try? handler.perform([request])) != nil, let result = request.results?.first, !result.allInstances.isEmpty,
              let buffer = try? result.generateMaskedImage(ofInstances:result.allInstances,from:handler,croppedToInstancesExtent:false) else { return nil }
        let input = CIImage(cvPixelBuffer:buffer)
        return ciImage(input,bounds:input.extent)
    }
    static func corrected(_ input:CGImage,_ edit:StudioCorrection) -> CGImage? {
        if edit == StudioCorrection() { return input }
        guard edit.valid,let raw = edit.cutout ? foreground(input):input else { return nil }
        var img = CIImage(cgImage:raw)
        let bounds = img.extent
        switch edit.look {
        case .original: break
        case .noir: img = img.applyingFilter("CIPhotoEffectNoir")
        case .mono: img = img.applyingFilter("CIPhotoEffectMono")
        case .sepia: img = img.applyingFilter("CISepiaTone",parameters:[kCIInputIntensityKey:0.84])
        case .chrome: img = img.applyingFilter("CIPhotoEffectChrome")
        case .fade: img = img.applyingFilter("CIPhotoEffectFade")
        case .instant: img = img.applyingFilter("CIPhotoEffectInstant")
        case .vivid: img = img.applyingFilter("CIVibrance",parameters:["inputAmount":0.95])
        }
        if edit.invert { img = img.applyingFilter("CIColorInvert") }
        img = img.applyingFilter("CIColorControls",parameters:[
            kCIInputBrightnessKey:edit.brightness,kCIInputContrastKey:edit.contrast,kCIInputSaturationKey:edit.saturation])
        if edit.sharpness > 0 {
            img = img.clampedToExtent().applyingFilter("CISharpenLuminance",parameters:[kCIInputSharpnessKey:edit.sharpness])
        }
        return ciImage(img,bounds:bounds)
    }
}

/// Thirty two-stop colors and eighteen nine-point surfaces. A small, shared
/// interpolation table also works on macOS 14 and keeps thumbnails inexpensive.
enum StudioPaint {
    static let palettes: [[UInt32]] = [
        [0xff776d,0x7646ee],[0xf09054,0x721747],[0x5297fa,0x172e76],[0x53e6bc,0x0a4e75],
        [0xfbe270,0xeb5083],[0xffecda,0xe8ad95],[0xd9fbff,0xb2beee],[0xfff8ff,0xe8dce9],
        [0xa1c7ff,0xf6c4f1],[0xa4d9b8,0xffedcd],[0xeda674,0xe44a48],[0xe9d594,0x7ca853],
        [0x3ca89b,0x164b45],[0x267eb1,0x24204a],[0x865cee,0x30095f],[0xea4790,0x451a95],
        [0x172951,0x12111f],[0x482042,0x19131e],[0x1c474a,0x0b191f],[0x6f635c,0x231f1b],
        [0xffffff,0xf0f0f2],[0xeeeeeb,0xc8c6c0],[0xe4d7ff,0x99c9fb],[0x8299ad,0x344052],
        [0x343542,0x12121a],[0x111111,0x000000],[0xff9a9e,0xfad0c4],[0xffe6bc,0xac61e6],
        [0x48f8b9,0x2679ff],[0xffcc31,0xe8451f],
        [0x170f48,0x23108d,0x543bea,0x4c259f,0xff6d82,0xbb49ca,0xfd795a,0xfdac76,0xffce9b],
        [0x1ba4ec,0xaae6ff,0x0fc1c0,0x1040ab,0x3995ff,0x1d357d,0x154870,0x6acec7,0x275f79],
        [0x164a46,0x97b85a,0xf3e5a4,0x186258,0x49883e,0x6ec596,0x034440,0x0c8e79,0xbbefbc],
        [0x752e40,0xd2605c,0xf8daa1,0xb03577,0xf89867,0xcf4150,0x7d2054,0x482350,0x72242c],
        [0x131b36,0x2e2a61,0x151136,0x171843,0x8548c7,0x242569,0x083353,0x2d87d2,0x1a315e],
        [0x130f10,0x47464c,0x181820,0x442e36,0x11151b,0x343a48,0x13141a,0x151821,0x212546],
        [0xede6fc,0xffe4e6,0xffb6b6,0xdae2ff,0xe1b8d7,0xebc6ff,0xb8bbef,0xe8e3ff,0xfce4e0],
        [0xefefee,0xbceef1,0xa5ccfa,0x86aaff,0xffdfdc,0xbdefff,0x8e95d1,0xe8d6fe,0xe6e7ff],
        [0x523b27,0x3d1322,0x883756,0xf66643,0xfab567,0xbf3c61,0x95472f,0xd27b4f,0xf1ba7a],
        [0x11222a,0x0b383f,0x307767,0x294097,0x26cda4,0x28506a,0x112741,0x163a5b,0x236377],
        [0x372170,0x8645cd,0xef467e,0x2742cc,0x7048b5,0xf7a65e,0x242278,0x534286,0xac2d60],
        [0xe5305a,0xff7823,0xfbe438,0xab1e6f,0xf34058,0xffcd41,0x6d2779,0x922b55,0xd9403f],
        [0x596681,0x4f7280,0x94a8b8,0x172041,0x393966,0x416399,0x271c47,0x202237,0x1d335b],
        [0x493374,0xf8a7b8,0xf7e0bd,0x777fd8,0xe7e6e8,0x68a1d6,0x62439a,0x385d8a,0x37437c],
        [0x687066,0xd9d5c4,0xf3e9d3,0x658278,0x82ada1,0xc4d8c4,0x346556,0x638974,0xb6cc89],
        [0x211913,0x5c361e,0x231d2e,0xc7712a,0xf7d490,0xa66948,0xb2815a,0x6c5148,0x382023],
        [0xd5cdbe,0xf8f4ed,0xe8e7e7,0xfbdec2,0xf5f1ed,0xe4ddd8,0xe4d3be,0xd6c7bf,0xfff7fc],
        [0x170e27,0x0975c4,0x31dfea,0x410156,0x3952be,0x203e8f,0xdf437e,0x3c2280,0x130d2d]
    ]
    private static let cache:NSCache<NSNumber,CGImage> = { let c = NSCache<NSNumber,CGImage>(); c.countLimit = 96;return c }()
    static func swatch(_ index:Int,mini:Bool = false) -> CGImage? {
        guard palettes.indices.contains(index) else { return nil }
        let id = NSNumber(value:index+(mini ? 48:0))
        if let cached = cache.object(forKey:id) { return cached }
        let n = mini ? 40:144
        guard let c = StudioRaster.context(.init(width:n,height:n)),let data = c.data else { return nil }
        let colors = palettes[index]
        if colors.count == 2 {
            let ramp = CGGradient(colorsSpace:StudioRaster.rgb,colors:colors.map { StudioRaster.color($0) } as CFArray,locations:nil)!
            c.drawLinearGradient(ramp,start:.init(x:0,y:n),end:.init(x:n,y:0),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        } else {
            let ptr = data.assumingMemoryBound(to:UInt8.self)
            let rgb = colors.map { color in [16,8,0].map { Double((color >> $0) & 255) } }
            let t = (0..<n).map { Double($0)/Double(n-1) }
            let envelope = t.map { sin($0 * Double.pi) }
            let shift = t.map { 0.24*cos($0*7+Double(index)) }
            for y in 0..<n {
                let fy = t[y],offset = 0.21*sin(fy*5+Double(index))
                for x in 0..<n {
                    let xx = t[x]*2+offset*envelope[x]
                    let yy = fy*2+shift[x]*envelope[y]
                    let col = min(1,max(0,Int(xx))),row = min(1,max(0,Int(yy))),i = col+row*3
                    let u = xx-Double(col),v = yy-Double(row)
                    let a = u*u*(3-2*u),b = v*v*(3-2*v)
                    let j = (x+n*y)*4
                    for k in 0...2 {
                        let top = rgb[i][k]*(1-a)+rgb[i+1][k]*a
                        let bottom = rgb[i+3][k]*(1-a)+rgb[i+4][k]*a
                        ptr[j+k] = UInt8(clamping:Int(top*(1-b)+bottom*b))
                    }
                    ptr[j+3] = 255
                }
            }
        }
        guard let image = c.makeImage() else { return nil }
        cache.setObject(image,forKey:id)
        return image
    }
    static func background(_ style:StudioFrame,custom:CGImage?,size:CGSize,in c:CGContext) {
        guard style.kind != .plain, !style.transparent else { return }
        c.saveGState()
        defer { c.restoreGState() }
        let canvas = CGRect(origin:.zero,size:size)
        c.clip(to:canvas)
        if let custom {
            let dim = custom.studioSize
            let scale = max(size.width/dim.width,size.height/dim.height)
            let rect = CGRect(x:(size.width-dim.width*scale)/2,y:(size.height-dim.height*scale)/2,
                              width:dim.width*scale,height:dim.height*scale)
            StudioRaster.draw(custom,in:rect,on:c)
        } else if let image = swatch(style.background) {
            c.interpolationQuality = .high
            StudioRaster.draw(image,in:canvas,on:c)
        }
    }
}
