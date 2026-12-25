import Foundation
import CoreGraphics

@main
enum StudioBoundsTests {
    static func sample(w:Int,h:Int,paint:(CGContext)->Void) -> CGImage {
        let g = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                          space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        paint(g)
        return g.makeImage()!
    }
    static func color(_ image:CGImage,_ x:Int,_ y:Int) -> [Int] {
        var data = [UInt8](repeating:0,count:4)
        data.withUnsafeMutableBytes { bytes in
            let g = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                              space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            g.draw(image.cropping(to:CGRect(x:x,y:y,width:1,height:1))!,in:.init(x:0,y:0,width:1,height:1))
        }
        return data.map(Int.init)
    }
    static func main() throws {
        let display = StudioDisplay(number:19,frame:.init(x:0,y:0,width:1000,height:700),pixels:.init(width:2000,height:1400))
        let other = StudioDisplay(number:12,frame:.init(x:-800,y:100,width:800,height:800),pixels:.init(width:800,height:800))
        let r = CGRect(x:1.5,y:9.5,width:413,height:122.5)
        precondition(display.crop(display.desktop(r)) == r)
        precondition(other.crop(other.desktop(r)) == r)
        let saved = try JSONDecoder().decode(StudioLastArea.self,from:JSONEncoder().encode(StudioLastArea(display:display,area:r)))
        precondition(saved.match([other]) == nil && saved.match([other,display])?.0 == 1)
        var moved = display;moved.frame.origin.x = -100
        precondition(saved.match([moved])?.1 == r)
        moved.pixels.width -= 100
        precondition(saved.match([moved]) == nil)
        let start = CGPoint(x:500,y:350)
        for p in [CGPoint(x:23,y:15),.init(x:920,y:90),.init(x:982,y:689),.init(x:13,y:645)] {
            for aspect in StudioSizing.ratios {
                let sizing = StudioSizing(aspect:aspect)
                let rect = sizing.drag(start,p,on:display)!
                precondition(rect.contains(CGPoint(x:rect.midX,y:rect.midY)))
                precondition(display.local.contains(rect) && abs(rect.width-rect.height*sizing.ratio!) <= 0.8)
            }
            let fixed = StudioSizing(width:1920,height:1080).drag(start,p,on:display)!
            precondition(fixed.width == 960 && fixed.height == 540 && display.local.contains(fixed))
            precondition(StudioSizing(width:1080,height:1920).drag(start,p,on:display) == nil)
        }
        let edges = sample(w:280,h:240) { c in
            c.setFillColor(gray:1,alpha:1);c.fill(.init(x:32,y:60,width:101,height:130))
        }
        let aligned = StudioEdges.align(CGRect(x:31,y:54,width:110,height:119),in:edges,scale:1)
        precondition(aligned == .init(x:32,y:50,width:101,height:130),"\(aligned)")
        precondition(StudioEdges.snap(.init(x:100,y:110),in:edges,scale:1) == .init(x:100,y:110))
        precondition(StudioEdges.snap(.init(x:15,y:45),in:edges,scale:2).x == 16)
        let left = sample(w:800,h:800) { c in
            c.setFillColor(red:1,green:0,blue:0,alpha:1);c.fill(.init(x:0,y:0,width:800,height:800))
            c.setFillColor(red:0,green:1,blue:0,alpha:1);c.fill(.init(x:0,y:600,width:800,height:200))
        }
        let right = sample(w:2000,h:1400) { c in
            c.setFillColor(red:0,green:0,blue:1,alpha:1);c.fill(.init(x:0,y:0,width:2000,height:1400))
        }
        let mosaic = StudioMosaic(displays:[other,display],between:.init(x:-50,y:800),and:.init(x:50,y:600))!
        let result = mosaic.render([left,right])!
        precondition(result.width == 200 && result.height == 400)
        precondition(color(result,9,10) == [0,255,0,255])
        precondition(color(result,9,285) == [255,0,0,255])
        precondition(color(result,175,20)[3] == 0)
        precondition(color(result,175,230) == [0,0,255,255])
        precondition(color(result,99,270)[3] == 255 && color(result,100,270)[3] == 255)
        print("StudioBoundsTests passed: 1×/2× displays, unplug and resize, 9 ratios, exact pixels, edge detection, gap transparency and orientation")
    }
}
