import AppKit
import SwiftUI

/// Synthetic controls and assets. No live input monitoring or screen reads.
@main @MainActor
struct FilmInterfaceTests {
    static let dest = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    static let language = CommandLine.arguments.count > 2 ? CommandLine.arguments[2]:"ru"
    static var count = 0
    static func render<V:View>(_ root:V,key:String,width:CGFloat,height:CGFloat) throws {
        let frame = CGRect(x:0,y:0,width:width,height:height)
        let host = NSHostingView(rootView:root.frame(width:width,height:height).environment(\.colorScheme,.dark))
        host.sizingOptions = []
        let win = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named:.darkAqua)
        host.frame = frame;win.contentView = host;win.display()
        let until = Date(timeIntervalSinceNow:0.18)
        while Date() < until { _ = RunLoop.current.run(mode:.default,before:until) }
        host.layoutSubtreeIfNeeded();host.displayIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        let data = rep.representation(using:.png,properties:[:])!
        precondition(data.count > 1000)
        try data.write(to:dest.appendingPathComponent(key+".png"))
        count += 1
        win.contentView = nil;win.close()
    }
    static func controls() throws {
        var prefs = StudioOptions()
        prefs.options["film.fps"] = "24"
        for key in ["film.system","film.mic","film.camera"] { prefs.setFlag(key,true) }
        let pixels = CGSize(width:3025,height:1965)
        let movie = FilmSession(prefs,pixels:pixels,gif:false)
        let gif = FilmSession(prefs,pixels:pixels,gif:true)
        precondition(movie.plan.valid && movie.plan.fps == 24 && movie.availableSizes.count >= 5)
        precondition(movie.plan.microphone && movie.plan.system && !gif.plan.microphone && !gif.plan.system)
        precondition(!movie.shortcuts && movie.cameraEdge == 165 && movie.after == .edit)
        precondition(FilmSession.space(FilmSession.reserve) && !FilmSession.space(FilmSession.reserve-1))
        for flag:NSEvent.ModifierFlags in [[],.shift,.option,.function,[.shift,.option]] {
            precondition(FilmSession.shortcut(key:40,flags:flag,secure:false,repeatKey:false) == nil)
        }
        precondition(FilmSession.shortcut(key:40,flags:.command,secure:true,repeatKey:false) == nil)
        precondition(FilmSession.shortcut(key:40,flags:.command,secure:false,repeatKey:true) == nil)
        precondition(FilmSession.shortcut(key:40,flags:.command,secure:false,repeatKey:false) == "⌘K")
        precondition(FilmSession.clock(3601) == "1:00:01" && FilmSession.clock(92.46,precise:true) == "1:32.4")
        for height in [31,80,270,1024] {
            let area = FilmArea(frame:CGRect(x:-900,y:54,width:422,height:height))
            precondition(area.point(.zero) == nil)
            for direction in FilmSession.corners {
                for size in [80,480] {
                    let frame = area.camera(direction,size:CGFloat(size))
                    precondition(area.frame.contains(frame))
                    let point = area.position(frame)!
                    precondition(point.center.filmValid && (0.02...1).contains(point.size))
                    let next = area.positioned(frame.width,at:.init(x:frame.midX,y:frame.midY),snap:true)
                    precondition(frame == next)
                }
            }
        }
        let words = [FilmWord(text:"One",start:0.0,length:0.31),FilmWord(text:"two!",start:0.4,length:0.38),
                     FilmWord(text:"Three",start:1.0,length:0.56),FilmWord(text:"Four",start:2.43,length:0.36)]
        precondition(FilmWord.captions([],duration:1).isEmpty)
        precondition(FilmWord.captions([FilmWord(text:" ",start:0,length:4),FilmWord(text:"invalid",start:.nan,length:2)],duration:5).isEmpty)
        let end = FilmWord.captions([FilmWord(text:"End",start:2.75,length:0.88)],duration:2.91)
        precondition(end.count == 1 && end.first?.end == 2.91)
        let captions = FilmWord.captions(words,duration:2.91)
        precondition(captions.map(\.content) == ["One two!","Three","Four"])
        precondition(captions[0].end<=1.0 && captions.last!.end<=2.91)
        let unit = CGRect(x:0.2,y:0.3,width:0.4,height:0.4)
        for knob in FilmHandle.edges+[.move] {
            for pos in stride(from:-1000,through:1000,by:20) {
                let next = knob.change(unit,translation:.init(width:pos,height:-pos),surface:pixels)
                precondition(next.filmValid)
            }
        }
        let mask = FilmBlock(.mask,at:0.4,duration:9)
        let other = FilmBlock(.mask,at:0.9,duration:9)
        let hold = FilmBlock(.hold,at:0.4,duration:9)
        let zoom = FilmBlock(.zoom,at:0.5,duration:9)
        precondition(FilmLanes([mask,hold,other,zoom]).rows.count==4)
        for delta in stride(from:-12.0,through:12.0,by:0.1) {
            for drag:FilmLanes.Drag in [.move,.leading,.trailing] {
                precondition(FilmLanes.moved(zoom,edge:drag,delta:delta,duration:9,step:0.1).valid(9))
            }
        }
        let panel = FilmControls(movie)
        let fresh = FilmSession(StudioOptions(),pixels:pixels,gif:false)
        precondition(!fresh.plan.system && !fresh.plan.microphone && !fresh.plan.camera && !fresh.shortcuts)
        try checkSafety(panel)
        try render(FilmPreparation(panel:panel),key:"setup",width:FilmPreparation.size.width,height:FilmPreparation.size.height)
        panel.options = gif
        try render(FilmPreparation(panel:panel),key:"setup-gif",width:FilmPreparation.size.width,height:FilmPreparation.size.height)
        panel.elapsed = 124.9
        panel.phase = .live
        panel.warning = FilmError.microphoneLost.localizedDescription
        try render(FilmTransportHUD(panel:panel),key:"session-disconnected",width:FilmTransportHUD.size.width,height:FilmTransportHUD.size.height)
        panel.warning = nil
        panel.canMinimize = true
        for (n,phase) in [FilmControls.Phase.live,.paused,.delay(2),.finishing,.rendering].enumerated() {
            panel.phase = phase
            try render(FilmTransportHUD(panel:panel),key:"session-\(n)",width:FilmTransportHUD.size.width,height:FilmTransportHUD.size.height)
        }
    }

    static func checkSafety(_ panel:FilmControls) throws {
        let screen = CGRect(x:-1600,y:70,width:1600,height:1040)
        let safe = [CGRect(x:-1600,y:1078,width:730,height:32),CGRect(x:-730,y:1078,width:730,height:32)]
        for flags in 0..<8 {
            for x in [-1580,-1020,-816,-736,-200,-24,4] {
                let button = CGRect(x:x,y:1080,width:22,height:26)
                let value = FilmStopAccess(itemVisible:flags&1 != 0,windowVisible:flags&2 != 0,onScreen:flags&4 != 0,
                                           button:button,screen:screen,menuAreas:safe)
                precondition(value.reachable == (flags == 7 && [-1580,-1020,-200,-24].contains(x)))
            }
        }
        panel.options.shortcuts = true
        let scenarios:[(FilmControls.Phase,FilmControls.Phase.Stop)] = [
            (.setup,.close),(.consent,.cancelStart),(.delay(2),.cancelStart),(.opening,.cancelStart),
            (.live,.finish),(.paused,.finish),(.finishing,.ignore),(.rendering,.ignore)]
        for (phase,outcome) in scenarios {
            panel.phase = phase
            precondition(phase.stop == outcome)
            for key in UInt16(0)...127 {
                for flags:NSEvent.ModifierFlags in [[],.shift,.option,.command,.control,[.option,.command]] {
                    precondition(panel.shortcut(key:key,flags:flags,secure:true,repeatKey:false) == nil)
                    precondition(panel.shortcut(key:key,flags:flags,secure:false,repeatKey:true) == nil)
                    let label = panel.shortcut(key:key,flags:flags,secure:false,repeatKey:false)
                    if phase != .live || flags.intersection([.command,.control]).isEmpty { precondition(label == nil) }
                    if phase == .live && key == 40 && flags == .command { precondition(label == "⌘K") }
                }
            }
        }
        panel.phase = .live
        panel.options.shortcuts = false
        precondition(panel.shortcut(key:40,flags:.command,secure:false,repeatKey:false) == nil)
        panel.phase = .setup
        print("PASS — 56 stop-button placements, 8 stop phases, 18,432 synthetic shortcut checks")
    }

    static func delivery(_ source:FilmSource,center:StudioCenter) async throws {
        let delivery = FilmDelivery(center)
        let folder = center.vault.paths.root.appendingPathComponent("Rendered")
        center.folder = { folder }
        center.options.movieName = "Example"
        var saved = [URL]()
        for mode in FilmAfter.allCases {
            var project = FilmProject(source)
            if mode == .copy { project.export.format = .gif }
            let opened = FilmOpened(source:source,camera:nil,project:project)
            _ = center.pasteboard.clearContents()
            if mode == .edit {
                try await delivery.register(source.url,job:opened.job)
                continue
            }
            let file = try await delivery.destination(opened,after:mode)
            let parent = file.deletingLastPathComponent()
            precondition(mode.saves ? parent.lastPathComponent == "Rendered":parent.deletingLastPathComponent().lastPathComponent == "Exports")
            precondition(file.lastPathComponent.hasPrefix("Example"))
            try await opened.job.write(to:file)
            try await delivery.rendered(file,job:opened.job,after:mode,reveal:false)
            precondition(FileManager.default.fileExists(atPath:file.path))
            let copied = center.pasteboard.string(forType:.fileURL).flatMap { URL(string:$0) }
            precondition(copied?.standardizedFileURL == (mode.copies ? file.standardizedFileURL:nil))
            if mode.saves { saved.append(file) }
        }
        precondition(saved.map(\.lastPathComponent) == ["Example.mp4","Example 2.mp4"])
        let rows = await center.vault.items()
        precondition(rows.count == 3)
        let raw = try await delivery.store.recording()
        let fm = FileManager.default
        try fm.copyItem(at:saved[0],to:raw)
        for file in [raw,saved[0]] {
            await delivery.store.finalized(.init(url:file,camera:saved[1],signals:.init(),duration:1,frames:15,channels:[.screen],dropped:0))
        }
        precondition(!fm.fileExists(atPath:raw.path))
        precondition(saved.allSatisfy { fm.fileExists(atPath:$0.path) })
        print("Four finish actions, alternate path, isolated pasteboard and retention passed")
    }

    static func playback(_ source:FilmSource,center:StudioCenter) async throws {
        let delivery = FilmDelivery(center)
        let movie = try await delivery.store.load(source.url)
        let doc = FilmDocument(movie,delivery:delivery,revision:0)
        defer { doc.close() }
        doc.begin()
        let player = doc.transport
        player.seek(0.2)
        doc.add(.mask)
        let mask = doc.focus!
        doc.modify(mask.id) { item in
            item.start = 0.1;item.end = 0.95;item.area = .init(x:0.3,y:0.3,width:0.4,height:0.4)
            item.color = 0x103c92
        }
        let edited = doc.edit
        doc.undo();precondition(doc.edit != edited)
        doc.undo(true);precondition(doc.edit == edited)
        for p in [0.3,0.6,0.2,0.85,0.5] {
            let next = try await player.frames.image(edit:doc.edit,at:p,side:1200,original:false)
            precondition(next.time == p && next.image.studioSize == source.size)
        }
        doc.configure { $0.format = .mp4;$0.fps = 20 }
        let out = try await delivery.store.scratch("mp4")
        try await doc.current.job.write(to:out)
        let rendered = try await FilmSource.load(out)
        let frame = try await rendered.preview(at:0.5)
        let preview = try await player.frames.image(edit:doc.edit,at:0.5,side:1200,original:false)
        func rgb(_ image:CGImage) -> [Int] {
            var rgba = [UInt8](repeating:0,count:4)
            let section = CGRect(x:image.width/2,y:image.height/2,width:1,height:1)
            let c = CGContext(data:&rgba,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                              space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image.cropping(to:section)!,in:.init(x:0,y:0,width:1,height:1))
            return rgba.prefix(3).map(Int.init)
        }
        let a = rgb(preview.image),b = rgb(frame)
        precondition(zip(a,b).allSatisfy { abs($0-$1)<12 } && a[2]>120 && a[0]<32,"preview \(a) export \(b)")
        player.seek(0.2);player.toggle()
        try await Task.sleep(for:.milliseconds(245))
        precondition(player.playing && player.time>0.2)
        player.toggle()
        let paused = player.time
        try await Task.sleep(for:.milliseconds(60))
        precondition(player.time == paused)
        player.jump(forward:true);precondition(player.time == 0.95)
        player.jump(forward:false);precondition(player.time == 0.1)
        doc.cropMode(true);doc.fit(1)
        precondition(abs(doc.size.width-doc.size.height)<=2)
        doc.cropMode(false)
        doc.clip(start:true,time:0.1)
        let saved = await doc.flush()
        let reopened = try await delivery.store.load(source.url)
        precondition(saved && reopened.project == doc.current.project)
        print("Preview \(a), exported \(b), play/pause, seeks, trim, crop and immediate close passed")
    }
    static func editor(_ fallback:FilmSource,center:StudioCenter) async throws {
        var source = fallback
        if let path = ProcessInfo.processInfo.environment["NOTCHLY_FILM_DEMO"],
           let sample = try? await FilmSource.load(URL(fileURLWithPath:path)) { source = sample }
        var signals = FilmSignals()
        let duration = source.duration
        for i in 0..<30 {
            let n = Double(i)/30
            signals.point(.init(t:n*duration,position:.init(x:0.38+n*0.4,y:0.79),pressed:i == 9 || i == 23))
        }
        let delivery = FilmDelivery(center)
        let book = FilmWindows(delivery)
        book.visible = false
        var project = FilmProject(source,signals:signals)
        func block(_ kind:FilmEffect,_ a:Double,_ b:Double) -> FilmBlock {
            var result = FilmBlock(kind,at:a*duration,duration:duration)
            result.start = a*duration;result.end = b*duration;result.fade = 0
            return result
        }
        var zoom = block(.zoom,0.09,0.34);zoom.value = 1.65;zoom.focus = .init(x:0.55,y:0.70);zoom.fade = 0.24
        let cut = block(.cut,0.73,0.834)
        var hold = block(.hold,0.62,0.7);hold.value = 0.5
        let speed = block(.rate,0.36,0.56)
        var text = block(.title,0.30,0.72)
        text.content = "Notchly   ·   2.0"
        text.size = 0.049;text.area = .init(x:0.31,y:0.055,width:0.38,height:0.119)
        var blur = block(.mask,0.85,0.988)
        blur.area = .init(x:0.64,y:0.64,width:0.25,height:0.25);blur.cover = .blur
        project.edit.blocks = [zoom,cut,hold,speed,text,blur]
        let movie = FilmOpened(source:source,camera:nil,project:project)
        await book.edit(movie)
        await book.edit(movie)
        precondition(book.items.count == 1)
        let entry = book.items.values.first!
        let doc = entry.doc
        doc.transport.seek(0.51*duration)
        for _ in 0..<140 {
            if doc.transport.frame != nil && doc.transport.strips.count >= 6 { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        precondition(doc.transport.frame != nil)
        try render(FilmEditor(doc:doc),key:"film",width:1240,height:804)
        try render(FilmEditor(doc:doc),key:"compact",width:788,height:546)
        doc.select(text)
        try render(FilmEditor(doc:doc),key:"text",width:1170,height:718)
        doc.select(blur)
        let mark = Date()
        await doc.transport.waitForFrame()
        print("Blur latency",Date().timeIntervalSince(mark))
        precondition(abs((doc.transport.frame?.time ?? 0)-doc.transport.time)<0.001)
        precondition(doc.transport.frame!.time>blur.start)
        try render(FilmEditor(doc:doc),key:"blur",width:1090,height:715)
        doc.pane = .pointer
        try render(FilmEditor(doc:doc),key:"pointer",width:1225,height:735)
        doc.transport.seek(0.59*duration)
        doc.pane = .look
        doc.alter {
            $0.style.frame.kind = .card;$0.style.frame.background = 30;$0.style.frame.padding = 0.09
        }
        let look = Date()
        await doc.transport.waitForFrame()
        print("Card latency",Date().timeIntervalSince(look))
        let size = doc.profile.output(source.size,doc.edit,preview:1550)
        precondition(doc.transport.frame?.image.studioSize == size)
        precondition(doc.transport.frame!.art.minX>0)
        try render(FilmEditor(doc:doc),key:"frame",width:1240,height:800)
        doc.cropMode(true);doc.fit(1)
        await doc.transport.waitForFrame()
        precondition(doc.transport.frame!.art.minX==0)
        try render(FilmEditor(doc:doc),key:"crop",width:1090,height:699)
        let ok = await book.flush()
        precondition(ok && !doc.dirty)
        book.shutdown()
        precondition(book.items.isEmpty)
    }
    private actor Replies {
        var count = 0
        func get() async throws -> CloudResponse {
            count += 1
            try await Task.sleep(for:.milliseconds(count>2 ? 1100:180))
            if count == 1 { return CloudResponse(status:429) }
            return CloudResponse(status:200,data:Data(#"{"success":true,"data":{"url":"https://i.ibb.co/fake/frame.png"}}"#.utf8))
        }
    }

    static func sharing(_ source:FilmSource,center:StudioCenter) async throws {
        let feed = Replies()
        let desk = CloudDesk(center.defaults,http:.init { request,_,report in
            precondition(request.url?.host == "api.imgbb.com")
            report(0.42)
            return try await feed.get()
        })
        var links = [String]()
        desk.writeLink = { links.append($0) }
        func settle() async throws {
            for _ in 0..<250 {
                if !desk.pending { return }
                try await Task.sleep(for:.milliseconds(25))
            }
            preconditionFailure("unfinished transfer")
        }
        let image = try await source.preview(at:0.2)
        let output = StudioOutput(image:image,scale:1)
        desk.offer(output)
        precondition(desk.phase == .idle)
        desk.change { $0.active = true;$0.host = .imgbb }
        desk.auth.imageKey = "synthetic-test-only"
        desk.offer(output)
        try await settle()
        let requestCount = await feed.count
        precondition(desk.phase == .review && requestCount == 0)
        let draft = desk.draft!
        precondition(StudioRaster.image(draft.file.file)!.studioSize == image.studioSize)
        try render(CloudReview(desk:desk,draft:draft),key:"upload-check",width:CloudReview.size.width,height:CloudReview.size.height)
        desk.approve()
        try await settle()
        guard case .failed = desk.phase else { preconditionFailure("missing error") }
        precondition(links.isEmpty && desk.entries.isEmpty)
        try render(CloudStatus(desk:desk),key:"upload-error",width:CloudStatus.size.width,height:CloudStatus.size.height)
        desk.retry();precondition(desk.phase == .review)
        desk.approve();try await settle()
        precondition(links.count == 1 && desk.entries.count == 1)
        precondition(!FileManager.default.fileExists(atPath:draft.file.file.path))
        try render(CloudStatus(desk:desk),key:"upload-complete",width:CloudStatus.size.width,height:CloudStatus.size.height)
        try render(CloudPreferences(desk:desk).padding(20),key:"upload-host",width:766,height:704)
        desk.clearLog();desk.cancel()
        desk.offer(output);try await settle()
        desk.approve();try await Task.sleep(for:.milliseconds(100))
        precondition(desk.phase == .sending && desk.progress>0.27 && desk.progress<0.7)
        try render(CloudStatus(desk:desk),key:"upload-progress",width:CloudStatus.size.width,height:CloudStatus.size.height)
        desk.change { $0.host = .drive }
        precondition(desk.phase == .idle && desk.entries.isEmpty)
        try render(CloudPreferences(desk:desk).padding(20),key:"upload-drive",width:735,height:719)
        desk.change { $0.host = .s3 }
        try render(CloudPreferences(desk:desk).padding(20),key:"upload-s3",width:745,height:955)
        let options = try center.options.backup()
        let defaults = center.defaults.data(forKey:CloudOptions.key)!
        for data in [options,defaults] { precondition(!String(decoding:data,as:UTF8.self).contains(desk.auth.imageKey)) }
        precondition(links.count == 1 && CloudLog.load(center.defaults.data(forKey:CloudLog.key)).isEmpty)
        desk.shutdown()
        // The movie branch must stage a new flattened file, no data sent.
        let movie = FilmOpened(source:source,camera:nil,project:FilmProject(source))
        let doc = FilmDocument(movie,delivery:FilmDelivery(center),revision:0)
        center.cloud.change { $0.host = .drive;$0.active = true }
        doc.upload()
        for _ in 0..<360 where center.cloud.pending { try await Task.sleep(for:.milliseconds(30)) }
        precondition(center.cloud.phase == .review)
        let video = center.cloud.draft!.file.file
        precondition(video != source.url && video.pathExtension == "mp4")
        center.cloud.cancel()
        precondition(FileManager.default.fileExists(atPath:source.url.path) && !FileManager.default.fileExists(atPath:video.path))
        center.cloud.change { $0.active = false }
        doc.close()
        print("Transfer UI verified: local staging, consent, errors, retry, cancel on account change, no stale links or files")
    }

    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        UserDefaults.standard.register(defaults:["interfaceLanguage":language])
        try controls()
        let suite = "film.tests."+UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let prefs = UserDefaults(suiteName:suite)!
        let board = NSPasteboard.withUniqueName()
        let center = StudioCenter(defaults:prefs,pasteboard:board,vault:StudioVault(.init(root:root)))
        defer {
            center.shutdown()
            board.releaseGlobally();prefs.removePersistentDomain(forName:suite)
            try? FileManager.default.removeItem(at:root)
        }
        let input = root.appendingPathComponent("seed.gif")
        try FilmFixture.testClip(input,seconds:1)
        let source = try await FilmSource.load(input)
        try await delivery(source,center:center)
        try await playback(source,center:center)
        try await editor(source,center:center)
        try await sharing(source,center:center)
        print("FilmInterfaceTests passed. \(count) views in \(language)")
    }
}
