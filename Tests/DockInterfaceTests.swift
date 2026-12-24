import AppKit
import SwiftUI
import SwiftTerm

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
        count += 1
        print("✓",key,Int(host.bounds.width),Int(host.bounds.height))
        win.contentView = nil
        win.close()
        turn(0.015)
    }
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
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
        let profile = store.options.active
        _ = store.slots(profile,catalog:hub.apps)
        turn(0.16)
        let slots = store.slots(profile,catalog:hub.apps)
        let screen = CGRect(x:0,y:0,width:1320,height:920)
        for edge in DockEdge.allCases {
            let layout = DockLayout(screen:"test",area:screen,edge:edge,profile:profile,slots:slots,options:store.options)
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
            bar.hide(immediate:true)
        }
        for page in [SettingsPage.dock,.dockThemes,.dockWidgets,.windows] {
            hub.settingsPage = page
            try render(SettingsView(hub:hub,tray:hub.tray),"settings-"+String(describing:page),.init(width:960,height:740),settle:0.22)
            try render(SettingsView(hub:hub,tray:hub.tray),"compact-"+String(describing:page),.init(width:760,height:548),settle:0.15,dark:false)
        }
        let lang = hub.language
        hub.language = .ru
        let reference:[SettingsPage] = [.dockThemes,.dockWidgets,.windows,.dockSpaces,.dockMotion,.dockWorkshop,.dockPets,.dock,.dockDisplays,.dockClock,.popups]
        for page in reference {
            hub.settingsPage = page
            let size = CGSize(width:1180,height:800)
            try render(SettingsView(hub:hub,tray:hub.tray),"reference-"+String(describing:page),size,settle:page == .dockThemes ? 0.7:0.16)
        }
        hub.language = lang
        var nav = SettingsNavigation()
        nav.changed(.dock,.dockWidgets)
        nav.changed(.dockWidgets,.dockThemes)
        precondition(nav.step(.dockThemes,back:true) == .dockWidgets)
        nav.changed(.dockThemes,.dockWidgets)
        precondition(nav.forward == [.dockThemes])
        nav.changed(.dockWidgets,.windows)
        precondition(nav.forward.isEmpty && nav.back == [.dock,.dockWidgets])
        try render(ThemeSheet(), "themes",.init(width:960,height:865))
        for part in 0...3 {
            let list = Array(DockWidget.allCases.dropFirst(part*20).prefix(20))
            try render(SampleTiles(hub:hub,widgets:list),"gallery-\(part)",.init(width:948,height:655))
        }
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
        for w in [DockWidget.dial,.timer,.note,.water,.web,.units,.emoji,.agents,.clipboard,.links,.shelf,.windows,.github,.cpu,.weather] {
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
        print("PASS",count,"offscreen windows, 80 tiles, 21 themes, 6 switchers, source lifetime and local PTY")
    }
}

private struct ThemeSheet:View {
    var body:some View {
        VStack(spacing:10) {
            ForEach(0..<7,id:\.self) { n in
                HStack(spacing:12) {
                    ForEach(0..<3,id:\.self) { i in
                        let theme = DockTheme.allCases[3*n+i]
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
                        let theme = DockTheme.allCases[(n*4+i+1)%21]
                        let size = CGSize(width:min(w.span*54,191),height:54)
                        VStack(alignment:.leading,spacing:8) {
                            ZStack {
                                DockSurface(theme:theme,backdrop:false)
                                DockWidgetTile(hub:hub,entry:.widget(w),widget:w,theme:theme,size:size,live:false,sample:true)
                                    .frame(width:size.width,height:size.height).foregroundStyle(theme.foreground)
                            }.frame(height:78)
                            Text(w.label).font(.callout.weight(.medium)).padding(.leading,6)
                        }.frame(maxWidth:.infinity)
                    }
                }
            }
        }.padding(20)
    }
}
