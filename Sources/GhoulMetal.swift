import CoreGraphics
import Foundation

/// CPU rendering runs once per tile, independently of hover size or display.
enum GhoulMetal {
    static let side = 192
    private static let bounds = CGRect(x:0,y:0,width:side,height:side)
    private static let space = CGColorSpace(name:CGColorSpace.sRGB)

    private static func bitmap() -> CGContext? {
        guard let space else { return nil }
        return CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:4*side,
                         space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Shared graphite surface with a subtle light along the rim.
    static let graphite: CGImage? = {
        guard let ctx = bitmap(), let space else { return nil }
        ctx.scaleBy(x:CGFloat(side)/100,y:CGFloat(side)/100)
        let path = CGMutablePath()
        path.move(to:.init(x:33,y:2))
        for i in 0..<4 {
            let t = CGAffineTransform(translationX:50,y:50).rotated(by:CGFloat(i) * .pi / 2)
                .translatedBy(x:-50,y:-50)
            path.addLine(to:.init(x:67,y:2),transform:t)
            path.addCurve(to:.init(x:98,y:33),control1:.init(x:90,y:2),control2:.init(x:98,y:10),transform:t)
        }
        path.closeSubpath()
        ctx.addPath(path)
        ctx.clip()
        let ramp:[CGFloat] = [0.20,0.20,0.20,1, 0.116,0.116,0.12,1, 0.041,0.041,0.045,1, 0.068,0.068,0.074,1]
        if let g = CGGradient(colorSpace:space,colorComponents:ramp,locations:[0,0.28,0.82,1],count:4) {
            ctx.drawLinearGradient(g,start:.init(x:25,y:100),end:.init(x:57,y:0),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
        ctx.addPath(path)
        ctx.setLineWidth(4)
        ctx.setStrokeColor(gray:0.85,alpha:0.05)
        ctx.strokePath()
        ctx.addPath(path)
        ctx.setLineWidth(1.3)
        ctx.setStrokeColor(gray:0.8,alpha:0.16)
        ctx.strokePath()
        return ctx.makeImage()
    }()

    static func render(key: String, source: CGImage?) -> CGImage? {
        guard let mask = bitmap(), let canvas = bitmap(), let graphite else { return nil }
        mask.translateBy(x:0,y:CGFloat(side))
        mask.scaleBy(x:CGFloat(side)/100,y:-CGFloat(side)/100)
        mask.setLineCap(.round)
        mask.setLineJoin(.round)
        let mark = GhoulMask(c:mask)
        if !(mark.brands(key) || mark.system(key) || mark.apps(key)
             || mark.utility(key) || mark.more(key)) {
            guard let source, let stamp = stencil(source) else { return nil }
            mask.translateBy(x:0,y:100)
            mask.scaleBy(x:1,y:-1)
            mask.draw(stamp,in:CGRect(x:13,y:13,width:74,height:74))
        }
        guard let emblem = relief(mask) else { return nil }
        canvas.draw(graphite,in:bounds)
        canvas.setShadow(offset:CGSize(width:1,height:-5),blur:6,color:CGColor(gray:0,alpha:0.96))
        canvas.draw(emblem,in:bounds)
        return canvas.makeImage()
    }

    /// The red channel is the metal coverage. The green channel is the
    /// silver portion, so antialiased edges and inlaid pieces share a bevel.
    private static func relief(_ mask: CGContext) -> CGImage? {
        guard let ink = mask.data?.assumingMemoryBound(to:UInt8.self), let result = bitmap(),
              let dst = result.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        let row = side*4
        for y in 2..<(side-2) {
            for x in 2..<(side-2) {
                let i = y*row+4*x, alpha = Int(ink[i])
                if alpha == 0 { continue }
                let silver = Int(ink[i+1])
                let light = Int(ink[i+row+4]) - Int(ink[i-row-4])
                let seam = Int(ink[i+2*row+1]) - Int(ink[i-2*row+1])
                let grain = ((x*103+y*97+x*y*13) & 7) - 4
                let shine = light/4 + seam/9 + grain
                let base = 255 - (x+3*y)*123/(side*4)
                let steel = min(255,max(0,base+shine))
                let ruby = min(255,max(0,base+17+shine))
                let enamel = alpha-silver
                dst[i]   = UInt8(clamping:min(alpha, (silver*steel + enamel*ruby)/255))
                dst[i+1] = UInt8(clamping:min(alpha, (silver*steel + enamel*max(0,shine))/255))
                dst[i+2] = UInt8(clamping:min(alpha, (silver*(steel+2) + enamel*max(4,34+shine))/255))
                dst[i+3] = UInt8(alpha)
            }
        }
        return result.makeImage()
    }

    /// Keep a new application's own silhouette. For a solid square icon, sample
    /// its outer band and separate the logo by contrast against that backdrop.
    private static func stencil(_ source: CGImage) -> CGImage? {
        guard let ctx = bitmap(), let p = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        let ratio = CGFloat(side)/CGFloat(max(source.width,source.height))
        let w = CGFloat(source.width)*ratio, h = CGFloat(source.height)*ratio
        ctx.interpolationQuality = .high
        ctx.draw(source,in:CGRect(x:(bounds.width-w)/2,y:(bounds.height-h)/2,width:w,height:h))
        var left = side, right = 0, top = side, bottom = 0, count = 0
        for y in 0..<side {
            for x in 0..<side where p[(y*side+x)*4+3] >= 128 {
                left = min(left,x)
                right = max(right,x)
                top = min(top,y)
                bottom = max(bottom,y)
                count += 1
            }
        }
        guard count > 0 else { return nil }
        let span = max(right-left,bottom-top)+1
        let cx = (right+left)/2, cy = (bottom+top)/2
        let area = span*span
        var distance = [UInt8](repeating:0,count:side*side)
        var strong = 0
        if count > area*85/100 {
            // The median ignores text and marks touching just one edge. Taking
            // this per channel preserves dark glyphs as well as light ones.
            let inset = span/16
            var band = [Int]()
            for y in top...bottom {
                for x in left...right where min(x-left,right-x,y-top,bottom-y) == inset {
                    if p[(y*side+x)*4+3] > 240 { band.append((y*side+x)*4) }
                }
            }
            if !band.isEmpty {
                let edge = (0..<3).map { k in Int(band.map { p[$0+k] }.sorted()[band.count/2]) }
                for y in top...bottom {
                    for x in left...right {
                        let i = y*side+x
                        // Ignore the specular edge of the source squircle.
                        let dx = x-cx, dy = y-cy
                        if p[i*4+3] < 225 || dx*dx + dy*dy > area/4 { continue }
                        let r = abs(Int(p[i*4])-edge[0])
                        let g = abs(Int(p[i*4+1])-edge[1])
                        let b = abs(Int(p[i*4+2])-edge[2])
                        let diff = max(r,g,b)
                        let tone = (r*2+g*3+b)/6
                        distance[i] = UInt8(clamping:min((diff-20)*4,108+tone*2/3))
                        if diff > 50 { strong += 1 }
                    }
                }
            }
        }
        let logo = strong > area/80 && strong < area*70/100
        for y in 0..<side {
            for x in 0..<side {
                let i = (side*y+x)*4
                let luma = (Int(p[i])+Int(p[i+1])*2+Int(p[i+2]))/4
                let value = logo ? Int(distance[i/4]) : (Int(p[i+3])*5 + luma*3)/8
                let ink = UInt8(clamping:min(value,Int(p[i+3])))
                p[i] = ink
                // A diagonal facet on the mark, away from the running indicator.
                p[i+1] = x-cx+y-cy > span/4 ? 0 : ink
                p[i+2] = p[i+1]
                p[i+3] = ink
            }
        }
        let length = logo ? max(1,span*9/10) : span
        let box = CGRect(x:max(0,min(side-length,cx-length/2)),y:max(0,min(side-length,cy-length/2)),width:length,height:length)
        return ctx.makeImage()?.cropping(to:box)
    }
}
