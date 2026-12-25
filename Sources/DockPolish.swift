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
        case .ghoul:
            if active || hot {
                shape.fill(theme.accent.opacity(hot ? 0.35:0.16))
                    .shadow(color:theme.accent.opacity(hot ? 0.7:0.38),radius:side*0.15)
                    .padding(side*0.06)
            }
        case .tiles:
            shape.fill(.white.opacity(active ? 0.165:hot ? 0.14:0.075))
                .overlay(shape.strokeBorder(.white.opacity(0.085),lineWidth:0.7))
                .padding(-1)
        case .stereo:
            RoundedRectangle(cornerRadius:side*0.18,style:.continuous)
                .fill(LinearGradient(colors:[.white,Color(dock:0xe6e1d7)],startPoint:.top,endPoint:.bottom))
                .overlay(RoundedRectangle(cornerRadius:side*0.18).strokeBorder(.white.opacity(0.8),lineWidth:1))
                .shadow(color:.black.opacity(0.5),radius:1,y:1)
        case .railway:
            shape.fill(Color(dock:0xffefd4)).shadow(color:.black.opacity(0.22),radius:1,y:1)
        case .dew,.aurora,.spectrum,.mist:
            EmptyView()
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
        if #available(macOS 26,*),theme == .glass || theme.optical || theme == .dew || theme == .mist {
            Color.clear.glassEffect(theme == .clear || theme == .spectrum || theme == .aurora || theme == .dew || theme == .mist ? .clear:.regular,in:shape)
        } else {
            DockBlur().clipShape(shape)
        }
    }
}

private struct DockPopupThemeKey: EnvironmentKey {
    static let defaultValue:DockTheme? = nil
}

extension EnvironmentValues {
    var dockPopupTheme: DockTheme? {
        get { self[DockPopupThemeKey.self] }
        set { self[DockPopupThemeKey.self] = newValue }
    }
}

extension DockTheme {
    var popupCorner:CGFloat { pixel ? 10:21 }
    var popupRim:LinearGradient {
        let stops:[Color]
        switch self {
        case .spectrum,.aurora,.prism:
            stops = [.white.opacity(0.77),.cyan.opacity(0.31),.white.opacity(0.09),.pink.opacity(0.32)]
        case .ghoul:
            stops = [.white.opacity(0.36),.white.opacity(0.07),accent.opacity(0.55)]
        default:
            stops = [frameColor.opacity(0.75),.white.opacity(0.08),frameColor.opacity(0.38)]
        }
        return LinearGradient(colors:stops,startPoint:.topLeading,endPoint:.bottomTrailing)
    }
}

/// A single material, clipped either to the moving shoulder or to a floating card.
/// Keep the tint independent of animation progress so the join stays translucent.
struct DockCardMaterial:View {
    let theme:DockTheme
    let corner:CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    var body:some View {
        let glass = theme.translucent && !solid
        ZStack {
            if glass { DockMaterial(theme:theme,radius:corner) }
            LinearGradient(colors:theme.colors,startPoint:.topLeading,endPoint:.bottomTrailing)
                .opacity(glass ? theme.density:1)
            if glass {
                if theme == .spectrum || theme == .aurora {
                    LinearGradient(colors:[.indigo,.pink,.orange,.mint,.cyan,.indigo],
                                   startPoint:.topLeading,endPoint:.bottomTrailing)
                        .opacity(theme == .spectrum ? 0.21:0.11)
                }
                Color(dock:0x111124).opacity(contrast == .increased ? 0.56:theme.optical ? 0.17:0.21)
            } else if theme.scenic && !theme.bright {
                Color.black.opacity(0.42)
            }
            LinearGradient(colors:[theme.frameColor.opacity(0.10),.clear,.clear],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
        }
        .allowsHitTesting(false)
    }
}

struct DockCardFinish: View {
    let theme:DockTheme
    let corner:CGFloat
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:corner,style:.continuous)
        DockCardMaterial(theme:theme,corner:corner)
            .clipShape(shape)
            .overlay { shape.strokeBorder(theme.popupRim,lineWidth:theme.line) }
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
    @Published var theme:DockTheme?
    private(set) var closing = false
    private var began: TimeInterval?
    let style:DockPopupStyle
    let reduced:Bool
    init(_ style:DockPopupStyle,reduced:Bool) { self.style = style; self.reduced = reduced }
    func set(_ open:Bool) {
        guard open != self.open else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let fraction = began.map { max(0,min(1,(now-$0)/DockRise.duration)) } ?? 1
        if open { began = now }
        // Reversing a partially open card on the closing curve would change
        // its size in one frame. Retrace the outgoing arc until fully settled.
        closing = !open && fraction >= 1
        let anim:Animation
        if reduced { anim = .easeOut(duration:open ? 0.095:0.075) }
        else if !open { anim = style == .liquid ? .linear(duration:DockRise.collapse*max(0.15,fraction)):.easeInOut(duration:0.14) }
        else {
            switch style {
            case .spring: anim = .spring(response:0.32,dampingFraction:0.81)
            case .liquid: anim = .linear(duration:DockRise.duration)
            case .floating: anim = .easeOut(duration:0.175)
            }
        }
        withAnimation(anim) { self.open = open }
    }
}
