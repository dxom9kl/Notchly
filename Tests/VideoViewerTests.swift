import AppKit
import AVFoundation
import UniformTypeIdentifiers

@main
struct VideoViewerTests {
    @MainActor static func main() async throws {
        let movie = URL(fileURLWithPath:"/tmp/Finder tests")
        let data = try Data(contentsOf:URL(fileURLWithPath:"Info.plist"))
        let info = try PropertyListSerialization.propertyList(from:data,format:nil) as! [String:Any]
        let docs = info["CFBundleDocumentTypes"] as! [[String:Any]]
        let declaration = docs.first { $0["CFBundleTypeName"] as? String == "Video" }!
        precondition(declaration["LSHandlerRank"] as? String == "Alternate")
        precondition(declaration["CFBundleTypeRole"] as? String == "Viewer")
        let types = declaration["LSItemContentTypes"] as! [String]
        precondition(types.count == 3 && types == VideoFormat.allCases.compactMap { $0.type?.identifier })
        for format in VideoFormat.allCases {
            precondition(format.type == UTType(filenameExtension:format.rawValue))
            precondition(VideoFormat.accepts(movie.appendingPathExtension(format.rawValue)))
            precondition(VideoFormat.accepts(movie.appendingPathExtension(format.name)))
            for ext in format.extensions {
                precondition(VideoFormat.accepts(movie.appendingPathExtension(ext.uppercased())))
            }
        }
        precondition(VideoFormat.accepts(movie.appendingPathExtension("QT")))
        precondition(VideoFormat.accepts(movie.appendingPathExtension("mpg4")))
        for (code,key,expected):(UInt16,String,String) in [(14,"у","e"),(13,"ц","w"),(31,"щ","o"),(3,"а","f"),(46,"ь","m")] {
            precondition(VideoViewer.shortcut(code,letters:key) == expected)
            precondition(VideoViewer.shortcut(code,letters:expected.uppercased()) == expected)
        }
        precondition(VideoViewer.shortcut(14,letters:"d") == "d")
        precondition(VideoViewer.shortcut(0,letters:"ф") == nil)
        for ext in ["gif","notchlyfilm","notchlyshot","png","mp3","m4a","webm","mkv","avi","notchlyicons"] {
            precondition(!VideoFormat.accepts(movie.appendingPathExtension(ext)))
        }
        precondition(!VideoFormat.accepts(URL(string:"https://example.org/clip.mp4")!))
        precondition(!VideoFormat.accepts(URL(fileURLWithPath:"/tmp/Folder.mov",isDirectory:true)))

        // Never touch the host's Launch Services settings in a test.
        let app = URL(fileURLWithPath:"/Applications/Notchly.app")
        let old = URL(fileURLWithPath:"/Applications/Other.app")
        var handlers = [UTType.mpeg4Movie:app,UTType.quickTimeMovie:old]
        var calls = [UTType]()
        let skipped = await VideoFormat.assign([.mp4,.m4v],to:app,current:{ handlers[$0] }) { url,type in
            precondition(url == app)
            calls.append(type)
            handlers[type] = url
        }
        precondition(skipped.isEmpty && calls == [VideoFormat.m4v.type!])
        precondition(handlers[.quickTimeMovie] == old)
        handlers.removeAll()
        calls.removeAll()
        let failed = await VideoFormat.assign(Set(VideoFormat.allCases),to:app,current:{ handlers[$0] }) { url,type in
            calls.append(type)
            if type == .mpeg4Movie { throw CancellationError() }
            if type == .quickTimeMovie { handlers[type] = url }
            // Simulate an OS completion that didn't actually switch M4V.
        }
        precondition(failed == [.mp4,.m4v] && calls.count == 3 && handlers[.quickTimeMovie] == app)
        let area = CGSize(width:1250,height:740)
        for video in [CGSize(width:3840,height:2160),CGSize(width:1080,height:1920),CGSize(width:480,height:480)] {
            let size = VideoViewer.size(for:video,in:area)
            precondition(size.width <= area.width && size.height <= area.height)
            precondition(abs(size.width/size.height-video.width/video.height) < 0.003)
        }
        let small = CGSize(width:310,height:170)
        precondition(VideoViewer.size(for:.zero,in:small) == small)
        try await pausedSeek()
        print("Video routing, registration, default selection, sizing and precise seeking passed.")
    }

    /// This clip has no keyframe at 5 s. Test the decoded timeline rather
    /// than only checking the arithmetic used by the arrow shortcuts.
    @MainActor static func pausedSeek() async throws {
        let source = URL(fileURLWithPath:"docs/demos/activity.mp4")
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpg4")
        try FileManager.default.copyItem(at:source,to:copy)
        defer { try? FileManager.default.removeItem(at:copy) }
        let studio = VideoFormat.asset(copy,precise:true)
        let video = try await studio.loadTracks(withMediaType:.video)
        precondition(studio.url == copy && !video.isEmpty)
        let player = AVPlayer(playerItem:AVPlayerItem(asset:VideoFormat.asset(copy)))
        player.isMuted = true
        defer { player.replaceCurrentItem(with:nil) }
        for _ in 0..<200 where player.currentItem?.status == .unknown {
            try await Task.sleep(for:.milliseconds(25))
        }
        precondition(player.currentItem?.status == .readyToPlay)
        for (delta,expected) in [(5.0,5.0),(5,10),(-5,5),(-5,0),(-5,0)] {
            VideoViewer.skip(player,by:delta)
            for _ in 0..<200 {
                if abs(player.currentTime().seconds - expected) < 0.01 { break }
                try await Task.sleep(for:.milliseconds(25))
            }
            precondition(abs(player.currentTime().seconds - expected) < 0.01 && player.rate == 0)
        }
    }
}
