import Foundation
import AVFoundation
import UniformTypeIdentifiers
import ImageIO
import AppKit

@main
enum FilmExportTests {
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
    static func main() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:folder) }
        let seed = folder.appendingPathComponent("Seed.gif")
        try testClip(seed)
        let gif = try await FilmSource.load(seed)
        precondition(gif.gif.count == 45 && gif.gifIndex(0.075) == 1)
        precondition(abs(gif.duration-3) < 0.001)
        var profile = FilmExport()
        profile.fps = 24
        let base = FilmJob(source:gif,edit:FilmEdit(gif.duration),profile:profile)
        let original = folder.appendingPathComponent("Original.mp4")
        try await base.write(to:original)
        let source = try await FilmSource.load(original)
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
