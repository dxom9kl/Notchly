import Foundation
import CoreGraphics

/// The clock accepts times in seconds from the monotonic host clock. Retiming
/// happens once, shared by every stream. Old samples cannot cross a pause.
struct FilmClock {
    private(set) var start:Double?
    private(set) var pausedAt:Double?
    private(set) var resumedAt:Double?
    private(set) var removed:Double = 0
    mutating func begin(_ host:Double) {
        guard host.isFinite,start == nil else { return }
        start = host
    }
    mutating func pause(_ host:Double) {
        guard let start,host.isFinite,host >= (resumedAt ?? start),pausedAt == nil else { return }
        pausedAt = host
    }
    mutating func resume(_ host:Double) {
        guard let pausedAt,host.isFinite,host >= pausedAt else { return }
        self.pausedAt = nil
        resumedAt = host;removed += host-pausedAt
    }
    func sample(_ host:Double) -> Double? {
        guard let start,pausedAt == nil,host.isFinite,host >= (resumedAt ?? start) else { return nil }
        return max(0,host-start-removed)
    }
    func elapsed(_ host:Double) -> Double {
        guard let start,host.isFinite else { return 0 }
        return max(0,(pausedAt ?? host)-start-removed)
    }
}

enum FilmEffect:String,CaseIterable,Codable,Identifiable {
    case cut,rate,hold,zoom,title,mask,caption
    var id:Self { self }
    var symbol:String {
        switch self {
        case .cut:"scissors"
        case .rate:"speedometer"
        case .hold:"pause.rectangle"
        case .zoom:"plus.magnifyingglass"
        case .title:"textformat"
        case .mask:"checkerboard.rectangle"
        case .caption:"captions.bubble"
        }
    }
    var title:String {
        switch self {
        case .cut:tr("Вирізати","Cut","Вырезать")
        case .rate:tr("Швидкість","Speed","Скорость")
        case .hold:tr("Стоп-кадр","Freeze","Стоп-кадр")
        case .zoom:tr("Масштаб","Zoom","Приближение")
        case .title:tr("Текст","Text")
        case .mask:tr("Приховати","Redact","Скрыть")
        case .caption:tr("Субтитри","Captions","Субтитры")
        }
    }
    var changesTime:Bool { self == .cut || self == .rate || self == .hold }
    var color:UInt32 {
        switch self {
        case .cut:0xff6572
        case .rate:0xffb44f
        case .hold:0xe78e4a
        case .zoom:0x508cfb
        case .title:0xad70ff
        case .mask:0xfa6eaa
        case .caption:0x4cc7a8
        }
    }
}
enum FilmEase:String,Codable,CaseIterable {
    case gentle,smooth,dynamic
    func value(_ fraction:Double) -> Double {
        let t = min(1,max(0,fraction))
        switch self {
        case .gentle:return (1-cos(t*Double.pi))/2
        case .smooth:return t*t*t*(10+t*(-15+6*t))
        case .dynamic:return t == 1 ? 1:1-(1+8*t)*exp(-8*t)+9*exp(-8)*t
        }
    }
}

enum FilmMatte:String,Codable,CaseIterable { case none,box,pill }
enum FilmCover:String,Codable,CaseIterable { case solid,blur,pixels }
enum FilmPointer:String,Codable,CaseIterable { case hidden,arrow,spot,ring }
enum FilmClick:String,Codable,CaseIterable { case none,ripple,halo }
enum FilmFace:String,Codable,CaseIterable { case circle,square,wide,portrait }
enum FilmContainer:String,Codable,CaseIterable { case mp4,gif }
enum FilmQuality:String,Codable,CaseIterable { case compact,balanced,high }

struct FilmPoint:Codable,Equatable {
    var t:Double
    var position:CGPoint
    var pressed = false
}
struct FilmLabel:Codable,Equatable {
    let t:Double
    let label:String
}
struct FilmLens:Codable,Equatable {
    let t:Double
    let center:CGPoint
    let size:CGFloat
}

struct FilmSignals:Codable,Equatable {
    var points = [FilmPoint]()
    var labels = [FilmLabel]()
    var cameras = [FilmLens]()
    var valid:Bool {
        guard points.count <= 2_000_000,labels.count <= 100_000,cameras.count <= 100_000 else { return false }
        var time:Double = 0
        for p in points {
            guard p.t >= time,p.t.isFinite,p.position.filmValid else { return false }
            time = p.t
        }
        time = 0
        for label in labels {
            guard label.t >= time,label.t.isFinite,label.label.count <= 48 else { return false }
            time = label.t
        }
        time = 0
        for camera in cameras {
            guard camera.t >= time,camera.t.isFinite,camera.center.filmValid,(0.02...1).contains(camera.size) else { return false }
            time = camera.t
        }
        return true
    }
    /// Bound movement telemetry in time and space. The absence of a new point
    /// while the pointer is still is useful for automatic hiding in the editor.
    mutating func point(_ next:FilmPoint) {
        guard points.count < 2_000_000,next.t >= (points.last?.t ?? 0),next.position.filmValid else { return }
        if let last = points.last,last.pressed == next.pressed {
            if next.t-last.t < 1/125 || last.position == next.position { return }
        }
        points.append(next)
    }
    func pointer(_ time:Double,smooth:CGFloat = 0.3) -> FilmPoint? {
        guard let i = points.filmLast(time,by:\.t) else { return nil }
        var now = points[i]
        if i+1 < points.count {
            let later = points[i+1]
            let pause = later.t-now.t
            if pause > 0,pause < 0.23 {
                now.position = now.position.toward(later.position,(time-now.t)/pause)
            }
        }
        guard smooth > 0,!now.pressed else { return now }
        var x = now.position.x,y = now.position.y,weights = CGFloat(1)
        for j in max(0,i-10)..<i {
            let age = time-points[j].t
            if age > 0.25 { continue }
            let w = exp(-age/max(0.001,Double(smooth)*0.07))*smooth
            x += points[j].position.x*w;y += points[j].position.y*w;weights += w
        }
        now.position = CGPoint(x:x/weights,y:y/weights)
        return now
    }
    func click(_ t:Double) -> FilmPoint? {
        guard let i = points.filmLast(t,by:\.t) else { return nil }
        for j in stride(from:i,through:0,by:-1) {
            if t-points[j].t > 0.68 { break }
            if points[j].pressed && (j == 0 || !points[j-1].pressed) { return points[j] }
        }
        return nil
    }
    func key(_ t:Double) -> FilmLabel? {
        guard let i = labels.filmLast(t,by:\.t),t-labels[i].t < 1.35 else { return nil }
        return labels[i]
    }
    func camera(_ t:Double) -> FilmLens? {
        guard let i = cameras.filmLast(t,by:\.t) else { return nil }
        return cameras[i]
    }
}

extension Array {
    func filmLast(_ time:Double,by key:KeyPath<Element,Double>) -> Int? {
        var lo = 0,hi = count
        while lo < hi {
            let mid = lo+(hi-lo)/2
            if self[mid][keyPath:key] <= time { lo = mid+1 } else { hi = mid }
        }
        return lo == 0 ? nil:lo-1
    }
}

struct FilmBlock:Codable,Equatable,Identifiable {
    var id = UUID()
    var effect:FilmEffect
    /// Half-open intervals in source seconds. A hold adds time at start.
    var start:Double
    var end:Double
    var value:Double = 1
    var area = CGRect(x:0.24,y:0.38,width:0.52,height:0.24)
    var focus = CGPoint(x:0.5,y:0.5)
    var follow = false
    var automatic = false
    var easing:FilmEase = .smooth
    var fade:Double = 0.2
    var color:UInt32 = 0xffffff
    var background:UInt32 = 0x12121a
    var content = ""
    var font = ""
    var size:CGFloat = 0.048
    var bold = true
    var italic = false
    var edge = false
    var align = 1
    var matte = FilmMatte.pill
    var cover = FilmCover.solid

    init(_ effect:FilmEffect,at t:Double,duration:Double) {
        self.effect = effect
        start = max(0,min(t,duration-min(0.25,duration)))
        end = min(duration,start+(effect == .cut || effect == .hold ? 1.0:2.5))
        switch effect {
        case .rate:value = 2
        case .zoom:value = 2;fade = 0.38
        case .title:content = tr("Текст","Text")
        case .mask:color = 0x0c0c10;fade = 0
        case .caption:
            area = .init(x:0.1,y:0.78,width:0.8,height:0.17);size = 0.034;fade = 0
        default:break
        }
    }
    var length:Double { end-start }
    func power(_ time:Double) -> Double {
        guard time >= start,time < end else { return 0 }
        let pad = min(fade,length/2)
        return pad > 0 ? easing.value(min(time-start,end-time)/pad):1
    }
    func valid(_ duration:Double) -> Bool {
        guard start >= 0,start < duration,end > start,end <= duration+0.0001,
              area.filmValid,focus.filmValid,content.utf8.count <= 8000,font.utf8.count <= 160,
              (0.005...0.35).contains(size),(0...2).contains(align),(0...30).contains(fade) else { return false }
        switch effect {
        case .rate:return (0.25...10).contains(value)
        case .hold:return (0.1...30).contains(value)
        case .zoom:return (1.2...5).contains(value)
        default:return value.isFinite
        }
    }
}

struct FilmStyle:Codable,Equatable {
    var frame = StudioFrame()
    var backdrop:UInt32?
    var wallpaper:Data?
    var cursor = FilmPointer.arrow
    var size:CGFloat = 1
    var smooth:CGFloat = 0.35
    var idle = true
    var typing = true
    var tilt = true
    var trail = false
    var loop = false
    var click = FilmClick.ripple
    var accent:UInt32 = 0x738cff
    var keys = true
    var keyTop = false
    var keyboardDark = true
    var subtitles = true
    var camera = true
    var face = FilmFace.circle
    var mirror = true
    var shrink = true
    var cameraPos:CGPoint?
    var cameraSize:CGFloat = 0.23
    var volumes:[Double] = [1,1]
    var mix = true
    var valid:Bool {
        frame.valid && (wallpaper?.count ?? 0) < 16_000_000 && (0.2...4).contains(size) && (0...1).contains(smooth)
            && cameraPos?.filmValid != false && (0.02...1).contains(cameraSize) && volumes.count <= 12
            && volumes.allSatisfy { (0...2).contains($0) }
    }
}

struct FilmEdit:Equatable,Codable {
    var start = 0.0
    var end:Double
    var crop:CGRect = .filmUnit
    var blocks = [FilmBlock]()
    var style = FilmStyle()
    init(_ duration:Double) { end = duration }
    func valid(_ duration:Double) -> Bool {
        start >= 0 && end > start && end <= duration+0.0001 && crop.filmValid && style.valid &&
            blocks.count <= 10000 && Set(blocks.map(\.id)).count == blocks.count && blocks.allSatisfy { $0.valid(duration) }
    }
    mutating func zooms(for signals:FilmSignals,amount:Double,curve:FilmEase) {
        let previous = blocks.filter { $0.effect == .zoom && $0.automatic }
        blocks.removeAll { $0.effect == .zoom && $0.automatic }
        let capacity = min(2048,10000-blocks.count)
        guard capacity > 0,amount.isFinite else { return }
        let cuts = blocks.filter { $0.effect == .cut }.sorted { $0.start < $1.start }
        let manual = blocks.filter { $0.effect == .zoom }.sorted { $0.start < $1.start }
        var nextCut = 0,nextZoom = 0
        var result = [FilmBlock]()
        for (i,tap) in signals.points.enumerated() where tap.t >= start && tap.t < end && tap.pressed {
            if i > 0,signals.points[i-1].pressed { continue }
            // Signals are in time order. Walk the sorted bounds once, even
            // for a long recording with thousands of cuts and manual zooms.
            guard tap.position.filmValid,crop.contains(tap.position) else { continue }
            while nextCut < cuts.count && cuts[nextCut].end <= tap.t { nextCut += 1 }
            if nextCut < cuts.count,cuts[nextCut].start <= tap.t { continue }
            let a = max(start,tap.t-0.38),b = min(end,tap.t+1.4)
            while nextZoom < manual.count && manual[nextZoom].end <= a { nextZoom += 1 }
            if nextZoom < manual.count,manual[nextZoom].start < b { continue }
            if let last = result.last,last.end+0.32 >= a,
               nextZoom == 0 || manual[nextZoom-1].end <= last.end {
                result[result.count-1].end = b;continue
            }
            guard b-a >= 0.3,result.count < capacity else { continue }
            var entry = FilmBlock(.zoom,at:a,duration:end)
            entry.start = a;entry.end = b;entry.value = min(5,max(1.2,amount));entry.follow = true
            entry.focus = tap.position;entry.automatic = true;entry.easing = curve
            result.append(entry)
        }
        // Keep selection and undo stable when the same action is repeated.
        for i in result.indices where previous.indices.contains(i) && previous[i].start == result[i].start {
            result[i].id = previous[i].id
        }
        blocks.append(contentsOf:result)
    }
    func focus(at t:Double,signals:FilmSignals) -> (CGPoint,CGFloat) {
        guard let effect = blocks.last(where:{ $0.effect == .zoom && $0.start <= t && t < $0.end }) else {
            return (CGPoint(x:crop.midX,y:crop.midY),1)
        }
        let point = effect.follow ? signals.pointer(t,smooth:0.95)?.position ?? effect.focus:effect.focus
        return (point,1+(effect.value-1)*effect.power(t))
    }
    /// Zoom by cropping inside the original source. Clamp before resampling to
    /// avoid a transparent sliver at the edge of an off-center zoom.
    func viewport(at t:Double,signals:FilmSignals) -> CGRect {
        let (point,factor) = focus(at:t,signals:signals)
        let w = crop.width/factor,h = crop.height/factor
        return CGRect(x:min(crop.maxX-w,max(crop.minX,point.x-w*0.5)),y:min(crop.maxY-h,max(crop.minY,point.y-h*0.5)),
                      width:w,height:h)
    }
}

extension CGPoint {
    var filmValid:Bool { (0...1).contains(x) && (0...1).contains(y) }
    func toward(_ other:CGPoint,_ mix:CGFloat) -> CGPoint {
        .init(x:x+(other.x-x)*mix,y:y+(other.y-y)*mix)
    }
}
extension CGRect {
    static let filmUnit = CGRect(x:0,y:0,width:1,height:1)
    var filmValid:Bool {
        origin.filmValid && width >= 0.0001 && height >= 0.0001 && maxX <= 1.00001 && maxY <= 1.00001
    }
    func using(_ size:CGSize) -> CGRect { applying(.init(scaleX:size.width,y:size.height)) }
    func constrained() -> CGRect {
        let w = min(1,max(0.005,width)),h = min(1,max(0.005,height))
        return .init(x:min(1-w,max(0,origin.x)),y:min(1-h,max(0,origin.y)),width:w,height:h)
    }
}
