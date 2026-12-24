import Foundation
import CoreGraphics

/// Pixel coordinates in the original image, with the origin at its top left.
/// Rotating or cropping the view never rewrites points in a pen stroke.
enum StudioTool: String, CaseIterable, Codable, Identifiable {
    case select, crop, pen, line, arrow, rectangle, oval, marker, text, number, redact, spotlight, lens, stamp, image, ruler, eyedropper
    var id: Self { self }
    var title: String {
        switch self {
        case .select: tr("Вибрати","Select")
        case .crop: tr("Обрізати","Crop")
        case .pen: tr("Олівець","Pen")
        case .line: tr("Лінія","Line")
        case .arrow: tr("Стрілка","Arrow")
        case .rectangle: tr("Прямокутник","Rectangle")
        case .oval: tr("Овал","Oval")
        case .marker: tr("Маркер","Highlight")
        case .text: tr("Текст","Text")
        case .number: tr("Нумерація","Number")
        case .redact: tr("Приховати","Redact")
        case .spotlight: tr("Підсвітити","Spotlight")
        case .lens: tr("Лупа","Magnify")
        case .stamp: tr("Штамп","Stamp")
        case .image: tr("Зображення","Image")
        case .ruler: tr("Лінійка","Measure")
        case .eyedropper: tr("Піпетка","Pick color")
        }
    }
    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .crop: "crop"
        case .pen: "pencil.tip"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .oval: "oval"
        case .marker: "highlighter"
        case .text: "textformat"
        case .number: "1.circle"
        case .redact: "checkerboard.rectangle"
        case .spotlight: "flashlight.on.fill"
        case .lens: "plus.magnifyingglass"
        case .stamp: "face.smiling"
        case .image: "photo.badge.plus"
        case .ruler: "ruler"
        case .eyedropper: "eyedropper"
        }
    }
    var key: String {
        switch self {
        case .select: "v"
        case .crop: "c"
        case .pen: "p"
        case .line: "l"
        case .arrow: "a"
        case .rectangle: "r"
        case .oval: "o"
        case .marker: "h"
        case .text: "t"
        case .number: "n"
        case .redact: "b"
        case .spotlight: "s"
        case .lens: "z"
        case .stamp: "e"
        case .image: "i"
        case .ruler: "m"
        case .eyedropper: "k"
        }
    }
    var path: Bool { self == .pen || self == .marker || linear }
    var linear: Bool { self == .line || self == .arrow || self == .ruler }
    var rotates: Bool { [.text,.rectangle,.oval,.stamp,.number,.image].contains(self) }
}

enum StudioLine: String, Codable, CaseIterable { case solid, dash, dots }
enum StudioFill: String, Codable, CaseIterable { case stroke, both, fill }
enum StudioTip: String, Codable, CaseIterable { case point, broad, both, open, circle, sketch }
enum StudioAlignment: String, Codable, CaseIterable { case left, center, right }
enum StudioCover: String, Codable, CaseIterable {
    case solid, pixels, blur, sample
    var title: String {
        switch self {
        case .solid: tr("Суцільний","Opaque")
        case .pixels: tr("Мозаїка","Pixelate")
        case .blur: tr("Розмиття","Blur")
        case .sample: tr("Колір краю","Edge color")
        }
    }
}
enum StudioCount: String, Codable, CaseIterable {
    case decimal, roman, upper, lower
    func label(_ number: Int) -> String {
        var n = min(3999,max(1,number)), result = ""
        switch self {
        case .decimal: return String(n)
        case .upper, .lower:
            repeat {
                n -= 1
                result = String(UnicodeScalar(65+n%26)!) + result
                n /= 26
            } while n > 0
            return self == .lower ? result.lowercased():result
        case .roman:
            for (value,letter) in [(1000,"M"),(900,"CM"),(500,"D"),(400,"CD"),(100,"C"),(90,"XC"),(50,"L"),(40,"XL"),(10,"X"),(9,"IX"),(5,"V"),(4,"IV"),(1,"I")] {
                while n >= value { result += letter; n -= value }
            }
            return result
        }
    }
}

struct StudioStyle: Codable, Equatable {
    var color: UInt32 = 0xff504d
    var fillColor: UInt32 = 0xffc55e
    var opacity: CGFloat = 1
    var width: CGFloat = 6
    var corner: CGFloat = 14
    var line = StudioLine.solid
    var fill = StudioFill.stroke
    var tip = StudioTip.point
    var cover = StudioCover.solid
    var strength: CGFloat = 24
    var zoom: CGFloat = 2
    var font = ""
    var fontSize: CGFloat = 38
    var bold = true, italic = false, underline = false, strike = false
    var textFill = false, textStroke = false
    var alignment = StudioAlignment.left
    var count = StudioCount.decimal
    var pointer = false
    var pointsUnit = false
    var smooth = true
    var pressure = true
    var shadow = false
    static func initial(_ tool: StudioTool) -> Self {
        var s = Self()
        switch tool {
        case .marker: s.opacity = 0.42; s.width = 32; s.color = 0xffe344; s.pressure = false
        case .redact: s.color = 0x181821; s.corner = 0
        case .spotlight: s.opacity = 0.68; s.width = 2; s.color = 0xffffff
        case .lens: s.color = 0xffffff; s.width = 5; s.shadow = true
        case .ruler: s.color = 0x3784ff; s.width = 2; s.fontSize = 20
        case .text: s.fillColor = 0x10111a
        case .stamp: s.fontSize = 82
        case .arrow: s.shadow = true
        default: break
        }
        return s
    }
    var valid: Bool {
        (0...1).contains(opacity) && (0...256).contains(width) && (0...2048).contains(corner)
        && (1...256).contains(strength) && (1.1...6).contains(zoom) && (4...2048).contains(fontSize) && font.count < 256
    }
}

struct StudioLayer: Identifiable, Equatable, Codable {
    var id = UUID()
    var tool: StudioTool
    var box: CGRect
    var style: StudioStyle
    var points: [CGPoint] = []
    var pressures: [CGFloat] = []
    var angle: CGFloat = 0
    var text = ""
    var number = 1
    var asset: UUID?
    /// For a detached lens or a number with a leader.
    var focus: CGPoint?
    var hidden = false, locked = false
    var translated:Bool?
    var unmirrorX:Bool?
    var unmirrorY:Bool?

    init(_ tool:StudioTool,_ box:CGRect,style:StudioStyle? = nil) {
        self.tool = tool
        self.box = box.standardized
        self.style = style ?? .initial(tool)
    }
    var center: CGPoint { CGPoint(x:box.midX,y:box.midY) }
    var valid: Bool {
        guard tool != .select, tool != .crop, tool != .eyedropper, box.studioValid,
              style.valid, angle.isFinite, abs(angle) < 100000, text.utf8.count <= 100000,
              (1...3999).contains(number), points.count <= 50000, pressures.count <= points.count,
              pressures.allSatisfy({ (0...1).contains($0) }), points.allSatisfy(\.studioValid),
              focus?.studioValid != false else { return false }
        if tool.linear { return points.count == 2 }
        if tool.path { return !points.isEmpty }
        return (tool != .image || asset != nil) && box.width > 0 && box.height > 0
    }
    var displayName: String {
        if tool == .number { return style.count.label(number) }
        if tool == .text || tool == .stamp { return String(text.prefix(42)) }
        return tool.title
    }
    mutating func updateBounds() {
        guard tool.path, let a = points.first else { return }
        var x1 = a.x,x2 = a.x,y1 = a.y,y2 = a.y
        for p in points.dropFirst() { x1 = min(x1,p.x); y1 = min(y1,p.y); x2 = max(x2,p.x); y2 = max(y2,p.y) }
        box = CGRect(x:x1,y:y1,width:max(0.5,x2-x1),height:max(0.5,y2-y1))
    }
    func moved(x:CGFloat,y:CGFloat) -> Self {
        var layer = self
        layer.box = box.offsetBy(dx:x,dy:y)
        layer.points = points.map { CGPoint(x:$0.x+x,y:$0.y+y) }
        if let p = focus, tool != .lens { layer.focus = CGPoint(x:p.x+x,y:p.y+y) }
        return layer
    }
    func fitted(to rect:CGRect) -> Self {
        var layer = self
        let sx = rect.width/max(0.5,box.width), sy = rect.height/max(0.5,box.height)
        layer.points = points.map { CGPoint(x:rect.minX+($0.x-box.minX)*sx,y:rect.minY+($0.y-box.minY)*sy) }
        layer.box = rect.standardized
        if tool == .number || tool == .stamp { layer.style.fontSize = min(1024,max(8,style.fontSize * min(sx,sy))) }
        return layer
    }
    func hit(_ point:CGPoint,tolerance:CGFloat) -> Bool {
        guard !hidden, !locked else { return false }
        let p = point.studioRotated(around:center,radians:-angle)
        let t = tolerance + style.width / 2
        guard box.insetBy(dx:-t,dy:-t).contains(p) else { return false }
        if tool == .oval || tool == .number || tool == .lens {
            let dx = (p.x-center.x)/max(0.5,box.width/2+t)
            let dy = (p.y-center.y)/max(0.5,box.height/2+t)
            return dx*dx+dy*dy <= 1
        }
        if !tool.path { return true }
        if points.count == 1,let a = points.first { return hypot(p.x-a.x,p.y-a.y) <= t }
        return zip(points,points.dropFirst()).contains { a,b in
            let x = b.x-a.x, y = b.y-a.y
            let f = max(0,min(1,((p.x-a.x)*x+(p.y-a.y)*y)/max(0.0001,x*x+y*y)))
            return hypot(p.x-a.x-x*f,p.y-a.y-y*f) <= t
        }
    }
}

enum StudioLook: String, CaseIterable, Codable {
    case original, noir, mono, sepia, chrome, fade, instant, vivid
    var title: String {
        switch self {
        case .original: tr("Оригінал","Original")
        case .noir: "Noir"
        case .mono: tr("Моно","Mono")
        case .sepia: tr("Сепія","Sepia")
        case .chrome: tr("Хром","Chrome")
        case .fade: tr("Матова","Fade","Матовая")
        case .instant: "Instant"
        case .vivid: tr("Яскрава","Vivid")
        }
    }
}
struct StudioCorrection: Equatable, Codable {
    var look = StudioLook.original
    var brightness:CGFloat = 0, contrast:CGFloat = 1, saturation:CGFloat = 1, sharpness:CGFloat = 0
    var invert = false, cutout = false
    var valid: Bool { (-0.5...0.5).contains(brightness) && (0.5...2).contains(contrast) && (0...2).contains(saturation) && (0...2).contains(sharpness) }
}

struct StudioFrame: Equatable, Codable {
    enum Kind: String, CaseIterable, Codable {
        case plain, card, window
        var title: String {
            switch self {
            case .plain: tr("Без рамки","Plain")
            case .card: tr("Картка","Card")
            case .window: tr("Вікно","Window")
            }
        }
    }
    var kind = Kind.plain
    var background = 0
    var custom: UUID?
    var padding: CGFloat = 0.085
    var radius: CGFloat = 0.038
    var shadow: CGFloat = 0.48
    var blur: CGFloat = 0
    var border: CGFloat = 1
    var dark = true
    var transparent = false
    var valid: Bool {
        (0..<48).contains(background) && (0...1).contains(padding) && (0...0.5).contains(radius)
        && (0...1).contains(shadow) && (0...100).contains(blur) && (0...64).contains(border)
    }
    func layout(_ content:CGSize) -> (size:CGSize,art:CGRect,title:CGFloat) {
        guard kind != .plain else { return (content,CGRect(origin:.zero,size:content),0) }
        let side = min(content.width,content.height)
        let pad = (side*padding).rounded()
        let title:CGFloat = kind == .window ? min(80,max(18,side*0.057).rounded()):0
        return (.init(width:content.width+2*pad,height:content.height+2*pad+title),
                .init(x:pad,y:pad+title,width:content.width,height:content.height),title)
    }
}

struct StudioPage: Codable, Equatable {
    var crop: CGRect
    var turns = 0
    var flipX = false, flipY = false
    var scale:CGFloat = 1
    var layers: [StudioLayer] = []
    var frame = StudioFrame()
    var correction = StudioCorrection()
    init(_ size:CGSize,scale:CGFloat = 1) {
        crop = CGRect(origin:.zero,size:size)
        self.scale = min(8,max(0.25,scale))
    }
    var valid: Bool {
        crop.studioValid && crop.size.studioAllowed && (0...3).contains(turns) && (0.25...8).contains(scale)
        && frame.valid && correction.valid && layers.count <= 2048 && layers.allSatisfy(\.valid)
        && Set(layers.map(\.id)).count == layers.count && map.size.studioAllowed
    }
    var map: StudioMap { StudioMap(self) }
    var assets: Set<UUID> { Set(layers.compactMap(\.asset) + [frame.custom].compactMap { $0 }) }
    var sensitive: Bool { layers.contains { $0.tool == .redact } }
    func top(at point:CGPoint,tolerance:CGFloat) -> StudioLayer? {
        layers.reversed().first { $0.hit(point,tolerance:tolerance) }
    }
    var nextNumber: Int { min(3999,(layers.filter { $0.tool == .number }.map(\.number).max() ?? 0)+1) }
    mutating func duplicate(_ ids:Set<UUID>,by delta:CGPoint = .init(x:18,y:18)) -> Set<UUID> {
        let copies = layers.filter { ids.contains($0.id) }.map { layer -> StudioLayer in
            var copy = layer.moved(x:delta.x,y:delta.y)
            copy.id = UUID()
            copy.locked = false
            return copy
        }
        guard layers.count+copies.count <= 2048 else { return [] }
        layers += copies
        return Set(copies.map(\.id))
    }
}

/// Transform used by the editor, the clipboard, saved images and video overlays.
/// Coordinates outside the source remain useful when extending the canvas.
struct StudioMap {
    let size: CGSize
    let art: CGRect
    let title: CGFloat
    let transform: CGAffineTransform
    let inverse: CGAffineTransform
    init(_ page:StudioPage) {
        let src = page.crop, n = page.turns % 4
        let dim = n % 2 == 0 ? src.size:CGSize(width:src.height,height:src.width)
        (size,art,title) = page.frame.layout(dim)
        var t = CGAffineTransform(translationX:art.midX,y:art.midY)
        t = t.scaledBy(x:page.flipX ? -1:1,y:page.flipY ? -1:1)
        t = t.rotated(by:CGFloat(n)*CGFloat.pi/2).translatedBy(x:-src.midX,y:-src.midY)
        transform = t
        inverse = t.inverted()
    }
    func output(_ p:CGPoint) -> CGPoint { p.applying(transform) }
    func source(_ p:CGPoint) -> CGPoint { p.applying(inverse) }
}

struct StudioEdits {
    private(set) var page: StudioPage
    private(set) var past: [StudioPage] = []
    private(set) var future: [StudioPage] = []
    private var group: String?
    init(_ page:StudioPage) { self.page = page }
    var references:Set<UUID> { (past+future+[page]).reduce(into:Set<UUID>()) { $0.formUnion($1.assets) } }
    mutating func set(_ value:StudioPage,group:String? = nil) {
        guard page != value, value.valid else { return }
        if group == nil || self.group != group {
            if past.count >= 80 { past.removeFirst() }
            past.append(page)
        }
        self.group = group
        future.removeAll()
        page = value
    }
    mutating func endGroup() { group = nil }
    mutating func undo() {
        guard let p = past.popLast() else { return }
        group = nil; future.append(page); page = p
    }
    mutating func redo() {
        guard let p = future.popLast() else { return }
        group = nil; past.append(page); page = p
    }
}

extension CGPoint {
    var studioValid:Bool { x.isFinite && y.isFinite && abs(x) <= 200000 && abs(y) <= 200000 }
    func studioRotated(around p:CGPoint,radians:CGFloat) -> CGPoint {
        let c = cos(radians),s = sin(radians)
        return CGPoint(x:p.x+(x-p.x)*c-(y-p.y)*s,y:p.y+(x-p.x)*s+(y-p.y)*c)
    }
    func studioSnapped(from p:CGPoint,step:CGFloat = .pi/4) -> CGPoint {
        let angle = (atan2(y-p.y,x-p.x)/step).rounded()*step, d = hypot(x-p.x,y-p.y)
        return CGPoint(x:p.x+d*cos(angle),y:p.y+d*sin(angle))
    }
}
extension CGSize {
    var studioAllowed:Bool { width >= 1 && height >= 1 && width <= 65535 && height <= 65535 && width*height <= 80000000 }
}
extension CGRect {
    var studioValid:Bool { origin.studioValid && size.width.isFinite && size.height.isFinite && size.width >= 0 && size.height >= 0 && width <= 200000 && height <= 200000 }
    static func studioBox(_ a:CGPoint,_ b:CGPoint,aspect:CGFloat? = nil) -> CGRect {
        var w = b.x-a.x,h = b.y-a.y
        if let aspect, aspect > 0 {
            let d = max(abs(w),abs(h)*aspect)
            w = w < 0 ? -d:d
            h = (h < 0 ? -d:d)/aspect
        }
        return CGRect(x:a.x,y:a.y,width:w,height:h).standardized
    }
}
