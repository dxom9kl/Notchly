import Foundation
import CoreGraphics

enum StudioHandle:Equatable {
    case corner(Int), end(Int), focus, spin

    /// Selection handles stay the same size on screen as the photo zooms.
    static func positions(_ layer:StudioLayer,zoom:CGFloat) -> [(StudioHandle,CGPoint)] {
        if layer.tool.linear {
            return layer.points.enumerated().map { (.end($0.offset),$0.element) }
        }
        let b = layer.box
        var values = [CGPoint(x:b.minX,y:b.minY),CGPoint(x:b.maxX,y:b.minY),
                      CGPoint(x:b.maxX,y:b.maxY),CGPoint(x:b.minX,y:b.maxY)].enumerated().map {
            (StudioHandle.corner($0.offset),$0.element.studioRotated(around:layer.center,radians:layer.angle))
        }
        if layer.tool.rotates {
            let spin = CGPoint(x:b.midX,y:b.minY-22/max(0.001,zoom))
            values.append((.spin,spin.studioRotated(around:layer.center,radians:layer.angle)))
        }
        if let p = layer.focus,layer.tool == .lens || layer.tool == .number {
            values.append((.focus,p.studioRotated(around:layer.center,radians:layer.angle)))
        }
        return values
    }
    static func hit(_ layer:StudioLayer,_ point:CGPoint,zoom:CGFloat) -> StudioHandle? {
        guard !layer.locked,!layer.hidden else { return nil }
        return positions(layer,zoom:zoom).reversed().first { _,p in
            hypot(point.x-p.x,point.y-p.y)*zoom <= 8
        }?.0
    }
}

struct StudioGuide:Equatable {
    var vertical:CGFloat?
    var horizontal:CGFloat?
    mutating func snap(_ delta:CGPoint,frame:CGRect,in page:StudioPage,excluding ids:Set<UUID>,distance:CGFloat) -> CGPoint {
        var dx:CGFloat = distance,dy:CGFloat = distance
        let b = frame.offsetBy(dx:delta.x,dy:delta.y)
        let xs = [b.minX,b.midX,b.maxX], ys = [b.minY,b.midY,b.maxY]
        func match(_ rect:CGRect) {
            for x in [rect.minX,rect.midX,rect.maxX] {
                for edge in xs where abs(x-edge) < abs(dx) { dx = x-edge;vertical = x }
            }
            for y in [rect.minY,rect.midY,rect.maxY] {
                for edge in ys where abs(y-edge) < abs(dy) { dy = y-edge;horizontal = y }
            }
        }
        match(page.crop)
        for layer in page.layers where !layer.hidden && !ids.contains(layer.id) { match(layer.box) }
        return CGPoint(x:delta.x+(vertical == nil ? 0:dx),y:delta.y+(horizontal == nil ? 0:dy))
    }
}

/// Gesture state is separate from StudioEdits so all intermediate points
/// produce one undo record. Re-evaluate from the starting pose on every drag.
struct StudioGesture {
    enum Mode:Equatable {
        case create, move, control(UUID,StudioHandle), marquee, crop
    }
    var start:CGPoint
    var zoom:CGFloat
    var original:StudioPage
    var mode:Mode
    var selection:Set<UUID>
    var seed:StudioLayer?
    private(set) var rect:CGRect?
    private(set) var guide = StudioGuide()
    private(set) var changed = false
    private var initialSelection:Set<UUID>

    init(page:StudioPage,tool:StudioTool,style:StudioStyle,selected:Set<UUID>,at start:CGPoint,
         zoom:CGFloat,shift:Bool = false,copy:Bool = false,stamp:String = "👍",pressure:CGFloat = 1,
         number:Int? = nil) {
        original = page
        self.start = start
        self.zoom = max(0.001,zoom)
        selection = selected
        initialSelection = []
        mode = .marquee
        switch tool {
        case .select:
            if selected.count == 1,let layer = page.layers.first(where:{ selected.contains($0.id) }),
               let which = StudioHandle.hit(layer,start,zoom:self.zoom) {
                mode = .control(layer.id,which)
                return
            }
            if let hit = page.top(at:start,tolerance:4/self.zoom) {
                if shift {
                    if selected.contains(hit.id) { selection.remove(hit.id);initialSelection = selection;return }
                    selection.insert(hit.id)
                } else if !selection.contains(hit.id) { selection = [hit.id] }
                if copy { selection = original.duplicate(selection,by:.zero) }
                mode = .move
            } else {
                selection = shift ? selected:[]
                initialSelection = selection
            }
        case .crop: mode = .crop; selection = []
        case .eyedropper,.image:break
        default:
            mode = .create
            var draft = StudioLayer(tool,.init(origin:start,size:.zero),style:style)
            if tool == .stamp { draft.text = stamp }
            // Letters stand upright for whoever looks at a turned or mirrored picture.
            if [.text,.number,.stamp].contains(tool) {
                draft.angle = -CGFloat(page.turns)*CGFloat.pi/2
                draft.unmirrorX = page.flipX;draft.unmirrorY = page.flipY
            }
            if tool == .number { draft.number = min(3999,max(1,number ?? page.nextNumber)) }
            if tool.path { draft.points = [start];draft.pressures = [min(1,max(0,pressure))] }
            seed = draft
            selection = [draft.id]
        }
    }

    mutating func update(_ p:CGPoint,pressure:CGFloat = 1,shift:Bool = false,
                         free:Bool = false,aspect:CGFloat? = nil) -> StudioPage {
        guard p.studioValid else { return original }
        var page = original
        guide = .init()
        let travel = hypot(p.x-start.x,p.y-start.y)
        if travel*zoom >= 2 { changed = true }
        switch mode {
        case .marquee:
            let box = CGRect.studioBox(start,p)
            rect = box
            selection = initialSelection
            if changed {
                for layer in page.layers where !layer.hidden && !layer.locked && box.intersects(layer.box) {
                    selection.insert(layer.id)
                }
            }
        case .crop:
            let box = CGRect.studioBox(start,p,aspect:shift ? 1:aspect).integral
            rect = free ? box:box.intersection(page.crop)
        case .move:
            guard changed else { return page }
            let selected = page.layers.filter { selection.contains($0.id) && !$0.locked && !$0.hidden }
            let bounds = selected.reduce(CGRect.null) { $0.union($1.box) }
            guard !bounds.isNull else { return page }
            var delta = CGPoint(x:p.x-start.x,y:p.y-start.y)
            if shift {
                if abs(delta.y)>abs(delta.x) { delta.x = 0 } else { delta.y = 0 }
            }
            if !free {
                let snap = guide.snap(delta,frame:bounds,in:page,excluding:selection,distance:4/zoom)
                if !shift || delta.x != 0 { delta.x = snap.x } else { guide.vertical = nil }
                if !shift || delta.y != 0 { delta.y = snap.y } else { guide.horizontal = nil }
            }
            for i in page.layers.indices {
                let layer = page.layers[i]
                if selection.contains(layer.id),!layer.locked,!layer.hidden { page.layers[i] = layer.moved(x:delta.x,y:delta.y) }
            }
        case .control(let id,let handle):
            guard changed,let i = page.layers.firstIndex(where:{ $0.id == id }) else { return page }
            let item = page.layers[i]
            let origin = item.center
            let local = p.studioRotated(around:origin,radians:-item.angle)
            switch handle {
            case .end(let end):
                guard item.points.count == 2 else { return page }
                let point = shift ? p.studioSnapped(from:item.points[1-end]):p
                page.layers[i].points[end] = point
                page.layers[i].updateBounds()
            case .focus:page.layers[i].focus = local
            case .spin:
                let from = atan2(start.y-origin.y,start.x-origin.x)
                let to = atan2(p.y-origin.y,p.x-origin.x)
                var angle = (item.angle+to-from).truncatingRemainder(dividingBy:2*CGFloat.pi)
                if shift { angle = (angle/(.pi/2)).rounded()*(.pi/2) }
                page.layers[i].angle = angle
            case .corner(let index):
                let b = item.box
                let anchor = CGPoint(x:index == 0 || index == 3 ? b.maxX:b.minX,
                                     y:index <= 1 ? b.maxY:b.minY)
                let equal = [.lens,.stamp,.number].contains(item.tool)
                let ratio = (shift || (!free && item.tool == .image)) ? b.width/max(1,b.height):nil
                var box = CGRect.studioBox(anchor,local,aspect:equal ? 1:ratio)
                guard min(box.width,box.height) >= 0.5 else { return page }
                let center = CGPoint(x:box.midX,y:box.midY).studioRotated(around:origin,radians:item.angle)
                box = box.offsetBy(dx:center.x-box.midX,dy:center.y-box.midY)
                page.layers[i] = item.fitted(to:box)
            }
        case .create:
            guard var layer = seed else { return page }
            let style = layer.style
            let endpoint = shift ? p.studioSnapped(from:start):p
            let unit = page.scale
            switch layer.tool {
            case .line,.arrow,.ruler:
                layer.points = [start,endpoint]
                layer.updateBounds()
            case .pen,.marker:
                if shift {
                    layer.points = [start,endpoint]
                    layer.pressures = [layer.pressures.first ?? 1,min(1,max(0,pressure))]
                } else if let last = layer.points.last,
                          hypot(p.x-last.x,p.y-last.y)*zoom > 0.45,layer.points.count < 49999 {
                    layer.points.append(p)
                    layer.pressures.append(min(1,max(0,pressure)))
                }
                layer.updateBounds()
                seed = layer
            case .number,.stamp,.lens:
                let d = layer.tool == .lens ? 144*unit:layer.tool == .number ? style.fontSize*1.8:style.fontSize*1.2
                let center = layer.tool == .number ? start:p
                layer.box = .init(x:center.x-d/2,y:center.y-d/2,width:d,height:d)
                if layer.tool == .number,changed || layer.style.pointer {
                    let tail = changed ? endpoint:CGPoint(x:start.x+d*1.1,y:start.y+d*0.86)
                    layer.focus = layer.angle == 0 ? tail:tail.studioRotated(around:center,radians:-layer.angle)
                    layer.style.pointer = true
                }
                if layer.tool == .lens { layer.focus = start }
            case .text:
                // Counted the way people see it, because the picture may be turned.
                let map = page.map,a = map.output(start)
                var seen = changed ? CGRect.studioBox(a,map.output(p)):CGRect(origin:a,size:.init(width:9*style.fontSize,height:1.55*style.fontSize))
                seen.size.width = max(2*style.fontSize,seen.width)
                seen.size.height = max(1.4*style.fontSize,seen.height)
                let mid = map.source(.init(x:seen.midX,y:seen.midY))
                layer.box = .init(x:mid.x-seen.width/2,y:mid.y-seen.height/2,width:seen.width,height:seen.height)
            default:
                layer.box = CGRect.studioBox(start,p,aspect:shift ? 1:nil)
            }
            if layer.valid && (changed || !layer.tool.linear) { page.layers.append(layer) }
        }
        return page
    }

    func result(_ value:StudioPage) -> StudioPage {
        var page = value
        if mode == .crop,let rect,changed,rect.studioValid,rect.size.studioAllowed { page.crop = rect }
        return page.valid ? page:original
    }
}
