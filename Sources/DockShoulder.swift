import SwiftUI

extension DockOpening {
    static let padding:CGFloat = 28
    var focus:CGFloat { edge.vertical ? origin.y:origin.x }
    var outer: CGRect {
        let m = Self.padding
        if style != .liquid { return frame.insetBy(dx:-14,dy:-14) }
        switch edge {
        case .bottom: return .init(x:frame.minX-m,y:frame.minY,width:frame.width+2*m,height:frame.height+m)
        case .left: return .init(x:frame.minX,y:frame.minY-m,width:frame.width+m,height:frame.height+2*m)
        case .right: return .init(x:frame.minX-m,y:frame.minY-m,width:frame.width+m,height:frame.height+2*m)
        }
    }

    var room:ClosedRange<CGFloat> {
        let a = Self.padding
        let b = a+(edge.vertical ? frame.height:frame.width)
        guard let tray else { return a-25...b+25 }
        let inset = min(14,(edge.vertical ? tray.height:tray.width)*0.1)
        let start = a+(edge.vertical ? frame.maxY-tray.maxY:tray.minX-frame.minX)+inset
        let end = a+(edge.vertical ? frame.maxY-tray.minY:tray.maxX-frame.minX)-inset
        return min(start,end)...max(start,end)
    }
}

/// An outward, concave join on the sides that touch the tray. At either
/// end of a short dock, overhanging corners become convex automatically.
struct DockShoulder:Shape {
    let opening:DockOpening
    let sample:DockRise
    let radius:CGFloat
    func path(in rect:CGRect) -> Path {
        let vertical = opening.edge.vertical
        let box = sample.box(span:vertical ? opening.frame.height:opening.frame.width,
                             depth:vertical ? opening.frame.width:opening.frame.height,
                             focus:opening.focus,margin:DockOpening.padding)
        guard box.height > 0,box.width > 0 else { return Path() }
        let a = box.minX, b = box.maxX, y = box.minY, z = box.maxY
        let r = min(radius,box.height*0.49,box.width*0.45)
        let l = min(r,min(19,max(-r,a-opening.room.lowerBound)))
        let t = min(r,min(19,max(-r,opening.room.upperBound-b)))
        let k:CGFloat = 0.54
        var p = Path()
        p.move(to:.init(x:a-l,y:z))
        p.addCurve(to:.init(x:a,y:z-abs(l)),control1:.init(x:a-l*(1-k),y:z),control2:.init(x:a,y:z-abs(l)*(1-k)))
        p.addLine(to:.init(x:a,y:y+r))
        p.addCurve(to:.init(x:a+r,y:y),control1:.init(x:a,y:y+r*0.32),control2:.init(x:a+r*0.32,y:y))
        p.addLine(to:.init(x:b-r,y:y))
        p.addCurve(to:.init(x:b,y:y+r),control1:.init(x:b-r*0.32,y:y),control2:.init(x:b,y:y+r*0.32))
        p.addLine(to:.init(x:b,y:z-abs(t)))
        p.addCurve(to:.init(x:b+t,y:z),control1:.init(x:b,y:z-abs(t)*(1-k)),control2:.init(x:b+t*(1-k),y:z))
        p.closeSubpath()
        switch opening.edge {
        case .bottom: return p.offsetBy(dx:rect.minX,dy:rect.minY)
        case .left: return p.applying(.init(a:0,b:1,c:-1,d:0,tx:rect.maxX,ty:rect.minY))
        case .right: return p.applying(.init(a:0,b:1,c:1,d:0,tx:rect.minX,ty:rect.minY))
        }
    }
}

struct DockExtrusion:AnimatableModifier {
    let opening:DockOpening
    let theme:DockTheme
    let reduced:Bool
    let closing:Bool
    var progress:CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    var animatableData:CGFloat { get { progress } set { progress = newValue } }

    func body(content:Content) -> some View {
        let sample = DockRise(progress,reduced:reduced,closing:closing)
        let shape = DockShoulder(opening:opening,sample:sample,radius:theme.pixel ? 9:26)
        let vertical = opening.edge.vertical
        let w = opening.frame.width,h = opening.frame.height
        let dx = vertical ? (opening.edge == .left ? -1.0:1.0)*(1-sample.along)*w:0
        let dy = vertical ? 0:(1-sample.along)*h
        let m = DockOpening.padding
        ZStack(alignment:.topLeading) {
            ZStack {
                if theme.translucent && !solid { DockBlur() }
                LinearGradient(colors:theme.colors,startPoint:.top,endPoint:.bottom)
                    .opacity(theme.translucent && !solid ? max(0.26,theme.density):1)
                if theme.scenic && !theme.bright { Color.black.opacity(0.40) }
                if opening.shaded { Color.black.opacity(0.64) }
            }
            .clipShape(shape)
            .overlay {
                shape.stroke(LinearGradient(colors:[.white.opacity(theme.optical ? 0.35:0.11),.clear],
                                           startPoint:opening.edge == .left ? .trailing:vertical ? .leading:.top,
                                           endPoint:opening.edge == .left ? .leading:vertical ? .trailing:.bottom),lineWidth:0.85)
            }
            .shadow(color:.black.opacity(0.21),radius:9,y:0)
            .opacity(sample.face)
            content.frame(width:w,height:h)
                .offset(x:(opening.edge == .left ? 0:m)+dx,y:m+dy)
                .opacity(sample.ink)
                .allowsHitTesting(sample.ink > 0.98)
                .frame(width:opening.outer.width,height:opening.outer.height,alignment:.topLeading)
                .clipShape(shape)
        }
        .frame(width:opening.outer.width,height:opening.outer.height)
        .contentShape(shape)
    }
}
