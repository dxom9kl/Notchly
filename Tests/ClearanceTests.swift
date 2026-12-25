import Foundation
import CoreGraphics

@main
struct ClearanceTests {
    static func main() {
        var n = 0
        for x:CGFloat in [0,-1512,2000] {
            for side in DockEdge.allCases {
                let area = CGRect(x:x,y:-52,width:1512,height:944)
                let plan = WindowClearance(bounds:area,edge:side,amount:76)
                precondition(plan.proposed(area,fullScreen:true) == nil)
                precondition(plan.proposed(area.insetBy(dx:41,dy:0)) == nil)
                precondition(plan.proposed(area.insetBy(dx:0,dy:24)) == nil)
                let fitted = plan.proposed(area)!
                precondition(plan.proposed(fitted) == nil && area.contains(fitted))
                precondition(WindowClearance.same(fitted,fitted.offsetBy(dx:1,dy:0)))
                precondition(!WindowClearance.same(fitted,fitted.offsetBy(dx:2,dy:0)))
                for width:CGFloat in [504,756,1008] {
                    let left = CGRect(x:x,y:area.minY,width:width,height:area.height)
                    let right = left.offsetBy(dx:area.width-width,dy:0)
                    precondition((plan.proposed(left) != nil) == (side != .right))
                    precondition((plan.proposed(right) != nil) == (side != .left))
                    n += 2
                }
            }
        }
        print("PASS — \(n) tiles, three edges, manual resize, full screen and repeated layout")
    }
}
