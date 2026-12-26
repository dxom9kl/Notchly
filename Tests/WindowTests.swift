import Foundation

@main
struct WindowTests {
    static func main() {
        precondition(DockStatusBadge.display("0") == nil && DockStatusBadge.display(" 1 ") == "1")
        precondition(DockStatusBadge.display("99+") == "99+" && DockStatusBadge.display("103") == "99+")
        precondition(DockStatusBadge.display("sensitive") == nil && DockStatusBadge.display("•") == "•")
        precondition(DockStatusBadge.display("..94") == "99+" && DockStatusBadge.display("..") == nil && DockStatusBadge.display("..new") == nil)
        let display = CGRect(x:0,y:0,width:1440,height:900)
        let left = CGRect(x:-1366,y:0,width:1366,height:768)
        precondition(WindowFlightPlan.screen(for:CGRect(x:-650,y:44,width:705,height:300),in:[display,left]) == 1)
        precondition(WindowFlightPlan.screen(for:CGRect(x:4500,y:0,width:200,height:230),in:[display,left]) == nil)
        for area in [display,left] {
            let source = area.insetBy(dx:110,dy:69)
            for edge in DockEdge.allCases {
                let anchor = edge.vertical ? CGRect(x:edge == .left ? area.minX+7:area.maxX-68,y:area.midY,width:62,height:316):
                    CGRect(x:area.minX+16,y:area.minY+8,width:area.width-32,height:52)
                let target = WindowFlightPlan.target(anchor,edge:edge)
                precondition(target.width <= 64 && target.height <= 64 && anchor.contains(target))
                for mode in WindowMinimize.allCases {
                    for frame in 0...100 {
                        let value = CGFloat(frame)/100
                        let layout = WindowFlightPlan(from:source,to:target,area:area,mode:mode,edge:edge,progress:value)
                        if mode == .system { precondition(layout == nil);continue }
                        guard let plan = layout else { fatalError("missing frame") }
                        precondition(plan.count >= 1 && plan.count <= 96 && (0...1).contains(plan.opacity))
                        let start = plan.section(0).first, end = plan.section(plan.count).second
                        if frame == 0 || frame == 100 {
                            let rect = frame == 0 ? plan.source:plan.destination
                            precondition(start == rect.origin && end == CGPoint(x:rect.maxX,y:rect.maxY))
                            precondition(frame == 0 || plan.opacity == 0)
                        }
                        for i in 0..<plan.count {
                            let pieces = plan.triangles(i)
                            let a = CGFloat(i)/CGFloat(plan.count),b = CGFloat(i+1)/CGFloat(plan.count)
                            func matches(_ uv:CGPoint,_ pt:CGPoint,_ map:CGAffineTransform) {
                                let dest = (edge.vertical ? CGPoint(x:uv.y,y:uv.x):uv).applying(map)
                                precondition(abs(dest.x-pt.x)<0.00001 && abs(dest.y-pt.y)<0.00001)
                            }
                            matches(.init(x:0,y:a),pieces.0.a,pieces.0.transform)
                            matches(.init(x:1,y:a),pieces.0.b,pieces.0.transform)
                            matches(.init(x:0,y:b),pieces.0.c,pieces.0.transform)
                            matches(.init(x:1,y:b),pieces.1.a,pieces.1.transform)
                            matches(.init(x:0,y:b),pieces.1.b,pieces.1.transform)
                            matches(.init(x:1,y:a),pieces.1.c,pieces.1.transform)
                            precondition(pieces.0.c == pieces.1.b && pieces.0.b == pieces.1.c)
                            if i+1<plan.count { precondition(pieces.1.a == plan.triangles(i+1).0.b) }
                        }
                    }
                }
            }
        }
        print("PASS — 2,424 custom window animation frames, native fallback and multi-display targeting")
        let w = DesktopWindow(pid:912,number:25,title:"Page 10",application:"Browser",frame:display)
        let w2 = DesktopWindow(pid:741,number:99,title:"Project",application:"Notes",frame:display)
        var w3 = w
        w3.number = 27; w3.title = "Page 2"; w3.current = false
        var other = w2
        other.number = 110; other.frame.origin.x = -1600
        let empty = DesktopWindow(pid:630,number:nil,title:"",application:"Helper",frame:.zero)
        let list = [w,w2,w3,other,empty]
        var filters = WindowFilter()
        precondition(filters.apply(list+[w,w2],screen:display) == list)
        filters.currentSpace = true; filters.currentDisplay = true; filters.noWindows = false
        precondition(filters.apply(list,screen:display) == [w,w2])
        filters.currentSpace = false; filters.alphabetical = true
        precondition(filters.apply(list,screen:display,pid:w.pid) == [w3,w])
        w3.minimized = true; filters.minimized = false
        other.hidden = true; filters.hidden = false; filters.currentDisplay = false
        precondition(filters.apply([w,w3,other],screen:display) == [w])
        var n = WindowNavigator(windows:[w,w2,w3,other,empty])
        n.step(-1); precondition(n.selection == empty)
        n.step(2); precondition(n.selection == w2)
        n.search = "browser 2"; precondition(n.matches.count == 1 && n.selection?.number == 27)
        n.search = "not found"; n.step(24); precondition(n.selection == nil && n.neighbors.isEmpty)
        n.search = ""; n.remove(w.id,quitting:w.pid); precondition(n.matches == [w2,other,empty])
        n.select(2); n.remove(empty.id); precondition(n.selection == other)
        let c = DesktopWindow.Candidate(title:w.title,frame:display,minimized:false)
        precondition(w.match([c,c],allowSingle:false) == nil)
        precondition(w.match([c],allowSingle:false) == 0)
        let bad = DesktopWindow.Candidate(title:"Different",frame:display,minimized:false)
        precondition(w.match([bad],allowSingle:false) == nil)
        precondition(w.match([bad,c],allowSingle:false) == 1)
        precondition(WindowPresentation.allCases.count == 6 && WindowMinimize.allCases.count == 5)
        precondition(!WindowPreferences([:]).enabled && !WindowPreferences([:]).thumbnails)
        precondition(WindowPreferences(["windows.switcher":"1","windows.style":"list"]).presentation == .list)
        for n in 1...75 {
            let entries = (0..<n).map { i in
                DesktopWindow(pid:Int32(i + 100),number:UInt32(i + 100),title:"Page \(i)",application:"Editor",frame:display)
            }
            var nav = WindowNavigator(windows:entries)
            let target = n/2
            for initial in [-1,0,1] {
                for front:Int32? in [nil,42,entries[target].pid] {
                    var pending = WindowStart(direction:initial,started:100)
                    var actual = nav,expected = nav
                    expected.start(from:front,direction:initial)
                    for step in [1,-1,1,1,1] {
                        pending.extra += step
                        expected.step(step)
                    }
                    pending.apply(to:&actual,from:front)
                    precondition(actual == expected)
                    precondition(abs(pending.remaining(at:100.03)-0.075) < 0.0001)
                    precondition(pending.remaining(at:100.2) == 0)
                }
            }
            nav.start(from:entries[target].pid,direction:1)
            precondition(nav.position == (target+1)%n)
            nav.start(from:entries[target].pid,direction:-1)
            precondition(nav.position == (target+n-1)%n)
            for i in entries.indices {
                nav.select(i)
                nav.vertical(1,columns:3)
                precondition(nav.position == (i+3 < n ? i+3:i%3))
                nav.vertical(-1,columns:3)
                precondition(nav.position == i && nav.selection == entries[i] && nav.neighbors.contains(i))
                nav.step(1);nav.step(-1)
                precondition(nav.position == i)
                if i != 0 {
                    nav.replaceWindows(Array(entries.dropFirst()))
                    precondition(nav.position == i-1 && nav.selection == entries[i])
                    nav.replaceWindows(entries)
                }
            }
        }
        func command(_ key:String,_ shift:Bool = false,_ repeatKey:Bool = false,code:UInt16 = 3,list:Bool = true,chars:String? = nil) -> WindowKeystroke {
            .resolve(code:code,key:key,characters:chars ?? key.lowercased(),list:list,shift:shift,repeating:repeatKey,count:9)
        }
        for (key,action) in [("W",WindowKeystroke.close),("M",.minimize),("Q",.quit)] {
            precondition(command(key) == .insert(key.lowercased()) && command(key,true) == action)
            precondition(command(key,false,false,list:false) == action && command(key,true,true) == .ignore)
        }
        precondition(command("W",chars:"ц") == .insert("ц"))
        precondition(command("Q",chars:"й") == .insert("й"))
        precondition(command("1") == .select(0) && command("9") == .select(8) && command("0") == .insert("0"))
        precondition(command("",code:53) == .dismiss && command("",code:36) == .accept)
        precondition(command("",code:51) == .erase && command("",true,code:48) == .step(-1))
        precondition(command("",chars:"🎯") == .insert("🎯") && command("",chars:"\u{F701}") == .pass)
        var queue = PreviewDemand()
        for i in UInt32(1)...300 { queue.show(i) }
        precondition(queue.next() == 1 && queue.next() == 2 && queue.next() == nil)
        for id in UInt32(1)...298 { queue.hide(id) }
        precondition(queue.finish(1,received:true) == nil && queue.recent.isEmpty)
        precondition(queue.finish(2,received:false) == nil && queue.next() == 299 && queue.next() == 300)
        queue.show(299);queue.hide(299)
        _ = queue.finish(299,received:true)
        _ = queue.finish(300,received:true)
        precondition(queue.recent == [299,300] && queue.loading.isEmpty)
        for id in UInt32(301)...750 {
            queue.show(id)
            precondition(queue.next() == id)
            _ = queue.finish(id,received:true)
            queue.hide(id)
            precondition(queue.recent.count <= 18 && queue.recent.contains(299))
        }
        queue.reset()
        precondition(queue.loading.isEmpty && queue.waiting.isEmpty && queue.recent.isEmpty && !queue.wanted(299))
        print("Window matching, filters, all grid positions in 1–75 windows, command parsing and 750 synthetic preview requests passed")
    }
}
