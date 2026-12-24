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
        var custom = o
        let imported = DockEntry(kind:.widget,value:"user.build.1",options:["localName":"Build","localWidth":"2.5"])
        precondition(custom.active.add(imported) && imported.label == "Build" && imported.units == 2.5)
        let restored = try JSONEncoder().encode(custom)
        precondition(DockOptions.decode(restored)?.active.items.last?.localID == "build.1")
        precondition(!custom.active.add(DockEntry(kind:.widget,value:"user.../etc")))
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
        precondition(DockWidget.art.matches("cover") && DockWidget.art.matches("Обкладинка"))
        o.create(.work)
        o.locations["A"] = .init(edge: .left, profile: original.id)
        o.displays = .custom
        precondition(o.shows(screen:"A",main:false,builtIn:false) && !o.shows(screen:"B",main:true,builtIn:true))
        precondition(o.profile(on: "A").id == original.id && o.profile(on: "B").id == o.selected)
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
                    precondition(screen.contains(g.box) && g.count+g.missing == spans.count && !g.widths.isEmpty)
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
        print("PASS — 80 widget IDs, themes, profile editing, resilient migration, overflow, magnification and screen placement")
    }
}
