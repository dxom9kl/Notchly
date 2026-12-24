import SwiftUI

/// Apply a treatment to the rendered icon. Finder icons and bundles are untouched.
struct DockAppArt: View {
    let name: String
    let image: NSImage?
    let glyph: String
    let style: DockIcons
    let side: CGFloat
    var foreground: Color = .white

    private var tint: Color {
        switch style {
        case .amber: Color(dock:0xffc982)
        case .sorbet: Color(dock:0xfbd3dc)
        case .neon: Color(dock:0x77ffe7)
        case .snow: Color(dock:0xb5dafe)
        case .violet: Color(dock:0xc7a8ff)
        default: foreground
        }
    }
    @ViewBuilder private var art: some View {
        if let image {
            Image(nsImage:image).resizable().interpolation(style == .pixel ? .none : .high).scaledToFit()
        } else {
            Image(systemName:glyph).resizable().scaledToFit().padding(side*0.22)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius:side*(style == .pixel ? 0.07:0.23),style:.continuous)
        Group {
            switch style {
            case .original: art
            case .brand: art.saturation(1.36).contrast(1.08)
            case .monochrome: art.saturation(0).contrast(1.13)
            case .lens:
                art.padding(side*0.08).background(.white.opacity(0.13),in:Circle())
                    .overlay(Circle().stroke(LinearGradient(colors:[.white,.white.opacity(0.02),.white.opacity(0.53)],startPoint:.topLeading,endPoint:.bottomTrailing), lineWidth:0.9))
            case .ink,.pixel:
                ZStack {
                    shape.fill(tint.opacity(style == .pixel ? 0.18:0.05))
                    shape.strokeBorder(tint.opacity(0.77),lineWidth:style == .pixel ? 2:1)
                    if image != nil {
                        Text(verbatim:String(name.prefix(2)).uppercased())
                            .font(.system(size:side*0.35,weight:.bold,design:style == .pixel ? .monospaced:.rounded))
                            .lineLimit(1).minimumScaleFactor(0.52)
                    } else { art }
                }.foregroundStyle(tint)
            case .neon:
                art.shadow(color:.pink.opacity(0.8),radius:2,x:-1.5).shadow(color:.cyan.opacity(0.8),radius:2,x:1.5)
            default:
                art.saturation(style == .sorbet ? 0.66:0.24).colorMultiply(tint)
                    .padding(side*0.035).background(tint.opacity(0.23),in:shape)
                    .overlay(shape.strokeBorder(tint.opacity(0.5),lineWidth:0.85))
            }
        }.frame(width:side,height:side).foregroundStyle(foreground).accessibilityHidden(true)
    }
}

struct DockRunningMark: View {
    let marker: DockMarker
    let theme: DockTheme
    let color: Color
    let windows: Int
    var selected: Bool
    var vertical: Bool

    private var resolved: DockMarker {
        if marker != .theme { return marker }
        switch theme {
        case .tiles,.graphite,.coffee: return .dash
        case .filament: return selected ? .glow:.dot
        case .stereo: return .dash
        default: return .dot
        }
    }
    var body: some View {
        HStack(spacing:2) {
            ForEach(0..<(resolved == .windows ? max(1,min(3,windows)):1),id:\.self) { _ in
                Capsule().fill(color)
                    .frame(width:resolved == .line ? 20:resolved == .dash ? (theme == .stereo ? 8:11):resolved == .glow ? 18:3.8,
                           height:resolved == .line || resolved == .glow ? 2.5:resolved == .dash ? 3:3.8)
            }
        }
        .rotationEffect(.degrees(vertical ? 90:0))
        .opacity(selected ? 1:0.70)
        .shadow(color:color.opacity(0.96),radius:resolved == .glow || theme == .stereo || theme == .sunset ? 4:0)
    }
}

/// The pet is a single workspace button. The idle animation pauses with its panel.
struct DockCompanion: View {
    let pet: DockPet
    let symbol: String
    let side: CGFloat
    var moving: Bool
    var hovered = false
    var mood = HamsterMood.idle
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var rocking = false

    var body: some View {
        ZStack {
            switch pet {
            case .hamster,.automatic:
                LiveHamster(side:side*0.92,mood:hovered ? .curious:mood,moves:moving && !reduced)
            case .off:
                Image(systemName:symbol).font(.system(size:side*0.52,weight:.medium))
            case .cat,.dog,.winter,.drone:
                Canvas { ctx,size in draw(&ctx,size.width) }
                    .frame(width:side,height:side)
                    .offset(x:hovered && pet == .cat ? -side*0.11:0,y:rocking ? -2:1)
                    .rotationEffect(.degrees(hovered ? (pet == .dog ? 11:-8):0))
                    .animation(moving && !reduced ? .spring(response:0.3,dampingFraction:0.67):nil,value:hovered)
            }
        }
        .frame(width:side,height:side)
        .task(id:moving && !reduced && pet != .off && pet != .hamster && pet != .automatic) {
            rocking = false
            if moving && !reduced && ![.off,.hamster,.automatic].contains(pet) {
                withAnimation(.easeInOut(duration:1.65).repeatForever(autoreverses:true)) { rocking = true }
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ c: inout GraphicsContext,_ side: CGFloat) {
        c.scaleBy(x:side/60,y:side/60)
        let night = Color(dock:0x211c31), pearl = Color(dock:0xffecd4), honey = Color(dock:0xf2aa79)
        func circle(_ x:CGFloat,_ y:CGFloat,_ rx:CGFloat,_ ry:CGFloat)->Path { Path(ellipseIn:.init(x:x-rx,y:y-ry,width:rx*2,height:ry*2)) }
        if pet == .drone {
            c.fill(Path(roundedRect:.init(x:8,y:17,width:44,height:31),cornerRadius:13),with:.color(Color(dock:0xa6b6eb)))
            c.fill(Path(roundedRect:.init(x:12,y:21,width:36,height:22),cornerRadius:9),with:.color(night))
            for x:CGFloat in [12,48] {
                c.fill(circle(x,13,10,2.7),with:.color(.cyan))
                c.fill(circle(x<30 ? 22:38,32,2.6,hovered ? 5:3),with:.color(.mint))
            }
            return
        }
        if pet == .cat {
            for x:CGFloat in [14,46] {
                var p = Path()
                p.move(to:.init(x:x,y:6))
                p.addLine(to:.init(x:x-10,y:27))
                p.addLine(to:.init(x:x+11,y:25));p.closeSubpath()
                c.fill(p,with:.color(night))
                c.stroke(p,with:.color(pearl),lineWidth:2)
            }
        } else if pet == .dog {
            for x:CGFloat in [9,51] { c.fill(circle(x,30,8,15),with:.color(honey)) }
        } else {
            c.fill(circle(30,25,19,18),with:.color(.red))
            c.fill(circle(45,9,5,5),with:.color(.white))
        }
        c.fill(circle(30,35,22,18),with:.color(pet == .cat ? night:pearl))
        c.stroke(circle(30,35,22,18),with:.color(pearl),lineWidth:1.7)
        for x:CGFloat in [20,40] { c.fill(circle(x,32,3,hovered ? 2:4),with:.color(pet == .cat ? pearl:night)) }
        c.fill(circle(30,39,3,2),with:.color(pet == .cat ? honey:night))
        if pet == .winter {
            c.fill(Path(roundedRect:.init(x:9,y:16,width:42,height:8),cornerRadius:4),with:.color(.white))
            c.fill(circle(30,45,13,6),with:.color(.white))
        }
    }
}
