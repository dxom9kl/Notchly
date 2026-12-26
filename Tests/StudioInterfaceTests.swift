import SwiftUI
import AppKit

/// Generated fixture, no screen or file capture.
private struct PlaybackFixture:View {
    let cover:CGImage
    var body:some View {
        HStack(spacing:40) {
            Image(decorative:cover,scale:1).resizable().interpolation(.high)
                .frame(width:238,height:238).shadow(color:.purple.opacity(0.26),radius:28)
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Label("NOTCHLY   /   RADIO",systemImage:"waveform")
                        .font(.system(size:12,weight:.semibold)).tracking(1.4)
                    Spacer()
                    Image(systemName:"heart.fill").foregroundStyle(.pink)
                }.foregroundStyle(Color(red:0.80,green:0.70,blue:1))
                Spacer()
                Text("Night Drive").font(.system(size:37,weight:.bold,design:.rounded)).tracking(-1)
                Text("Aurora   ·   After hours").font(.system(size:18,weight:.medium)).foregroundStyle(.secondary)
                Spacer()
                HStack(alignment:.center,spacing:2) {
                    ForEach(0..<76,id:\.self) { index in
                        let height = 7+24*abs(sin(Double(index)*2.5)*sin(Double(index)*0.08))
                        Capsule().fill(index < 37 ? Color(red:0.77,green:0.63,blue:1):.white.opacity(0.19))
                            .frame(width:3,height:height)
                    }
                }.frame(height:32)
                HStack {
                    Text("1:48").foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing:31) {
                        Image(systemName:"backward.fill")
                        Image(systemName:"pause.fill").font(.system(size:24))
                        Image(systemName:"forward.fill")
                    }.font(.system(size:17))
                    Spacer()
                    Text("3:43").foregroundStyle(.secondary)
                }.monospacedDigit().font(.system(size:14)).frame(height:36)
            }.frame(width:380,height:222)
        }
        .foregroundStyle(.white).environment(\.colorScheme,.dark)
        .frame(width:774,height:350)
        .background(RadialGradient(colors:[Color(red:0.18,green:0.10,blue:0.28),Color(red:0.067,green:0.062,blue:0.095)],
                                   center:.leading,startRadius:32,endRadius:740))
    }
}

@main @MainActor
struct StudioInterfaceTests {
    static let dest = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    static let language = CommandLine.arguments.count > 2 ? CommandLine.arguments[2]:"ru"
    static var count = 0
    static func render<V:View>(_ root:V,key:String,width:CGFloat,height:CGFloat,light:Bool = false) throws {
        let frame = CGRect(x:0,y:0,width:width,height:height)
        let host = NSHostingView(rootView:root.frame(width:width,height:height).environment(\.colorScheme,light ? .light:.dark))
        host.sizingOptions = []
        let win = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        win.isReleasedWhenClosed = false
        if key.hasPrefix("capture-") { win.isOpaque = false; win.backgroundColor = .clear; win.hasShadow = false }
        win.appearance = NSAppearance(named:light ? .aqua:.darkAqua)
        host.frame = frame;win.contentView = host;win.display()
        let until = Date(timeIntervalSinceNow:0.18)
        while Date() < until { _ = RunLoop.current.run(mode:.default,before:until) }
        host.layoutSubtreeIfNeeded();host.displayIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        let data = rep.representation(using:.png,properties:[:])!
        precondition(data.count > 1000)
        if key.hasPrefix("studio-") || key.hasPrefix("light") || key == "narrow" {
            // A backdrop compositing regression once left only the icons
            // visible in a transparent editor. Verify a whole grid of pixels.
            let visible = (1...9).flatMap { i in (1...9).compactMap { j in
                rep.colorAt(x:rep.pixelsWide*i/10,y:rep.pixelsHigh*j/10)?.alphaComponent
            } }.filter { $0 > 0.95 }
            precondition(visible.count > 73,"Incomplete editor surface: "+key)
        }
        if key.hasPrefix("capture-") {
            let w = rep.pixelsWide,h = rep.pixelsHigh
            for y in [4,h/2,h-5] {
                for x in [3,w-4] {
                    precondition(rep.colorAt(x:x,y:y)!.alphaComponent < 0.05,"Opaque capture margin: "+key)
                }
            }
            precondition(rep.colorAt(x:w/2,y:h/2)!.alphaComponent > 0.99,"Missing screenshot")
        }
        if key == "region" {
            // The real desktop has turned green since the picker froze the purple one.
            for y in [10,rep.pixelsHigh-11] {
                for x in [10,rep.pixelsWide-11] {
                    let pixel = rep.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
                    precondition(pixel.blueComponent > 0.16 && pixel.blueComponent < 0.44 &&
                                 pixel.greenComponent < pixel.blueComponent,"Missing dimmed frozen display")
                }
            }
        }
        try data.write(to:dest.appendingPathComponent(key+".png"))
        count += 1
        win.contentView = nil;win.close()
    }
    static func region(_ source:CGImage) throws {
        let screen = CGRect(x:-1100,y:135,width:1050,height:620)
        let visible = screen.insetBy(dx:20,dy:40)
        let selection = CGRect(x:screen.minX+400,y:screen.maxY-135-270,width:414,height:270)
        let desktop = ZStack(alignment:.topLeading) {
            LinearGradient(colors:[Color(red:0.26,green:0.27,blue:0.48),Color(red:0.57,green:0.33,blue:0.49)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
            Image(decorative:source,scale:2).clipShape(.rect(cornerRadius:27))
                .shadow(radius:24,y:12).offset(x:68,y:95)
        }.frame(width:screen.width,height:screen.height)
        let renderer = ImageRenderer(content:desktop)
        renderer.scale = 2
        let frozen = renderer.cgImage!
        let layout = StudioRegionLayout(screen:screen,visible:visible,selection:selection,dim:0.42,frozen:frozen)!
        precondition(layout.area == CGRect(x:400,y:135,width:414,height:270))
        precondition(StudioRegionLayout(screen:screen,visible:visible,selection:.zero,dim:0.42) == nil)
        for x:CGFloat in [0,410.5,1000] {
            for y:CGFloat in [0,296,580] {
                let region = CGRect(x:screen.minX+x,y:screen.minY+y,width:48,height:32)
                let l = StudioRegionLayout(screen:screen,visible:visible,selection:region,dim:0.42)!
                let bars = l.palettes(width:449,height:162)
                precondition(l.safe.contains(bars.tools) && l.safe.contains(bars.actions))
                precondition(!bars.tools.intersects(bars.actions) && !bars.tools.intersects(l.area) && !bars.actions.intersects(l.area))
            }
        }
        let crop = frozen.cropping(to:layout.area.applying(.init(scaleX:2,y:2)))!
        let doc = StudioDocument(image:crop,name:"Night Drive",scale:2)
        doc.expandCapture = {}
        doc.skin = StudioSkin.presets[2]
        doc.mutate { value in
            var arrow = StudioLayer(.arrow,.zero)
            arrow.style.color = 0xb499ff;arrow.style.width = 9
            arrow.points = [.init(x:498,y:113),.init(x:729,y:65)]
            arrow.updateBounds()
            value.layers = [arrow]
        }
        let sample = ZStack(alignment:.topLeading) {
            Color.green
            StudioEditor(doc:doc,floating:true,placement:layout)
        }
        try render(sample,key:"region",width:screen.width,height:screen.height)
    }
    static func integration(_ scene:StudioSnapshot) throws {
        let suite = "test.studio."+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let board = NSPasteboard.withUniqueName()
        defer {
            prefs.removePersistentDomain(forName:suite)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at:root)
        }
        let vault = StudioVault(.init(root:root))
        let center = StudioCenter(defaults:prefs,pasteboard:board,vault:vault)
        let capture = center.edit(scene,show:false,capture:true)
        let window = capture.window
        precondition(window.canBecomeKey && window.canBecomeMain && !window.isOpaque)
        precondition(!window.styleMask.contains(.titled) && window.backgroundColor.alphaComponent == 0)
        precondition(!window.hasShadow && !window.isVisible)
        window.display()
        let host = window.contentView!
        host.layoutSubtreeIfNeeded()
        var views = [host]
        while let view = views.popLast() {
            if let canvas = view as? StudioBoardView {
                precondition(canvas.floating && window.makeFirstResponder(canvas))
                break
            }
            views.append(contentsOf:view.subviews)
        }
        guard let canvas = window.firstResponder as? StudioBoardView else { fatalError("Missing capture canvas") }
        func command(_ key:UInt16) {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:1,
                                         windowNumber:window.windowNumber,context:nil,characters:"",
                                         charactersIgnoringModifiers:"",isARepeat:false,keyCode:key)!
            precondition(canvas.performKeyEquivalent(with:event))
        }
        command(24)
        precondition(!capture.doc.fit && capture.doc.zoom > 0)
        command(29)
        precondition(capture.doc.fit && capture.doc.page == scene.page)
        capture.doc.busy = true
        window.performClose(nil)
        precondition(center.documents[capture.doc.id] != nil)
        capture.doc.busy = false
        command(13) // Command-W goes through the delegate even without a title bar.
        precondition(center.documents.isEmpty)
        let left = center.edit(scene,show:false)
        precondition(left.window.styleMask.contains(.titled))
        let right = center.edit(scene,show:false)
        precondition(center.documents.count == 2 && left.doc !== right.doc)
        let readKey = StudioReadKey(revision:left.doc.contentStamp,fast:false,privateAreas:false)
        left.lastReading = (readKey,StudioReading(lines:[.init(text:"Test",box:CGRect(x:12,y:10,width:38,height:16))]))
        center.scan(left,mode:.text,markers:true)
        precondition(left.doc.lines.count == 1 && !left.doc.busy && center.activeReads.isEmpty)
        precondition(right.lastReading == nil && readKey != StudioReadKey(revision:readKey.revision,fast:true,privateAreas:false))
        precondition(readKey != StudioReadKey(revision:readKey.revision,fast:false,privateAreas:true))
        left.doc.rotate(1);precondition(right.doc.page == scene.page)
        precondition(left.lastReading == nil)
        left.doc.undo()
        func settle(_ ready:()->Bool) {
            let end = Date(timeIntervalSinceNow:24)
            while !ready() && Date() < end {
                _ = RunLoop.current.run(mode:.default,before:Date(timeIntervalSinceNow:0.045))
            }
            precondition(ready())
        }
        // A fresh selection must stay exactly under its original display pixels.
        // Exercise both default copy-and-dismiss and the explicit keep-open option.
        if let screen = NSScreen.main {
            let image = scene.source.image.cropping(to:CGRect(x:0,y:0,width:308,height:128))!
            let shot = StudioSnapshot(page:.init(image.studioSize,scale:2),source:.init(image:image),name:"Region")
            center.options.setFlag("history.copies",false)
            center.options.setFlag("thumb.show",false)
            for keep in [true,false] {
                center.options.setFlag("region.close",!keep)
                let box = CGRect(x:screen.frame.minX+29,y:screen.frame.maxY-191,width:154,height:64)
                let location = StudioRegionLayout(screen:screen.frame,visible:screen.visibleFrame,selection:box,
                                                  dim:0.42,frozen:scene.source.image)!
                let editor = center.edit(shot,show:false,capture:true,placement:location)
                let win = editor.window
                editor.windowDidBecomeKey(.init(name:NSWindow.didBecomeKeyNotification,object:win))
                precondition(win.level.rawValue > NSWindow.Level.mainMenu.rawValue &&
                             win.level.rawValue < NSWindow.Level.popUpMenu.rawValue)
                editor.windowDidResignKey(.init(name:NSWindow.didResignKeyNotification,object:win))
                precondition(win.level == .normal)
                editor.windowDidBecomeKey(.init(name:NSWindow.didBecomeKeyNotification,object:win))
                win.display()
                let host = win.contentView!
                host.layoutSubtreeIfNeeded()
                var pending = [host]
                var found:StudioBoardView?
                while let view = pending.popLast() {
                    if let board = view as? StudioBoardView { found = board;break }
                    pending.append(contentsOf:view.subviews)
                }
                guard let surface = found else { fatalError("Missing region canvas") }
                let real = win.convertToScreen(surface.convert(surface.viewport.image,to:nil))
                precondition(real == box,"Moved capture: \(real) instead of \(box)")
                precondition(win.makeFirstResponder(surface))
                let ink = editor.doc
                ink.choose(.arrow)
                func mouse(_ kind:NSEvent.EventType,_ point:CGPoint) -> NSEvent {
                    let location = surface.convert(surface.viewport.point(point),to:nil)
                    return NSEvent.mouseEvent(with:kind,location:location,modifierFlags:[],timestamp:0,
                                              windowNumber:win.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                }
                surface.mouseDown(with:mouse(.leftMouseDown,.init(x:12,y:12)))
                surface.mouseDragged(with:mouse(.leftMouseDragged,.init(x:270,y:104)))
                surface.mouseUp(with:mouse(.leftMouseUp,.init(x:270,y:104)))
                precondition(ink.page.layers.count == 1)
                let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:1,
                                            windowNumber:win.windowNumber,context:nil,characters:"c",
                                            charactersIgnoringModifiers:"c",isARepeat:false,keyCode:8)!
                board.clearContents()
                precondition(surface.performKeyEquivalent(with:event))
                settle { center.fileJobs.isEmpty }
                let copy = StudioRaster.image(board.data(forType:.png)!)!
                precondition(copy.width == image.width && copy.height == image.height)
                precondition(StudioFormat.png.encode(copy) != StudioFormat.png.encode(image))
                precondition((center.documents[ink.id] != nil) == keep)
                if keep {
                    precondition(location.frozen === scene.source.image)
                    ink.expandCapture?()
                    host.layoutSubtreeIfNeeded()
                    precondition(ink.expandCapture == nil && win.styleMask.contains(.resizable))
                    precondition(surface.window === win && ink.page.layers.count == 1)
                    ink.undo()
                    precondition(ink.page.layers.isEmpty)
                    editor.close()
                }
                precondition(location.frozen == nil && ink.expandCapture == nil && win.level == .normal)
            }
        }
        var submitted = 0
        center.onCopy = { bytes in submitted += 1;precondition(!bytes.isEmpty) }
        center.deliver(left,action:.copy)
        settle { center.fileJobs.isEmpty }
        precondition(submitted == 1 && board.types?.contains(.png) == true)
        center.options.editable = true
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let file = root.appendingPathComponent("sample.png")
        var saves = 0, refused = false
        center.onSave = { _ in saves += 1 }
        center.write(scene,to:file,window:left)
        precondition(left.doc.busy && !left.windowShouldClose(left.window))
        center.write(scene,to:file,window:left) { success in refused = !success }
        precondition(refused)
        settle { center.fileJobs.isEmpty }
        precondition(saves == 1 && !left.doc.busy)
        let cancelled = root.appendingPathComponent("cancelled.png")
        center.write(scene,to:cancelled,window:left)
        center.fileJobs[left.doc.id]?.cancel()
        settle { center.fileJobs.isEmpty }
        precondition(saves == 1 && !left.doc.busy && !FileManager.default.fileExists(atPath:cancelled.path))
        center.reload()
        settle { center.records.count == 1 }
        precondition(center.records[0].editable)
        precondition(left.record == center.records[0].id)
        let copy = right.doc.page
        right.doc.mutate { $0.frame.background = 36 }
        let second = root.appendingPathComponent("another.png")
        center.write(StudioSnapshot(right.doc),to:second,window:right)
        settle { center.fileJobs.isEmpty }
        center.reload()
        settle { center.records.count == 2 }
        try render(StudioLibrary(center:center),key:"library",width:964,height:642)
        let result = StudioReading(lines:[.init(text:"Notchly Studio",box:.init(x:95,y:72,width:377,height:47)),
            .init(text:"user@example.org",box:.init(x:95,y:144,width:418,height:47))],
            codes:[.init(value:"https://example.org",box:.init(x:260,y:400,width:280,height:280))])
        for mode in [StudioReadMode.text,.translation,.privacy] {
            let reader = StudioReadingPanel(reading:result,page:copy,online:false,copy:{ _ in },apply:{ _ in },retry:{ _ in },close:{},mode:mode)
            try render(reader.frame(maxWidth:.infinity,maxHeight:.infinity).background(.background),key:"reading-"+String(describing:mode),width:573,height:442)
        }
        left.close()
        precondition(center.documents.count == 1)
        right.close()
        precondition(center.documents.isEmpty)
        center.shutdown()
    }
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        UserDefaults.standard.register(defaults:["interfaceLanguage":language])
        let logo = StudioRaster.image(URL(fileURLWithPath:"Resources/NotchlyMusic.png"))!
        let renderer = ImageRenderer(content:PlaybackFixture(cover:logo))
        renderer.scale = 2
        let source = renderer.cgImage!
        try region(source)
        let doc = StudioDocument(image:source,name:"Night Drive",scale:2)
        doc.choose(.arrow)
        try render(StudioEditor(doc:doc,floating:true),key:"capture-glass",width:870,height:532)
        try render(StudioEditor(doc:doc,floating:true),key:"capture-narrow",width:698,height:360)
        doc.mutate { value in
            value.frame.kind = .window
            value.frame.padding = 0.145
            value.frame.background = 30
            value.frame.radius = 0.044
            var ring = StudioLayer(.oval,CGRect(x:101,y:91,width:516,height:516))
            ring.style.color = 0xd0a7ff
            ring.style.width = 5
            ring.style.line = .dash
            var arrow = StudioLayer(.arrow,.zero)
            arrow.style.color = 0xff7044;arrow.style.width = 10
            arrow.points = [.init(x:1280,y:236),.init(x:1400,y:156)]
            arrow.updateBounds()
            var marker = StudioLayer(.number,.init(x:1122,y:222,width:92,height:92))
            marker.style.color = 0xff7044;marker.style.fontSize = 60
            value.layers = [ring,marker,arrow]
        }
        for tool in [StudioTool.arrow,.text,.number,.lens,.redact,.crop,.stamp,.select] {
            doc.choose(tool)
            if tool == .arrow { doc.selection = [doc.page.layers[2].id] }
            try render(StudioEditor(doc:doc),key:"studio-"+tool.rawValue,width:1124,height:792)
        }
        doc.choose(.text)
        try render(StudioEditor(doc:doc),key:"narrow",width:710,height:520)
        let prior = doc.skin, title = doc.name, page = doc.page
        doc.skin = StudioSkin(accent:0xffd13b,panel:0xf9fbff,canvas:0xdde6f3)
        doc.name = String(repeating:"Тестовое изображение с очень длинным названием ✦ ",count:6)
        let large = StudioEditor(doc:doc).environment(\.dynamicTypeSize,.accessibility3)
        try render(large,key:"light",width:812,height:561,light:true)
        try render(large,key:"light-small",width:710,height:476,light:true)
        try render(StudioEditor(doc:doc,floating:true),key:"capture-light",width:812,height:561,light:true)
        doc.name = title;doc.skin = prior
        precondition(doc.page == page)
        let panels = HStack(alignment:.top,spacing:16) {
            StudioFrames(doc:doc).background(.white.opacity(0.07),in:.rect(cornerRadius:14))
            VStack(spacing:12) {
                StudioAdjust(doc:doc).background(.white.opacity(0.07),in:.rect(cornerRadius:14))
                StudioColorPanel(doc:doc).background(.white.opacity(0.07),in:.rect(cornerRadius:14))
            }
            StudioLayers(doc:doc).background(.white.opacity(0.07),in:.rect(cornerRadius:14))
        }.padding(25).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top).background(Color(white:0.10))
        try render(panels,key:"properties",width:1070,height:620)
        try integration(StudioSnapshot(doc))
        let full = doc.canvas.render(doc.page)!
        try StudioFormat.png.encode(full)!.write(to:dest.appendingPathComponent("export.png"))
        print("StudioInterfaceTests passed: \(count) native windows, \(full.width)×\(full.height) PNG, \(language)")
    }
}
