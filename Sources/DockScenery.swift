import AppKit
import SwiftUI

struct DockDecor: Equatable {
    struct Cargo: Identifiable, Equatable {
        var id:String
        var icon:NSImage
        var badge:String
    }
    var cargo:[Cargo] = []
    var lights = true
    var cleared:TimeInterval = 0
    var garland = true
    var visible = false
    var localTime = false
    var badges = false
    var animateBadges = false
    var rain = true
    var skyline = true
    var accent:UInt32 = 0xff528d
    var showTrain = true
    var snow = true
    var showFish = true

    init() {}
    @MainActor init(_ slots:[DockSlot],_ state:DockBarState,_ store:DockStore,animateBadges:Bool = false) {
        let flags = store.options
        visible = state.shown
        localTime = flags.flag("decor.localTime",true)
        rain = flags.flag("decor.rain",true)
        badges = flags.showBadges
        self.animateBadges = animateBadges && visible
        garland = flags.flag("decor.garland",true)
        skyline = flags.flag("decor.skyline",true)
        lights = state.cityLights
        cleared = state.snowCleared
        snow = flags.flag("decor.snow",true)
        accent = flags.preferences["decor.sunset"].flatMap { UInt32($0,radix:16) } ?? 0xff528d
        showFish = flags.flag("decor.fish",true)
        showTrain = flags.flag("decor.train",true)
        guard state.layout.profile.theme == .railway else { return }
        for slot in slots where slot.app != nil {
            guard let app = slot.app,let icon = slot.image else { continue }
            let badge = badges ? (store.appBadges[app.processIdentifier] ?? ""):""
            cargo.append(Cargo(id:slot.id,icon:icon,badge:badge))
        }
    }
}

/// Foreground elements sit outside the clipped plate. Their hosts never
/// receive pointer events, even when the user hovers above the actual Dock.
struct DockCrown: View {
    let theme: DockTheme
    let decor: DockDecor
    let frame: DockSceneFrame
    let impact: CGFloat

    var body:some View {
        if [.coffee,.winter,.rain,.railway,.reef,.sunset].contains(theme) {
            GeometryReader { g in
                let top = min(53,g.size.height*0.88)
                canvas(g.size,top,frame.time)
                    .frame(width:g.size.width,height:top+g.size.height*0.25)
                    .offset(y:-top)
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    private func canvas(_ size:CGSize,_ top:CGFloat,_ t:Double) -> some View {
        Canvas { c,_ in
            let w = size.width,h = size.height
            guard w > 0,h > 0 else { return }
            c.translateBy(x:0,y:top)
            let unit = min(1.22,h/64)
            let time = CGFloat(t)
            let elapsed = frame.age
            switch theme {
            case .coffee,.winter:
                if decor.garland { var bulbs = c; Self.lamps(&bulbs,w,unit,time,theme == .winter) }
                if theme == .winter,decor.snow {
                    let growth = frame.snow
                    Self.powder(&c,w,unit,time,growth)
                }
            case .rain:
                if decor.skyline { Self.towers(&c,w,unit,time,decor.lights) }
            case .railway:
                if decor.showTrain { Self.train(&c,w,unit,time,decor.cargo,frame) }
            case .reef:
                if decor.showFish && elapsed >= 0 && elapsed < 1.6 {
                    for i in 0..<12 {
                        let dx = (CGFloat(i)-5.5)*3*unit
                        let y = -unit*24+elapsed*unit*32+CGFloat(i%3)*3
                        if y < 7*unit { c.fill(Self.dot(impact*w+dx,y,1.4*unit),with:.color(.orange)) }
                    }
                }
            case .sunset:
                let glow = Color(dock:decor.accent)
                c.fill(Path(roundedRect:.init(x:14*unit,y:-unit,width:max(1,w-28*unit),height:2.5*unit),cornerRadius:unit),with:.color(glow))
            default: break
            }
        }
    }

    private static func dot(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) -> Path {
        Path(ellipseIn:CGRect(x:x-r,y:y-r,width:2*r,height:2*r))
    }
    private static func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat = 0) -> Path {
        Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:r)
    }
    private static func lamps(_ c:inout GraphicsContext,_ width:CGFloat,_ u:CGFloat,_ t:CGFloat,_ winter:Bool) {
        let w = width/u
        c.scaleBy(x:u,y:u)
        let colors:[UInt32] = winter ? [0xe94749,0x7bc39b,0xfaba73,0x87baef]:[0xffe6b8,0xffac6e,0xfff1d2,0xffce8b]
        let n = max(4,Int((w-35)/14))
        let gap = max(1,w-38)/CGFloat(n)
        var wire = Path()
        for i in 0...n {
            let x = 19+CGFloat(i)*gap
            let y = -9+1.75*sin(CGFloat(i)*0.63)
            if i == 0 { wire.move(to:CGPoint(x:x,y:y)) } else { wire.addLine(to:CGPoint(x:x,y:y)) }
        }
        c.stroke(wire,with:.color(Color(dock:0x32242b).opacity(0.8)),lineWidth:1.1)
        for i in 0...n {
            let x = 19+CGFloat(i)*gap, y = -9+1.75*sin(CGFloat(i)*0.63)
            let color = Color(dock:colors[i%4])
            let alpha = 0.6 + 0.38*cos(t*1.8+CGFloat(i))
            c.fill(box(x-1.8,y,3.6,4,1),with:.color(Color(dock:0x34242a)))
            c.fill(dot(x,y+5,6.8),with:.radialGradient(.init(colors:[color.opacity(alpha*0.58),.clear]),
                center:.init(x:x,y:y+5),startRadius:1,endRadius:7))
            c.fill(box(x-1.55,y+2.7,3.1,4.1,1.5),with:.color(color.opacity(alpha)))
        }
    }
    private static func powder(_ c:inout GraphicsContext,_ width:CGFloat,_ u:CGFloat,_ t:CGFloat,_ amount:CGFloat) {
        c.scaleBy(x:u,y:u)
        let w = width/u
        let a = min(1,max(0,amount))
        for i in stride(from:15,to:Int(w)-14,by:6) {
            let x = CGFloat(i),layer = (3.8+1.9*sin(x*0.107)+1.7*cos(x*0.35))*a
            c.fill(box(x-3,-layer,10,layer*1.75,3),with:.color(.white.opacity(0.91)))
        }
        for i in 0..<min(60,Int(w/13)) {
            let x = (CGFloat(i*137)+sin(t+CGFloat(i))*7).truncatingRemainder(dividingBy:w)
            let y = (CGFloat(i*31)+t*CGFloat(12+i%5)).truncatingRemainder(dividingBy:49)-45
            c.fill(dot(x,y,CGFloat(i%3+2)*0.44),with:.color(.white.opacity(0.72)))
        }
    }
    private static func towers(_ c:inout GraphicsContext,_ width:CGFloat,_ u:CGFloat,_ time:CGFloat,_ on:Bool) {
        c.scaleBy(x:u,y:u)
        let w = width/u
        let ink = Color(dock:0x0e1027)
        for i in 0...max(0,Int((w-38)/56)) {
            let x = 19+CGFloat(i)*56
            let h = CGFloat([18,35,11,24,30,15,43,17,27][i%9])
            let left = x+CGFloat((i*11)%15)
            let span = CGFloat(18+i%3*4)
            guard left+span < w-9 else { break }
            c.fill(box(left,-h,span,h+3,1.25),with:.color(ink))
            c.fill(box(left+2,-h-3,span*0.56,4),with:.color(ink))
            if i%3 == 0 {
                c.fill(box(left+8,-h-8,1,8),with:.color(ink))
                c.fill(dot(left+8.5,-h-8,1.2),with:.color(on ? .pink:ink))
            }
            if !on { continue }
            for r in 0..<max(0,Int(h/6)-1) {
                for j in 0..<3 where (i+j+r*3)%4 != 0 {
                    let point = CGPoint(x:left+4+CGFloat(j)*5,y:CGFloat(r*6)-h+4)
                    let bright = (i+r*7+j)%3 == 1
                    let light:Color = bright ? .cyan:.pink
                    let k = 0.43+0.3*sin(time*1.4+CGFloat(i*19+r*5+j))
                    c.fill(box(point.x,point.y,2.5,2.4),with:.color(light.opacity(k)))
                }
            }
        }
        if on && time > 0 {
            let x = (time*95).truncatingRemainder(dividingBy:w+175)-25
            c.fill(box(x-46,-36,45,1.3,1),with:.linearGradient(.init(colors:[.clear,.pink]),
                startPoint:.init(x:x-45,y:0),endPoint:.init(x:x,y:0)))
            c.fill(dot(x,-35.4,1.5),with:.color(.white))
        }
    }
    private static func train(_ c:inout GraphicsContext,_ width:CGFloat,_ u:CGFloat,_ t:CGFloat,
                              _ cargo:[DockDecor.Cargo],_ frame:DockSceneFrame) {
        c.scaleBy(x:u,y:u)
        let w = width/u
        let wheels = Color(dock:0x3f3442), face = Color(dock:0xffdda0), teal = Color(dock:0x3f8d93)
        let count = max(1,min(8,Int((w-52)/40),max(2,cargo.count)))
        let long = 61+CGFloat(count)*39
        let front = CGFloat(DockSceneMotion.trainFront(width:Double(w),length:Double(long),seconds:Double(t)))
        c.clip(to:box(5,-56,max(1,w-10),58))
        c.fill(box(8,-2,w-16,2,1),with:.color(wheels))
        for i in 0...count {
            let engine = i == 0
            let x = front-49-CGFloat(i)*39
            if x > w || x < -56 { continue }
            let tint = Color(dock:[0xbc4a38,0x588988,0xdf9449,0x6384a0][i%4])
            c.fill(box(x-5,-9,engine ? 52:42,4),with:.color(wheels))
            if engine {
                c.fill(box(x,-31,24,23,3),with:.color(tint))
                c.fill(box(x-2,-34,28,4,2),with:.color(wheels))
                c.fill(box(x+5,-28,14,11,2),with:.color(face))
                c.fill(box(x+3,-18,19,2),with:.color(wheels))
                c.fill(box(x+21,-23,21,14,4),with:.color(teal))
                c.fill(box(x+30,-31,6,10,1),with:.color(wheels))
                c.fill(box(x+28,-32,10,4,1),with:.color(wheels))
                c.fill(dot(x+41,-17,3.2),with:.color(.yellow))
                for j in 0..<4 {
                    let p = (t*0.85+CGFloat(j)*0.25).truncatingRemainder(dividingBy:1)
                    c.fill(dot(x+33-22*p,-34-15*p,2+4*p),with:.color(.white.opacity((1-p)*0.78)))
                }
            } else {
                c.fill(box(x,-24,35,14,3),with:.color(tint))
                c.fill(box(x-1,-25,37,3,1),with:.color(wheels))
                if i <= cargo.count {
                    let item = cargo[i-1]
                    c.draw(Image(nsImage:item.icon),in:CGRect(x:x+7,y:-34,width:21,height:21))
                    if !item.badge.isEmpty {
                        let flash = frame.flashes.contains(item.id) ? frame.pulse:0
                        let y = -33-4*flash
                        if flash > 0 {
                            c.stroke(dot(x+26,y,4+flash*6),with:.color(.white.opacity(0.8*flash)),lineWidth:1.3)
                        }
                        c.fill(dot(x+26,y,4+flash*1.5),with:.color(.red))
                        c.stroke(dot(x+26,y,4+flash*1.5),with:.color(.white),lineWidth:0.9)
                    }
                } else {
                    for j in 0...2 { c.fill(box(x+4+CGFloat(j)*10,-21,7,6,1),with:.color(face)) }
                }
            }
            for k in 0..<2 {
                let v = x+8+CGFloat(k)*(engine ? 24:19)
                c.fill(dot(v,-7,5.3),with:.color(wheels))
                c.fill(dot(v,-7,3.4),with:.color(face))
                c.fill(dot(v+1.55*sin(t*8),-7+1.55*cos(t*8),1.15),with:.color(tint))
            }
        }
    }
}
