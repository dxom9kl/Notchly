import AppKit
import SwiftUI

/// Moves the icons of the Dock the way people know it from macOS: press, pull, let go. Far from the Dock an icon leaves it.
/// AppKit follows the mouse here and not SwiftUI, because the row below the mouse is laid out anew all the time.
@MainActor
final class DockCarrier {
    private struct Grip {
        let bar:DockBarState,slot:DockSlot,index:Int,start:CGPoint,time:TimeInterval
    }
    /// A pressed icon, as long as nobody knows whether it's a click.
    private var grip:Grip?
    /// The icon in the air.
    private var held:Grip?
    private var stops = [DockCarry.Stop](),first = DockCarry.Place.home,farthest:CGFloat = 0
    /// From the middle of the icon to the mouse.
    private var offset = CGSize.zero
    private let panel = DockPanel(),look = DockFloat()
    private weak var owner:DockController?
    private let escape:()->Bool

    init(_ owner:DockController,escape:@escaping ()->Bool = { CGEventSource.keyState(.combinedSessionState,key:53) }) {
        self.owner = owner
        self.escape = escape
        panel.ignoresMouseEvents = true
    }
    var carrying:Bool { held != nil }

    /// Whether the event belongs to an icon in the air. Then the row must not get it.
    func takes(_ event:NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            finish()
            press(event)
            return false
        case .leftMouseDragged:
            if held != nil { move(); return true }
            guard let grip else { return false }
            let point = NSEvent.mouseLocation
            guard hypot(point.x-grip.start.x,point.y-grip.start.y) > 5 else { return false }
            return lift(grip,event)
        case .leftMouseUp:
            grip = nil
            guard held != nil else { return false }
            release()
            return true
        default: return false
        }
    }

    private func press(_ event:NSEvent) {
        grip = nil
        guard let owner,!event.modifierFlags.contains(.control),
              let bar = owner.bars.values.first(where:{ $0.panel === event.window }),bar.shown,!bar.interacting else { return }
        let point = NSEvent.mouseLocation,layout = bar.layout
        guard let i = layout.geometry.hit(layout.axis(point)),layout.slots.indices.contains(i),!bar.touchesFriend(point) else { return }
        let slot = layout.slots[i]
        guard slot.pinned || slot.role == .running,slot.entry != nil else { return }
        grip = Grip(bar:bar,slot:slot,index:i,start:point,time:ProcessInfo.processInfo.systemUptime)
    }

    private func lift(_ grip:Grip,_ event:NSEvent) -> Bool {
        self.grip = nil
        let bar = grip.bar,layout = bar.layout,g = layout.geometry
        guard let owner,let entry = grip.slot.entry,layout.slots.indices.contains(grip.index),layout.slots[grip.index].id == grip.slot.id else { return false }
        // The button below the mouse has to forget the press, otherwise it would open the app in the end.
        if let up = NSEvent.mouseEvent(with:.leftMouseUp,location:CGPoint(x:-9000,y:-9000),modifierFlags:[],timestamp:event.timestamp,
                                       windowNumber:bar.panel.windowNumber,context:nil,eventNumber:event.eventNumber,clickCount:1,pressure:0) {
            bar.panel.sendEvent(up)
        }
        let items = layout.profile.items
        var carry = DockCarry(entry:entry,pinned:grip.slot.pinned)
        if carry.pinned { carry.place = .at(items.firstIndex { $0.id == entry.id } ?? 0) }
        first = carry.place
        stops = owner.stops(for:carry,in:bar)
        held = grip
        farthest = 0

        // It starts exactly where the mouse has it now, drawn out by the wave.
        let tile = g.tiles(pointer:layout.axis(grip.start))[grip.index],middle = layout.point(tile.center,lift:tile.lift)
        let scale = DockFloat.scale/max(1,tile.scale)
        offset = CGSize(width:(grip.start.x-middle.x)*scale,height:(grip.start.y-middle.y)*scale)
        let v = g.edge.vertical
        let size = CGSize(width:v ? g.unit:g.widths[grip.index],height:v ? g.widths[grip.index]:g.unit)
        look.away = false;look.gone = false;look.scale = tile.scale
        panel.level = .init(rawValue:bar.panel.level.rawValue+1)
        panel.alphaValue = 1
        panel.present(DockFloatView(look:look,face:DockTileFace(spec:layout,hub:owner.hub,store:owner.store,slot:grip.slot,size:size),size:size,still:owner.still),
                      at:DockFloat.frame(size,around:NSEvent.mouseLocation-offset))
        bar.beginCarry(carry,span:g.span)
        DispatchQueue.main.async { [look] in look.scale = DockFloat.scale }
        owner.update()
        move()
        return true
    }

    private func move() {
        guard let held,let owner,let carry = held.bar.carry else { return }
        if escape() { cancel(); return }
        let point = NSEvent.mouseLocation,middle = point-offset
        farthest = max(farthest,hypot(point.x-held.start.x,point.y-held.start.y))
        panel.setFrameOrigin(CGPoint(x:middle.x-panel.frame.width/2,y:middle.y-panel.frame.height/2))
        let layout = held.bar.layout,far = max(64,layout.geometry.unit*1.5)
        let trash = layout.slots.firstIndex { $0.role == .trash }.map { layout.geometry.anchor($0).contains(point) } ?? false
        let place:DockCarry.Place
        if trash || !layout.geometry.box.insetBy(dx:-far,dy:-far).contains(point) { place = .away }
        else { place = DockCarry.nearest(stops,to:layout.geometry.edge.vertical ? middle.y:middle.x,last:carry.place) ?? first }
        guard place != carry.place else { return }
        held.bar.carry?.place = place
        look.away = place == .away && carry.pinned
        owner.update()
    }

    private func release() {
        guard let held,let owner,let carry = held.bar.carry else { finish(); return }
        // A hand that slips a little has clicked.
        if farthest < 11,carry.place == first,ProcessInfo.processInfo.systemUptime-held.time < 0.4 {
            finish()
            owner.activate(held.slot,at:held.index,in:held.bar)
            return
        }
        let profile = held.bar.layout.profile.id
        if carry.place == .away,carry.pinned {
            owner.store.changeProfile(profile) { $0 = carry.applied(to:$0) }
            if owner.store.editing == carry.entry.id { owner.store.editing = nil }
            look.gone = true
            settle(after:0.2)
        } else {
            if carry.place == .away { held.bar.carry?.place = .home;owner.update() }
            else { owner.store.changeProfile(profile) { $0 = carry.applied(to:$0) } }
            land()
        }
    }

    /// Puts it back where it was.
    func cancel() {
        guard let held,let owner else { finish(); return }
        held.bar.carry?.place = first
        look.away = false
        owner.update()
        land()
    }

    private func land() {
        guard let held,let owner,let carry = held.bar.carry,let i = held.bar.layout.slots.firstIndex(where:{ $0.id == carry.slot }) else { finish(); return }
        let layout = held.bar.layout,middle = layout.point(layout.geometry.center(i),lift:0)
        let goal = CGRect(x:middle.x-panel.frame.width/2,y:middle.y-panel.frame.height/2,width:panel.frame.width,height:panel.frame.height)
        look.scale = 1
        guard !owner.still else { finish(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.17
            context.timingFunction = CAMediaTimingFunction(name:.easeOut)
            panel.animator().setFrame(goal,display:true)
        }
        settle(after:0.18)
    }
    private var settling:Task<Void,Never>?
    private func settle(after seconds:Double) {
        settling?.cancel()
        settling = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
            self?.finish()
        }
    }
    /// The row shows the icon itself again.
    private func finish() {
        settling?.cancel();settling = nil
        grip = nil
        guard let bar = held?.bar else { return }
        held = nil
        bar.endCarry()
        owner?.update()
        panel.clear()
    }
    func forget(_ bar:DockBarState) {
        if grip?.bar === bar { grip = nil }
        guard held?.bar === bar else { return }
        settling?.cancel();settling = nil
        held = nil
        bar.endCarry()
        panel.clear()
    }
}

private func - (point:CGPoint,size:CGSize) -> CGPoint { CGPoint(x:point.x-size.width,y:point.y-size.height) }

/// The icon in the air.
@MainActor
final class DockFloat:ObservableObject {
    static let scale:CGFloat = 1.1
    @Published var scale:CGFloat = 1
    @Published var away = false
    @Published var gone = false

    static func frame(_ size:CGSize,around middle:CGPoint) -> CGRect {
        let w = max(150,size.width*2+30),h = size.height*2+70
        return CGRect(x:middle.x-w/2,y:middle.y-h/2,width:w,height:h)
    }
}

private struct DockFloatView:View {
    @ObservedObject var look:DockFloat
    let face:DockTileFace
    let size:CGSize
    let still:Bool
    var body:some View {
        ZStack {
            face.frame(width:size.width,height:size.height)
                .shadow(color:.black.opacity(0.32),radius:7,y:5)
                .scaleEffect(look.gone ? 0.25:look.scale).opacity(look.gone ? 0:look.away ? 0.8:1)
            if look.away,!look.gone {
                Text(tr("Прибрати","Remove","Убрать")).font(.system(size:12,weight:.medium)).foregroundStyle(.white)
                    .padding(.horizontal,8).padding(.vertical,5)
                    .background(Color(dock:0x161621).opacity(0.94),in:RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.white.opacity(0.17)))
                    .offset(y:-size.height*DockFloat.scale/2-20).transition(.opacity)
            }
        }
        .foregroundStyle(face.theme.foreground)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .animation(still ? nil:.spring(response:0.25,dampingFraction:0.8),value:look.scale)
        .animation(still ? nil:.easeOut(duration:0.18),value:look.away)
        .animation(still ? nil:.easeIn(duration:0.18),value:look.gone)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
