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

    /// The join fills the padded shoulder canvas. Other styles place the
    /// material on the card itself and only animate that finished surface.
    func lensSource(previewTray:CGRect? = nil) -> DockLensSource {
        let region = style == .liquid ? outer:frame
        if let previewTray { return .backdrop(.preview(region,above:previewTray)) }
        return .panel(region,tray:tray)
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
    var openBase = false
    var overlap:CGFloat = 0

    struct Geometry {
        let box: CGRect
        let r: CGFloat
        let l: CGFloat
        let t: CGFloat
    }

    var geometry: Geometry? {
        let vertical = opening.edge.vertical
        let box = sample.box(span:vertical ? opening.frame.height:opening.frame.width,
                             depth:vertical ? opening.frame.width:opening.frame.height,
                             focus:opening.focus,margin:DockOpening.padding)
        guard box.height > 0,box.width > 0 else { return nil }
        let r = min(radius,box.height*0.49,box.width*0.45)
        let l = min(r,min(19,max(-r,box.minX-opening.room.lowerBound)))
        let t = min(r,min(19,max(-r,opening.room.upperBound-box.maxX)))
        return Geometry(box:box,r:r,l:l,t:t)
    }

    func path(in rect:CGRect) -> Path { path(in:rect,extensionDepth:0) }

    func path(in rect:CGRect,extensionDepth:CGFloat) -> Path {
        guard let g = geometry else { return Path() }
        // A short, rising lens cannot fit both turns yet. Give it room
        // beyond the clip until the face is tall enough for the full flare.
        let spread = extensionDepth > 0 ? min(18,max(0,70-g.box.height)*0.5):0
        let a = g.box.minX-spread, b = g.box.maxX+spread, y = g.box.minY
        // The native lens flares a little earlier than the visible mask.
        // Both sides run past the shoulders before closing outside the
        // panel, so neither a vertical edge nor a lower lip can show.
        let contact = g.box.maxY-min(overlap,g.box.height*0.25)
        let r = g.r
        let z = extensionDepth > 0 ? max(y+2*r,contact-18):contact
        let l = extensionDepth > 0 ? min(r,24):g.l
        let t = extensionDepth > 0 ? min(r,24):g.t
        // Quarter circles, using the same radii as the Metal contour.
        let k:CGFloat = 0.552285
        let control = r*(1-k)
        var p = Path()
        p.move(to:.init(x:a-l,y:z))
        p.addCurve(to:.init(x:a,y:z-abs(l)),control1:.init(x:a-l*(1-k),y:z),control2:.init(x:a,y:z-abs(l)*(1-k)))
        p.addLine(to:.init(x:a,y:y+r))
        p.addCurve(to:.init(x:a+r,y:y),control1:.init(x:a,y:y+control),control2:.init(x:a+control,y:y))
        p.addLine(to:.init(x:b-r,y:y))
        p.addCurve(to:.init(x:b,y:y+r),control1:.init(x:b-control,y:y),control2:.init(x:b,y:y+control))
        p.addLine(to:.init(x:b,y:z-abs(t)))
        p.addCurve(to:.init(x:b+t,y:z),control1:.init(x:b,y:z-abs(t)*(1-k)),control2:.init(x:b+t*(1-k),y:z))
        if extensionDepth > 0 {
            p.addLine(to:.init(x:b+t+24,y:z))
            p.addLine(to:.init(x:b+t+24,y:z+extensionDepth))
            p.addLine(to:.init(x:a-l-24,y:z+extensionDepth))
            p.addLine(to:.init(x:a-l-24,y:z))
            p.closeSubpath()
        } else if !openBase {
            if z < g.box.maxY {
                p.addLine(to:.init(x:b+t,y:g.box.maxY))
                p.addLine(to:.init(x:a-l,y:g.box.maxY))
            }
            p.closeSubpath()
        }
        switch opening.edge {
        case .bottom: return p.offsetBy(dx:rect.minX,dy:rect.minY)
        case .left: return p.applying(.init(a:0,b:1,c:-1,d:0,tx:rect.maxX,ty:rect.minY))
        case .right: return p.applying(.init(a:0,b:1,c:1,d:0,tx:rect.minX,ty:rect.minY))
        }
    }
}

/// Close the lens past the contact so its lower rim is never inside the popup.
struct DockFlyoutLens:View {
    let theme:DockTheme
    let shoulder:DockShoulder
    private let extra:CGFloat = 52

    private var bounds:CGRect {
        var size = shoulder.opening.outer.size
        if shoulder.opening.edge.vertical { size.width += extra }
        else { size.height += extra }
        return CGRect(origin:.zero,size:size)
    }

    // Keep the original one-piece lens as the compact and compatibility path.
    var material:DockMaterial<Path> {
        DockMaterial(theme:theme,shape:shoulder.path(in:bounds,extensionDepth:extra))
    }

    var body:some View {
        let edge = shoulder.opening.edge
        let size = shoulder.opening.outer.size
        let rect = bounds
        let pad = DockOpening.padding
        let origin = CGPoint(x:edge == .left ? extra:pad,y:pad)
        let card = CGRect(origin:origin,size:shoulder.opening.frame.size)
        DockPopupLens(card:card,edge:edge,material:material)
            .frame(width:rect.width,height:rect.height)
            .offset(x:edge == .left ? -extra:0)
            .frame(width:size.width,height:size.height,alignment:.topLeading)
    }
}

struct DockFlyoutGlass:View {
    let theme:DockTheme
    let join:DockJoin
    @Environment(\.accessibilityReduceTransparency) private var solid

    // Carry the Dock's lighting direction across the bend. The endpoints
    // are in the flyout's coordinate space, independent of its rise.
    private var plate:CGRect {
        let frame = join.opening.outer
        return CGRect(x:(join.tray.minX-frame.minX)/frame.width,
                      y:(frame.maxY-join.tray.maxY)/frame.height,
                      width:join.tray.width/frame.width,height:join.tray.height/frame.height)
    }

    // Feather only the coating where the two window shadows meet. Leave
    // the live lens, the shoulder outline and the content at full strength.
    private func coatingMask(_ shape:DockShoulder) -> some View {
        let edge = join.opening.edge
        let frame = join.opening.outer
        let depth = max(1,edge.vertical ? frame.width:frame.height)
        let seam = max(0,1-shape.overlap/depth)
        let start:UnitPoint = edge == .bottom ? .top : edge == .left ? .trailing:.leading
        let end:UnitPoint = edge == .bottom ? .bottom : edge == .left ? .leading:.trailing
        let fade = theme.optical && !solid ? 0.07:0
        return LinearGradient(stops:[
            .init(color:.white,location:max(0,seam-4/depth)),
            .init(color:.white.opacity(1-fade),location:seam)
        ],startPoint:start,endPoint:end)
    }

    // Keep one Metal request for the final popup. While the spring overshoots,
    // its painted rim must follow the same carrier as the native lens.
    private func filmFrame(_ shape:DockShoulder) -> CGRect {
        let opening = shape.opening
        let size = opening.outer.size
        let bounds = CGRect(origin:.zero,size:size)
        guard let g = shape.geometry else { return bounds }
        let vertical = opening.edge.vertical
        let span = vertical ? opening.frame.height:opening.frame.width
        let height = vertical ? opening.frame.width:opening.frame.height
        let sx = g.box.width/max(1,span)
        let sy = g.box.height/max(1,height)
        let along = g.box.minX-DockOpening.padding*sx
        let depth = (height+DockOpening.padding)*sy
        let length = (span+2*DockOpening.padding)*sx
        switch opening.edge {
        case .bottom: return CGRect(x:along,y:size.height-depth,width:length,height:depth)
        case .left: return CGRect(x:0,y:along,width:depth,height:length)
        case .right: return CGRect(x:size.width-depth,y:along,width:depth,height:length)
        }
    }

    // Do not cast the flyout's shadow into the one-point window overlap.
    private func shadowBounds(_ shape:DockShoulder) -> Path {
        var bounds = CGRect(origin:.zero,size:join.opening.outer.size)
        switch join.opening.edge {
        case .bottom: bounds.size.height -= shape.overlap
        case .left: bounds.origin.x += shape.overlap; bounds.size.width -= shape.overlap
        case .right: bounds.size.width -= shape.overlap
        }
        return Path(bounds)
    }

    var body:some View {
        let shape = join.shoulder
        let frame = join.opening.outer
        let radius = theme.radius(min(join.tray.width,join.tray.height))
        var open = shape
        open.openBase = true
        return ZStack {
            ZStack {
                if !solid {
                    DockFlyoutLens(theme:theme,shoulder:shape)
                }
                DockSurfaceCoating(theme:theme,transparent:!solid,
                    source:.flyout(tray:join.tray,card:join.opening.frame,region:frame),radius:radius,lensFrame:filmFrame(shape))
                    .mask(coatingMask(shape))
            }
            .clipShape(open)
            DockCardRim(theme:theme,shape:open,plate:plate)
        }
        .frame(width:frame.width,height:frame.height)
        .shadow(color:.black.opacity(0.23),radius:5,y:2)
        .clipShape(shadowBounds(shape))
        .allowsHitTesting(false)
    }
}

/// Shared geometry for the rim opening and the moving shoulder.
struct DockJoin:Equatable {
    let opening:DockOpening
    let tray:CGRect
    let sample:DockRise
    // The nominal tray anchors the popup. The painted ground can extend
    // beyond either end while icons magnify or reorder, including on side Docks.
    private(set) var ground:CGRect
    var canvas:CGRect { ground.union(tray).union(opening.outer) }

    func painting(_ ground:CGRect?) -> Self {
        var value = self
        if let ground { value.ground = ground }
        return value
    }

    var shoulder:DockShoulder {
        let contact = tray.intersection(opening.frame)
        return DockShoulder(opening:opening,sample:sample,radius:26,
                            overlap:opening.edge.vertical ? contact.width:contact.height)
    }

    init?(_ opening:DockOpening,_ sample:DockRise) {
        guard opening.style == .liquid,let tray = opening.tray,!tray.isEmpty else { return nil }
        self.opening = opening
        self.tray = tray
        self.ground = tray
        self.sample = sample
    }

    func local(_ box:CGRect) -> CGRect {
        CGRect(x:box.minX-canvas.minX,y:canvas.maxY-box.maxY,width:box.width,height:box.height)
    }
    // Leave both ends of the outline in the Dock window. The split runs
    // through the flat interior, never through an antialiased outside edge.
    func cut(card:Bool) -> CGRect {
        let bar = local(tray)
        var rect = CGRect(origin:.zero,size:canvas.size).insetBy(dx:-9,dy:-9)
        switch opening.edge {
        case .bottom:
            let y = bar.minY-2
            if card { rect.size.height = y-rect.minY }
            else { rect.size.height = rect.maxY-y;rect.origin.y = y }
        case .left:
            let x = bar.maxX+2
            if card { rect.size.width = rect.maxX-x;rect.origin.x = x }
            else { rect.size.width = x-rect.minX }
        case .right:
            let x = bar.minX-2
            if card { rect.size.width = x-rect.minX }
            else { rect.size.width = rect.maxX-x;rect.origin.x = x }
        }
        return rect
    }
}

private struct DockJoinShape:Shape {
    let join:DockJoin
    let theme:DockTheme

    func path(in rect:CGRect) -> Path {
        let bar = join.local(join.ground).offsetBy(dx:rect.minX,dy:rect.minY)
        let edge = join.opening.edge
        let plate = DockContour(theme:theme,edge:edge,short:min(bar.width,bar.height),focus:0.5).path(in:bar)
        let frame = join.local(join.opening.outer).offsetBy(dx:rect.minX,dy:rect.minY)
        let card = join.shoulder.path(in:frame)
        return card.isEmpty ? plate:plate.union(card)
    }
}

private struct DockJoinSlice:Shape {
    let rect:CGRect
    func path(in bounds:CGRect) -> Path { Path(rect) }
}

/// Settings has no live background to refract. This texture is limited
/// to the synthetic artwork drawn inside its miniature Dock.
struct DockJoinedGlass:View {
    let join:DockJoin
    let theme:DockTheme
    let card:Bool
    var preview = false
    var ground:CGRect?
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body:some View {
        let layout = join.painting(ground)
        let canvas = layout.canvas
        let plate = layout.local(layout.ground)
        let popup = layout.local(join.opening.outer)
        let area = card ? popup:plate
        let shape = DockJoinShape(join:layout,theme:theme).path(in:CGRect(origin:.zero,size:canvas.size))
        // One stable request for both panels. Keep the artwork registered
        // through the neck while the two ends change independently.
        let source = DockLensSource.joined(tray:join.tray,card:join.opening.frame,preview:preview)
        let paint = layout.ground.union(join.opening.frame)
        let lens = layout.local(paint)
        let span = DockLensSpan(join.tray.union(join.opening.frame),painting:paint,vertical:join.opening.edge.vertical)
        let radius = theme.radius(min(join.tray.width,join.tray.height))
        ZStack {
            ZStack {
                DockSurfaceCoating(theme:theme,transparent:!solid,source:source,radius:radius,lensFrame:lens,span:span)
            }.clipShape(shape)
            DockCardRim(theme:theme,shape:shape)
        }
        .frame(width:canvas.width,height:canvas.height)
        .clipShape(DockJoinSlice(rect:layout.cut(card:card)))
        .offset(x:-area.minX,y:-area.minY)
        .frame(width:area.width,height:area.height,alignment:.topLeading)
        .allowsHitTesting(false)
    }
}

/// Only the outline observes animation samples. The app tiles, their
/// hit targets and both AppKit panels retain their usual frames and lifetime.
@MainActor
final class DockJoins:ObservableObject {
    static let shared = DockJoins()
    @Published private(set) var active:[UUID:DockJoin] = [:]
    func set(_ join:DockJoin?,for id:UUID) {
        if active[id] != join { active[id] = join }
    }
    func current(_ tray:CGRect,edge:DockEdge) -> DockJoin? {
        active.values.filter { $0.tray == tray && $0.opening.edge == edge }
            .max { $0.sample.face * $0.opening.frame.width * $0.opening.frame.height <
                   $1.sample.face * $1.opening.frame.width * $1.opening.frame.height }
    }
}

private final class DockJoinLifetime:ObservableObject {
    let id = UUID()
    deinit {
        // Closing an AppKit panel can discard its hosting tree immediately.
        let token = id
        Task { @MainActor in DockJoins.shared.set(nil,for:token) }
    }
}

private struct DockJoinPublisher:View {
    let join:DockJoin
    @StateObject private var lifetime = DockJoinLifetime()
    var body:some View {
        Color.clear
            .onChange(of:join,initial:true) { _,next in DockJoins.shared.set(next,for:lifetime.id) }
            .onDisappear { DockJoins.shared.set(nil,for:lifetime.id) }
            .allowsHitTesting(false)
    }
}

struct DockTrayAnchor:Equatable {
    let tray:CGRect
    let edge:DockEdge
    let start:CGFloat

    func gap(_ join:DockJoin,in size:CGSize) -> CGRect? {
        guard join.tray == tray,join.opening.edge == edge,join.sample.face > 0,
              let g = join.shoulder.geometry else { return nil }
        let outer = join.opening.outer
        let offset = (edge.vertical ? tray.maxY-outer.maxY:outer.minX-tray.minX)-start
        let a = offset+g.box.minX-g.l, b = offset+g.box.maxX+g.t
        guard b > a else { return nil }
        switch edge {
        case .bottom: return CGRect(x:a,y:-3,width:b-a,height:6)
        case .left: return CGRect(x:size.width-3,y:a,width:6,height:b-a)
        case .right: return CGRect(x:-3,y:a,width:6,height:b-a)
        }
    }
    /// Project a gradient inward from the same moving contact for both
    /// the system lens and its decorative rim.
    func band(_ gap:CGRect,in size:CGSize,depth:CGFloat) -> (CGRect,CGPoint,CGPoint) {
        switch edge {
        case .bottom:
            return (CGRect(x:gap.minX,y:0,width:gap.width,height:depth),.zero,CGPoint(x:0,y:depth))
        case .left:
            return (CGRect(x:size.width-depth,y:gap.minY,width:depth,height:gap.height),
                    CGPoint(x:size.width,y:0),CGPoint(x:size.width-depth,y:0))
        case .right:
            return (CGRect(x:0,y:gap.minY,width:depth,height:gap.height),.zero,CGPoint(x:depth,y:0))
        }
    }
}

/// The system lens has its own specular edge underneath the painted bevel.
/// Soften just the exposed highlight inside the moving contact. The mask
/// stays opaque on the rest of the Dock, including its outer corners.
struct DockContactMask:View {
    let anchor:DockTrayAnchor
    @ObservedObject private var joins = DockJoins.shared

    private static let falloff = Gradient(stops:[
        .init(color:.white.opacity(0.70),location:0.04),
        .init(color:.white.opacity(0.56),location:0.125),
        .init(color:.white.opacity(0.35),location:0.21),
        .init(color:.white.opacity(0.14),location:0.46),
        .init(color:.white.opacity(0.04),location:0.71),
        .init(color:.clear,location:1)
    ])

    var body:some View {
        Canvas { context,size in
            context.fill(Path(CGRect(origin:.zero,size:size)),with:.color(.white))
            context.blendMode = .destinationOut
            for join in joins.active.values {
                guard let gap = anchor.gap(join,in:size) else { continue }
                let (rect,start,end) = anchor.band(gap,in:size,depth:6)
                context.fill(Path(rect),with:.linearGradient(Self.falloff,startPoint:start,endPoint:end))
            }
        }
    }
}

/// Erase the decorative highlight on the wallpaper film under an opening.
struct DockTrayBevel:View {
    let theme:DockTheme
    let anchor:DockTrayAnchor
    @ObservedObject private var joins = DockJoins.shared
    @Environment(\.colorScheme) private var scheme

    var body:some View {
        let tint = DockGlassTone.shared.color(anchor.tray,theme,scheme == .dark)
        Canvas { context,size in
            for join in joins.active.values {
                guard let gap = anchor.gap(join,in:size) else { continue }
                let depth = min(18,min(size.width,size.height)*0.45)
                let (rect,a,b) = anchor.band(gap,in:size,depth:depth)
                let colors = Gradient(stops:[.init(color:tint,location:0),.init(color:tint,location:0.48),
                                             .init(color:tint.opacity(0),location:1)])
                // Fade along the tangent at both ends of the opening so
                // the bevel follows the curve instead of ending abruptly.
                let vertical = anchor.edge.vertical
                let fade = min(0.5,10/(vertical ? rect.height:rect.width))
                let ramp = Gradient(stops:[.init(color:.clear,location:0),.init(color:.white,location:fade),
                                           .init(color:.white,location:1-fade),.init(color:.clear,location:1)])
                context.drawLayer { layer in
                    layer.fill(Path(rect),with:.linearGradient(colors,startPoint:a,endPoint:b))
                    layer.blendMode = .destinationIn
                    layer.fill(Path(rect),with:.linearGradient(ramp,startPoint:rect.origin,
                        endPoint:CGPoint(x:vertical ? rect.minX:rect.maxX,y:vertical ? rect.maxY:rect.minY)))
                }
            }
        }
    }
}

struct DockTrayRim:View {
    let theme:DockTheme
    let shape:DockContour
    let anchor:DockTrayAnchor
    @ObservedObject private var joins = DockJoins.shared

    var body:some View {
        GeometryReader { proxy in
            DockCardRim(theme:theme,shape:shape)
                .clipShape(visibleRim(proxy.size))
        }
        .allowsHitTesting(false)
    }

    private func visibleRim(_ size:CGSize) -> Path {
        var rim = Path(CGRect(origin:.zero,size:size).insetBy(dx:-4,dy:-4))
        for join in joins.active.values {
            if let gap = anchor.gap(join,in:size) { rim = rim.subtracting(Path(gap)) }
        }
        return rim
    }
}

struct DockExtrusion:AnimatableModifier {
    let opening:DockOpening
    let theme:DockTheme
    let reduced:Bool
    let closing:Bool
    var progress:CGFloat
    var previewTray:CGRect?
    @Environment(\.accessibilityReduceTransparency) private var solid
    var animatableData:CGFloat { get { progress } set { progress = newValue } }

    func body(content:Content) -> some View {
        let sample = DockRise(progress,reduced:reduced,closing:closing)
        let radius:CGFloat = theme.pixel ? 9:26
        let shape = DockShoulder(opening:opening,sample:sample,radius:radius)
        let rimShape = DockShoulder(opening:opening,sample:sample,radius:radius,openBase:true)
        let vertical = opening.edge.vertical
        let w = opening.frame.width,h = opening.frame.height
        let dx = vertical ? (opening.edge == .left ? -1.0:1.0)*(1-sample.along)*w:0
        let dy = vertical ? 0:(1-sample.along)*h
        let m = DockOpening.padding
        let outer = opening.outer.size
        let glass = theme.translucent && !solid
        ZStack(alignment:.topLeading) {
            if theme.translucent,let join = DockJoin(opening,sample) {
                if previewTray != nil {
                    DockJoinedGlass(join:join,theme:theme,card:true,preview:true)
                } else {
                    DockJoinPublisher(join:join)
                    if sample.face > 0 {
                        DockFlyoutGlass(theme:theme,join:join)
                    }
                }
            } else if sample.face > 0 || (glass && theme.optical) {
                if !glass {
                    shape.fill(theme == .rain || theme == .sunset ? theme.frameColor.opacity(0.32):.black.opacity(0.22))
                        .blur(radius:8)
                        .opacity(sample.face)
                }
                ZStack {
                    if glass && previewTray == nil {
                        DockFlyoutLens(theme:theme,shoulder:shape).clipShape(shape)
                    }
                    DockCardTint(theme:theme,shape:shape,source:opening.lensSource(previewTray:previewTray))
                    DockCardRim(theme:theme,shape:rimShape)
                }
                .opacity(sample.face)
                .allowsHitTesting(false)
            }
            content.frame(width:w,height:h)
                .offset(x:(opening.edge == .left ? 0:m)+dx,y:m+dy)
                .opacity(sample.ink)
                .allowsHitTesting(sample.ink > 0.98)
                .frame(width:outer.width,height:outer.height,alignment:.topLeading)
                .clipShape(shape)
        }
        .frame(width:outer.width,height:outer.height)
        .contentShape(shape)
    }
}
