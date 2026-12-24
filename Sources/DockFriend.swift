import SwiftUI

/// Side views for the pet that walks on the top edge of a bottom Dock.
/// Limbs, ears and tail have independent phases, scaled on an integer grid.
struct DockFriend: View {
    let kind:DockPet
    let time:Double
    let side:CGFloat
    var asleep = false
    var curious = false
    var step = true
    var journal = FriendJournal()
    var action:FriendAction?
    private var phase:Double { time.truncatingRemainder(dividingBy:600)*2*Double.pi }

    var body:some View {
        Group {
            if kind == .hamster {
                Hamster(side:side,headphones:action == .play,asleep:asleep)
                    .overlay(alignment:.bottom) {
                        if let suit = journal.equipped(.clothing) {
                            Capsule().fill(suit == .hoodie ? Color(dock:0x7467ef):Color(dock:0xffb31c))
                                .frame(width:side*0.56,height:side*0.18)
                                .overlay { Image(systemName:"pawprint.fill").font(.system(size:side*0.12)).foregroundStyle(.white) }
                        }
                        if let collar = journal.equipped(.collar) {
                            Capsule().fill(collar == .gold ? Color.yellow:collar == .scarf ? .red:.cyan)
                                .frame(width:side*0.54,height:side*0.08).offset(y:-side*0.16)
                        }
                    }
                    .overlay(alignment:.top) {
                        if let hat = journal.equipped(.hat) {
                            Image(systemName:hat.symbol).font(.system(size:side*0.34,weight:.bold))
                                .foregroundStyle(hat == .crown ? Color.yellow:hat == .cap ? .blue:.pink).offset(y:-side*0.12)
                        }
                    }
                    .rotationEffect(.degrees(asleep ? -6:step ? 5*sin(phase*2):0))
                    .offset(y:step && !asleep ? -side*0.085*abs(sin(phase*2)):0)
            } else if kind == .winter || kind == .drone {
                DockCompanion(pet:kind,symbol:"sparkle",side:side,moving:false,hovered:curious)
                    .offset(y:kind == .drone ? -side*0.2*(1+sin(phase*0.47)):0)
                    .overlay(alignment:.trailing) {
                        if kind == .winter && (curious || action == .walk) {
                            Image(systemName:"hand.raised.fill").font(.system(size:side*0.34)).foregroundStyle(.white)
                                .rotationEffect(.degrees(sin(phase*2)*24),anchor:.bottom)
                        }
                    }
            } else if kind != .off {
                Canvas { c,s in draw(&c,s) }.frame(width:side*2,height:side)
            }
        }
        .overlay(alignment:.topTrailing) {
            if asleep { Text("z").font(.system(size:side*0.37,weight:.bold,design:.rounded)).offset(x:2,y:0) }
            else if let action {
                Image(systemName:emote(action)).font(.system(size:side*0.49,weight:.bold))
                    .foregroundStyle(action == .pet ? .pink:.yellow).offset(y:-side*0.31)
            }
        }.shadow(color:.black.opacity(0.21),radius:0.8,y:0.6)
    }

    private func emote(_ action:FriendAction) -> String {
        switch action {
        case .play: return journal.equipped(.toy)?.symbol ?? action.symbol
        case .treat: return journal.equipped(.food)?.symbol ?? action.symbol
        default: return action.symbol
        }
    }

    private func draw(_ c:inout GraphicsContext,_ size:CGSize) {
        let scale = size.height/23
        c.scaleBy(x:scale,y:scale)
        let cat = kind == .cat
        let stroke:UInt32 = 0x301c2e
        let fur:UInt32 = cat ? 0xf19756:0xc7804b
        let shade:UInt32 = cat ? 0xba5538:0x8d4e30
        let cream:UInt32 = 0xffe7b9
        let bounce = !asleep && step ? abs(sin(phase*2)):0
        let y = asleep ? 13.0:8-bounce*1.4
        let bow = asleep ? 5.0:curious ? -1.0:0
        let tail = sin(phase*(cat ? 0.75:curious ? 3:1.8))
        func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ rgb:UInt32) {
            c.fill(Path(CGRect(x:x.rounded(),y:y.rounded(),width:w.rounded(),height:h.rounded())),with:.color(Color(dock:rgb)))
        }
        func patch(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ rgb:UInt32) {
            rect(x-1,y+1,w+2,h-2,stroke)
            rect(x+1,y-1,w-2,h+2,stroke)
            rect(x,y,w,h,stroke)
            rect(x+1,y,w-2,h,rgb)
            rect(x,y+1,w,h-2,rgb)
        }
        if asleep && journal.wearing(.pillow) {
            patch(5,18,34,4,0xf9acc3)
            rect(7,18,30,1,0xfff4da)
        }
        if asleep && journal.wearing(.blanket) { patch(7,19,32,4,0x7d82c7) }
        if !asleep {
            for j in 0...10 {
                let f = Double(j)/10
                let x = 4+10*f
                let ty = y+3.5-Double(cat ? 9:7)*(1-f)+tail*(1-f)*4
                rect(x-1,ty-1,4,5,stroke)
            }
            for j in 0...10 {
                let f = Double(j)/10
                let ty = y+3.5-Double(cat ? 9:7)*(1-f)+tail*(1-f)*4
                rect(4+10*f,ty,2,3,j<3 ? cream:fur)
            }
            for back in [true,false] {
                for hip in [false,true] {
                    let phaseOffset = (back == hip ? Double.pi:0)
                    let p = phase*1.96+phaseOffset
                    let d = step ? sin(p)*3:0
                    let base = (hip ? 13.0:27.0)+(back ? 2:0)
                    let bottom = step ? 21-max(0,cos(p))*2.7:21
                    let mid = (y+7+bottom)/2
                    rect(base-1,y+6,5,mid-y-4,stroke)
                    rect(base+d-1,mid,5,bottom-mid+1,stroke)
                    rect(base,y+6,3,mid-y-5,back ? shade:fur)
                    rect(base+d,mid,3,bottom-mid,back ? shade:cream)
                    rect(base+d+1,bottom-1,3,1,cream)
                }
            }
        }
        patch(11,y,21,8,fur)
        rect(15,y+6,13,2,cream)
        for k in 0..<3 where cat { rect(15+Double(k*5),y,2,3,shade) }
        if asleep { patch(10,16,13,5,fur);rect(12,18,10,2,cream) }
        if let clothing = journal.equipped(.clothing) {
            let fabric:UInt32 = clothing == .hoodie ? 0x7063da:0xffc839
            patch(12,y,17,7,fabric)
            rect(13,y+2,15,1,clothing == .hoodie ? 0x9f87ef:0xff8941)
            rect(16,y+5,3,1,0xffedcb)
        }
        let hx = asleep ? 25.0:29.0
        let hy = asleep ? 12.0:y-4+bow
        if cat {
            for a in [hx,hx+7] {
                rect(a,hy-3,2,5,stroke)
                rect(a+1,hy-2,2,4,stroke)
                rect(a+1,hy-1,1,2,fur)
            }
        }
        patch(hx,hy,10,9,fur)
        if !cat {
            patch(hx-2,hy+1,3,7,shade)
            rect(hx+2,hy,3,6,cream)
        }
        rect(hx+5,hy+5,5,3,cream)
        rect(hx+8,hy+5,2,1,stroke)
        rect(hx+6,hy+3,asleep || Int(time*9)%53 == 41 ? 3:1,asleep ? 1:2,stroke)
        if !cat { rect(hx+2,hy+3,1,2,stroke) }
        if curious && !asleep { rect(hx+5,hy+6,2,1,0xf27968) }
        for item in [FriendItem.collar,.gold,.scarf] where journal.wearing(item) {
            let ink:UInt32 = item == .gold ? 0xffdc54:item == .scarf ? 0xc83354:0x4aaed5
            rect(hx-1,hy+7,2,5,ink)
            rect(hx-1,hy+12,item == .scarf ? 6:2,2,ink)
        }
        if journal.wearing(.cap) {
            rect(hx,hy-2,11,4,stroke);rect(hx+1,hy-2,9,3,0x5948b4)
            rect(hx+7,hy,7,2,0x7383ec)
        }
        if journal.wearing(.crown) || journal.wearing(.ribbon) {
            let color:UInt32 = journal.wearing(.crown) ? 0xffdc56:0xef6282
            rect(hx+2,hy-2,6,2,color)
            for a in 0...2 { rect(hx+2+Double(a*2),hy-3,1,2,color) }
        }
    }
}

struct DockWalk: View {
    @ObservedObject var state:DockBarState
    @ObservedObject var care:DockCare
    let kind:DockPet
    let store:DockStore
    let motion:Bool
    @State private var x:CGFloat = 0
    @State private var direction:CGFloat = 1
    @State private var phase = 0.0
    @State private var idle = false
    @State private var stepping = false
    @State private var stretch = false
    @State private var obstructed = false
    private var enabled:Bool { kind.keepsJournal && store.options.flag("pet.care",true) }
    private var hint:FriendAction? {
        guard enabled,state.friendHover,store.options.flag("pet.needs",true),
              !state.fullScreen,!resting,care.action == nil else { return nil }
        return journal.request(at:.now)
    }
    private var awake:Bool { state.pointer != nil || state.friendHover || care.action != nil }
    private var journal:FriendJournal { enabled ? care.album.record(kind):FriendJournal() }
    private var resting:Bool { journal.sleeping(at:.now) || idle }
    private var active:Bool { motion && store.options.flag("pet.motion",true) }
    private var g:DockGeometry { state.layout.geometry }
    private var side:CGFloat { min(30,max(18,g.unit*0.46)) }
    private var input:Key {
        .init(pet:kind,awake:awake,motion:active,until:journal.asleepUntil,box:g.box,
              obstacles:state.obstacles,reaction:kind == .winter ? state.reaction:0,lights:state.cityLights)
    }
    private struct Key:Equatable {
        let pet:DockPet,awake:Bool,motion:Bool,until:Date?,box:CGRect
        let obstacles:[CGRect],reaction:TimeInterval,lights:Bool
    }
    private var reaction:FriendAction? {
        if kind == .winter && state.reaction > 0 { return .walk }
        return enabled && care.played == kind ? care.action:nil
    }

    var body:some View {
        Button {
            state.owner?.popup.hide(immediate:true)
            state.owner?.openSettings(.dockPets)
        } label: {
            DockFriend(kind:kind,time:phase,side:side,asleep:resting,curious:state.friendHover && !resting,
                       step:stepping,journal:journal,action:reaction)
                .frame(width:kind == .cat || kind == .dog ? side*2:side,height:side,alignment:.bottom)
                .scaleEffect(x:direction*(stretch ? 1.07:1),y:stretch ? 0.88:1,anchor:.bottom)
                .contentShape(Rectangle())
                .overlay(alignment:.top) {
                    if let hint {
                        Image(systemName:hint.symbol).font(.system(size:9,weight:.semibold))
                            .foregroundStyle(.black).frame(width:19,height:16)
                            .background(.white,in:Capsule()).offset(y:-16).help(hint.title)
                            .allowsHitTesting(false)
                    } else if kind == .drone && state.cityLights {
                        Circle().fill(Color.cyan).frame(width:3,height:3).shadow(color:.cyan,radius:3)
                            .offset(y:side*0.52).allowsHitTesting(false)
                    }
                }
        }.buttonStyle(.plain).accessibilityLabel(journal.name.isEmpty ? kind.title:journal.name)
            .contextMenu {
                if enabled {
                    if journal.sleeping(at:.now) {
                        Button(tr("Розбудити","Wake up","Разбудить")) { care.change { $0.wake(kind) } }
                    } else {
                        ForEach(FriendAction.allCases,id:\.self) { action in
                            Button { care.perform(action,for:kind) } label: { Label(action.title,systemImage:action.symbol) }
                                .disabled(care.action != nil)
                        }
                    }
                    Divider()
                }
                Button(SettingsPage.dockPets.title) { state.owner?.openSettings(.dockPets) }
            }
            .opacity(obstructed ? 0:1)
            .allowsHitTesting(!obstructed)
            .position(x:x,y:48-side*0.5)
            .task(id:input) { await stroll() }
            .onDisappear { state.friendBox = .null }
    }
    @MainActor private func stroll() async {
        let width = kind == .cat || kind == .dog ? side*2:side
        let preferred = x > 0 ? x:g.span*0.37
        guard let run = FriendPath.lane(rail:g.box,center:preferred,halfWidth:width/2,
                                        height:side+11,obstacles:state.obstacles) else {
            obstructed = true
            state.friendBox = .null;state.friendHover = false
            return
        }
        let lo = run.lowerBound,hi = run.upperBound
        var center = min(hi,max(lo,preferred))
        x = center;obstructed = false
        var ticks = 0
        if idle && awake && active {
            withAnimation(.easeInOut(duration:0.23)) { stretch = true }
            do { try await Task.sleep(for:.milliseconds(240)) } catch { return }
            withAnimation(.easeOut(duration:0.2)) { stretch = false }
        } else { stretch = false }
        idle = false
        let restingUntil = journal.asleepUntil
        while !Task.isCancelled {
            let sleeping = restingUntil.map { $0 > Date.now } ?? false
            let fly = kind == .drone
            let nearby = state.pointer.map { abs($0-center) < 62 } ?? false
            let sweeping = kind == .winter && state.reaction > 0
            let retreat = (kind == .cat && nearby || sweeping) && !state.friendHover
            let wandering = (ticks/70)%4 != 2 || retreat || fly
            stepping = active && wandering && !sleeping && !state.friendHover && hi-lo > 2
            if stepping {
                if sweeping { direction = state.impact*g.span > center ? -1:1 }
                else if let cursor = state.pointer,retreat {
                    direction = cursor > center ? -1:1
                }
                if center <= lo { direction = 1 }
                else if center >= hi { direction = -1 }
                let pace:CGFloat = retreat ? 5.1:fly ? 3.9:kind == .dog ? 2.65:1.8
                center = min(hi,max(lo,center+direction*pace))
            }
            if stepping { withAnimation(.linear(duration:0.083)) { x = center } }
            else { x = center }
            state.friendBox = CGRect(x:g.box.minX+x-width/2,y:g.box.maxY,width:width,height:side)
            if sleeping,let end = restingUntil {
                do { try await Task.sleep(for:.seconds(min(86400,max(0,end.timeIntervalSinceNow)))) } catch { return }
                if Date() >= end && journal.asleepUntil == end { care.change { $0.wake(kind) } }
                return
            }
            if !active { return }
            if !awake && ticks >= 480 {
                idle = true;stepping = false
                return
            }
            phase += 1/12
            ticks += 1
            do { try await Task.sleep(for:.milliseconds(83),tolerance:.milliseconds(8)) } catch { return }
        }
    }
}
