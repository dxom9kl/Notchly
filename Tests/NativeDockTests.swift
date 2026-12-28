import Foundation

@main
struct NativeDockTests {
    typealias App = NativeDockLayout.App
    typealias Tile = NativeDockLayout.Tile
    static func main() throws {
        var options = DockOptions()
        options.enabled = true
        options.setFlag("dock.system",true)
        options.preferences["windows.minimize"] = "softGenie"
        precondition(!options.nativeMinimize && WindowPreferences(options.preferences).minimize == .softGenie)
        options.setFlag("dock.nativeMinimize",true)
        precondition(options.nativeMinimize && WindowPreferences(options.preferences).minimize == .system)
        precondition(!WindowPreferences(options.preferences).thumbnails)
        options.setFlag("dock.system",false)
        precondition(!options.nativeMinimize && WindowPreferences(options.preferences).minimize == .softGenie)
        options.setFlag("dock.system",true)
        // Only a clean exit with the user's existing "hide after restart"
        // preference may resume replacement of the system Dock.
        options.setFlag("dock.system.keep",true)
        var interrupted = options
        interrupted.beginSession()
        precondition(!interrupted.nativeMinimize)
        var resumed = options
        resumed.endSession()
        resumed.beginSession()
        precondition(resumed.nativeMinimize && !resumed.flag("dock.system.resume"))
        let finder = App(path:"/System/Library/CoreServices/Finder.app",identifier:"com.apple.finder")
        let apps = [finder] + (1...9).map { App(path:"/Applications/Item \($0).app",identifier:"test.\($0)") }
        typealias Plan = NativeDockLayout.Plan
        let display = CGRect(x:0,y:0,width:1470,height:956)
        let spans = Array(repeating:CGFloat(1),count:10) + [0.24,3.55,0.24,1]
        let geometry = DockGeometry(area:display,edge:.bottom,size:47,length:1,zoom:0.4,spans:spans)
        let baseline = geometry
        let targets = apps.enumerated().map { Tile(app:$0.element,frame:geometry.anchor($0.offset)) }
        guard let plan = Plan(targets:targets,edge:.bottom,display:display,step:geometry.unit+geometry.gap,extra:1) else {
            fatalError("No plan for a centered row with a widget and duplicate browser")
        }
        precondition(geometry == baseline && geometry.box.midX == display.midX)
        precondition(targets.first!.frame.midX == 379.5 && targets.last!.frame.midX == 838.5)
        precondition(plan.size == 48 && plan.trailing == 5 && plan.entries.map(\.app) == Array(apps.dropFirst()))
        precondition(plan.entries.allSatisfy { $0.halfSpaces == 0 })
        let overlay = try plan.overlay(),tiles = try overlay.apps!.items(),tail = try overlay.others!.items()
        precondition(tiles.count == 9 && tail.count == 3)
        precondition(tail.map { $0["tile-type"] as! String } == ["spacer-tile","spacer-tile","small-spacer-tile"])
        let data = tiles[0]["tile-data"] as! [String:Any]
        let file = data["file-data"] as! [String:Any]
        precondition(file["_CFURLString"] as? String == "file:///Applications/Item%201.app/")
        // Measured hidden row. The second browser process has its own
        // destination but must never insert an extra tile into Notchly.
        let actual = (apps + [apps[1]]).enumerated().map { i,app in
            Tile(app:app,frame:CGRect(x:372.3 + Double(i)*52 - 26,y:-60,width:52,height:52))
        }
        let row = NativeDockLayout(edge:.bottom,tiles:actual)
        precondition(row.status(for:targets) == .matched(10,10))
        precondition(row.status(for:[]) == .unavailable)
        precondition(row.status(for:targets+[targets[0]]) == .matched(10,11))
        precondition(Plan(targets:targets.reversed(),edge:.bottom,display:display,step:51,extra:1) == nil)
        precondition(Plan(targets:targets,edge:.bottom,display:display,step:.nan,extra:0) == nil)
        precondition(Plan(targets:[],edge:.bottom,display:display,step:51,extra:0) == nil)
        precondition(Plan(targets:targets,edge:.bottom,display:display,step:51,extra:-1) == nil)
        precondition(Plan(targets:targets,edge:.bottom,display:.zero,step:51,extra:1) == nil)
        precondition(Plan.pitch(47) == 49 && Plan.pitch(48) == 52)
        var checks = 0
        for edge in DockEdge.allCases {
            let area = CGRect(x:-820,y:-147,width:1470,height:1060)
            for size:CGFloat in [32,47,48,50,74] {
                for hover in [DockHover.magnify,.single,.wave] {
                    let spans:[CGFloat] = [1,1,2.8,1,1,1.5,1]
                    let g = DockGeometry(area:area,edge:edge,size:size,length:1,zoom:0.3,hover:hover,spans:spans)
                    let slots = [0,1,3,4]
                    let ordered = [finder,apps[3],apps[1],apps[2]]
                    let targets = zip(ordered,slots).map { Tile(app:$0.0,frame:g.anchor($0.1)) }
                    let before = g.tiles(pointer:nil)
                    let plan = Plan(targets:targets,edge:edge,display:area,step:g.unit+g.gap,extra:0)!
                    precondition(plan.entries.map(\.app) == Array(ordered.dropFirst()))
                    precondition(plan.entries[1].halfSpaces >= 4)
                    precondition(plan.accommodates(plan))
                    precondition(area.contains(g.box) && g.tiles(pointer:nil) == before)
                    precondition(abs((edge.vertical ? g.box.midY-area.midY:g.box.midX-area.midX)) <= 0.5)
                    let shifted = targets.map { t in
                        Tile(app:t.app,frame:t.frame.offsetBy(dx:edge.vertical ? 200:2,dy:edge.vertical ? -2:-150))
                    }
                    let near = NativeDockLayout(edge:edge,tiles:shifted.reversed())
                    precondition(near.status(for:targets) == .matched(4,4))
                    let far = NativeDockLayout(edge:edge,tiles:targets.map { Tile(app:$0.app,frame:$0.frame.offsetBy(dx:size,dy:size)) })
                    precondition(far.status(for:targets) == .matched(0,4))
                    let noFinder = Plan(targets:Array(targets.dropFirst()),edge:edge,display:area,step:g.unit+g.gap,extra:0)!
                    precondition(noFinder.entries == plan.entries)
                    checks += 1
                }
            }
        }
        let only = NativeDockLayout(edge:.bottom,tiles:[targets[1]])
        let moved = App(path:"/Updated/Item 1.app",identifier:apps[1].identifier)
        let relocated = Tile(app:moved,frame:targets[1].frame)
        precondition(only.status(for:[relocated]) == .matched(1,1))
        precondition(only.status(for:[relocated,targets[1]]) == .matched(1,2))
        let bad = Tile(app:App(path:"relative.app",identifier:nil),frame:targets[0].frame)
        precondition(Plan(targets:[bad],edge:.bottom,display:display,step:51,extra:0) == nil)
        // The existing hidden row can absorb normal launches at the end.
        // When a fixed app quits, a duplicate instance intervenes, or a
        // workspace changes order, the native row must instead be rebuilt.
        func launchPlan(_ items:[App],extra:Int = 0) -> Plan {
            let widths = Array(repeating:CGFloat(1),count:items.count) + [0.24,3.55,0.24,1]
            let g = DockGeometry(area:display,edge:.bottom,size:47,length:1,zoom:0.4,spans:widths)
            let tiles = items.enumerated().map { Tile(app:$0.element,frame:g.anchor($0.offset)) }
            return Plan(targets:tiles,edge:.bottom,display:display,step:g.unit+g.gap,extra:extra)!
        }
        let six = launchPlan(Array(apps.prefix(6)))
        let seven = launchPlan(Array(apps.prefix(7)))
        precondition(six.accommodates(seven) && !seven.accommodates(six))
        precondition(!six.accommodates(launchPlan(Array(apps.prefix(7)),extra:1)))
        precondition(!six.accommodates(launchPlan([finder,apps[2],apps[1],apps[3],apps[4],apps[5]])))
        precondition(launchPlan(apps,extra:1) == plan)
        print("PASS centered native destinations, grouped processes and \(checks) unchanged layout scenarios")
    }
}
