import SwiftUI

/// Small details that distinguish the material families, kept outside the icon
/// drawing so Finder and custom artwork use the same lens and lift.
struct DockCellSurface: View {
    let theme: DockTheme
    let active: Bool
    let hot: Bool
    let side: CGFloat
    let animated:Bool
    private var shape: RoundedRectangle { .init(cornerRadius:side*0.27,style:.continuous) }

    @ViewBuilder var body: some View {
        switch theme {
        case .tiles:
            shape.fill(.white.opacity(active ? 0.165:hot ? 0.14:0.075))
                .overlay(shape.strokeBorder(.white.opacity(0.085),lineWidth:0.7))
                .padding(-1)
        case .dew:
            let selected = active || hot
            Circle()
                .fill(RadialGradient(colors:[.white.opacity(0.07),.white.opacity(0.16),.white.opacity(0.30),.white.opacity(0.09)],center:.init(x:0.46,y:0.5),startRadius:0,endRadius:side*0.57))
                .overlay(Circle().stroke(LinearGradient(colors:[.white,.white.opacity(0.14),.white.opacity(0.8)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1))
                .overlay(alignment:.topLeading) {
                    Ellipse().fill(.white.opacity(0.44)).frame(width:side*0.34,height:side*0.105)
                        .rotationEffect(.degrees(-28)).offset(x:side*0.1,y:side*0.14).blur(radius:0.7)
                }.scaleEffect(selected ? 1.06:0.73)
                .opacity(selected ? 1:0)
                .animation(animated ? .spring(response:0.28,dampingFraction:0.66):nil,value:selected)
        case .stereo:
            shape.fill(LinearGradient(colors:[.black.opacity(0.12),.white.opacity(0.22)],startPoint:.top,endPoint:.bottom))
                .overlay(shape.strokeBorder(.black.opacity(0.12),lineWidth:0.5))
                .padding(side*0.04)
        case .aurora,.spectrum:
            if active || hot {
                Ellipse().fill(theme.accent.opacity(0.44)).blur(radius:side*0.25)
            }
        case .mist:
            shape.fill(.white.opacity(hot || active ? 0.19:0.07)).padding(-1)
        case .pixelNight,.meadow:
            if active || hot {
                Rectangle().stroke(theme.accent.opacity(0.88),style:StrokeStyle(lineWidth:1.7,dash:[side*0.25,side*0.5,side*0.25]))
                    .padding(side*0.02)
            }
        default: EmptyView()
        }
    }
}

/// Native refractive materials are available starting with macOS 26. The fallback
/// retains real background blur and uses the same contour and edge sheen.
struct DockMaterial: View {
    let theme:DockTheme
    let radius:CGFloat
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        if #available(macOS 26,*),theme == .glass || theme == .clear || theme == .prism {
            Color.clear.glassEffect(theme == .clear ? .clear:.regular,in:shape)
        } else {
            DockBlur().clipShape(shape)
        }
    }
}

struct DockCardFinish: View {
    let theme:DockTheme
    let corner:CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:corner,style:.continuous)
        let neutral = theme == .glass || theme == .clear
        ZStack {
            if !solid && theme.translucent { DockMaterial(theme:theme,radius:corner) }
            if neutral {
                Color(dock:0x1e1d24).opacity(solid ? 1:theme == .clear ? 0.54:0.73)
            } else {
                LinearGradient(colors:theme.colors,startPoint:.topLeading,endPoint:.bottomTrailing)
                    .opacity(solid || !theme.translucent ? 1:0.90)
                if !theme.bright { Color.black.opacity(theme.scenic ? 0.46:0.16) }
            }
            LinearGradient(stops:[.init(color:theme.frameColor.opacity(0.13),location:0),
                                  .init(color:.clear,location:0.48),.init(color:.clear,location:1)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
        }.clipShape(shape).overlay {
            shape.strokeBorder(LinearGradient(colors:[theme.frameColor.opacity(0.76),.white.opacity(0.08),
                                                     theme.frameColor.opacity(0.38)],startPoint:.topLeading,endPoint:.bottomTrailing),
                               lineWidth:theme.pixel ? 2:0.85)
        }
        .allowsHitTesting(false)
    }
}

/// The small pointer always lands on the same physical app icon even when the
/// popover shifts near a display edge. Coordinates are relative to the surface.
struct DockCallout: Shape {
    var fraction: CGFloat
    let edge:DockEdge
    var animatableData:CGFloat { get { fraction } set { fraction = newValue } }
    func path(in rect:CGRect) -> Path {
        let d = edge.vertical ? rect.height:rect.width
        let a = min(d-19,max(19,fraction*d))
        func point(_ along:CGFloat,_ distance:CGFloat) -> CGPoint {
            switch edge {
            case .bottom: return .init(x:a+along,y:rect.maxY+distance)
            case .left: return .init(x:-distance,y:a+along)
            case .right: return .init(x:rect.maxX+distance,y:a+along)
            }
        }
        var p = Path()
        p.move(to:point(-13,-1))
        p.addCurve(to:point(-1.5,8),control1:point(-8,-1),control2:point(-6,4))
        p.addQuadCurve(to:point(1.5,8),control:point(0,9.4))
        p.addCurve(to:point(13,-1),control1:point(6,4),control2:point(8,-1))
        p.closeSubpath()
        return p
    }
}

struct DockMotionSample:Equatable {
    let x,y,dx,dy,opacity,rounding:CGFloat
    init(_ progress:CGFloat,_ anchor:DockOpening,reduce:Bool) {
        let p = max(0,min(1.12,progress))
        let f = min(1,p)
        let liquid = anchor.style == .liquid
        let flat = anchor.style == .floating
        let ripple = liquid ? sin(.pi*f):0
        let side = flat ? 0.975:liquid ? 0.16:0.61
        let height = flat ? 0.975:liquid ? 0.26:0.69
        // The neck narrows first, then the broad face settles without moving
        // the origin. Never use a negative scale when cancelling mid-flight.
        let across = reduce ? 1:side + (1-side)*p-0.092*ripple
        let along = reduce ? 1:height+(1-height)*p+0.131*ripple
        x = anchor.edge.vertical ? along:across
        y = anchor.edge.vertical ? across:along
        let v = reduce ? 0:(flat ? 8:min(70,anchor.lift))*(1-p)*(1-f*0.63)
        dx = anchor.edge == .left ? -v:anchor.edge == .right ? v:0
        dy = anchor.edge.vertical ? 0:v
        opacity = reduce ? f:min(1,f*2.35)
        rounding = reduce ? 0:19*ripple
    }
}

struct DockFlyMotion: AnimatableModifier {
    let opening:DockOpening
    let reduced:Bool
    let corner:CGFloat
    var progress:CGFloat
    var animatableData:CGFloat { get { progress } set { progress = newValue } }
    func body(content:Content) -> some View {
        let sample = DockMotionSample(progress,opening,reduce:reduced)
        content
            .clipShape(RoundedRectangle(cornerRadius:corner+sample.rounding,style:.continuous))
            .shadow(color:.black.opacity(0.26),radius:10,y:4)
            .scaleEffect(x:sample.x,y:sample.y,anchor:opening.origin)
            .offset(x:sample.dx,y:sample.dy).opacity(sample.opacity)
    }
}

@MainActor
final class DockReveal:ObservableObject {
    @Published var open = false
    let style:DockPopupStyle
    let reduced:Bool
    init(_ style:DockPopupStyle,reduced:Bool) { self.style = style; self.reduced = reduced }
    func set(_ open:Bool) {
        let anim:Animation
        if reduced { anim = .easeOut(duration:open ? 0.095:0.075) }
        else if !open { anim = .easeInOut(duration:style == .liquid ? 0.19:0.14) }
        else {
            switch style {
            case .spring: anim = .spring(response:0.32,dampingFraction:0.81)
            case .liquid: anim = .spring(response:0.415,dampingFraction:0.71)
            case .floating: anim = .easeOut(duration:0.175)
            }
        }
        withAnimation(anim) { self.open = open }
    }
}
