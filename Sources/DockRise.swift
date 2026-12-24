import Foundation
import CoreGraphics

/// Measured ratios at 30 Hz for the broad music card. The actual render
/// interpolates by elapsed time: ProMotion and 60 Hz share the same trajectory.
/// The document is translated and clipped, never stretched with its carrier.
struct DockRise: Equatable {
    static let duration = 14.0 / 30
    static let collapse = 0.20
    static let spread:[CGFloat] = [0.48,0.531,0.669,0.844,0.906,0.984,1,1.006,1.022,1.025,1.019,1.013,1.009,1.003,1]
    static let height:[CGFloat] = [0,0.178,0.425,0.644,0.735,0.895,0.968,1.005,1.023,1.023,1.018,1.014,1.009,1.005,1]

    let across:CGFloat, along:CGFloat, face:CGFloat, ink:CGFloat
    init(_ position: CGFloat, reduced: Bool = false, closing: Bool = false) {
        let t = max(0,min(1,position))
        if reduced {
            across = 1; along = 1; face = t; ink = t
        } else if closing {
            let ease = Self.smooth(t)
            across = 0.47+0.53*ease
            along = ease
            face = Self.smooth(t*5)
            ink = Self.smooth((t-0.52)*2.55)
        } else {
            across = Self.sample(Self.spread,t)
            along = Self.sample(Self.height,t)
            face = Self.smooth(t*18)
            ink = Self.smooth((t*Self.duration-0.079)/0.117)
        }
    }
    static func smooth(_ x:CGFloat) -> CGFloat {
        let a = min(1,max(0,x)); return a*a*(3-2*a)
    }
    static func sample(_ values:[CGFloat], _ t:CGFloat) -> CGFloat {
        let last = values.count-1
        let pos = min(CGFloat(last),max(0,t*CGFloat(last)))
        let i = Int(pos)
        if i == last { return values[last] }
        func slope(_ j:Int) -> CGFloat {
            if j == 0 { return values[1]-values[0] }
            if j >= last { return 0 }
            let a = values[j]-values[j-1], b = values[j+1]-values[j]
            return a*b <= 0 ? 0 : 2*a*b/(a+b)
        }
        let u = pos-CGFloat(i)
        return values[i]+(values[i+1]-values[i])*smooth(u)+u*(1-u)*((1-u)*slope(i)-u*slope(i+1))
    }

    /// In local coordinates x runs along the Dock, y points towards the Dock.
    /// At a screen boundary the origin stays under the selected item.
    func box(span:CGFloat,depth:CGFloat,focus:CGFloat,margin:CGFloat) -> CGRect {
        let w = max(0,span*across),h = max(0,depth*along)
        let x = margin+(span-w)*min(1,max(0,focus))
        return .init(x:x,y:margin+depth-h,width:w,height:h)
    }
}
