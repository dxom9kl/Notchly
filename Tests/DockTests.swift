import Foundation
import CoreGraphics

@main
struct DockTests {
    static func main() throws {
        precondition(DockWidget.allCases.count == 80 && DockGroup.allCases.count == 14)
        precondition(Set(DockWidget.allCases.map(\.group)) == Set(DockGroup.allCases))
        precondition(DockTheme.allCases.filter(\.scenic).count == 9 && DockTheme.allCases.count == 22)
        precondition(DockIcons.allCases.count == 12)
        let apps = ["/Applications/Example.app", "/Applications/Other.app"]
        var o = DockOptions(applications: apps)
        precondition(!o.enabled && o.shows(screen: "1", main: true, builtIn: false))
        o.enabled = true
        // A running icon stays hidden across upgrades, restarts and workspace switches.
        var rules = o
        let key = DockOptions.runningKey(identifier:"example.chat",path:apps[0])
        let moved = DockOptions.runningKey(identifier:"example.chat",path:"/Applications/Chat 2.app")
        let pathKey = DockOptions.runningKey(identifier:nil,path:apps[1])
        precondition(key == moved && pathKey == apps[1] && rules.showsRunningApp(key))
        rules.setRunningIcon(false,key:key,name:"Chat")
        rules.setRunningIcon(false,key:pathKey,name:"Other")
        rules.setRunningIcon(false,key:"com.apple.finder",name:"Finder")
        rules.setRunningIcon(false,key:"",name:"Unknown")
        precondition(rules.hiddenRunningApps.count == 2 && rules.showsRunningApp("com.apple.finder"))
        precondition(!rules.showsRunningApp(moved) && !rules.showsRunningApp(pathKey))
        precondition(rules.showRunning && rules.showsRunningApp("example.editor") && rules.active == o.active)
        rules.create(.empty,applications:[])
        let savedRules = try JSONEncoder().encode(rules)
        var restoredRules = DockOptions.decode(savedRules)!
        precondition(restoredRules == rules && !restoredRules.showsRunningApp(key))
        restoredRules.setRunningIcon(true,key:key,name:"Renamed")
        precondition(restoredRules.showsRunningApp(moved) && !restoredRules.showsRunningApp(pathKey))
        restoredRules.showRunning = false
        precondition(!restoredRules.showsRunningApp(key))
        restoredRules.showRunning = true
        precondition(restoredRules.showsRunningApp(key) && !restoredRules.showsRunningApp(pathKey))
        var previousFormat = try JSONSerialization.jsonObject(with:savedRules) as! [String:Any]
        for field in [nil, [false,true] as Any?] {
            previousFormat["hiddenRunningApps"] = field
            let bytes = try JSONSerialization.data(withJSONObject:previousFormat)
            let migrated = DockOptions.decode(bytes)!
            precondition(migrated.profiles == rules.profiles && migrated.hiddenRunningApps.isEmpty)
        }
        var saved = o
        saved.setFlag("dock.system",true)
        saved.setFlag("windows.switcher",true)
        let previous = saved
        saved.beginSession()
        let clean = saved
        saved.beginSession()
        precondition(clean == saved && saved.enabled)
        precondition(!saved.flag("dock.system") && saved.flag("windows.switcher") && saved.profiles == previous.profiles)
        saved.setFlag("dock.system",true)
        precondition(saved == previous)
        // Whoever wants it gets the system Dock hidden again, but only after a session that ended in order, and once for every end.
        saved.endSession()
        precondition(saved == previous)
        saved.setFlag("dock.system.keep",true)
        var crashed = saved
        crashed.beginSession()
        precondition(!crashed.flag("dock.system") && crashed.flag("dock.system.keep"))
        saved.endSession()
        saved.beginSession()
        precondition(saved.flag("dock.system") && !saved.flag("dock.system.resume"))
        saved.beginSession()
        precondition(!saved.flag("dock.system"))
        saved.endSession()
        precondition(!saved.flag("dock.system.resume"))
        var markers = o
        markers.marker = .windows
        markers.tint = "ef4325"
        precondition(markers.wantsWindowCount && markers.marker(in:markers.active) == .windows)
        markers.active.marker = .glow
        markers.active.markerTint = "54aa38"
        precondition(!markers.wantsWindowCount && markers.tint(in:markers.active) == "54aa38")
        let testedMarkers = try JSONEncoder().encode(markers)
        precondition(DockOptions.decode(testedMarkers) == markers)
        markers.active.marker = nil
        precondition(markers.wantsWindowCount && markers.tint(in:markers.active) == "ef4325")
        var custom = o
        let imported = DockEntry(kind:.widget,value:"user.build.1",options:["localName":"Build","localWidth":"2.5"])
        precondition(custom.active.add(imported) && imported.label == "Build" && imported.units == 2.5)
        let restored = try JSONEncoder().encode(custom)
        precondition(DockOptions.decode(restored)?.active.items.last?.localID == "build.1")
        precondition(!custom.active.add(DockEntry(kind:.widget,value:"user.../etc")))
        let importedSet = [DockEntry.app(apps[0]),.app(apps[1])]
        var fromSystem = DockOptions()
        fromSystem.importSystem(importedSet + importedSet)
        precondition(fromSystem.profiles.count == 2 && fromSystem.active.items.count == 2)
        let originalID = fromSystem.active.items[0].id
        fromSystem.active.name = "Local"
        let group = DockEntry(kind:.group,value:"",alias:"Tools",members:apps)
        var people = DockOptions()
        var primary = DockEntry.widget(.contact), friends = DockEntry.widget(.favorites)
        primary.members = ["/not-a-contact","person-2","person-3"]
        friends.members = ["person-1","person-2","person-2","person-3","","\u{0}"]
        var badGroup = group
        badGroup.members.append("person-1")
        people.active.items = [primary,friends,badGroup]
        let savedPeople = try JSONEncoder().encode(people)
        let readPeople = DockOptions.decode(savedPeople)!.active.items
        precondition(readPeople[0].members == ["person-2"])
        precondition(readPeople[1].members == ["person-1","person-2","person-3"])
        precondition(readPeople[2].members == apps)
        fromSystem.active.add(group)
        fromSystem.active.items[0].alias = "Editor"
        fromSystem.importSystem(importedSet.reversed().map { DockEntry.app($0.value) })
        precondition(fromSystem.profiles.count == 2 && fromSystem.active.name == "Local")
        precondition(fromSystem.active.items[1].id == originalID && fromSystem.active.items[1].alias == "Editor")
        precondition(fromSystem.active.items.last == group)
        precondition(DockTemplate.allCases.count == 8)
        var signatures = Set<[DockWidget]>()
        for template in DockTemplate.allCases where template != .empty {
            var set = DockOptions()
            set.create(template,applications:apps)
            let widgets = set.active.items.compactMap(\.widget)
            precondition(!widgets.isEmpty && signatures.insert(widgets).inserted)
            set.active.items = []
            set.create(template,applications:apps)
            precondition(set.active.items.compactMap(\.widget) == widgets)
        }
        let original = o.active
        precondition(!o.active.add(.app(apps[0])))
        let new = DockEntry.widget(.world)
        precondition(o.active.add(new))
        precondition(o.active.add(.widget(.world)))
        o.active.move(new.id, before: original.items.first!.id)
        precondition(o.active.items.first?.id == new.id)
        o.active.step(new.id, 1)
        precondition(o.active.items[1].id == new.id)
        o.active.move(new.id, before: UUID())
        precondition(o.active.items[1].id == new.id)
        precondition(DockEntry.from(URL(string:"javascript:example")!) == nil)
        precondition(DockEntry.from(URL(string:"https://example.org")!)?.kind == .link)
        precondition(DockEntry.from(URL(fileURLWithPath:"/tmp/Kit.app"))?.kind == .application)
        var cities = o.active
        cities.items = []
        var oslo = DockEntry.widget(.forecast)
        oslo.options["city"] = "Oslo"
        oslo.options["fahrenheit"] = "1"
        var kyiv = DockEntry.widget(.forecast)
        kyiv.alias = "Вдома"
        kyiv.options["city"] = "Київ"
        cities.add(oslo); cities.add(.widget(.dayTime)); cities.add(kyiv)
        let selected = DockGalleryTile.inDock(cities,query:"прогноз")
        precondition(selected.count == 2 && selected[1].title == kyiv.alias)
        precondition(Set(selected.map(\.id)).count == 2)
        precondition(selected[1].detail == "Київ · № 2")
        precondition(DockGalleryTile.inDock(cities,query:"Вдо Київ W53").first?.pinned == kyiv)
        precondition(DockGalleryTile.inDock(cities,query:"oslo weather").first?.pinned == oslo)
        let catalog = DockGalleryTile.available(cities,group:.weather,query:"W53")
        precondition(catalog.count == 1 && catalog[0].count == 2)
        precondition(DockGalleryTile.available(cities,group:nil,query:"  ").count == 80)
        cities.move(kyiv.id,before:oslo.id)
        precondition(DockGalleryTile.inDock(cities,query:"").first?.pinned == kyiv)
        cities.items.removeAll { $0.id == kyiv.id }
        precondition(cities.items.first == oslo && DockGalleryTile.inDock(cities,query:"weather").count == 1)
        let synonyms:[DockWidget:String] = [.focus:"помодоро",.network:"traffic сеть",.limits:"кодекс tokens",
            .miniPlayer:"spotify play",.memory:"ОЗУ",.contact:"контакты",.muteMic:"мікрофон",.lastCopy:"буфер",
            .forecast:"прогноз",.clipboard:"paste",.windows:"option tab",.github:"git внески"]
        for (w,q) in synonyms { precondition(w.matches(q),q) }
        precondition(DockWidget.art.matches("cover") && DockWidget.art.matches("Обкладинка"))
        o.create(.work)
        o.locations["A"] = .init(edge: .left, profile: original.id)
        o.displays = .custom
        precondition(o.shows(screen:"A",main:false,builtIn:false) && !o.shows(screen:"B",main:true,builtIn:true))
        precondition(o.profile(on: "A").id == original.id && o.profile(on: "B").id == o.selected)
        var displays = o
        let connected = [(key:"A",builtIn:true),(key:"B",builtIn:false),(key:"B",builtIn:false)]
        displays.displays = .all
        precondition(displays.targetDisplays(connected) == ["A","B"] && displays.targetDisplays([]).isEmpty)
        displays.displays = .external
        precondition(displays.targetDisplays(connected) == ["B"] && displays.targetDisplays([connected[0]]) == ["A"])
        displays.locations.removeAll()
        displays.useDisplays(.custom,connected:connected)
        precondition(displays.targetDisplays(connected) == ["B"])
        displays.locations["B"]?.enabled = false
        precondition(displays.targetDisplays(connected).isEmpty)
        displays.setFlag("newDisplay",true)
        precondition(displays.targetDisplays(connected+[("C",false)]) == ["C"])
        displays.locations["A"]?.profile = original.id
        displays.locations["A"]?.enabled = true
        displays.cycle(on:"A")
        precondition(displays.profile(on:"A").id == o.selected && displays.selected == o.selected)
        displays.cycle(by:-1,on:"C")
        precondition(displays.profile(on:"A").id == o.selected && displays.selected == original.id)
        displays.cycle(by:-1,on:"A")
        precondition(displays.profile(on:"A").id == original.id && displays.selected == original.id)
        o.duplicate()
        let copy = o.active
        o.cycle()
        precondition(o.selected == original.id)
        o.cycle(by: -1)
        precondition(o.active == copy)
        o.remove(original.id)
        precondition(o.locations["A"]?.profile == nil)
        o.remove(copy.id)
        o.remove(o.selected)
        precondition(o.profiles.count == 1)
        for w in DockWidget.allCases {
            o.active.items.append(.widget(w))
            precondition(w.span > 0 && !w.label.isEmpty && !w.symbol.isEmpty)
        }
        let data = try JSONEncoder().encode(o)
        precondition(DockOptions.decode(data) == o)
        var json = try JSONSerialization.jsonObject(with: data) as! [String:Any]
        json["edge"] = "unknown"
        json["size"] = -20
        json["length"] = 10
        json["magnification"] = "corrupt"
        let bad = try JSONSerialization.data(withJSONObject: json)
        let repaired = DockOptions.decode(bad)!
        precondition(repaired.edge == .bottom && repaired.size == DockOptions.sizes.lowerBound && repaired.length == 1 && repaired.active == o.active)
        precondition(DockOptions.decode(Data([0xfe,0xff])) == nil)
        var themed = DockProfile(.empty)
        precondition(themed.style(for:.meadow) == .pixel)
        themed.synchronizeIcons = false
        precondition(themed.style(for:.meadow) == .original)
        themed.theme = .ghoul
        themed.icons = .monochrome
        themed.iconPack = UUID()
        let prior = themed
        precondition(themed.matchesTheme && themed.style(for:.ghoul) == .ghoul)
        precondition(themed.style(for:.glass) == .monochrome)
        themed.matchesTheme = false
        precondition(themed.style(for:.ghoul) == .monochrome && themed.synchronizeIcons == false)
        let savedGhoul = try JSONEncoder().encode(themed)
        let decodedGhoul = try JSONDecoder().decode(DockProfile.self,from:savedGhoul)
        precondition(decodedGhoul == themed && decodedGhoul.iconPack == prior.iconPack)
        for edge in DockEdge.allCases {
            for n in [0,1,3,12,28,96] {
                for width in [520, 1024, 1512, 3840] {
                    let screen = CGRect(x:-width, y: -344, width:width, height:width*9/16)
                    let spans = o.active.items.prefix(n).map(\.units)
                    let g = DockGeometry(area:screen, edge:edge, size:62,length:0.92,zoom:0.58,spans:spans)
                    // One icon alone, and a wave in which nothing grows or moves aside.
                    for (way,grow,lift) in [(DockHover.single,1,1),(.wave,0,1)] {
                        let other = DockGeometry(area:screen, edge:edge, size:62,length:0.92,zoom:0.58,hover:way,spans:spans)
                        guard other.count > 2 else { continue }
                        let tiles = other.tiles(pointer:other.center(1))
                        precondition(tiles.filter { $0.scale > 1.001 }.count == grow && tiles[1].lift > 1 && (way == .wave || tiles.filter { $0.lift > 0.001 }.count == lift))
                        precondition(way == .single || tiles.indices.allSatisfy { tiles[$0].center == other.center($0) })
                        precondition(other.tiles(pointer:nil).allSatisfy { $0.scale == 1 && $0.lift == 0 })
                    }
                    precondition(screen.contains(g.box) && g.count+g.missing == spans.count && !g.widths.isEmpty)
                    let first = edge.vertical ? CGPoint(x:g.box.midX,y:g.box.maxY) : CGPoint(x:g.box.minX,y:g.box.midY)
                    let last = edge.vertical ? CGPoint(x:g.box.midX,y:g.box.minY) : CGPoint(x:g.box.maxX,y:g.box.midY)
                    precondition(g.contains(first) && !g.contains(last))
                    // With magnification a divider gets the room without growing itself.
                    func half(_ i:Int,of tiles:[DockGeometry.Tile]) -> CGFloat {
                        g.hover == .magnify && g.widths[i] < g.unit*0.55 ? tiles[i].room/2:g.widths[i]*tiles[i].scale/2+g.gap/2
                    }
                    // Whoever points at a grown icon also hits it, from one end to the other, and the ground covers the whole row.
                    let steps = 160, room = g.overhang
                    for step in 0...steps {
                        let place = g.span*CGFloat(step)/CGFloat(steps), tiles = g.tiles(pointer:place), ground = g.extent(tiles)
                        if let i = g.hit(place) {
                            precondition(abs(place-tiles[i].center) <= half(i,of:tiles)+0.01)
                        }
                        precondition(ground.start <= 0.01 && ground.start+ground.length >= g.span-0.01)
                        precondition(ground.start >= -room && ground.start+ground.length <= g.span+room)
                        // On the way the same icon stays below the pointer.
                        let middle = g.tiles(g.pulls(pointer:place).map { $0/2 },around:place), none = g.tiles(g.widths.map { _ in 0 },around:place)
                        precondition(none.indices.allSatisfy { abs(none[$0].center-g.center($0)) < 0.01 && none[$0].scale == 1 && none[$0].lift == 0 })
                        precondition(middle.indices.allSatisfy { middle[$0].scale <= tiles[$0].scale+0.0001 && middle[$0].lift <= tiles[$0].lift+0.0001 })
                        if let i = g.hit(place) { precondition(abs(place-middle[i].center) <= half(i,of:middle)+0.01) }
                    }
                    for i in g.widths.indices {
                        precondition(g.hit(g.center(i)) == i)
                        let tiles = g.tiles(pointer:g.center(i))
                        for j in tiles.indices.dropFirst() {
                            let before = tiles[j-1], after = tiles[j]
                            precondition(before.center+g.widths[j-1]*before.scale/2 <= after.center-g.widths[j]*after.scale/2+0.01)
                        }
                        let joined = DockGeometry.popover(size:.init(width:240,height:180),from:g.anchor(i),edge:edge,area:screen,gap:-1,tray:g.box)
                        precondition(screen.contains(joined))
                        if g.span > 320 {
                            if edge.vertical {
                                precondition(joined.maxY < g.box.maxY && joined.minY > g.box.minY)
                            } else {
                                precondition(joined.maxX < g.box.maxX && joined.minX > g.box.minX)
                            }
                        }
                        let panel = DockGeometry.popover(size:.init(width:420,height:330), from:g.anchor(i),edge:edge,area:screen)
                        precondition(screen.contains(panel))
                    }
                }
            }
        }
        // The sliders of the settings. A bigger size never makes icons smaller, sends them into the menu or shortens the Dock,
        // a longer Dock never has less in it, and every place up to the largest size is a size that people really get.
        let desk = CGRect(x:0,y:0,width:1470,height:923)
        let mixed:[CGFloat] = Array(repeating:1,count:11)+[0.24,3.2,3.55,1,1,0.24,1]
        for edge in DockEdge.allCases {
            let side = edge.vertical ? desk.height:desk.width
            for spans in [mixed,mixed+mixed+mixed,Array(repeating:1,count:4),[]] {
                for (hover,zoom) in [(DockHover.magnify,0.0),(.magnify,0.12),(.magnify,0.76),(.magnify,1),(.single,0.5),(.wave,0.9)] {
                    var shorter:[DockGeometry] = []
                    for percent in stride(from:35,through:100,by:5) {
                        let length = CGFloat(percent)/100
                        let rows = Array(stride(from:DockOptions.sizes.lowerBound,through:DockOptions.sizes.upperBound,by:1)).map {
                            DockGeometry(area:desk,edge:edge,size:$0,length:length,zoom:zoom,hover:hover,spans:spans)
                        }
                        for (i,row) in rows.enumerated() {
                            precondition(row.unit == min(CGFloat(i)+DockOptions.sizes.lowerBound,row.largest) && row.largest == rows[0].largest)
                            precondition(row.span <= side*length-12 && row.count+row.missing == spans.count && desk.contains(row.box))
                            precondition(row.missing == 0 || row.unit == DockOptions.sizes.lowerBound,"icons shrink before they leave the row")
                            precondition(row.share <= length+0.001)
                            if i > 0 { precondition(row.count == rows[i-1].count && row.span >= rows[i-1].span) }
                            if !shorter.isEmpty { precondition(row.unit >= shorter[i].unit && row.count >= shorter[i].count) }
                        }
                        // Icons that grow stay on the display, wherever the pointer is.
                        for row in [rows[0],rows[20],rows[rows.count-1]] where row.missing == 0 {
                            let start = edge.vertical ? desk.maxY-row.box.maxY:row.box.minX
                            for step in 0...24 {
                                let ground = row.extent(row.tiles(pointer:row.span*CGFloat(step)/24))
                                precondition(start+ground.start >= -0.5 && start+ground.start+ground.length <= side+0.5,"\(edge) \(hover) \(zoom) \(row.unit)")
                            }
                        }
                        shorter = rows
                    }
                }
            }
        }
        // The movement was measured at the Dock of macOS: the wave is at the pointer from the first moment,
        // rises within an eighth of a second along half a cosine, and goes the same way where the pointer has left.
        func row(_ hover:DockHover,_ count:Int = 9,zoom:CGFloat = 0.75) -> DockGeometry {
            DockGeometry(area:CGRect(x:0,y:0,width:1470,height:923),edge:.bottom,size:48,length:0.92,zoom:zoom,hover:hover,spans:Array(repeating:1,count:count))
        }
        func near(_ a:[CGFloat],_ b:[CGFloat],_ gap:CGFloat = 0.001) -> Bool { a.count == b.count && zip(a,b).allSatisfy { abs($0-$1) < gap } }
        func share(_ seconds:Double) -> CGFloat { (1-cos(.pi*min(1,max(0,seconds/0.125))))/2 }
        // What the Dock of macOS does with icons of 50 points that grow to 88: how wide its places are, this far from the pointer.
        let measured = DockGeometry(area:CGRect(x:0,y:0,width:1470,height:923),edge:.bottom,size:50,length:0.92,zoom:0.76,hover:.magnify,spans:Array(repeating:1,count:15))
        let around = measured.tiles(pointer:measured.center(7))
        precondition(measured.unit == 50 && near((7...11).map { around[$0].room },[92,86.89,72.88,56.44,54],0.15),"\(around.map(\.room))")
        precondition(abs(around[7].scale*50-88) < 0.001 && abs(measured.extent(around).start+73.41) < 0.01)
        let wave = row(.magnify),swell = DockSwell(),flat = [CGFloat](repeating:0,count:9)
        precondition(swell.look(at:wave,pointer:nil,keyboard:nil,now:0,softly:true) == flat && swell.resting && swell.place == nil)
        swell.wake(at:100)
        for frame in 0...7 {
            // The pointer goes on moving while the icons rise.
            let time = Double(frame)/60,pointer = 120+CGFloat(frame)*9
            let sizes = swell.look(at:wave,pointer:pointer,keyboard:nil,now:100+time,softly:true)
            precondition(near(sizes,wave.pulls(pointer:pointer).map { $0*share(time) }) && swell.place == pointer && !swell.resting,"\(frame)")
        }
        var time = 100+8/60.0
        for pointer in stride(from:CGFloat(20),to:wave.span,by:37) {
            time += 1/60.0
            precondition(swell.look(at:wave,pointer:pointer,keyboard:nil,now:time,softly:true) == wave.pulls(pointer:pointer) && swell.resting)
        }
        let end = swell.place!
        swell.wake(at:200)
        for frame in 1...7 {
            let sizes = swell.look(at:wave,pointer:nil,keyboard:nil,now:200+Double(frame)/60,softly:true)
            precondition(near(sizes,wave.pulls(pointer:end).map { $0*(1-share(Double(frame)/60)) }) && swell.place == end)
        }
        precondition(swell.look(at:wave,pointer:nil,keyboard:nil,now:200+8/60.0,softly:true) == flat && swell.resting)
        // Turning around halfway is no jump, and neither is a hiccup or a date from before the pause.
        swell.wake(at:300)
        precondition(swell.look(at:wave,pointer:200,keyboard:nil,now:250,softly:true) == flat && !swell.resting)
        let half = swell.look(at:wave,pointer:200,keyboard:nil,now:300+1/30.0,softly:true)
        precondition(near(half,wave.pulls(pointer:200).map { $0*share(1/30.0) }))
        let late = swell.look(at:wave,pointer:200,keyboard:nil,now:309,softly:true)
        precondition(near(late,wave.pulls(pointer:200).map { $0*share(2/30.0) }))
        precondition(near(swell.look(at:wave,pointer:nil,keyboard:nil,now:309+1/60.0,softly:true),wave.pulls(pointer:200).map { $0*share(2/30.0-1/60.0) }))
        // Another app in the row doesn't let the icons fall and rise anew.
        for frame in 1...8 { _ = swell.look(at:wave,pointer:200,keyboard:nil,now:310+Double(frame)/60,softly:true) }
        precondition(swell.look(at:row(.magnify,10),pointer:200,keyboard:nil,now:311,softly:true) == row(.magnify,10).pulls(pointer:200))
        // The keyboard sends the wave from one icon to the next.
        let first = row(.magnify,10).center(2),second = row(.magnify,10).center(6)
        var places:[CGFloat] = []
        for frame in 0...20 {
            _ = swell.look(at:row(.magnify,10),pointer:nil,keyboard:frame < 10 ? first:second,now:312+Double(frame)/60,softly:true)
            places.append(swell.place!)
        }
        precondition(places[9] == first && places[20] == second && zip(places[9...],places[10...]).allSatisfy { $1 >= $0 && $1-$0 < (second-first)*0.27 },"\(places)")
        // One icon alone: the next one rises while the last one goes.
        let alone = row(.single),lift = DockSwell()
        lift.wake(at:0)
        for frame in 0...9 { _ = lift.look(at:alone,pointer:alone.center(3),keyboard:nil,now:Double(frame)/60,softly:true) }
        lift.wake(at:1)
        let passing = lift.look(at:alone,pointer:alone.center(4),keyboard:nil,now:1+1/30.0,softly:true)
        precondition(abs(passing[3]-36*(1-share(1/30.0))) < 0.001 && abs(passing[4]-36*share(1/30.0)) < 0.001 && passing.filter { $0 > 0 }.count == 2,"\(passing)")
        for hover in DockHover.allCases {
            for zoom in [CGFloat(0),0.75] {
                let g = row(hover,zoom:zoom),still = DockSwell()
                _ = still.look(at:g,pointer:nil,keyboard:nil,now:0,softly:false)
                precondition(still.look(at:g,pointer:g.center(4),keyboard:nil,now:1,softly:false) == g.pulls(pointer:g.center(4)) && still.resting)
                precondition(still.look(at:g,pointer:nil,keyboard:nil,now:1,softly:false) == flat && still.resting)
            }
        }
        // The place of the hidden Dock of macOS belongs to the one that replaces it, also while macOS still keeps it free.
        let display = CGRect(x:0,y:0,width:1470,height:956)
        for free in [CGRect(x:0,y:76,width:1470,height:847),CGRect(x:0,y:0,width:1470,height:923),CGRect(x:80,y:0,width:1390,height:923)] {
            precondition(DockGeometry.area(display:display,free:free,replacing:true) == CGRect(x:0,y:0,width:1470,height:923))
            precondition(DockGeometry.area(display:display,free:free,replacing:false) == free)
        }
        print("PASS — 80 widget IDs, themes, profile editing, resilient migration, overflow, magnification and screen placement")
    }
}
