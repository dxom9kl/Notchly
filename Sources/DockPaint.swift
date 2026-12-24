import SwiftUI
import AppKit

extension Color {
    init(dock hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension DockTheme {
    var bright: Bool { self == .stereo || self == .frost || self == .prism }
    var foreground: Color { bright ? Color(dock: 0x1b2235) : .white }
    var accent: Color {
        let rgb: UInt32
        switch self {
        case .tiles: rgb = 0xff857e
        case .stereo: rgb = 0xcc5500
        case .graphite: rgb = 0xd6d6da
        case .sunset,.rain,.reef: rgb = 0x69fff7
        case .coffee,.winter,.meadow,.railway: rgb = 0xffda8b
        case .pixelNight,.aurora,.spectrum: rgb = 0xf7afff
        case .prism,.frost: rgb = 0x4941ae
        default: rgb = 0xffffff
        }
        return Color(dock:rgb)
    }
    var colors: [Color] {
        let set: [UInt32]
        switch self {
        case .glass: set = [0x515258,0x303034]
        case .midnight: set = [0x101017,0x07070b]
        case .tiles: set = [0x272431,0x1f1a25]
        case .stereo: set = [0xf9f7f1,0xbab9ba,0xe1dcd9]
        case .dew: set = [0x274160,0x283053]
        case .filament: set = [0x46423d,0x211f21]
        case .graphite: set = [0x484d55,0x23252a]
        case .mist: set = [0x6a788c,0x2d334a]
        case .aurora: set = [0x21495c,0x354475,0x56356d,0x303e56]
        case .clear: set = [0x475968,0x1e2c3a]
        case .frost: set = [0xf2f5ff,0xd5d9e2]
        case .prism: set = [0xe8f3f7,0xb7c4d5]
        case .spectrum: set = [0x7d365a,0x573795,0x275a80]
        case .coffee: set = [0x874433,0x592e31,0x39212c]
        case .sunset: set = [0x9f407d,0x57246c,0x281339]
        case .pixelNight: set = [0x352461,0x1d1841,0x151029]
        case .meadow: set = [0x2986a0,0x2d7465,0x23432c]
        case .winter: set = [0x355586,0x1a315b,0x122545]
        case .rain: set = [0x342658,0x10162e,0x090f28]
        case .reef: set = [0x188995,0x105277,0x082e54]
        case .railway: set = [0x6c3d33,0x8e3725,0x471d25]
        }
        return set.map(Color.init(dock:))
    }
    var translucent: Bool { [.glass, .dew, .mist, .clear, .frost, .prism, .aurora].contains(self) }
    func radius(_ short: CGFloat) -> CGFloat {
        if pixel { return 5 }
        if [.stereo, .rain, .tiles, .railway].contains(self) { return min(14, short * 0.24) }
        return min(30,short * 0.30)
    }
    var frameColor: Color {
        switch self {
        case .sunset: .pink
        case .rain: .cyan
        case .coffee, .railway: Color(dock:0xffca83)
        case .stereo: .brown
        case .meadow: Color(dock:0xacfb87)
        case .pixelNight: Color(dock:0xae96eb)
        case .clear,.prism,.dew: .white
        default: .white.opacity(0.52)
        }
    }
    var line: CGFloat {
        if self == .prism { return 3.5 }
        if pixel || self == .stereo || self == .railway { return 2 }
        return self == .clear || self == .sunset ? 1.4 : 0.86
    }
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

/// Decorative layers are isolated from the app row. Only the scene has a
/// timeline. Inactive previews, hidden docks and Reduce Motion use one frame.
struct DockSurface: View {
    let theme: DockTheme
    var animate = false
    var vertical = false
    var backdrop = true
    var reaction: TimeInterval = 0
    var point: CGFloat = 0.5
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let shape = RoundedRectangle(cornerRadius: theme.radius(min(w,h)), style: .continuous)
            let alpha = theme == .clear ? 0.085 : (theme == .glass ? 0.19 : 0.76)
            ZStack {
                if theme.translucent && backdrop && !solid { DockMaterial(theme:theme,radius:theme.radius(min(w,h))) }
                LinearGradient(colors: theme.colors, startPoint: theme == .aurora || theme == .spectrum ? .leading : .top, endPoint: theme == .aurora || theme == .spectrum ? .trailing : .bottom)
                    .opacity(theme.translucent && !solid && backdrop ? alpha : 1)
                if theme.scenic {
                    if animate && !reduce {
                        TimelineView(.animation(minimumInterval: 1/24)) { tick in
                            scene(tick.date.timeIntervalSinceReferenceDate)
                        }
                    } else { scene(3.0) }
                }
                if theme == .glass || theme == .dew || theme == .prism || theme == .clear {
                    LinearGradient(stops:[.init(color: .white.opacity(0.16),location:0),
                                          .init(color:.clear,location:0.51),
                                          .init(color:.white.opacity(0.04),location:0.94),
                                          .init(color:.white.opacity(0.21),location:1)], startPoint:.topLeading,endPoint:.bottomTrailing)
                }
                if theme == .stereo || theme == .filament {
                    Canvas { c,s in
                        for n in stride(from:0,to:Int(s.height),by:3) {
                            c.fill(Path(CGRect(x:0,y:n,width:Int(s.width),height:1)), with: .color(.black.opacity(0.05)))
                        }
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                if theme == .glass || theme == .prism || theme == .clear {
                    shape.inset(by:0.6).strokeBorder(Color.white.opacity(theme == .prism ? 0.31:0.12),lineWidth:1)
                    shape.stroke(.black.opacity(0.16),lineWidth:0.6)
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors:[theme.frameColor.opacity(0.9),theme.frameColor.opacity(0.26),theme.frameColor.opacity(0.72)], startPoint:.topLeading,endPoint:.bottomTrailing), lineWidth:theme.line)
            }
            .shadow(color: theme == .rain || theme == .sunset ? theme.frameColor.opacity(0.3) : .black.opacity(0.28), radius: 6, y: 3)
        }
    }

    private func scene(_ t: Double) -> some View {
        Canvas { context,size in
            if vertical {
                context.translateBy(x: size.width, y: 0)
                context.rotate(by: .degrees(90))
            }
            let w = vertical ? size.height : size.width, h = vertical ? size.width : size.height
            DockLandscape.draw(theme, &context, w, h, CGFloat(t.truncatingRemainder(dividingBy: 14400)),
                               elapsed: t - reaction, x: point * w)
        }
    }
}

private enum DockLandscape {
    static func draw(_ theme: DockTheme, _ c: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ t: CGFloat, elapsed: Double, x: CGFloat) {
        guard min(w,h) > 0 else { return }
        let one = CGFloat(1), ink = Color.black.opacity(0.25)
        let a = theme.accent
        func disk(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) -> Path { Path(ellipseIn:.init(x:x-r,y:y-r,width:2*r,height:2*r)) }
        func rect(_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ height:CGFloat)->Path { Path(.init(x:x,y:y,width:width,height:height)) }
        func mod(_ n:CGFloat,_ limit:CGFloat)->CGFloat { n-limit*floor(n/limit) }
        let pressed = elapsed >= 0 && elapsed < 3
        switch theme {
        case .coffee:
            for j in 0..<Int(w/27)+1 {
                let x = CGFloat(j)*27
                c.fill(rect(x,0,one,9+CGFloat(j%3)*2), with:.color(ink))
                let alpha = 0.54 + 0.38*sin(t*1.1+x)
                c.fill(disk(x,8+CGFloat(j%3)*2,3),with:.color(a.opacity(alpha)))
                c.fill(disk(x,8+CGFloat(j%3)*2,7),with:.color(a.opacity(alpha*0.18)))
            }
            c.fill(rect(0,h-5,w,4),with:.color(.orange.opacity(0.25)))
        case .sunset:
            let sunX = w*0.7, sunY = h*0.35, r = h*0.42
            c.fill(disk(sunX,sunY,r), with:.linearGradient(.init(colors:[.yellow,.pink]),startPoint:.init(x:sunX,y:0),endPoint:.init(x:sunX,y:h*0.7)))
            for j in 0...6 {
                c.fill(rect(sunX-r,sunY+CGFloat(j)*4,r*2,1.8),with:.color(Color(dock:0x723064)))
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
            c.stroke(grid,with:.color(.pink.opacity(0.5)),lineWidth:0.75)
        case .pixelNight,.meadow:
            let night = theme == .pixelNight, block = max(3, (h/15).rounded())
            for j in 0..<Int(w/block)+1 {
                let n = CGFloat(j), left = n * block
                let rise = (2+sin(n*0.27)+cos(n*0.51)).rounded()
                let y = h-block*rise
                c.fill(rect(left,y,block,h-y),with:.color(night ? .black.opacity(0.3) : Color(dock:0x284d3e)))
                c.fill(rect(left,y,block,block),with:.color(night ? Color(dock:0x6d5dad) : Color(dock:0x99d857)))
                if j.isMultiple(of:5) {
                    c.fill(rect(left,mod(n*13,h/2),2,2),with:.color(.white.opacity(0.58+0.38*sin(n+t*1.4))))
                }
            }
            let sun = CGPoint(x:w*0.83,y:h*0.24)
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
                    if !pressed {
                        c.fill(rect(left+3,h-height+4,4,3),with:.color((j%2==0 ? Color.cyan : .pink).opacity(0.74)))
                    }
                } else if !pressed {
                    c.fill(disk(left,0,5+mod(CGFloat(j*7),5)),with:.color(.white.opacity(0.88)))
                }
            }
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
            for j in 0..<max(4,Int(w/16)) {
                let n = CGFloat(j), y = h-mod(n*47+t*(9+CGFloat(j%4)),h)
                c.stroke(disk(mod(n*53+sin(t+n)*4,w),y,CGFloat(1+j%4)),with:.color(.cyan.opacity(0.39)),lineWidth:1)
            }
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
            c.fill(rect(0,h-3,w,3),with:.color(a))
            for j in 0...Int(w/51) {
                let left = CGFloat(j)*51
                c.fill(rect(left,5,47,h-12),with:.color(Color(dock:0x99d3cf).opacity(0.2)))
                c.fill(rect(left,4,48,2),with:.color(a.opacity(0.52)))
                for offset:CGFloat in [9,37] {
                    let x = left + offset
                    c.fill(disk(x,h-6,6),with:.color(.black))
                    c.fill(disk(x+sin(t*2)*2,h-6+cos(t*2)*2,1.5),with:.color(a))
                }
            }
        default: break
        }
    }
}
