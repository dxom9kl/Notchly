import Foundation

/// Geometry is local to the temporary overlay. The window server reports
/// desktop coordinates from the top left and AppKit uses the bottom left.
struct WindowFlightPlan {
    struct Section {
        let first,second:CGPoint
    }
    struct Triangle {
        let a,b,c:CGPoint
        /// Maps the complete source image (unit square) into the strip.
        let transform:CGAffineTransform
    }
    let source, destination:CGRect
    let mode:WindowMinimize
    let edge:DockEdge
    let progress:CGFloat

    init?(from:CGRect,to:CGRect,area:CGRect,mode:WindowMinimize,edge:DockEdge,progress:CGFloat) {
        guard mode != .system,progress.isFinite,
              [from,to,area].allSatisfy({ !$0.isNull && !$0.isInfinite && !$0.isEmpty &&
                  $0.width <= 32768 && $0.height <= 32768 && $0.minX.isFinite && $0.minY.isFinite }),
              area.intersects(from),area.intersects(to) else { return nil }
        func local(_ rect:CGRect) -> CGRect {
            CGRect(x:rect.minX-area.minX,y:area.maxY-rect.maxY,width:rect.width,height:rect.height)
        }
        source = local(from)
        destination = local(to)
        self.mode = mode
        self.edge = edge
        self.progress = max(0,min(progress,1))
    }
    var opacity:Double {
        let p = Double(progress)
        return mode == .softGenie ? 1-p*p:min(1,(1-p)*4)
    }
    var blur:CGFloat { mode == .softGenie ? min(2.2,source.width/108)*sin(.pi*progress):0 }
    var count:Int {
        if mode == .scale || progress == 0 || progress == 1 { return 1 }
        let length = edge.vertical ? source.width:source.height
        return max(16,min(48,Int(length/14)))
    }
    func section(_ index:Int) -> Section {
        let p = progress,v = edge.vertical
        func mix(_ a:CGFloat,_ b:CGFloat,_ k:CGFloat) -> CGFloat { a*(1-k)+b*k }
        func smooth(_ k:CGFloat) -> CGFloat {
            let x = min(1,max(0,k))
            return x*x*(3-2*x)
        }
        let along = CGFloat(index)/CGFloat(count)
        let leading = edge == .left ? 1-along:along
        let pinch:CGFloat
        let travel:CGFloat
        switch mode {
        case .funnel: pinch = min(1,p+leading*0.78*sin(.pi*p));travel = pinch
        case .genie:
            let wave = smooth((leading-0.08)/0.86)
            pinch = smooth(p+(wave-0.15)*sin(.pi*p)*0.67)
            travel = smooth(p+(wave-0.22)*sin(.pi*p)*0.55)
        case .softGenie:
            let wave = smooth(leading)
            pinch = smooth(p+(wave-0.36)*0.51*sin(.pi*p))
            travel = smooth(p+(wave-0.45)*0.46*sin(.pi*p))
        case .scale,.system: pinch = p;travel = p
        }
        let start = mix(v ? source.minX:source.minY,v ? destination.minX:destination.minY,p)
        let length = mix(v ? source.width:source.height,v ? destination.width:destination.height,p)
        let axis = start+length*along
        let span = mix(v ? source.height:source.width,v ? destination.height:destination.width,pinch)
        let center = mix(v ? source.midY:source.midX,v ? destination.midY:destination.midX,travel)
        func point(_ pos:CGFloat) -> CGPoint { v ? CGPoint(x:axis,y:pos):CGPoint(x:pos,y:axis) }
        return Section(first:point(center-span/2),second:point(center+span/2))
    }

    // Two triangles share a diagonal. Adjacent strips share identical end
    // points and texture coordinates, including at fractional display scales.
    func triangles(_ index:Int) -> (Triangle,Triangle) {
        let v = edge.vertical, n = CGFloat(count)
        let here = section(index), next = section(index+1)
        func triangle(_ corner:CGPoint,_ across:CGPoint,_ forward:CGPoint,reverse:Bool) -> Triangle {
            let k:CGFloat = reverse ? -1:1
            let dx = (across.x-corner.x)*k, dy = (across.y-corner.y)*k
            let sx = (forward.x-corner.x)*k, sy = (forward.y-corner.y)*k
            let offset = CGFloat(index)+(reverse ? 1:0)
            let x = corner.x-sx*offset-(reverse ? dx:0)
            let y = corner.y-sy*offset-(reverse ? dy:0)
            return Triangle(a:corner,b:across,c:forward,
                            transform:CGAffineTransform(a:v ? sx*n:dx,b:v ? sy*n:dy,c:v ? dx:sx*n,d:v ? dy:sy*n,tx:x,ty:y))
        }
        return (triangle(here.first,here.second,next.first,reverse:false),
                triangle(next.second,next.first,here.second,reverse:true))
    }
    static func screen(for item:CGRect,in displays:[CGRect]) -> Int? {
        var best:CGFloat = 0
        var choice:Int?
        for (i,frame) in displays.enumerated() {
            let overlap = frame.intersection(item)
            let size = overlap.isNull ? 0:overlap.width*overlap.height
            if size > best { best = size;choice = i }
        }
        return choice
    }
    static func target(_ anchor:CGRect,edge:DockEdge) -> CGRect {
        let side = min(anchor.width,anchor.height,64)
        return CGRect(x:anchor.midX-side/2,y:anchor.midY-side/2,width:side,height:side)
    }
}
