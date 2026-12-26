import Foundation
import AVFoundation
import UniformTypeIdentifiers
import ImageIO
import AppKit

@main
enum FilmExportTests {
    @MainActor static func checkStrip(_ source:FilmSource) async {
        var batches = [[CGImage]]()
        await source.timelinePreviews { batches.append($0) }
        let photos = batches.flatMap { $0 }
        let expected = min(28,max(6,Int(ceil(source.duration*2))))
        precondition(photos.count == expected && batches.count < expected && batches.first?.count == 1)
        precondition(photos.allSatisfy { max($0.width,$0.height) <= 144 })
        var delivered = 0
        let task = Task {
            await source.timelinePreviews { _ in
                delivered += 1
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await task.value
        precondition(delivered == 1)
    }

    static func portraits(_ folder:URL) async throws {
        func matches(_ pixel:UInt32,_ expected:UInt32) -> Bool {
            for shift in [0,8,16] {
                let actual = Int((pixel >> shift) & 0xff)
                let target = Int((expected >> shift) & 0xff)
                if abs(actual-target) >= 30 { return false }
            }
            return true
        }
        func sample(_ image:CGImage,_ x:CGFloat,_ y:CGFloat) -> UInt32 {
            StudioRaster.sample(image,at:.init(x:x*CGFloat(image.width),y:y*CGFloat(image.height)))!
        }
        for fps in [24,30,60] {
            let ntsc = fps == 30
            let sourceURL = folder.appendingPathComponent("Portrait-\(fps).mp4")
            let raw = ntsc ? CGSize(width:1440,height:810):CGSize(width:480,height:270)
            try await FilmFixture.portrait(sourceURL,size:raw,rate:fps,ntsc:ntsc)
            let source = try await FilmSource.load(sourceURL)
            let expected = ntsc ? Double(30000)/1001:Double(fps)
            precondition(source.size == CGSize(width:raw.height,height:raw.width) && source.sounds == 0)
            precondition(abs(source.fps-expected)<0.01,"source \(source.fps)")
            let original = try Data(contentsOf:sourceURL)
            let preview = try await source.preview(at:0.49)
            let full = try FilmReadHead(source).picture(at:0.49)
            let corners:[(CGFloat,CGFloat,UInt32)] = [(0.1,0.1,0xe7355a),(0.9,0.1,0x334de0),(0.1,0.9,0xf5ab3b),(0.9,0.9,0x40d998)]
            for (x,y,color) in corners {
                precondition(matches(sample(preview,x,y),color),"preview corner \(x), \(y) = \(String(sample(preview,x,y),radix:16))")
                precondition(matches(sample(full,x,y),color),"read corner \(x), \(y) = \(String(sample(full,x,y),radix:16))")
            }
            var p = FilmExport();p.fps = fps
            var edit = FilmEdit(source.duration)
            let copy = FilmJob(source:source,edit:edit,profile:p)
            precondition(copy.canCopy)
            let target = folder.appendingPathComponent("Copy-\(fps).mp4")
            try await copy.write(to:target)
            let copied = try Data(contentsOf:target)
            precondition(original == copied)
            var mask = FilmBlock(.mask,at:0,duration:source.duration)
            mask.area = CGRect(x:0.3,y:0.3,width:0.4,height:0.4);mask.color = 0xfc529e
            var caption = FilmBlock(.caption,at:0,duration:source.duration)
            caption.content = "2.0";caption.size = 0.044;caption.area = CGRect(x:0.25,y:0.79,width:0.5,height:0.14)
            edit.blocks += [mask,caption]
            p.longSide = 1280
            let job = FilmJob(source:source,edit:edit,profile:p)
            let path = folder.appendingPathComponent("Masked-\(fps).mp4")
            precondition(!job.canCopy && job.size.height == min(1280,source.size.height))
            try await job.write(to:path)
            let result = try await FilmSource.load(path)
            let output = try FilmReadHead(result).picture(at:0.49)
            print("Rotation + mask",fps,source.fps,"→",result.fps,result.size)
            precondition(result.size == job.size && abs(expected-result.fps)<0.03)
            precondition(result.sounds == 0 && abs(result.duration-source.duration)<0.002)
            for (x,y,color) in corners { precondition(matches(sample(output,x,y),color)) }
            precondition(matches(sample(output,0.5,0.5),mask.color))
            let ink = (Int(0.79*Double(output.height))..<Int(0.93*Double(output.height))).contains { y in
                (output.width/3..<2*output.width/3).contains { x in
                    let pixel = StudioRaster.sample(output,at:CGPoint(x:x,y:y))!
                    return (pixel >> 16) & 255 > 190 && (pixel & 255) > 190
                }
            }
            precondition(ink,"caption outside portrait")
            do { try await job.write(to:target);preconditionFailure("occupied output replaced") }
            catch let error as CocoaError { precondition(error.code == .fileWriteFileExists) }
            let after = try Data(contentsOf:sourceURL),occupied = try Data(contentsOf:target)
            precondition(after == original && occupied == original)
        }
        for name in ["broken.gif","broken.mp4"] {
            let url = folder.appendingPathComponent(name)
            try Data("incomplete".utf8).write(to:url)
            do { _ = try await FilmSource.load(url);preconditionFailure("bad media accepted") }
            catch {}
        }
        print("PASS — rotated originals, 24/29.97/60 fps, decoded mask + text, malformed inputs, preserved destination")
    }
    static func main() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:folder) }
        try await portraits(folder)
        let seed = folder.appendingPathComponent("Seed.gif")
        try FilmFixture.testClip(seed)
        let gif = try await FilmSource.load(seed)
        precondition(gif.gif.count == 45 && gif.gifIndex(0.075) == 1)
        precondition(abs(gif.duration-3) < 0.001)
        var profile = FilmExport()
        profile.fps = 24
        let base = FilmJob(source:gif,edit:FilmEdit(gif.duration),profile:profile)
        let original = folder.appendingPathComponent("Original.mp4")
        try await base.write(to:original)
        let source = try await FilmSource.load(original)
        await checkStrip(gif)
        await checkStrip(source)
        precondition(source.size == gif.size && !source.isGIF && source.suggestedRate == 24)
        let head = try FilmReadHead(source)
        let start = try head.picture(at:0)
        let green = StudioRaster.sample(start,at:.init(x:550,y:105))!
        let red = StudioRaster.sample(start,at:.init(x:60,y:319))!
        precondition((green>>8)&255 > 180 && green>>16 < 125,"orientation \(green)")
        precondition(red>>16 > 174 && (red>>8)&255 < 145)
        let straight = FilmJob(source:source,edit:FilmEdit(source.duration),profile:profile)
        precondition(straight.canCopy)
        let before = try Data(contentsOf:original)
        let twin = folder.appendingPathComponent("Twin.mp4")
        try await straight.write(to:twin)
        let copy = try Data(contentsOf:twin)
        precondition(before == copy)
        var edit = FilmEdit(source.duration)
        edit.start = 0.15;edit.end = 2.75
        var cut = FilmBlock(.cut,at:0.4,duration:3);cut.end = 0.7
        var speed = FilmBlock(.rate,at:0.9,duration:3);speed.end = 1.4
        var freeze = FilmBlock(.hold,at:1.8,duration:3);freeze.value = 0.55
        var zoom = FilmBlock(.zoom,at:1,duration:3);zoom.end = 2.6;zoom.value = 1.5
        var text = FilmBlock(.title,at:0.15,duration:3)
        text.content = "Notchly    2.0";text.area = .init(x:0.28,y:0.78,width:0.44,height:0.13);text.size = 0.061
        var mask = FilmBlock(.mask,at:0,duration:3)
        mask.area = .init(x:0.02,y:0.8,width:0.18,height:0.18)
        mask.end = 2.75;mask.color = 0x163858
        var blur = mask;blur.id = UUID();blur.cover = .blur
        edit.blocks = [cut,speed,freeze,zoom,text,mask,blur]
        let plain = FilmRenderer(edit:edit,signals:.init(),source:source.size,output:source.size,duration:source.duration)!
        let covered = plain.image(start,at:0.3)!
        precondition(StudioRaster.sample(covered,at:.init(x:60,y:319)) == mask.color)
        edit.style.frame.kind = .card
        edit.style.frame.background = 17
        edit.style.frame.padding = 0.14
        var signals = FilmSignals()
        for i in 0...90 {
            let point = CGPoint(x:0.14+0.65*Double(i)/90,y:0.52-0.16*cos(Double(i)/90*2*Double.pi))
            signals.point(.init(t:Double(i)/30,position:point,pressed:(30...35).contains(i)))
        }
        signals.labels.append(.init(t:1.9,label:"⌘S"))
        signals.cameras.append(.init(t:0,center:.init(x:0.88,y:0.82),size:0.22))
        let movie = FilmJob(source:source,camera:gif,signals:signals,edit:edit,profile:profile)
        precondition(!movie.canCopy && abs(movie.timeline.duration-2.6)<0.0001)
        let rendered = folder.appendingPathComponent("Edited.mp4")
        try await movie.write(to:rendered)
        let renderedSource = try await FilmSource.load(rendered)
        precondition(renderedSource.size == movie.size)
        precondition(abs(renderedSource.duration-2.6)<0.05)
        let poster = try await movie.poster()
        precondition(max(poster.width,poster.height) == 600)
        var compressed = profile;compressed.format = .gif;compressed.longSide = 640
        let animated = FilmJob(source:source,camera:gif,signals:signals,edit:edit,profile:compressed)
        let out = folder.appendingPathComponent("Edited.gif")
        try await animated.write(to:out)
        let result = try await FilmSource.load(out)
        precondition(result.gif.count == 39 && abs(result.duration-2.6)<0.02 && result.size.width == 640)
        let originalGIF = try Data(contentsOf:out)
        let aborted = Task.detached {
            try await animated.write(to:out,replace:true) { fraction in
                if fraction > 0.18 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { try await aborted.value;preconditionFailure("export not cancelled") } catch is CancellationError {}
        let remaining = try Data(contentsOf:out)
        precondition(remaining == originalGIF)
        let all = try fm.contentsOfDirectory(atPath:folder.path)
        precondition(!all.contains(where:{ $0.hasPrefix(".notchly-") }))
        do { try await movie.write(to:original,replace:true);preconditionFailure("source overwritten") } catch FilmError.output {}
        let unchanged = try Data(contentsOf:original)
        precondition(unchanged == before)
        if let directory = ProcessInfo.processInfo.environment["NOTCHLY_TEST_MEDIA"] {
            let dir = URL(fileURLWithPath:directory)
            for file in [rendered,out,original] {
                let data = try Data(contentsOf:file)
                try data.write(to:dir.appendingPathComponent(file.lastPathComponent),options:.atomic)
            }
            try StudioFormat.png.encode(poster)!.write(to:dir.appendingPathComponent("Poster.png"))
        }
        print("FilmExportTests passed: GIF → MP4 → timed edits + camera, pointer, privacy, 24fps movie, 39 frame GIF, reopening, cancellation and source isolation")
    }
}
