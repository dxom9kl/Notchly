import Foundation
import CoreGraphics

@main
struct DockTests {
    static func main() throws {
        precondition(DockWidget.allCases.count == 80 && DockGroup.allCases.count == 14)
        precondition(Set(DockWidget.allCases.map(\.group)) == Set(DockGroup.allCases))
        precondition(DockTheme.allCases.filter(\.scenic).count == 8 && DockTheme.allCases.count == 21)
        precondition(DockIcons.allCases.count == 11)
        let apps = ["/Applications/Example.app", "/Applications/Other.app"]
        var o = DockOptions(applications: apps)
        precondition(!o.enabled && o.shows(screen: "1", main: true, builtIn: false))
        o.enabled = true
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
        precondition(repaired.edge == .bottom && repaired.size == 36 && repaired.length == 1 && repaired.active == o.active)
        precondition(DockOptions.decode(Data([0xfe,0xff])) == nil)
        var themed = DockProfile(.empty)
        precondition(themed.style(for:.meadow) == .pixel)
        themed.synchronizeIcons = false
        precondition(themed.style(for:.meadow) == .original)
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
                    // With magnification the gap grows with its icon, and a divider gets the room without growing itself.
                    func half(_ i:Int,of tiles:[DockGeometry.Tile]) -> CGFloat {
                        guard g.hover == .magnify && g.amplification > 0 else { return g.widths[i]*tiles[i].scale/2+g.gap/2 }
                        return g.widths[i] < g.unit*0.55 ? (g.widths[i]+g.gap)*(1+g.amplification)/2:(g.widths[i]+g.gap)*tiles[i].scale/2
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
        // Icons grow softly: no step is a jump, nothing swings over, and in the end everything rests exactly where it should.
        let swell = DockSwell(), goal:[CGFloat] = [0,12,24,12,0]
        precondition(swell.follow(goal.map { _ in 0 },touched:false,at:0,softly:true) == [0,0,0,0,0] && swell.resting)
        var sizes = swell.follow(goal,touched:true,at:1,softly:true),frames = 0
        precondition(sizes == [0,0,0,0,0] && !swell.resting)
        while !swell.resting && frames < 120 {
            frames += 1
            let next = swell.follow(goal,touched:true,at:1+Double(frames)/60,softly:true)
            precondition(zip(sizes,next).allSatisfy { $1 >= $0-0.001 && $1-$0 < 3.2 } && zip(next,goal).allSatisfy { $0 <= $1+0.001 })
            sizes = next
        }
        precondition(sizes == goal && (12...45).contains(frames))
        // Like in macOS: the icons rise once without a jump, and from then on they are where the pointer is.
        let close = DockSwell()
        _ = close.follow([0,0],touched:false,at:0,softly:true,closely:true)
        var step = close.follow([36,18],touched:true,at:50,softly:true,closely:true),time = 50.0,largest:CGFloat = 0
        while !close.resting && time < 51 {
            time += 1.0/60
            let next = close.follow([36,18],touched:true,at:time,softly:true,closely:true)
            largest = max(largest,next[0]-step[0]);step = next
        }
        precondition(step == [36,18] && largest < 3.5 && (50.25...50.6).contains(time),"\(largest) \(time)")
        for place in 0..<20 {
            let goal = [36-CGFloat(place),18+CGFloat(place)]
            precondition(close.follow(goal,touched:true,at:time+Double(place)/60,softly:true,closely:true) == goal)
        }
        let left = close.follow([0,0],touched:false,at:60,softly:true,closely:true)
        precondition(left == [17,37] && !close.resting,"Leaving is soft again")
        precondition(swell.follow([1,2],touched:true,at:9,softly:true) == [1,2] && swell.follow([5,0],touched:true,at:10,softly:false) == [5,0])
        // The place of the hidden Dock of macOS belongs to the one that replaces it, also while macOS still keeps it free.
        let display = CGRect(x:0,y:0,width:1470,height:956)
        for free in [CGRect(x:0,y:76,width:1470,height:847),CGRect(x:0,y:0,width:1470,height:923),CGRect(x:80,y:0,width:1390,height:923)] {
            precondition(DockGeometry.area(display:display,free:free,replacing:true) == CGRect(x:0,y:0,width:1470,height:923))
            precondition(DockGeometry.area(display:display,free:free,replacing:false) == free)
        }
        print("PASS — 80 widget IDs, themes, profile editing, resilient migration, overflow, magnification and screen placement")
    }
}
