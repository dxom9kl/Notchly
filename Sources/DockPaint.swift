import SwiftUI
import AppKit

extension Color {
    init(dock hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// White on the dark cards of the Dock and dark on the light ones of Hi-Fi and Train.
struct CardInk:ShapeStyle {
    func resolve(in environment:EnvironmentValues) -> Color {
        environment.colorScheme == .light ? Color(dock:0x1b2235):.white
    }
}

extension DockTheme {
    var bright: Bool { self == .stereo || self == .railway }
    var optical: Bool { [.aurora,.clear,.frost,.prism,.spectrum].contains(self) }
    var foreground: Color { bright || self == .meadow ? Color(dock: 0x1b2235) : .white }
    /// Hi-Fi has light keys on a dark plate, so what stands on the plate itself is white.
    var plateInk:Color { self == .stereo ? .white:foreground }
    var paper:Bool { self == .coffee || self == .winter }
    var tileInk:Color { paper ? Color(dock:0x4c3326):self == .meadow ? .white:foreground }
    var tileColor:Color {
        switch self {
        case .winter,.coffee:Color(dock:0xffebce)
        case .meadow:Color(dock:0x513824)
        case .pixelNight:Color(dock:0x140f2e)
        case .sunset:Color(dock:0x291534).opacity(0.87)
        case .rain:Color(dock:0x0e1021).opacity(0.94)
        case .reef:Color(dock:0x044458).opacity(0.71)
        case .railway,.stereo:.clear
        default:foreground.opacity(0.095)
        }
    }
    var accent: Color { Color(dock:accentRGB) }
    var accentRGB:UInt32 {
        let rgb: UInt32
        switch self {
        case .tiles: rgb = 0xfb6947
        case .stereo: rgb = 0xff9847
        case .graphite: rgb = 0xcdcdd4
        case .sunset: rgb = 0x5becfa
        case .coffee,.winter,.pixelNight: rgb = 0xffb55d
        case .rain: rgb = 0xe1fb5a
        case .meadow: rgb = 0xef6253
        case .railway: rgb = 0x419850
        case .ghoul: rgb = 0xff203c
        default: rgb = 0xffffff
        }
        return rgb
    }
    var colors: [Color] {
        let set: [UInt32]
        switch self {
        case .glass: set = [0x444449,0x36363a]
        case .midnight: set = [0x000000,0x000000]
        case .tiles: set = [0x202021,0x19191a]
        case .stereo: set = [0xfffdf9,0xb1aca5,0xeee9df]
        case .dew,.mist,.aurora,.clear,.spectrum,.prism: set = [0x413e48,0x323039]
        case .filament: set = [0x241f28,0x1e1920]
        case .graphite: set = [0x28292c,0x232427]
        case .frost: set = [0x55515b,0x413f49]
        case .coffee: set = [0x574039,0x332420]
        case .sunset: set = [0x311241,0x221436,0x351737]
        case .pixelNight: set = [0x1b1440,0x463168,0x1d1639]
        case .meadow: set = [0x51a2dd,0xb6e8ea,0x78b361]
        case .winter: set = [0x081b33,0x203757,0x38547e]
        case .rain: set = [0x0a0d26,0x211443,0x07101b]
        case .reef: set = [0x8fe1da,0x25a8b9,0x08798f]
        case .ghoul: set = [0x211e21,0x100f12,0x0a090b,0x220c11]
        case .railway: set = [0xf1d7b1,0xe2ba87,0xcfa470]
        }
        return set.map(Color.init(dock:))
    }
    var translucent: Bool { optical || [.glass,.dew,.mist,.filament].contains(self) }
    var density:Double {
        switch self {
        case .glass: return 0.21
        case .filament: return 0.88
        case .mist: return 0.52
        case .frost: return 0.66
        case .dew,.aurora: return 0.26
        case .prism: return 0.15
        default: return 0.07
        }
    }
    func radius(_ short: CGFloat) -> CGFloat {
        if self == .stereo { return 0.19*short }
        if short < 42 { return short*0.24 }
        return min(30,short*0.30)
    }
    var frameColor: Color {
        switch self {
        case .sunset: .pink
        case .rain: .cyan
        case .coffee: Color(dock:0xffcd99).opacity(0.32)
        case .railway: Color(dock:0xffebcc)
        case .stereo: .brown.opacity(0.56)
        case .meadow: Color(dock:0x895733)
        case .pixelNight: Color(dock:0xffeece)
        case .clear,.prism,.dew,.spectrum,.aurora,.frost,.reef: .white
        default: .white.opacity(0.27)
        }
    }
    var line: CGFloat { pixel ? 2.25:self == .prism ? 1.6:optical || self == .dew ? 1:0.8 }
}

struct DockBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// The Dock and every floating surface share a single optical stack. Only
/// the underlying native glass and the clipping path depend on the shape.
struct DockSurfaceCoating:View {
    let theme:DockTheme
    let transparent:Bool
    let source:DockLensSource?
    let radius:CGFloat
    var lensFrame:CGRect?
    var span:DockLensSpan?
    var attachment:DockTrayAnchor?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body:some View {
        ZStack {
            if source?.swatch == true && transparent && (theme == .dew || theme == .mist || theme == .filament) {
                DockSmokedGlass(theme:theme)
            }
            LinearGradient(colors:theme.colors,startPoint:.top,endPoint:.bottom)
                .opacity(transparent ? theme.density:1)
            if transparent,theme.optical,let source {
                ZStack {
                    if let lensFrame {
                        DockLensView(theme:theme,source:source,radius:radius,span:span)
                            .frame(width:lensFrame.width,height:lensFrame.height)
                            .position(x:lensFrame.midX,y:lensFrame.midY)
                    } else {
                        DockLensView(theme:theme,source:source,radius:radius)
                    }
                    if let attachment,!source.sample {
                        DockTrayBevel(theme:theme,anchor:attachment)
                    }
                }
                .compositingGroup()
                .opacity(source.sample ? 1:DockLensView.coverage)
            }
            if transparent {
                // Keep light marks legible when the material sits over white
                // windows. The refraction is still visible through this tint.
                let clear = theme == .clear || theme == .prism || theme == .spectrum
                let amount = contrast == .increased ? 0.56:scheme == .light ? (clear ? 0.31:0.39):(clear ? 0.15:0.21)
                Color(dock:0x111124).opacity(amount)
            }
            if theme == .glass || theme == .dew || theme == .mist || theme == .filament {
                LinearGradient(stops:[.init(color:.white.opacity(0.08),location:0),
                                      .init(color:.clear,location:0.4),
                                      .init(color:.white.opacity(0.03),location:1)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
            }
        }
    }
}

/// Decorative layers are isolated from the app row. Only the scene has a
/// timeline. Inactive previews, hidden docks and Reduce Motion use one frame.
struct DockSurface: View {
    let theme: DockTheme
    var animate = false
    var vertical = false
    var backdrop = true
    var reaction: TimeInterval = 0
    var point: CGFloat = 0.5
    var glass: DockBackdrop?
    var focus: CGFloat = 0.5
    var orientation: DockEdge = .bottom
    var detached: CGFloat = 0
    var decor = DockDecor()
    var ghoulRoom: CGFloat?
    var attachment:DockTrayAnchor?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if theme == .ghoul {
            GhoulPlate(edge:orientation,room:ghoulRoom,contrast:contrast == .increased)
        } else if theme.scenic {
            DockSceneClock(theme:theme,decor:decor,moving:animate && !reduce,vertical:vertical,reaction:reaction) { frame in
                surface(frame)
            }
        } else { surface(.init()) }
    }

    private func surface(_ frame:DockSceneFrame) -> some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let edge = vertical ? (orientation == .left ? DockEdge.left:.right):.bottom
            let short = min(w,h)
            let rise = theme == .dew ? short*0.18:0
            let cut = theme == .mist ? max(0,min((vertical ? h:w)-short,detached)):0
            let shape = DockContour(theme:theme,edge:edge,short:short,focus:focus)
            let tone = theme == .sunset ? Color(dock:decor.accent):theme.frameColor
            ZStack {
                material(short)
                if theme.scenic { scene(frame) }
                if theme == .stereo { DockStereo(vertical:vertical) }
            }
            .frame(width:max(0,w+(vertical ? rise:-cut)),height:max(0,h+(vertical ? -cut:rise)))
            .clipShape(shape)
            .overlay {
                if let attachment {
                    DockTrayRim(theme:theme,shape:shape,anchor:attachment)
                } else if contrast == .increased || theme.translucent {
                    DockCardRim(theme:theme,shape:shape)
                } else if theme.scenic {
                    shape.stroke(tone.opacity(0.91),lineWidth:theme.line)
                } else {
                    shape.stroke(tone.opacity(0.67),lineWidth:theme.line)
                }
            }
            .overlay {
                if !vertical {
                    DockCrown(theme:theme,decor:decor,frame:frame,impact:point)
                }
            }
            .shadow(color:theme == .rain || theme == .sunset ? tone.opacity(0.48):.black.opacity(backdrop ? 0.23:0.08),
                    radius:backdrop ? 5:3, y:backdrop ? 2:0.6)
            .offset(x:edge == .right ? -rise:0,y:vertical ? 0:-rise)
        }
    }

    @ViewBuilder private func material(_ short:CGFloat) -> some View {
        let radius = theme.radius(short)
        let sample = glass?.sample == true
        let transparent = theme.translucent && !solid && (backdrop || sample)
        if transparent && backdrop && !sample {
            if #available(macOS 26,*), theme.optical, let attachment {
                // Keep the same lens and mask mounted throughout a join.
                DockMaterial(theme:theme,radius:radius)
                    .mask { DockContactMask(anchor:attachment) }
            } else {
                DockMaterial(theme:theme,radius:radius)
            }
        }
        DockSurfaceCoating(theme:theme,transparent:transparent,source:glass.map(DockLensSource.backdrop),radius:radius,attachment:attachment)
    }

    private func scene(_ frame:DockSceneFrame) -> some View {
        Canvas { context,size in
            if vertical {
                context.translateBy(x: size.width, y: 0)
                context.rotate(by: .degrees(90))
            }
            let w = vertical ? size.height : size.width, h = vertical ? size.width : size.height
            DockLandscape.draw(theme, &context, w, h, frame, x:point*w, decor:decor)
        }
    }
}

/// The row changes in every frame while the pointer moves along it. A drawn scene doesn't, and is only drawn anew when something in it is different.
extension DockSurface: Equatable {
    nonisolated static func == (a:DockSurface,b:DockSurface) -> Bool {
        a.theme.scenic && a.theme == b.theme && a.ghoulRoom == b.ghoulRoom && a.animate == b.animate && a.vertical == b.vertical && a.backdrop == b.backdrop &&
            a.reaction == b.reaction && a.point == b.point && a.focus == b.focus && a.orientation == b.orientation && a.detached == b.detached && a.decor == b.decor
    }
}

private enum DockLandscape {
    static func draw(_ theme: DockTheme, _ c: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ frame:DockSceneFrame, x:CGFloat, decor:DockDecor) {
        guard min(w,h) > 0 else { return }
        let t = CGFloat(frame.time), elapsed = frame.age
        func disk(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) -> Path { Path(ellipseIn:.init(x:x-r,y:y-r,width:2*r,height:2*r)) }
        func rect(_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ height:CGFloat)->Path { Path(.init(x:x,y:y,width:width,height:height)) }
        func mod(_ n:CGFloat,_ limit:CGFloat)->CGFloat { n-limit*floor(n/limit) }
        let pressed = elapsed >= 0 && elapsed < 3
        switch theme {
        case .coffee:
            for row in 0..<6 {
                var grain = Path()
                grain.move(to:.init(x:0,y:h*CGFloat(row)/6))
                for i in 0...Int(w/14)+1 {
                    let x = CGFloat(i)*14
                    grain.addLine(to:.init(x:x,y:h*CGFloat(row)/6+1.1*sin(x/35+CGFloat(row))))
                }
                c.stroke(grain,with:.color(.black.opacity(0.08)),lineWidth:1.25)
            }
            c.fill(rect(0,0,w,2),with:.color(Color(dock:0xe6b985).opacity(0.66)))
            c.fill(rect(0,h-3,w,3),with:.color(.black.opacity(0.23)))
        case .sunset:
            let day = frame.sky.day, night = frame.sky.night
            let sky = [Color(dock:0x145080),Color(dock:0x25416e),Color(dock:decor.accent).opacity(0.48)]
            c.fill(rect(0,0,w,h),with:.linearGradient(.init(colors:sky.map { $0.opacity(day) }),
                startPoint:.zero,endPoint:.init(x:0,y:h)))
            if night > 0 {
                c.fill(rect(0,0,w,h),with:.color(Color(dock:0x080d2e).opacity(night*0.91)))
                for i in 0...Int(w/12) {
                    let a = CGFloat(i)
                    c.fill(disk(a*12+3,mod(a*43,h*0.57),0.75),with:.color(.white.opacity(night*(0.57+0.37*sin(a+t)))))
                }
            }
            let sunX = w*0.7, sunY = h*(0.35-0.13*day+0.35*night), r = h*0.42
            var diskLayer = c
            diskLayer.opacity = 1-night
            diskLayer.clip(to:disk(sunX,sunY,r))
            diskLayer.fill(disk(sunX,sunY,r), with:.linearGradient(.init(colors:[.yellow,Color(dock:decor.accent)]),startPoint:.init(x:sunX,y:0),endPoint:.init(x:sunX,y:h*0.7)))
            if night > 0 {
                c.fill(disk(w*0.32,h*0.26,h*0.13),with:.color(Color(dock:0x9ef5ff).opacity(night*0.86)))
            }
            for j in 0...6 {
                diskLayer.fill(rect(sunX-r,sunY+CGFloat(j)*4,r*2,1.8),with:.color(Color(dock:0x723064)))
            }
            var grid = Path()
            let base = h * 0.67
            for j in (-12)...12 {
                grid.move(to:.init(x:w/2+CGFloat(j)*w/17,y:base))
                grid.addLine(to:.init(x:w/2+CGFloat(j)*w/11,y:h))
            }
            for j in 0...3 {
                let y = base+mod(t*3+CGFloat(j)*h*0.09,h-base)
                grid.move(to:.init(x:0,y:y));grid.addLine(to:.init(x:w,y:y))
            }
            c.stroke(grid,with:.color(Color(dock:decor.accent).opacity(0.55)),lineWidth:0.75)
        case .pixelNight,.meadow:
            let night = theme == .pixelNight, block = max(3, (h/15).rounded())
            if !night {
                for i in 0..<Int(w/113)+1 {
                    let left = (mod(CGFloat(i*141)+t*4,w+64)-32).rounded()
                    let y = (i%2 == 0 ? 2.0:4.0)*block
                    for n in 0...3 {
                        let dx = CGFloat([1,3,4,3][n])*block
                        c.fill(rect(left-dx,y+CGFloat(n)*block,2*dx,block),with:.color(.white.opacity(0.8)))
                    }
                }
            }
            for j in 0..<Int(w/block)+1 {
                let n = CGFloat(j), left = n * block
                let rise = (2+sin(n*0.27)+cos(n*0.51)).rounded()
                let y = (h-block*rise).rounded()
                c.fill(rect(left,y,block,h-y),with:.color(night ? .black.opacity(0.3) : Color(dock:0x284d3e)))
                c.fill(rect(left,y,block,block),with:.color(night ? Color(dock:0x6d5dad) : Color(dock:0x99d857)))
                if night && j.isMultiple(of:5) {
                    c.fill(rect(left,mod(n*13,h/2).rounded(),2,2),with:.color(.white.opacity(0.58+0.38*sin(n+t*1.4))))
                }
            }
            let sun = CGPoint(x:(w*0.83).rounded(),y:(h*0.24).rounded())
            for row in -2...2 {
                let offset = CGFloat(abs(row)==2 ? 1:2)*block
                c.fill(rect(sun.x-offset,sun.y+CGFloat(row)*block,2*offset,block),with:.color((night ? Color.white : .yellow).opacity(0.76)))
            }
        case .winter,.rain:
            let rain = theme == .rain
            for j in 0...Int(w/15) {
                let left = CGFloat(j*15), height = h*0.21 + mod(CGFloat(j*13),h*0.49)
                if rain {
                    c.fill(rect(left,h-height,14,height),with:.color(.black.opacity(0.36)))
                    if decor.lights {
                        c.fill(rect(left+3,h-height+4,4,3),with:.color((j%2==0 ? Color.cyan : .pink).opacity(0.74)))
                    }
                } else {
                    let height = h*0.35+mod(CGFloat(j*15),h*0.4)
                    var tree = Path()
                    tree.addLines([.init(x:left-10,y:h),.init(x:left+4,y:h-height),.init(x:left+17,y:h)])
                    tree.closeSubpath()
                    c.fill(tree,with:.color(Color(dock:0x0c2533).opacity(0.44)))
                    c.fill(rect(left-1,h*0.88,18,h*0.12),with:.color(Color(dock:0xd7e9ee).opacity(0.74)))
                }
            }
            guard rain ? decor.rain:decor.snow else { return }
            for j in 0..<min(220,Int(w/5)) {
                let n = CGFloat(j), y = mod(n*33+t*(rain ? 82:15)+n.truncatingRemainder(dividingBy:3)*t,h+10)-5
                let left = mod(n*71+cos(n+t)*4-(rain ? y*0.25:0),w)
                if rain {
                    var path = Path()
                    path.move(to:.init(x:left,y:y));path.addLine(to:.init(x:left-2,y:y+8))
                    c.stroke(path,with:.color(.cyan.opacity(0.32)),lineWidth:1)
                } else { c.fill(disk(left,y,j%2==0 ? 1:1.6),with:.color(.white.opacity(0.62))) }
            }
        case .reef:
            for j in 0..<Int(w/62)+1 {
                let left = CGFloat(j*62)+sin(t*0.51+CGFloat(j))*6
                var shaft = Path()
                shaft.addLines([.init(x:left,y:0),.init(x:left+9,y:0),.init(x:left+6,y:h),.init(x:left-25,y:h)])
                shaft.closeSubpath()
                c.fill(shaft,with:.linearGradient(.init(colors:[.white.opacity(0.29),.clear]),
                       startPoint:.init(x:0,y:0),endPoint:.init(x:0,y:h)))
            }
            for j in 0..<max(4,Int(w/16)) {
                let n = CGFloat(j), y = h-mod(n*47+t*(9+CGFloat(j%4)),h)
                c.stroke(disk(mod(n*53+sin(t+n)*4,w),y,CGFloat(1+j%4)),with:.color(.cyan.opacity(0.39)),lineWidth:1)
            }
            if !decor.showFish { return }
            for j in 0..<max(2,Int(w/140)) {
                let natural = mod(CGFloat(j*131)+t*CGFloat(j%2==0 ? 19:28),w+36)-16
                let blend = pressed ? sin(elapsed*Double.pi/3) : 0
                let left = natural+(x-natural)*blend, y = h*0.45+sin(t+CGFloat(j)*12)*h*0.32
                var body = Path(ellipseIn:.init(x:left-7,y:y-4,width:14,height:8))
                body.move(to:.init(x:left-6,y:y))
                body.addLines([.init(x:left-11,y:y-4),.init(x:left-11,y:y+4),.init(x:left-6,y:y)])
                c.fill(body,with:.color(j%2==0 ? Color(dock:0xffbe70) : .mint))
                c.fill(disk(left+4,y-1,1),with:.color(.black))
            }
        case .railway:
            for j in 0...Int(w/42) {
                let x = CGFloat(j)*42
                c.fill(rect(x,0,1,h),with:.color(.brown.opacity(0.14)))
                c.fill(rect(x+1,0,1,h),with:.color(.white.opacity(0.16)))
            }
            c.fill(rect(0,0,w,1.6),with:.color(Color(dock:0x785950)))
            c.fill(rect(0,h-3,w,3),with:.color(Color(dock:0x8a5639)))
        default: break
        }
    }
}
