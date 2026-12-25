import Foundation
import AVFoundation
import CoreGraphics

/// Synthetic opaque frames and zero-filled PCM buffers only. This suite never
/// opens devices, requests permissions or connects to ScreenCaptureKit.
@main
enum FilmLiveTests {
    static func pixel(_ n:Int,size:CGSize,face:Bool) throws -> CVPixelBuffer {
        var frame:CVPixelBuffer?
        let options = [kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true]
        guard CVPixelBufferCreate(nil,Int(size.width),Int(size.height),kCVPixelFormatType_32BGRA,options as CFDictionary,&frame) == kCVReturnSuccess,
              let frame else { throw FilmError.empty }
        try FilmCodec.paint(frame) { c in
            c.setFillColor(StudioRaster.color(face ? 0x734ff3:0x18242c))
            c.fill(CGRect(origin:.zero,size:size))
            c.setFillColor(StudioRaster.color(0xffdd74))
            c.fillEllipse(in:.init(x:CGFloat(n%60)*size.width/65,y:size.height*0.5,width:14,height:14))
        }
        return frame
    }
    static func silence(_ format:AVAudioFormat,at host:Double) -> CMSampleBuffer {
        let frames = 1600
        let size = frames*4
        var block:CMBlockBuffer?
        precondition(CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:size,
            blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:size,flags:0,blockBufferOut:&block) == noErr)
        precondition(CMBlockBufferFillDataBytes(with:0,blockBuffer:block!,offsetIntoDestination:0,dataLength:size) == noErr)
        var sample:CMSampleBuffer?
        precondition(CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:kCFAllocatorDefault,dataBuffer:block!,
            formatDescription:format.formatDescription,sampleCount:frames,presentationTimeStamp:.film(host),
            packetDescriptions:nil,sampleBufferOut:&sample) == noErr)
        return sample!
    }
    static func gaps(_ folder:URL) async throws {
        let size = CGSize(width:192,height:108)
        let page = try pixel(0,size:size,face:false)
        let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:48000,channels:2,interleaved:true)!
        for test in 0..<4 {
            // 0 no sound requested, 1 both requested but missing, 2 both
            // delivered with a late route reset, 3 disconnected before start.
            let plan = FilmLivePlan(size:size,fps:30,system:test == 1 || test == 2,microphone:test > 0)
            let file = folder.appendingPathComponent("Gap-\(test).mov")
            let sink = try FilmLiveWriter(url:file,plan:plan)
            if test == 3 { precondition(sink.disconnectMicrophone()) }
            let count = test == 2 ? 126:21
            let start = 912.3
            for index in 0..<count {
                let t = start+Double(index)/30
                sink.image(page,source:.screen,host:t)
                if index == 29 && test == 2 {
                    precondition(sink.disconnectMicrophone() && !sink.disconnectMicrophone())
                }
                if test != 1 {
                    // A disconnected or disabled mic must reject later samples.
                    sink.feed(silence(format,at:t),source:.microphone,received:t)
                    if index >= 60 || test == 0 {
                        let source = index < 90 ? t:Double(index-90)/30
                        sink.feed(silence(format,at:source),source:.system,received:t)
                    }
                }
                if let failure = sink.failure { throw failure }
                try await Task.sleep(for:.milliseconds(8))
            }
            let raw = try await sink.finish(at:start+Double(count)/30)
            let opened = try await FilmSource.load(raw.url)
            precondition(raw.lostMicrophone == (test >= 2))
            precondition(raw.channels == (test == 2 ? [.screen,.system,.microphone]:[.screen]))
            precondition(opened.sounds == (test == 2 ? 2:0),"unexpected tracks \(test): \(opened.sounds)")
            precondition(abs(opened.duration-Double(count)/30) < 0.1)
            if test == 2 {
                let tracks = opened.movie!.tracks
                let system = try await tracks[0].load(.timeRange)
                let mic = try await tracks[1].load(.timeRange)
                let segments = try await tracks[0].load(.segments)
                let firstSignal = segments.first { !$0.isEmpty }?.timeMapping.target.start.seconds ?? -1
                print("Source timing",firstSignal,system.end.seconds,mic.start.seconds,mic.end.seconds)
                precondition((1.90...2.08).contains(firstSignal) && system.end.seconds > 4.1 && mic.end.seconds < 1.1)
                let path = folder.appendingPathComponent("Gap.mp4")
                try await FilmJob(source:opened,edit:FilmEdit(opened.duration),profile:.init()).write(to:path)
                let export = try await FilmSource.load(path)
                precondition(export.sounds > 0 && abs(export.duration-opened.duration)<0.1)
            }
            sink.key("ignored",host:start+6)
            precondition(sink.signals.labels.isEmpty && !sink.disconnectMicrophone())
            do { _ = try await sink.finish(at:start+7);preconditionFailure() } catch FilmError.aborted {}
        }
        let path = folder.appendingPathComponent("Interrupted.mov")
        let sink = try FilmLiveWriter(url:path,plan:FilmLivePlan(size:size,fps:30))
        sink.abort();sink.abort()
        precondition(!FileManager.default.fileExists(atPath:path.path))
        print("PASS — no input selected, missing sources, late system track, output timebase reset, mic loss and repeated stop")
    }
    static func check(_ folder:URL) async throws {
        let size = CGSize(width:416,height:240),face = CGSize(width:128,height:96)
        let plan = FilmLivePlan(size:size,fps:30,system:true,microphone:true,camera:true)
        let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:48000,channels:2,interleaved:true)!
        let file = folder.appendingPathComponent("Capture.mov")
        let sink = try FilmLiveWriter(url:file,plan:plan)
        let start:Double = 1289.25
        for i in 0..<90 {
            let t = start+Double(i)/30
            if i == 30 { sink.pause(t) }
            if i == 60 {
                sink.resume(t)
                sink.feed(silence(format,at:t-0.2),source:.microphone,received:t)
                sink.image(try pixel(0,size:size,face:false),source:.screen,host:t-0.1)
            }
            sink.image(try pixel(i,size:size,face:false),source:.screen,host:t)
            if i >= 2 { sink.image(try pixel(i,size:face,face:true),source:.camera,host:t) }
            sink.feed(silence(format,at:t),source:.system,received:t)
            if i >= 5 { sink.feed(silence(format,at:t),source:.microphone,received:t) }
            sink.lens(center:.init(x:0.8,y:0.2),size:0.21,host:t)
            sink.pointer(.init(x:Double(i)/90,y:0.4),pressed:i == 7 || i == 70,host:t)
            if i%30 == 18 { sink.key("⌘K",host:t) }
            if let error = sink.failure { throw error }
            try await Task.sleep(for:.milliseconds(10))
        }
        let result = try await sink.finish(at:start+3)
        precondition(result.frames+result.dropped == 60 && result.frames > 30)
        precondition(abs(result.duration-2)<0.0001 && result.channels == FilmChannel.allCases)
        precondition(result.signals.points.count == 60 && result.signals.labels.count == 2 && result.signals.cameras.count == 1)
        precondition(result.signals.points.allSatisfy { $0.t < 2 && ($0.position.x < 1.0/3 || $0.position.x >= 2.0/3) })
        let src = try await FilmSource.load(file)
        let camera = try await FilmSource.load(result.camera!)
        print("Primary \(src.duration), camera \(camera.duration), tracks \(src.sounds), frames \(result.frames)")
        precondition(src.sounds == 2 && abs(src.duration-2)<0.08)
        precondition(camera.sounds == 0 && camera.size == face && abs(camera.duration-2)<0.12)
        var edit = FilmEdit(src.duration)
        var cut = FilmBlock(.cut,at:0.22,duration:src.duration);cut.end = 0.4
        var rate = FilmBlock(.rate,at:0.5,duration:src.duration);rate.end = 0.8
        var hold = FilmBlock(.hold,at:1,duration:src.duration);hold.value = 0.33
        edit.blocks = [rate,cut,hold]
        edit.style.volumes = [0.5,0.77]
        for mix in [true,false] {
            edit.style.mix = mix
            let destination = folder.appendingPathComponent(mix ? "Mix.mp4":"Tracks.mp4")
            let job = FilmJob(source:src,camera:camera,signals:result.signals,edit:edit,profile:.init())
            try await job.write(to:destination)
            let exported = try await FilmSource.load(destination)
            precondition(exported.sounds == (mix ? 1:2),"\(exported.sounds)")
            precondition(abs(exported.duration-job.timeline.duration)<0.06)
            for track in exported.movie!.tracks {
                let range = try await track.load(.timeRange)
                precondition(abs(range.end.seconds-job.timeline.duration)<0.08,"audio \(range.end.seconds)")
            }
            if let directory = ProcessInfo.processInfo.environment["NOTCHLY_TEST_MEDIA"] {
                let data = try Data(contentsOf:destination)
                try data.write(to:URL(fileURLWithPath:directory).appendingPathComponent(destination.lastPathComponent),options:.atomic)
            }
        }
        let storage = FilmStore(root:folder.appendingPathComponent("My Movies"))
        var opened = try await storage.create(result,format:.gif) { $0 = edit }
        precondition(opened.project.valid && !opened.missingCamera && opened.project.signals == result.signals)
        let project = folder.appendingPathComponent("Short.notchlyfilm")
        try opened.project.write(project)
        let original = try await storage.load(project)
        precondition(original.project == opened.project && original.camera?.size == face)
        var invalid = original.project
        invalid.name = "../Capture.mov";precondition(!invalid.valid)
        invalid.name = "/tmp/Capture.mov";precondition(!invalid.valid)
        invalid.name = original.project.name;invalid.camera = "../another.mov";precondition(!invalid.valid)
        invalid = original.project;invalid.bytes += 1
        try invalid.write(project)
        do { _ = try await storage.load(project);preconditionFailure("wrong original") } catch FilmError.source {}
        opened.project.edit.blocks.removeFirst()
        try await storage.save(opened.project,source:file,revision:7)
        try await storage.save(original.project,source:file,revision:5)
        let latest = try await storage.load(file)
        let revision = await storage.recentRevision(file)
        precondition(latest.project == opened.project && revision == 7)
        let backup = folder.appendingPathComponent("Back.mov")
        try FileManager.default.moveItem(at:result.camera!,to:backup)
        let missing = try await storage.load(file)
        precondition(missing.missingCamera && missing.project.camera != nil)
        try FileManager.default.moveItem(at:backup,to:result.camera!)
        let first = try await storage.recording(),second = try await storage.recording()
        precondition(first != second && first.pathExtension == "mov")
        let scratch = try await storage.scratch("mp4")
        let unrelated = scratch.deletingLastPathComponent().appendingPathComponent("draft.mp4")
        for f in [scratch,unrelated] { try Data("test".utf8).write(to:f) }
        await storage.trimTemporary(before:.now.addingTimeInterval(60))
        precondition(!FileManager.default.fileExists(atPath:scratch.path) && FileManager.default.fileExists(atPath:unrelated.path))
        print("FilmStore passed: round trip, relink checks, missing camera, stale revision, safe cleanup")
        let blank = folder.appendingPathComponent("None.mov")
        let empty = try FilmLiveWriter(url:blank,plan:plan)
        do { _ = try await empty.finish(at:0);preconditionFailure("blank movie") } catch FilmError.empty {}
        precondition(!FileManager.default.fileExists(atPath:blank.path))
        var odd = plan;odd.size.width += 1;precondition(!odd.valid && FilmLivePlan.even(odd.size) == plan.size)
        print("FilmLiveTests passed: simulated screen, independent camera, two silent tracks, pause, delayed mic, 1/2-track exports, empty stop")
    }
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        do { try await gaps(folder);try await check(folder) }
        catch { print("FilmLiveTests failed",error as NSError,(error as NSError).userInfo);exit(1) }
    }
}
