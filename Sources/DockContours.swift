import SwiftUI

/// A moving shoulder, not a circular overlay. Build in the dock's local
/// coordinate space, then reflect the shoulder towards the desktop.
struct DockContour: Shape {
    let theme: DockTheme
    let edge: DockEdge
    let short: CGFloat
    var focus: CGFloat
    var animatableData:CGFloat { get {focus} set {focus = newValue} }

    func path(in rect:CGRect) -> Path {
        let w = edge.vertical ? rect.height : rect.width
        let h = edge.vertical ? rect.width : rect.height
        let rise = max(0,h-short)
        let r = min(w/2,short/2,theme.radius(short))
        var p = Path()
        if theme.pixel {
            let u = max(1,(min(w,short)/20).rounded())
            let corner = [CGPoint(x:0,y:4*u),CGPoint(x:u,y:4*u),CGPoint(x:u,y:2*u),CGPoint(x:2*u,y:2*u),
                          CGPoint(x:2*u,y:u),CGPoint(x:4*u,y:u),CGPoint(x:4*u,y:0)]
            // Path.addLines starts a new subpath. The entire silhouette
            // must be a single polygon, or only the four corners are filled.
            var outline = corner
            outline += corner.reversed().map { CGPoint(x:w-$0.x,y:$0.y) }
            outline += corner.map { CGPoint(x:w-$0.x,y:h-$0.y) }
            outline += corner.reversed().map { CGPoint(x:$0.x,y:h-$0.y) }
            p.addLines(outline)
            p.closeSubpath()
        } else if rise > 0 && theme == .dew {
            let width = min(short*0.91,max(0,w/2-r))
            let x = min(w-width-r,max(width+r,focus*w))
            p.move(to:.init(x:r,y:rise))
            p.addLine(to:.init(x:x-width,y:rise))
            p.addCurve(to:.init(x:x-width*0.53,y:0),control1:.init(x:x-width*0.8,y:rise),control2:.init(x:x-width*0.77,y:0))
            p.addLine(to:.init(x:x+width*0.53,y:0))
            p.addCurve(to:.init(x:x+width,y:rise),control1:.init(x:x+width*0.77,y:0),control2:.init(x:x+width*0.8,y:rise))
            p.addLine(to:.init(x:w-r,y:rise))
            p.addQuadCurve(to:.init(x:w,y:rise+r),control:.init(x:w,y:rise))
            p.addLine(to:.init(x:w,y:h-r))
            p.addQuadCurve(to:.init(x:w-r,y:h),control:.init(x:w,y:h))
            p.addLine(to:.init(x:r,y:h))
            p.addQuadCurve(to:.init(x:0,y:h-r),control:.init(x:0,y:h))
            p.addLine(to:.init(x:0,y:r+rise))
            p.addQuadCurve(to:.init(x:r,y:rise),control:.init(x:0,y:rise))
            p.closeSubpath()
        } else {
            p = Path(roundedRect:.init(x:0,y:0,width:w,height:h),cornerRadius:r,style:theme.optical ? .circular:.continuous)
        }
        switch edge {
        case .bottom: return p.offsetBy(dx:rect.minX,dy:rect.minY)
        case .left: return p.applying(.init(a:0,b:1,c:-1,d:0,tx:rect.maxX,ty:rect.minY))
        case .right: return p.applying(.init(a:0,b:1,c:1,d:0,tx:rect.minX,ty:rect.minY))
        }
    }
}

struct DockStereo: View {
    let vertical:Bool
    var body:some View {
        GeometryReader { geo in
            let short = min(geo.size.width,geo.size.height)
            let tip = short*0.16
            let edge = LinearGradient(colors:[Color(dock:0xba8965),Color(dock:0x65412a),Color(dock:0x926249),Color(dock:0x4b2c1b)],
                                      startPoint:vertical ? .top:.leading,endPoint:vertical ? .bottom:.trailing)
            ZStack {
                Canvas { c,s in
                    for i in stride(from:0,to:Int(short),by:2) {
                        let line = vertical ? CGRect(x:CGFloat(i),y:0,width:0.7,height:s.height):CGRect(x:0,y:CGFloat(i),width:s.width,height:0.7)
                        c.fill(Path(line),with:.color(.black.opacity(0.09)))
                    }
                }
                RoundedRectangle(cornerRadius:short*0.14,style:.continuous)
                    .fill(LinearGradient(colors:[Color(dock:0x1f1c19),Color(dock:0x433d39)],startPoint:.top,endPoint:.bottom))
                    .overlay(RoundedRectangle(cornerRadius:short*0.14).strokeBorder(.black.opacity(0.36),lineWidth:1))
                    .padding(vertical ? .vertical:.horizontal,short*0.245)
                    .padding(vertical ? .horizontal:.vertical,short*0.07)
                ForEach([false,true],id:\.self) { last in
                    Rectangle().fill(edge)
                        .frame(width:vertical ? nil:tip,height:vertical ? tip:nil)
                        .overlay(Rectangle().strokeBorder(.black.opacity(0.16)))
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:vertical ? (last ? .bottom:.top):(last ? .trailing:.leading))
                }
            }
        }
    }
}

struct DockSampleBackground:View {
    let stripes:Bool
    var body:some View {
        ZStack {
            LinearGradient(colors:[Color(dock:0x525c8f),Color(dock:0xa17587)],startPoint:.top,endPoint:.bottom)
            if stripes {
                Canvas { c,s in
                    for i in 0..<7 {
                        let x = (s.width-133)/2 + CGFloat(i)*20
                        c.fill(Path(CGRect(x:x,y:0,width:3,height:s.height)),with:.color(.white.opacity(0.8)))
                        c.fill(Path(CGRect(x:x+10,y:0,width:3,height:s.height)),with:.color(.black.opacity(0.56)))
                    }
                }
            }
        }
    }
}

/// Analytic low-pass response for the repeating preview pattern. Avoid an
/// off-screen blur layer for every card and keep the light streaks symmetric.
struct DockSmokedGlass:View {
    let theme:DockTheme
    var body:some View {
        ZStack {
            LinearGradient(colors:[Color(dock:0x585475),Color(dock:0x977084)],startPoint:.top,endPoint:.bottom)
            Canvas { c,s in
                let period:CGFloat = 20
                for i in 0...Int(s.width/period) {
                    let x = CGFloat(i)*period+3.5
                    for sign:CGFloat in [0,1] {
                        let point = x+sign*period*0.5
                        let tint = (sign == 1 ? Color.black:Color.white).opacity(theme == .dew ? 0.49:0.17)
                        let from = CGPoint(x:point-7,y:0),to = CGPoint(x:point+7,y:0)
                        let gradient = Gradient(colors:[.clear,tint.opacity(0.38),tint,tint.opacity(0.38),.clear])
                        c.fill(Path(CGRect(x:point-7,y:0,width:14,height:s.height)),
                               with:.linearGradient(gradient,startPoint:from,endPoint:to))
                    }
                }
            }
        }
    }
}
