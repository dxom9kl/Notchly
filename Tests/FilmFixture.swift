import Foundation
import AVFoundation
import UniformTypeIdentifiers
import ImageIO
import AppKit

enum FilmFixture {
    /// An orientation tag like a phone recording, with asymmetric corner
    /// colors to catch mirroring, upside-down frames and clipping.
    static func portrait(_ url:URL,size:CGSize,rate:Int,ntsc:Bool) async throws {
        let writer = try AVAssetWriter(outputURL:url,fileType:.mp4)
        var preset = FilmExport();preset.fps = rate
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:FilmCodec.settings(size:size,profile:preset))
        let scale = Int32(rate*1000)
        input.mediaTimeScale = scale
        input.transform = CGAffineTransform(a:0,b:1,c:-1,d:0,tx:size.height,ty:0)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:FilmCodec.pixels(size))
        guard writer.canAdd(input) else { throw FilmError.format }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FilmError.output }
        writer.startSession(atSourceTime:.zero)
        guard let pool = adaptor.pixelBufferPool else { throw FilmError.output }
        var image:CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&image) == kCVReturnSuccess,let image else { throw FilmError.output }
        try FilmCodec.paint(image) { c in
            c.setFillColor(StudioRaster.color(0x1a303e))
            c.fill(CGRect(origin:.zero,size:size))
            for (x,y,ink) in [(0.0,0.0,UInt32(0xe7355a)),(0.0,0.8,0x334de0),(0.8,0.0,0xf5ab3b),(0.8,0.8,0x40d998)] {
                c.setFillColor(StudioRaster.color(ink))
                c.fill(CGRect(x:x*size.width,y:y*size.height,width:size.width/5,height:size.height/5))
            }
        }
        let increment:Int64 = ntsc ? 1001:1000
        for frame in 0..<rate {
            var attempts = 0
            while !input.isReadyForMoreMediaData {
                attempts += 1
                guard writer.status == .writing,attempts < 4500 else { throw FilmError.timeout }
                try await Task.sleep(for:.milliseconds(2))
            }
            guard adaptor.append(image,withPresentationTime:CMTime(value:Int64(frame)*increment,timescale:scale)) else {
                throw writer.error ?? FilmError.output
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime:CMTime(value:Int64(rate)*increment,timescale:scale))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FilmError.output }
    }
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
