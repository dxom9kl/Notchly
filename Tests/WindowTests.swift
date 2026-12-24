import Foundation

@main
struct WindowTests {
    static func main() {
        precondition(DockStatusBadge.display("0") == nil && DockStatusBadge.display(" 1 ") == "1")
        precondition(DockStatusBadge.display("99+") == "99+" && DockStatusBadge.display("103") == "99+")
        precondition(DockStatusBadge.display("sensitive") == nil && DockStatusBadge.display("•") == "•")
        let display = CGRect(x:0,y:0,width:1440,height:900)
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
        print("Window navigation, safe matching and filters passed")
    }
}
