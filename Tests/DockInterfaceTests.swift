import AppKit
import SwiftUI
import SwiftTerm
import CoreAudio

// A real AppKit hosting hierarchy with no global shortcuts, no capture, no
// pasteboard history, no user shell and no visible windows.
@main @MainActor
struct DockInterfaceTests {
    static let output = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    static var count = 0
    static func turn(_ interval:TimeInterval) {
        let end = Date(timeIntervalSinceNow:interval)
        while Date() < end { _ = RunLoop.current.run(mode:.default,before:end) }
    }
    static func render<V:View>(_ view:V,_ key:String,_ size:CGSize,settle:TimeInterval = 0.09,dark:Bool = true) throws {
        if let filter = ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"], !filter.isEmpty,
           !filter.split(separator:",").contains(where:{ key.hasPrefix(String($0)) }) { return }
        let root = view.frame(width:size.width,height:size.height).background(dark ? Color(dock:0x16161c):Color(dock:0xf4f5fa))
            .environment(\.colorScheme,dark ? .dark:.light)
        let host = NSHostingView(rootView:root)
        host.sizingOptions = []
        let frame = CGRect(origin:.zero,size:size)
        let win = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
        host.frame = frame
        win.contentView = host
        win.display()
        turn(settle)
        host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { fatalError("no image") }
        host.cacheDisplay(in:host.bounds,to:rep)
        guard let bytes = rep.representation(using:.png,properties:[:]),bytes.count > 700 else { fatalError("empty \(key)") }
        try bytes.write(to:output.appendingPathComponent(key+".png"))
        let unreachable = covered(host)
        precondition(unreachable.isEmpty,"\(key): something invisible takes the clicks from \(unreachable)")
        count += 1
        print("✓",key,Int(host.bounds.width),Int(host.bounds.height))
        win.contentView = nil
        win.close()
        turn(0.015)
    }
    /// Switches, lists and buttons that can be seen but not clicked, because something lies above them.
    /// SwiftUI cuts only what people see: a picture that is bigger than its card still takes the mouse from everything around it.
    static func covered(_ host:NSView) -> [String] {
        var views = [host],next = 0
        while next < views.count { views += views[next].subviews; next += 1 }
        return views.compactMap { $0 as? NSControl }.filter { control in
            guard control.isEnabled,!control.isHiddenOrHasHiddenAncestor,!(control is NSScroller),(control as? NSTextField)?.isEditable != false,
                  !(control.superview is NSControl),control.bounds.width > 5,control.bounds.height > 5 else { return false }
            // SwiftUI takes the clicks on a checkbox itself, together with those on its words.
            if String(describing:type(of:control)).hasPrefix("FocusRing") { return false }
            let middle = CGPoint(x:control.bounds.midX,y:control.bounds.midY)
            guard control.visibleRect.contains(middle),let frame = host.superview else { return false }
            return host.hitTest(frame.convert(middle,from:control)).map { $0 === control || $0.isDescendant(of:control) } != true
        }.map { "\(type(of:$0)) \($0.accessibilityLabel() ?? "") \(host.convert($0.bounds,from:$0))" }
    }
    static func verifyCovers() {
        func look(_ height:CGFloat) -> Int {
            let host = NSHostingView(rootView:VStack(spacing:0) {
                Toggle("",isOn:.constant(true)).toggleStyle(.switch).labelsHidden().frame(height:40)
                ZStack { Color.blue; Circle().frame(width:height,height:height) }.frame(height:60).clipShape(Rectangle())
            }.frame(width:200,height:200))
            let win = NSWindow(contentRect:CGRect(x:0,y:0,width:200,height:200),styleMask:.borderless,backing:.buffered,defer:false)
            win.isReleasedWhenClosed = false; win.contentView = host; win.display(); turn(0.05); host.layoutSubtreeIfNeeded()
            defer { win.contentView = nil; win.close() }
            return covered(host).count
        }
        precondition(look(50) == 0 && look(180) == 1,"The check for covered controls has to see a cover")
    }
    /// Feed only our own rendered fixtures to preview cards. This never
    /// turns on screen recording, takes a system screenshot or asks for AX.
    static func windowChecks() throws {
        let pages = ["dockSpaces","dockThemes","dockPets","dockWidgets","dockWorkshop","dockMotion","dock"]
        let titles = ["Разделы","Темы","Питомцы","Виджеты","Мастерская","Анимации","Панель"]
        var images:[CGWindowID:NSImage] = [:]
        let rows = pages.enumerated().map { i,page in
            let id = CGWindowID(i+501)
            let file = output.appendingPathComponent("reference-"+page+".png")
            if FileManager.default.fileExists(atPath:file.path),let icon = NSImage(contentsOf:file) {
                images[id] = icon
            }
            return DesktopWindow(pid:84,number:id,title:titles[i],application:"Notchly",
                                 frame:.init(x:0,y:0,width:1180,height:800))
        }
        let mark = Bundle.main.url(forResource:"NotchlyMark",withExtension:"png").flatMap(NSImage.init(contentsOf:))
        let columns = WindowMinimize.allCases.filter { $0 != .system }
        let edges:[DockEdge] = [.bottom,.left,.right]
        if let image = images[501] {
            let flights = VStack(spacing:10) {
                ForEach(edges,id:\.self) { edge in
                    HStack(spacing:10) {
                        ForEach(columns,id:\.self) { mode in
                            let dest = CGRect(x:edge == .left ? 3:234,y:edge.vertical ? 21:2,width:20,height:20)
                            WindowFlight(image:image,from:CGRect(x:31,y:59,width:193,height:131),to:dest,
                                         area:CGRect(x:0,y:0,width:258,height:200),mode:mode,edge:edge,progress:0.35)
                                .frame(width:258,height:200).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:14))
                        }
                    }
                }
            }
            try render(flights,"flight-layouts",.init(width:1090,height:654))
        }
        let choices = VStack(spacing:16) {
            ForEach(edges,id:\.self) { edge in
                WindowFlightChoices(selection:.constant(edge == .bottom ? "genie":"scale"),edge:edge)
            }
        }.padding()
        try render(choices,"flight-settings",.init(width:710,height:444),settle:0.22)
        for mode in WindowPresentation.allCases {
            var prefs = WindowPreferences(["windows.style":mode.rawValue,"windows.motion":"instant"])
            let state = WindowSelection(rows,preferences:prefs,icons:mark.map { [84:$0] } ?? [:],preview:images)
            state.nav.select(2)
            precondition(!state.images.enabled)
            if images.count == pages.count {
                try render(WindowSwitcherView(state:state,origin:.center),"examples-"+mode.rawValue,mode.size,settle:0.065)
                if mode == .fan || mode == .list {
                    state.theme = .stereo
                    state.nav.select(0)
                    try render(WindowSwitcherView(state:state,origin:.center),"pale-"+mode.rawValue,mode.size,settle:0.065,dark:false)
                }
            }
            state.clear()
            precondition(state.images.images.isEmpty)
            for motion in WindowEntryMotion.allCases {
                for emphasis in WindowEmphasis.allCases {
                    for fly in [true,false] {
                        prefs.motion = motion;prefs.emphasis = emphasis;prefs.fly = fly
                        let test = WindowSelection(rows,preferences:prefs,icons:[:])
                        precondition(!test.images.enabled && test.preferences == prefs)
                        test.nav.start(from:84,direction:1)
                        test.nav.step(-1)
                        precondition(test.nav.selection == rows[0])
                        test.clear()
                    }
                }
            }
        }
        print("✓ 144 presentation preferences and selection paths, preview teardown and disabled sources")
    }
    static func browsingChecks(_ hub:Hub,_ store:DockStore) throws {
        let directory = output.appendingPathComponent("Sample folder",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        for name in ["Contact sheet.png","Summer sketch.heic","Studio recording.mp4","Draft.txt","Export.gif"] {
            try Data().write(to:directory.appendingPathComponent(name))
        }
        let file = DockEntry(kind:.folder,value:directory.path)
        let popup = DockFolderView(entry:file,configure:{},close:{})
        try render(popup,"folder-files",.init(width:380,height:415),settle:0.54)
        let group = DockFolderView(entry:.init(kind:.group),configure:{},close:{},add:{})
        try render(group,"folder-group",.init(width:380,height:415))
        let browser = DockEntry.app("/Applications/Google Chrome.app")
        let profiles = ["Default","Profile 1","Profile 2"].map { DockBrowser.Profile(id:$0,identity:"fixture") }
        let before = store.options
        store.add(browser)
        let id = store.options.selected
        store.changeProfile(id) { space in
            precondition(space.browser(browser.id,profile:profiles[1],copy:false))
            precondition(space.browser(browser.id,profile:profiles[2],copy:true))
        }
        let menu = BrowserPicker(store:store,profile:id,entry:store.options.active.items.first(where:{$0.id == browser.id})!,
                                 browser:.chrome,choices:profiles)
        try render(VStack { menu }.padding(20),"folder-profiles",.init(width:610,height:273))
        let again = store.slots(store.options.active,catalog:hub.apps,allowLoading:false)
        precondition(again.compactMap { $0.entry?.browserBadge } == ["1","2"])
        store.options = before
        let domain = ["persistent-apps":(DockStore.apps+DockStore.apps).map { ["tile-data":["file-data":["_CFURLString":URL(fileURLWithPath:$0).absoluteString]]] }]
        let pins = DockEntry.systemPins(domain)
        precondition(pins.map(\.value) == DockStore.apps)
        print("Test folder, empty group, browser pins, profile badges and deduplication passed")
    }
    static func reportChecks(_ hub:Hub) throws {
        let session = InputSafety()
        let safe = InputSafety()
        let lost = InputSafety()
        for control in [session,safe,lost] { control.send(.trusted(true)) }
        safe.send(.settings(true))
        lost.send(.disabled)
        try render(VStack(spacing:12) {
            InputSafetySettings(input:session)
            Divider()
            InputSafetySettings(input:safe)
            Divider()
            InputSafetySettings(input:lost)
        }.padding(22),"input-recovery",.init(width:604,height:326))
        session.send(.request(true))
        session.send(.settings(true))
        session.send(.trusted(false))
        session.send(.settings(false))
        session.send(.trusted(true))
        precondition(!session.gate.open && session.gate.interrupted)
        var report = SupportReport.capture(hub)
        report.monitors = [.init(width:1440,height:900,scale:2,notch:true)]
        report.version = "2.0.0";report.build = "26";report.preview = false
        report.accessibility = false;report.screenCapture = false
        let file = output.appendingPathComponent("Notchly-report.txt")
        try report.write(to:file,includeAccess:false)
        let text = try String(contentsOf:file,encoding:.utf8)
        precondition(text == report.text(includeAccess:false) && text.contains("1440"))
        precondition(!text.contains("/") && !text.contains("Accessibility") && !text.contains("Screen Recording"))
        precondition(!text.contains(hub.dock.options.active.name))
        try render(SupportReportView(report:report,includeAccess:true),"support-local",.init(width:546,height:446))
        report.version = "/Users/private/Documents"
        report.build = "https://example.com"
        let redacted = report.text(includeAccess:true)
        precondition(!redacted.contains("/") && redacted.contains("Accessibility"))
        for name in MenuBarFace.marks { precondition(MenuBarFace.mark(name) != nil,"Unknown menu mark \(name)") }
        var options = hub.options.menuBar
        let expected = MenuBarFace.image(options:options,load:nil).size
        options.symbol = "a.name.that.does.not.exist"
        precondition(MenuBarFace.mark(options.symbol) == nil && MenuBarFace.image(options:options,load:nil).size == expected)
        options.symbol = "camera.viewfinder"
        let sample = MenuBarFace.image(options:options,load:nil)
        precondition(sample.size == expected && sample.tiffRepresentation != nil)
        try render(VStack(spacing:12) {
            Image(nsImage:sample)
            MenuMarkPicker(options:.constant(options))
        }.padding(14),"support-icons",.init(width:408,height:176))
        options.icon = true
        options.hidesIcons = true
        let load = SystemLoad(processor: 0.4, memory: 0.6, temperature: 56)
        let base = MenuBarFace.image(options: options, load: load, microphone: true)
        for mark in AwakeMark.allCases {
            options.symbol = mark.rawValue
            let data = try JSONEncoder().encode(options)
            let saved = try JSONDecoder().decode(PanelOptions.MenuBar.self, from: data)
            precondition(saved.symbol == mark.rawValue)
            let image = MenuBarFace.image(options: saved, load: load, microphone: true,
                                          awakeMark: .init(active: true, remainingFraction: 0.55), awakeDetail: "30 min")
            precondition(image.size == base.size && image.tiffRepresentation != nil)
            precondition(image.accessibilityDescription?.contains("30 min") == true)
            precondition(image.accessibilityDescription?.contains(MenuMicrophone.title) == true)
        }
        print("Local-only report, consent for status, supported symbols, unknown-symbol fallback and stable status width passed")
    }
    static func iconChecks(_ hub:Hub,_ store:DockStore) throws {
        let apps = DockStore.apps
        let path = apps[0]
        let desk = store.icons
        let before = store.options
        store.options = DockOptions(applications:apps)
        store.options.active.theme = .spectrum
        let profile = store.options.selected
        let glyph = IconStamp(mark:.symbol,symbol:"safari.fill",paper:0x2278df,border:true)
        desk.change(glyph,path:path,store:store)
        let copy = store.options.active.iconPack!
        let clone = desk.shelf.pack(copy)!
        precondition(clone.base == .original && desk.canUndo(store.options.active))
        desk.change(IconStamp(mark:.letter,text:"M",paper:0x338b75),path:apps[1],store:store)
        desk.change(IconStamp(mark:.outline,paper:0x95499e),path:apps[2],store:store)
        let painted = store.slots(store.options.active,catalog:hub.apps)
        let reference = store.slots(store.options.active,catalog:hub.apps,originals:true)
        precondition(painted.filter { $0.stamp != nil }.count == 3)
        precondition(reference.allSatisfy { $0.stamp == nil })
        precondition(painted.first { $0.appPath == path }?.stamp == glyph)
        let picture = DockWorkshop(hub:hub,store:store,page:1,appPath:path)
        try render(ScrollView { VStack(spacing:15) { picture }.padding(22) },"icon-workshop",.init(width:892,height:690),settle:0.36)
        try render(ScrollView { VStack(spacing:15) { picture }.padding(18) },"icon-small",.init(width:520,height:695),dark:false)
        try render(ScrollView { VStack(spacing:15) { DockWorkshop(hub:hub,store:store) }.padding(22) },
                   "icon-sets",.init(width:892,height:774))
        store.add(.widget(.agents))
        let order = store.options.active.items
        desk.undo(store)
        precondition(store.options.active.items == order && desk.stamp(apps[2],profile:store.options.active) == nil)
        desk.reset(path,store:store,profile:profile)
        precondition(desk.stamp(path,profile:store.options.active) == nil)
        desk.undo(store)
        precondition(desk.stamp(path,profile:store.options.active) == glyph)
        desk.remove(copy,store:store)
        precondition(desk.shelf.packs.isEmpty && store.options.active.iconPack == nil)
        desk.undo(store)
        precondition(desk.stamp(path,profile:store.options.active) == glyph)
        store.options = before
        desk.finish()
        print("Icon selection, custom copy, comparison, undo without reverting order, one-icon reset and delete recovery passed")
    }
    static func studioChecks(_ hub:Hub) throws {
        let name = "StudioTest."+UUID().uuidString
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        let testBoard = NSPasteboard.withUniqueName()
        defer { testBoard.releaseGlobally() }
        let center = StudioCenter(defaults:defaults,pasteboard:testBoard)
        let shots = Shots()
        shots.source.allowed = { true }
        shots.source.ask = { fatalError("No real permissions for a test") }
        shots.source.freeze = { _ in fatalError("Cannot read the display") }
        shots.source.window = { _ in fatalError("Cannot capture windows") }
        for section in StudioSection.allCases {
            let controls = StudioSettings(hub:hub,shots:shots,center:center,section:section)
            try render(ScrollView { controls.padding(24) },"studio-preferences-\(section.id)",.init(width:842,height:780))
        }
        let frame = CGRect(x:0,y:0,width:760,height:512)
        let cg = StudioRaster.context(frame.size)!
        cg.setFillColor(StudioRaster.color(0x182442));cg.fill(frame)
        cg.setFillColor(StudioRaster.color(0xb172a5));cg.fill(CGRect(x:40,y:88,width:544,height:344))
        let photo = cg.makeImage()!
        let screen = FrozenScreen(image:photo,frame:frame,windows:[.init(id:1,frame:.init(x:40,y:80,width:544,height:344),app:"Test")],displayID:99)
        let area = CGRect(x:40,y:80,width:544,height:344)
        // The window callback above deliberately fails the test. None of
        // these selections can safely be re-read after AppKit takes focus.
        for index in 0..<4 {
            var screen = screen
            let name = ["Menu","Spotlight","App","App"][index]
            let picked = FrozenScreen.Window(id:123,frame:area,app:name,pid:101,clipped:index == 2,transient:index < 2)
            screen.windows = [picked]
            var options = StudioOptions()
            options.setFlag("cursor",index == 3)
            if index == 3 {
                // A large, distinctive pointer already embedded in the frozen
                // display must survive a window crop at the very same point.
                cg.setFillColor(StudioRaster.color(0xff2255))
                cg.fill(CGRect(x:90,y:320,width:85,height:85))
                screen = FrozenScreen(image:cg.makeImage()!,frame:frame,windows:[picked],displayID:99)
            }
            let chooser = CaptureSession(options:.init(),source:shots.source,still:true)
            chooser.presentsWindows = false
            var result = [StudioSelection]()
            chooser.selected = { result.append($0) }
            chooser.prepare(.quick,options:options,previous:nil)
            chooser.begin([screen],start:.area,mouse:CGPoint(x:218,y:139))
            chooser.views.first!.choose(area,window:picked)
            precondition(result.count == 1 && result.first?.sourceName == name)
            let cropped = result[0].image
            precondition(cropped.studioSize == area.size)
            let pixel = StudioRaster.sample(cropped,at:CGPoint(x:82,y:64))!
            precondition(pixel == (index == 3 ? 0xff2255:0xb172a5),"frozen frame changed")
        }
        print("PASS — transient menus, Spotlight, clipped window and large cursor stayed in the frozen frame")
        let part = CGRect(x:30,y:90,width:365,height:183)
        let last = StudioLastArea(display:screen.display,area:part)
        let thumbnail = StudioThumbnail(.init(image:photo,scale:1),file:nil)
        thumbnail.size = .init(width:270,height:185)
        try render(StudioThumbnailView(item:thumbnail,hovered:true),"capture-thumb",.init(width:306,height:226))
        for anchor in ["tl","tr","bl","br"] {
            let a = StudioThumbnails.frame(thumbnail.size,screen:frame,corner:anchor,index:0)
            let b = StudioThumbnails.frame(thumbnail.size,screen:frame,corner:anchor,index:1)
            precondition(frame.contains(a) && frame.contains(b) && !a.intersects(b))
        }
        let initial = CGRect(x:71,y:24,width:260,height:130)
        let zoomed = PinnedPicture.zoomed(initial,anchor:CGPoint(x:78,y:104),ratio:0.5,width:360,maximum:800)
        precondition(abs(zoomed.minX+zoomed.width*0.30-149)<0.001 && abs(zoomed.minY+zoomed.height*0.80-128)<0.001)
        let status = StudioScrollStatus()
        status.width = 760;status.height = 1820;status.preview = photo
        try render(StudioLongControls(status:status),"capture-scroll",.init(width:254,height:436))
        let owner = FrozenScreen.Window(id:18,frame:frame,app:"Test",pid:12345)
        let sample = StudioSelection(command:.scroll,image:photo,display:screen.display,area:part,owner:owner)
        let check = StudioScrollTarget(sample,top:frame.maxY)!
        precondition(check.matches([owner]))
        let over = FrozenScreen.Window(id:25,frame:part,app:"Other",pid:321)
        precondition(!check.matches([over,owner]) && !check.matches([over]) && !check.matches([]))
        var switched = owner;switched.pid = 234
        precondition(!check.matches([switched]))
        let moved = FrozenScreen.Window(id:owner.id,frame:frame.offsetBy(dx:12,dy:0),app:"Test",pid:owner.pid)
        precondition(!check.matches([moved]))
        let rect = StudioPlacement.controls(.init(width:212,height:396),near:part,on:frame)
        precondition(frame.contains(rect) && !rect.intersects(part))
        for command in StudioCommand.capture + [.recordScreen,.gif,.recordArea] {
            let session = CaptureSession(options:.init(),source:shots.source,still:true)
            session.presentsWindows = false
            var result = [StudioSelection](),done = 0
            session.ended = { done += 1 }
            session.selected = { [weak session] choice in
                precondition(choice.isRegion == (command == .region || command == .previous))
                precondition(session?.panels.isEmpty == !choice.isRegion)
                result.append(choice)
            }
            session.prepare(command,options:.init(),previous:last)
            let start:CaptureKind = command == .recognition ? .words:command == .display || command == .recordScreen ? .screen:.area
            session.begin([screen],start:start,mouse:CGPoint(x:218,y:139))
            if ![.display,.recordScreen,.previous].contains(command) { session.views.first!.choose(part) }
            session.act(.done)
            precondition(done == 1 && result.count == 1 && result[0].command == command && session.panels.isEmpty)
            let size = start == .screen ? frame.size:part.size
            precondition(result[0].image.studioSize == size)
            if command.recording {
                let store = FilmStore(root:FileManager.default.temporaryDirectory.appendingPathComponent(name))
                let operation = FilmRecorder(result[0],options:center.options,store:store)
                operation.presentWindows = false
                var completions = 0
                operation.completion = { movie,prefs,error in
                    precondition(movie == nil && error == nil && prefs.format == (command == .gif ? .gif:.mp4))
                    completions += 1
                }
                operation.prepare()
                precondition(operation.panel.phase == .setup && !operation.working && operation.panel.options.plan.valid)
                operation.panel.cancel()
                operation.cancel()
                precondition(completions == 1)
            }
        }
        let session = CaptureSession(options:.init(),source:shots.source,still:true)
        session.presentsWindows = false
        var options = StudioOptions()
        options.setFlag("confirm",true)
        session.prepare(.region,options:options,previous:nil)
        session.selected = { _ in fatalError("No result after cancellation") }
        session.begin([screen],start:.area,mouse:.init(x:90,y:80))
        try render(CaptureBar(model:session.model,camera:.zero,still:true),"capture-bar",.init(width:570,height:87))
        session.views.first!.choose(part)
        precondition(session.model.phase == .editing)
        session.model.sizeSelection(.init(width:390,height:301))
        precondition(session.views.first!.area?.size == CGSize(width:390,height:301))
        session.model.sizeSelection(.init(width:1920,height:1080))
        precondition(session.views.first!.area?.size == CGSize(width:390,height:301))
        try render(StudioConfirmBar(model:session.model),"capture-confirm",.init(width:372,height:65))
        session.act(.cancel)
        precondition(session.views.isEmpty)
        print("✓ Nine synthetic capture modes, repeat area, exact size, cancel and no duplicate deliveries")
    }
    static func checkClocks() throws {
        let name = "NotchlyTest."+UUID().uuidString
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        let day = WidgetDay(defaults:defaults)
        var p = DockProfile(.empty)
        let source = DockEntry.widget(.time)
        p.add(source)
        day.tidy([p])
        let countdown = day.companion(.timer,source:source,profile:p)
        let lap = day.companion(.stopwatch,source:source,profile:p)
        precondition(lap.id != countdown.id)
        let date = Date()
        day.adjust(countdown) { $0.duration = 120; $0.toggle(date) }
        day.adjust(lap) { $0.toggle(date) }
        let pinned = DockEntry.widget(.timer)
        p.add(pinned)
        day.tidy([p])
        precondition(day.companion(.timer,source:source,profile:p).id == pinned.id)
        precondition(day.clock(pinned).seconds(date+15) == 105)
        p.items.removeAll { $0.id == pinned.id }
        day.tidy([p])
        let restored = WidgetDay(defaults:defaults)
        let same = restored.companion(.timer,source:source,profile:p)
        precondition(restored.clock(same).seconds(date+30) == 90)
        precondition(restored.clock(lap).seconds(date+30) == 30)
        restored.tidy([])
        precondition(restored.state.clocks.isEmpty)
        let reveal = DockReveal(.liquid,reduced:false)
        reveal.set(true); reveal.set(false)
        precondition(!reveal.closing && !reveal.open)
    }

    static func checkEveryday(_ store:DockStore,_ defaults:UserDefaults) throws {
        let data = WidgetDay(defaults:defaults)
        let focus = DockEntry.widget(.focus),water = DockEntry.widget(.waterTimer),note = DockEntry.widget(.note)
        let now = Date()
        data.adjust(focus) { $0.toggle(now) }
        data.adjust(water) { $0.toggle(now) }
        data.water(1,at:now+32)
        precondition(data.state.water.value(now+32) == 1 && data.clock(water).started == now+32 && data.clock(focus).started == now)
        let elapsed = now+259200
        data.advance(at:elapsed)
        precondition(data.clock(water).started == elapsed && data.clock(focus).rounds == 1)
        data.advance(at:elapsed)
        precondition(data.clock(focus).rounds == 1)
        data.setQuiet(.init(enabled:true))
        data.note(note.id).wrappedValue = "Test note"
        data.hideNote(note.id).wrappedValue = true
        data.save()
        let next = WidgetDay(defaults:defaults)
        precondition(next.note(note.id).wrappedValue == "Test note" && next.hideNote(note.id).wrappedValue)
        precondition(next.quiet.enabled)
        // A note comes back with the next tile, and what was hidden stays hidden.
        var space = DockProfile(.empty)
        space.add(note);next.tidy([space])
        space.items.removeAll();next.tidy([space])
        let fresh = DockEntry.widget(.note)
        space.add(fresh);next.tidy([space])
        precondition(next.note(fresh.id).wrappedValue == "Test note" && next.hideNote(fresh.id).wrappedValue)
        // A timer rings also while the display sleeps, and the Dock says it afterwards.
        let clock = WidgetDay(defaults:defaults),timer = DockEntry.widget(.timer)
        var rings = 0
        clock.ring = { rings += 1 }
        clock.start(store)
        clock.adjust(timer) { $0.toggle(now) }
        clock.suspended = true
        clock.advance(at:now+301)
        precondition(rings == 1 && store.message == nil)
        clock.suspended = false
        precondition(rings == 1 && store.message != nil)
        clock.stop();store.message = nil
        try render(WidgetTimerPanel(data:data,entry:water).padding(12),"daily-water",.init(width:318,height:353))
        try render(WidgetDailyFace(day:next,entry:note,unit:56,horizontal:true).padding(8),"daily-private",.init(width:194,height:69))
        var permission = true
        let first = DockPeople.Person(id:"1",name:"Alex North",emails:["home@example.org","work@example.org"],phones:["+1 202 555 0117"])
        let second = DockPeople.Person(id:"2",name:"Robin Green",emails:["robin@example.org"],phones:[])
        let people = DockPeople(live:false,permission:{permission},records:{ _,_ in [first,second] })
        var pin = DockEntry.widget(.favorites)
        pin.members = ["2","1","3"]
        people.use([pin])
        for _ in 0..<120 where people.resolving { turn(0.01) }
        precondition(people.contacts(pin).map(\.name) == [second.name,first.name])
        precondition(first.address("work@example.org",via:"mailto")?.scheme == "mailto")
        precondition(first.address("outside@example.org",via:"mailto") == nil)
        precondition(first.address(first.phones[0],via:"facetime-audio")?.absoluteString == "facetime-audio:+12025550117")
        precondition(DockPeople.unreadValue("0\n") == 0 && DockPeople.unreadValue("") == nil && DockPeople.unreadValue("-1") == nil)
        try render(DockPeoplePanel(data:people,store:store,profile:store.options.active.id,initial:pin).padding(16),"daily-people",.init(width:371,height:223))
        permission = false;people.refresh()
        precondition(people.selected.isEmpty && !people.allowed && people.contacts(pin).isEmpty)
        people.use([])
        permission = true;people.refresh()
        precondition(people.selected.isEmpty && !people.resolving)
        let source = ClockPulse(live:false)
        let widgets = DockWidget.allCases.filter { $0.group == .time }
        source.use(Set(widgets))
        source.advance(ISO8601DateFormatter().date(from:"2024-12-31T09:59:58Z")!,force:true)
        for vertical in [false,true] {
            let columns = [GridItem](repeating:.init(.flexible()),count:vertical ? 7:4)
            let group = LazyVGrid(columns:columns,spacing:12) {
                ForEach(widgets,id:\.self) { widget in
                    let u:CGFloat = vertical ? 49:54
                    let size = vertical ? CGSize(width:u,height:widget.span*u):CGSize(width:widget.span*u,height:u)
                    let entry = DockEntry(kind:.widget,value:widget.rawValue,options:["clockFormat":"12","zone":"UTC"])
                    WidgetClockFace(entry:entry,widget:widget,theme:.glass,size:size,pulse:source)
                        .frame(width:size.width,height:size.height)
                        .background(.white.opacity(0.078),in:RoundedRectangle(cornerRadius:10))
                }
            }.padding(14)
            try render(group,vertical ? "daily-vertical":"daily-row",vertical ? .init(width:516,height:448):.init(width:892,height:316))
        }
        source.use([])
        print("✓ Saved private notes, drink interval and quiet hours, one focus notice, mock contacts revoked and fourteen clock faces")
    }

    private final class TestLevel:LevelRoute {
        let plan:MixerPlan
        var level:Int
        var active = true
        init(_ plan:MixerPlan,_ level:Int) { self.plan = plan;self.level = level }
        func set(_ percent:Int) { level = percent }
        func running() -> Bool { active }
        func stop() { active = false }
    }
    private actor ForecastFixture {
        var calls = 0
        func obtain(_ url:URL) throws -> DockPublicData.Reply {
            calls += 1
            if calls > 1 { return .init(status:429,data:Data()) }
            let now = Date()
            let midnight = Calendar.current.startOfDay(for:now).timeIntervalSince1970
            let hours = (0..<49).map { midnight+Double(3600*$0) }
            let days = (0..<7).map { midnight+Double(86400*$0) }
            let codes = [1,0,61,3,0,45,2,3]
            let current:[String:Any] = ["time":now.timeIntervalSince1970,"temperature_2m":9.0,"apparent_temperature":6.4,
                        "wind_speed_10m":14.5,"wind_gusts_10m":25.0,"wind_direction_10m":70,"relative_humidity_2m":68,
                        "weather_code":1,"is_day":1]
            let hourly:[String:Any] = ["time":hours,"temperature_2m":hours.indices.map { ($0%6)+4 },
                                      "weather_code":hours.indices.map { codes[$0%codes.count] }]
            let daily:[String:Any] = ["time":days,"temperature_2m_min":[1,0,-1,3,4,1,0],"temperature_2m_max":[10,7,6,7,10,9,8],
                   "sunrise":days.map { $0+7.5*3600 },"sunset":days.map { $0+17.25*3600 },"weather_code":Array(codes.prefix(7)),
                   "precipitation_probability_max":[5,1,75,60,15,5,10]]
            let source:[String:Any] = ["timezone":TimeZone.current.identifier,"current":current,"hourly":hourly,"daily":daily]
            return .init(status:200,data:try JSONSerialization.data(withJSONObject:source))
        }
    }
    static func utilityChecks(_ hub:Hub,_ store:DockStore,_ prefs:UserDefaults) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("Notchly-\(UUID())",isDirectory:true)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:temp) }
        let shelf = Shelf(defaults:prefs)
        let files = ["1.txt","2.txt","3.txt"].map { temp.appendingPathComponent($0) }
        for file in files { try Data("sample".utf8).write(to:file) }
        shelf.add(files+files)
        precondition(shelf.items == files && shelf.shareable(Set(files)) == files)
        let second = Shelf(defaults:prefs)
        precondition(second.items == files)
        try FileManager.default.removeItem(at:files[2])
        precondition(shelf.shareable(Set(files)).isEmpty && shelf.items == files)
        shelf.removeReferences(Set(files.suffix(2)))
        precondition(shelf.items == [files[0]] && FileManager.default.fileExists(atPath:files[1].path))
        let day = WidgetDay(defaults:prefs)
        let a = URL(string:"https://example.org/1")!,b = URL(string:"https://example.net/2")!
        day.addLink(a,label:"Design")
        day.addLink(b,label:"Builds")
        day.addLink(URL(string:"file:///wrong")!)
        day.moveLink(b,by:1)
        day.addLink(a,label:"Notchly")
        let restored = WidgetDay(defaults:prefs)
        precondition(restored.state.links == [a,b] && restored.title(a) == "Notchly")
        let commands = DockShortcuts { args in
            if args.first == "list" { return "Focus\nBuild" }
            if args == ["run","Build"] { return "" }
            throw CocoaError(.executableLoad)
        }
        func idle() { for _ in 0..<150 where commands.busy { turn(0.01) } }
        commands.list();idle()
        precondition(commands.choices.map(\.name) == ["Focus","Build"])
        commands.run(commands.choices[1]);commands.run(commands.choices[0]);idle()
        precondition(commands.status == .done && commands.selected?.name == "Build")
        var action = DockEntry.widget(.shortcut)
        action.options["name"] = "Build"
        try render(WidgetShortcutPanel(store:store,commands:commands,entry:action,profile:store.options.active.id)
            .padding(19),"tools-shortcut",.init(width:380,height:211))
        commands.run(commands.choices[0]);idle()
        precondition(commands.status == .failed)
        try render(WidgetLinksPanel(day:restored,close:{}).padding(18),"tools-links",.init(width:340,height:210))
        try render(WidgetEmojiPanel(clipboard:hub.clipboard,close:{}).padding(18),"tools-emoji",.init(width:377,height:355))
        try render(WidgetUnitsPanel(clipboard:hub.clipboard).padding(18),"tools-units",.init(width:335,height:303))
        for w in [DockWidget.voice,.switches,.capture] {
            let panel = DockWidgetPanel(hub:hub,store:store,entry:.widget(w),widget:w,profile:store.options.active.id,configure:{},close:{})
            try render(panel,"tools-"+w.id,w.popupSize)
        }
        print("✓ Shared shelf references, offline AirDrop selection, persistent links, manually invoked mock shortcut, failed command")
    }

    static func mediaChecks(_ hub: Hub) throws {
        let player = hub.player, audio = hub.widgets.audio
        let song = Song(title:"Nova • Preview",artist:"Notchly Studio",length:180)
        defer { player.dockFixture(nil); audio.forget(song); player.configure(hub.options.media) }
        // Synthetic labels, no audio, external lyrics service or live player.
        let labels = (1...18).map { index in
            String(format:"[00:%02d]Пример строки %02d",index,index)
        }.joined(separator:"\n")
        audio.attach(labels,to:song)
        for layout in MediaOptions.Tile.Words.allCases {
            var options = MediaOptions()
            options.dock = .init(source:true,line:true,words:layout)
            player.configure(options)
            player.dockFixture(song,current:4.5,picture:Hamster.record)
            precondition(!player.isPlaying && player.position == 4.5 && player.dockBadge != nil)
            let size = DockWidget.player.popupSize(for:hub)
            try render(DockMusicPanel(player:player,audio:audio,close:{}),"music-\(layout.rawValue)",size)
            precondition(player.position == 4.5 && audio.sheets[song]?.caption(at:player.position,fallback:"") == "Пример строки 04")
        }
        let widgets:[DockWidget] = [.track,.art,.titleOnly,.player,.miniPlayer]
        for vertical in [false,true] {
            let rail = HStack(spacing:9) {
                ForEach(widgets,id:\.self) { widget in
                    let unit:CGFloat = vertical ? 53:42
                    let extent = DockEntry.widget(widget).units * unit
                    let size = vertical ? CGSize(width:unit,height:extent):CGSize(width:extent,height:unit)
                    WidgetMediaFace(player:player,audio:audio,widget:widget,size:size)
                        .frame(width:size.width,height:size.height)
                        .background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
                }
            }
            try render(rail,vertical ? "music-vertical":"music-row",vertical ? .init(width:352,height:255):.init(width:735,height:70))
        }
        for unit in stride(from:CGFloat(22),through:120,by:0.5) {
            for widget in [DockWidget.track,.player,.miniPlayer] {
                var item = DockEntry.widget(widget)
                item.width = 0.75
                let size = CGSize(width:unit,height:item.units*unit)
                let geometry = MediaKeyLayout(size:size,three:widget != .track)
                let keys = geometry.three ? [geometry.previous,geometry.play,geometry.next]:[geometry.play]
                var bottom = unit
                for key in keys {
                    precondition(key.y-unit*0.255 > bottom && key.x == unit/2)
                    bottom = key.y+unit*0.255
                    precondition(bottom <= size.height)
                }
            }
        }
        player.dockFixture(.init(title:"Next",artist:"Fixture"),current:0)
        precondition(player.artwork == nil && player.dockBadge == nil && audio.sheets[player.song!] == nil)
        print("✓ Media source switch, pause, three caption layouts, 591 sets of portrait transport targets")
    }

    static func meterChecks(_ store:DockStore) throws {
        let monitor = SystemMonitor()
        let meters = WidgetMetrics(live:false)
        let battery = Power(read:{ .init(level:76,isCharging:false,minutes:342,onAC:false) })
        battery.inDock = true
        defer { battery.inDock = false }
        let volume = MeterVolume(id:"external",title:"Studio",root:URL(fileURLWithPath:"/Volumes/Studio"),total:1_000_000_000_000,free:384_000_000_000)
        meters.preview(volumes:[volume],network:.init(down:2700000,up:121000),gpu:nil)
        monitor.preview((0..<40).map { i in
            var value = SystemLoad()
            value.processor = sin(Double(i)*0.38)*0.15+0.33
            value.memory = 0.625
            value.usedMemory = ProcessInfo.processInfo.physicalMemory*5/8
            value.temperature = 49
            return value
        })
        let widgets = [DockWidget.cpu,.memory,.rings,.network,.battery,.disk]
        try render(HStack(spacing:11) {
            ForEach(widgets) { widget in
                let box = CGSize(width:widget.span*46,height:46)
                DockMetersFace(monitor:monitor,metrics:meters,powerSource:battery,widget:widget,size:box,volume:volume.id)
                    .frame(width:box.width,height:box.height).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
            }
        },"meters-strip",.init(width:widgets.map { $0.span*46 }.reduce(0,+)+86,height:78))
        var row = DockEntry.widget(.disk)
        row.options = ["volume":"external","volumeName":"Studio"]
        let view = DockMetersPanel(store:store,metrics:meters,powerSource:battery,monitor:monitor,entry:row,profile:UUID()).padding(16)
        try render(view,"meters-storage",.init(width:387,height:432))
        meters.preview(volumes:[],network:nil,gpu:0.46)
        try render(view,"meters-disconnected",.init(width:387,height:432))
        precondition(monitor.active == nil && battery.state == nil && battery.battery?.level == 76)
    }
    static func weatherChecks(_ store:DockStore) throws {
        let fixture = ForecastFixture()
        let transport = DockPublicData(fetch:{ try await fixture.obtain($0) })
        let data = DockOnline(source:transport)
        let items = DockWidget.allCases.filter { $0.group == .weather }.map { widget in
            var row = DockEntry.widget(widget)
            row.options = ["city":"Лиссабон","lat":"38.72","lon":"-9.14"]
            return row
        }
        let url = items[0].publicSource!
        data.use(items)
        var limit = Date()+4
        while data.data[url] == nil && Date() < limit { turn(0.015) }
        guard case .weather(let forecast) = data.data[url] else { fatalError("missing fixture") }
        precondition(items.count == 9 && data.data.count == 1 && forecast.nextHours(at:.now).count == 24)
        let frame = CGSize(width:393,height:521)
        try render(DockOnlinePanel(data:data,store:store,profile:UUID(),initial:items[0]).padding(18),"weather-panel",frame)
        try render(LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3),spacing:10) {
            ForEach(items) { entry in
                let widget = entry.widget!
                let size = CGSize(width:widget.span*50,height:50)
                DockOnlineFace(data:data,entry:entry,size:size,widget:widget)
                    .frame(width:size.width,height:size.height)
                    .background(Color(dock:0x272836),in:RoundedRectangle(cornerRadius:12))
            }
        }.padding(12),"weather-faces",.init(width:518,height:207))
        data.refresh(url,force:true)
        limit = Date()+4
        while !data.error.contains(url) && Date() < limit { turn(0.015) }
        precondition(data.failure[url] == .rateLimit && data.updated[url] != nil && data.data[url] != nil)
        try render(DockOnlinePanel(data:data,store:store,profile:UUID(),initial:items[0]).padding(18),"weather-stale",frame)
        let reader = UUID()
        data.panel(reader,source:url)
        data.use([])
        precondition(data.data[url] != nil)
        data.panel(reader,source:nil)
        precondition(data.data.isEmpty && data.loading.isEmpty && data.updated.isEmpty)
        print("✓ Nine weather faces share one feed, last good forecast, rate limit, panel-only lifetime")
    }
    private actor CalendarFixture:AgendaProvider {
        var canRead = true
        var rejectWrite = false
        func reject() { rejectWrite = true }
        func authorize(reminders:Bool) async throws -> Bool { false }
        func snapshot(from:Date,until:Date,events:Bool,reminders:Bool) async throws -> AgendaSnapshot {
            let now = Date()
            let books = [AgendaBook(id:"work",title:"Работа",writable:true,standard:true),
                         AgendaBook(id:"share",title:"Команда",writable:false)]
            let items = [
                AgendaEvent(id:"1",title:"Обсудить макет",start:now+480,end:now+1800,place:"Студия",calendar:"work",tint:0xb7a3f8),
                AgendaEvent(id:"2",title:"Проверить прототип",start:now+2700,end:now+4500,
                            link:URL(string:"https://example.org/room"),calendar:"share",tint:0x85d9c6),
                AgendaEvent(id:"3",title:"Выбрать тему",start:now+5300,end:now+6100,calendar:"work",tint:0xf0ae74)
            ]
            let jobs = [AgendaReminder(id:"1",title:"Подготовить заметки",calendar:"work"),
                        AgendaReminder(id:"2",title:"Обзор сборки",calendar:"share")]
            return .init(access:events,tasks:reminders,calendars:events ? books:[],lists:reminders ? books:[],
                         events:events ? items:[],reminders:reminders ? jobs:[])
        }
        func save(_ action:AgendaAction) async throws {
            if action.target != "work" || rejectWrite { throw AgendaStore.Failure.notWritable }
        }
    }
    static func calendarChecks() throws {
        func wait(_ ready:()->Bool) {
            let end = Date()+3
            while Date() < end && !ready() { turn(0.015) }
            precondition(ready())
        }
        let mock = CalendarFixture()
        let data = DockCalendar(source:mock)
        data.use([.calendar,.week])
        precondition(!data.busy && !data.access && !data.tasks)
        data.use([.twoEvents,.tasks])
        wait { !data.busy }
        precondition(data.state.events.count == 3 && data.reminders("share").count == 1)
        try render(DockCalendarPanel(data:data,entry:.widget(.agenda)),"events-panel",DockWidget.agenda.popupSize)
        wait { !data.busy }
        try render(DockCalendarPanel(data:data,entry:.widget(.tasks)).padding(16),"events-lists",.init(width:370,height:265))
        wait { !data.busy }
        try render(AgendaComposer(data:data,book:.constant("work"),cancel:{},start:Date()).padding(18),
                   "events-create",.init(width:272,height:216))
        var done = 0
        data.commit(.remind(book:"share",title:"read only")) { done += 1 }
        precondition(data.issue != nil && done == 0)
        data.commit(.create(book:"work",title:"Example",start:Date(),end:Date()+1200)) { done += 1 }
        wait { !data.busy && !data.saving }
        precondition(data.issue == nil && done == 1)
        var ready = false
        Task { await mock.reject();ready = true }
        wait { ready }
        data.commit(.finish(book:"work",item:"1")) { done += 1 }
        wait { !data.busy && !data.saving }
        precondition(data.issue != nil && done == 1)
        let first = data.present(reminders:false,dates:WidgetCalendars(.now).dates(month:true))
        let second = data.present(reminders:true,dates:[])
        data.dismiss(first)
        data.use([])
        wait { !data.busy }
        precondition(data.tasks && !data.access && data.state.events.isEmpty && data.monthEvents.isEmpty)
        data.dismiss(second)
        precondition(data.state == AgendaSnapshot())
        print("✓ Synthetic agenda, no live EventKit calls, read-only list, stale panel, rejected write and zero demand")
    }
    static func terminalChecks(_ store:DockStore) throws {
        let prefs = ["terminal.cwd":output.path,"terminal.shell":"/bin/sh",
                     "terminal.meta":"1","terminal.size":"small","terminal.palette":"green"]
        var started = 0
        let terminal = DockTerminal { view,shell,path in
            precondition(shell == "/bin/sh" && path.standardizedFileURL.path == output.standardizedFileURL.path)
            started += 1
            view.startProcess(executable:"/bin/cat",args:[],environment:["TERM=xterm-256color"],currentDirectory:path.path)
        }
        defer { terminal.stop() }
        precondition(!terminal.handleEscape(nil))
        terminal.start(prefs)
        guard let view = terminal.view,terminal.running else { fatalError("test terminal failed") }
        precondition(view.optionAsMetaKey && terminal.directoryURL?.path == output.path)
        terminal.send(source:view,data:ArraySlice("Notchly Studio   /   Workspace 02".utf8))
        turn(0.32)
        let before = String(decoding:view.getTerminal().getBufferAsData(),as:UTF8.self)
        precondition(before.contains("Notchly Studio"))
        terminal.dismiss(keep:true)
        var changed = prefs
        changed["terminal.cwd"] = "/"
        changed["terminal.meta"] = "0"
        terminal.start(changed)
        precondition(started == 1 && terminal.view === view && !view.optionAsMetaKey && terminal.directoryURL?.path == output.path)
        try render(DockTerminalPanel(terminal:terminal,store:store).padding(18),"terminal-live",.init(width:510,height:310))
        precondition(!terminal.handleEscape(NSTextView()) && terminal.handleEscape(view))
        precondition(terminal.running && terminal.clipboardRead(source:view) == nil)
        terminal.dismiss(keep:false)
        precondition(!terminal.running && terminal.view == nil && terminal.directoryURL == nil && !terminal.handleEscape(view))
        precondition(DockTerminal.directory(["terminal.cwd":"/this/does/not/exist/\(UUID())"]) == FileManager.default.homeDirectoryForCurrentUser)
        print("✓ Test PTY only, input and Escape, same session on second open, directory, Option mode, close and release")
    }
    static func clipboardChecks() throws {
        let domain = "Notchly.UI.Clipboard."+UUID().uuidString
        let board = NSPasteboard.withUniqueName()
        let defaults = UserDefaults(suiteName:domain)!
        let clips = Clipboard(board:board,defaults:defaults,frontApp:{ nil })
        let diary = WidgetDay(defaults:defaults)
        defer {
            clips.setRecording(false)
            diary.stop()
            board.releaseGlobally()
            defaults.removePersistentDomain(forName:domain)
        }
        clips.setRecording(true)
        let tag = clips.group("Проекты")!
        let tag2 = clips.group("Палитра")!
        _ = clips.group("Ссылки")
        let a = Clip(text:"Notchly 2.0\n\nЭкран выбора виджетов\nи нижняя панель",pinned:true,category:tag)
        let b = Clip(text:"#84A9FA",pinned:true,category:tag2)
        diary.addSnippet("Сборка готова к проверке")
        clips.preview([a,b,Clip(text:"https://github.com/dxom9kl/Notchly"),Clip(text:"Макет окна.png",files:[URL(fileURLWithPath:"/tmp/Missing-\(UUID())")])],recording:true)
        precondition(clips.search("пане",group:tag).count == 1 && clips.search("notchly",kind:.link).count == 1)
        let catalog = DockClipboardPanel(board:clips,close:{}).padding(17).defaultAppStorage(defaults)
        try render(catalog,"paste-history",.init(width:798,height:287))
        clips.pause(true)
        clips.privatePreview = true
        try render(ClipHistoryRules(board:clips).padding(18),"paste-rules",.init(width:732,height:367))
        try render(DockSnippetsPanel(data:diary,clipboard:clips,close:{}).padding(19),"paste-text",.init(width:352,height:325))
        try render(HStack(spacing:18) {
            ForEach([DockWidget.clipboard,.snippets,.lastCopy]) { w in
                DockClipboardFace(board:clips,day:diary,widget:w,unit:47)
            }
        },"paste-private",.init(width:194,height:64))
        precondition(clips.paused && !clips.collecting && clips.group("проекты") == nil)
        print("✓ Clipboard categories, private faces, pinned and editable snippets, dedicated pasteboard")
    }
    static func mixerChecks() throws {
        let stereo = MixerPlan.Device(object:1,uid:"Stereo",rate:48000,channels:2,
                                      transport:kAudioDeviceTransportTypeBuiltIn,inputStreams:0)
        let titles = ["Studio","Podcast","Browser"]
        let apps = Dictionary(uniqueKeysWithValues:titles.enumerated().map { index,name in
            (name,MixerPlan(device:stereo,processes:[.init(object:UInt32(index+1),pid:Int32.max-Int32(index),client:name)]))
        })
        let engine = MixerEngine(list:{apps},connect:{ choice,level in
            if choice == apps["Podcast"] { throw MixerError.access }
            return TestLevel(choice,level)
        })
        let desk = MixerDesk(engine:engine)
        defer { desk.finish() }
        func wait(_ predicate:() -> Bool) {
            let end = Date().addingTimeInterval(4)
            while Date() < end && !predicate() { turn(0.016) }
            precondition(predicate())
        }
        desk.display(true)
        wait { desk.visible == apps }
        desk.adjust("Studio",level:42,plan:apps["Studio"])
        desk.adjust("Browser",level:27,plan:apps["Browser"])
        wait { desk.working.isEmpty && desk.levels.count == 2 }
        for amount in 1...74 { desk.adjust("Studio",level:amount) }
        turn(0.09)
        precondition(desk.levels["Studio"] == 74 && desk.levels["Browser"] == 27)
        try render(MixerPanel(desk:desk).padding(17),"app-volume",.init(width:359,height:305))
        desk.adjust("Podcast",level:44,plan:apps["Podcast"])
        wait { desk.failure == .access }
        precondition(desk.levels["Podcast"] == nil && desk.levels.count == 2)
        try render(MixerPanel(desk:desk).padding(17),"app-volume-error",.init(width:359,height:305))
        desk.adjust("Studio",level:100)
        wait { desk.levels == ["Browser":27] }
        desk.display(false)
        desk.finish()
        turn(0.05)
        precondition(desk.levels.isEmpty && desk.visible.isEmpty)
    }

    static func ledgerTests(_ hub:Hub) throws {
        let ledger = AgentLedger { now,days,codex,claude in
            var value = AgentTotals(at:now)
            for i in value.days.indices.suffix(days) where i%6 != 1 {
                value.days[i].responses = i == 14 ? 0:i*4
                if codex {
                    value.days[i].codex = i == 14 ? 0:((i*73)%387)*539
                    value.days[i].codexReported = true
                    value.days[i].models["gpt-example"] = value.days[i].codex
                }
                if claude {
                    value.days[i].claude = i == 14 ? 0:((i*34)%329)*432
                    value.days[i].claudeReported = true
                    value.days[i].models["claude-example"] = value.days[i].claude
                }
            }
            return value
        }
        func complete() {
            let limit = Date().addingTimeInterval(5)
            while ledger.updating && Date() < limit { turn(0.014) }
            precondition(!ledger.updating && ledger.totals != nil)
        }
        var options = PanelOptions.Agents()
        options.codexActivity = true
        ledger.use(true,options:options)
        options.codexActivity = false
        options.claudeActivity = true
        ledger.use(true,options:options)
        complete()
        precondition(ledger.totals?.days.last?.codexReported == false && ledger.totals?.days.last?.claudeReported == true)
        options.codexActivity = true
        ledger.use(true,options:options)
        complete()
        ledger.refresh(days:30)
        complete()
        let totals = ledger.totals
        ledger.refresh(days:1)
        complete()
        precondition(ledger.totals == totals && totals?.days[14].reported == true && totals?.days[14].total == 0)
        let previous = hub.liveActivity
        let old = hub.options.agents
        hub.liveActivity = AgentActivity(codex:.init(count:2),claude:.init(questions:[.example]))
        hub.options.agents = options
        defer { hub.liveActivity = previous;hub.options.agents = old }
        let relay = AgentRelay(topic:Notification.Name(UUID().uuidString))
        var prefs = options
        prefs.clients = Set(AgentClient.allCases.map(\.rawValue))
        prefs.sessionDetails = true
        relay.configure(prefs)
        hub.options.agents.clients = prefs.clients
        hub.options.agents.sessionDetails = true
        var ended = 0
        relay.onDone = { ended += 1 }
        let a = AgentHook(client:.cursor,key:String(repeating:"1",count:32),turn:nil,action:.running,at:.now-1)
        let b = AgentHook(client:.copilot,key:String(repeating:"2",count:32),turn:nil,action:.running,at:.now-1)
        relay.apply(a);relay.apply(b);relay.apply(a)
        precondition(relay.rows.count == 2 && relay.badge?.count == 2)
        let events = AgentSessions(rows:[],claudeFirst:false,close:{},external:relay.rows)
        try render(events.padding(24),"session-clients",.init(width:390,height:255))
        try render(AgentConnections(hub:hub,relay:relay).padding(21),"session-links",.init(width:710,height:407))
        let indicator = AgentStrip(activity:AgentActivity(client:relay.badge),camera:141,side:58,moves:false)
        try render(indicator.padding(12),"session-other",.init(width:281,height:52))
        let done = AgentHook(client:.copilot,key:b.key,turn:nil,action:.done,at:.now)
        relay.apply(done);relay.apply(done)
        precondition(ended == 1 && relay.badge?.finished == true)
        relay.configure(.init())
        precondition(relay.rows.isEmpty && relay.badge == nil)
        let saved = hub.options.agents
        let privateRequest = AgentQuestion(agent:.claude,session:"x",call:"sample",index:0,text:"Private sample")
        hub.liveActivity.claude.questions = [privateRequest]
        hub.options.agents.questions = .badge
        precondition(hub.liveActivity.claude.asking && hub.liveActivity.questions[0].text == nil)
        hub.options.agents.questions = .off
        precondition(hub.liveActivity.questions.isEmpty)
        hub.options.agents = saved
        hub.liveActivity.claude.questions = [.example]
        let rows:[AgentLiveSession] = [
            .init(id:1,agent:.codex,thread:UUID(),updated:.now,state:.running),
            .init(id:2,agent:.codex,thread:UUID(),parent:1,updated:.now-65,state:.running),
            .init(id:3,agent:.claude,thread:nil,updated:.now,state:.question),
            .init(id:4,agent:.claude,thread:nil,updated:.now-160,state:.permission)
        ]
        try render(AgentSessions(rows:rows,claudeFirst:true,close:{}).padding(18),"session-list",.init(width:392,height:360))
        hub.options.agents.sessionDetails = true
        hub.settingsPage = .agents
        try render(SettingsView(hub:hub,tray:hub.tray),"session-options",.init(width:1180,height:870),settle:0.18)
        try render(AgentsPage(agents:hub.agents,hub:hub).padding(14),"session-top",.init(width:496,height:SectionID.agents.contentHeight+30))
        hub.options.agents = options
        let sample = DockAgentPanel(hub:hub,agents:hub.agents,ledger:ledger,item:.widget(.usage),close:{})
        try render(sample.padding(19),"agent-chart",.init(width:392,height:483))
        var planned = DockEntry.widget(.usage)
        planned.options = ["monthly.tokens":"2000000","monthly.responses":"125","monthly.credits":"2"]
        let example = AgentTotals.Month(tokens:1_324_500,responses:132,reported:true)
        try render(AgentBudgetCard(budget:.init(planned.options),month:example,partial:false).padding(17),
                   "budget-local",.init(width:392,height:267))
        try render(DockWidgetConfiguration(store:hub.dock,entry:planned,profile:hub.dock.options.selected,widget:.usage)
            .padding(18),"budget-options",.init(width:670,height:327))
        for variant in ["line","area"] {
            var entry = DockEntry.widget(.usage)
            entry.options["chart"] = variant
            let pane = DockAgentPanel(hub:hub,agents:hub.agents,ledger:ledger,item:entry,close:{})
            try render(pane.padding(19),"agent-"+variant,.init(width:392,height:543))
        }
        ledger.refresh(days:1)
        options.claudeActivity = false
        options.codexActivity = false
        ledger.use(false,options:options)
        turn(0.29)
        precondition(ledger.totals == nil && !ledger.updating)
        print("✓ Agent statistics cancel stale sources, preserve 30 days and distinguish missing from zero")
    }

    static func galleryTests(_ hub:Hub,_ store:DockStore) throws {
        let active = store.options.active
        let profile = active.id
        defer { store.options.active = active }
        var first = DockEntry.widget(.forecast)
        first.options = ["city":"Одесса","lat":"46.48","lon":"30.72","fahrenheit":"1"]
        let other = DockEntry.widget(.forecast)
        store.options.active.items = [first, .widget(.miniPlayer), .widget(.focus), .widget(.art), other]
        store.edit(other.id,profile:profile) {
            $0.options = ["city":"Лондон","lat":"51.51","lon":"-0.13"]
        }
        let second = store.options.active.items.last!
        precondition(second.publicSource != nil && first.publicSource != second.publicSource)
        func waitForCount(_ count:Int,at id:UUID? = nil) {
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                let markers = store.options.active.items
                if markers.count == count && (id == nil || markers.first?.id == id) { return }
                turn(0.008)
            }
            fatalError("local widget transfer timed out")
        }
        let moved = DockTransfer.provider(second,profile:profile)
        precondition(DockTransfer.receive([moved],store:store,profile:profile,before:first.id))
        waitForCount(5,at:other.id)
        let template = DockTransfer.template(.world,profile:profile)
        precondition(DockTransfer.receive([template],store:store,profile:profile,before:first.id))
        waitForCount(6,at:other.id)
        precondition(store.options.active.items[1].widget == .world)
        let world = store.options.active.items[1].id
        store.edit(world,profile:profile) { $0.options["zone"] = "Asia/Tokyo" }
        try render(DockGallery(hub:hub,store:store,tab:0).padding(24),"pinned-widgets",.init(width:870,height:568))
        let remove = DockTransfer.provider(first,profile:profile)
        precondition(DockTransfer.remove([remove],store:store,profile:profile))
        waitForCount(5,at:other.id)
        precondition(store.options.active.items.first == second && !store.options.active.items.contains(first))
        print("✓ Two different cities, drag from catalog, reorder and remove without affecting the second instance")
    }

    /// Keep magnification constant so only the popup can change the tray.
    /// Sample the exposed rim, both rounded ends, and the row behind the icons.
    static func fixedTrayChecks(_ opening:DockOpening,ground:CGRect,before:CGFloat) {
        let edge = opening.edge, vertical = edge.vertical, tray = opening.tray!
        let anchor = DockTrayAnchor(tray:tray,edge:edge,start:-before)
        let length = Int(vertical ? ground.height:ground.width)
        let depth = Int(vertical ? ground.width:ground.height)
        let phases:[DockJoin?] = [nil,DockJoin(opening,DockRise(0.025)),DockJoin(opening,DockRise(1)),
                                  DockJoin(opening,DockRise(0.1,closing:true)),nil]
        let token = UUID()
        defer { DockJoins.shared.set(nil,for:token) }
        // The WindowServer adds a glint even when the SwiftUI rim is open.
        // Check the native lens mask directly at both backing scales.
        for scale:CGFloat in [1,2] {
            for phase in phases {
                DockJoins.shared.set(phase,for:token)
                let renderer = ImageRenderer(content:DockContactMask(anchor:anchor)
                    .frame(width:ground.width,height:ground.height))
                renderer.scale = scale
                let image = NSBitmapImageRep(cgImage:renderer.cgImage!)
                func opacity(_ along:Int,_ inset:Int) -> CGFloat {
                    let across = edge == .left ? image.pixelsWide-1-inset:inset
                    return image.colorAt(x:vertical ? across:along,y:vertical ? along:across)!.alphaComponent
                }
                let center = Int(CGFloat(length)*scale/2)
                precondition(opacity(2,0) == 1 && opacity(center,Int(7*scale)) == 1)
                if let phase,let gap = anchor.gap(phase,in:ground.size) {
                    let contact = Int((vertical ? gap.midY:gap.midX)*scale)
                    precondition(opacity(contact,0) < 0.6 && opacity(contact,0) < opacity(contact,1))
                } else {
                    precondition(opacity(center,0) == 1)
                }
            }
        }
        for theme in DockTheme.allCases where theme.translucent {
            let view = DockSurface(theme:theme,vertical:vertical,backdrop:false,glass:.preview(tray,above:tray),
                                   orientation:edge,attachment:anchor)
                .frame(width:ground.width,height:ground.height).padding(8).environment(\.colorScheme,.dark)
            var reference:[CGFloat] = []
            for phase in phases {
                DockJoins.shared.set(phase,for:token)
                guard let image = ImageRenderer(content:view).cgImage else { fatalError("No tray") }
                let pixels = NSBitmapImageRep(cgImage:image)
                var values:[CGFloat] = []
                for along in [2,48,length/2,length-48,length-3] {
                    for inset in [0,8,depth/2,depth-1] where inset >= depth/2 || along != length/2 {
                        let across = edge == .left ? depth-1-inset:inset
                        let x = vertical ? across:along, y = vertical ? along:across
                        let c = pixels.colorAt(x:x+8,y:y+8)!.usingColorSpace(.sRGB)!
                        let a = c.alphaComponent
                        if inset == depth/2 { precondition(a > 0.08,"Clipped tray at \(along) on \(edge)") }
                        values += [a,a*c.redComponent,a*c.greenComponent,a*c.blueComponent]
                    }
                }
                if reference.isEmpty { reference = values }
                precondition(zip(reference,values).allSatisfy { abs($0.0-$0.1) < 0.012 },
                             "Tray light changed outside the opening for \(theme) on \(edge)")
            }
        }

        // ImageRenderer omits the native material. Keep the same hidden AppKit
        // host throughout a real join cycle and check the backing view itself.
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
        func material(_ root:NSView) -> NSView? {
            if root is NSVisualEffectView { return root }
            if #available(macOS 26,*),root is NSGlassEffectView { return root }
            for child in root.subviews { if let result = material(child) { return result } }
            return nil
        }
        for theme in [DockTheme.filament,.spectrum] {
            let view = DockSurface(theme:theme,vertical:vertical,orientation:edge,attachment:anchor)
                .frame(width:ground.width,height:ground.height)
            let host = NSHostingView(rootView:view)
            let win = NSWindow(contentRect:CGRect(origin:.zero,size:ground.size),styleMask:.borderless,
                               backing:.buffered,defer:false)
            win.isReleasedWhenClosed = false
            win.contentView = host
            defer { win.contentView = nil;win.close() }
            win.display();turn(0.04);host.layoutSubtreeIfNeeded()
            guard let initial = material(host) else {
                // SwiftUI can draw native glass without exposing an NSGlassEffectView.
                precondition(theme != .filament,"Missing fallback blur")
                continue
            }
            for phase in phases.dropFirst() {
                DockJoins.shared.set(phase,for:token)
                turn(0.025);host.layoutSubtreeIfNeeded()
                precondition(material(host) === initial,"Replaced \(theme) material on \(edge)")
            }
        }
    }

    // Check the optical surface independently of the animated outer clip.
    static func popupRefractionChecks() {
        let area = CGRect(x:-1024,y:-1024,width:2048,height:2048)
        precondition(DockPopupOptics(card:area,edge:.bottom) == nil)
        for edge in DockEdge.allCases {
            let side = edge.vertical
            let tray = side ? CGRect(x:0,y:0,width:63,height:652):CGRect(x:0,y:0,width:652,height:63)
            for depth:CGFloat in [72,108,376,720] {
                let size = side ? CGSize(width:depth,height:520):CGSize(width:520,height:depth)
                let frame = DockGeometry.popover(size:size,from:tray,edge:edge,area:area,gap:-1,tray:tray)
                let opening = DockOpening(style:.liquid,edge:edge,source:tray,frame:frame,tray:tray)
                let optics = DockPopupOptics(card:frame,edge:edge)
                precondition((optics != nil) == (depth >= 100))
                if let lens = optics {
                    let axis = CGPoint(x:lens.circle.midX,y:lens.circle.midY)
                    precondition(frame.contains(axis) && lens.amount < 0)
                    // The centre of the card must not lie on the flat optical axis.
                    precondition(hypot(axis.x-frame.midX,axis.y-frame.midY) > depth * 0.1)
                    precondition(lens.circle.width == lens.circle.height)
                    let padded = frame.insetBy(dx:-20,dy:-20)
                    for x in [padded.minX,padded.maxX] {
                        for y in [padded.minY,padded.maxY] {
                            precondition(hypot(x-axis.x,y-axis.y) < lens.radius,
                                         "Lens edge inside popup at \(edge), depth \(depth)")
                        }
                    }
                }
                for t:CGFloat in [0.105,0.21,0.62,1] {
                    let shoulder = DockJoin(opening,DockRise(t))!.shoulder
                    let path = DockFlyoutLens(theme:.spectrum,shoulder:shoulder).material.shape
                    var starts = 0, ends = 0
                    path.forEach { element in
                        switch element {
                        case .move: starts += 1
                        case .closeSubpath: ends += 1
                        default: break
                        }
                    }
                    precondition(starts == 1 && ends == 1,
                                 "Split popup lens at \(edge), depth \(depth), progress \(t)")
                    let box = path.boundingRect
                    precondition(path.contains(CGPoint(x:box.midX,y:box.midY)))
                }
            }
        }
        print("✓ Continuous popup refraction on three edges, single-contour fallback for compact and oversized cards")
    }

    /// Compose the two independent window slices on a transparent test canvas.
    /// A rim through their shared interior produces an abrupt alpha spike.
    static func joinedGlassChecks() {
        for edge in DockEdge.allCases {
            let vertical = edge.vertical
            let tray = vertical ? CGRect(x:-440,y:100,width:48,height:480):CGRect(x:-440,y:100,width:480,height:48)
            let size = vertical ? CGSize(width:72,height:244):CGSize(width:244,height:72)
            let area = CGRect(x:-800,y:-300,width:1200,height:1200)
            let box = DockGeometry.popover(size:size,from:tray,edge:edge,area:area,gap:-1,tray:tray)
            let opening = DockOpening(style:.liquid,edge:edge,source:tray,frame:box,tray:tray)
            let token = UUID()
            let joins = DockJoins()
            for t:CGFloat in [0.24,0.53,1] {
                let join = DockJoin(opening,DockRise(t))!
                joins.set(join,for:token)
                precondition(joins.current(tray,edge:edge) == join)
                precondition(joins.current(tray.offsetBy(dx:960,dy:0),edge:edge) == nil)
                // Both concave returns must be inside the native lens. A
                // rectangular lens stops at the card and leaves a seam here.
                let bounds = CGRect(origin:.zero,size:opening.outer.size)
                let shoulder = join.shoulder
                let outline = shoulder.path(in:bounds)
                let lens = shoulder.path(in:bounds,extensionDepth:52)
                let g = shoulder.geometry!
                for along in [g.box.minX-4,g.box.maxX+4] {
                    let point:CGPoint
                    switch edge {
                    case .bottom: point = CGPoint(x:along,y:bounds.maxY-3)
                    case .left: point = CGPoint(x:3,y:along)
                    case .right: point = CGPoint(x:bounds.maxX-3,y:along)
                    }
                    precondition(outline.contains(point) && lens.contains(point),
                                 "Uncovered popup bend on \(edge) at \(t)")
                }
                let frame = join.local(opening.outer),base = join.local(tray)
                let stage = ZStack(alignment:.topLeading) {
                    DockJoinedGlass(join:join,theme:.spectrum,card:false,preview:true)
                        .position(x:base.midX,y:base.midY)
                    DockJoinedGlass(join:join,theme:.spectrum,card:true,preview:true)
                        .position(x:frame.midX,y:frame.midY)
                }.frame(width:join.canvas.width,height:join.canvas.height).environment(\.colorScheme,.dark)
                let renderer = ImageRenderer(content:stage)
                renderer.scale = 2
                guard let image = renderer.cgImage else { fatalError("No joined surface") }
                let bitmap = NSBitmapImageRep(cgImage:image)
                let x = Int((edge == .left ? base.maxX:edge == .right ? base.minX:base.midX)*2)
                let y = Int((vertical ? base.midY:base.minY)*2)
                let values = (-14...14).map { i in
                    bitmap.colorAt(x:vertical ? x+i:x,y:vertical ? y:y+i)!.alphaComponent
                }
                precondition(values.min()! > 0.08 && values.max()!-values.min()! < 0.035,
                             "Gap or duplicate rim in \(edge) at \(t): \(values)")
            }
            joins.set(nil,for:token)
            precondition(joins.current(tray,edge:edge) == nil)

            // Magnification expands the painted ground beyond the tray used
            // to place a popup. Give the renderer room to see both rounded ends.
            let span = vertical ? tray.height:tray.width
            let positions:[(CGFloat,CGFloat)] = [(24,32),(span/2,28),(span-24,8)]
            for (center,before) in positions {
                let after = 40-before
                let anchor = vertical
                    ? CGRect(x:tray.minX,y:tray.maxY-center-24,width:tray.width,height:48)
                    : CGRect(x:tray.minX+center-24,y:tray.minY,width:48,height:tray.height)
                let ground = vertical
                    ? CGRect(x:tray.minX,y:tray.minY-after,width:tray.width,height:span+before+after)
                    : CGRect(x:tray.minX-before,y:tray.minY,width:span+before+after,height:tray.height)
                let popup = DockGeometry.popover(size:size,from:anchor,edge:edge,area:area,gap:-1,tray:tray)
                let active = DockOpening(style:.liquid,edge:edge,source:anchor,frame:popup,tray:tray)
                if center == span/2 { fixedTrayChecks(active,ground:ground,before:before) }
                let join = DockJoin(active,DockRise(1))!
                let margin:CGFloat = 8
                let stage = DockJoinedGlass(join:join,theme:.spectrum,card:false,preview:true,ground:ground)
                    .frame(width:ground.width+2*margin,height:ground.height+2*margin)
                    .environment(\.colorScheme,.dark)
                let renderer = ImageRenderer(content:stage)
                renderer.scale = 2
                guard let image = renderer.cgImage else { fatalError("No magnified surface") }
                let bitmap = NSBitmapImageRep(cgImage:image)
                func alpha(_ along:CGFloat,_ across:CGFloat) -> CGFloat {
                    let x = margin+(vertical ? across:along), y = margin+(vertical ? along:across)
                    return bitmap.colorAt(x:Int(x*2),y:Int(y*2))!.alphaComponent
                }
                let length = vertical ? ground.height:ground.width
                let depth = vertical ? ground.width:ground.height
                for end in [CGFloat(2),length-2] {
                    precondition(alpha(end,depth/2) > 0.08,
                                 "Clipped Dock end at \(end) on \(edge), popup at \(center)")
                    precondition(alpha(end,1) < 0.06 && alpha(end,depth-1) < 0.06,
                                 "Square Dock corners at \(end) on \(edge), popup at \(center)")
                }
            }
        }
        print("✓ Continuous glass and rounded magnified ends across three edges and popup positions")
    }

    static func themeChecks(_ hub:Hub) throws {
        popupRefractionChecks()
        joinedGlassChecks()
        let store = hub.dock
        let saved = store.options,language = hub.language,preview = store.previewing
        defer { store.options = saved;store.previewing = preview;hub.language = language }
        hub.language = .ru
        let options = PanelOptions.Popups(volumeEdge:.bottom,brightnessEdge:.bottom,agentEdge:.bottom,
                                          mediaEdge:.bottom,inputEdge:.bottom,cardsEdge:.bottom)
        var profile = DockProfile(.empty)
        profile.theme = .spectrum
        var item = DockEntry.widget(.github)
        item.options["login"] = "fixture"
        let grid = ContributionGrid(days:(0..<365).map { i in
            .init(date:String(i),level:i%11 < 4 ? 0:1+i%4,count:1+i%22)
        })
        hub.widgets.online.preview(grid,for:item)
        profile.items = [.app(DockStore.finderPath),.app(DockStore.apps[0]),item,.widget(.rings),.widget(.timer)]
        var other = DockProfile(.empty)
        other.theme = .railway
        store.options.profiles = [profile,other]
        store.options.selected = profile.id
        store.options.locations = ["other":DockPlacement(edge:.right,profile:other.id)]
        store.previewing = .coffee
        precondition(store.popupTheme(on:"main") == .coffee && store.popupTheme(on:"other") == .railway)
        store.previewing = nil
        precondition(store.popupTheme(on:"main") == .spectrum)
        for card in [NotchCard.input("Українська"),.media(.playPause),.media(.next),.media(.previous)] {
            let face = DockIndicator(card:card,options:options,still:true)
            precondition(PopupContent.make(card).percent == nil && face.slim && face.size.width < 230)
        }
        precondition(NotchCard.Kind.download.example.cardPage == .shelf)
        precondition(NotchCard.Kind.volume.example.cardPage == nil)
        // Sample an empty part of the actual GitHub tile, away from the chart.
        let tile = DockWidgetTile(hub:hub,entry:item,widget:.github,theme:.spectrum,
                                  size:CGSize(width:174,height:46),live:false)
        let renderer = ImageRenderer(content:tile.environment(\.colorScheme,.dark))
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
           !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            guard let cg = renderer.cgImage else { fatalError("GitHub tile render failed") }
            let bitmap = NSBitmapImageRep(cgImage:cg)
            let alpha = bitmap.colorAt(x:1,y:bitmap.pixelsHigh/2)?.alphaComponent ?? 1
            precondition(alpha < 0.05,"GitHub added an opaque background")
            precondition((0..<bitmap.pixelsWide).contains { x in
                (0..<bitmap.pixelsHigh).contains { y in (bitmap.colorAt(x:x,y:y)?.alphaComponent ?? 0) > 0.65 }
            },"Empty contribution graph")
        }
        let scenes:[(DockTheme,DockPopupStyle,NotchCard.Kind)] = [
            (.spectrum,.liquid,.display),(.spectrum,.floating,.input),(.spectrum,.spring,.media),
            (.railway,.liquid,.keyboard),(.stereo,.spring,.download),(.ghoul,.floating,.volume),
            (.pixelNight,.liquid,.agent),(.clear,.liquid,.question),
            (.aurora,.liquid,.display),(.frost,.liquid,.display),(.prism,.liquid,.display),
            (.mist,.liquid,.display),(.dew,.liquid,.display),(.filament,.floating,.volume)
        ]
        for style in DockPopupStyle.allCases {
            for edge in DockEdge.allCases {
                let box = CGRect(x:-410,y:75,width:260,height:70)
                let tray = CGRect(x:-560,y:8,width:440,height:68)
                let opening = DockOpening(style:style,edge:edge,source:tray,frame:box)
                let region = style == .liquid ? opening.outer:box
                precondition(opening.lensSource() == .panel(region))
                precondition(opening.lensSource(previewTray:tray) == .backdrop(.preview(region,above:tray)))
                let live = DockOpening(style:style,edge:edge,source:tray,frame:box,tray:tray)
                precondition(live.lensSource() == .panel(region,tray:tray))
                guard let lens = live.lensSource().resolve() else { fatalError("Missing live panel") }
                precondition(lens.file == nil && !lens.sample,"Wallpaper in \(style) popup")
            }
        }
        // Scan the tint separately from the thin outer rim and the wallpaper.
        // A thick clipped stroke used to leave a second edge 7.25 pt inside
        // the notification, including a straight line across its open base.
        for theme in [DockTheme.spectrum,.clear,.prism,.aurora,.frost,.dew] {
            let tint = DockCardTint(theme:theme,shape:RoundedRectangle(cornerRadius:17))
                .frame(width:260,height:36).environment(\.colorScheme,.dark)
            let renderer = ImageRenderer(content:tint)
            renderer.scale = 2
            guard let image = renderer.cgImage else { fatalError("Missing notification tint") }
            let rep = NSBitmapImageRep(cgImage:image)
            for x in [80,260,440] {
                var last = rep.colorAt(x:x,y:1)!.alphaComponent
                for y in 2..<(rep.pixelsHigh-1) {
                    let alpha = rep.colorAt(x:x,y:y)!.alphaComponent
                    precondition(abs(alpha-last) <= 0.015,"Inner glass rim in \(theme) at \(x),\(y)")
                    last = alpha
                }
            }
        }
        precondition(DockPanel().looksActive(),"Dock panels must preserve active glass appearance when non-key")
        for optical in [DockTheme.spectrum,.aurora,.clear,.prism,.frost] {
            for transparent in [true,false] {
                let finish = DockSurfaceCoating(theme:optical,transparent:transparent,source:nil,radius:24)
                    .frame(width:240,height:110).environment(\.colorScheme,.dark)
                guard let image = ImageRenderer(content:finish).cgImage else { fatalError("Coating failed") }
                let fill = NSBitmapImageRep(cgImage:image)
                let a = fill.colorAt(x:fill.pixelsWide/2,y:fill.pixelsHigh/2)!.alphaComponent
                precondition(transparent ? a < 0.95:a == 1)
            }
            let swatch = ZStack {
                Color(dock:0x08080b)
                DockCardFinish(theme:optical,corner:21).frame(width:240,height:130)
            }.frame(width:260,height:150).environment(\.colorScheme,.dark)
            if let cg = ImageRenderer(content:swatch).cgImage {
                let bmp = NSBitmapImageRep(cgImage:cg)
                for fraction in [0.25,0.5,0.75] {
                    let c = bmp.colorAt(x:Int(Double(bmp.pixelsWide)*fraction),y:bmp.pixelsHigh/2)!.usingColorSpace(.sRGB)!
                    precondition(abs(c.redComponent-c.greenComponent) < 0.04,"\(optical) introduced rainbow tint")
                }
            }
        }
        for (theme,style,kind) in scenes {
            store.options.active.theme = theme
            store.options.popover = style
            let sample = IndicatorSample(hub:hub,store:store,card:kind.example,options:options)
            precondition(sample.theme == theme)
            let stage = ZStack(alignment:.bottom) {
                DockHorizon()
                sample.padding(.bottom,15).padding(.horizontal,40)
            }
            let key = "hud-theme-"+theme.id+"-"+style.rawValue
            // Give the first scene time to compile the Metal pipeline on a cold launch.
            try render(stage,key,.init(width:660,height:245),settle:theme == .spectrum && style == .liquid ? 0.9:0.18)
            if theme == .spectrum && style == .liquid {
                try render(stage,key+"-light",.init(width:660,height:245),settle:0.2,dark:false)
                let partial = IndicatorSample(hub:hub,store:store,card:kind.example,options:options,progress:0.53)
                try render(partial.padding(.horizontal,40),key+"-opening",.init(width:660,height:245),settle:0.2)
            }
        }
        let peekSelection = WindowSelection([
            DesktopWindow(pid:NSRunningApplication.current.processIdentifier,number:42,
                          title:"Подключение… DeepSeek Harness",application:"Notchly",
                          frame:.init(x:0,y:0,width:900,height:600))
        ],preferences:WindowPreferences(["windows.motion":"instant"]),icons:[:])
        peekSelection.theme = .spectrum
        let peekTray = CGRect(x:24,y:8,width:612,height:56)
        let peekFrame = CGRect(x:153,y:63,width:354,height:152)
        let peekOpening = DockOpening(style:.liquid,edge:.bottom,source:CGRect(x:305,y:8,width:50,height:56),
                                      frame:peekFrame,tray:peekTray)
        let peekStage = ZStack(alignment:.topLeading) {
            Color(dock:0x08080b)
            DockJoinedGlass(join:DockJoin(peekOpening,DockRise(1))!,theme:.spectrum,card:false,preview:true)
                .frame(width:peekTray.width,height:peekTray.height)
                .position(x:peekTray.midX,y:245-peekTray.midY)
            WindowPeek(state:peekSelection,app:NSRunningApplication.current)
                .frame(width:peekFrame.width,height:peekFrame.height,alignment:.topLeading)
                .modifier(DockExtrusion(opening:peekOpening,theme:.spectrum,reduced:false,closing:false,progress:1,previewTray:peekTray))
                .environment(\.dockPopupTheme,.spectrum)
                .environment(\.colorScheme,.dark)
                .position(x:peekOpening.outer.midX,y:245-peekOpening.outer.midY)
        }.frame(width:660,height:245)
        try render(peekStage,"hud-theme-peek-T13",.init(width:660,height:245),settle:0.2)
        // The system's compositor is not captured by NSHostingView. Exercise
        // the live film and rim over a controlled, uniform backing image.
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
        defer { try? FileManager.default.removeItem(at:source) }
        let pixel = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:16,pixelsHigh:16,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
            bytesPerRow:0,bitsPerPixel:0)!
        for x in 0..<16 { for y in 0..<16 { pixel.setColor(.black,atX:x,y:y) } }
        try pixel.representation(using:.png,properties:[:])!.write(to:source)
        let background = DockBackdrop(file:source,desktop:CGRect(x:0,y:0,width:660,height:245),region:peekTray,scale:2)
        let anchor = DockTrayAnchor(tray:peekTray,edge:.bottom,start:0)
        for progress:CGFloat in [0,0.38,1] {
            let stage = ZStack(alignment:.topLeading) {
                Color(dock:0x141419)
                DockSurface(theme:.spectrum,glass:background,attachment:anchor)
                    .frame(width:peekTray.width,height:peekTray.height)
                    .position(x:peekTray.midX,y:245-peekTray.midY)
                Color.clear.frame(width:peekFrame.width,height:peekFrame.height)
                    .modifier(DockExtrusion(opening:peekOpening,theme:.spectrum,reduced:false,closing:false,progress:progress))
                    .position(x:peekOpening.outer.midX,y:245-peekOpening.outer.midY)
            }
            let name = "hud-theme-live-\(Int(progress*100))"
            let previous = count
            try render(stage,name,.init(width:660,height:245),settle:0.3)
            guard count > previous,progress == 1,!NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                  !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast else { continue }
            let bytes = try Data(contentsOf:output.appendingPathComponent(name+".png"))
            let image = NSBitmapImageRep(data:bytes)!
            let scale = CGFloat(image.pixelsHigh)/245
            let contact = Int(((245-peekTray.maxY)*scale).rounded())
            func rgb(_ y:Int) -> SIMD3<Double> {
                let p = image.colorAt(x:image.pixelsWide/2,y:y)!.usingColorSpace(.sRGB)!
                return SIMD3(Double(p.redComponent),Double(p.greenComponent),Double(p.blueComponent))
            }
            let base = rgb(Int((245-peekTray.midY)*scale))
            for row in contact-Int(8*scale)...contact+Int(8*scale) {
                let delta = rgb(row)-base
                precondition(max(delta.max(),-delta.min()) < 0.025,"Light seam at row \(row)")
            }
        }
        peekSelection.clear()
        print("✓ GitHub transparency, per-display themes and compact media and language cards")
    }

    static func indicatorChecks(_ hub:Hub,owner:DockController) throws {
        let store = hub.dock
        let original = store.options
        let lang = hub.language
        let saved = hub.options.popups
        defer {
            store.options = original
            hub.options.popups = saved
            hub.language = lang
        }
        hub.language = .ru
        var prefs = PanelOptions.Popups(volumeEdge:.bottom,brightnessEdge:.bottom,agentEdge:.bottom)
        prefs.style = .smooth
        hub.options.popups = prefs
        store.options.popover = .liquid
        store.options.active.theme = .spectrum
        hub.settingsPage = .popups
        try render(SettingsView(hub:hub,tray:hub.tray),"hud-settings",.init(width:1180,height:800),settle:0.23)
        let power = NotchCard.Kind.power.example
        for detailed in [false, true] {
            var settings = prefs
            settings.illustrations = detailed
            let dock = DockIndicator(card: power, options: settings, still: true, hamster: true)
            let notch = NotchCardView(card: power, still: true, options: settings, liveHamster: true)
            let size = detailed ? ChargeCard.size : NotchCard.compactSize
            precondition(power.size(settings) == size && dock.size == size)
            try render(VStack(spacing: 16) {
                notch.background(.black)
                dock.environment(\.dockPopupTheme, .stereo).background(.white)
            }, "hud-power-" + (detailed ? "full" : "compact"), CGSize(width: size.width, height: 2 * size.height + 16))
        }
        let active = AgentActivity(codex:.init(count:2,windows:[.init(minutes:300,share:0.24,resets:nil)]))
        let asking = AgentActivity(claude:.init(questions:[.example]))
        let done = AgentActivity(claude:.init(finished:true,windows:[.init(minutes:300,share:0.29,resets:nil)]))
        let samples:[(String,NotchCard.Kind,AgentActivity?)] = [
            ("sound",.volume,nil),("light",.display,nil),("active",.agent,active),("ask",.agent,asking),
            ("question",.question,nil),("finished",.agent,done)
        ]
        for (key,kind,activity) in samples {
            // Cover both directions for every card size, including the
            // transition from the tiny question badge to its wide preview.
            for step in 0...20 {
                let fraction:CGFloat = step > 14 ? CGFloat(20-step)/6:CGFloat(step)/14
                let s = IndicatorSample(hub:hub,store:store,card:kind.example,options:prefs,activity:activity,
                                        progress:fraction,closing:step > 14)
                let stage = ZStack(alignment:.bottom) {
                    DockHorizon()
                    s.padding(.bottom,14).padding(.horizontal,38)
                }
                try render(stage,"hud-"+key+"-"+String(format:"%02d",step),.init(width:710,height:270),settle:0.038)
            }
        }
        for (index,pop) in DockPopupStyle.allCases.enumerated() {
            store.options.popover = pop
            store.options.active.theme = [DockTheme.stereo,.glass,.meadow][index]
            prefs.bottomAlignment = PanelOptions.Popups.Alignment.allCases[index]
            prefs.narrowIndicators = index != 0
            prefs.style = PanelOptions.Popups.Style.allCases[index]
            let HUD = IndicatorSample(hub:hub,store:store,card:NotchCard.Kind.keyboard.example,options:prefs)
            try render(HUD.background(DockHorizon()),"hud-style-"+pop.rawValue,.init(width:537,height:161))
        }
        print("✓ Bottom HUD layout, activity, question, finish, all three placements and effects rendered with fixtures")
    }

    static func revealSamples(_ hub:Hub,owner:DockController) throws {
        let area = CGRect(x:0,y:0,width:920,height:510)
        var space = DockProfile(.empty)
        space.theme = .midnight
        let store = hub.dock
        var slots = [DockSlot]()
        let apps = ["/System/Library/CoreServices/Finder.app"]+Array(DockStore.apps.prefix(5))
        for path in apps {
            let item = DockEntry.app(path)
            space.add(item)
            slots.append(.init(id:item.id.uuidString,role:.item,name:item.label,glyph:"app",entry:item,
                               image:NSWorkspace.shared.icon(forFile:path)))
        }
        slots.append(.init(id:"gap",role:.separator,name:"",glyph:""))
        for widget in [DockWidget.track,.agenda,.dayTime,.timer,.stopwatch] {
            let item = DockEntry.widget(widget)
            space.add(item)
            slots.append(.init(id:item.id.uuidString,role:.item,name:widget.label,glyph:widget.symbol,entry:item))
        }
        let sampleIcon = slots.first!.image!
        let pixels = DockIconPixels.shared.image(sampleIcon,pixel:true)
        precondition(pixels.size.width == 20,"pixel conversion")
        precondition(pixels === DockIconPixels.shared.image(sampleIcon,pixel:true),"reuse pixel conversion")
        let tiny = DockIconPixels(capacity:2)
        let raster = pixels.cgImage(forProposedRect:nil,context:nil,hints:nil)!
        let second = NSImage(cgImage:raster,size:pixels.size)
        let third = NSImage(cgImage:raster,size:pixels.size)
        let hot = tiny.image(sampleIcon,pixel:true)
        let old = tiny.image(second,pixel:true)
        let same = tiny.image(sampleIcon,pixel:true)
        precondition(same === hot)
        _ = tiny.image(third,pixel:false)
        precondition(tiny.count == 2 && hot === tiny.image(sampleIcon,pixel:true))
        precondition(old !== tiny.image(second,pixel:true) && tiny.count == 2)
        print("✓ Bounded icon cache, reuse hot entries, evict the oldest")
        let outline = DockIconPixels.shared.image(sampleIcon,pixel:false)
        precondition(outline.size.width == 92 && outline.isTemplate)
        for (n,themes) in [Array(DockTheme.allCases.prefix(7)),Array(DockTheme.allCases.dropFirst(7).prefix(6)),DockTheme.allCases.filter(\.scenic)].enumerated() {
            let step:CGFloat = n == 2 ? 137:105
            let total = CGSize(width:area.width,height:step*CGFloat(themes.count)+22)
            var bars:[DockBarState] = []
            for theme in themes {
                var copy = space
                copy.theme = theme
                let a = CGRect(x:0,y:0,width:area.width,height:step)
                let spec = DockLayout(screen:"fixture",area:a,edge:.bottom,profile:copy,slots:slots,options:store.options)
                let model = DockBarState(spec,owner:owner)
                model.shown = true
                if [.coffee,.winter,.rain].contains(theme) { model.mascot = DockPet.automatic.resolved(for:theme) }
                bars.append(model)
                let height:CGFloat = 290
                let desktop = ZStack(alignment:.topLeading) {
                    DockHorizon()
                    DockBarView(state:model,store:store,hub:hub)
                        .position(x:spec.frame.midX,y:height-spec.frame.midY)
                }.frame(width:area.width,height:height)
                try render(desktop,"deck-"+theme.rawValue,.init(width:area.width,height:height),settle:0.18)
            }
            let sheet = VStack(spacing:0) {
                ForEach(Array(bars.enumerated()),id:\.offset) { _,bar in
                    DockBarView(state:bar,store:store,hub:hub)
                        .frame(width:area.width,height:step,alignment:.bottom)
                        .overlay(alignment:.topLeading) {
                            Text(bar.layout.profile.theme.label).font(.system(size:12,weight:.semibold))
                                .foregroundStyle(.white.opacity(0.76)).padding(.leading,58).padding(.top,7)
                        }
                }
            }.padding(.vertical,11)
                .background(LinearGradient(colors:[Color(dock:0x333453),Color(dock:0x1c1a29)],startPoint:.topLeading,endPoint:.bottomTrailing))
            try render(sheet,"palette-\(n)",total)
        }
        let layout = DockLayout(screen:"fixture",area:area.insetBy(dx:0,dy:14),edge:.bottom,profile:space,slots:slots,options:store.options)
        let bar = DockBarState(layout,owner:owner)
        bar.shown = true
        for widget in [DockWidget.track,.agenda,.dayTime,.timer,.stopwatch] {
            let i = layout.slots.firstIndex { $0.entry?.widget == widget }!
            let source = layout.geometry.anchor(i)
            let size = widget.popupSize
            let frame = DockGeometry.popover(size:size,from:source,edge:.bottom,area:area,gap:-1,tray:layout.geometry.box)
            let opening = DockOpening(style:.liquid,edge:.bottom,source:source,frame:frame,tray:layout.geometry.box)
            let content = DockWidgetPanel(hub:hub,store:store,entry:layout.slots[i].entry!,widget:widget,
                                          profile:space.id,configure:{},close:{})
            let steps = widget == .timer ? Array(0...20):[14]
            for step in steps {
                let fraction = step > 14 ? CGFloat(20-step)/6:CGFloat(step)/14
                let h = area.height
                let stage = ZStack(alignment:.topLeading) {
                    DockHorizon()
                    DockBarView(state:bar,store:store,hub:hub)
                        .position(x:layout.frame.midX,y:h-layout.frame.midY)
                    content.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                        .modifier(DockExtrusion(opening:opening,theme:space.theme,reduced:false,closing:step > 14,progress:fraction))
                        .position(x:opening.outer.midX,y:h-opening.outer.midY)
                }.frame(width:area.width,height:h)
                try render(stage,"lift-"+widget.rawValue+"-"+String(format:"%02d",step),area.size,settle:0.05)
            }
        }
    }

    static func verifyMotion(_ owner:DockController,_ layout:DockLayout) throws {
        let state = DockBarState(layout,owner:owner)
        state.shown = true;state.mascot = .hamster
        let host = NSView(frame:CGRect(x:0,y:0,width:246,height:54))
        let layer = HamsterTrack()
        layer.attach(to:host)
        state.friendTrack = layer
        let origin = layout.geometry.box.origin
        for step in 0..<88 {
            let time = Double(step)/12
            let sign:CGFloat = step < 44 ? 1:-1
            let x = 30+CGFloat(step < 44 ? step:87-step)*4
            let pose = HamsterSprite.Pose(time:time,walking:true,asleep:false,curious:false,gesture:nil,outfit:.init())
            let frame = layer.present(pose,at:x,time:time,sign:sign,side:36,interpolating:false)
            precondition(layer.center == x && layer.sign == sign && layer.time == time)
            state.friendFrame = frame;state.friendMirrored = sign < 0
            state.friendBox = CGRect(x:origin.x+x-18,y:origin.y+70,width:36,height:36)
            precondition(!state.touchesFriend(.init(x:state.friendBox.minX,y:state.friendBox.minY)))
            precondition(state.touchesFriend(.init(x:state.friendBox.midX,y:state.friendBox.midY)))
            if step == 28 || step == 73 {
                let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:492,pixelsHigh:108,bitsPerSample:8,
                            samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                let gc = NSGraphicsContext(bitmapImageRep:rep)!.cgContext
                gc.scaleBy(x:2,y:2)
                host.layer!.render(in:gc)
                precondition(rep.colorAt(x:Int(2*x),y:72)!.alphaComponent > 0.95)
                precondition(rep.colorAt(x:12,y:72)!.alphaComponent == 0)
            }
        }
        layer.detach(from:host)
        precondition(host.layer?.sublayers?.isEmpty != false)
        print("✓ Native hamster layer, 88 forward and mirrored frames, transparency and alpha hits")
    }

    static func runningAppChecks(_ hub:Hub,owner:DockController) throws {
        let store = hub.dock
        let saved = store.options
        defer { store.options = saved }
        precondition(!NSRunningApplication.current.dockCanQuit)
        store.options.setRunningIcon(false,key:"test.mail",name:"Mail")
        store.options.setRunningIcon(false,key:"test.message",name:"Messenger")
        let manager = DockRunningApps(store:store,catalog:hub.apps)
        precondition(manager.items.contains { $0.key == "test.mail" && $0.app == nil })
        try render(manager,"running-hidden",.init(width:490,height:480))
        store.options.setRunningIcon(true,key:"test.mail",name:"Mail")
        precondition(!manager.items.contains { $0.key == "test.mail" })
        store.reset(.dock)
        precondition(store.options.hiddenRunningApps.isEmpty)

        // Mix custom tiles with symbols. The last pin has no running mark.
        var profile = DockProfile(.empty)
        profile.theme = .spectrum
        profile.icons = .ghoul
        profile.synchronizeIcons = false
        let entries = [("Finder","face.smiling"),("Discord","app.fill"),("Telegram","app.fill"),
                       ("Notes fixture","note.text"),("Calendar fixture","calendar"),("Mail fixture","envelope.fill")]
        let slots = entries.map { name,glyph in
            DockSlot(id:name,role:.item,name:name,glyph:glyph,entry:.app("/Applications/"+name+".app"),
                     app:name == "Mail fixture" ? nil:NSRunningApplication.current)
        }
        let custom = slots.filter { GhoulArt.index(name:$0.name,path:$0.appPath,glyph:$0.glyph) != nil }
        precondition(custom.count == 3 && slots.filter { $0.app != nil }.count == 5)
        let layout = DockLayout(screen:"example",area:.init(x:0,y:0,width:980,height:720),edge:.bottom,
                                profile:profile,slots:slots,options:store.options)
        let state = DockBarState(layout,owner:owner)
        state.shown = true
        try render(DockBarView(state:state,store:store,hub:hub),"running-markers",layout.frame.size)
    }

    static func ghoulTileChecks(_ hub:Hub,owner:DockController) throws {
        precondition(GhoulArt.appKey(name:"Mail",path:nil,glyph:"doc.fill") == nil)
        precondition(GhoulArt.appKey(name:"Alias",path:"/Applications/TextEdit.app",glyph:"app.fill") == "textedit")
        precondition(GhoulMetal.render(key:"unknown",source:nil) == nil)

        // Mix atlas icons and new artwork, including a running app without a pin.
        let names = ["Finder","Google Chrome","Discord","Telegram","Warp","TextEdit","DeepSeek Harness",
                     "RSCode","Antigravity","Devin","ChatGPT","AdsPower Global","OrbStack"]
        for name in names where GhoulArt.index(name:name,path:nil,glyph:"app") == nil {
            precondition(GhoulMetal.render(key:name.lowercased(),source:nil) != nil,"No custom tile for \(name)")
        }
        let cache = GhoulTileCache(capacity:2)
        let sample = NSImage(cgImage:GhoulArt.tiles[6],size:NSSize(width:96,height:96))
        let replacement = NSImage(cgImage:GhoulArt.tiles[10],size:sample.size)
        let first = cache.tile("new app",source:sample)
        let second = cache.tile("new app",source:replacement)
        precondition(first !== second && first === cache.tile("new app",source:sample))
        let named = cache.tile("chatgpt",source:nil)
        precondition(cache.count == 2 && first === cache.tile("new app",source:sample))
        let deadline = Date().addingTimeInterval(3)
        while [first,second,named].contains(where:{ $0.image == nil }) && Date() < deadline { turn(0.01) }
        for tile in [first,second,named] {
            guard let image = tile.image else { fatalError("missing Ghoul icon") }
            let pixels = NSBitmapImageRep(cgImage:image)
            precondition(image.width == GhoulMetal.side && image.height == image.width)
            precondition(pixels.colorAt(x:0,y:0)!.alphaComponent == 0)
            precondition(pixels.colorAt(x:96,y:96)!.alphaComponent > 0.99)
            var silver = 0, crimson = 0
            for y in stride(from:0,to:image.height,by:4) {
                for x in stride(from:0,to:image.width,by:4) {
                    let color = pixels.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
                    if color.greenComponent > 0.45 { silver += 1 }
                    if color.redComponent > color.greenComponent+0.3 {
                        precondition(y < image.height*9/10,"Crimson overlaps the running indicator")
                        crimson += 1
                    }
                }
            }
            precondition(silver > 30 && crimson > 5)

        }

        let examples = HStack(spacing:10) {
            DockAppArt(name:"ChatGPT",image:nil,glyph:"app",style:.ghoul,side:64)
            DockAppArt(name:"ChatGPT",image:nil,glyph:"app",style:.ghoul,side:64,stamp:IconStamp(mark:.letter,text:"C"))
            DockAppArt(name:"New app",image:sample,glyph:"app",style:.ghoul,side:64)
            DockAppArt(name:"New app",image:replacement,glyph:"app",style:.ghoul,side:64)
            DockAppArt(name:"Missing",image:nil,glyph:"app.fill",style:.ghoul,side:64)
        }
        try render(examples,"zxc-replacement",.init(width:400,height:90),settle:0.3)

        var profile = DockProfile(.empty)
        profile.theme = .spectrum
        profile.icons = .ghoul
        profile.synchronizeIcons = false
        precondition(profile.style(for:profile.theme) == .ghoul)
        let slots = names.enumerated().map { i,name in
            DockSlot(id:name,role:i < 5 ? .item:.running,name:name,glyph:i < 5 ? "app.fill":"app",
                     entry:.app("/Applications/"+name+".app"),app:NSRunningApplication.current)
        }
        let layout = DockLayout(screen:"example",area:.init(x:0,y:0,width:1280,height:800),edge:.bottom,
                                profile:profile,slots:slots,options:hub.dock.options)
        let state = DockBarState(layout,owner:owner)
        state.shown = true
        try render(DockBarView(state:state,store:hub.dock,hub:hub),"zxc-apps",layout.frame.size,settle:0.5)
    }

    static func ghoulChecks(_ hub:Hub,owner:DockController) throws {
        precondition(GhoulArt.portraits.count == 2 && GhoulArt.tiles.count == 20)
        precondition(GhoulArt.index(name:"Alias",path:"/Applications/AyuGram.app",glyph:"app.fill") == 4)
        precondition(GhoulArt.index(name:"Music",path:nil,glyph:"doc.fill") == nil)
        precondition(GhoulArt.index(name:"Unknown",path:nil,glyph:"app") == nil)
        let apps = ["Finder","System Settings","Find My","Safari","Telegram","Visual Studio Code","Google Chrome",
                    "Calculator","Shortcuts","Music","App Store","Claude","Terminal","Spotify","Discord","iPhone Mirroring"]
        var profile = DockProfile(.empty)
        profile.theme = .ghoul
        for edge in DockEdge.allCases {
            let names = edge.vertical ? apps : ["Finder","Safari","Telegram","Discord","Spotify","Steam","Dota 2","Terminal"]
            var slots = names.map { DockSlot(id:$0,role:.item,name:$0,glyph:"app.fill") }
            slots.append(.init(id:"divider",role:.separator,name:"",glyph:""))
            if !edge.vertical { slots.append(.init(id:"folder",role:.item,name:"Downloads",glyph:"folder.fill")) }
            slots.append(.init(id:"trash",role:.trash,name:"Trash",glyph:"trash"))
            let area = CGRect(x:0,y:0,width:1050,height:edge == .left ? 865:1130)
            let layout = DockLayout(screen:"fixture",area:area,edge:edge,profile:profile,slots:slots,options:hub.dock.options)
            let state = DockBarState(layout,owner:owner)
            state.shown = true
            for i in layout.slots.indices {
                let p = layout.point(layout.geometry.center(i),lift:0)
                precondition(layout.contains(p) && layout.geometry.hit(layout.axis(p)) == i)
            }
            let view = DockBarView(state:state,store:hub.dock,hub:hub)
            try render(view,"zxc-"+edge.rawValue,layout.frame.size)
        }
    }

    static func bubbleChecks() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = base.appendingPathComponent("Notchly", isDirectory: true)
        let outputFolder = folder.appendingPathComponent("Exports", isDirectory: true)
        try fm.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let suite = "test.bubble." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite); try? fm.removeItem(at: base) }
        let routes = BubbleRoutes(defaults: prefs)
        let bubble = Bubble(folder: base.appendingPathComponent("Owned", isDirectory: true), defaults: prefs)
        let controller = BubbleController(bubble: bubble, routes: routes)
        let area = CGRect(x: -900, y: 20, width: 900, height: 680)
        let dock = CGRect(x: -700, y: 25, width: 500, height: 60)
        let island = CGRect(x: -540, y: 700, width: 180, height: 32)
        let low = BubbleController.rest(CGPoint(x: -451, y: 100), in: area, island: island, dock: dock)
        precondition(low.aboveDock && low.center.y > dock.maxY + BubbleController.side / 2)
        let high = BubbleController.rest(CGPoint(x: -460, y: 680), in: area, island: island, dock: dock)
        precondition(!high.aboveDock && high.center.y < island.minY - BubbleController.side / 2)
        let free = CGPoint(x: -200, y: 310)
        precondition(BubbleController.rest(free, in: area, island: island, dock: dock).center == free)
        controller.animated = { false }
        let tools = controller.tools
        let names = ["NotchlyMark", "NotchlyFiles", "NotchlyMusic"]
        let files = try names.map { name in
            let url = folder.appendingPathComponent(name + ".png", isDirectory: false)
            let resource = Bundle.main.url(forResource: name, withExtension: "png")!
            try fm.copyItem(at: resource, to: url)
            return url
        }
        // Hidden bubbles should not eagerly fetch Quick Look previews.
        let offscreen = folder.appendingPathComponent("offscreen.png")
        try fm.copyItem(at: files[0], to: offscreen)
        bubble.add([offscreen] + files + files)
        turn(0.10)
        precondition(bubble.pictures.isEmpty)
        bubble.shown = true
        turn(0.10)
        precondition(bubble.pictures[offscreen] == nil)
        bubble.remove([offscreen])
        precondition(bubble.files == files && bubble.selection == files && bubble.drops == 1)
        bubble.shown = true
        bubble.hovered = true
        bubble.theme = .prism
        func snapshot(_ name: String, _ size: CGSize = CGSize(width: 416, height: 436)) throws {
            bubble.frame = CGRect(origin: .zero, size: size)
            bubble.middle = CGPoint(x: size.width / 2, y: size.height / 2)
            try render(BubbleView(bubble: bubble, owner: controller), "bubble-" + name, size, settle: name == "apps" ? 1.8 : 0.28)
        }
        turn(0.48)
        try snapshot("hover", CGSize(width: 204, height: 204))
        bubble.listed = true
        bubble.marked = [files[2], files[0]]
        precondition(controller.selectedFiles() == [files[0], files[2]])
        try snapshot("files")
        controller.tool(.convert)
        precondition(tools.page == .convert)
        try snapshot("format")
        routes.pinFolder(outputFolder)
        controller.tool(.folders)
        try snapshot("folders")
        controller.tool(.apps)
        try snapshot("apps")
        // Local placeholders exercise the overflow menu without launching or
        // sending files to any application on the test machine.
        let clients = try (1...5).map { index -> URL in
            let name = "Test Client " + String(index)
            let app = base.appendingPathComponent(name + ".app", isDirectory: true)
            let executable = app.appendingPathComponent("Contents/MacOS/" + name)
            try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = ["CFBundleExecutable": name, "CFBundleIdentifier": "test.client.\(index)", "CFBundlePackageType": "APPL"]
            try PropertyListEncoder().encode(data).write(to: app.appendingPathComponent("Contents/Info.plist"))
            try Data().write(to: executable)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            precondition(routes.addTelegram(app))
            return app
        }
        try snapshot("clients")
        precondition(Set(clients).isSubset(of: routes.telegram))
        precondition(controller.selectedFiles() == [files[0], files[2]])
        clients.forEach(routes.removeTelegram)
        tools.route(controller.selectedFiles(), app: false, to: outputFolder)
        precondition(tools.busy && tools.page == nil)
        let limit = Date(timeIntervalSinceNow: 8)
        while tools.busy && limit > Date() { turn(0.03) }
        precondition(!tools.busy && !tools.failed && tools.results.count == 2)
        let copies = tools.results
        try snapshot("saved")
        bubble.shown = false
        controller.collectResults()
        precondition(bubble.selection == copies && bubble.files.count == 5)
        try fm.removeItem(at: copies[0])
        precondition(controller.selectedFiles().isEmpty)
        precondition(bubble.marked == [copies[1]])
        bubble.discard([copies[1]])
        precondition(bubble.selection == files && fm.fileExists(atPath: copies[1].path))
        bubble.remove([files[1],files[2]])
        bubble.shown = true
        try snapshot("single")

        // Name and ZIP editors stay in this panel. No real chats, clipboard,
        // app launches or save panels are needed to verify the handoff.
        let originalData = try Data(contentsOf: files[0])
        func waitForTools() {
            let end = Date(timeIntervalSinceNow: 10)
            while tools.busy && end > Date() { turn(0.03) }
            precondition(!tools.busy && !tools.failed, tools.message)
        }
        controller.tool(.rename)
        precondition(tools.editing && controller.panel.canBecomeKey)
        var draft = BubbleDraft(files: tools.editingFiles, names: bubble.names, zip: false)
        draft.text = "../escape"
        precondition(draft.validText == nil)
        func editInPanel(_ text: String, command: Selector) {
            let panel = controller.panel
            panel.setFrame(bubble.frame, display: true)
            panel.display()
            turn(0.12)
            guard let content = panel.contentView else { preconditionFailure("missing bubble content") }
            content.layoutSubtreeIfNeeded()
            var views = [content], index = 0
            while index < views.count { views += views[index].subviews; index += 1 }
            let fields = views.compactMap { $0 as? NSTextField }.filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }
            precondition(fields.count == 1, "Expected one inline name field")
            let field = fields[0]
            field.stringValue = text
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            turn(0.06)
            let handled = field.delegate?.control?(field, textView: NSTextView(), doCommandBy: command)
            precondition(handled == true)
            turn(0.05)
        }
        editInPanel("Notchly.png", command: #selector(NSResponder.insertNewline(_:)))
        precondition(tools.page == nil && !controller.panel.canBecomeKey)
        precondition(bubble.displayName(files[0]) == "Notchly.png")
        precondition(!fm.fileExists(atPath: folder.appendingPathComponent("Notchly.png").path))
        var delivery: [URL] = []
        tools.deliver(controller.selectedFiles()) { delivery = $0 }
        waitForTools()
        precondition(delivery.count == 1 && delivery[0].lastPathComponent == "Notchly.png")
        let delivered = try Data(contentsOf: delivery[0])
        precondition(delivered == originalData)
        bubble.shown = false
        bubble.add(Array(files.dropFirst()))
        bubble.shown = true
        controller.tool(.rename)
        try snapshot("rename")
        var batch = BubbleDraft(files: tools.editingFiles, names: bubble.names, zip: false)
        batch.text = "Notchly"
        precondition(Set(batch.edits.values).count == 3)
        editInPanel("Cancelled", command: #selector(NSResponder.cancelOperation(_:)))
        precondition(tools.page == nil && bubble.names == [files[0]: "Notchly.png"])
        controller.tool(.zip)
        try snapshot("zip")
        editInPanel("Notchly.zip", command: #selector(NSResponder.insertNewline(_:)))
        waitForTools()
        let result = bubble.files[0]
        precondition(result.lastPathComponent == "Notchly.zip" && bubble.workspace.owns(result))
        precondition(controller.selectedFiles() == [result] && fm.fileExists(atPath: result.path))
        precondition(prefs.stringArray(forKey: "panel.bubble.files") == files.map(\.path))
        try snapshot("archive")
        // A failed shelf copy must keep the temporary ZIP available for retry.
        controller.toShelf = { _, done in done([]) }
        controller.shelve()
        precondition(tools.failed && !tools.message.isEmpty && bubble.shown)
        precondition(controller.selectedFiles() == [result] && fm.fileExists(atPath: result.path))
        tools.dismiss()
        // The renamed file is staged asynchronously. Accept only its sibling.
        controller.toShelf = { _, done in done([files[1]]) }
        controller.shelve([files[0], files[1]])
        let shelfDeadline = Date(timeIntervalSinceNow: 8)
        while tools.busy && shelfDeadline > Date() { turn(0.03) }
        precondition(!tools.busy && tools.failed && !tools.message.isEmpty)
        precondition(controller.selectedFiles() == [files[0]] && !bubble.files.contains(files[1]))
        tools.dismiss()
        bubble.marked = [result]
        controller.closeList()
        precondition(controller.selectedFiles() == [result] && fm.fileExists(atPath: result.path))
        controller.clear()
        let cleared = Date(timeIntervalSinceNow: 3)
        while (fm.fileExists(atPath: result.path) || fm.fileExists(atPath: delivery[0].path)), Date() < cleared { turn(0.02) }
        precondition(!fm.fileExists(atPath: result.path) && !fm.fileExists(atPath: delivery[0].path))
        turn(0.34)
        let after = try Data(contentsOf: files[0])
        precondition(after == originalData && files.allSatisfy { fm.fileExists(atPath: $0.path) })
        print("PASS — inline name, actual delivery, batch cancellation, temporary ZIP, collapse, persistence and close")
    }

    static func proChecks(_ hub:Hub) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let folder = base.appendingPathComponent("Design",isDirectory:true)
        let suite = "test.pro." + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { prefs.removePersistentDomain(forName:suite); try? fm.removeItem(at:base) }
        let shelf = Shelf(defaults:prefs)
        let files = ["Project proposal.pdf","Монтаж видео.mov","Cover.jpg","Notes.txt","Demo.zip","Презентація.key",
                     "Screenshot long file name 12-31-2019.png","Invoice.png","Clip.mov","Ideas.pages"].map {
            folder.appendingPathComponent($0,isDirectory:false)
        }
        for url in files { try Data(repeating:0,count:1210).write(to:url) }
        let shelfSize = CGSize(width:466,height:ShelfPage.smartHeight)
        func page(_ smart:Bool) -> some View {
            ShelfPage(shelf:shelf,downloads:hub.downloads,keys:hub.keys,smart:smart,toggle:{})
        }
        try render(page(false),"pro-empty",.init(width:466,height:114))
        shelf.add(download:files[0])
        shelf.togglePins([files[0]])
        for file in files.dropFirst() { shelf.add(download:file) }
        precondition(shelf.items.count == 7 && shelf.visible.first == files[0])
        let restored = Shelf(defaults:prefs)
        precondition(restored.visible == shelf.visible && restored.isPinned(files[0]))
        shelf.add(Array(files.dropFirst().prefix(3)))
        try render(page(false),"pro-compact",.init(width:466,height:114))
        try render(page(true),"pro-files",shelfSize)
        try render(WidgetShelfPanel(shelf:shelf,airdrop:false,close:{}).padding(14),"pro-widget",.init(width:444,height:300))
        shelf.filter.group = .images
        shelf.filter.query = "png"
        precondition(shelf.selected.isEmpty)
        precondition(shelf.ordered(.pinned) == [files[0]] && shelf.ordered(.all).count == 10)
        shelf.select(files[7])
        shelf.select(files[6],modifiers:.shift)
        precondition(shelf.selected == Set([files[6],files[7]]))
        shelf.toggleAll()
        precondition(shelf.selected.isEmpty)
        shelf.toggleAll()
        precondition(shelf.selected == Set([files[6],files[7]]))
        try render(page(true),"pro-filter",shelfSize)
        shelf.removeSelected()
        precondition(shelf.items.count == 8 && files.allSatisfy { fm.fileExists(atPath:$0.path) })
        try render(page(true),"pro-none",shelfSize)
        shelf.clearFilter()
        shelf.removeReference(files[0])
        precondition(Shelf(defaults:prefs).pinned.isEmpty)
        let apps = ["Safari","Music","Notes","Preview","Calculator"]
        hub.monitor.preview((0..<40).map { n in
            var sample = SystemLoad()
            sample.processor = 0.38
            sample.usedMemory = 10_409_000_000
            sample.memory = 0.61
            sample.temperature = 57
            sample.topCPU = apps.enumerated().map { i,app in
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple." + app)
                return SystemLoad.App(name:app,processor:0.23 / Double(i+1),
                                      memory:UInt64(580_000_000*(i+1)),path:url?.path ?? "/System/Applications/\(app).app")
            }
            sample.topMemory = Array(sample.topCPU.reversed())
            sample.busiest = sample.topCPU.first
            sample.network = .init(download:4.2e6 + 2.5e6 * sin(Double(n)*0.6),upload:528000 + 145000 * sin(Double(n)*0.37))
            return sample
        })
        try render(MonitorPage(monitor:hub.monitor,tray:hub.tray,hub:hub),"pro-monitor-entry",.init(width:466,height:172))
        try render(MonitorProPage(monitor:hub.monitor,back:{}),"pro-monitor",.init(width:466,height:MonitorProPage.height))
        hub.monitor.suspended = true
        hub.open = true
        hub.go(.monitor)
        if !hub.monitorPro { hub.toggleMonitorPro() }
        precondition(hub.monitor.proVisible && hub.contentSize.height == MonitorProPage.height)
        hub.go(.shelf)
        if !hub.smartShelf { hub.toggleSmartShelf() }
        precondition(!hub.monitor.proVisible && hub.contentSize.height == ShelfPage.smartHeight)
        hub.toggleSmartShelf()
        precondition(hub.contentSize.height == SectionID.shelf.contentHeight)
        hub.open = false
        print("PASS Monitor Pro, shelf pin persistence, selection scope, original files and compact mode")
    }

    static func projectCardChecks() throws {
        let warp = AgentOrigin.Host(pid: 0, started: 0, name: "Warp", viaClaude: true)
        let desktop = AgentOrigin.Host(pid: 0, started: 0, name: "ChatGPT", viaClaude: false)
        let first = AgentLiveSession(id: 1, agent: .codex, thread: UUID(), updated: .now, state: .running,
                                     origin: .init(project: "notchly", client: .desktop, host: desktop))
        let second = AgentLiveSession(id: 2, agent: .codex, thread: UUID(), updated: .now, state: .running,
                                      origin: .init(project: "website", client: .terminal, host: warp))
        let activity = AgentActivity(codex: .init(count: 2), claude: .init(count: 1))
        precondition(activity.provider(left: true) == .codex && activity.provider(left: false) == .claude)
        precondition(AgentActivity(claude: .init(count: 1)).provider(left: true) == .claude)
        precondition(AgentActivity().provider(left: false) == nil)
        precondition(second.launchName == "Warp → Claude Code")
        precondition(first.isProject(for: .codex) && !first.isProject(for: .claude))
        var child = first
        child.parent = second.id
        precondition(!child.isProject(for: .codex))
        func action(_ sessions: [AgentLiveSession], hover: Bool = false, left: Bool = true,
                    options: PanelOptions.Agents = .init(), badges: AgentActivity? = nil) -> AgentNavigator.Action {
            AgentNavigator.action(badges ?? activity, left: left, hover: hover, options: options, sessions: sessions)
        }
        precondition(action([first, child]) == .open(first))
        precondition(action([first], hover: true) == .preview(.sessions(.codex, multiple: false)))
        precondition(action([first, second]) == .preview(.sessions(.codex, multiple: true)))
        precondition(action([first], left: false) == .page)
        precondition(action([first], options: .init(questions: .badge)) == .page)
        precondition(action([first], options: .init(showProjects: false)) == .page)
        let question = AgentQuestion(agent: .codex, session: first.thread!.uuidString, call: "test", index: 0, text: "Continue?")
        var asking = activity
        asking.codex.questions = [question]
        precondition(action([first], hover: true, badges: asking) == .preview(.question([question])))
        precondition(action([first], badges: asking) == .open(first))
        precondition(action([first, second], badges: asking) == .preview(.sessions(.codex, multiple: true)))
        precondition(action([first], hover: true, options: .init(questions: .badge), badges: asking) == .page)
        let one = NotchCard.sessions(.codex, multiple: false)
        let two = NotchCard.sessions(.codex, multiple: true)
        precondition(NotchCard.projectPreview(.codex, in: [child]) == nil)
        precondition(NotchCard.projectPreview(.codex, in: [first, child]) == one)
        precondition(NotchCard.projectPreview(.codex, in: [child, second, first]) == two)
        var options = PanelOptions.Popups()
        options.illustrations = false
        precondition(one.usesPanelSurface(options) && two.usesPanelSurface(options))
        precondition(!NotchCard.input("en").usesPanelSurface(options))
        let size = one.size(options), list = two.size(options)
        precondition(size.height <= 66 && size.width == list.width && list.height > size.height)
        precondition(DockIndicator(card: one, options: options, still: true).size == size)
        precondition(DockIndicator(card: two, options: options, still: true).size == list)
        let single = AgentProjectCard(rows: [first], multiple: false)
        try render(single, "agent-project-single", size)
        try render(AgentProjectCard(rows: [first, second], multiple: true), "agent-project-multiple", list)
        let long = AgentLiveSession(id: 3, agent: .claude, thread: nil, updated: .now, state: .permission,
                                    origin: .init(project: String(repeating: "Product Design ", count: 6),
                                                  client: .editor, host: nil))
        try render(AgentProjectCard(rows: [long], multiple: false), "agent-project-long", size)
        let twin = AgentLiveSession(id: 4, agent: .codex, thread: UUID(), updated: .now, state: .question,
                                    origin: first.origin)
        try render(AgentProjectCard(rows: [first, twin, second], multiple: true), "agent-project-scroll", list)
        var look = PanelOptions.Appearance()
        for glass in [true, false] {
            look.glass = glass
            try render(single.modifier(AgentAccessorySurface(appearance: look, overWindow: true, enabled: true))
                       .padding(8), glass ? "agent-project-glass" : "agent-project-black",
                       CGSize(width: size.width + 16, height: size.height + 16))
        }
        for theme in DockTheme.allCases {
            let sample = single
                .background { DockCardFinish(theme: theme, corner: theme.popupCorner) }
                .environment(\.dockPopupTheme, theme)
                .padding(8)
            try render(sample, "agent-project-theme-" + theme.id,
                       CGSize(width: size.width + 16, height: size.height + 16), dark: !theme.bright)
        }
    }

    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try projectCardChecks()
        if ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"] == "agent-project-" { return }
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        UserDefaults.standard.register(defaults:["interfaceLanguage":"en","kit.history":false])
        let hub = Hub(monitor:false,pasteboard:clipboard)
        hub.options.behavior.animations = false
        hub.liveActivity = AgentActivity(codex:.init(count:2,windows:[.init(minutes:300,share:0.3,resets:nil)]),
                                         claude:.init(questions:[.example]))
        hub.monitor.preview((0..<40).map { index in
            var load = SystemLoad()
            load.processor = 0.47+sin(Double(index)/3)*0.19
            load.memory = 0.65
            load.temperature = 58
            return load
        })
        if ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"] == "native-dock-" {
            // Render in the test app's private defaults. No controller starts,
            // so toggling this fixture cannot change the macOS Dock.
            let initial = hub.dock.options
            defer { hub.dock.options = initial;hub.dock.flush() }
            hub.language = .ru
            hub.dock.options.enabled = true
            hub.dock.options.setFlag("dock.system",true)
            hub.dock.options.setFlag("dock.nativeMinimize",true)
            for (key,status) in [("ready",NativeDockLayout.Status.matched(9,10)),("access",.access),("edge",.otherEdge)] {
                hub.dock.nativeStatus = status
                hub.settingsPage = .dock
                try render(SettingsView(hub:hub,tray:hub.tray),"native-dock-"+key,.init(width:860,height:710),settle:0.18)
            }
            hub.settingsPage = .dockMotion
            try render(SettingsView(hub:hub,tray:hub.tray),"native-dock-motion",.init(width:900,height:740),settle:0.18)
            return
        }
        if ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"] == "bubble-" { try bubbleChecks(); return }
        if ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"] == "pro-" { try proChecks(hub);return }
        if ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"] == "awake-" {
            try reportChecks(hub)
            hub.language = .ru
            hub.options.menuBar.symbol = AwakeMark.orbit.rawValue
            let themeKey = "notchly.awake.look"
            let oldTheme = UserDefaults.standard.string(forKey:themeKey)
            defer { UserDefaults.standard.set(oldTheme,forKey:themeKey) }
            let clock = AwakeController.shared
            for theme in AwakeLook.allCases {
                UserDefaults.standard.set(theme.rawValue,forKey:themeKey)
                clock.stopAll()
                clock.updateInputs([],onAC:true,percent:84)
                for tab in 0...2 {
                    if tab == 1 { clock.updateActive([.agent,.build,.download]);clock.select(.agent,enabled:true) }
                    let awake = AwakePanel(hub:hub,quick:hub.quick,more:{},close:{},overWindow:true,initialTab:tab)
                    try render(awake,"awake-\(theme.rawValue)-\(tab)",AwakePanel.size,dark:theme != .dark)
                    if theme == .glass && tab == 0 {
                        try render(awake,"awake-glass-light",AwakePanel.size,dark:false)
                    }
                }
                clock.stopAll()
                clock.start(minutes:30)
                try render(AwakePanel(hub:hub,quick:hub.quick,more:{},close:{}),"awake-\(theme.rawValue)-timer",
                           AwakePanel.size,dark:theme != .dark)
                let edit = QuickControlsBar(hub:hub,quick:hub.quick,desktop:DesktopWidgets.shared,
                                            sound:hub.sound,close:{},previewEditing:true)
                try render(edit.awakeSurface(theme, hub: hub),"awake-\(theme.rawValue)-edit",
                           .init(width:242,height:126),dark:theme != .dark)
                try render(edit.previewAudio,"awake-\(theme.rawValue)-audio",
                           .init(width:242,height:126),dark:theme != .dark)
            }
            clock.stopAll()
            // Linking the accessory must preserve the notch's own material and tab style.
            UserDefaults.standard.removeObject(forKey: themeKey)
            let originalAppearance = hub.options.appearance, originalTabs = hub.options.tabs
            for style in PanelOptions.Tabs.Style.allCases {
                hub.options.tabs.style = style
                hub.options.appearance.glass = style != .pearl
                hub.options.tabs.labels = style != .line
                let panel = AwakePanel(hub: hub, quick: hub.quick, more: {}, close: {}, overWindow: true)
                try render(panel, "awake-linked-\(style.rawValue)", AwakePanel.size, dark: false)
                precondition(UserDefaults.standard.string(forKey: themeKey) == nil)
            }
            hub.options.appearance = originalAppearance
            hub.options.tabs = originalTabs
            for language in [AppLanguage.en,.uk,.ru] {
                hub.language = language
                clock.updateInputs(Set(AwakeReason.allCases),onAC:true,percent:84)
                let panel = AwakePanel(hub:hub,quick:hub.quick,more:{},close:{},initialTab:1)
                try render(panel,"awake-\(language.rawValue)-full",AwakePanel.size)
                clock.updateInputs([],onAC:false,percent:13)
                precondition(clock.lowBattery)
                try render(panel,"awake-\(language.rawValue)-empty",AwakePanel.size)
                clock.updateInputs([],onAC:true,percent:84)
            }
            try render(DesktopWidgetSettings(profile:hub.dock.options.active).padding(15),
                       "awake-desktop",.init(width:605,height:118),dark:false)
            hub.quick.setFocus(minutes:25)
            precondition(!hub.quick.allows(NotchCard.Kind.download.example))
            precondition(hub.quick.allows(NotchCard.Kind.volume.example))
            precondition(hub.quick.allows(NotchCard.Kind.power.example))
            hub.quick.togglePresentation()
            precondition(DesktopWidgets.shared.presentationHidden && !hub.quick.allows(NotchCard.Kind.question.example))
            let connected = NotchCard.power(PowerState(level:54,isCharging:false))
            precondition(hub.quick.allows(connected) && !connected.isIndicator)
            hub.quick.setFocus(minutes:0)
            precondition(hub.quick.allows(connected) && !hub.quick.allows(NotchCard.Kind.download.example))
            hub.quick.setFocus(minutes:25)
            hub.quick.togglePresentation()
            precondition(!DesktopWidgets.shared.presentationHidden && hub.quick.quiet)
            hub.quick.setFocus(minutes:0)
            precondition(!hub.quick.quiet)
            clock.enabledRules = [.agent]
            clock.start(minutes:30)
            let previous = UserDefaults.standard.stringArray(forKey:"notchly.quick.pins")
            hub.quick.reset()
            precondition(!clock.active && clock.enabledRules.isEmpty && !clock.manualActive)
            precondition(hub.quick.pins == [.awake,.presentation,.sound,.focus])
            UserDefaults.standard.set(previous,forKey:"notchly.quick.pins")
            return
        }
        verifyCovers()
        let store = hub.dock
        store.options = DockOptions(applications:DockStore.apps)
        store.options.enabled = true
        store.options.active.theme = .spectrum
        store.options.setFlag("workspaceButton",false)
        store.options.setFlag("groupRunning",true)
        store.options.showAdd = false
        store.options.active.items.append(.widget(.agents))
        store.options.active.items.append(.widget(.rings))
        store.options.active.items.append(.widget(.clipboard))
        store.options.setFlag("windows.switcher",true)
        let owner = DockController(hub:hub)
        let views = ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"]
        if views == nil || views?.hasPrefix("hud-") == true { try themeChecks(hub) }
        if views == "hud-theme-" { return }
        if views == "capture-" { try studioChecks(hub);return }
        if views == "hud-" { try indicatorChecks(hub,owner:owner);return }
        try ghoulChecks(hub,owner:owner)
        try ghoulTileChecks(hub,owner:owner)
        if ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"] == "zxc-" { return }
        try runningAppChecks(hub,owner:owner)
        if ProcessInfo.processInfo.environment["NOTCHLY_VIEWS"] == "running-" { return }
        let profile = store.options.active
        _ = store.slots(profile,catalog:hub.apps)
        turn(0.16)
        let slots = store.slots(profile,catalog:hub.apps)
        let screen = CGRect(x:0,y:0,width:1320,height:920)
        for edge in DockEdge.allCases {
            let layout = DockLayout(screen:"test",area:screen,edge:edge,profile:profile,slots:slots,options:store.options)
            if edge == .bottom { try verifyMotion(owner,layout) }
            let bar = DockBarState(layout,owner:owner)
            precondition(layout.slots.count == layout.geometry.widths.count)
            let before = layout.geometry.anchor(1)
            precondition(layout.geometry.hit(layout.axis(.init(x:before.midX,y:before.midY))) == 1)
            bar.shown = true
            let view = DockBarView(state:bar,store:store,hub:hub)
            try render(view,"bar-"+edge.rawValue,layout.frame.size)
            for i in 0..<36 {
                let value = CGFloat(i)/36*layout.geometry.span
                let p = edge.vertical ? CGPoint(x:before.midX,y:layout.geometry.box.maxY-value):CGPoint(x:layout.geometry.box.minX+value,y:before.midY)
                bar.track(p)
                precondition(abs((bar.pointer ?? -1)-value) < 0.01)
            }
            bar.pointer = layout.geometry.center(3)
            try render(view,"hover-"+edge.rawValue,layout.frame.size)
            bar.track(.init(x:-300,y:-300))
            precondition(bar.pointer == nil && bar.panel.ignoresMouseEvents)
            // Thrown against the edge of the display, the pointer still means the icon beside it. Another display doesn't count.
            let box = layout.geometry.box,middle = layout.geometry.center(2)
            let (brink,beyond) = switch edge {
            case .bottom: (CGPoint(x:box.minX+middle,y:screen.minY),CGPoint(x:box.minX+middle,y:screen.minY-1))
            case .left: (CGPoint(x:screen.minX,y:box.maxY-middle),CGPoint(x:screen.minX-1,y:box.maxY-middle))
            case .right: (CGPoint(x:screen.maxX.nextDown,y:box.maxY-middle),CGPoint(x:screen.maxX+1,y:box.maxY-middle))
            }
            bar.track(beyond)
            precondition(bar.pointer == nil && bar.panel.ignoresMouseEvents)
            bar.track(brink)
            precondition(bar.pointer.flatMap(layout.geometry.hit) == 2 && !bar.panel.ignoresMouseEvents)
            bar.track(beyond)
            precondition(bar.pointer == nil && bar.panel.ignoresMouseEvents)
            // The wave holds up to five points above the raised icon.
            let top = layout.geometry.amplification*layout.geometry.unit-layout.geometry.pad
            func above(_ distance:CGFloat) -> CGPoint {
                switch edge {
                case .bottom: CGPoint(x:box.minX+middle,y:box.maxY+top+distance)
                case .left: CGPoint(x:box.maxX+top+distance,y:box.maxY-middle)
                case .right: CGPoint(x:box.minX-top-distance,y:box.maxY-middle)
                }
            }
            for (distance,held) in [(CGFloat(4.5),true),(5.5,false)] {
                bar.track(brink)
                bar.track(above(max(distance,distance-top)))
                precondition((bar.pointer != nil) == held,"\(edge) \(distance)")
                bar.track(.init(x:-300,y:-300))
            }
            if edge == .bottom {
                store.options.autoHide = true
                let menu = NSMenu()
                let child = NSMenu()
                let center = CGPoint(x:before.midX,y:before.midY)
                let exit = CGPoint(x:-500,y:-500)
                bar.track(center)
                bar.track(exit)
                bar.menu(ObjectIdentifier(menu),began:true,at:center)
                bar.menu(ObjectIdentifier(child),began:true,at:exit)
                bar.menu(ObjectIdentifier(menu),began:false,at:exit)
                turn(0.58)
                precondition(bar.shown && bar.interacting)
                bar.menu(ObjectIdentifier(child),began:false,at:exit)
                bar.track(exit)
                bar.keyboardApp = 357
                turn(0.58)
                precondition(bar.shown && bar.interacting)
                bar.keyboardApp = nil
                bar.track(exit)
                turn(0.58)
                precondition(!bar.shown && !bar.interacting)
                store.options.autoHide = false
                print("✓ Bar held across nested menus and keyboard use, then concealed once")
            }
            bar.hide(immediate:true)
        }
        for page in [SettingsPage.dock,.dockThemes,.dockWidgets,.windows,.shots] {
            hub.settingsPage = page
            try render(SettingsView(hub:hub,tray:hub.tray),"settings-"+String(describing:page),.init(width:960,height:740),settle:0.22)
            try render(SettingsView(hub:hub,tray:hub.tray),"compact-"+String(describing:page),.init(width:760,height:548),settle:0.15,dark:false)
        }
        let lang = hub.language
        hub.language = .ru
        for query in ["яркость","brightness","яскравість"] {
            let filtered = SettingsPage.matching(query)
            precondition(filtered.contains(.access) && filtered.contains(.popups))
        }
        precondition(SettingsPage.matching("Яркость снизу") == [.popups])
        precondition(SettingsPage.matching("  запись   видео ").contains(.shots))
        precondition(SettingsPage.matching(" ").count == SettingsPage.allCases.count)
        precondition(tr("Група","Group") == "Группа" && tr("Робочий простір","Workspace") == "Раздел")
        let reference:[SettingsPage] = [.dockThemes,.dockWidgets,.windows,.dockSpaces,.dockMotion,.dockWorkshop,.dockPets,.dock,.dockDisplays,.dockClock,.popups,.shots]
        for page in reference {
            hub.settingsPage = page
            let size = CGSize(width:1180,height:800)
            try render(SettingsView(hub:hub,tray:hub.tray),"reference-"+String(describing:page),size,settle:page == .dockThemes ? 0.7:0.16)
        }
        let suite = "notchly.custom."+UUID().uuidString
        let preferences = UserDefaults(suiteName:suite)!
        defer { preferences.removePersistentDomain(forName:suite) }
        let userStore = DockStore(defaults:preferences)
        userStore.options.enabled = true
        try iconChecks(hub,userStore)
        try reportChecks(hub)
        try browsingChecks(hub,userStore)
        try galleryTests(hub,userStore)
        try meterChecks(store)
        try mediaChecks(hub)
        try utilityChecks(hub,userStore,preferences)
        try weatherChecks(store)
        try calendarChecks()
        try terminalChecks(store)
        try clipboardChecks()
        try mixerChecks()
        try ledgerTests(hub)
        try userStore.local.registerInbox("preview-build")
        userStore.local.customize("preview-build",name:"Build",seconds:nil,width:2)
        let feed = userStore.local.find("preview-build")!
        userStore.add(feed.entry)
        precondition(userStore.options.active.items.last?.localID == feed.id)
        try render(DockGallery(hub:hub,store:userStore,tab:2).padding(24),"my-widgets",.init(width:864,height:642))
        userStore.local.unregister(feed.id)
        store.options.pet = .cat
        let care = userStore.care
        care.change { album in
            album.credit(.hamster,minutes:1400,at:.now)
            album.credit(.hamster,minutes:1020,at:.now)
            album.name(.hamster,"Nova")
            for item in [FriendItem.coat,.scarf,.apple,.comet] {
                if item == .comet { album.coins += 150 }
                precondition(album.buy(.hamster,item))
                album.wear(.hamster,item)
            }
        }
        precondition(DockCare(preferences).album == care.album)
        try render(DockPlayroom(kind:.hamster,care:care,move:false).padding(19),"playroom",.init(width:870,height:520))
        try render(DockPlayroom(kind:.hamster,care:care,move:false,shopping:true).padding(19),"playroom-shop",.init(width:870,height:795))
        let pets = [DockPet.cat,.dog,.hamster,.drone,.winter]
        let poses = VStack(spacing:15) {
            ForEach(pets,id:\.self) { pet in
                HStack(spacing:20) {
                    ForEach(0..<5,id:\.self) { step in
                        DockFriend(kind:pet,time:Double(step)*0.13,side:58,asleep:step == 4,curious:step == 3,step:step < 4)
                            .frame(width:122,height:86,alignment:.bottom)
                    }
                }
            }
        }
        try render(poses,"friends",CGSize(width:720,height:536))
        store.options.pet = .automatic
        hub.language = lang
        var nav = SettingsNavigation()
        nav.changed(.dock,.dockWidgets)
        nav.changed(.dockWidgets,.dockThemes)
        precondition(nav.step(.dockThemes,back:true) == .dockWidgets)
        nav.changed(.dockThemes,.dockWidgets)
        precondition(nav.forward == [.dockThemes])
        nav.changed(.dockWidgets,.windows)
        precondition(nav.forward.isEmpty && nav.back == [.dock,.dockWidgets])
        try render(ThemeSheet(), "themes",.init(width:960,height:983))
        hub.language = .ru
        for part in 0...3 {
            let list = Array(DockWidget.allCases.dropFirst(part*20).prefix(20))
            try render(SampleTiles(hub:hub,widgets:list),"gallery-\(part)",.init(width:948,height:783))
        }
        try windowChecks()
        hub.language = lang
        let names = ["Safari","Messages","Calendar","Music","System Settings","Safari","Messages"]
        let rows = names.enumerated().map { i,s in
            DesktopWindow(pid:Int32(i+20),number:UInt32(i+1),title:s,application:s,frame:screen)
        }
        let icons = Dictionary(uniqueKeysWithValues:names.indices.map { i in
            let path = DockStore.apps[i%DockStore.apps.count]
            return (Int32(i+20),NSWorkspace.shared.icon(forFile:path))
        })
        for mode in WindowPresentation.allCases {
            let selection = WindowSelection(rows,preferences:WindowPreferences(["windows.style":mode.rawValue,"windows.motion":"instant"]),icons:icons)
            selection.nav.select(2)
            if mode == .dock { selection.tip = 0.37 }
            try render(WindowSwitcherView(state:selection,origin:.bottom),"windows-"+mode.rawValue,mode.size,settle:0.15)
            if mode == .dock {
                let f = CGRect(x:120,y:63,width:mode.size.width,height:mode.size.height)
                let anchor = CGRect(x:250,y:0,width:50,height:63)
                let tray = CGRect(x:0,y:0,width:920,height:63)
                let link = DockOpening(style:.liquid,edge:.bottom,source:anchor,frame:f,tray:tray)
                selection.tip = nil
                selection.theme = .midnight
                selection.opening = link
                try render(WindowSwitcherView(state:selection,origin:link.origin),"joined-windows",link.outer.size)
            }
            selection.clear()
        }
        for edge in DockEdge.allCases {
            let box = CGRect(x:110,y:84,width:431,height:412)
            for style in DockPopupStyle.allCases {
                let opening = DockOpening(style:style,edge:edge,source:CGRect(x:167,y:18,width:50,height:63),frame:box)
                for j in -5...115 {
                    let p = CGFloat(j)/100
                    let sample = DockMotionSample(p,opening,reduce:false)
                    let quiet = DockMotionSample(p,opening,reduce:true)
                    precondition(sample.x > 0 && sample.y > 0 && sample.opacity <= 1 && sample.opacity >= 0)
                    precondition(quiet.x == 1 && quiet.y == 1 && quiet.dx == 0 && quiet.dy == 0)
                }
            }
        }
        for edge in DockEdge.allCases {
            let frame = CGRect(x:0,y:0,width:320,height:219)
            let anchor = CGRect(x:120,y:-63,width:80,height:63)
            let opening = DockOpening(style:.liquid,edge:edge,source:anchor,frame:frame)
            for progress in [0.0,0.05,0.2,0.45,0.72,1.0] {
                let mask = DockShoulder(opening:opening,sample:DockRise(progress),radius:26)
                let rect = CGRect(origin:.zero,size:opening.outer.size)
                let path = mask.path(in:rect)
                if progress == 0 { precondition(path.isEmpty) }
                else { precondition(rect.insetBy(dx:-1,dy:-1).contains(path.boundingRect)) }
            }
        }
        let grid = ContributionGrid(days:(0..<365).map { i in
            .init(date:String(i),level:i%11 < 4 ? 0:1+i%4,count:1+i%22)
        })
        try render(DockContributionSummary(grid:grid,size:.init(width:167,height:47)),"github-strip",.init(width:194,height:63))
        for theme in DockTheme.allCases {
            for edge in DockEdge.allCases {
                let size = edge.vertical ? CGSize(width:64,height:512):CGSize(width:512,height:64)
                let bounds = CGRect(origin:.zero,size:size)
                let path = DockContour(theme:theme,edge:edge,short:64,focus:0.5).path(in:bounds)
                precondition(path.contains(CGPoint(x:bounds.midX,y:bounds.midY)),"Empty theme \(theme)")
            }
        }
        for dark in [false,true] {
            let key = dark ? "dark":"light"
            try render(MaterialSheet(), "marks-"+key, .init(width:840,height:1180),settle:0.52,dark:dark)
        }
        try checkClocks()
        try checkEveryday(userStore,preferences)
        try render(DockTour(hub:hub,store:userStore,studio:hub.studio),"setup-surfaces",.init(width:444,height:408))
        try studioChecks(hub)
        try indicatorChecks(hub,owner:owner)
        hub.language = .ru
        try revealSamples(hub,owner:owner)
        hub.language = lang
        for w in [DockWidget.dial,.track,.timer,.focus,.stopwatch,.calendar,.note,.water,.web,.units,.emoji,.agents,.clipboard,.links,.shelf,.windows,.github,.cpu,.weather] {
            let item = DockEntry.widget(w)
            let content = DockWidgetPanel(hub:hub,store:store,entry:item,widget:w,profile:profile.id,configure:{},close:{})
            try render(content,"card-"+w.id,w.popupSize)
        }
        try render(DockWorkspaceMenu(store:store,profile:profile,screen:"test",close:{}),"spaces",.init(width:320,height:270))
        let active = WidgetServices()
        for _ in 0..<4 {
            active.update([.widget(.cpu),.widget(.battery)],hub:hub)
            precondition(hub.monitor.inDock && active.visible == [.cpu,.battery])
            active.update([],hub:hub)
            precondition(!hub.monitor.inDock && active.visible.isEmpty)
        }
        precondition(!active.terminal.running && active.voice.began == nil && active.online.loading.isEmpty)
        active.shutdown(hub)
        let view = LocalProcessTerminalView(frame: .init(x:0,y:0,width:560,height:220))
        let handler = DockTerminal()
        precondition(handler.clipboardRead(source:view) == nil)
        view.startProcess(executable:"/usr/bin/printf",args:["Notchly PTY OK\\n"],environment:["TERM=xterm-256color"])
        turn(0.44)
        let result = String(decoding:view.getTerminal().getBufferAsData(),as:UTF8.self)
        precondition(result.contains("Notchly PTY OK"))
        view.terminate()
        print("PASS",count,"offscreen windows, 80 tiles, \(DockTheme.allCases.count) themes, 6 switchers, source lifetime and local PTY")
    }
}

private struct ThemeSheet:View {
    var body:some View {
        VStack(spacing:10) {
            ForEach(0..<((DockTheme.allCases.count+2)/3),id:\.self) { n in
                HStack(spacing:12) {
                    ForEach(DockTheme.allCases.dropFirst(n*3).prefix(3)) { theme in
                        VStack(alignment:.leading,spacing:6) {
                            ZStack {
                                DockSurface(theme:theme,backdrop:false)
                                HStack(spacing:11) {
                                    DockCompanion(pet:DockPet.automatic.resolved(for:theme),symbol:"house",side:46,moving:false)
                                    ForEach(["envelope.fill","music.note","calendar","bolt.fill"],id:\.self) { icon in
                                        Image(systemName:icon).font(.system(size:21)).frame(width:37,height:37)
                                            .background(theme.foreground.opacity(0.11),in:RoundedRectangle(cornerRadius:10))
                                    }
                                }.foregroundStyle(theme.foreground)
                            }.frame(height:73)
                            Text(theme.label).font(.system(size:13,weight:.medium)).padding(.leading,7)
                        }.frame(maxWidth:.infinity)
                    }
                }
            }
        }.padding(20)
    }
}

private struct SampleTiles:View {
    let hub:Hub
    let widgets:[DockWidget]
    var body:some View {
        VStack(spacing:14) {
            ForEach(0..<5,id:\.self) { n in
                HStack(spacing:13) {
                    ForEach(0..<4,id:\.self) { i in
                        let w = widgets[n*4+i]
                        let theme = DockTheme.allCases[(n*4+i+1)%DockTheme.allCases.count]
                        let size = CGSize(width:min(w.span*54,191),height:54)
                        VStack(alignment:.leading,spacing:8) {
                            ZStack {
                                DockSurface(theme:theme,backdrop:false)
                                DockWidgetTile(hub:hub,entry:.widget(w),widget:w,theme:theme,size:size,live:false,sample:true)
                                    .frame(width:size.width,height:size.height).foregroundStyle(theme.foreground)
                            }.frame(height:78).padding(.top,29)
                            Text(w.label).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.79).padding(.leading,6)
                        }.frame(maxWidth:.infinity)
                    }
                }
            }
        }.padding(20)
    }
}

/// A deterministic vector background for the off-screen presentation. No
/// screenshot, window content, clipboard history or wallpaper is read.
private struct DockHorizon:View {
    var body:some View {
        LinearGradient(colors:[Color(dock:0x251e51),Color(dock:0x7d619a),Color(dock:0xe8968d),Color(dock:0x301c4d)],
                       startPoint:.top,endPoint:.bottom).overlay {
            Canvas { c,s in
                let down = CGPoint(x:s.width*0.18,y:s.height*0.47)
                let sun = CGRect(x:down.x-55,y:down.y-55,width:110,height:110)
                c.fill(Path(ellipseIn:sun),with:.linearGradient(.init(colors:[Color(dock:0xffedcd),Color(dock:0xffad75)]),
                    startPoint:CGPoint(x:sun.midX,y:sun.minY),endPoint:CGPoint(x:sun.midX,y:sun.maxY)))
                for i in 0..<117 {
                    let x = CGFloat((i*3067)%953),y = CGFloat((i*i*19)%174)
                    let size:CGFloat = i%9 == 0 ? 2:1
                    c.fill(Path(ellipseIn:CGRect(x:x,y:y,width:size,height:size)),with:.color(.white.opacity(0.48)))
                }
                let inks:[UInt32] = [0x774a72,0x553b6c,0x3d315c,0x231e46,0x131331]
                for (i,color) in inks.enumerated() {
                    let index = CGFloat(i)
                    var path = Path()
                    path.move(to:CGPoint(x:0,y:s.height))
                    for x in stride(from:0,through:Int(s.width)+3,by:3) {
                        let t = CGFloat(x)
                        let wave = 42*sin(t/156+index*0.65)+23*cos(t/67-index*0.94)+5*cos(t/16+index)
                        let rim = s.height*(0.52+index*0.074)+wave
                        path.addLine(to:CGPoint(x:t,y:rim))
                    }
                    path.addLine(to:CGPoint(x:s.width,y:s.height)); path.closeSubpath()
                    c.fill(path,with:.color(Color(dock:color)))
                }
            }
        }
    }
}

/// Contrasting surroundings make faint running indicators and disappearing
/// key outlines easier to catch. Each row uses the same production view.
private struct MaterialSheet:View {
    var body:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.fixed(261)),count:3),spacing:12) {
            ForEach(DockTheme.allCases) { theme in
                VStack(alignment:.leading,spacing:2) {
                    Text(theme.label).font(.system(size:11,weight:.semibold)).padding(.horizontal,6).padding(.bottom,46)
                    HStack(spacing:11) {
                        ForEach(0..<5,id:\.self) { i in
                            ZStack(alignment:.bottom) {
                                DockCellSurface(theme:theme,active:i == 0,hot:i == 2,side:36,animated:false)
                                    .frame(width:36,height:36).offset(y:-3)
                                Image(systemName:["moon.fill","cloud.rain.fill","headphones","app.badge","folder.fill"][i])
                                    .font(.system(size:20,weight:.semibold)).foregroundStyle(theme.foreground)
                                    .shadow(color:.black.opacity(0.35),radius:0.9).offset(y:-10)
                                DockRunningMark(marker:i == 1 ? .windows:.theme,theme:theme,color:theme.accent,
                                                windows:i == 1 ? 3:1,selected:i == 0,vertical:false)
                                    .offset(y:4)
                            }.frame(width:36,height:40)
                        }
                    }.frame(width:253,height:59)
                     .background { DockSurface(theme:theme,animate:false,glass:theme.optical ? .swatch:nil,focus:0.46) }
                }.frame(width:261,height:132)
            }
        }.padding(12)
    }
}
