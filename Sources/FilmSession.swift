import AppKit

enum FilmAfter:String,CaseIterable {
    case edit,show,copy,both
    var title:String {
        switch self {
        case .edit:tr("Редактор","Editor","Редактор")
        case .show:tr("Зберегти й показати у Finder","Save and show in Finder","Сохранить и показать в Finder")
        case .copy:tr("Скопіювати","Copy")
        case .both:tr("Зберегти й скопіювати","Save and copy","Сохранить и скопировать")
        }
    }
    var copies:Bool { self == .copy || self == .both }
    var saves:Bool { self == .show || self == .both }
}

struct FilmSession {
    var plan:FilmLivePlan
    let format:FilmContainer
    let pixels:CGSize
    var count:Int
    var hud:Bool
    var pointer:Bool
    var clicks:Bool
    var shortcuts = false
    var cameraEdge:CGFloat
    var corner:String
    var round:Bool
    var after:FilmAfter
    var systemGain:Double
    var micGain:Double
    var mix:Bool
    static let rates = [15,24,30,60,120]
    static let delays = [0,3,5,10,30]
    static let corners = ["tl","tr","bl","br"]
    static let reserve:Int64 = 256*1024*1024

    init(_ options:StudioOptions,pixels:CGSize,gif:Bool) {
        let fps = Int(options.number("film.fps",30,15...120))
        let delay = Int(options.number("film.count",3,0...30))
        let position = options.options["film.corner"] ?? "br"
        let pixels = FilmLivePlan.even(pixels)
        self.pixels = pixels
        format = gif ? .gif:.mp4
        plan = FilmLivePlan(size:pixels,fps:Self.rates.contains(fps) ? fps:30,
                            system:!gif && options.flag("film.system"),
                            microphone:!gif && options.flag("film.mic"),camera:options.flag("film.camera"),
                            micID:options.options["film.micID"],cameraID:options.options["film.cameraID"])
        count = Self.delays.contains(delay) ? delay:3
        hud = options.flag("film.hud",true)
        pointer = options.flag("film.cursor",true)
        clicks = options.flag("film.click",true)
        round = options.flag("film.circle",true)
        corner = Self.corners.contains(position) ? position:"br"
        cameraEdge = options.number("film.cameraSize",165,80...480)
        after = FilmAfter(rawValue:options.options["film.finish"] ?? "") ?? .edit
        systemGain = options.number("film.systemGain",1,0...2)
        micGain = options.number("film.micGain",1,0...2)
        mix = options.flag("film.mix",true)
    }
    var availableSizes:[CGSize] {
        let side = max(pixels.width,pixels.height)
        return ([pixels]+FilmExport.sides.filter { CGFloat($0)<side }.map {
            FilmLivePlan.even(.init(width:pixels.width*CGFloat($0)/side,height:pixels.height*CGFloat($0)/side))
        }).filter { min($0.width,$0.height) >= 16 && max($0.width,$0.height) <= 8192 }
    }
    func style(_ edit:inout FilmEdit,channels:[FilmChannel]) {
        edit.style.cursor = pointer ? .arrow:.hidden
        edit.style.click = clicks ? .ripple:.none
        edit.style.keys = shortcuts
        edit.style.camera = plan.camera && channels.contains(.camera)
        edit.style.face = round ? .circle:.square
        edit.style.volumes = channels.compactMap { $0 == .microphone ? micGain:$0 == .system ? systemGain:nil }
        edit.style.mix = mix
    }
    static func space(_ bytes:Int64?) -> Bool { bytes.map { $0 >= reserve } ?? true }
    static func space(at file:URL) -> Bool {
        let folder = file.deletingLastPathComponent()
        let available = try? folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey,.volumeAvailableCapacityKey])
        return space(available?.volumeAvailableCapacityForImportantUsage ?? available?.volumeAvailableCapacity.map(Int64.init))
    }

    /// Only labelled command/control shortcuts. Neither Option-only text,
    /// input strings nor secure input are inspected, buffered or serialized.
    static func shortcut(key:UInt16,flags:NSEvent.ModifierFlags,secure:Bool,repeatKey:Bool) -> String? {
        guard !secure,!repeatKey,flags.contains(.command) || flags.contains(.control),
              let key = KeyCombo(code:key,flags:flags) else { return nil }
        return key.label
    }
    static func clock(_ t:Double,precise:Bool = false) -> String {
        let ticks = Int(min(1_000_000,max(0,t.isFinite ? t:0))*10+0.001)
        let n = ticks/10
        let text = n>=3600 ? String(format:"%d:%02d:%02d",n/3600,n/60%60,n%60) : String(format:"%d:%02d",n/60,n%60)
        return precise ? text+"."+String(ticks%10):text
    }
}

/// A reduced recorder must still have a real, clickable stop button. A
/// desktop's visibleFrame explicitly excludes its menu bar. Use the full
/// display and, on notched Macs, the safe areas on either side of the camera.
struct FilmStopAccess {
    let itemVisible:Bool
    let windowVisible:Bool
    let onScreen:Bool
    let button:CGRect
    let screen:CGRect
    let menuAreas:[CGRect]
    var reachable:Bool {
        guard itemVisible,windowVisible,onScreen,
              button.width >= 12,button.height >= 12,screen.contains(button),
              button.midY > screen.maxY-64 else { return false }
        return menuAreas.isEmpty || menuAreas.contains { $0.insetBy(dx:-0.5,dy:-0.5).contains(button) }
    }
}

/// AppKit uses bottom-left coordinates. Movies and project data use a normalised,
/// top-left origin on the selected display, even on a screen left of the main one.
struct FilmArea {
    let frame:CGRect
    var edge:CGFloat { min(frame.width,frame.height) }
    var inset:CGFloat { min(15,max(0,(edge-80)/4)) }
    func point(_ point:CGPoint) -> CGPoint? {
        guard frame.contains(point),edge > 0 else { return nil }
        return CGPoint(x:(point.x-frame.minX)/frame.width,y:(frame.maxY-point.y)/frame.height)
    }
    func positioned(_ size:CGFloat,at point:CGPoint,snap:Bool = false) -> CGRect {
        let side = min(max(1,edge-2*inset),max(80,min(480,size)))
        let bounds = frame.insetBy(dx:inset,dy:inset)
        func align(_ p:CGFloat,_ lo:CGFloat,_ hi:CGFloat) -> CGFloat {
            let x = p-side/2,b = hi-side
            if snap && abs(x-lo)<19 { return lo }
            if snap && abs(x-b)<19 { return b }
            return max(lo,min(b,x))
        }
        return .init(x:align(point.x,bounds.minX,bounds.maxX),y:align(point.y,bounds.minY,bounds.maxY),width:side,height:side)
    }
    func camera(_ corner:String,size:CGFloat) -> CGRect {
        positioned(size,at:.init(x:corner.hasSuffix("l") ? frame.minX:frame.maxX,y:corner.hasPrefix("t") ? frame.maxY:frame.minY))
    }
    func position(_ camera:CGRect) -> FilmLens? {
        guard let location = point(CGPoint(x:camera.midX,y:camera.midY)) else { return nil }
        return FilmLens(t:0,center:location,size:min(1,max(0.02,camera.width/edge)))
    }
}
