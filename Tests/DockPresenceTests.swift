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
        precondition(DockPresence.covered(screens,by:[a.union(b),a.insetBy(dx:0,dy:12)]).isEmpty)
        precondition(DockPresence.covered(screens,by:[b.offsetBy(dx:1,dy:-1)]) == ["B"])
        precondition(DockPresence.covered(screens,by:[a,b,a,b]) == ["A","B"])
        precondition(DockPresence.covered(screens,by:[]).isEmpty)
        print("Dock presence passed. Nested menus, drag, popover, keyboard, 32 visibility combinations, full-screen on one of two displays")
    }
}
