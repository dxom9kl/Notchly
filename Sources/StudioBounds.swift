import Foundation
import CoreGraphics

/// Display frames use the global, bottom-up AppKit space. A crop is local
/// to its display and measured from the top left, just like a CGImage.
struct StudioDisplay:Equatable {
    var number:UInt32
    var frame:CGRect
    var pixels:CGSize
    var scale:CGFloat { pixels.width/max(1,frame.width) }
    var local:CGRect { CGRect(origin:.zero,size:frame.size) }
    func desktop(_ area:CGRect) -> CGRect {
        CGRect(x:frame.minX+area.minX,y:frame.maxY-area.maxY,width:area.width,height:area.height)
    }
    func crop(_ rect:CGRect) -> CGRect {
        CGRect(x:rect.minX-frame.minX,y:frame.maxY-rect.maxY,width:rect.width,height:rect.height)
    }
    func at(_ point:CGPoint) -> CGPoint { .init(x:frame.minX+point.x,y:frame.maxY-point.y) }
    func snapped(_ rect:CGRect) -> CGRect {
        let p = max(1,scale)
        func unit(_ x:CGFloat) -> CGFloat { (x*p).rounded()/p }
        return CGRect(x:unit(rect.minX),y:unit(rect.minY),width:unit(rect.maxX)-unit(rect.minX),height:unit(rect.maxY)-unit(rect.minY))
    }
}

/// Persist geometry only. A display being unplugged should never cause the
/// same rectangle on an unrelated screen to be captured.
struct StudioLastArea:Codable,Equatable {
    static let key = "studio.lastArea.v1"
    let number:UInt32
    let pixels:CGSize
    let part:CGRect
    init(display:StudioDisplay,area:CGRect) {
        number = display.number;pixels = display.pixels
        part = area.applying(.init(scaleX:display.scale,y:display.scale))
    }
    func match(_ displays:[StudioDisplay]) -> (Int,CGRect)? {
        guard let i = displays.firstIndex(where:{ $0.number == number && $0.pixels == pixels }),
              part.width >= 2,part.height >= 2,CGRect(origin:.zero,size:pixels).contains(part) else { return nil }
        let scale = 1/displays[i].scale
        return (i,part.applying(.init(scaleX:scale,y:scale)))
    }
}

struct StudioSizing:Equatable {
    static let ratios = ["1:1","16:9","9:16","4:3","3:4","3:2","2:3","16:10","21:9"]
    static let sizes = ["1280×720","1920×1080","1080×1920","1080×1080","1600×900","2560×1440","3840×2160"]
    var aspect:String = ""
    var width:Int = 0
    var height:Int = 0
    var fixed:Bool { width > 0 && height > 0 }
    var ratio:CGFloat? {
        guard Self.ratios.contains(aspect) else { return nil }
        let pair = aspect.split(separator:":").compactMap { Int($0) }
        return CGFloat(pair[0])/CGFloat(pair[1])
    }
    /// Nil means the requested pixel dimensions do not fit the display.
    func drag(_ start:CGPoint,_ end:CGPoint,on display:StudioDisplay,square:Bool = false) -> CGRect? {
        let fit = display.local,scale = display.scale
        let right = end.x >= start.x,down = end.y >= start.y
        if fixed && !square {
            let w = CGFloat(width)/scale,h = CGFloat(height)/scale
            guard w <= fit.width,h <= fit.height else { return nil }
            let x = min(fit.width-w,max(0,start.x-(right ? 0:w)))
            let y = min(fit.height-h,max(0,start.y-(down ? 0:h)))
            return display.snapped(CGRect(x:x,y:y,width:w,height:h))
        }
        var w = abs(end.x-start.x),h = abs(end.y-start.y)
        if let k = square ? CGFloat(1):ratio {
            w = min(max(w,h*k),right ? fit.width-start.x:start.x,(down ? fit.height-start.y:start.y)*k)
            h = w/k
        }
        let rect = CGRect(x:start.x-(right ? 0:w),y:start.y-(down ? 0:h),width:w,height:h)
        return display.snapped(rect.intersection(fit))
    }
    func centered(in rect:CGRect,on display:StudioDisplay) -> CGRect? {
        if fixed {
            return drag(.init(x:rect.midX-CGFloat(width)/display.scale/2,y:rect.midY-CGFloat(height)/display.scale/2),
                        .init(x:rect.midX,y:rect.midY),on:display)
        }
        guard let k = ratio else { return rect }
        let w = min(rect.width,rect.height*k),h = w/k
        return display.snapped(CGRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h))
    }
}

enum StudioEdges {
    /// Read only the bytes around one handle. This also handles wide-gamut,
    /// rotated and non-interleaved source images without guessing pixel format.
    static func snap(_ point:CGPoint,in image:CGImage,scale:CGFloat,range:Int = 7) -> CGPoint {
        let x = Int((point.x*scale).rounded()),y = Int((point.y*scale).rounded())
        let pad = max(2,min(16,range))
        let sample = CGRect(x:x-pad-1,y:y-pad-1,width:2*pad+2,height:2*pad+2)
            .intersection(CGRect(x:0,y:0,width:image.width,height:image.height))
        guard sample.width > 1,sample.height > 1,let part = image.cropping(to:sample) else { return point }
        let w = part.width,h = part.height
        var grey = [UInt8](repeating:0,count:w*h)
        let ok:Bool = grey.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(data:bytes.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                      space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else { return false }
            ctx.draw(part,in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        guard ok else { return point }
        func nearest(_ center:Int,_ start:Int,_ n:Int,_ m:Int,_ stride:Int,_ step:Int) -> CGFloat {
            var best = center,maximum = 18.0
            for i in 1..<n {
                var total = 0,votes = 0
                for j in 0..<m {
                    let offset = i*stride+j*step
                    let delta = abs(Int(grey[offset])-Int(grey[offset-stride]))
                    total += delta
                    if delta > 20 { votes += 1 }
                }
                let score = Double(total)/Double(m)-Double(abs(start+i-center))*3.4
                if votes*5 >= 2*m,score > maximum { best = start+i;maximum = score }
            }
            return CGFloat(best)/scale
        }
        return .init(x:nearest(x,Int(sample.minX),w,h,1,w),y:nearest(y,Int(sample.minY),h,w,w,1))
    }

    static func align(_ rect:CGRect,in image:CGImage,scale:CGFloat) -> CGRect {
        let a = snap(CGPoint(x:rect.minX,y:rect.midY),in:image,scale:scale,range:12)
        let b = snap(CGPoint(x:rect.maxX,y:rect.midY),in:image,scale:scale,range:12)
        let c = snap(CGPoint(x:rect.midX,y:rect.minY),in:image,scale:scale,range:12)
        let d = snap(CGPoint(x:rect.midX,y:rect.maxY),in:image,scale:scale,range:12)
        if b.x-a.x < 3 || d.y-c.y < 3 { return rect }
        return .init(x:a.x,y:c.y,width:b.x-a.x,height:d.y-c.y)
    }
}

struct StudioMosaic {
    let displays:[StudioDisplay]
    let frame:CGRect
    let scale:CGFloat
    let indices:[Int]
    init?(displays:[StudioDisplay],between a:CGPoint,and b:CGPoint) {
        let box = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y))
        let indices = displays.indices.filter { !box.intersection(displays[$0].frame).isEmpty }
        guard indices.count >= 2,let ratio = indices.map({ displays[$0].scale }).max(),ratio > 0 else { return nil }
        let union = indices.reduce(CGRect.null) { $0.union(box.intersection(displays[$1].frame)) }
        let frame = union.applying(.init(scaleX:ratio,y:ratio)).integral.applying(.init(scaleX:1/ratio,y:1/ratio))
        guard frame.width >= 2,frame.height >= 2,frame.width*ratio < 32_768,frame.height*ratio < 32_768,
              frame.width*frame.height*ratio*ratio < 80_000_000 else { return nil }
        self.displays = displays;self.frame = frame;self.scale = ratio;self.indices = indices
    }
    func render(_ sources:[CGImage]) -> CGImage? {
        guard sources.count == displays.count,
              let ctx = CGContext(data:nil,width:Int((frame.width*scale).rounded()),height:Int((frame.height*scale).rounded()),
                                  bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x:scale,y:scale)
        for i in indices {
            let display = displays[i]
            let shared = frame.intersection(display.frame)
            let part = display.crop(shared).applying(.init(scaleX:display.scale,y:display.scale)).integral
            guard let image = sources[i].cropping(to:part) else { return nil }
            let s = 1/display.scale
            let target = display.desktop(part.applying(.init(scaleX:s,y:s))).offsetBy(dx:-frame.minX,dy:-frame.minY)
            ctx.saveGState()
            ctx.clip(to:shared.offsetBy(dx:-frame.minX,dy:-frame.minY))
            ctx.interpolationQuality = .high
            ctx.draw(image,in:target)
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}
