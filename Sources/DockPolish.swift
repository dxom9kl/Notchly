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
struct DockMaterial<S: Shape>: View {
    let theme: DockTheme
    let shape: S
    init(theme: DockTheme, shape: S) {
        self.theme = theme
        self.shape = shape
    }
    init(theme: DockTheme, radius: CGFloat) where S == RoundedRectangle {
        self.theme = theme
        self.shape = RoundedRectangle(cornerRadius: radius, style: theme.optical ? .circular : .continuous)
    }
    static func clearVariant(_ theme: DockTheme) -> Bool {
        theme == .clear || theme == .spectrum || theme == .aurora || theme == .dew
    }
    static func usesNativeGlass(_ theme: DockTheme) -> Bool {
        theme == .glass || theme.optical || theme == .dew || theme == .mist
    }
    var body: some View {
        if #available(macOS 26, *), Self.usesNativeGlass(theme) {
            let variant: Glass = Self.clearVariant(theme) ? .clear : .regular
            #if NOTCHLY_TEST_FIXTURES
            if let rounded = shape as? RoundedRectangle {
                rounded.fill(.clear).glassEffect(variant, in: rounded)
            } else {
                shape.fill(.clear)
            }
            #else
            shape.fill(.clear).glassEffect(variant, in: shape)
            #endif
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
    var popupCorner:CGFloat { pixel ? 10:24 }
    func popupRim(in plate:CGRect) -> LinearGradient {
        if optical || self == .dew {
            let peak = self == .prism ? 0.94:0.86
            return LinearGradient(stops:[
                .init(color:.white.opacity(peak),location:0),
                .init(color:.white.opacity(0.32),location:0.36),
                .init(color:.white.opacity(0.12),location:0.72),
                .init(color:.white.opacity(0.24),location:1)
            ],startPoint:.init(x:plate.minX+0.34*plate.width,y:plate.minY),
              endPoint:.init(x:plate.minX+0.66*plate.width,y:plate.maxY))
        }
        if self == .ghoul {
            return LinearGradient(colors:[.white.opacity(0.48),Color(white:0.18),accent.opacity(0.75)],
                                  startPoint:.top,endPoint:.bottom)
        }
        if self == .sunset || self == .rain {
            return LinearGradient(colors:[frameColor.opacity(0.90),frameColor.opacity(0.34),frameColor.opacity(0.70)],
                                  startPoint:.topLeading,endPoint:.bottomTrailing)
        }
        return LinearGradient(colors:[frameColor.opacity(0.75),.white.opacity(bright ? 0.42:0.08),frameColor.opacity(0.38)],
                              startPoint:.topLeading,endPoint:.bottomTrailing)
    }
}

struct DockCardRim<S: Shape>: View {
    let theme:DockTheme
    let shape:S
    var plate = CGRect(x:0,y:0,width:1,height:1)
    @Environment(\.colorSchemeContrast) private var contrast
    var body:some View {
        ZStack {
            if contrast == .increased {
                shape.stroke(.black.opacity(0.88),lineWidth:3)
                shape.stroke(.white.opacity(0.93),lineWidth:1.4)
            } else {
                if theme.optical || theme == .dew || theme == .mist {
                    shape.stroke(.black.opacity(0.26),lineWidth:0.6)
                }
                shape.stroke(theme.popupRim(in:plate),lineWidth:theme.line)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Clip the fill once. Only DockCardRim draws an outline. A wide stroke
/// here also outlines the closed base where the notification meets the Dock.
struct DockCardTint<S: Shape>: View {
    let theme: DockTheme
    let shape: S
    var source:DockLensSource?
    var radius:CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let glass = theme.translucent && !solid
        ZStack {
            DockSurfaceCoating(theme:theme,transparent:glass,source:source,radius:radius)
            if !glass && theme.scenic && !theme.bright && theme != .ghoul {
                Color.black.opacity(0.42)
            } else if !theme.bright && !theme.translucent {
                LinearGradient(colors:[theme.frameColor.opacity(0.09),.clear,.clear],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
            }
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

/// A single material, shaped either to the moving shoulder or to a floating card.
/// Keep the tint independent of animation progress so the join stays translucent.
struct DockCardMaterial<S: Shape>:View {
    let theme:DockTheme
    let shape:S
    var source:DockLensSource?
    var radius:CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var solid

    init(theme:DockTheme,shape:S) {
        self.theme = theme
        self.shape = shape
    }
    init(theme:DockTheme,corner:CGFloat,source:DockLensSource? = nil) where S == RoundedRectangle {
        self.theme = theme
        self.source = source
        self.radius = corner
        self.shape = RoundedRectangle(cornerRadius:corner,style:theme.optical ? .circular:.continuous)
    }

    var body:some View {
        let glass = theme.translucent && !solid
        ZStack {
            if glass && source?.sample != true {
                let material = DockMaterial(theme:theme,shape:shape)
                if case let .panel(frame,tray?) = source {
                    let edge:DockEdge = tray.height > tray.width ? (tray.midX < frame.midX ? .left:.right):.bottom
                    DockPopupLens(card:CGRect(origin:.zero,size:frame.size),edge:edge,material:material)
                        .frame(width:frame.width,height:frame.height)
                        .clipShape(shape)
                } else {
                    material
                }
            }
            DockCardTint(theme:theme,shape:shape,source:source,radius:radius)
        }
        .allowsHitTesting(false)
    }
}

struct DockCardFinish: View {
    let theme:DockTheme
    let corner:CGFloat
    var source:DockLensSource?
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:corner,style:theme.optical ? .circular:.continuous)
        DockCardMaterial(theme:theme,corner:corner,source:source)
            .overlay { DockCardRim(theme:theme,shape:shape) }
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
    @Environment(\.dockPopupTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    var animatableData:CGFloat { get { progress } set { progress = newValue } }
    func body(content:Content) -> some View {
        let sample = DockMotionSample(progress,opening,reduce:reduced)
        let nativeGlass = !solid && (theme.map(DockMaterial<RoundedRectangle>.usesNativeGlass) ?? false)
        // Keep one view identity from takeoff to landing; swapping branches
        // would discard the lens texture and restart its task twice per flight.
        content.clipShape(RoundedRectangle(cornerRadius:corner+sample.rounding,style:theme?.optical == true ? .circular:.continuous))
        .shadow(color:.black.opacity(nativeGlass ? 0:0.26),radius:nativeGlass ? 0:10,y:nativeGlass ? 0:4)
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
