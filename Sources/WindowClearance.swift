import Foundation
import CoreGraphics

/// Coordinates here follow AX (top-left). Only consider windows that already
/// span the available height and occupy a recognizable system tile. A user
/// placing a window by hand should not cause Notchly to continually resize it.
struct WindowClearance:Equatable {
    let bounds:CGRect
    let edge:DockEdge
    let amount:CGFloat
    static func same(_ a:CGRect,_ b:CGRect) -> Bool {
        abs(a.minX-b.minX) < 1.5 && abs(a.minY-b.minY) < 1.5 &&
        abs(a.width-b.width) < 1.5 && abs(a.height-b.height) < 1.5
    }
    func proposed(_ input:CGRect,fullScreen:Bool = false) -> CGRect? {
        guard !fullScreen,amount > 0,bounds.width > 0,bounds.height > 0,
              input.width > 0,input.height > 0,
              abs(input.minY-bounds.minY) <= 13,abs(input.maxY-bounds.maxY) <= 13 else { return nil }
        let left = abs(input.minX-bounds.minX) <= 13,right = abs(input.maxX-bounds.maxX) <= 13
        let tile = [1/3.0,0.5,2/3.0,1.0].contains { abs(input.width-bounds.width*$0) <= 24 }
        guard tile && (left || right) else { return nil }
        var result = input
        switch edge {
        case .bottom: result.size.height = bounds.maxY-amount-input.minY
        case .left:
            guard left else { return nil }
            result.origin.x = bounds.minX+amount
            result.size.width = input.maxX-result.origin.x
        case .right:
            guard right else { return nil }
            result.size.width = bounds.maxX-amount-input.minX
        }
        guard result.width >= 280,result.height >= 210,
              result.width < input.width-2 || result.height < input.height-2 else { return nil }
        return result
    }
}
