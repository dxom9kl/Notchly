import Foundation
import AVFoundation
import UniformTypeIdentifiers
import ImageIO
import AppKit

enum FilmFixture {
    static func testClip(_ url:URL,seconds:Int = 3) throws {
        let count = seconds*15
        let file = CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,count,nil)!
        for i in 0..<count {
            autoreleasepool {
                let size = CGSize(width:640,height:360)
                let ctx = StudioRaster.context(size)!
                ctx.setFillColor(StudioRaster.color(0x171827));ctx.fill(CGRect(origin:.zero,size:size))
                ctx.setFillColor(StudioRaster.color(0x292940));ctx.fill(CGRect(x:0,y:310,width:640,height:50))
                for (i,rgb) in [UInt32(0xf35c76),0xf6ba4b,0x4ed693].enumerated() {
                    ctx.setFillColor(StudioRaster.color(rgb));ctx.fillEllipse(in:.init(x:17+i*24,y:327,width:13,height:13))
                }
                ctx.setFillColor(StudioRaster.color(0xae9cee))
                ctx.fill(.init(x:0,y:0,width:CGFloat(i+1)/CGFloat(count)*640,height:6))
                ctx.setFillColor(StudioRaster.color(0xffba4f))
                let p = CGFloat(i)/CGFloat(count)
                ctx.fillEllipse(in:CGRect(x:20+500*p,y:140+53*cos(p*2*CGFloat.pi),width:88,height:88))
                ctx.setFillColor(StudioRaster.color(0xe25177));ctx.fill(.init(x:22,y:18,width:93,height:42))
                ctx.setFillColor(StudioRaster.color(0x35e798));ctx.fill(.init(x:522,y:238,width:92,height:37))
                let delay = (Int((Double(i+1)/15*100).rounded())-Int((Double(i)/15*100).rounded()))
                CGImageDestinationAddImage(file,ctx.makeImage()!,
                    [kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:Double(delay)/100]] as CFDictionary)
            }
        }
        precondition(CGImageDestinationFinalize(file))
    }
}
