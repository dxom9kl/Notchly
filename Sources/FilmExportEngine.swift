import Foundation
import AVFoundation
import UniformTypeIdentifiers
import ImageIO
import Combine

/// Multiple Studio windows can encode at once. Start and finish are posted
/// in order from the same job, including cancellation and error exits.
@MainActor
enum FilmEncoding {
    static let active = CurrentValueSubject<Bool, Never>(false)
    private static var jobs = 0

    static func change(_ delta: Int) {
        jobs += delta
        if active.value != (jobs > 0) { active.send(jobs > 0) }
    }
}

struct FilmJob {
    let source:FilmSource
    var camera:FilmSource?
    var signals = FilmSignals()
    let edit:FilmEdit
    let profile:FilmExport
    var timeline:FilmTimeline { .init(edit) }
    var size:CGSize { profile.output(source.size,edit) }
    var canCopy:Bool {
        profile.canCopy(source:source.url,size:source.size,edit:edit,duration:source.duration,rate:source.fps,
                        signals:signals,camera:camera != nil) && source.sounds <= 1
    }
    func validate() throws {
        guard edit.valid(source.duration),signals.valid,timeline.usable,profile.valid,size.studioAllowed else { throw FilmError.project }
        if profile.format == .gif,ceil(timeline.duration*Double(profile.gifFPS)) > 150_000 { throw FilmError.format }
        if profile.format == .mp4,max(size.width,size.height) > 8192 { throw FilmError.format }
    }
    func poster() async throws -> CGImage {
        let time = timeline.source(0)
        async let primary = source.preview(at:time,side:768)
        async let second = camera?.preview(at:time,side:256)
        let target = profile.output(source.size,edit,preview:600)
        guard let renderer = FilmRenderer(edit:edit,signals:signals,source:source.size,output:target,duration:source.duration),
              let photo = try await renderer.image(primary,camera:second,at:time) else { throw FilmError.empty }
        return photo
    }
    /// Work on a sibling file until all encoders and media checks finish.
    /// A cancellation or error leaves an existing destination unchanged.
    func write(to destination:URL,replace:Bool = false,allowPassThrough:Bool = true,progress:@escaping @Sendable (Double)->Void = { _ in }) async throws {
        try validate();try Task.checkCancellation()
        let fm = FileManager.default,dir = destination.deletingLastPathComponent()
        let url = destination.resolvingSymlinksInPath().standardizedFileURL
        guard destination.isFileURL,url != source.url.resolvingSymlinksInPath().standardizedFileURL,
              url != camera?.url.resolvingSymlinksInPath().standardizedFileURL,
              destination.pathExtension.lowercased() == profile.format.rawValue else { throw FilmError.output }
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let temp = dir.appendingPathComponent(".notchly-"+UUID().uuidString+"."+profile.format.rawValue)
        defer { try? fm.removeItem(at:temp) }
        progress(0)
        if allowPassThrough && canCopy {
            try fm.copyItem(at:source.url,to:temp)
        } else {
            DispatchQueue.main.async { FilmEncoding.change(1) }
            defer { DispatchQueue.main.async { FilmEncoding.change(-1) } }
            let frames = try FilmFrameStream(self)
            if profile.format == .gif { try frames.gif(to:temp,progress:progress) }
            else {
                let sound = try await FilmSound.prepare(source,edit,timeline)
                try await frames.mp4(to:temp,audio:sound,progress:progress)
            }
        }
        try Task.checkCancellation()
        guard (try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) > 0 else { throw FilmError.empty }
        let check = try await FilmSource.load(temp)
        guard check.duration > 0,check.size == size,abs(check.duration-timeline.duration) <= max(0.15,2/Double(profile.cadence)) else {
            throw FilmError.output
        }
        try Task.checkCancellation()
        if replace,fm.fileExists(atPath:destination.path) {
            guard (try destination.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])).isRegularFile == true,
                  try destination.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else { throw FilmError.output }
            _ = try fm.replaceItemAt(destination,withItemAt:temp)
        } else {
            try StudioCommit.publish(temp,at:destination)
        }
        progress(1)
    }
}

enum FilmCodec {
    // ScreenCaptureKit and the drawing surface supply sRGB. If the encoder
    // only accepts Rec.709, render into that transfer curve before tagging it.
    private static var transfer:String {
        if #available(macOS 15,*) { return AVVideoTransferFunction_IEC_sRGB }
        return AVVideoTransferFunction_ITU_R_709_2
    }
    private static let outputSpace:CGColorSpace = {
        if #available(macOS 15,*) { return StudioRaster.rgb }
        return CGColorSpace(name:CGColorSpace.itur_709) ?? StudioRaster.rgb
    }()
    static func settings(size:CGSize,profile:FilmExport) -> [String:Any] {
        let codec:AVVideoCodecType = size.width > 4096 || size.height > 4096 || size.width*size.height > 9_000_000 ? .hevc:.h264
        var settings:[String:Any] = [
            AVVideoAverageBitRateKey:profile.bitRate(size),
            AVVideoExpectedSourceFrameRateKey:profile.fps,
            AVVideoMaxKeyFrameIntervalDurationKey:2.0,
            AVVideoAllowFrameReorderingKey:false
        ]
        if codec == .h264 { settings[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        return [AVVideoCodecKey:codec,AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),
                AVVideoCompressionPropertiesKey:settings,AVVideoColorPropertiesKey:[
                    AVVideoColorPrimariesKey:AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey:transfer,
                    AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_709_2]]
    }
    static func pixels(_ size:CGSize) -> [String:Any] {
        [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:Int(size.width),
         kCVPixelBufferHeightKey as String:Int(size.height),kCVPixelBufferCGImageCompatibilityKey as String:true,
         kCVPixelBufferCGBitmapContextCompatibilityKey as String:true,kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]]
    }
    static func paint(_ pixel:CVPixelBuffer,_ draw:(CGContext)->Void) throws {
        guard CVPixelBufferLockBaseAddress(pixel,[]) == kCVReturnSuccess else { throw FilmError.output }
        defer { CVPixelBufferUnlockBaseAddress(pixel,[]) }
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let data = CVPixelBufferGetBaseAddress(pixel),
              let context = CGContext(data:data,width:CVPixelBufferGetWidth(pixel),height:CVPixelBufferGetHeight(pixel),
                                      bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(pixel),
                                      space:outputSpace,bitmapInfo:flags) else { throw FilmError.output }
        CVBufferSetAttachment(pixel,kCVImageBufferCGColorSpaceKey,outputSpace,.shouldPropagate)
        draw(context)
    }
}

/// Single-use reader and compositor. Thread-confined to one export job.
final class FilmFrameStream {
    let job:FilmJob
    let timeline:FilmTimeline
    let main:FilmReadHead
    let camera:FilmReadHead?
    let renderer:FilmRenderer
    let frames:Int
    let fps:Int
    private let step:CMTime
    init(_ job:FilmJob) throws {
        try job.validate()
        self.job = job
        let line = job.timeline
        timeline = line
        main = try FilmReadHead(job.source,from:line.source(0))
        camera = job.edit.style.camera ? try job.camera.map { try FilmReadHead($0,from:line.source(0)) }:nil
        guard let scene = FilmRenderer(edit:job.edit,signals:job.signals,source:job.source.size,output:job.size,duration:job.source.duration) else {
            throw FilmError.format
        }
        renderer = scene
        fps = job.profile.cadence
        // Preserve NTSC timing when the editor kept the source rate. Rounding
        // 29.97 to 30 would add an extra duplicate roughly every 33 seconds.
        let fractional = job.profile.format == .mp4 && job.source.usesFractionalRate(job.profile.cadence)
        step = fractional ? CMTime(value:1001,timescale:Int32(fps)*1000):CMTime(value:1,timescale:Int32(fps))
        frames = max(1,Int(ceil(line.duration/step.seconds-0.000001)))
    }
    // A single job owns a fixed renderer, camera and edit. Only a hold
    // repeats source time. Do not retain an extra buffer during normal playback.
    private func time(_ index:Int) -> Double { timeline.source(Double(index)*step.seconds) }
    private func repeats(_ index:Int, _ t:Double) -> Bool {
        index + 1 < frames && time(index + 1) == t
    }
    private func frame(at t:Double) throws -> (CGImage,CGImage?) {
        try Task.checkCancellation()
        let photo = try main.picture(at:t)
        let face = try camera?.picture(at:t)
        return (photo,face)
    }
    /// ImageIO keeps every picture until a GIF is complete, for a whole display 900 MB per second of film.
    /// So it writes a few at a time, and their blocks go into one file.
    func gif(to url:URL,progress:(Double)->Void) throws {
        guard FileManager.default.createFile(atPath:url.path,contents:nil) else { throw FilmError.output }
        let file = try FileHandle(forWritingTo:url)
        defer { try? file.close() }
        let portion = max(1,min(16,Int(24_000_000/(renderer.output.width*renderer.output.height))))
        var elapsed = 0
        var held: CGImage?
        for first in stride(from:0,to:frames,by:portion) {
            let last = min(frames,first+portion)
            try autoreleasepool {
                let part = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(part,UTType.gif.identifier as CFString,last-first,nil) else { throw FilmError.output }
                CGImageDestinationSetProperties(dest,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
                for i in first..<last {
                    try Task.checkCancellation()
                    let t = time(i)
                    let image:CGImage
                    if let held { image = held }
                    else {
                        let (source,face) = try frame(at:t)
                        guard let painted = renderer.image(source,camera:face,at:t) else { throw FilmError.format }
                        image = painted
                    }
                    held = repeats(i,t) ? image : nil
                    // GIF stores integer hundredths. Distribute rounding instead
                    // of accumulating e.g. a 5% timing error for 15 fps.
                    let until = min(timeline.duration,Double(i+1)/Double(fps))
                    let end = max(elapsed+2,Int((until*100).rounded()))
                    let delay = Double(end-elapsed)/100
                    elapsed = end
                    let options = [kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:delay,
                                                                   kCGImagePropertyGIFUnclampedDelayTime:delay]]
                    CGImageDestinationAddImage(dest,image,options as CFDictionary)
                }
                guard CGImageDestinationFinalize(dest),let blocks = Self.blocks(part as Data,first:first == 0) else { throw FilmError.output }
                try file.write(contentsOf:blocks)
            }
            progress(0.94*Double(last)/Double(frames))
        }
        try Task.checkCancellation()
        try file.write(contentsOf:Data([0x3b]))
    }
    /// The pictures of a short GIF without its end. Only the first one keeps its head, later pictures take the palette of their own file along.
    private static func blocks(_ data:Data,first:Bool) -> Data? {
        let b = [UInt8](data)
        guard b.count > 13,b.starts(with:Array("GIF8".utf8)) else { return nil }
        let table = b[10]&0x80 == 0 ? 0:3<<(Int(b[10]&7)+1)
        func end(_ from:Int) -> Int? {
            var n = from
            while n < b.count { let length = Int(b[n]);n += 1+length;if length == 0 { return n } }
            return nil
        }
        guard 13+table < b.count else { return nil }
        var i = 13+table,out = first ? Data(b[..<i]):Data()
        while i < b.count {
            if b[i] == 0x3b { return out }
            guard i+10 < b.count else { return nil }
            if b[i] == 0x21,let next = end(i+2) {
                if first || b[i+1] == 0xf9 { out += b[i..<next] }
                i = next
            } else if b[i] == 0x2c {
                let own = b[i+9]&0x80 == 0 ? 0:3<<(Int(b[i+9]&7)+1)
                guard let next = end(i+11+own) else { return nil }
                if first || own > 0 { out += b[i..<next] }
                else { out += b[i..<i+9];out.append(b[i+9]&0x60|0x80|b[10]&7);out += b[13..<13+table];out += b[i+10..<next] }
                i = next
            } else { return nil }
        }
        return nil
    }
    func mp4(to url:URL,audio:FilmSound?,progress:(Double)->Void) async throws {
        let writer = try AVAssetWriter(outputURL:url,fileType:.mp4)
        let settings = FilmCodec.settings(size:renderer.output,profile:job.profile)
        guard writer.canApply(outputSettings:settings,forMediaType:.video) else { throw FilmError.format }
        let video = AVAssetWriterInput(mediaType:.video,outputSettings:settings)
        video.expectsMediaDataInRealTime = false
        video.mediaTimeScale = max(600,step.timescale)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:video,sourcePixelBufferAttributes:FilmCodec.pixels(renderer.output))
        guard writer.canAdd(video) else { throw FilmError.format }
        writer.add(video)
        let inputs = try audio?.attach(to:writer,mixed:job.edit.style.mix) ?? []
        writer.shouldOptimizeForNetworkUse = true
        guard writer.startWriting() else { throw writer.error ?? FilmError.format }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime:.zero)
        guard let pool = adaptor.pixelBufferPool else { throw FilmError.output }
        var held: CVPixelBuffer?
        var index = 0,lastProgress = ProcessInfo.processInfo.systemUptime
        while index < frames || inputs.contains(where:{ !$0.done }) {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? FilmError.output }
            var advanced = false
            if index < frames,video.isReadyForMoreMediaData {
                try autoreleasepool {
                    let t = time(index)
                    let pixel:CVPixelBuffer
                    if let held { pixel = held }
                    else {
                        var buffer:CVPixelBuffer?
                        guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&buffer) == kCVReturnSuccess,let buffer else { throw FilmError.output }
                        let (image,face) = try frame(at:t)
                        try FilmCodec.paint(buffer) { renderer.draw(image,camera:face,at:t,in:$0) }
                        pixel = buffer
                    }
                    // Append an immutable frame with a new PTS for every tick.
                    held = repeats(index,t) ? pixel : nil
                    let pts = CMTime(value:Int64(index)*step.value,timescale:step.timescale)
                    guard adaptor.append(pixel,withPresentationTime:pts) else { throw writer.error ?? FilmError.output }
                }
                index += 1;advanced = true
                if index == frames { video.markAsFinished() }
                if index%max(1,fps/12) == 0 { progress(0.94*Double(index)/Double(frames)) }
            }
            // Once AVFoundation backpressures the video track it can be
            // waiting for an audio sample beyond a silence or freeze gap.
            // Let the muxer request that packet even if it is far ahead.
            let waiting = index == frames || !video.isReadyForMoreMediaData
            let ceiling = waiting ? Double.infinity:Double(index)*step.seconds+0.4
            for input in inputs where !input.done {
                if try input.pump(through:ceiling) { advanced = true }
            }
            if advanced { lastProgress = ProcessInfo.processInfo.systemUptime }
            else {
                if ProcessInfo.processInfo.systemUptime-lastProgress > 45 { throw FilmError.timeout }
                try await Task.sleep(for:.milliseconds(2))
            }
        }
        try Task.checkCancellation()
        writer.endSession(atSourceTime:.film(timeline.duration))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FilmError.output }
    }
}
