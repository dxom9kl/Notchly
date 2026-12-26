import Foundation
import CoreGraphics

@main
struct DockPresenceTests {
    static func main() {
        let root = NSObject(),child = NSObject(),other = NSObject()
        var state = DockPresence()
        func ready() -> Bool {
            state.canConceal(automatic:true,inside:false,edge:false,popup:false,keyboard:false)
        }
        precondition(ready())
        state.tracking(ObjectIdentifier(other),began:true,originatesHere:false)
        precondition(ready())
        state.tracking(ObjectIdentifier(root),began:true,originatesHere:true)
        state.tracking(ObjectIdentifier(root),began:true,originatesHere:true)
        state.tracking(ObjectIdentifier(child),began:true,originatesHere:false)
        precondition(!ready())
        state.tracking(ObjectIdentifier(root),began:false,originatesHere:false)
        state.tracking(ObjectIdentifier(other),began:false,originatesHere:false)
        precondition(!ready())
        state.drag(true)
        state.tracking(ObjectIdentifier(child),began:false,originatesHere:false)
        precondition(!ready() && state.dragging && !state.menu)
        state.drag(false)
        for n in 0..<32 {
            let actual = state.canConceal(automatic:n&1 != 0,inside:n&2 != 0,edge:n&4 != 0,popup:n&8 != 0,keyboard:n&16 != 0)
            precondition(actual == (n == 1))
        }
        let a = CGRect(x:0,y:0,width:1512,height:982)
        let b = CGRect(x:-2560,y:-222,width:2560,height:1440)
        let screens = ["A":a,"B":b]
        var probe = DockDisplayProbe()
        precondition(probe.begin(at:10,click:true))
        for i in 1...79 { precondition(!probe.begin(at:10+Double(i)*0.01,click:true)) }
        precondition(probe.begin(at:10.81,click:true))
        precondition(probe.begin(at:10.82,click:false))
        precondition(!probe.begin(at:11.61,click:true))
        precondition(probe.begin(at:11.63,click:true))
        precondition(DockPresence.covered(screens,by:[a.union(b),a.insetBy(dx:0,dy:12)]).isEmpty)
        precondition(DockPresence.covered(screens,by:[b.offsetBy(dx:1,dy:-1)]) == ["B"])
        precondition(DockPresence.covered(screens,by:[a,b,a,b]) == ["A","B"])
        precondition(DockPresence.covered(screens,by:[]).isEmpty)
        // A Space of the type 4 belongs to one app. Its window ends below the camera, so only the Space tells.
        func display(_ name:String,_ type:Int) -> [String:Any] { ["Display Identifier":name,"Current Space":["type":type],"Spaces":[["type":0],["type":4]]] }
        let both = Set(screens.keys)
        precondition(DockPresence.alone([display("A",0),display("B",4)],on:both) == ["B"])
        precondition(DockPresence.alone([display("A",0),display("B",0)],on:both).isEmpty,"A full screen that nobody looks at hides nothing")
        precondition(DockPresence.alone([display("Main",4)],on:both) == both,"Without separate Spaces an app takes all displays")
        precondition(DockPresence.alone([display("C",4)],on:both).isEmpty && DockPresence.alone([],on:both).isEmpty)
        // A window that macOS forgot on some desktops gets exactly those back, and only on its own display.
        func desks(_ ids:[Int]) -> [String:Any] { ["Spaces":ids.map { ["ManagedSpaceID":$0,"type":0] }] }
        precondition(Desktops.missing([1],from:[desks([1,2,3]),desks([7,8])]) == [2,3])
        precondition(Desktops.missing([1,2,3],from:[desks([1,2,3]),desks([7,8])]).isEmpty)
        precondition(Desktops.missing([],from:[desks([1,2])]).isEmpty && Desktops.missing([1],from:[]).isEmpty)
        precondition(DockPresence.alone([["Display Identifier":"A"],["Current Space":["type":4]]],on:both).isEmpty,"Half an answer is none")
        print("Dock presence passed. Nested menus, drag, popover, keyboard, 32 visibility combinations, full-screen on one of two displays")
    }
}
